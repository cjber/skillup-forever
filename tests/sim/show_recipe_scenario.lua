-- luacheck: read globals scenario ADDON Sim
-- #683: clicking a route step selected its recipe behind SkillUp's own page. The client's crafting page is only
-- alpha-hidden while the side tab is SkillUp's, so showing it raises no OnShow and the hand-back never runs. The
-- click now gives the window back to the client first, then finds the recipe in the client's own list.
-- #840: ns.ShowRecipe is every SkillUp way to a recipe (Route, Gear, the shopping list, the tracker menu). It never
-- calls OpenRecipe, which closes an open window on this client, and the player's own row click selects.
-- #1062 / #972: after the route click, the native bag buttons must still reach protected item use.
local ForeverCore = dofile("tests/forever_core.lua")
local Watch = dofile("tests/sim/frame_mutation_guard.lua")

local function OpenBlacksmithing(sim, settings)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 30,
			max = 75,
			categories = { { id = 1, name = "Materials" } },
			recipes = {
				{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
				{ id = 3115, name = "Rough Weightstone", category = 1, itemID = 3239, reagents = { { 2835, 1 } } },
			},
		},
	}
	sim:loadBlizzard("Blizzard_TokenUI:Camelot/Blizzard_TokenUI")
	sim:loadBlizzard("Blizzard_UIPanels_Game:BankFrame|TradeFrame")
	sim:loadBlizzard("Blizzard_MailFrame")
	sim.G.SetCVar("combinedBags", "1")
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")

	return sim:openProfessions(164)
end

local function CheckBagUse(sim)
	local G = sim.G
	local uses = {}
	sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
		assert(bag == 0 and sim.taint.current == nil, "backpack item use runs securely")
		uses[#uses + 1] = slot
	end
	local items = { 20752, 2459 } -- Formula: Minor Mana Oil and Swiftness Potion
	for slot, itemID in ipairs(items) do
		sim:putInBag(0, slot, itemID)
	end
	sim:input(G.OpenAllBags)
	sim:advance(0.1)
	local buttons = {}
	for _, button in G.ContainerFrameCombinedBags:EnumerateValidItems() do
		if button:GetBagID() == 0 then
			buttons[button:GetID()] = button
		end
	end
	for slot, itemID in ipairs(items) do
		local button = assert(buttons[slot], "the combined frame has backpack slot " .. slot)
		assert(G.C_Container.GetContainerItemID(0, slot) == itemID, "the backpack contains the expected item")
		sim:hover(button)
		sim:click(button, "RightButton")
	end
	sim:leave()
	assert(#sim.errors == 0, Sim.describe(sim.errors))
	assert(table.concat(uses, ",") == "1,2", "right-click used the formula and potion")
end

scenario("A route step returns to the crafting page and leaves bag item use secure", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local G = sim.G
	local frame = OpenBlacksmithing(sim, { pinnedRecipes = { ["Syrberus Ironhide-6941"] = { [3115] = 1 } } })
	assert(frame and frame:IsShown(), "the client's Professions window is open")
	local tabs = G.ForeverCore.ProfessionTabs
	assert(tabs, "ForeverCore's ProfessionTabs module is loaded")

	-- The player selects SkillUp's side tab: the client's crafting page stays shown under it, at alpha 0.
	sim:input(function()
		tabs.Select("skillup")
	end)
	sim:tick(0.3)
	assert(tabs.Selected() == "skillup", "SkillUp's page is selected")
	assert(frame.CraftingPage:IsShown(), "the client's crafting page is still shown")
	assert(frame.CraftingPage:GetAlpha() == 0, "only alpha-hidden beneath SkillUp's page")

	local routePage
	for _, child in ipairs({ frame:GetChildren() }) do
		if child.Profession ~= nil and child.RouteList ~= nil then
			routePage = child
		end
	end
	assert(routePage and routePage:IsShown(), "the route page covers the crafting page")

	local targetRouteRow
	routePage.RouteList.scrollBox:ForEachFrame(function(row)
		if row.Text and row.Text:GetText() == "Pinned: Rough Weightstone" and row.click then
			targetRouteRow = row
		end
	end)
	assert(targetRouteRow, "the route has a clickable Rough Weightstone step")

	local opened = {}
	-- The Forever client's answer to OpenRecipe in an open window, recorded in game (#840).
	sim.impl["C_TradeSkillUI.OpenRecipe"] = function(recipeID)
		opened[#opened + 1] = recipeID
		sim:closeProfessions()
		sim.events.fire("OPEN_RECIPE_RESPONSE", recipeID, 164, 164)
	end
	sim:hover(targetRouteRow)
	sim:click(targetRouteRow, "LeftButton")
	sim:tick(0.5)

	CheckBagUse(sim)

	assert(#opened == 0, "the client is never asked to open the recipe")
	assert(frame:IsShown(), "the Professions window stays open")
	assert(tabs.Selected() == nil, "the window is the client's again")
	assert(frame.CraftingPage:GetAlpha() == 1, "the crafting page is visible")
	assert(frame.CraftingPage:IsShown(), "and still shown")
	assert(not routePage:IsShown(), "SkillUp's page stepped aside")
	local list = frame.CraftingPage.RecipeList
	assert(list.SearchBox:GetText() == "Rough Weightstone", "the client's search finds the recipe")
	-- Showing, initialising or selecting on the client's crafting page from addon code writes the state the craft
	-- path and bag item use read (#350). The opener leaves every field of the page, its schematic and its list
	-- as the client wrote them.
	local written = {}
	for label, owner in pairs({ page = frame.CraftingPage, form = frame.CraftingPage.SchematicForm, list = list }) do
		for key, slot in pairs(sim.taint.slots[owner] or {}) do
			if slot.addon == ADDON then
				written[#written + 1] = label .. "." .. tostring(key)
			end
		end
	end
	table.sort(written)
	assert(#written == 0, "the opener wrote the client's crafting page: " .. table.concat(written, ", "))
	local target
	for _, row in ipairs(sim:recipeRows()) do
		if row.recipeInfo.recipeID == 3115 then
			target = row.frame
		end
	end
	assert(target, "the recipe's row is listed")
	sim:click(target, "LeftButton")
	sim:advance(0.3)
	local now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(now and now.recipeID == 3115, "the player's click on the client's row selects it")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

scenario("Auction reagent search leaves bag item use secure with the auction house open", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local G = sim.G
	local frame = OpenBlacksmithing(sim, {})
	-- The category menu needs names from the engine before the auction house can load.
	for _, api in ipairs({ "GetItemClassInfo", "GetItemSubClassInfo", "GetItemInventorySlotInfo" }) do
		sim.impl["C_Item." .. api] = function(class, subclass)
			return ("%s %s %s"):format(api, class, tostring(subclass))
		end
	end
	sim.items[2835] = { name = "Rough Stone" }
	assert(sim:loadBlizzard("Blizzard_AuctionHouseUI"), "Blizzard's auction house loaded")
	local house = assert(G.AuctionHouseFrame)
	sim:input(function()
		house:Show()
	end)
	sim:event("AUCTION_HOUSE_SHOW")
	sim:advance(0.3)
	assert(house:IsShown() and frame:IsShown(), "the auction house and Professions are open")
	local row = assert(sim:recipeRows()[1], "the recipe list has a row")
	sim:click(row.frame, "LeftButton")
	local search
	for _, child in ipairs({ frame.CraftingPage:GetChildren() }) do
		if child.Search and child.Count and child.Search:IsVisible() then
			search = child.Search
			break
		end
	end
	sim:click(assert(search, "SkillUp's reagent search is visible"))
	assert(house.SearchBar.SearchBox:GetText() == "Rough Stone", "the native search box contains the reagent")
	CheckBagUse(sim)
	assert(house:IsShown(), "bag use ran with the auction house open")
	local violations = stopWatching()
	assert(violations == "", violations)
end)
