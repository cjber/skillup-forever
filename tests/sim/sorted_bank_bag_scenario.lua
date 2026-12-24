-- luacheck: read globals scenario ADDON
-- #1201, #1083: SkillUp sorts by calling ScrollBox:SetDataProvider with its own provider. Any recipe the client then
-- selects (on open or on a row click) writes SchematicForm.currentRecipeInfo under SkillUp's taint. When the bank
-- opens with Professions visible on a wide screen, BankFrame:OnShow -> OpenAllBags -> bag button
-- UpdateItemContextMatching -> ItemButtonUtil.GetItemContext reads SchematicForm.currentRecipeInfo, and
-- BankPanel.bankType is then written tainted, so right-clicking a bag item is refused.
-- With sortGameRows on, the default, SkillUp leaves the client's provider and nodes alone and moves the client's own
-- row frames with ClearAllPoints/SetPoint, keeping SchematicForm.currentRecipeInfo and BankPanel.bankType secure.
local Secure = dofile("tests/sim/secure_flows.lua")
local ForeverCore = dofile("tests/forever_core.lua")

local POTION = 2459

local RECIPES = {
	{ id = 2539, name = "Spiced Wolf Meat", itemID = 2680, difficulty = "optimal", reagent = 2672 }, -- buff food
	{ id = 2547, name = "Redridge Goulash", itemID = 1082, difficulty = "optimal", reagent = 1015 }, -- buff food
	{ id = 2541, name = "Coyote Steak", itemID = 2684, difficulty = "easy", reagent = 2673 },
	{ id = 2545, name = "Cooked Crab Claw", itemID = 2682, difficulty = "optimal", reagent = 2675 },
	{ id = 3371, name = "Blood Sausage", itemID = 3220, difficulty = "medium", reagent = 3173 },
	{ id = 6412, name = "Kaldorei Spider Kabob", itemID = 5472, difficulty = "trivial", reagent = 5465 },
}

local function SlotTaint(sim, tbl, key)
	local slots = sim.taint.slots[tbl]
	return slots and slots[key] or nil
end

local function OpenBankBesideProfessions(sim)
	local G = sim.G
	assert(G.ProfessionsFrame:IsShown(), "Professions is open before opening the bank")
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Banker)
	sim:advance(0.1)
	assert(G.BankFrame:IsShown(), "the native bank opened")
	assert(G.ProfessionsFrame:IsShown(), "Professions stays visible after the bank opens on a wide screen")
end

local function CloseBank(sim)
	local G = sim.G
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", G.Enum.PlayerInteractionType.Banker)
	sim:input(function()
		G.HideUIPanel(G.BankFrame)
	end)
	sim:advance(0.1)
	assert(not G.BankFrame:IsShown(), "the native bank closed")
end

local function ClickPotion(sim)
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

local function ClickAnotherRow(sim, page)
	local selected = page.SchematicForm:GetRecipeInfo()
	local target
	for _, row in ipairs(sim:recipeRows()) do
		if
			row.recipeInfo.learned
			and row.recipeInfo.recipeID ~= selected.recipeID
			and row.frame:GetEffectiveAlpha() > 0
		then
			target = row
			break
		end
	end
	assert(target, "the list shows a clickable recipe other than the selected one")
	sim:click(target.frame, "LeftButton")
	sim:advance(0.3)
	assert(
		page.SchematicForm:GetRecipeInfo().recipeID == target.recipeInfo.recipeID,
		"the clicked row selects its recipe"
	)
end

-- The player collapses the second category, and later clicks its heading in SkillUp's list to open it again.
local function CollapseAndReopen(sim, box)
	local heading, category
	box:ForEachFrame(function(_, node)
		local info = node:GetData().categoryInfo
		if info and info.name == "Meat" then
			category = node
		end
	end)
	assert(category, "the client's list has the category")
	sim.run(function()
		category:SetCollapsed(true)
	end)
	sim:advance(0.2)
	box:ForEachFrame(function(row, node)
		if node == category then
			heading = row
		end
	end)
	assert(heading and heading:GetEffectiveAlpha() > 0, "the collapsed category's heading stays in the sorted list")
	sim:click(heading, "LeftButton")
	sim:advance(0.2)
	assert(not category:IsCollapsed(), "clicking the heading opens the category")
end

local CASES = {
	{ label = "client's own list keeps bag items usable when the bank opens beside Professions" },
	{
		db = {
			sortMode = "cost",
			priceSource = "naowh",
			craftValue = "auction",
			sortGameRows = false,
			sortGameRowsSeen = true,
		},
		refused = true,
		label = "known limitation: provider-replaced sort blocks bag clicks when the bank opens beside Professions",
	},
	{
		db = { buffsOnly = true, sortGameRows = false, sortGameRowsSeen = true },
		refused = true,
		label = "known limitation: provider-replaced buff filter blocks bag clicks beside Professions",
	},
	{
		db = { showUnlearned = true, sortGameRows = false, sortGameRowsSeen = true },
		refused = true,
		label = "known limitation: showing unlearned recipes blocks bag right-clicks when the bank opens beside Professions",
	},
	{
		db = { sortMode = "cost", priceSource = "naowh", craftValue = "auction" },
		label = "a sorted list keeps bag items usable by default when the bank opens beside Professions",
	},
	{
		db = { sortMode = "cost", priceSource = "naowh", craftValue = "auction", sortGameRows = false },
		label = "a sorted list saved before row sorting became the default keeps bag items usable",
	},
	{
		db = { buffsOnly = true },
		label = "the buff filter keeps bag items usable by default when the bank opens beside Professions",
	},
	{
		db = { showUnlearned = true },
		label = "showing unlearned recipes keeps bag items usable by default when the bank opens beside Professions",
	},
	{
		db = { sortGameRows = false, sortGameRowsSeen = true },
		unlearned = true,
		refused = true,
		label = "known limitation: client-listed unlearned recipes block bag clicks beside Professions",
	},
	{
		db = { sortGameRows = true, sortMode = "skill", priceSource = "naowh", craftValue = "auction" },
		label = "sortGameRows keeps bag items usable and state secure under skill sort",
	},
	{
		db = { sortGameRows = true, sortMode = "newest", priceSource = "naowh", craftValue = "auction" },
		label = "sortGameRows keeps bag items usable and state secure under newest sort",
	},
	{
		db = { sortGameRows = true, sortMode = "chance", priceSource = "naowh", craftValue = "auction" },
		label = "sortGameRows keeps bag items usable and state secure under chance sort",
	},
	{
		db = { sortGameRows = true, sortMode = "cost", priceSource = "naowh", craftValue = "auction" },
		label = "sortGameRows keeps bag items usable and state secure under cost sort",
	},
	{
		db = { sortGameRows = true, sortMode = "profit", priceSource = "naowh", craftValue = "auction" },
		label = "sortGameRows keeps bag items usable and state secure under profit sort",
	},
	{
		db = { sortGameRows = true, buffsOnly = true },
		label = "sortGameRows keeps bag items usable and state secure under the buff filter",
	},
	{
		db = { sortGameRows = true, showUnlearned = true },
		label = "sortGameRows keeps bag items usable and state secure with showUnlearned",
	},
	{
		db = { sortGameRows = true },
		unlearned = true,
		label = "client-listed unlearned recipes keep bag items usable by default beside Professions",
	},
	{
		db = { sortMode = "cost", priceSource = "naowh", craftValue = "auction" },
		collapsed = true,
		label = "a sorted list with a category collapsed and reopened keeps bag items usable (#1305)",
	},
	{
		db = { sortMode = "cost", showUnlearned = true, priceSource = "naowh", craftValue = "auction" },
		unlearned = true,
		collapsed = true,
		label = "unlearned recipes in a collapsed and reopened category keep bag items usable (#1305)",
	},
}

for _, case in ipairs(CASES) do
	scenario(case.label, { addons = ForeverCore.addons() }, function(sim)
		local G = sim.G
		Secure.prepare(sim)
		local recipes = {}
		for index, recipe in ipairs(RECIPES) do
			recipes[index] = {
				id = recipe.id,
				name = recipe.name,
				category = case.collapsed and index > 2 and 2 or 1,
				itemID = recipe.itemID,
				difficulty = recipe.difficulty,
				reagents = { { recipe.reagent, 1 } },
				learned = not (case.unlearned and index == 3),
			}
		end
		sim.world.professions = {
			{
				skillLineID = 185,
				name = "Cooking",
				skill = 120,
				max = 225,
				categories = { { id = 1, name = "Food" }, { id = 2, name = "Meat" } },
				recipes = recipes,
			},
		}
		sim.items[POTION] = { name = "Swiftness Potion" }
		sim.impl["C_Spell.GetSpellName"] = function(spellID)
			return "Spell " .. spellID
		end
		local getInfo = sim.impl["C_TradeSkillUI.GetRecipeInfo"]
		sim.impl["C_TradeSkillUI.GetRecipeInfo"] = function(...)
			local info = getInfo(...)
			if info then
				info.canSkillUp = info.relativeDifficulty < 3
			end
			return info
		end
		sim:runAs(
			"NaowhForever",
			[[
			NaowhForever = { AuctionPrice = function(itemID)
				local prices = { [2672] = 15, [1015] = 40, [2673] = 10, [2675] = 30, [3173] = 20, [5465] = 5,
					[2680] = 60, [1082] = 100, [2684] = 300, [2682] = 50, [3220] = 400, [5472] = 10 }
				return prices[itemID], GetServerTime()
			end }
		]]
		)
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
		local uses = 0
		sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
			assert(bag == 0 and slot == 1, "the click uses the potion")
			uses = uses + 1
		end

		sim:login({ savedVariables = { SkillUpForeverDB = case.db or {} } })
		sim:putInBag(0, 1, POTION)
		-- Wide enough for ProfessionsFrame and BankFrame to stay open side by side.
		G.UIParent:SetScale(0.6)
		G.UIParent:SetSize(1366 / 0.6, 768 / 0.6)
		sim.screenWidth, sim.screenHeight = 1366 / 0.6, 768 / 0.6

		local page = sim:openProfessions(185).CraftingPage
		sim:advance(0.3)

		if case.refused then
			-- Known limitation with sortGameRows off: replacing the data provider taints currentRecipeInfo,
			-- and opening the bank beside Professions taints BankPanel.bankType and blocks bag right-clicks.
			OpenBankBesideProfessions(sim)
			local bankTaint = SlotTaint(sim, G.BankPanel, "bankType")
			assert(bankTaint and bankTaint.addon == ADDON, "known limitation: BankPanel.bankType is tainted by SkillUp")
			CloseBank(sim)
			ClickPotion(sim)
			assert(uses == 0, "known limitation: bag right-click is blocked")
			assert(#sim.errors == 1, "expected exactly one blocked action error, got " .. #sim.errors)
			local refused = table.remove(sim.errors).message
			assert(
				refused:find("C_Container.UseContainerItem", 1, true)
					and refused:find("BankPanel", 1, true)
					and refused:find("bankType", 1, true),
				"known limitation: refusal names UseContainerItem and BankPanel bankType: " .. refused
			)
			sim:closeProfessions()
			sim:expectNoErrors(ADDON)
			return
		end

		if case.collapsed then
			CollapseAndReopen(sim, page.RecipeList.ScrollBox)
		end

		-- Phase 1: on open, before clicking any row.
		assert(
			not SlotTaint(sim, page.SchematicForm, "currentRecipeInfo"),
			"SchematicForm.currentRecipeInfo stays secure on open"
		)
		OpenBankBesideProfessions(sim)
		assert(not SlotTaint(sim, G.BankPanel, "bankType"), "BankPanel.bankType stays secure on open")
		CloseBank(sim)
		ClickPotion(sim)
		assert(uses == 1, "the potion is used after opening the bank on open")
		sim:input(G.CloseAllBags)

		-- Phase 2: after clicking another row in the recipe list.
		ClickAnotherRow(sim, page)
		assert(
			not SlotTaint(sim, page.SchematicForm, "currentRecipeInfo"),
			"SchematicForm.currentRecipeInfo stays secure after a row click"
		)
		OpenBankBesideProfessions(sim)
		assert(not SlotTaint(sim, G.BankPanel, "bankType"), "BankPanel.bankType stays secure after a row click")
		CloseBank(sim)
		ClickPotion(sim)
		assert(uses == 2, "the potion is used after a row click and a second bank visit")
		sim:closeProfessions()
		sim:expectNoErrors(ADDON)
	end)
end
