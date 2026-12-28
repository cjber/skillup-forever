-- Run from the repository root: luajit tests/leatherworking_route_spec.lua
-- Issue #394: a Leatherworking route from 35 to 100 leaned on one low-tier pattern because the higher-tier
-- recipes' reagents had no price, so its reagent totals looked farmable when they were not.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local LEATHERWORKING = 165
local LIGHT_LEATHER, COARSE_LEATHER, COARSE_THREAD, FINE_THREAD, CURED_LIGHT_HIDE = 2318, 2319, 2320, 2321, 4231
local HANDSTITCHED_BOOTS, HANDSTITCHED_PANTS, FINE_BOOTS, FINE_CLOAK, EMBOSSED_VEST, TOUGHENED_ARMOR =
	2149, 2153, 2158, 2159, 2160, 2166

local REPRODUCTION = { HANDSTITCHED_BOOTS, HANDSTITCHED_PANTS, FINE_BOOTS, FINE_CLOAK, EMBOSSED_VEST, TOUGHENED_ARMOR }

local function Loaded(prices, max, known)
	max = max or 75
	known = known or REPRODUCTION
	local c = Client.load({ auctionator = false })
	c.level = 60
	c.player.faction = "Alliance"
	c.professions = { { name = "Leatherworking", id = LEATHERWORKING, rank = 1, max = max } }
	for _, recipeID in ipairs(known) do
		c.known[recipeID] = true
	end
	for itemID, price in pairs(prices) do
		c.ns.db.vendor[itemID] = price
	end
	c.ns.Changed("prices")
	return c
end

local function Leatherworking(max)
	return {
		skillLine = LEATHERWORKING,
		name = "Leatherworking",
		base = 35,
		modifier = 0,
		skill = 35,
		max = max or 75,
		capped = false,
	}
end

local function Plan(c, max)
	c.ns.db.routeTargets[LEATHERWORKING] = 100
	c.ns.Changed("target")
	return c.ns.PlanRoute(Leatherworking(max))
end

local function Reagent(items, itemID)
	for _, item in ipairs(items) do
		if item.itemID == itemID then
			return item
		end
	end
end

-- Fully priced, the reproduction's recipes all known: the higher-tier Toughened Leather Armor carries the
-- whole 35 to 100 route, so the totals are its reagents alone and no recipe is left out (#394).
local fully = Loaded({
	[LIGHT_LEATHER] = 1000,
	[COARSE_LEATHER] = 1,
	[COARSE_THREAD] = 1,
	[FINE_THREAD] = 1,
	[CURED_LIGHT_HIDE] = 1,
}, 150)
local fullPlan = Plan(fully, 150)
equal(fullPlan.target, 100, "the requested target")
equal(fullPlan.reached, 100, "a fully priced route reaches it")
equal(fullPlan.unpriced, 0, "with every recipe planned")
equal(#fullPlan.crafts, 1, "a fully priced route is a single craft row")
equal(fullPlan.crafts[1] and fullPlan.crafts[1].recipeID, TOUGHENED_ARMOR, "on the higher-tier pattern")
local fullReagents = fully.ns.RouteReagents(fullPlan)
local coarse = Reagent(fullReagents, COARSE_LEATHER)
local fine = Reagent(fullReagents, FINE_THREAD)
local hide = Reagent(fullReagents, CURED_LIGHT_HIDE)
equal(coarse and coarse.need, 650, "with 650 Coarse Leather")
equal(fine and fine.need, 130, "130 Fine Thread")
equal(hide and hide.need, 130, "and 130 Cured Light Hide")
equal(Reagent(fullReagents, LIGHT_LEATHER), nil, "and no Light Leather")
equal(fully.ns.RouteNotice(fullPlan), nil, "a fully priced route never leans on one reagent")

-- The reproduction's case: the higher tier's Coarse Leather and Cured Light Hide are unpriced, so its recipe
-- is left out and the route falls back to the Light Leather patterns (#394).
local partly = Loaded({
	[LIGHT_LEATHER] = 1,
	[COARSE_THREAD] = 1,
})
local partPlan = Plan(partly)
equal(partPlan.unpriced > 0, true, "an unpriced higher tier leaves recipes out")
local partNotice = partly.ns.RouteNotice(partPlan)
equal(partNotice ~= nil, true, "a route mostly one reagent while recipes are left out warns")
equal(partNotice and partNotice.itemID, LIGHT_LEATHER, "that it is mostly Light Leather")
equal(partNotice and partNotice.recipes, partPlan.unpriced, "and how many recipes are left out")
local partDominant = partly.ns.DominantReagent(partPlan)
equal(partDominant and partDominant.itemID, LIGHT_LEATHER, "the reagent the route leans on is Light Leather")
equal(partDominant and partDominant.share >= 0.5, true, "and it is at least half the route's reagent units")

-- A spread-out route, every reagent priced: no single reagent carries it, so there is no notice (#394).
-- Both leathers cost the same, so the route has no cheap leather to lean on: with Coarse Leather nearly free,
-- Gray Leather Boots (trainer, 35; #124) would carry it on Coarse Leather alone.
local spread = Loaded(
	{ [LIGHT_LEATHER] = 100, [COARSE_LEATHER] = 100, [COARSE_THREAD] = 1, [FINE_THREAD] = 1, [CURED_LIGHT_HIDE] = 1 },
	150,
	{ HANDSTITCHED_BOOTS }
)
local spreadPlan = Plan(spread, 150)
equal(spreadPlan.reached, 100, "a fully priced spread-out route reaches the target")
equal(spreadPlan.unpriced, 0, "with every recipe planned")
local spreadDominant = spread.ns.DominantReagent(spreadPlan)
equal(spreadDominant ~= nil, true, "the route still has a largest reagent")
equal(spreadDominant and spreadDominant.share < 0.5, true, "but it is less than half the route")
equal(spread.ns.RouteNotice(spreadPlan), nil, "a spread-out route never produces a notice")

-- Issue #1327: a multi-point profitable segment must not charge reagents for the crafts its points need.
local NIGHTSCAPE_PANTS, BIG_VOODOO_PANTS = 10548, 10560
local EXPERT_KNOWN = { 10507, 10511, 14930 }
local EXPERT_AUCTION = {
	[4304] = 456,
	[4291] = 439,
	[8343] = 1737,
	[8167] = 418,
	[8151] = 150,
	[8152] = 598,
	[8189] = 11030,
	[8386] = 2500,
	[8389] = 1399,
}

local function CraftOf(plan, recipeID)
	for _, craft in ipairs(plan.crafts) do
		if craft.recipeID == recipeID then
			return craft
		end
	end
end

local function UsesRecipe(plan, recipeID)
	return CraftOf(plan, recipeID) ~= nil
end

local function ExpertPlan(craftValue, pinned)
	local c = Client.load({})
	c.level = 55
	c.player.faction = "Alliance"
	c.professions = { { name = "Leatherworking", id = LEATHERWORKING, rank = 201, max = 225 } }
	for _, recipeID in ipairs(EXPERT_KNOWN) do
		c.known[recipeID] = true
	end
	for itemID, price in pairs(EXPERT_AUCTION) do
		c.auction[itemID] = price
	end
	c.ns.db.craftValue = craftValue
	c.ns.db.routeTargets[LEATHERWORKING] = 225
	for _, recipeID in ipairs(pinned or {}) do
		c.ns.SetPinned(recipeID, true)
	end
	c.ns.Changed("prices")
	c.ns.Changed("settings")
	local plan = c.ns.PlanRoute(c.ns.RouteProfessions()[LEATHERWORKING])
	return plan, c.ns.PlanMoney(plan)
end

local vendorPlan, vendorMoney = ExpertPlan("vendor")
local pinnedPlan, pinnedMoney = ExpertPlan("vendor", { 10507, NIGHTSCAPE_PANTS })
equal(vendorPlan.reached, 225, "unpinned vendor route reaches 225")
equal(UsesRecipe(vendorPlan, NIGHTSCAPE_PANTS), true, "unpinned vendor route uses Nightscape Pants")
equal(UsesRecipe(vendorPlan, BIG_VOODOO_PANTS), false, "unpinned vendor route avoids Big Voodoo Pants")
equal(
	vendorMoney.buy + vendorMoney.fees - vendorMoney.sells <= pinnedMoney.buy + pinnedMoney.fees - pinnedMoney.sells,
	true,
	"unpinned vendor route net is no worse than the pinned route's"
)
equal(pinnedPlan.reached, 225, "pinned vendor route reaches 225")
equal(UsesRecipe(pinnedPlan, 10507), true, "pinning a recipe still keeps it on the route")
local pinnedPants = CraftOf(pinnedPlan, NIGHTSCAPE_PANTS)
equal(pinnedPants and pinnedPants.from, 210, "pinned Nightscape Pants starts at 210")
equal(pinnedPants and pinnedPants.to, 225, "pinned Nightscape Pants reaches 225")

local auctionPlan = ExpertPlan("auction")
equal(auctionPlan.reached, 225, "auction resale route reaches 225")
equal(UsesRecipe(auctionPlan, NIGHTSCAPE_PANTS), true, "auction resale route uses Nightscape Pants")
equal(UsesRecipe(auctionPlan, BIG_VOODOO_PANTS), false, "auction resale route avoids Big Voodoo Pants")

local noValuePlan, noValueMoney = ExpertPlan("none")
equal(noValuePlan.reached, 225, "route with resale off reaches 225")
equal(noValueMoney.sells, 0, "route with resale off counts no craft sales")

Client.report("leatherworking_route_spec")
