-- luacheck: read globals scenario ADDON
-- #1201, #1083: when SkillUp replaces the recipe list (a sort, the buff filter, or an unlearned recipe), the client
-- selects a recipe while walking SkillUp's rows, leaving ItemButtonUtil's ItemContextChanged registry slots written as
-- SkillUp's. SkillUp releases them one frame later by triggering another registry event, whose key reuses the two hash
-- nodes and clears that taint. The bank's secure reads, the free tab purchase and using a bag item then stay clean.
local Secure = dofile("tests/sim/secure_flows.lua")
local ForeverCore = dofile("tests/forever_core.lua")

local POTION = 2459

local function VisitBank(sim)
	local G = sim.G
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Banker)
	sim:advance(0.1)
	assert(G.BankFrame:IsShown(), "the native bank opened")
	sim:input(function()
		G.HideUIPanel(G.BankFrame)
	end)
	sim:advance(0.1)
	assert(not G.BankFrame:IsShown(), "the native bank closed")
end

local function UsePotion(sim)
	local G = sim.G
	sim:input(G.OpenAllBags)
	sim:advance(0.1)
	local potion
	for _, button in G.ContainerFrameCombinedBags:EnumerateValidItems() do
		if button:GetBagID() == 0 and button:GetID() == 1 then
			potion = button
		end
	end
	assert(potion, "the combined bag shows the potion")
	sim:input(function()
		potion:Click("RightButton")
	end)
	sim:advance(0.1)
end

-- Each case is a fresh login with one bag click, so only the settings and the route through the windows differ.
for _, case in ipairs({
	{ label = "bag items stay usable after two bank visits with the client's own list" },
	{ db = { sortMode = "cost" }, label = "bag items stay usable after two bank visits with a sorted list" },
	{ db = { buffsOnly = true }, label = "bag items stay usable after two bank visits with the buff filter" },
	{
		db = { showUnlearned = true },
		label = "bag items stay usable after two bank visits with SkillUp's unlearned recipes",
	},
	{
		unlearned = true,
		label = "bag items stay usable after two bank visits with an unlearned recipe the client lists",
	},
	{
		db = { sortMode = "cost" },
		clickRow = true,
		label = "bag items stay usable after another sorted row is clicked, then two bank visits",
	},
	{
		db = { sortMode = "cost" },
		clickRow = true,
		bankWhileOpen = true,
		label = "bag items stay usable after the bank opens over Professions, then another visit",
	},
}) do
	scenario(case.label, { addons = ForeverCore.addons() }, function(sim)
		local G = sim.G
		Secure.prepare(sim)
		local recipes = {}
		for index = 1, 3 do
			recipes[index] = {
				id = index == 1 and 2539 or 99100 + index, -- 2539 makes a buff food, so the buff filter keeps it
				name = "Test Food " .. index,
				category = 1,
				itemID = 2679 + index,
				reagents = { { 2672, 1 } },
				learned = not (case.unlearned and index == 3),
			}
		end
		sim.world.professions = {
			{
				skillLineID = 185,
				name = "Cooking",
				skill = 50,
				max = 75,
				categories = { { id = 1, name = "Food" } },
				recipes = recipes,
			},
		}
		sim.items[POTION] = { name = "Swiftness Potion" }
		-- SkillUp lists a bundled recipe only when the client can name its spell.
		sim.impl["C_Spell.GetSpellName"] = function(spellID)
			return "Spell " .. spellID
		end
		sim.impl["C_TooltipInfo.GetBagItem"] = function(bag, slot)
			local itemID = G.C_Container.GetContainerItemID(bag, slot)
			return itemID and sim.impl["C_TooltipInfo.GetItemByID"](itemID) or nil
		end
		sim.impl["C_Bank.AreAnyBankTypesViewable"] = function()
			return true
		end
		sim.impl["C_Bank.CanViewBank"] = function(bankType)
			return bankType == G.Enum.BankType.Character
		end
		for _, name in ipairs({ "FetchMaxNumBankTabs", "FetchNumPurchasedBankTabs" }) do
			sim.impl["C_Bank." .. name] = function()
				return 1
			end
		end
		sim.impl["C_Bank.FetchPurchasedBankTabData"] = function()
			return {}
		end
		sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function() end
		-- The live client refuses a tainted use out of combat too (#1201); the shared sim lets it through.
		local uses, refusedBy = 0, nil
		sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
			assert(bag == 0 and slot == 1, "the click uses the potion")
			if sim.taint.current then
				refusedBy = sim.taint.current
				return
			end
			uses = uses + 1
		end
		sim:login({ savedVariables = { SkillUpForeverDB = case.db or {} } })
		sim:putInBag(0, 1, POTION)

		local page = sim:openProfessions(185).CraftingPage
		sim:advance(0.3)
		if case.clickRow then
			local selected = page.SchematicForm:GetRecipeInfo()
			local target
			for _, row in ipairs(sim:recipeRows()) do
				if row.recipeInfo.recipeID ~= selected.recipeID then
					target = row
				end
			end
			assert(target, "the sorted list shows a recipe other than the selected one")
			sim:click(target.frame, "LeftButton")
			sim:advance(0.3)
			assert(
				page.SchematicForm:GetRecipeInfo().recipeID == target.recipeInfo.recipeID,
				"the clicked sorted row selects its recipe"
			)
		end
		local visits = 2
		if case.bankWhileOpen then
			assert(G.ProfessionsFrame:IsShown(), "Professions is open when the bank opens")
			VisitBank(sim)
			visits = 1
		end
		sim:closeProfessions()
		for _ = 1, visits do
			VisitBank(sim)
		end
		UsePotion(sim)
		assert(not refusedBy and uses == 1, "the potion is used")
		sim:expectNoErrors(ADDON)
	end)
end
