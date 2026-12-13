-- luacheck: read globals scenario ADDON
-- #1201: known limitation. Under a SkillUp sort the client selects a recipe while walking SkillUp's rows, which leaves
-- ItemButtonUtil's ItemContextChanged registry slot written as SkillUp's. The first bank visit reads it and leaves
-- the bank frame's callback slots written the same way; the second reads those before it writes BankPanel.bankType. A
-- bag right-click passes that value to UseContainerItem wherever the player is, so the client refuses it until a
-- /reload. In Blizzard's order SkillUp leaves a list of learned recipes alone, and bag items stay usable; when the
-- client lists an unlearned recipe, SkillUp still moves it after the learned ones and the same refusal follows.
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

for _, case in ipairs({
	{ sort = "blizzard", label = "bag items stay usable after two bank visits in Blizzard's order" },
	{ sort = "cost", refused = true, label = "known limitation: a sorted list blocks bag items after two bank visits" },
	{
		sort = "blizzard",
		unlearned = true,
		refused = true,
		label = "known limitation: an unlearned recipe in Blizzard's order blocks bag items after two bank visits",
	},
}) do
	scenario(case.label, { addons = ForeverCore.addons() }, function(sim)
		local G = sim.G
		Secure.prepare(sim)
		local recipes = {}
		for index = 1, 3 do
			recipes[index] = {
				id = 99100 + index,
				name = "Test Food " .. index,
				category = 1,
				itemID = 2680 + index,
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
		sim:login({ savedVariables = { SkillUpForeverDB = { sortMode = case.sort } } })
		sim:putInBag(0, 1, POTION)

		sim:openProfessions(185)
		sim:advance(0.3)
		sim:closeProfessions()
		VisitBank(sim)
		UsePotion(sim)
		sim:expectNoErrors(ADDON)
		assert(not refusedBy and uses == 1, "one bank visit leaves the potion usable")

		VisitBank(sim)
		UsePotion(sim)
		if case.refused then
			assert(refusedBy == ADDON and uses == 1, "known limitation: the bag click is refused as SkillUp's")
		else
			assert(not refusedBy and uses == 2, "the potion is used again")
		end
		sim:expectNoErrors(ADDON)
	end)
end
