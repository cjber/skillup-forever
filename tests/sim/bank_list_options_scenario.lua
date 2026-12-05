-- luacheck: read globals scenario ADDON
-- #1083, #1107: reordering the recipe list makes the client select a recipe while walking SkillUp's rows, which fires
-- ItemButtonUtil's ItemContextChanged as SkillUp's. The registry slot it writes is read by every later trigger before
-- it is rewritten, so the bank's free first tab purchase was refused for the rest of the session. While that tab is
-- still to be bought, each list option is turned on through the client's own Settings path, the rows keep the
-- client's order, the Filter menu says why, and the guard then uses bag items, opens the bank and checks its free
-- tab is bought from secure code. Once it is bought, the same options sort the list again.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

local NOTE = "Sorting starts once you buy your free first bank tab."

local function Blacksmithing(sim)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 70,
			max = 75,
			categories = { { id = 1, name = "Materials" } },
			recipes = {
				{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
				{ id = 3116, name = "Coarse Weightstone", category = 1, itemID = 3240, reagents = { { 2836, 1 } } },
				{ id = 2663, name = "Copper Bracers", category = 1, itemID = 2853 },
				{ id = 2737, name = "Copper Mace", category = 1, itemID = 2844 },
			},
		},
	}
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim.items[2835] = sim.items[2835] or { name = "Rough Stone" }
	sim.items[2836] = sim.items[2836] or { name = "Coarse Stone" }
end

local function Names(sim)
	local names = {}
	for _, row in ipairs(sim:recipeRows()) do
		names[#names + 1] = row.recipeInfo.name
	end
	return table.concat(names, ", ")
end

-- The titles SkillUp adds to the client's Filter menu, read through the section it registered.
local function FilterTitles(sim, section)
	local titles = {}
	local description = {}
	local function sub()
		return { CreateRadio = function() end }
	end
	function description.CreateDivider() end
	function description.CreateCheckbox() end
	function description.CreateRadio() end
	description.CreateButton = sub
	function description.CreateTitle(_, text)
		titles[#titles + 1] = text
	end
	sim.run(function()
		section(sim.G.ProfessionsFrame.CraftingPage.RecipeList.FilterDropdown, description)
	end)
	return titles
end

local function Has(list, value)
	for _, item in ipairs(list) do
		if item == value then
			return true
		end
	end
	return false
end

local function SetOption(sim, key, value)
	sim.run(function()
		sim.G.Settings.SetValue("SkillUpForever_" .. key, value)
	end)
	sim:tick(0.2)
end

local OPTIONS = {
	{ "sortMode", "newest" },
	{ "showUnlearned", true },
	{ "unlearnedSortMode", "newest" },
	{ "buffsOnly", true },
	{ "buffsOnly", false },
	{ "sortMode", "chance" },
}

for _, input in ipairs({ "mouse", "gamepad" }) do
	guarded("Recipe list options wait for the free bank tab with " .. input, {
		addons = ForeverCore.addons(),
	}, function(sim)
		local G = sim.G
		Blacksmithing(sim)
		local character = G.Enum.BankType.Character
		sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function(bankType)
			return bankType == character and { tabCost = 0 } or nil
		end
		local section
		local modifyMenu = G.Menu.ModifyMenu
		G.Menu.ModifyMenu = function(tag, callback)
			if tag == "MENU_PROFESSIONS_FILTER" then
				section = callback
			end
			return modifyMenu(tag, callback)
		end
		sim:login()
		sim:setGamepad(input == "gamepad")
		sim:openProfessions(164)
		sim:tick(0.3)
		local native = Names(sim)
		for _, option in ipairs(OPTIONS) do
			SetOption(sim, option[1], option[2])
			assert(Names(sim) == native, "the list keeps the client's order: " .. Names(sim))
		end
		if input == "mouse" then
			assert(section, "the options are in the client's Filter menu")
			assert(Has(FilterTitles(sim, section), NOTE), "the Filter menu says why the list is unsorted")
		else
			assert(#FilterTitles(sim, section) == 0, "the gamepad interface leaves the Filter menu to the game")
		end
		for _, row in ipairs(sim:recipeRows()) do
			sim:hover(row.frame)
			sim:advance(0.05)
		end
		sim:leave()
		sim:closeProfessions()
		sim:bindingSetChange()
		sim:expectNoErrors(ADDON)
	end)
end

scenario("Recipe list options sort once the free bank tab is bought", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	Blacksmithing(sim)
	local pending = true
	sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function()
		return pending and { tabCost = 0 } or nil
	end
	local section
	local modifyMenu = G.Menu.ModifyMenu
	G.Menu.ModifyMenu = function(tag, callback)
		if tag == "MENU_PROFESSIONS_FILTER" then
			section = callback
		end
		return modifyMenu(tag, callback)
	end
	sim:login()
	SetOption(sim, "sortMode", "newest")
	sim:openProfessions(164)
	sim:tick(0.3)
	local native = Names(sim)
	pending = false
	sim:event("BANK_TABS_CHANGED", G.Enum.BankType.Character)
	sim:tick(0.3)
	assert(Names(sim) ~= native, "buying the tab sorts the open list: " .. Names(sim))
	assert(
		Names(sim):find("Coarse Weightstone", 1, true) < Names(sim):find("Rough Sharpening Stone", 1, true),
		"newest first: Coarse Weightstone is learned after the sharpening stone"
	)
	assert(not Has(FilterTitles(sim, section), NOTE), "the Filter menu drops the note")
	sim:closeProfessions()
	sim:expectNoErrors(ADDON)
end)
