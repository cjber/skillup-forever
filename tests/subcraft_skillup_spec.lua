-- Run from the repository root: luajit tests/subcraft_skillup_spec.lua
-- Issue #1296: a route credits the skill points its own sub-crafts give at the route's confidence, so later
-- steps start higher and parent budgets only cover what the parent supplies.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local TAILORING, LEATHERWORKING = 197, 165
local LINEN, THREAD, BLEACH = 2589, 2320, 2324
local BOLT, BAG = 2963, 3755

local function StepStart(craft)
	return craft.from - (craft.subcraftSkill or 0)
end

local function SameProfessionSubs(ns, skillLine, craft)
	local subs = {}
	for _, sub in ipairs(craft.subcrafts or {}) do
		local recipe = ns.RecipeData[sub.recipeID]
		if recipe and recipe.skillLine == skillLine then
			subs[#subs + 1] = sub
		end
	end
	return subs
end

-- Whether the same-profession sub-crafts listed on a craft, in their list order, cover its credited points
-- from the step's real start at the route's confidence.
local function CreditCovered(ns, profession, craft)
	local credit = craft.subcraftSkill or 0
	if credit <= 0 then
		return true
	end
	local from = StepStart(craft) + profession.modifier
	local makes = {}
	for _, sub in ipairs(SameProfessionSubs(ns, profession.skillLine, craft)) do
		makes[#makes + 1] = {
			thresholds = ns.Model.Get(sub.recipeID),
			skillUps = ns.RecipeSkillUps and ns.RecipeSkillUps(sub.recipeID) or 1,
			crafts = sub.crafts,
		}
	end
	return ns.Model.CraftsChance(makes, from, from + credit) >= ns.Model.ROUTE_CONFIDENCE
end

-- The route's exact completion from the plan's listed crafts: credited steps use their own sub-crafts then
-- their parent crafts, and every other step uses its parent crafts.
local function ExactCompletion(ns, plan)
	local product = 1
	local modifier = plan.profession.modifier or 0
	for _, craft in ipairs(plan.crafts) do
		local thresholds = ns.Model.Get(craft.recipeID)
		local chance
		if (craft.subcraftSkill or 0) > 0 then
			local makes = {}
			for _, sub in ipairs(SameProfessionSubs(ns, plan.profession.skillLine, craft)) do
				makes[#makes + 1] = {
					thresholds = ns.Model.Get(sub.recipeID),
					skillUps = ns.RecipeSkillUps and ns.RecipeSkillUps(sub.recipeID) or 1,
					crafts = sub.crafts,
				}
			end
			makes[#makes + 1] = { thresholds = thresholds, skillUps = craft.skillUps or 1, crafts = craft.crafts }
			chance = ns.Model.CraftsChance(makes, StepStart(craft) + modifier, craft.to + modifier)
		else
			chance = ns.Model.CompletionChance(
				thresholds,
				craft.from + modifier,
				craft.to + modifier,
				craft.skillUps or 1,
				craft.crafts
			)
		end
		product = product * chance
	end
	return product
end

local function AssertExactCompletion(ns, plan, label)
	local exact = ExactCompletion(ns, plan)
	assert(exact >= ns.Model.ROUTE_CONFIDENCE - 1e-9, label .. ": exact completion " .. exact .. " is below 95%")
	assert(
		math.abs(plan.completion - exact) <= 1e-9,
		label .. ": plan completion " .. plan.completion .. " does not equal exact " .. exact
	)
end

-- Check a route's output accounting: outputs a later step drew are not sold, and the costs agree with the
-- bought reagents less the real sales.
local function AssertMoney(ns, plan, held, label)
	local bags = {}
	for itemID, count in pairs(held or {}) do
		bags[itemID] = count
	end
	local available, reusedByStep, actualReused = {}, {}, {}
	local madeUnits, reusedUnits, soldUnits = 0, 0, 0
	local expectedSells = 0
	for index, craft in ipairs(plan.crafts) do
		for _, reagent in ipairs(ns.Reagents(craft.recipeID) or {}) do
			local need = reagent.quantity * craft.crafts
			local reserved = math.min(bags[reagent.itemID] or 0, need)
			bags[reagent.itemID] = (bags[reagent.itemID] or 0) - reserved
			need = need - reserved
			local queue = available[reagent.itemID]
			if need > 0 and queue then
				for _, entry in ipairs(queue) do
					if need <= 0 then
						break
					end
					local take = math.min(entry.remaining, need)
					if take > 0 then
						entry.remaining = entry.remaining - take
						need = need - take
						reusedByStep[entry.step] = (reusedByStep[entry.step] or 0) + take
					end
				end
			end
		end
		local output = ns.RecipeOutput(craft.recipeID)
		local qty = output and output.quantity or 1
		local reused = craft.reused or 0
		actualReused[index] = reused
		assert(reused >= 0 and reused <= craft.crafts * qty, label .. ": reused stays within a step's output")
		local _, value = ns.CraftCost(craft.recipeID)
		if value and qty > 0 then
			expectedSells = expectedSells + value.copper * (craft.crafts - reused / qty)
		end
		if output and output.itemID and qty > 0 then
			local queue = available[output.itemID]
			if not queue then
				queue = {}
				available[output.itemID] = queue
			end
			queue[#queue + 1] = { step = index, remaining = craft.crafts * qty }
			madeUnits = madeUnits + craft.crafts * qty
			reusedUnits = reusedUnits + reused
			soldUnits = soldUnits + craft.crafts * qty - reused
		end
	end
	for index = 1, #plan.crafts do
		equal(actualReused[index] or 0, reusedByStep[index] or 0, label .. ": reused equals later steps' draws")
	end
	local money = ns.PlanMoney(plan)
	assert(math.abs(money.sells - expectedSells) < 1e-6, label .. ": sells exclude reused output")
	equal(soldUnits, madeUnits - reusedUnits, label .. ": items sold are made by steps less used by later steps")
	local stepCost = 0
	for _, craft in ipairs(plan.crafts) do
		stepCost = stepCost + (ns.StepCost(craft.recipeID, craft.crafts, craft) or 0)
	end
	equal(stepCost, plan.cost, label .. ": StepCost sums to plan.cost")
	if money.unknown == 0 then
		equal(plan.cost, money.buy - money.sells, label .. ": plan.cost is bought reagents less sales")
	end
end

-- Tailoring at 18 with Bolt of Linen Cloth and Linen Bag, and every other Tailoring recipe skipped so the
-- route is just these two.
local function Tailoring(skill, target, setup)
	local c = Client.load({ auctionator = false, saved = { vendor = { [LINEN] = 20, [THREAD] = 10, [BLEACH] = 20 } } })
	c.level = 60
	c.professions = { { name = "Tailoring", id = TAILORING, rank = skill, max = 150 } }
	local ns = c.ns
	c.spells[BOLT] = "Bolt of Linen Cloth"
	c.spells[BAG] = "Linen Bag"
	c.known[BOLT], c.known[BAG] = true, true
	for recipeID, recipe in pairs(ns.RecipeData) do
		if recipe.skillLine == TAILORING and recipeID ~= BOLT and recipeID ~= BAG then
			ns.SetSkipped(recipeID, true)
		end
	end
	ns.db.routeTargets[TAILORING] = target
	ns.Changed("target")
	if setup then
		setup(c, ns)
	end
	return c, ns.PlanRoute(ns.RouteProfessions()[TAILORING])
end

-- How many bolts a route builds as their own steps and as sub-crafts, how many its bags use, and how many bags
-- it crafts.
local function BoltCounts(routeNs, routePlan)
	local boltSteps, boltSubs, bagsUse, bagCrafts = 0, 0, 0, 0
	for _, craft in ipairs(routePlan.crafts) do
		if craft.recipeID == BOLT then
			boltSteps = boltSteps + craft.crafts
		end
		for _, sub in ipairs(SameProfessionSubs(routeNs, TAILORING, craft)) do
			if sub.recipeID == BOLT then
				boltSubs = boltSubs + sub.crafts
			end
		end
		if craft.recipeID == BAG then
			bagCrafts = bagCrafts + craft.crafts
			for _, reagent in ipairs(routeNs.Reagents(BAG) or {}) do
				if reagent.itemID == 2996 then
					bagsUse = bagsUse + reagent.quantity * craft.crafts
				end
			end
		end
	end
	return boltSteps, boltSubs, bagsUse, bagCrafts
end

-- The odds behind a credit, worked by hand: orange crafts always give a point, a half-way yellow craft gives one
-- half the time, grey crafts give none, and makes add up in order.
do
	local chance = Client.load({ auctionator = false }).ns.Model.CraftsChance
	local orange, half, grey = { 1, 100, 110, 120 }, { 1, 2, 3, 18 }, { 1, 2, 3, 4 }
	equal(chance({ { thresholds = orange, crafts = 5 } }, 10, 15), 1, "five orange crafts give five points")
	equal(chance({ { thresholds = orange, crafts = 4 } }, 10, 15), 0, "four do not")
	equal(chance({ { thresholds = orange, skillUps = 5, crafts = 1 } }, 10, 15), 1, "a five-point craft does")
	equal(chance({ { thresholds = grey, crafts = 99 } }, 10, 11), 0, "grey crafts never give a point")
	equal(
		chance({ { thresholds = grey, crafts = 9 }, { thresholds = orange, crafts = 1 } }, 10, 11),
		1,
		"a later maker still counts"
	)
	equal(chance({}, 10, 10), 1, "no points need no crafts")
	equal(chance({ { thresholds = half, crafts = 5 } }, 10, 11), 0.96875, "five even chances reach 96.875%")
	equal(chance({ { thresholds = half, crafts = 4 } }, 10, 11), 0.9375, "four reach only 93.75%")
end

-- The tailoring route: the Bag step needs Bolt sub-crafts, and those alone credit skill before the parent at
-- the route's confidence.
local c, plan = Tailoring(18, 43)
local ns = c.ns
equal(plan.reached, 43, "the Tailoring route reaches its target")
local bagIndex, creditedBag
for index, craft in ipairs(plan.crafts) do
	if craft.recipeID == BAG then
		bagIndex = bagIndex or index
		local previous = plan.crafts[index - 1]
		local bolts = 0
		for _, sub in ipairs(SameProfessionSubs(ns, TAILORING, craft)) do
			if sub.recipeID == BOLT then
				bolts = bolts + sub.crafts
			end
		end
		assert(bolts > 0, "the Linen Bag step still lists the bolts it needs")
		assert(previous, "the Bag follows the earlier step")
		assert(StepStart(craft) == previous.to, "the Bag step starts where the previous step ends")
		if (craft.subcraftSkill or 0) > 0 then
			creditedBag = true
			assert(
				craft.from > previous.to,
				"the bolts credit skill before the Bag step: expected " .. craft.from .. " > " .. previous.to
			)
			assert(CreditCovered(ns, plan.profession, craft), "the credited bolt points are covered at 95%")
			assert(craft.points < craft.to - previous.to, "the Bag parent supplies fewer points than the whole step")
		else
			equal(craft.from, previous.to, "an uncredited Bag step starts at its parent")
		end
	end
end
assert(bagIndex, "the route crafts Linen Bags")
assert(creditedBag, "a Bag step still credits bolts it makes")

-- The parent craft budgets cover only the points the parent supplies, so the whole route's parent legs still
-- finish at the model's confidence.
local product = 1
for _, craft in ipairs(plan.crafts) do
	local thresholds = ns.Model.Get(craft.recipeID)
	local ups = ns.RecipeSkillUps and ns.RecipeSkillUps(craft.recipeID) or 1
	product = product
		* ns.Model.CompletionChance(
			thresholds,
			craft.from + plan.profession.modifier,
			craft.to + plan.profession.modifier,
			ups,
			craft.crafts
		)
end
assert(product >= ns.Model.ROUTE_CONFIDENCE - 1e-9, "the parent craft budgets still cover the whole route at 95%")
assert(plan.completion >= ns.Model.ROUTE_CONFIDENCE - 1e-9, "the plan reports at least the route confidence")

-- Spare bolts from an earlier Bolt step are reused before making or buying more: the plan does not make every
-- bag bolt again, and the reagent list, money, step costs and NextCraft all agree on the same bolts.
do
	local boltSteps, boltSubs, bagsUse, bagCrafts = BoltCounts(ns, plan)
	local madeBolts = boltSteps + boltSubs
	assert(bagsUse > 0, "the route uses bolts")
	assert(madeBolts >= bagsUse, "the plan makes at least the bolts its bags use")
	assert(
		madeBolts == bagsUse or madeBolts == boltSteps,
		"the plan makes exactly the bolts its bags use, or only bolt steps make more: made "
			.. madeBolts
			.. " for "
			.. bagsUse
	)
	local need = {}
	for _, row in ipairs(ns.RouteReagents(plan)) do
		need[row.itemID] = row.need
	end
	equal(need[2996], nil, "the shopping list never buys bolts the plan makes")
	equal(need[2589], madeBolts * 2, "Linen Cloth covers exactly the bolts made")
	equal(need[2320], bagCrafts * 3, "Thread covers exactly the bags made")
	for _, craft in ipairs(plan.crafts) do
		for _, item in ipairs(craft.raw or {}) do
			assert(item.itemID ~= 2996, "no step buys bolts an earlier step makes")
		end
	end
	local money = ns.PlanMoney(plan)
	equal(money.unknown, 0, "every route reagent is priced")
	equal(money.buy, (need[2589] or 0) * 20 + (need[2320] or 0) * 10, "PlanMoney buys each reagent once")
	local stepCost = 0
	for _, craft in ipairs(plan.crafts) do
		stepCost = stepCost + (ns.StepCost(craft.recipeID, craft.crafts, craft) or 0)
	end
	equal(stepCost, plan.cost, "StepCost sums to the plan's craft cost")
	c.G.Professions = {
		GetProfessionInfo = function()
			return { professionName = "Tailoring", professionID = TAILORING }
		end,
	}
	c.G.C_TradeSkillUI.GetCraftableCount = function()
		return 99
	end
	local nextCraft = ns.NextCraft(plan)
	equal(nextCraft.recipeID, BOLT, "NextCraft starts on the first Bolt step")
	equal(nextCraft.planned, plan.crafts[1].crafts, "NextCraft plans the first Bolt step's crafts")
	equal(nextCraft.count, plan.crafts[1].crafts, "NextCraft asks for the first Bolt step's crafts")

	local followed, followedFirst = Tailoring(18, 43)
	local followedNs = followed.ns
	local first = followedFirst.crafts[1]
	equal(first.recipeID, BOLT, "the followed fixture starts with Bolt")
	followed.bags[2996] = first.crafts
	followed.professions[1].rank = 18 + first.crafts
	followed.Fire("SKILL_LINES_CHANGED")
	followed.Fire("BAG_UPDATE_DELAYED")
	followed.Advance(0)
	local after = followedNs.PlanRoute(followedNs.RouteProfessions()[TAILORING])
	equal(after.target, 43, "the followed route keeps its target after making the bolts")
	local afterSteps, afterSubs = BoltCounts(followedNs, after)
	equal(afterSteps + afterSubs, madeBolts - first.crafts, "the followed route asks for the same remaining bolts")
	for _, craft in ipairs(after.crafts) do
		for _, item in ipairs(craft.raw or {}) do
			assert(item.itemID ~= 2996, "the followed route never rebuys bolts it made")
		end
	end
end

-- Reused output is not sold: sells, StepCost and plan.cost account for it over several bolt prices, targets and
-- a held-bolt bag change, with items sold equal to made by steps less used by later steps.
for _, sell in ipairs({ 5, 25, 60 }) do
	for _, target in ipairs({ 36, 43 }) do
		local priced, routePlan = Tailoring(18, target, function(client, nodeNs)
			client.items[2996] = { name = "Bolt", sell = sell }
			client.items[4238] = { name = "Bag", sell = 0 }
			nodeNs.Changed("prices")
		end)
		AssertMoney(priced.ns, routePlan, nil, "Tailoring 18 to " .. target .. " at sell " .. sell)
	end
end
do
	local priced, routePlan = Tailoring(24, 40, function(client, nodeNs)
		client.items[2996] = { name = "Bolt", sell = 25 }
		client.items[4238] = { name = "Bag", sell = 0 }
		nodeNs.Changed("prices")
	end)
	AssertMoney(priced.ns, routePlan, nil, "Tailoring 24 to 40 at sell 25")
end
do
	local changed, routePlan = Tailoring(18, 43, function(client, nodeNs)
		client.items[2996] = { name = "Bolt", sell = 25 }
		client.items[4238] = { name = "Bag", sell = 0 }
		nodeNs.Changed("prices")
	end)
	AssertMoney(changed.ns, routePlan, nil, "Tailoring 18 to 43 before the bag change")
	changed.bags[2996] = 5
	changed.Fire("BAG_UPDATE_DELAYED")
	changed.Advance(0)
	local heldPlan = changed.ns.PlanRoute(changed.ns.RouteProfessions()[TAILORING])
	AssertMoney(changed.ns, heldPlan, { [2996] = 5 }, "Tailoring 18 to 43 after held bolts")
end

-- Sub-crafts of another profession never credit the planned profession's skill: a Tailoring recipe whose only
-- intermediate is made by Leatherworking starts its parent at the same skill as the route start.
do
	local PARENT, CHILD = 9001, 9002
	local ITEM, INTERMEDIATE, RAW = 9501, 9502, 9503
	local other = Client.load({
		auctionator = false,
		saved = { vendor = { [RAW] = 10 } },
		data = {
			Thresholds = {
				[PARENT] = { 1, 30, 47, 65 },
				[CHILD] = { 1, 25, 37, 50 },
			},
			RecipeData = {
				[PARENT] = {
					skillLine = TAILORING,
					reagents = { { itemID = INTERMEDIATE, quantity = 1 } },
					output = { itemID = ITEM, quantity = 1 },
				},
				[CHILD] = {
					skillLine = LEATHERWORKING,
					reagents = { { itemID = RAW, quantity = 1 } },
					output = { itemID = INTERMEDIATE, quantity = 1 },
				},
			},
			VendorPrices = { [RAW] = 10 },
			ItemSellPrices = {},
			TrainerFees = {},
			TrainerRanks = {},
			GatheredBy = {},
			LootedFrom = {},
		},
	})
	other.level = 60
	other.professions = {
		{ name = "Tailoring", id = TAILORING, rank = 18, max = 150 },
		{ name = "Leatherworking", id = LEATHERWORKING, rank = 18, max = 150 },
	}
	other.known[PARENT], other.known[CHILD] = true, true
	other.items[ITEM] = { sell = 0 }
	other.items[INTERMEDIATE] = { sell = 0 }
	other.ns.db.routeTargets[TAILORING] = 30
	other.ns.Changed("target")
	local otherPlan = other.ns.PlanRoute(other.ns.RouteProfessions()[TAILORING])
	equal(otherPlan.crafts[1].from, 18, "another profession's sub-crafts do not credit Tailoring")
	local found = false
	for _, sub in ipairs(otherPlan.crafts[1].subcrafts or {}) do
		if sub.recipeID == CHILD then
			found = true
		end
	end
	equal(found, true, "the other profession's sub-craft is still listed")
end

-- A held intermediate is not crafted, so it credits no skill: 500 bolts in the bags leave the Linen Bag step
-- without sub-crafts or the skill gap they used to credit, both on a fresh plan and when the bags change later.
do
	local HELD_BOLT = 2996
	local function BagCraft(routePlan)
		for _, craft in ipairs(routePlan.crafts) do
			if craft.recipeID == BAG then
				return craft
			end
		end
	end
	local _, heldPlan = Tailoring(18, 43, function(bagClient)
		bagClient.bags[HELD_BOLT] = 500
	end)
	local craft = BagCraft(heldPlan)
	assert(craft, "the held bolts still leave a Bag step")
	equal(#(craft.subcrafts or {}), 0, "held bolts need no sub-crafts")
	equal(craft.subcraftSkill, nil, "and a fresh plan credits no bolt skill")
	local changed, changedPlan = Tailoring(18, 43)
	local changedNs = changed.ns
	local before = BagCraft(changedPlan)
	local beforeFrom = before.from
	changed.bags[HELD_BOLT] = 500
	changed.Fire("BAG_UPDATE_DELAYED")
	changed.Advance(0)
	local after = BagCraft(changedNs.PlanRoute(changedNs.RouteProfessions()[TAILORING]))
	assert(after, "the held bolts still leave a Bag step after the bags change")
	equal(#(after.subcrafts or {}), 0, "the followed route drops the held bolt sub-crafts")
	equal(after.subcraftSkill, nil, "and drops their stale skill credit")
	assert(beforeFrom > 26, "the fresh plan had credited bolts before the bags held them")
end

-- Looting one bolt changes a credited step's sub-crafts: the followed route must not keep stale ranges with the
-- old budget (CompletionChance zero); it plans again instead.
do
	local looted = Tailoring(18, 43)
	local lootedNs = looted.ns
	looted.bags[2996] = 1
	looted.Fire("BAG_UPDATE_DELAYED")
	looted.Advance(0)
	local lootedPlan = lootedNs.PlanRoute(lootedNs.RouteProfessions()[TAILORING])
	for _, craft in ipairs(lootedPlan.crafts) do
		local thresholds = lootedNs.Model.Get(craft.recipeID)
		local ups = lootedNs.RecipeSkillUps and lootedNs.RecipeSkillUps(craft.recipeID) or 1
		local chance = lootedNs.Model.CompletionChance(
			thresholds,
			craft.from + lootedPlan.profession.modifier,
			craft.to + lootedPlan.profession.modifier,
			ups,
			craft.crafts
		)
		assert(
			chance > 0,
			"looting a bolt keeps the route's step walkable: " .. craft.recipeID .. " n=" .. craft.crafts
		)
	end
end

-- Following the route to the next skill point keeps its shopping target instead of replanning a new one.
do
	local followed, followedPlan = Tailoring(18, 43)
	local followedNs = followed.ns
	assert(followedPlan.target == 43, "the fixture starts at target 43")
	local advanced = followedNs.PlanRoute({
		skillLine = TAILORING,
		name = "Tailoring",
		base = 19,
		skill = 19,
		modifier = 0,
		max = 150,
		capped = false,
	})
	equal(advanced.target, 43, "following the route to 19 keeps the shopping target")
end

-- Engineering at 1 to 125 under a 75 cap: the parent needs a same-profession maker for every craft, so the
-- expected maker skill would carry the route to 63. Journeyman (reqSkill 50) must stay after the sub-craft
-- step where it is reachable, before the parent crosses the old cap, not before any skill is earned.
local function Engineering(skill, parentThresholds, subThresholds, extra, cooldown)
	local ENGINEERING = 202
	local PARENT, SUB = 3949, 3956
	local ITEM, INTERMEDIATE, RAW = 9701, 9702, 9703
	local data = {
		Thresholds = {
			[PARENT] = parentThresholds,
			[SUB] = subThresholds,
		},
		RecipeData = {
			[PARENT] = {
				skillLine = ENGINEERING,
				reagents = { { itemID = INTERMEDIATE, quantity = 1 } },
				output = { itemID = ITEM, quantity = 1 },
			},
			[SUB] = {
				skillLine = ENGINEERING,
				reagents = { { itemID = RAW, quantity = 1 } },
				output = { itemID = INTERMEDIATE, quantity = 1 },
			},
		},
		VendorPrices = { [RAW] = 10 },
		ItemSellPrices = {},
		TrainerFees = {},
		TrainerRanks = { [ENGINEERING] = { { 150, 450, 50, 10 } } },
		GatheredBy = {},
		LootedFrom = {},
	}
	for key, value in pairs(extra or {}) do
		data[key] = value
	end
	local client = Client.load({ auctionator = false, data = data })
	client.level = 60
	client.professions = { { name = "Engineering", id = ENGINEERING, rank = skill, max = 75 } }
	local planNs = client.ns
	client.spells[PARENT], client.spells[SUB] = "Parent", "Maker"
	client.known[PARENT], client.known[SUB] = true, true
	client.items[ITEM] = { name = "Parent", sell = 0 }
	client.items[INTERMEDIATE] = { name = "Intermediate", sell = 0 }
	if cooldown then
		planNs.RecipeData[SUB].cooldown = cooldown
	end
	planNs.db.routeTargets[ENGINEERING] = 125
	planNs.Changed("target")
	return client, planNs, planNs.PlanRoute(planNs.RouteProfessions()[ENGINEERING])
end
do
	local _, _, route = Engineering(1, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
	equal(route.reached, 125, "the Engineering route crosses the old cap only after the rank")
	local rankIndex
	local rank
	for index, step in ipairs(route.steps) do
		if step.rank then
			rankIndex, rank = index, step.rank
			break
		end
	end
	assert(rank and rank.reqSkill == 50, "Journeyman is listed at 50")
	assert(rankIndex > 1, "Journeyman comes after the sub-craft skill that reaches it")
	local parentCraft
	for _, craft in ipairs(route.crafts) do
		if craft.recipeID == 3949 then
			parentCraft = parentCraft or craft
		end
	end
	assert(parentCraft, "the parent craft is planned")
	assert(parentCraft.to <= 75, "sub-craft credit before the rank stays within the cap it trains past")
end

-- The 12 to 32 case: one sub-craft credit cannot make the route complete below 95%, and the sweep plus a
-- multi-step credited synthetic route keep plan.completion equal to the exact product.
do
	local caseClient, casePlan = Tailoring(12, 32)
	AssertExactCompletion(caseClient.ns, casePlan, "Tailoring 12 to 32")
end
for start = 1, 60, 3 do
	for _, offset in ipairs({ 8, 20 }) do
		local target = math.min(64, start + offset)
		if target > start then
			local sweepClient, sweepPlan = Tailoring(start, target)
			if #sweepPlan.crafts > 0 then
				AssertExactCompletion(sweepClient.ns, sweepPlan, "Tailoring " .. start .. " to " .. target)
			end
		end
	end
end
do
	-- A cooldown keeps the maker out of the early step so this fixture still has multiple credited steps.
	local _, synthNs, synthPlan = Engineering(1, { 1, 60, 70, 80 }, { 1, 30, 55, 70 }, nil, 1)
	local credited = 0
	for _, craft in ipairs(synthPlan.crafts) do
		if (craft.subcraftSkill or 0) > 0 then
			credited = credited + 1
		end
	end
	assert(credited > 1, "the synthetic route has multiple credited steps")
	AssertExactCompletion(synthNs, synthPlan, "multi-step credited synthetic route")
end

-- A bag change on a followed route keeps its stored completion equal to the exact route completion.
for _, case in ipairs({ { 1, 60, 33 }, { 2, 60, 34 }, { 3, 60, 35 } }) do
	local bagClient, first = Tailoring(case[1], case[2])
	local bagNs = bagClient.ns
	assert(first.target == case[2], "the followed route starts at its target")
	bagClient.bags[2996] = case[3]
	bagClient.Fire("BAG_UPDATE_DELAYED")
	bagClient.Advance(0)
	local followed = bagNs.PlanRoute(bagNs.RouteProfessions()[TAILORING])
	AssertExactCompletion(bagNs, followed, "Tailoring " .. case[1] .. " to " .. case[2] .. " after 33..35 bolts")
end
for _, held in ipairs({ 1, 5, 24, 40 }) do
	local bagClient = Tailoring(18, 43)
	local bagNs = bagClient.ns
	bagClient.bags[2996] = held
	bagClient.Fire("BAG_UPDATE_DELAYED")
	bagClient.Advance(0)
	local followed = bagNs.PlanRoute(bagNs.RouteProfessions()[TAILORING])
	AssertExactCompletion(bagNs, followed, "Tailoring 18 to 43 after " .. held .. " held bolts")
end

-- At skill 30 under the 75 cap, the maker credit raises the parent to 75 and stops there: its crafts budget
-- must be chosen for the capped parent range, not trimmed after the old budget was made.
do
	local _, planNs, route = Engineering(30, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
	local craft = route.crafts[1]
	assert(craft, "the parent craft is planned")
	assert(StepStart(craft) == 30, "the step starts at the real skill")
	assert(craft.to <= 75, "the credited parent ends within the cap")
	local completion = 1
	for _, step in ipairs(route.crafts) do
		local thresholds = planNs.Model.Get(step.recipeID)
		local ups = planNs.RecipeSkillUps and planNs.RecipeSkillUps(step.recipeID) or 1
		local chance = planNs.Model.CompletionChance(
			thresholds,
			step.from + route.profession.modifier,
			step.to + route.profession.modifier,
			ups,
			step.crafts
		)
		assert(chance > 0, "the capped parent step is budgeted for its range")
		completion = completion * chance
	end
	assert(completion >= planNs.Model.ROUTE_CONFIDENCE - 1e-9, "the plan's steps cover their ranges at 95%")
end

-- Issue #1296 c: Engineering at 60, 65, 70, 72 and 74 under the 75 cap; at 74 of 75 NextCraft asks for 1.
for _, skill in ipairs({ 60, 65, 70, 72, 74 }) do
	local client, planNs, route = Engineering(skill, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
	client.G.Professions = {
		GetProfessionInfo = function()
			return { professionName = "Engineering", professionID = 202 }
		end,
	}
	client.G.C_TradeSkillUI.GetCraftableCount = function()
		return 99
	end
	local craft = route.crafts[1]
	assert(craft and craft.to > skill, "the fixture has a route step: " .. skill)
	local nextCraft = planNs.NextCraft(route)
	assert(nextCraft.text, "NextCraft gives an instruction")
	assert(nextCraft.text:find("Craft 0", 1, true) == nil, "NextCraft never says Craft 0x: " .. nextCraft.text)
	assert((nextCraft.planned or nextCraft.count or 0) > 0, "NextCraft asks for a real craft at " .. skill)
	if skill == 74 then
		equal(nextCraft.count, 1, "NextCraft asks for one craft at 74 of 75")
		equal(nextCraft.planned, 1, "and plans one craft there")
	end
end

-- Another recipe that becomes better once sub-crafts lift the skill: the parent range is chosen point by point,
-- so 3949 stops when 3956 wins rather than running on to grey.
do
	local PARENT, OTHER, MAKER = 3949, 3956, 3957
	local ITEM_A, ITEM_B, INTERMEDIATE, RAW, RAW_B = 9711, 9712, 9713, 9714, 9715
	local client = Client.load({
		auctionator = false,
		data = {
			Thresholds = {
				[PARENT] = { 1, 155, 167, 180 },
				[OTHER] = { 174, 175, 187, 200 },
				[MAKER] = { 1, 200, 210, 220 },
			},
			RecipeData = {
				[PARENT] = {
					skillLine = 202,
					reagents = { { itemID = INTERMEDIATE, quantity = 1 } },
					output = { itemID = ITEM_A, quantity = 1 },
				},
				[OTHER] = {
					skillLine = 202,
					reagents = { { itemID = RAW_B, quantity = 1 } },
					output = { itemID = ITEM_B, quantity = 1 },
				},
				[MAKER] = {
					skillLine = 202,
					reagents = { { itemID = RAW, quantity = 1 } },
					output = { itemID = INTERMEDIATE, quantity = 20 },
				},
			},
			VendorPrices = { [RAW] = 2000, [RAW_B] = 1900 },
			ItemSellPrices = {},
			TrainerFees = {},
			TrainerRanks = {},
			GatheredBy = {},
			LootedFrom = {},
		},
	})
	client.level = 60
	client.professions = { { name = "Engineering", id = 202, rank = 173, max = 225 } }
	local node = client.ns
	client.spells[PARENT], client.spells[OTHER], client.spells[MAKER] = "Parent", "Other", "Maker"
	client.known[PARENT], client.known[OTHER], client.known[MAKER] = true, true, true
	client.items[ITEM_A] = { name = "Parent", sell = 0 }
	client.items[ITEM_B] = { name = "Other", sell = 0 }
	client.items[INTERMEDIATE] = { name = "Intermediate", sell = 0 }
	node.db.routeTargets[202] = 185
	node.Changed("target")
	local route = node.PlanRoute(node.RouteProfessions()[202])
	local parentEnd, otherStart
	for _, craft in ipairs(route.crafts) do
		if craft.recipeID == PARENT then
			parentEnd = math.max(parentEnd or 0, craft.to)
		elseif craft.recipeID == OTHER then
			otherStart = math.min(otherStart or math.huge, craft.from)
		end
	end
	assert(parentEnd, "the parent craft is planned")
	assert(otherStart, "the better recipe takes over after the sub-craft credit")
	assert(parentEnd < 180, "the parent stops before its grey when the other recipe wins: " .. parentEnd)
	assert(otherStart <= parentEnd, "the better recipe starts as soon as the parent stops")
end

-- A followed route whose bolts are already made: the skill credit must not survive the advance without them.
do
	local made = Tailoring(18, 43)
	local madeNs = made.ns
	made.bags[2996] = 9
	made.professions[1].rank = 27
	made.Fire("SKILL_LINES_CHANGED")
	made.Fire("BAG_UPDATE_DELAYED")
	made.Advance(0)
	local madePlan = madeNs.PlanRoute(madeNs.RouteProfessions()[TAILORING])
	local first = madePlan.crafts[1]
	local toMake = 0
	for _, sub in ipairs(SameProfessionSubs(madeNs, TAILORING, first)) do
		toMake = toMake + sub.crafts
	end
	equal(StepStart(first), 27, "the first step starts at the real skill")
	assert((first.subcraftSkill or 0) <= toMake, "no more credit than the sub-crafts still to make")
	assert(CreditCovered(madeNs, madePlan.profession, first), "the credit is covered by the sub-crafts to make")
end

-- A small Engineering profession: PARENT is made from MAKER's intermediate.
local function Pinned(skill, parentThresholds, yield, target, extra)
	local ENGINEERING, PARENT, MAKER, OTHER = 202, 3949, 3956, 3999
	local function Recipe(reagent, item, quantity)
		return {
			skillLine = ENGINEERING,
			reagents = { { itemID = reagent, quantity = 1 } },
			output = { itemID = item, quantity = quantity },
		}
	end
	local data = {
		Thresholds = { [PARENT] = parentThresholds, [MAKER] = { 1, 200, 210, 220 }, [OTHER] = extra },
		RecipeData = {
			[PARENT] = Recipe(9702, 9701, 1),
			[MAKER] = Recipe(9703, 9702, yield),
			[OTHER] = extra and Recipe(9710, 9711, 1),
		},
		VendorPrices = { [9703] = 10, [9710] = 5 },
		ItemSellPrices = {},
		TrainerFees = {},
		TrainerRanks = { [ENGINEERING] = { { 150, 450, 50, 10 } } },
		GatheredBy = {},
		LootedFrom = {},
	}
	local pinnedClient = Client.load({ auctionator = false, data = data })
	pinnedClient.level = 60
	pinnedClient.professions = { { name = "Engineering", id = ENGINEERING, rank = skill, max = 75 } }
	for recipeID in pairs(data.RecipeData) do
		pinnedClient.spells[recipeID], pinnedClient.known[recipeID] = "Recipe " .. recipeID, true
	end
	for itemID = 9701, 9711 do
		pinnedClient.items[itemID] = { name = "Item " .. itemID, sell = 0 }
	end
	pinnedClient.ns.db.routeTargets[ENGINEERING] = target
	pinnedClient.ns.Changed("target")
	if extra then
		pinnedClient.ns.SetPinned(PARENT, true)
	end
	return pinnedClient.ns, pinnedClient.ns.PlanRoute(pinnedClient.ns.RouteProfessions()[ENGINEERING])
end

-- Sub-craft points never carry a step past its recipe's grey skill.
for _, skill in ipairs({ 50, 56, 60, 63 }) do
	local rankNs, pinned = Pinned(skill, { 1, 45, 55, 65 }, 1, 100, { 65, 200, 210, 220 })
	for _, craft in ipairs(pinned.crafts) do
		local thresholds = rankNs.Model.Get(craft.recipeID)
		assert(craft.to <= thresholds[4], "step ends at " .. craft.to .. " past grey " .. thresholds[4])
		assert(rankNs.Model.CompletionChance(thresholds, craft.from, craft.to, 1, craft.crafts) > 0, "step is walkable")
		assert(CreditCovered(rankNs, pinned.profession, craft), "credit is covered at the route confidence")
	end
end

-- Either side of a rank, a step is credited only the points its own sub-crafts give at the route confidence.
for _, yield in ipairs({ 1, 2, 3 }) do
	local splitNs, split = Pinned(1, { 1, 200, 210, 220 }, yield, 90)
	for _, craft in ipairs(split.crafts) do
		local made = 0
		for _, sub in ipairs(SameProfessionSubs(splitNs, split.profession.skillLine, craft)) do
			made = made + sub.crafts
		end
		assert(
			(craft.subcraftSkill or 0) <= made,
			"credit " .. (craft.subcraftSkill or 0) .. " from " .. made .. " crafts"
		)
		assert(CreditCovered(splitNs, split.profession, craft), "credit is what the sub-crafts cover at 95%")
		assert(StepStart(craft) - split.profession.modifier >= 50 or craft.to <= 75, "no step spans the untrained rank")
	end
end

-- Issue #1296 d: Tailoring 119 to 137 under a 150 cap with White Woolen Dress known, its Bolt maker usable and
-- the other recipes skipped, stays one step and is not split at the rank threshold.
do
	local DRESS, MAKER = 8467, 2964
	local dressClient = Client.load({
		auctionator = false,
		saved = { vendor = { [2321] = 100, [2324] = 10, [2997] = 100, [2592] = 10 } },
	})
	dressClient.level = 60
	dressClient.professions = { { name = "Tailoring", id = TAILORING, rank = 119, max = 150 } }
	local dressNs = dressClient.ns
	dressClient.spells[DRESS], dressClient.spells[MAKER] = "White Woolen Dress", "Bolt of Woolen Cloth"
	dressClient.known[DRESS], dressClient.known[MAKER] = true, true
	for recipeID, recipe in pairs(dressNs.RecipeData) do
		if recipe.skillLine == TAILORING and recipeID ~= DRESS and recipeID ~= MAKER then
			dressNs.SetSkipped(recipeID, true)
		end
	end
	dressNs.db.routeTargets[TAILORING] = 137
	dressNs.Changed("target")
	local dressPlan = dressNs.PlanRoute(dressNs.RouteProfessions()[TAILORING])
	equal(dressPlan.reached, 137, "the Dress route reaches 137")
	equal(#dressPlan.crafts, 1, "the Dress route has one step and is not split")
	equal(#dressPlan.ranks, 0, "no rank is trained on the way")
	local craft = dressPlan.crafts[1]
	equal(craft.recipeID, DRESS, "the step is White Woolen Dress")
	equal(craft.subcraftSkill, nil, "the grey Bolt maker credits no points")
	equal(StepStart(craft), 119, "the step starts at the real skill")
	equal(craft.to, 137, "and ends at the target")
	assert(dressPlan.completion >= dressNs.Model.ROUTE_CONFIDENCE - 1e-9, "the step covers its range at 95%")
end

-- Making the bolts the route asked for keeps the route and its shopping target.
do
	local rolling, first = Tailoring(18)
	local rollingNs = rolling.ns
	local target = first.target
	rolling.bags[2996] = 8
	rolling.professions[1].rank = 26
	rolling.Fire("SKILL_LINES_CHANGED")
	rolling.Fire("BAG_UPDATE_DELAYED")
	rolling.Advance(0)
	local followed = rollingNs.PlanRoute(rollingNs.RouteProfessions()[TAILORING])
	equal(followed.target, target, "the followed route keeps its target once the first bolts are made")
end

-- Issue #1296 a: a new target after a bag change is planned afresh and follows the new target, never the kept
-- route, and a further bag event or a profession modifier change does not restore the old target.
local function AssertNewTarget(nextTarget, modifier)
	local client, first = Tailoring(18, 43)
	local nodeNs = client.ns
	assert(first.target == 43, "the fixture starts at target 43")
	client.bags[2996] = 500
	client.Fire("BAG_UPDATE_DELAYED")
	client.Advance(0)
	nodeNs.db.routeTargets[TAILORING] = nextTarget
	nodeNs.Changed("target")
	if modifier then
		client.professions[1].modifier = modifier
		client.Fire("SKILL_LINES_CHANGED")
		client.Advance(0)
	end
	local after = nodeNs.PlanRoute(nodeNs.RouteProfessions()[TAILORING])
	equal(after.target, nextTarget, "a new target after a bag change is planned: " .. nextTarget)
	if modifier then
		equal(after.profession.modifier, modifier, "the new modifier is planned too")
	end
	client.Fire("BAG_UPDATE_DELAYED")
	client.Advance(0)
	local again = nodeNs.PlanRoute(nodeNs.RouteProfessions()[TAILORING])
	equal(again.target, nextTarget, "and another bag event keeps the new target: " .. nextTarget)
	if modifier then
		equal(again.profession.modifier, modifier, "and the new modifier")
	end
end
AssertNewTarget(60)
AssertNewTarget(30)
AssertNewTarget(60, 10)

do
	local client, first = Tailoring(18, 43)
	local nodeNs = client.ns
	assert(first.target == 43, "the sequential fixture starts at target 43")
	client.bags[2996] = 500
	client.Fire("BAG_UPDATE_DELAYED")
	client.Advance(0)
	nodeNs.db.routeTargets[TAILORING] = 60
	nodeNs.Changed("target")
	equal(
		nodeNs.PlanRoute(nodeNs.RouteProfessions()[TAILORING]).target,
		60,
		"the target moves to 60 after the bag change"
	)
	nodeNs.db.routeTargets[TAILORING] = 30
	nodeNs.Changed("target")
	equal(nodeNs.PlanRoute(nodeNs.RouteProfessions()[TAILORING]).target, 30, "then to 30")
	client.Fire("BAG_UPDATE_DELAYED")
	client.Advance(0)
	equal(nodeNs.PlanRoute(nodeNs.RouteProfessions()[TAILORING]).target, 30, "and 30 survives another bag event")
end

-- Issue #1296 b: bolts become a cheap vendor item, so no step lists Bolt sub-crafts or credits them; every step
-- starts where the previous ends and the route still completes at the model's confidence.
do
	local priced, initial = Tailoring(18, 43)
	local pricedNs = priced.ns
	assert(initial, "the fixture plans before the price move")
	pricedNs.db.vendor[2996] = 1
	pricedNs.Changed("prices")
	local moved = pricedNs.PlanRoute(pricedNs.RouteProfessions()[TAILORING])
	equal(moved.target, 43, "the price move keeps the target")
	local previous = moved.profession.base
	for _, craft in ipairs(moved.crafts) do
		equal(craft.subcraftSkill, nil, "a step without sub-craft credit stores nil")
		equal(#SameProfessionSubs(pricedNs, TAILORING, craft), 0, "no Bolt sub-craft is listed for a bought bolt")
		equal(StepStart(craft), previous, "each step starts where the previous ends")
		previous = craft.to
	end
	equal(previous, moved.reached, "the steps reach the route's end")
	assert(moved.completion >= pricedNs.Model.ROUTE_CONFIDENCE - 1e-9, "the moved-price route completes at 95%")
	local again = pricedNs.PlanRoute(pricedNs.RouteProfessions()[TAILORING])
	assert(again.completion >= pricedNs.Model.ROUTE_CONFIDENCE - 1e-9, "a repeated ask keeps 95% completion")
	for _, craft in ipairs(again.crafts) do
		equal(craft.subcraftSkill, nil, "a repeated ask still credits no bought bolt")
	end
end

-- Issue #1296 e: a Leatherworking route followed craft by craft with random skill-ups keeps every step's
-- credit covered by its own listed sub-crafts, contiguous from the real skill, within grey and non-empty.
do
	local LW, PARENT, MAKER = 165, 9811, 9812
	local ITEM, INTERMEDIATE, RAW = 9801, 9802, 9803
	local function Recipe(reagent, item)
		return {
			skillLine = LW,
			reagents = { { itemID = reagent, quantity = 1 } },
			output = { itemID = item, quantity = 1 },
		}
	end
	local client = Client.load({
		auctionator = false,
		data = {
			Thresholds = {
				[PARENT] = { 1, 200, 210, 220 },
				[MAKER] = { 1, 15, 50, 65 },
			},
			RecipeData = {
				[PARENT] = Recipe(INTERMEDIATE, ITEM),
				[MAKER] = Recipe(RAW, INTERMEDIATE),
			},
			VendorPrices = { [RAW] = 10 },
			ItemSellPrices = {},
			TrainerFees = {},
			TrainerRanks = { [LW] = { { 150, 450, 50, 10 } } },
			GatheredBy = {},
			LootedFrom = {},
		},
	})
	client.level = 60
	client.professions = { { name = "Leatherworking", id = LW, rank = 45, max = 150 } }
	for itemID = ITEM, RAW do
		client.items[itemID] = { name = "Item " .. itemID, sell = 0 }
	end
	client.spells[PARENT], client.spells[MAKER] = "Parent", "Maker"
	client.known[PARENT], client.known[MAKER] = true, true
	client.bags[RAW] = 500
	local lwNs = client.ns
	lwNs.db.routeTargets[LW] = 60
	lwNs.Changed("target")
	local seed = 7
	local function Random(max)
		seed = (seed * 1103515245 + 12345) % 2147483648
		return math.floor(seed / 65536) % max
	end
	local crafts = 0
	local function Check(route)
		local previous = client.professions[1].rank
		for _, craft in ipairs(route.crafts) do
			local thresholds = lwNs.Model.Get(craft.recipeID)
			local credit = craft.subcraftSkill or 0
			assert(craft.to > craft.from, "no empty step")
			assert(craft.crafts > 0, "no step asks for zero crafts")
			assert(craft.to <= thresholds[4], "no step goes past grey")
			equal(StepStart(craft), previous, "each step is contiguous from the real skill")
			assert(
				credit == 0 or #SameProfessionSubs(lwNs, LW, craft) > 0,
				"step credit comes with its listed sub-crafts"
			)
			assert(CreditCovered(lwNs, route.profession, craft), "step credit is covered by its own sub-crafts")
			previous = craft.to
		end
	end
	while true do
		local route = lwNs.PlanRoute(lwNs.RouteProfessions()[LW])
		if client.professions[1].rank >= 60 then
			break
		end
		Check(route)
		local step = route.steps[1]
		local recipeID = step and (step.subcraft and step.subcraft.recipeID or step.craft and step.craft.recipeID)
		assert(recipeID, "the followed route still has a next craft")
		local recipe = lwNs.RecipeData[recipeID]
		for _, reagent in ipairs(recipe.reagents) do
			local have = client.bags[reagent.itemID] or 0
			assert(have >= reagent.quantity, "the followed craft has its reagent")
			client.bags[reagent.itemID] = have - reagent.quantity
		end
		local out = recipe.output
		client.bags[out.itemID] = (client.bags[out.itemID] or 0) + out.quantity
		local rank = client.professions[1].rank
		local thresholds = lwNs.Model.Get(recipeID)
		local chance = lwNs.Model.Chance(thresholds, rank) or 0
		if chance > 0 and Random(1000) < chance * 1000 then
			rank = math.min(client.professions[1].max, rank + (lwNs.RecipeSkillUps(recipeID) or 1))
			client.professions[1].rank = rank
			client.Fire("SKILL_LINES_CHANGED")
		end
		client.Fire("BAG_UPDATE_DELAYED")
		client.Advance(0)
		crafts = crafts + 1
		assert(crafts < 500, "the followed route reaches its target")
	end
	assert(crafts > 0, "the route crafted at least once")
end

Client.report("subcraft_skillup_spec")
