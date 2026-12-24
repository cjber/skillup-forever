-- luacheck: read globals scenario ADDON Sim
-- #1099: a player reported that turning List unlearned recipes on hid their learned recipes. The client's list keeps
-- its learned rows first and gains the bundled unlearned recipes after them, as 1.15.8 did; these cases hold that with
-- several categories, a sorted list, and the setting turned on while the window is open.
local ForeverCore = dofile("tests/forever_core.lua")

local LEARNED = {
	{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
	{ id = 3115, name = "Rough Weightstone", category = 1, itemID = 3239, reagents = { { 2835, 1 } } },
	{ id = 2662, name = "Copper Chain Pants", category = 2, itemID = 2852, reagents = { { 2840, 4 } } },
	{ id = 2663, name = "Copper Bracers", category = 2, itemID = 2853, reagents = { { 2840, 2 } } },
}

local function Open(sim, settings)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 40,
			max = 75,
			categories = { { id = 1, name = "Materials" }, { id = 2, name = "Armor" } },
			recipes = LEARNED,
		},
	}
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	sim:openProfessions(164)
	sim:tick(0.3)
end

-- The recipe rows on screen, top to bottom: the client's own, then the unlearned rows SkillUp draws below them when it
-- moves the game's rows instead of replacing the list.
local function Rows(sim, list)
	local rows = sim:recipeRows()
	for _, child in ipairs({ list:GetChildren() }) do
		if child ~= list.ScrollBox then
			for _, row in ipairs({ child:GetChildren() }) do
				if row:IsObjectType("Button") and row:IsShown() and row.data and row.data.recipeInfo then
					rows[#rows + 1] = { frame = row, recipeInfo = row.data.recipeInfo }
				end
			end
		end
	end
	table.sort(rows, function(a, b)
		return a.frame:GetTop() > b.frame:GetTop()
	end)
	return rows
end

-- Every learned recipe is listed, then the unlearned ones.
local function AssertTogether(sim)
	local rows = Rows(sim, sim.G.ProfessionsFrame.CraftingPage.RecipeList)
	local firstUnlearned
	for index, row in ipairs(rows) do
		if not row.recipeInfo.learned then
			firstUnlearned = firstUnlearned or index
		else
			assert(not firstUnlearned, row.recipeInfo.name .. " (learned) is listed above the unlearned recipes")
		end
	end
	assert(firstUnlearned, "unlearned recipes are listed")
	for _, recipe in ipairs(LEARNED) do
		local found = false
		for _, row in ipairs(rows) do
			found = found or row.recipeInfo.recipeID == recipe.id and row.frame:GetEffectiveAlpha() > 0
		end
		assert(found, recipe.name .. " (learned) is still listed with unlearned recipes on")
	end
end

for _, moved in ipairs({ true, false }) do
	local list = moved and "" or ", replaced list"

	scenario("Learned and unlearned recipes show together in the client's order" .. list, {
		addons = ForeverCore.addons(),
	}, function(sim)
		Open(sim, { showUnlearned = true, sortGameRows = moved, sortGameRowsSeen = true })
		AssertTogether(sim)
	end)

	scenario("Learned and unlearned recipes show together when sorted" .. list, {
		addons = ForeverCore.addons(),
	}, function(sim)
		Open(sim, {
			showUnlearned = true,
			sortMode = "skill",
			unlearnedSortMode = "newest",
			sortGameRows = moved,
			sortGameRowsSeen = true,
		})
		AssertTogether(sim)
	end)

	scenario("Turning List unlearned recipes on with the window open keeps the learned recipes" .. list, {
		addons = ForeverCore.addons(),
	}, function(sim)
		Open(sim, { sortGameRows = moved, sortGameRowsSeen = true })
		sim.run(function()
			sim.G.Settings.SetValue("SkillUpForever_showUnlearned", true)
		end)
		sim:tick(0.3)
		AssertTogether(sim)
	end)
end
