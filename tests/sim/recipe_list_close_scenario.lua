-- luacheck: read globals scenario ADDON
local ForeverCore = dofile("tests/forever_core.lua")

-- Each input closes the window with the client's own order, then with SkillUp's sorted list over it (#1083).
for _, case in ipairs({
	{ input = "mouse" },
	{ input = "gamepad" },
	{ input = "switch to gamepad" },
	{ input = "mouse", sorted = true },
	{ input = "gamepad", sorted = true },
	{ input = "switch to gamepad", sorted = true },
}) do
	local input = case.input
	local name = input .. " closes the " .. (case.sorted and "sorted" or "native") .. " recipe list"
	scenario(name, { addons = ForeverCore.addons() }, function(sim)
		sim.world.professions = {
			{
				skillLineID = 185,
				name = "Cooking",
				skill = 50,
				max = 75,
				categories = { { id = 1, name = "Food" } },
				recipes = {
					{ id = 2538, name = "Charred Wolf Meat", learned = true, category = 1, itemID = 2679 },
					{ id = 2540, name = "Roasted Boar Meat", learned = false, category = 1, itemID = 2681 },
				},
			},
		}
		sim:setGamepad(input == "gamepad")
		if case.sorted then
			-- The client names every spell; the simulator names only the recipes above.
			local spellName = sim.impl["C_Spell.GetSpellName"]
			sim.impl["C_Spell.GetSpellName"] = function(spellID)
				return spellName(spellID) or ("Recipe " .. spellID)
			end
		end
		sim:login(
			case.sorted and { savedVariables = { SkillUpForeverDB = { sortMode = "chance", showUnlearned = true } } }
				or nil
		)
		if case.sorted then
			sim:event("ADDON_LOADED", "Blizzard_TokenUI")
		end
		sim:openProfessions(185)
		sim:advance(0.2)
		if input == "switch to gamepad" then
			sim:setGamepad(true)
		end
		local rows = sim:recipeRows()
		local learned, unlearned
		for _, row in ipairs(rows) do
			if row.recipeInfo.recipeID == 2538 then
				learned = row.frame
			elseif not row.recipeInfo.learned then
				unlearned = row.frame
			end
		end
		assert(learned and unlearned, "both recipes remain visible")
		if case.sorted then
			-- The press lands on SkillUp's line for the learned recipe, which finds it through the client's search.
			local line
			local function Walk(frame)
				for _, child in ipairs({ frame:GetChildren() }) do
					if
						child.click
						and child.Text
						and child:IsVisible()
						and (child.Text:GetText() or ""):find("Charred Wolf Meat", 1, true) == 1
					then
						line = child
					end
					Walk(child)
				end
			end
			Walk(sim.G.ProfessionsFrame.CraftingPage.RecipeList)
			sim:click(assert(line, "SkillUp's list covers the client's rows"))
			sim:advance(0.1)
		elseif input ~= "mouse" then
			sim:click(learned)
			sim:advance(0.1)
		end
		sim:closeProfessions()
		if input ~= "mouse" then
			-- Opening chat adds a binding set, which refreshes the action bar's interact icons.
			sim:bindingSetChange()
		end
		sim:expectNoErrors(ADDON)
	end)
end
