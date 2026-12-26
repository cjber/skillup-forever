-- Run from the repository root: luajit tests/early_subcraft_spec.lua
-- Issue #1314: a component the later steps need, like a Bolt of Woolen Cloth, is made early as its own step
-- while it still gives skill points, instead of pricing each recipe alone.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local TAILORING, WOOL_CLOTH, BOLT = 197, 2592, 2964
local WOOLEN_VEST, HEAVY_GLOVES = 2402, 3840
local KNOWN = {
	[2963] = true,
	[2964] = true,
	[2402] = true,
	[3757] = true,
	[8467] = true,
	[3848] = true,
	[3840] = true,
	[2397] = true,
	[3842] = true,
	[8776] = true,
	[2406] = true,
}
local PRICES = {
	[2589] = 20,
	[2592] = 60,
	[2320] = 10,
	[2321] = 100,
	[2324] = 25,
	[2604] = 50,
	[2605] = 100,
	[4340] = 350,
	[2318] = 50,
	[2319] = 150,
}

local function Tailoring(options)
	options = options or {}
	local vendor = {}
	for itemID, copper in pairs(PRICES) do
		vendor[itemID] = copper
	end
	for itemID, copper in pairs(options.vendor or {}) do
		vendor[itemID] = copper
	end
	local saved = { vendor = vendor }
	if options.gather then
		saved.valueGathered = false
		saved.gatheredValueSeen = true
	end
	local c = Client.load({ auctionator = false, saved = saved })
	c.level = 60
	c.professions = {
		{ name = "Tailoring", id = TAILORING, rank = options.rank or 75, max = 150, modifier = options.modifier or 0 },
	}
	local ns = c.ns
	local known = options.known or KNOWN
	for recipeID, recipe in pairs(ns.RecipeData) do
		if recipe.skillLine == TAILORING then
			c.spells[recipeID] = "Recipe " .. recipeID
			if known[recipeID] then
				c.known[recipeID] = true
			else
				ns.SetSkipped(recipeID, true)
			end
		end
	end
	if options.gather then
		ns.SetCollectMode("gather")
	end
	if options.setup then
		options.setup(c, ns)
	end
	ns.db.routeTargets[TAILORING] = options.target or 125
	ns.Changed("target")
	return c, ns
end

local function Plan(ns)
	return ns.PlanRoute(ns.RouteProfessions()[TAILORING])
end

local function Crafts(plan, recipeID)
	local found = {}
	for _, craft in ipairs(plan.crafts) do
		if craft.recipeID == recipeID then
			found[#found + 1] = craft
		end
	end
	return found
end

local function HasSubcraft(plan, recipeID)
	for _, craft in ipairs(plan.crafts) do
		for _, sub in ipairs(craft.subcrafts or {}) do
			if sub.recipeID == recipeID then
				return true
			end
		end
	end
	return false
end

local function PinnedPoints(plan, recipeID)
	local points = 0
	for _, craft in ipairs(plan.crafts) do
		if craft.recipeID == recipeID then
			points = points + craft.to - craft.from + (craft.subcraftSkill or 0)
		end
	end
	return points
end

-- A cooldown holds the early pass off for bolts, so the same route is planned without the pass's step.
local function CooldownOptions(options)
	local full, setup = {}, options and options.setup
	for key, value in pairs(options or {}) do
		full[key] = value
	end
	full.setup = function(client, nodeNs)
		if setup then
			setup(client, nodeNs)
		end
		nodeNs.RecipeData[BOLT].cooldown = 1
	end
	return full
end

local function BasePlan(options)
	local _, ns = Tailoring(CooldownOptions(options))
	return Plan(ns), ns
end

-- The route forced to make bolts from the route start to `endSkill` before Finish, as the issue's probe does.
local function ForcedEarlyPlan(endSkill, options)
	local _, ns = Tailoring(CooldownOptions(options))
	local orig = ns.Model.PlanWithTraining
	ns.Model.PlanWithTraining = function(...)
		local route = orig(...)
		local segments = {}
		segments[1] = { recipeID = BOLT, fromSkill = 75, toSkill = endSkill, skillUps = 1, crafts = 1 }
		for _, segment in ipairs(route.segments) do
			if segment.toSkill > endSkill then
				segment.fromSkill = math.max(segment.fromSkill, endSkill)
				segments[#segments + 1] = segment
			end
		end
		route.segments, route.completion = segments, nil
		local training = {}
		for _, step in ipairs(route.training) do
			local used = false
			for _, segment in ipairs(segments) do
				used = used or segment.recipeID == step.recipeID
			end
			if used then
				training[#training + 1] = step
			else
				route.trainingCost = route.trainingCost - step.fee
			end
		end
		route.training = training
		return route
	end
	local ok, plan = pcall(Plan, ns)
	ns.Model.PlanWithTraining = orig
	assert(ok, plan)
	return plan
end

-- The 75 to 125 woollen case makes the bolts first, reuses every bolt it makes, and costs less than the same
-- route without the early step.
local _, ns = Tailoring()
local plan = Plan(ns)
local boltSteps = Crafts(plan, BOLT)
assert(#boltSteps > 0, "the route makes bolts as its own early step")
local early = plan.crafts[1]
equal(early.recipeID, BOLT, "the early bolts are the first step")
equal(early.from, 75, "the early bolts start at the route's skill")
assert(early.to <= ns.Model.Get(BOLT)[4], "the early step stops at the bolt's grey")
for _, craft in ipairs(boltSteps) do
	local output = ns.RecipeOutput(BOLT)
	equal(
		craft.reused or 0,
		craft.crafts * output.quantity,
		"every unit the early bolt step makes is reused by later steps"
	)
end
do
	local basePlan, baseNs = BasePlan()
	assert(
		plan.cost < basePlan.cost,
		string.format(
			"the early bolts cost less than the same route without them: %.1f vs %.1f",
			plan.cost,
			basePlan.cost
		)
	)
	equal(#Crafts(basePlan, BOLT), 0, "the baseline has no early bolt step")
	assert(HasSubcraft(basePlan, BOLT), "the baseline still lists bolts as sub-crafts")
	assert(baseNs.Price(WOOL_CLOTH).copper > 0, "the baseline prices the bolts' cloth")
end

-- Within 2 percent of the best end found by brute force over every end skill up to the bolt's grey.
do
	local best
	for endSkill = 76, ns.Model.Get(BOLT)[4] do
		local forced = ForcedEarlyPlan(endSkill)
		if not best or forced.cost < best then
			best = forced.cost
		end
	end
	print(string.format("Tailoring 75 to 125: chosen cost %.1f, best brute-force cost %.1f", plan.cost, best))
	assert(
		plan.cost <= best * 1.02,
		string.format("the chosen end is within 2%% of the best forced end: %.1f vs %.1f", plan.cost, best)
	)
end

-- Held cloth is worth what selling it would give up, so early bolts using more cloth are not cheaper.
do
	local known = { [BOLT] = true, [8467] = true }
	local function Setup(client)
		client.items[WOOL_CLOTH] = { name = "Wool Cloth", sell = 60 }
		client.bags[WOOL_CLOTH] = 600
	end
	local _, heldNs = Tailoring({ known = known, setup = Setup })
	equal(heldNs.HeldWorth(WOOL_CLOTH), 60, "the held cloth is worth its sale price")
	local held = Plan(heldNs)
	local base, baseNs = BasePlan({ known = known, setup = Setup })
	local function RealCost(nodeNs, routePlan)
		local money = nodeNs.PlanMoney(routePlan)
		assert(money.unknown == 0, "the route has no unknown prices")
		local heldWorth = 0
		for _, item in ipairs(nodeNs.RouteReagents(routePlan)) do
			if (item.have or 0) > 0 then
				heldWorth = heldWorth + item.have * nodeNs.HeldWorth(item.itemID)
			end
		end
		return money.buy + money.fees - money.sells + heldWorth
	end
	local heldCost, baseCost = RealCost(heldNs, held), RealCost(baseNs, base)
	assert(
		heldCost <= baseCost,
		string.format("the held route is not dearer than the base route: %.1f vs %.1f", heldCost, baseCost)
	)
end

-- A component that already has its own step on the base route is extended by the same splice.
do
	local _, ownNs = Tailoring({ rank = 70 })
	local baseBoltTo
	local orig = ownNs.Model.PlanWithTraining
	ownNs.Model.PlanWithTraining = function(...)
		local route = orig(...)
		for _, segment in ipairs(route.segments) do
			if segment.recipeID == BOLT then
				baseBoltTo = segment.toSkill
			end
		end
		return route
	end
	local own = Plan(ownNs)
	ownNs.Model.PlanWithTraining = orig
	assert(baseBoltTo, "the base route already makes bolts as its own step")
	local ownBolt = own.crafts[1]
	equal(ownBolt.recipeID, BOLT, "the existing bolt step is extended from the route start")
	equal(ownBolt.from, 70, "the extended bolt step starts at the route skill")
	assert(ownBolt.to > baseBoltTo, "the pass extends the existing bolt step")
	equal(
		ownBolt.reused or 0,
		ownBolt.crafts * ownNs.RecipeOutput(BOLT).quantity,
		"the extended bolt step reuses every unit it makes"
	)
end

-- A profession modifier keeps the early step's from and to in base skill and still reuses its units.
do
	local _, modNs = Tailoring({ modifier = 5 })
	local modPlan = Plan(modNs)
	local modBolt = modPlan.crafts[1]
	equal(modBolt.recipeID, BOLT, "a modified profession still makes bolts early")
	equal(modBolt.from, 75, "the early step starts in base skill")
	assert(modBolt.to <= modNs.Model.Get(BOLT)[4] - 5, "the early step stops at the bolt's grey in base skill")
	equal(
		modBolt.reused or 0,
		modBolt.crafts * modNs.RecipeOutput(BOLT).quantity,
		"every early unit is reused with a modifier"
	)
	equal(modPlan.reached, 125, "the modified route reaches its base target")
end

-- No early step when the route does not pay for it.
do
	local _, noPayNs = Tailoring({ target = 80 })
	local noPay = Plan(noPayNs)
	assert(HasSubcraft(noPay, BOLT), "the short route still lists bolts as sub-crafts")
	equal(#Crafts(noPay, BOLT), 0, "a route that does not pay for early bolts leaves them as sub-crafts")
end

-- No early step when bolts are cheaper bought.
do
	local _, boughtNs = Tailoring({
		setup = function(client, nodeNs)
			nodeNs.db.vendor[2997] = 1
			client.items[2997] = { name = "Bolt of Woolen Cloth", sell = 0 }
		end,
	})
	local bought = Plan(boughtNs)
	equal(#Crafts(bought, BOLT), 0, "cheaper bought bolts do not become an early step")
end

-- No early step when reagents are free under the gather mode.
do
	local _, gatherNs = Tailoring({ gather = true })
	local gathered = Plan(gatherNs)
	equal(gatherNs.CollectMode(), "gather", "the fixture uses gather mode")
	equal(gatherNs.Price(WOOL_CLOTH).copper, 0, "the cloth is free")
	assert(HasSubcraft(gathered, BOLT), "the gather route still lists bolts as sub-crafts")
	equal(#Crafts(gathered, BOLT), 0, "free reagents do not create an early bolt step")
end

-- A pinned recipe stays on the route through the early pass.
do
	local _, pinnedNs = Tailoring({
		setup = function(_, nodeNs)
			nodeNs.SetPinned(WOOLEN_VEST, true)
		end,
	})
	local pinned = Plan(pinnedNs)
	assert(pinnedNs.PinPreference(WOOLEN_VEST) > 0, "the fixture pins the vest")
	assert(#Crafts(pinned, WOOLEN_VEST) > 0, "the pinned recipe stays on the route")
end

-- A pinned recipe keeps every skill point it covered before the early splice.
do
	local function PinGloves(_, nodeNs)
		nodeNs.SetPinned(HEAVY_GLOVES, true)
	end
	local _, pinNs = Tailoring({ setup = PinGloves })
	local pinned = Plan(pinNs)
	local base, baseNs = BasePlan({ setup = PinGloves })
	local covered, baseCovered = PinnedPoints(pinned, HEAVY_GLOVES), PinnedPoints(base, HEAVY_GLOVES)
	assert(baseCovered > 0, "the base route uses the pinned recipe")
	assert(
		covered >= baseCovered,
		string.format("the pinned recipe keeps its skill points: %d vs %d", covered, baseCovered)
	)
	assert(baseNs.PinPreference(HEAVY_GLOVES) > 0, "the fixture pins the gloves")
end

-- A followed route keeps its steps after a skill point and price change: Advance does not run the early pass again.
do
	local followed, followedNs = Tailoring()
	local first = Plan(followedNs)
	assert(#Crafts(first, BOLT) > 0, "the followed fixture starts with early bolts")
	local firstStep = first.crafts[1]
	local lastBefore = first.crafts[#first.crafts]
	followedNs.db.vendor[WOOL_CLOTH] = 25
	followedNs.Changed("prices", nil, { [WOOL_CLOTH] = true })
	followed.professions[1].rank = 76
	followed.Fire("SKILL_LINES_CHANGED")
	followed.Fire("BAG_UPDATE_DELAYED")
	followed.Advance(0)
	local after = Plan(followedNs)
	equal(after.target, first.target, "the followed route keeps its target")
	equal(after.crafts[1].recipeID, BOLT, "the followed route keeps its early bolt step")
	equal(after.crafts[1].to, firstStep.to, "the followed route keeps the early step's end")
	local lastAfter = after.crafts[#after.crafts]
	equal(lastAfter.recipeID, lastBefore.recipeID, "the followed route keeps its later steps")
	equal(lastAfter.to, lastBefore.to, "the followed route keeps the later step's end")
end

-- A followed route keeps its step ends when a price changes without a replan.
do
	local _, followedNs = Tailoring()
	local first = Plan(followedNs)
	local before = {}
	for index, craft in ipairs(first.crafts) do
		before[index] = { recipeID = craft.recipeID, to = craft.to }
	end
	followedNs.db.vendor[WOOL_CLOTH] = 25
	followedNs.Changed("prices")
	local after = Plan(followedNs)
	equal(#after.crafts, #before, "the followed route keeps its step count after a price change")
	for index, expected in ipairs(before) do
		equal(after.crafts[index].recipeID, expected.recipeID, "the followed route keeps recipe #" .. index)
		equal(after.crafts[index].to, expected.to, "the followed route keeps step end #" .. index)
	end
end

-- A live grey drop makes a followed step past the grey unfollowable, so the route stops at the new grey.
do
	local greyClient, greyNs = Tailoring({ target = 85, known = { [BOLT] = true } })
	local first = Plan(greyNs)
	equal(first.reached, 85, "the route reaches the bundled grey")
	greyClient.live[BOLT] = {
		info = { learned = true, maxTrivialLevel = 80, numSkillUps = 1, relativeDifficulty = 1 },
	}
	greyClient.Fire("TRADE_SKILL_LIST_UPDATE")
	greyClient.Advance(0)
	local after = Plan(greyNs)
	equal(after.reached, 80, "the followed route stops at the dropped live grey")
	for _, craft in ipairs(after.crafts) do
		assert(craft.to <= 80, "no followed step passes the live grey")
	end
end

-- A live grey rise extends a followed route that stopped at the old grey without a replan.
do
	local greyClient, greyNs = Tailoring({ target = 90, known = { [BOLT] = true } })
	local first = Plan(greyNs)
	equal(first.reached, 85, "the route stops at the bundled grey")
	greyClient.live[BOLT] = {
		info = { learned = true, maxTrivialLevel = 90, numSkillUps = 1, relativeDifficulty = 1 },
	}
	greyClient.Fire("TRADE_SKILL_LIST_UPDATE")
	greyClient.Advance(0)
	local after = Plan(greyNs)
	equal(after.reached, 90, "the followed route extends to the raised live grey")
	equal(after.target, 90, "without a replan the target stays")
end

-- CompletionOdds yields a checkpoint once per simulated craft.
do
	local checkpoint = ns.PlanCheckpoint
	local calls = 0
	ns.PlanCheckpoint = function()
		calls = calls + 1
		return checkpoint()
	end
	local odds = ns.Model.CompletionOdds({ 1, 10, 20, 30 }, 20, 21, 1)
	ns.PlanCheckpoint = checkpoint
	local crafts = #odds
	assert(crafts > 1, "the odds span several crafts")
	assert(
		calls == crafts,
		string.format("CompletionOdds checkpoints each craft: %d calls for %d crafts", calls, crafts)
	)
end

-- An unpriced reagent adds no cost to StepCost, so its plan must not gain an early step that looks like a saving.
do
	local UNKNOWN, UNKNOWN_ITEM, UNKNOWN_OUTPUT = 9999, 9998, 9997
	local _, unknownNs = Tailoring({
		target = 150,
		setup = function(client, nodeNs)
			nodeNs.RecipeData[UNKNOWN] = {
				skillLine = TAILORING,
				reagents = { { itemID = UNKNOWN_ITEM, quantity = 1 } },
				output = { itemID = UNKNOWN_OUTPUT, quantity = 1 },
			}
			nodeNs.Thresholds[UNKNOWN] = { 1, 140, 150, 160 }
			nodeNs.LootedFrom[UNKNOWN_ITEM] = true
			client.spells[UNKNOWN] = "Unknown recipe"
			client.known[UNKNOWN] = true
			client.items[UNKNOWN_OUTPUT] = { name = "Unknown product", sell = 0 }
		end,
	})
	local unknown = Plan(unknownNs)
	assert(HasSubcraft(unknown, BOLT), "the unpriced route still lists bolts as sub-crafts")
	equal(#Crafts(unknown, BOLT), 0, "an unpriced reagent does not create an early bolt step")
	local unpriced
	for _, craft in ipairs(unknown.crafts) do
		if unknownNs.StepCost(craft.recipeID, craft.crafts, craft) == nil then
			unpriced = craft
		end
	end
	assert(unpriced, "the route keeps its unpriced step")
end

Client.report("early_subcraft_spec")
