-- luacheck: read globals scenario ADDON
-- #674: the selected recipe's skill band is drawn in the details pane. On a recipe with no description it sat
-- over the lower half of the recipe icon and ran its "You" line into the client's Reagents header. The band now
-- anchors to the client's own recipe name and reagent header frames, so it clears both. This walks the player's
-- way there (open the Professions window on a recipe with no description) and measures the real frames under
-- Blizzard's UI source.
local ForeverCore = dofile("tests/forever_core.lua")

scenario("The selected recipe's skill band clears the recipe icon and the Reagents header", {
	addons = ForeverCore.addons(),
}, function(sim)
	sim.world.professions = {
		{
			skillLineID = 197,
			name = "Tailoring",
			skill = 93,
			max = 150,
			categories = { { id = 1, name = "Cloth" } },
			recipes = {
				{
					id = 12079,
					name = "Double-Stitched Woolen Shoulders",
					category = 1,
					itemID = 7048,
					reagents = { { 4338, 3 }, { 10290, 1 } },
				},
			},
		},
	}
	sim:login()
	local ns
	for _, entry in ipairs(sim.loader.addons) do
		if entry.name == ADDON then
			ns = entry.ns
		end
	end
	assert(ns, "the full addon namespace loaded")

	local frame = sim:openProfessions(197)
	local form = frame.CraftingPage.SchematicForm
	local band
	local function find(child)
		if child.bar ~= nil and child.form ~= nil then
			band = child
			return
		end
		for _, grandchild in ipairs({ child:GetChildren() }) do
			find(grandchild)
		end
	end
	find(frame.CraftingPage)
	assert(band, "the selected recipe's band is attached to the crafting page")
	assert(band:IsShown(), "the band draws for a recipe with no description")
	assert((form.Description:GetText() or "") == "", "the recipe in this report has no native description")

	-- The two frames the report saw it cover: the recipe's icon above it and the client's Reagents header below.
	local icon, reagents = form.OutputIcon, form.Reagents
	assert(icon and reagents, "the client laid out the icon and the Reagents header")
	assert(
		band:GetLeft() >= icon:GetRight(),
		"the band starts to the right of the recipe icon: " .. band:GetLeft() .. " < " .. icon:GetRight()
	)
	assert(
		band:GetTop() <= form.OutputText:GetBottom(),
		"the band sits under the recipe's name, not over it: " .. band:GetTop() .. " > " .. form.OutputText:GetBottom()
	)
	assert(
		band:GetBottom() > reagents:GetTop(),
		"the band clears the Reagents header: " .. band:GetBottom() .. " <= " .. reagents:GetTop()
	)
	assert(
		band.bar.you:GetBottom() > reagents:GetTop(),
		"the 'You' line clears the Reagents header: " .. band.bar.you:GetBottom() .. " <= " .. reagents:GetTop()
	)
	assert(band:GetRight() <= form:GetRight(), "the band stays inside the details pane")
	assert(band.bar.you:GetText() == "You: 93", "the band names the player's skill")

	sim:closeProfessions()
	local visibleOnOpen
	frame:HookScript("OnShow", function()
		visibleOnOpen = band:IsVisible()
	end)
	sim:openProfessions(197)
	assert(visibleOnOpen == false, "the previous band stays hidden until the reopened pane is laid out")
	assert(band:IsVisible(), "the current band draws after the reopened pane is laid out")
end)

-- #1302: the client writes a recipe's description after it announces the selection, so the band must be placed from the
-- pane it ends up with, not the one the last recipe left. A description takes the band's place under the name, so the
-- band goes along the pane's bottom, which is where every enchant (a description, a rod and a target slot) shows it.
local DESCRIBED, PLAIN, ENCHANT, OTHER_ENCHANT = 2964, 12079, 7426, 7771

local function Band(form)
	for _, child in ipairs({ form:GetChildren() }) do
		if child.bar ~= nil and child.form ~= nil then
			return child
		end
	end
end

local function AssertClear(form, band, label)
	assert(band:IsVisible(), label .. ": the band shows")
	local function Clear(region, name)
		if region:IsShown() then
			assert(
				band:GetBottom() >= region:GetTop() or band:GetTop() <= region:GetBottom(),
				("%s: the band clears the %s"):format(label, name)
			)
		end
	end
	Clear(form.OutputText, "name")
	Clear(form.RequiredTools, "tool line")
	Clear(form.Description, "description")
	Clear(form.Reagents, "reagents")
	Clear(form.OptionalReagents, "enchant's target")
	Clear(form.TrackRecipeCheckbox, "Track Recipe checkbox")
	assert(band:GetBottom() >= form:GetBottom(), label .. ": the band stays inside the details pane")
end

-- SkillUp's own search row along the bottom of the crafting page, by the auction house.
local function AuctionRow(form)
	for _, child in ipairs({ form:GetParent():GetChildren() }) do
		if child.Search and child.Count and child.PriceRoute then
			return child
		end
	end
end

local function OpenAndClick(sim, profession, descriptions, tools)
	sim.world.professions = { profession }
	sim:login()
	sim.impl["C_TradeSkillUI.GetRecipeDescription"] = function(recipeID)
		return descriptions[recipeID] or ""
	end
	sim.impl["C_TradeSkillUI.GetRecipeRequirements"] = function()
		return tools
	end
	-- An enchant makes no item and has a slot for its target. The sim reports item 0, where the pane's setup stops.
	local schematic = sim.impl["C_TradeSkillUI.GetRecipeSchematic"]
	sim.impl["C_TradeSkillUI.GetRecipeSchematic"] = function(...)
		local result = schematic(...)
		if result and result.outputItemID == 0 then
			result.outputItemID, result.recipeType = nil, sim.G.Enum.TradeskillRecipeType.Enchant
		end
		return result
	end
	local form = sim:openProfessions(profession.skillLineID).CraftingPage.SchematicForm
	sim:advance(0.3)
	local band = assert(Band(form), "the band is attached to the details pane")
	AssertClear(form, band, "on open")
	for _ = 1, 2 do
		for _, recipe in ipairs(profession.recipes) do
			for _, row in ipairs(sim:recipeRows()) do
				if row.recipeInfo.recipeID == recipe.id then
					sim:click(row.frame)
					sim:advance(0.3)
					break
				end
			end
			assert(form:GetRecipeInfo().recipeID == recipe.id, recipe.name .. " is selected")
			AssertClear(form, band, recipe.name)
		end
	end
	return form, band
end

scenario("The skill band follows each selected recipe, with or without a description", {
	addons = ForeverCore.addons(),
}, function(sim)
	OpenAndClick(sim, {
		skillLineID = 197,
		name = "Tailoring",
		skill = 93,
		max = 150,
		categories = { { id = 1, name = "Cloth" } },
		recipes = {
			{ id = DESCRIBED, name = "Bolt of Woolen Cloth", category = 1, itemID = 4303, reagents = { { 2592, 3 } } },
			{
				id = PLAIN,
				name = "Double-Stitched Woolen Shoulders",
				category = 1,
				itemID = 7048,
				reagents = { { 4338, 3 }, { 10290, 1 } },
			},
		},
	}, { [DESCRIBED] = "A bolt of woolen cloth." }, {})
	sim:closeProfessions()
	sim:expectNoErrors(ADDON)
end)

scenario("Enchanting recipes, with a description and a rod, show the skill band", {
	addons = ForeverCore.addons(),
}, function(sim)
	OpenAndClick(sim, {
		skillLineID = 333,
		name = "Enchanting",
		skill = 40,
		max = 75,
		categories = { { id = 1, name = "Enchants" } },
		recipes = {
			{
				id = ENCHANT,
				name = "Enchant Chest - Minor Absorption",
				category = 1,
				reagents = { { 10940, 2 }, { 10938, 1 } },
			},
			{
				id = OTHER_ENCHANT,
				name = "Enchant Cloak - Minor Protection",
				category = 1,
				reagents = { { 10940, 3 } },
			},
		},
	}, {
		[ENCHANT] = "Permanently enchant a chest to have a 2% chance per hit of giving you 10 points of damage absorption.",
		[OTHER_ENCHANT] = "Permanently enchant a cloak to provide 10 additional armor.",
	}, { { name = "Runed Copper Rod", met = true } })
	sim:closeProfessions()
	sim:expectNoErrors(ADDON)
end)

scenario("A described recipe's skill band clears SkillUp's search row at the auction house", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	local form, band = OpenAndClick(sim, {
		skillLineID = 197,
		name = "Tailoring",
		skill = 93,
		max = 150,
		categories = { { id = 1, name = "Cloth" } },
		recipes = {
			{ id = DESCRIBED, name = "Bolt of Woolen Cloth", category = 1, itemID = 4303, reagents = { { 2592, 3 } } },
		},
	}, { [DESCRIBED] = "A bolt of woolen cloth." }, {})
	local bottom = band:GetBottom()
	-- The category menu needs names from the engine before the auction house can load.
	for _, api in ipairs({ "GetItemClassInfo", "GetItemSubClassInfo", "GetItemInventorySlotInfo" }) do
		sim.impl["C_Item." .. api] = function(class, subclass)
			return ("%s %s %s"):format(api, class, tostring(subclass))
		end
	end
	assert(sim:loadBlizzard("Blizzard_AuctionHouseUI"), "Blizzard's auction house loaded")
	sim:input(function()
		G.AuctionHouseFrame:Show()
	end)
	sim:event("AUCTION_HOUSE_SHOW")
	sim:advance(0.3)
	local row = assert(AuctionRow(form), "the search row is attached to the crafting page")
	assert(row:IsVisible(), "the search row shows at the auction house")
	AssertClear(form, band, "at the auction house")
	assert(band:GetBottom() >= row:GetTop(), "the band sits above the search row")
	sim:input(function()
		G.AuctionHouseFrame:Hide()
	end)
	sim:event("AUCTION_HOUSE_CLOSED")
	sim:advance(0.3)
	assert(not row:IsVisible() and band:GetBottom() == bottom, "the band returns once the row is gone")
	sim:expectNoErrors(ADDON)
end)

scenario("The skill band follows a description that arrives after the recipe is laid out", {
	addons = ForeverCore.addons(),
}, function(sim)
	local descriptions = {}
	local form, band = OpenAndClick(sim, {
		skillLineID = 197,
		name = "Tailoring",
		skill = 93,
		max = 150,
		categories = { { id = 1, name = "Cloth" } },
		recipes = {
			{ id = DESCRIBED, name = "Bolt of Woolen Cloth", category = 1, itemID = 4303, reagents = { { 2592, 3 } } },
		},
	}, descriptions, {})
	descriptions[DESCRIBED] = "A bolt of woolen cloth."
	-- What the client's recipe loader calls once the recipe's items and spell have loaded.
	sim.run(function()
		form:UpdateRecipeDescription()
	end)
	sim:advance(0.3)
	assert(form.Description:GetText() == descriptions[DESCRIBED], "the client wrote the description")
	AssertClear(form, band, "after the description")
	sim:expectNoErrors(ADDON)
end)
