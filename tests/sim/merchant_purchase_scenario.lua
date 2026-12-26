-- luacheck: read globals scenario ADDON
-- #1280: with sortGameRows off, SkillUp's provider replacement taints SchematicForm.currentRecipeInfo. Opening a
-- merchant beside Professions runs OpenAllBags -> ItemButtonUtil.GetItemContext -> currentRecipeInfo, tainting the
-- merchant buttons and BuyMerchantItem; a bank visit taints UseContainerItem for a pattern in the bags. Default
-- sortGameRows (UI/RecipeRows.lua) leaves the provider alone and keeps purchases and bag use secure.
local Secure = dofile("tests/sim/secure_flows.lua")
local ForeverCore = dofile("tests/forever_core.lua")

local THREAD, PATTERN = 2320, 4345
local RECIPES = {
	{ 2539, "Spiced Wolf Meat", 2680, "optimal", 2672 },
	{ 2541, "Coyote Steak", 2684, "easy", 2673 },
}

local function Constant(value)
	return function()
		return value
	end
end

local function TaintedBySkillUp(sim, tbl)
	for _, slot in pairs(sim.taint.slots[tbl] or {}) do
		if slot.addon == ADDON then
			return true
		end
	end
	return false
end

local function OpenMerchantBesideProfessions(sim)
	local G = sim.G
	assert(G.ProfessionsFrame:IsShown(), "Professions is open before opening the merchant")
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Merchant)
	sim:advance(0.1)
	assert(G.MerchantFrame:IsShown(), "the native merchant opened")
	assert(G.ProfessionsFrame:IsShown(), "Professions stays visible after the merchant opens")
end

local function CloseMerchant(sim)
	local G = sim.G
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", G.Enum.PlayerInteractionType.Merchant)
	sim:advance(0.1)
	assert(not G.MerchantFrame:IsShown(), "the native merchant closed")
end

local function VisitBankBesideProfessions(sim)
	local G = sim.G
	assert(G.ProfessionsFrame:IsShown(), "Professions is open before the bank visit")
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Banker)
	sim:advance(0.1)
	assert(G.BankFrame:IsShown(), "the native bank opened")
	sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", G.Enum.PlayerInteractionType.Banker)
	sim:input(function()
		G.HideUIPanel(G.BankFrame)
	end)
	sim:advance(0.1)
	assert(not G.BankFrame:IsShown(), "the native bank closed")
end

local function RightClickPattern(sim)
	local G = sim.G
	sim:input(G.OpenAllBags)
	sim:advance(0.1)
	local pattern
	for _, button in G.ContainerFrameCombinedBags:EnumerateValidItems() do
		if button:GetBagID() == 0 and button:GetID() == 1 then
			pattern = button
		end
	end
	assert(pattern, "the combined bag shows the pattern")
	sim:click(pattern, "RightButton")
	sim:advance(0.1)
end

local CASES = {
	{ label = "no sort keeps merchant purchases and pattern use secure beside Professions" },
	{ db = { showUnlearned = true }, label = "showUnlearned keeps merchant purchases and pattern use secure" },
	{ db = { sortMode = "skill" }, label = "skill sort keeps merchant purchases and pattern use secure" },
	{ db = { sortMode = "cost" }, label = "cost sort keeps merchant purchases and pattern use secure" },
	{
		db = { showUnlearned = true, sortGameRows = false, sortGameRowsSeen = true },
		known = true,
		label = "known limitation: provider-replaced unlearned list taints the purchase beside Professions",
	},
}

for _, case in ipairs(CASES) do
	scenario(case.label, { addons = ForeverCore.addons() }, function(sim)
		local G = sim.G
		Secure.prepare(sim)
		sim:loadBlizzard("Blizzard_FrameXML/Mainline/StackSplitFrame.lua")
		sim:loadBlizzard("Blizzard_FrameXML/Camelot/StackSplitFrame.xml")
		rawset(G, "GetMerchantCurrencies", Constant({}))
		sim.impl["C_MerchantFrame.GetMerchantCurrencies"] = Constant({})
		sim.impl["C_MerchantFrame.IsMerchantItemRefundable"] = Constant(true)
		local recipes = {}
		for index, recipe in ipairs(RECIPES) do
			recipes[index] = {
				id = recipe[1],
				name = recipe[2],
				category = 1,
				itemID = recipe[3],
				difficulty = recipe[4],
				reagents = { { recipe[5], 1 } },
				learned = true,
			}
		end
		sim.world.professions = {
			{
				skillLineID = 185,
				name = "Cooking",
				skill = 120,
				max = 225,
				categories = { { id = 1, name = "Food" } },
				recipes = recipes,
			},
		}
		sim.items[THREAD] = { name = "Coarse Thread" }
		sim.items[PATTERN] = { name = "Pattern: Red Woolen Boots" }
		sim.impl["C_Spell.GetSpellName"] = function(spellID)
			return "Spell " .. spellID
		end
		sim.impl["C_TooltipInfo.GetBagItem"] = function(bag, slot)
			local itemID = G.C_Container.GetContainerItemID(bag, slot)
			return itemID and sim.impl["C_TooltipInfo.GetItemByID"](itemID) or nil
		end
		rawset(G, "GetMerchantNumItems", Constant(1))
		rawset(G, "GetMerchantItemID", Constant(THREAD))
		rawset(G, "GetMerchantItemLink", function()
			return sim.itemLink(THREAD)
		end)
		rawset(G, "GetMerchantItemMaxStack", Constant(20))
		rawset(G, "GetMerchantItemCostInfo", Constant(0))
		local info = { name = "Coarse Thread", texture = 134400, price = 10, stackCount = 1 }
		info.numAvailable, info.isPurchasable, info.isUsable, info.hasExtendedCost = -1, true, true, false
		sim.impl["C_MerchantFrame.GetItemInfo"] = Constant(info)
		sim.world.player.money = 100000
		local purchases, uses = {}, {}
		rawset(G, "BuyMerchantItem", function(index, count)
			purchases[#purchases + 1] = { index = index, count = count, taint = sim.taint.current }
		end)
		sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
			uses[#uses + 1] = { bag = bag, slot = slot, taint = sim.taint.current }
		end
		for _, name in ipairs({ "FetchMaxNumBankTabs", "FetchNumPurchasedBankTabs" }) do
			sim.impl["C_Bank." .. name] = Constant(1)
		end
		sim.impl["C_Bank.AreAnyBankTypesViewable"] = Constant(true)
		sim.impl["C_Bank.CanViewBank"] = function(bankType)
			return bankType == G.Enum.BankType.Character
		end
		sim.impl["C_Bank.FetchPurchasedBankTabData"] = Constant({})
		sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function() end
		sim:login({ savedVariables = { SkillUpForeverDB = case.db or {} } })
		sim:putInBag(0, 1, PATTERN)
		-- Wide enough for ProfessionsFrame and the merchant or bank to stay open side by side.
		G.UIParent:SetScale(0.6)
		G.UIParent:SetSize(1366 / 0.6, 768 / 0.6)
		sim.screenWidth, sim.screenHeight = 1366 / 0.6, 768 / 0.6
		sim:openProfessions(185)
		sim:advance(0.3)
		OpenMerchantBesideProfessions(sim)
		local merchantButton = G.MerchantItem1ItemButton

		assert(
			TaintedBySkillUp(sim, merchantButton) == not not case.known,
			case.known and "known limitation: merchant button is tainted by SkillUp"
				or "MerchantItem1ItemButton carries no SkillUp taint"
		)
		sim:click(merchantButton, "RightButton")
		if case.known then
			assert(#purchases == 1 and purchases[1].taint == ADDON, "known limitation: purchase is tainted by SkillUp")
			CloseMerchant(sim)
			sim:closeProfessions()
			sim:expectNoErrors(ADDON)
			return
		end

		sim:input(function()
			G.MerchantItemButton_BuyMultipleStacks(merchantButton)
		end)
		assert(G.StackSplitFrame:IsShown(), "the native stack split popup opened")
		sim:input(function()
			G.StackSplitFrame:OnChar("5")
		end)
		sim:input(G.StackSplitOkayButton_OnClick)
		assert(#purchases == 2, "the merchant made two purchases, got " .. #purchases)
		assert(purchases[1].index == 1 and purchases[1].count == nil, "right-click buys one item 1")
		assert(purchases[1].taint == nil, "the right-click purchase runs secure, got " .. tostring(purchases[1].taint))
		assert(purchases[2].index == 1 and purchases[2].count == 5, "the stack split popup buys 5 of item 1")
		assert(purchases[2].taint == nil, "the popup purchase runs secure, got " .. tostring(purchases[2].taint))
		CloseMerchant(sim)
		VisitBankBesideProfessions(sim)
		RightClickPattern(sim)
		assert(#uses == 1, "the pattern use ran once, got " .. #uses)
		assert(uses[1].bag == 0 and uses[1].slot == 1, "the pattern use targets backpack slot 1")
		assert(uses[1].taint == nil, "UseContainerItem runs secure, got " .. tostring(uses[1].taint))
		sim:closeProfessions()
		sim:expectNoErrors(ADDON)
	end)
end
