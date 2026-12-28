-- Run from the repository root: luajit tests/route_training_spec.lua
-- #1322: training while following a route keeps the route whose materials were bought.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local SKILL = 165
local FIRST, SECOND, EXTRA = 9101, 9102, 9103
local FIRST_ITEM, SECOND_ITEM, EXTRA_ITEM = 9201, 9202, 9203

-- FIRST carries 110 to 130 and SECOND, trained at 130, the rest. EXTRA is cheaper but unknown to the plan.
local function Load(options)
	local c = Client.load({
		auctionator = false,
		saved = { routeTargets = { [SKILL] = options.target }, craftValue = "none" },
		data = {
			Thresholds = {
				[FIRST] = { 100, 130, 130, 130 },
				[SECOND] = { 130, 150, 175, 200 },
				[EXTRA] = { 120, 150, 175, 200 },
			},
			RecipeData = {
				[FIRST] = { skillLine = SKILL, reagents = { { itemID = FIRST_ITEM, quantity = 1 } } },
				[SECOND] = { skillLine = SKILL, reagents = { { itemID = SECOND_ITEM, quantity = 1 } } },
				[EXTRA] = { skillLine = SKILL, reagents = { { itemID = EXTRA_ITEM, quantity = 1 } } },
			},
			TrainerFees = options.fees or { [SECOND] = { 100, 130 } },
			TrainerRanks = options.ranks or {},
			RankBooks = {},
			RankQuests = {},
			ItemSellPrices = {},
			GatheredBy = {},
			ProfessionTrainers = {},
			VendorPrices = {},
		},
	})
	c.professions = { { name = "Leatherworking", id = SKILL, rank = 2, max = 150 } }
	c.level = 20
	c.known[FIRST] = true
	for _, itemID in ipairs({ FIRST_ITEM, SECOND_ITEM, EXTRA_ITEM }) do
		c.items[itemID] = { sell = 1 }
	end
	c.ns.db.vendor[FIRST_ITEM], c.ns.db.vendor[SECOND_ITEM], c.ns.db.vendor[EXTRA_ITEM] = 20, 20, 1
	c.ns.Changed("prices")
	return c
end

local function At(base, max)
	return {
		skillLine = SKILL,
		name = "Leatherworking",
		base = base,
		modifier = 0,
		skill = base,
		max = max or 150,
		capped = false,
	}
end

local function Crafts(plan)
	local ids = {}
	for index, craft in ipairs(plan.crafts) do
		ids[index] = craft.recipeID .. ">" .. craft.to
	end
	return table.concat(ids, " ")
end

local function Buy(c, plan)
	for _, item in ipairs(c.ns.RouteReagents(plan)) do
		c.bags[item.itemID] = (c.bags[item.itemID] or 0) + item.need
	end
	c.Fire("BAG_UPDATE_DELAYED")
	c.Advance(0)
end

local function Learn(c, recipeID)
	c.known[recipeID] = true
	c.Fire("NEW_RECIPE_LEARNED", recipeID)
	c.Advance(0)
end

local RANKS = { [SKILL] = { { 225, 50, 125 } } }

-- Learns the next rank before the route's end: the rolling target must not move on, nor the recipes with it.
do
	local c = Load({ ranks = RANKS })
	local plan = c.ns.PlanRoute(At(120))
	equal(Crafts(plan), "9101>130 9102>145", "the route trains the second recipe at 130")
	Buy(c, plan)
	Learn(c, EXTRA)
	local ranked = c.ns.PlanRoute(At(126, 225))
	equal(ranked.target, 145, "a rank the route did not need keeps the batch's target")
	equal(Crafts(ranked), "9101>130 9102>145", "and the recipes its materials were bought for")
	equal(ranked.training[1].recipeID, SECOND, "the second recipe is still to train")
	Learn(c, SECOND)
	equal(Crafts(c.ns.PlanRoute(At(130, 225))), "9102>145", "training the planned recipe keeps the rest")
	equal(c.ns.PlanRoute(At(145, 225)).target, 170, "the next batch starts once this one is reached")
end

-- The same rank learned at the skill the route was planned at, and with a target the player chose.
do
	local c = Load({ ranks = RANKS, target = 145 })
	local plan = c.ns.PlanRoute(At(126))
	Buy(c, plan)
	Learn(c, EXTRA)
	equal(Crafts(c.ns.PlanRoute(At(126, 225))), Crafts(plan), "a rank learned before the first craft keeps the route")
end

-- A character level gained on the way is not a new choice of route either.
do
	local c = Load({ ranks = RANKS })
	local plan = c.ns.PlanRoute(At(120))
	Buy(c, plan)
	Learn(c, EXTRA)
	c.level = 21
	local levelled = c.ns.PlanRoute(At(126))
	equal(levelled.target, 145, "a level gained keeps the batch's target")
	equal(Crafts(levelled), "9101>130 9102>145", "and its recipes")
end

-- With no recipe learned beside it, the same ask costs no search, and what the window reads settles on that route.
do
	local c = Load({ ranks = RANKS })
	c.Fire("PLAYER_ENTERING_WORLD")
	local plan = c.ns.PlanRoute(At(120))
	Buy(c, plan)
	c.ns.PlanRoute(At(126))
	local searches, search = 0, c.ns.Model.PlanWithTraining
	c.ns.Model.PlanWithTraining = function(...)
		searches = searches + 1
		return search(...)
	end
	equal(Crafts(c.ns.PlanRoute(At(126, 225))), "9101>130 9102>145", "a rank alone keeps the route")
	c.level = 21
	c.Fire("PLAYER_LEVEL_UP", 21)
	c.Advance(0)
	local shown, pending = c.ns.TrackedPlan(At(126, 225))
	equal(Crafts(shown), "9101>130 9102>145", "the followed route stays on show after a level")
	equal(pending, true, "while its next check is queued")
	c.ns.PlanRoute(At(126, 225))
	shown, pending = c.ns.TrackedPlan(At(126, 225))
	equal(Crafts(shown), "9101>130 9102>145", "and is the route the check settles on")
	equal(pending, false, "with nothing left to plan")
	equal(searches, 0, "and no search of every recipe")
end

-- A route that stopped short for a recipe above the character's level goes on once that level is reached.
do
	local c = Load({ target = 145, fees = { [SECOND] = { 100, 130, [4] = 35 } } })
	equal(c.ns.PlanRoute(At(120)).reached, 130, "the route stops where only a level 35 recipe goes on")
	c.level = 35
	equal(Crafts(c.ns.PlanRoute(At(120))), "9101>130 9102>145", "at level 35 it goes on")
end

-- Asking for another target still plans another route.
do
	local c = Load({ target = 145, ranks = RANKS })
	Buy(c, c.ns.PlanRoute(At(120)))
	Learn(c, EXTRA)
	c.ns.db.routeTargets[SKILL] = 160
	equal(c.ns.PlanRoute(At(126, 225)).reached, 160, "a target the player changes is a new route")
end

Client.report("route_training_spec")
