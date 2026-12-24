-- Run from the repository root: luajit tests/subcraft_skillup_spec.lua
-- Issue #1296: a route must credit the expected skill points its own sub-crafts give, so later steps start
-- higher, parent budgets only cover what the parent supplies, and steps the sub-crafts make unnecessary vanish.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local TAILORING, LEATHERWORKING = 197, 165
local LINEN, THREAD, BLEACH = 2589, 2320, 2324
local BOLT, BAG = 2963, 3755

-- Tailoring at 18 with Bolt of Linen Cloth and Linen Bag, and every other Tailoring recipe skipped so the
-- route is just these two. The old plan made the eight bolts as one step, then made 21 bolts as sub-crafts for
-- Linen Bags while the skill stayed at 26, then repeated the same two recipes for the rest of the route.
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

-- Expected points from crafting `crafts` of a recipe, at the skill where each is crafted: the route's own
-- conservative estimate used to check the gap the sub-crafts leave before their parent step.
local function ExpectedPoints(ns, recipeID, crafts, skill, target)
	local thresholds = ns.Model.Get(recipeID)
	local ups = ns.RecipeSkillUps and ns.RecipeSkillUps(recipeID) or 1
	local total = 0
	local full = math.floor(crafts)
	local fraction = crafts - full
	for index = 1, full + (fraction > 0 and 1 or 0) do
		local at = skill + math.ceil(total)
		local chance = ns.Model.Chance(thresholds, at)
		if not chance or chance <= 0 or at >= target then
			break
		end
		local gain = ns.Model.Gain(thresholds, at, ups, target - at)
		local weight = index <= full and 1 or fraction
		total = total + chance * gain * weight
	end
	return math.floor(total)
end

-- The tailoring route: the Bag step needs Bolt sub-crafts, and those alone should leave the parent at a higher
-- skill than the route's previous step ended at; the old plan started the Bag at 26 as if the bolts gave none.
local c, plan = Tailoring(18, 43)
local ns = c.ns
equal(plan.reached, 43, "the Tailoring route reaches its target")
local bagIndex
for index, craft in ipairs(plan.crafts) do
	if craft.recipeID == BAG then
		bagIndex = bagIndex or index
		local previous = plan.crafts[index - 1]
		local bolts = 0
		for _, sub in ipairs(craft.subcrafts or {}) do
			if sub.recipeID == BOLT then
				bolts = bolts + sub.crafts
			end
		end
		assert(bolts > 0, "the Linen Bag step still lists the bolts it needs")
		assert(previous, "the Bag follows the earlier step")
		assert(
			craft.from > previous.to,
			"the bolts credit skill before the Bag step: expected " .. craft.from .. " > " .. previous.to
		)
		assert(
			craft.from - previous.to <= ExpectedPoints(ns, BOLT, bolts, previous.to, plan.target),
			"the credited bolt skill-ups are never more than expected"
		)
	end
end
assert(bagIndex, "the route crafts Linen Bags")
assert(#plan.crafts <= 4, "the sub-craft skill-ups remove the skipped repeat steps: got " .. #plan.crafts)

-- Parent budgets cover only the points the parent supplies, so the whole route's parent legs still finish at
-- the model's confidence.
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
	-- The Tailoring planner uses the other profession's maker even though it is not a Tailoring recipe.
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
	local held, heldPlan = Tailoring(18, 43, function(bagClient)
		bagClient.bags[HELD_BOLT] = 500
	end)
	local heldNs = held.ns
	local craft = BagCraft(heldPlan)
	assert(craft, "the held bolts still leave a Bag step")
	equal(#(craft.subcrafts or {}), 0, "held bolts need no sub-crafts")
	equal(craft.subcraftSkill, nil, "and a fresh plan credits no bolt skill")
	assert(held and heldNs)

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
local function Engineering(skill, parentThresholds, subThresholds, extra)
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
	planNs.db.routeTargets[ENGINEERING] = 125
	planNs.Changed("target")
	return client, planNs, planNs.PlanRoute(planNs.RouteProfessions()[ENGINEERING])
end
do
	local _, planNs, route = Engineering(1, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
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
	assert(planNs)
end

-- At skill 30 under the 75 cap, the maker credit raises the parent to 75 and stops there: its crafts budget
-- must be chosen for the capped parent range, not trimmed after the old budget was made.
do
	local _, planNs, route = Engineering(30, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
	local craft = route.crafts[1]
	assert(craft, "the parent craft is planned")
	assert(craft.from <= 75, "the credited parent starts within the cap")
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

-- Skill 72 under the 75 cap: the expected maker skill pushes the parent step to start past the cap; NextCraft
-- must not show a zero-craft parent because of that.
do
	local client, planNs, route = Engineering(72, { 1, 200, 210, 220 }, { 1, 200, 210, 220 })
	client.G.Professions = {
		GetProfessionInfo = function()
			return { professionName = "Engineering", professionID = 202 }
		end,
	}
	client.G.C_TradeSkillUI.GetCraftableCount = function()
		return 99
	end
	local craft = route.crafts[1]
	assert(craft and craft.from > 75, "the fixture has a parent starting past the cap")
	local nextCraft = planNs.NextCraft(route)
	assert(nextCraft.text, "NextCraft gives an instruction")
	assert(nextCraft.text:find("Craft 0", 1, true) == nil, "NextCraft never says Craft 0x: " .. nextCraft.text)
	assert((nextCraft.planned or nextCraft.count or 0) > 0, "NextCraft asks for a real craft")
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
	for _, sub in ipairs(first.subcrafts or {}) do
		toMake = toMake + sub.crafts
	end
	equal(first.from - (first.subcraftSkill or 0), 27, "the first step starts at the real skill")
	assert((first.subcraftSkill or 0) <= toMake, "no more credit than the sub-crafts still to make")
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
	end
end

-- Either side of a rank, a step is credited only the points its own sub-crafts give.
for _, yield in ipairs({ 1, 2, 3 }) do
	local _, split = Pinned(1, { 1, 200, 210, 220 }, yield, 90)
	for _, craft in ipairs(split.crafts) do
		local made = 0
		for _, sub in ipairs(craft.subcrafts or {}) do
			made = made + sub.crafts
		end
		assert(
			(craft.subcraftSkill or 0) <= made,
			"credit " .. (craft.subcraftSkill or 0) .. " from " .. made .. " crafts"
		)
		assert(craft.from - (craft.subcraftSkill or 0) >= 50 or craft.to <= 75, "no step spans the untrained rank")
	end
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

Client.report("subcraft_skillup_spec")
