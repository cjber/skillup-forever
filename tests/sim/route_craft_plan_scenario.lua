-- luacheck: read globals scenario ADDON
-- #1309: with more bars in the bags than the route's step asks for, no click on the route's Craft button crafts past
-- the plan, whether Shift is held or the game's quantity box holds a larger number.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

-- Copper bars, weak flux, linen cloth and a blacksmith hammer: what a Copper Mace takes.
local RECIPE_ITEMS = { [2840] = true, [2880] = true, [2589] = true, [5956] = true }

guarded("The route's Craft button never crafts past the plan", { addons = ForeverCore.addons() }, function(sim, probe)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 30,
			max = 75,
			categories = { { id = 1, name = "Weapons" } },
			recipes = {
				{
					id = 2737,
					name = "Copper Mace",
					category = 1,
					itemID = 2844,
					reagents = { { 2840, 6 }, { 2880, 1 }, { 2589, 2 } },
				},
			},
		},
	}
	local recipeInfo = sim.impl["C_TradeSkillUI.GetRecipeInfo"]
	sim.impl["C_TradeSkillUI.GetRecipeInfo"] = function(recipeID)
		local info = recipeInfo(recipeID)
		if info and recipeID == 2737 then
			info.canCreateMultiple = true
		end
		return info
	end
	local itemCount = sim.impl["C_Item.GetItemCount"]
	sim.impl["C_Item.GetItemCount"] = function(itemID, ...)
		return RECIPE_ITEMS[itemID] and 500 or itemCount(itemID, ...)
	end
	sim.impl["C_TradeSkillUI.GetCraftableCount"] = function()
		return 500
	end
	sim.impl["C_SpellBook.IsSpellKnown"] = function(spellID)
		return spellID == 2737
	end
	sim:login({
		savedVariables = { SkillUpForeverDB = { routeTargets = { [164] = 40 } } },
	})
	local crafted
	sim.impl["C_TradeSkillUI.CraftRecipe"] = function(recipeID, quantity)
		assert(recipeID == 2737 and sim.taint.current == nil, "Copper Mace is crafted securely")
		crafted = quantity
	end
	local frame = sim:openProfessions(164)
	sim:tick(0.3)
	sim:input(function()
		sim.G.ForeverCore.ProfessionTabs.Select("skillup")
	end)
	sim:tick(1)
	local function Find(region)
		for _, child in ipairs({ region:GetChildren() }) do
			local found = child.Craft and child.RouteList and child or Find(child)
			if found then
				return found
			end
		end
	end
	local routePage = assert(Find(frame), "the route page exists")
	local craft, countBox = routePage.Craft, routePage.CraftCount
	assert(craft:IsVisible() and craft:IsEnabled(), "the route's Craft button is ready: " .. tostring(craft.reason))
	assert(craft.planned < 500, "the bags hold more than the plan asks for")
	local box = frame.CraftingPage.CreateMultipleInputBox
	local function EnterQuantity(quantity)
		sim:input(function()
			sim.G.ForeverCore.ProfessionTabs.ShowNative()
		end)
		sim:tick(0.3)
		sim:input(function()
			box:SetValue(quantity)
		end)
		sim:input(function()
			sim.G.ForeverCore.ProfessionTabs.Select("skillup")
		end)
		sim:tick(1)
		assert(box:GetValue() == quantity, "the game's quantity box keeps the player's number")
	end
	local function Click(name, shift)
		crafted = nil
		sim.modifiers.shift = shift
		probe(name, function()
			-- ActionButtonUseKeyDown is on by default, so a secure button acts on the press, not the release.
			sim:input(function()
				craft:Click("LeftButton", true)
			end)
		end)
		sim.modifiers.shift = false
		sim:tick(0.3)
		return crafted
	end
	local planned = craft.planned
	local oneOfPlan = ("1 of %d"):format(planned)
	local function Shows(text)
		assert(countBox:GetText() == text, ("expected count box %q, got %q"):format(text, countBox:GetText()))
	end
	Shows(oneOfPlan)
	for _, shift in ipairs({ false, true }) do
		local made = Click(shift and "route Shift-click" or "route click", shift)
		assert(made == 1, ("%s crafted, the plan asks for %d"):format(tostring(made), planned))
	end
	EnterQuantity(planned)
	assert(craft.clickCount == planned, "the tooltip says a click makes the planned count")
	Shows(tostring(planned))
	assert(Click("route click for the planned count") == planned, "one click crafts the planned count")
	EnterQuantity(planned + 15)
	Shows(tostring(planned))
	assert(Click("route click past the plan") == nil, "a number past the plan crafts nothing")
	assert(craft.reason:find(tostring(planned + 15), 1, true), "and the tooltip says why")
	EnterQuantity(1)
	Shows(oneOfPlan)
	assert(Click("route click after lowering it") == 1, "lowering the number brings the button back")
	sim:closeProfessions()
end)
