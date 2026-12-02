-- luacheck: read globals scenario ADDON Sim
-- #1081: sorting, the buff filter and unlearned recipes draw SkillUp's own list over the client's recipe rows.
-- Replacing the client's data provider made Professions refresh its item context from addon code, and the bank and
-- bag item buttons then read that tainted state (#1061, #1062). The overlay only reads the client's list, so a
-- click on one of its lines finds the recipe through the client's search box, and bag use and the first bank tab
-- purchase stay secure (the guard checks both after each case).
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")
local Watch = dofile("tests/sim/frame_mutation_guard.lua")

local function OpenBlacksmithing(sim, settings)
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
			},
		},
	}
	-- The client names every spell; the simulator names only the recipes above.
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	local frame = sim:openProfessions(164)
	sim:tick(0.3)
	return frame
end

-- SkillUp's lines over the client's list, in drawn order.
local function OverlayLines(recipeList)
	local lines = {}
	local function Walk(frame)
		for _, child in ipairs({ frame:GetChildren() }) do
			if child ~= recipeList.ScrollBox and child ~= recipeList.ScrollBar then
				if child.Text and child.click and child:IsVisible() then
					local _, top = child:GetCenter()
					lines[#lines + 1] = { frame = child, text = child.Text:GetText(), top = top or 0 }
				end
				Walk(child)
			end
		end
	end
	Walk(recipeList)
	table.sort(lines, function(a, b)
		return a.top > b.top
	end)
	return lines
end

local function Find(lines, text)
	for index, line in ipairs(lines) do
		if line.text == text or line.text:find(text .. " (", 1, true) == 1 then
			return line, index
		end
	end
end

guarded("Sorted list with unlearned recipes selects through the client's search", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest", showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	local lines = OverlayLines(recipeList)
	local stone, stoneAt = Find(lines, "Rough Sharpening Stone")
	local weight, weightAt = Find(lines, "Coarse Weightstone")
	assert(stone and weight, "both learned recipes are listed")
	assert(#lines > 2, "unlearned recipes from the bundle are listed too")
	assert(weightAt < stoneAt, "newest first: Coarse Weightstone is learned at 65, the sharpening stone at 1")
	assert(recipeList.ScrollBox:GetDataProvider() ~= nil, "the client's list keeps its own provider")

	local first = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(
		first and first.recipeID ~= 2660,
		"the client opens on another recipe: " .. tostring(first and first.recipeID)
	)
	sim:hover(stone.frame)
	sim:click(stone.frame, "LeftButton")
	sim:advance(0.5)
	assert(recipeList.SearchBox:GetText() == "Rough Sharpening Stone", "the client's search finds the recipe")
	local now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	if not (now and now.recipeID == 2660) then
		-- The overlay steps aside until the player selects the one row the search leaves.
		assert(#OverlayLines(recipeList) == 0, "the overlay steps aside for the found row")
		local target
		for _, row in ipairs(sim:recipeRows()) do
			if row.recipeInfo.recipeID == 2660 then
				target = row.frame
			end
		end
		sim:click(assert(target, "the found row is listed"), "LeftButton")
		sim:advance(0.3)
		now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	end
	assert(now and now.recipeID == 2660, "Rough Sharpening Stone is selected")
	local after = OverlayLines(recipeList)
	assert(Find(after, "Coarse Weightstone"), "the overlay draws the full list again, not the search result")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Buffs-only list shows only buffs this level can use", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { buffsOnly = true })
	local ns
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			ns = addon.ns
		end
	end
	local level = sim.G.UnitLevel("player")
	local lines = OverlayLines(frame.CraftingPage.RecipeList)
	for recipeID, name in pairs({ [2660] = "Rough Sharpening Stone", [3116] = "Coarse Weightstone" }) do
		local usable = ns.UsableBuff(recipeID, level) and true or false
		assert((Find(lines, name) ~= nil) == usable, name .. " is listed only when it is a buff this level can use")
	end
	assert(#lines > 0, "the buffs this level can use are listed")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Default settings leave the client's list uncovered", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, {})
	assert(#OverlayLines(frame.CraftingPage.RecipeList) == 0, "no overlay with Blizzard order and no filter")
end)
