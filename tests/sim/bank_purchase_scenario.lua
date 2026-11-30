-- luacheck: read globals scenario ADDON Sim
local ForeverCore = dofile("tests/forever_core.lua")

scenario("opening a fresh character bank buys its first tab securely", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	sim:loadBlizzard("Blizzard_TokenUI:Camelot/Blizzard_TokenUI")
	sim:login()
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	local character = G.Enum.BankType.Character
	local purchases = 0
	sim.impl["C_Bank.AreAnyBankTypesViewable"] = function()
		return true
	end
	sim.impl["C_Bank.CanViewBank"] = function(bankType)
		return bankType == character
	end
	sim.impl["C_Bank.FetchMaxNumBankTabs"] = function()
		return 1
	end
	sim.impl["C_Bank.FetchNumPurchasedBankTabs"] = function()
		return purchases
	end
	sim.impl["C_Bank.FetchPurchasedBankTabData"] = function()
		return {}
	end
	sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function(bankType)
		if bankType == character and purchases == 0 then
			return { tabCost = 0 }
		end
	end
	sim.impl["C_Bank.PurchaseBankTab"] = function(bankType)
		assert(bankType == character, "the free tab belongs to the character bank")
		assert(sim.taint.current == nil, "the native purchase must execute securely")
		purchases = purchases + 1
	end

	-- Exercise the addon's count-change path when bank contents become available.
	local reagent = 2672
	local bankCount = 0
	local reads = 0
	local getItemCount = sim.impl["C_Item.GetItemCount"]
	sim.impl["C_Item.GetItemCount"] = function(itemID, includeBank, ...)
		if itemID == reagent and includeBank then
			reads = reads + 1
			return bankCount
		end
		return getItemCount(itemID, includeBank, ...)
	end
	local ns
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			ns = addon.ns
		end
	end
	assert(ns, "the full addon loaded")
	ns.NoteItemCount(reagent)
	local before = reads
	bankCount = 5
	sim:event("BANKFRAME_OPENED")
	assert(reads > before, "SkillUp rechecked its tracked reagent count on bank open")
	sim:event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Banker)
	assert(#sim.errors == 0, Sim.describe(sim.errors))
	assert(G.BankFrame:IsShown(), "the native bank opened")
	assert(purchases == 1, "opening the bank must buy its free first tab exactly once")
end)
