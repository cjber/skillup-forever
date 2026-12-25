-- Run from the repository root: luajit tests/held_worth_spec.lua
-- #1310: a held reagent costs what selling it would bring, so an Elemental Earth in the bags does not make the
-- Earthen Vest look cheaper than an Azure Silk Vest whose silk has to be bought.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local TAILORING = 197
local BOLT, THREAD, BLUE_DYE, ELEMENTAL_EARTH = 4305, 2321, 6260, 7067
local SILK, BOLT_RECIPE = 4306, 3839
local AZURE, EARTHEN = 3859, 8764

-- The reported bags at Tailoring 135: 13 bolts, 16 Blue Dye and one Elemental Earth.
local function Load(elementalPrice)
	local c = Client.load({
		auctionator = false,
		saved = {
			routeTargets = { [TAILORING] = 140 },
			craftValue = "none",
			vendor = { [BOLT] = 750, [THREAD] = 100, [BLUE_DYE] = 50, [ELEMENTAL_EARTH] = elementalPrice },
		},
		data = { TrainerFees = {}, TrainerRanks = {}, RankBooks = {}, RankQuests = {}, RecipeScrolls = {} },
	})
	c.level = 30
	c.professions = { { name = "Tailoring", id = TAILORING, rank = 135, max = 150 } }
	c.known[AZURE], c.known[EARTHEN] = true, true
	c.items[BOLT], c.items[THREAD], c.items[BLUE_DYE] = { sell = 600 }, { sell = 25 }, { sell = 12 }
	c.items[ELEMENTAL_EARTH] = { sell = elementalPrice }
	c.bags = { [BOLT] = 13, [THREAD] = 10, [BLUE_DYE] = 16, [ELEMENTAL_EARTH] = 1 }
	c.Fire("BAG_UPDATE_DELAYED")
	c.Advance(0)
	return c
end

local function Plan(c)
	return c.ns.PlanRoute(c.ns.RouteProfessions()[TAILORING])
end

local function Uses(plan, recipeID)
	for _, craft in ipairs(plan.crafts) do
		if craft.recipeID == recipeID then
			return true
		end
	end
	return false
end

local dear = Plan(Load(16500))
equal(Uses(dear, EARTHEN), false, "a held Elemental Earth worth 1g65s is not spent on a point an Azure Silk Vest gives")
equal(dear.crafts[1].recipeID, AZURE, "the route crafts the Azure Silk Vest")
equal(dear.crafts[1].held, true, "still from the bolts in the bags")

-- Worth little, the same held reagent is used: its vest needs fewer bolts.
local c = Load(100)
local cheap = Plan(c)
equal(cheap.crafts[1].recipeID, EARTHEN, "a held Elemental Earth worth a silver is used")

-- #1127: the route being followed already counts on that copy, so a price rise does not take it off a replan.
c.ns.db.vendor[ELEMENTAL_EARTH] = 16500
c.items[ELEMENTAL_EARTH].sell = 16500
c.ns.Changed("prices")
c.ns.Changed("replan")
equal(Uses(Plan(c), EARTHEN), true, "a replan keeps a held reagent the followed route uses")

-- So do bolts already sewn for it, though the player's own recipe could make more of them.
local sewn = Load(16500)
sewn.known[BOLT_RECIPE] = true
sewn.ns.db.vendor[SILK] = 170
sewn.items[SILK] = { sell = 150 }
sewn.bags = { [BOLT] = 60, [THREAD] = 40, [BLUE_DYE] = 60, [ELEMENTAL_EARTH] = 1 }
sewn.Fire("BAG_UPDATE_DELAYED")
sewn.Advance(0)
sewn.ns.Changed("prices")
sewn.ns.Changed("replan")
equal(Plan(sewn).crafts[1].recipeID, AZURE, "the route sews Azure Silk Vests from held bolts")
sewn.ns.db.vendor[BOLT], sewn.ns.db.vendor[SILK] = 40000, 10000
sewn.items[BOLT].sell, sewn.items[SILK].sell = 40000, 9000
sewn.ns.Changed("prices")
sewn.ns.Changed("replan")
equal(Uses(Plan(sewn), EARTHEN), false, "a replan keeps the held bolts the followed route uses")

-- The same choice when the bolts still have to be made from held cloth, which prices the vest through its sub-crafts.
local function FromCloth(elementalPrice)
	local cloth = Load(elementalPrice)
	cloth.known[BOLT_RECIPE] = true
	cloth.ns.db.vendor[SILK] = 170
	cloth.items[SILK] = { sell = 150 }
	cloth.bags = { [SILK] = 60, [THREAD] = 10, [BLUE_DYE] = 16, [ELEMENTAL_EARTH] = 1 }
	cloth.Fire("BAG_UPDATE_DELAYED")
	cloth.Advance(0)
	cloth.ns.Changed("prices")
	cloth.ns.Changed("replan")
	return Plan(cloth)
end
equal(Uses(FromCloth(16500), EARTHEN), false, "a dear held reagent counts beside sub-crafts from held cloth")
equal(Uses(FromCloth(100), EARTHEN), true, "a cheap one is still used beside them")

-- A free gathered material stays free in the bags too.
local gathered = Load(16500)
gathered.ns.GatheredBy[ELEMENTAL_EARTH] = 186
gathered.professions[2] = { name = "Mining", id = 186, rank = 150, max = 150 }
gathered.ns.db.valueGathered = false
gathered.ns.SetCollectMode("gather")
gathered.ns.Changed("skill")
gathered.ns.Changed("prices")
gathered.ns.Changed("replan")
equal(gathered.ns.HeldWorth(ELEMENTAL_EARTH), 0, "a material that costs nothing to gather costs nothing to use")

Client.report("held_worth_spec")
