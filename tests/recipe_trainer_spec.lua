-- Run from the repository root: luajit tests/recipe_trainer_spec.lua
-- Issue #722: a route's training step goes to a trainer who lists that recipe, not merely one whose rank cap
-- covers it. At 175 Leatherworking the route sent a player to Drakk Stonehand for Barbaric Shoulders, which
-- only Una and Telonis teach, so he would not talk to them.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local LEATHERWORKING = 165
local BARBARIC_SHOULDERS, GUARDIAN_GLOVES, JOURNEYMAN_ONLY, UNA_ONLY = 7151, 7156, 7147, 7400
local POULTICE = 1259342
-- Una (Thunder Bluff), Telonis (Darnassus), Drakk Stonehand (Aerie Peak), Randal Worth (a journeyman).
local DRAKK, UNA, TELONIS, RANDAL = 11097, 3007, 4212, 11096
local THREAD, UNA_SCROLL = 2996, 900001

local function Load(faction, level, withQuestie, onlyRecipe)
	local recipes, thresholds, fees = {}, {}, {}
	for _, recipe in
		ipairs(onlyRecipe and { onlyRecipe } or { BARBARIC_SHOULDERS, GUARDIAN_GLOVES, JOURNEYMAN_ONLY, UNA_ONLY })
	do
		recipes[recipe] = { skillLine = LEATHERWORKING, reagents = { { itemID = THREAD, quantity = 1 } } }
		thresholds[recipe] = { 160, 180, 200, 220 }
		fees[recipe] = { 500, 150 }
	end
	local places = {
		npcs = {
			[DRAKK] = { name = "Drakk Stonehand", spawns = { [10] = { { 1, 1 } } }, side = "A" },
			[TELONIS] = { name = "Telonis", spawns = { [10] = { { 50, 50 } } }, side = "A" },
			[RANDAL] = { name = "Randal Worth", spawns = { [10] = { { 60, 60 } } }, side = "A" },
			[UNA] = { name = "Una", spawns = { [10] = { { 50, 50 } } }, side = "H" },
		},
		items = {
			[THREAD] = { class = 7, vendors = {} },
			[UNA_SCROLL] = { class = 9, teaches = UNA_ONLY, vendors = {} },
		},
		areas = { [10] = 10 },
	}
	local c = Client.load({
		boot = false,
		data = {
			Thresholds = thresholds,
			RecipeData = recipes,
			RecipeScrolls = {
				[UNA_ONLY] = { UNA_SCROLL, 150 },
			},
			TrainerFees = fees,
			-- Una and Telonis teach the two artisan recipes; Randal alone teaches one of his own. Randal is
			-- no rank trainer, so he is in no ProfessionTrainers list, as the real journeymen are not.
			TrainerSets = { [1] = { UNA, TELONIS }, [2] = { RANDAL }, [3] = { UNA } },
			RecipeTrainerSets = {
				[BARBARIC_SHOULDERS] = 1,
				[GUARDIAN_GLOVES] = 1,
				[JOURNEYMAN_ONLY] = 2,
				[UNA_ONLY] = 3,
			},
			-- A trainer who asks a character level for the recipe before he shows it.
			TrainerLevels = { [GUARDIAN_GLOVES] = 45 },
			TrainerRanks = { [LEATHERWORKING] = { { 300, 50000, 200, 35 } } },
			ItemSellPrices = {},
			GatheredBy = {},
			VendorPrices = { [THREAD] = 100 },
			-- Drakk's Artisan rank covers every Leatherworking recipe, which is what the route used to go by.
			ProfessionTrainers = { [LEATHERWORKING] = { { DRAKK, { 300 } } } },
		},
		questie = withQuestie ~= false and places or nil,
	})
	c.maps = { [0] = { mapID = 10, name = "Darkshire" } }
	c.areas = { [10] = "Darkshire" }
	c.player.faction = faction
	c.level = level or 35
	c.professions = { { name = "Leatherworking", icon = 1, rank = 175, max = 225, id = LEATHERWORKING } }
	for _, recipe in ipairs({ BARBARIC_SHOULDERS, GUARDIAN_GLOVES, JOURNEYMAN_ONLY, UNA_ONLY }) do
		c.spells[recipe] = "Recipe " .. recipe
	end
	c.Boot()
	if not onlyRecipe then
		c.ns.Catalogue.EnsureProfession(LEATHERWORKING)
		c.Advance(0)
	end
	return c, c.ns.PlayerProfessions()[LEATHERWORKING]
end

local function TrainerLines(client, profession, recipeID)
	local lines, names, disabled = {}, {}, {}
	local G = client.G
	G.GameTooltip_AddInstructionLine = function() end
	G.GameTooltip_AddNormalLine = function() end
	G.GameTooltip_AddDisabledLine = function(_, text)
		disabled[#disabled + 1] = text
	end
	G.GameTooltip_AddColoredDoubleLine = function(_, _, name)
		names[#names + 1] = name
	end
	G.strcmputf8i = function(a, b)
		if a == b then
			return 0
		end
		return a < b and -1 or 1
	end
	G.GameTooltip_AddColoredLine = function(_, text)
		lines[#lines + 1] = text
	end
	client.ns.AddRecipeTrainer({}, profession, recipeID)
	return lines, names, disabled
end

local c, leatherworking = Load("Alliance")
local ns = c.ns

equal(ns.NearestTrainer(leatherworking, 300), DRAKK, "the Artisan trainer teaches the Artisan rank")
equal(ns.NearestTrainer(leatherworking, 225), nil, "but not the Expert rank his cap covers (#1057)")
equal(
	ns.RecipeNPC(leatherworking, BARBARIC_SHOULDERS),
	TELONIS,
	"the training step names the trainer who teaches that recipe, not his Artisan cap"
)
equal(ns.NearestRecipeTrainer(leatherworking, BARBARIC_SHOULDERS), TELONIS, "and only him for this character")
equal(ns.NearestRecipeTrainer(leatherworking, GUARDIAN_GLOVES), TELONIS, "as for the other recipe he teaches")
local unaNPC, unaNone = ns.NearestRecipeTrainer(leatherworking, UNA_ONLY)
equal(unaNPC, nil, "a recipe only the other faction's trainers teach names nobody of yours")
equal(unaNone, true, "and says no trainer of your faction teaches it")
equal(ns.RecipeNPC(leatherworking, UNA_ONLY), nil, "and falls back to no other NPC either")

-- Without QuestieDB nobody's place is known: that is not the same as no trainer of yours teaching it.
local bare = Load("Alliance", 35, false)
local bareNPC, bareNone = bare.ns.NearestRecipeTrainer(bare.ns.PlayerProfessions()[LEATHERWORKING], BARBARIC_SHOULDERS)
equal(bareNPC, nil, "without QuestieDB no trainer is named")
equal(bareNone, false, "and the step does not claim none teaches it")

-- A journeyman who trains no rank is not in the profession's cap list, but he teaches a recipe and is read.
equal(ns.NearestRecipeTrainer(leatherworking, JOURNEYMAN_ONLY), RANDAL, "a recipe only a journeyman teaches names him")
equal(ns.NPCLocation(RANDAL).name, "Randal Worth", "and he is read from QuestieDB like any other trainer")

-- The trainer a step names is the one this character can use.
local horde = Load("Horde")
equal(
	horde.ns.NearestRecipeTrainer(horde.ns.PlayerProfessions()[LEATHERWORKING], BARBARIC_SHOULDERS),
	UNA,
	"the Horde trainer for the same recipe"
)

-- The step says why it names nobody, rather than pointing at a trainer who will not talk.
local lines = TrainerLines(c, leatherworking, UNA_ONLY)
equal(lines[1], "No trainer of your faction teaches this recipe.", "the step says no trainer of yours teaches it")
local trainerNames
lines, trainerNames = TrainerLines(c, leatherworking, BARBARIC_SHOULDERS)
equal(lines[1], nil, "while a step with a trainer says nothing against it")
equal(trainerNames[1], "Telonis", "and the tooltip names him")
equal(ns.NPCLocation(ns.NearestRecipeTrainer(leatherworking, BARBARIC_SHOULDERS)).name, "Telonis", "and names him")

-- A level gate the trainer asks is kept with the recipe, so a route that defers it says what it waits for.
local training = ns.TrainingFor(leatherworking, GUARDIAN_GLOVES)
equal(training[4], 45, "the bundled level is part of the training")
local source = ns.LearnSource(leatherworking, GUARDIAN_GLOVES)
equal(source.level, 45, "and the recipe's source carries it")
equal(ns.LearnSourceText(source), "Trainer 150 (level 45)", "which the recipe reads out")
equal(ns.TrainingFor(leatherworking, BARBARIC_SHOULDERS)[4], nil, "no level is invented for a recipe that asks none")

-- A trainer's own record of a recipe: the level it showed is used only when it asks one.
ns.db.trainer[LEATHERWORKING] = { [BARBARIC_SHOULDERS] = { 500, 150, 150, 0 } }
equal(ns.LearnSource(leatherworking, BARBARIC_SHOULDERS).level, nil, "a service that asks no level shows none")
ns.db.trainer[LEATHERWORKING][BARBARIC_SHOULDERS] = { 500, 150, 150, 35 }
equal(ns.LearnSource(leatherworking, BARBARIC_SHOULDERS).level, 35, "a level a trainer showed is kept")
ns.db.trainer[LEATHERWORKING] = nil

do
	local alliance, profession = Load("Alliance", 35, true, UNA_ONLY)
	alliance.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	alliance.Advance(0)
	equal(alliance.ns.TrainingFor(profession, UNA_ONLY), nil, "the Alliance cannot learn from Una")
	local learnSource = alliance.ns.LearnSource(profession, UNA_ONLY)
	equal(alliance.ns.LearnSourceText(learnSource), "Recipe item 150", "the source names the recipe item")
	equal(#alliance.ns.PlanRoute(profession).training, 0, "the Alliance must find a drop")
	local visit = { 400, 150, 150, side = "A" }
	alliance.ns.db.trainer[LEATHERWORKING] = { [UNA_ONLY] = visit }
	equal(alliance.ns.TrainingFor(profession, UNA_ONLY), visit, "a visit on this side wins")
	local visitNPC, visitNone = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(visitNPC, nil, "a listed recipe with a visit on this side names no NPC")
	equal(visitNone, false, "and does not say no trainer of your faction teaches it")
	local visitLines = TrainerLines(alliance, profession, UNA_ONLY)
	equal(visitLines[1], nil, "the tooltip has no line against your faction teaching it")
	visit.side = "H"
	equal(alliance.ns.TrainingFor(profession, UNA_ONLY), nil, "a visit on the other side does not teach it")
	local _, otherNone = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(otherNone, true, "an other-side visit does not hide that no trainer of yours teaches it")
	local otherLines = TrainerLines(alliance, profession, UNA_ONLY)
	equal(otherLines[1], "No trainer of your faction teaches this recipe.", "and the tooltip says so")
	visit.side = nil
	equal(alliance.ns.TrainingFor(profession, UNA_ONLY), nil, "a legacy visit does not bypass the faction check")
	local _, legacyNone = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(legacyNone, true, "a legacy visit leaves the same answer")
	local legacyLines = TrainerLines(alliance, profession, UNA_ONLY)
	equal(legacyLines[1], "No trainer of your faction teaches this recipe.", "with the same tooltip line")
end

do
	local alliance, profession = Load("Alliance", 35, true, UNA_ONLY)
	equal(#alliance.ns.PlanRoute(profession).training, 1, "unread trainers leave the training in place")
	alliance.Advance(0)
	equal(#alliance.ns.PlanRoute(profession).training, 0, "the trainer read invalidates the first plan")
	equal(alliance.ns.Catalogue.Recipe(UNA_ONLY), nil, "planning did not read the profession's scroll sources")
end

for _, fixture in ipairs({ { "Horde", true }, { "Alliance", false } }) do
	local fallback, profession = Load(fixture[1], 35, fixture[2], UNA_ONLY)
	fallback.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	fallback.Advance(0)
	equal(
		fallback.ns.LearnSourceText(fallback.ns.LearnSource(profession, UNA_ONLY)),
		"Trainer 150",
		"usable or unknown trainers still teach the recipe"
	)
	equal(#fallback.ns.PlanRoute(profession).training, 1, "the route still plans the training")
end

-- A stored fee or a visit from another faction does not remove a bundled character-level gate.
for _, visit in ipairs({
	{ 400, 150, 150 },
	{ 400, 150, 150, side = "A" },
	{ 400, 150, 150, 0, side = "H" },
}) do
	local alliance, profession = Load("Alliance", 35, true, GUARDIAN_GLOVES)
	local rules = alliance.ns
	rules.db.trainer[LEATHERWORKING] = { [GUARDIAN_GLOVES] = visit }
	equal(rules.TrainingFor(profession, GUARDIAN_GLOVES)[4], 45, "a saved row falls back to the bundled level")
	equal(#rules.PlanRoute(profession).training, 0, "the route waits for the bundled level")
end

do
	local alliance, profession = Load("Alliance", 35, true, GUARDIAN_GLOVES)
	local rules = alliance.ns
	local visit = { 400, 150, 150, 0, side = "A" }
	rules.db.trainer[LEATHERWORKING] = { [GUARDIAN_GLOVES] = visit }
	equal(#rules.PlanRoute(profession).training, 1, "a same-faction visit can confirm there is no gate")
	visit[4] = 45
	rules.Changed("fees")
	equal(#rules.PlanRoute(profession).training, 0, "a newly recorded gate also removes a followed lesson")
end

do
	-- A saved fee from a trainer of this side proves a trainer of yours teaches a recipe the bundled data lists no
	-- trainer for (#1317).
	local alliance, profession = Load("Alliance", 35, true, POULTICE)
	alliance.spells[POULTICE] = "Simple Poultice"
	alliance.ns.TrainerFees[POULTICE] = nil
	alliance.ns.db.trainer[LEATHERWORKING] = { [POULTICE] = { 200, 90, 90, 0, side = "A" } }
	alliance.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	alliance.Advance(0)
	local poulticeNPC, poulticeNone = alliance.ns.NearestRecipeTrainer(profession, POULTICE)
	equal(poulticeNPC, nil, "a recipe with no listed trainer names no NPC")
	equal(poulticeNone, false, "and does not say no trainer of your faction teaches it")
	local poulticeLines = TrainerLines(alliance, profession, POULTICE)
	equal(poulticeLines[1], nil, "the tooltip never says no trainer of your faction teaches this recipe")
	local trainStep
	for _, step in ipairs(alliance.G.SkillUpForever.API.Professions({ steps = 25 })[1].steps) do
		if step.kind == "train" and step.spellID == POULTICE then
			trainStep = step
		end
	end
	equal(
		trainStep and trainStep.detail,
		"Leatherworking trainer \194\183 200c",
		"the public API step detail says the profession trainer and the saved fee"
	)
end

do
	-- Another side's seller visit is not proof that your faction cannot train there when QuestieDB has no record
	-- of the NPC (#1317).
	local alliance, profession = Load("Alliance", 35, false, UNA_ONLY)
	alliance.ns.db.sellers[UNA] = { items = {}, name = "Una", side = "H", build = alliance.build }
	local npc = alliance.ns.Catalogue.NPC(UNA)
	equal(npc and npc.name, "Una", "the visit names the NPC without QuestieDB")
	alliance.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	alliance.Advance(0)
	local npcID, none = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(npcID, nil, "another side's seller visit names no trainer of yours")
	equal(none, false, "and does not claim no trainer of your faction teaches it")
	local noLines, _, disabled = TrainerLines(alliance, profession, UNA_ONLY)
	equal(noLines[1], nil, "the tooltip has no faction line")
	equal(
		disabled[1],
		"Install QuestieDB to see vendors, quests and trainers, with waypoints to them.",
		"and it shows what to install"
	)
	equal(
		alliance.ns.TrainingFor(profession, UNA_ONLY),
		alliance.ns.TrainerFees[UNA_ONLY],
		"the recipe still returns its bundled training"
	)
end

do
	-- The same visit to an NPC QuestieDB does know as the other side's leaves the faction check as it was.
	local alliance, profession = Load("Alliance", 35, true, UNA_ONLY)
	alliance.ns.db.sellers[UNA] = { items = {}, name = "Una", side = "H", build = alliance.build }
	alliance.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	alliance.Advance(0)
	local _, none = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(none, true, "a seller visit does not hide what QuestieDB knows of the trainer")
	equal(alliance.ns.TrainingFor(profession, UNA_ONLY), nil, "and does not make the recipe trainable")
end

do
	-- Two trainers of yours, neither on this continent, and nothing to rank them by: none is named, but the recipe
	-- is still known to be taught by your faction (#1317).
	local alliance, profession = Load("Alliance", 35, true, UNA_ONLY)
	alliance.ns.TrainerSets[3] = { TELONIS, RANDAL }
	alliance.player.instance = 1
	alliance.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	alliance.Advance(0)
	local npcID, none = alliance.ns.NearestRecipeTrainer(profession, UNA_ONLY)
	equal(npcID, nil, "two usable trainers off this continent name nobody")
	equal(none, false, "and do not claim no trainer of yours teaches it")
end

-- Issue #1344: Master trainers refuse players below skill 200. A Horde Tailor at 170 training Black Mageweave
-- Leggings must be sent to Josef Gregorian, never closer Daryl Stack; at 205 or for a future step trained at
-- 205, Stack is fine. A racial skill modifier does not lift base skill past 200.
do
	local TAILORING = 197
	local LEGGINGS, FUTURE = 12049, 12080
	local STACK, JOSEF = 2399, 4576
	local BOLT = 4339
	local function LoadTailor(rank, modifier)
		local client = Client.load({
			boot = false,
			data = {
				Thresholds = {
					[LEGGINGS] = { 170, 190, 210, 230 },
					[FUTURE] = { 205, 225, 245, 265 },
				},
				RecipeData = {
					[LEGGINGS] = { skillLine = TAILORING, reagents = { { itemID = BOLT, quantity = 1 } } },
					[FUTURE] = { skillLine = TAILORING, reagents = { { itemID = BOLT, quantity = 1 } } },
				},
				TrainerFees = { [LEGGINGS] = { 3600, 170 }, [FUTURE] = { 4500, 205 } },
				TrainerSets = { [1] = { STACK, JOSEF } },
				RecipeTrainerSets = { [LEGGINGS] = 1, [FUTURE] = 1 },
				TrainerMinimumSkills = { [STACK] = 200 },
				TrainerRanks = {},
				ItemSellPrices = {},
				GatheredBy = {},
				VendorPrices = { [BOLT] = 100 },
				ProfessionTrainers = { [TAILORING] = { { STACK, { 225, 300 } }, { JOSEF, { 225 } } } },
			},
			questie = {
				npcs = {
					[STACK] = { name = "Daryl Stack", spawns = { [10] = { { 1, 1 } } }, side = "H" },
					[JOSEF] = { name = "Josef Gregorian", spawns = { [10] = { { 50, 50 } } }, side = "H" },
				},
				items = { [BOLT] = { class = 7, vendors = {} } },
				areas = { [10] = 10 },
			},
		})
		client.maps = { [0] = { mapID = 10, name = "Hillsbrad Foothills" } }
		client.areas = { [10] = "Hillsbrad Foothills" }
		client.player.faction = "Horde"
		client.professions = {
			{ name = "Tailoring", icon = 1, rank = rank, max = 225, id = TAILORING, modifier = modifier or 0 },
		}
		client.spells[LEGGINGS] = "Black Mageweave Leggings"
		client.spells[FUTURE] = "Future Tailoring Recipe"
		client.Boot()
		client.ns.Catalogue.EnsureProfession(TAILORING)
		client.Advance(0)
		return client, client.ns.PlayerProfessions()[TAILORING]
	end

	local c170, tailor170 = LoadTailor(170, 0)
	equal(
		c170.ns.NearestRecipeTrainer(tailor170, LEGGINGS),
		JOSEF,
		"at base 170 a recipe trained at 170 skips Master trainer Daryl Stack for Josef Gregorian"
	)
	equal(
		c170.ns.NearestRecipeTrainer(tailor170, FUTURE),
		STACK,
		"at base 170 a future step trained at 205 may name closer Master trainer Daryl Stack"
	)

	local cMod, tailorMod = LoadTailor(190, 15)
	equal(
		cMod.ns.NearestRecipeTrainer(tailorMod, LEGGINGS),
		JOSEF,
		"a racial modifier (190+15=205) does not qualify for a Master trainer asking 200 base skill"
	)

	local c205, tailor205 = LoadTailor(205, 0)
	equal(
		c205.ns.NearestRecipeTrainer(tailor205, LEGGINGS),
		STACK,
		"at base 205 the closer Master trainer Daryl Stack is eligible"
	)

	-- TravelCanPickTrainer respects the same minimum skill filter when the only placed trainer is a Master.
	local UNPLACED = 99999
	c170.G.ShortestPathForever = {
		API = {
			version = 2,
			Estimate = function()
				return 10
			end,
		},
	}
	c170.ns.TrainerSets[1] = { STACK, UNPLACED }
	equal(
		c170.ns.TravelCanPickTrainer(tailor170, LEGGINGS),
		false,
		"TravelCanPickTrainer ignores a Master trainer below 200 base skill"
	)
	c205.G.ShortestPathForever = c170.G.ShortestPathForever
	c205.ns.TrainerSets[1] = { STACK, UNPLACED }
	equal(
		c205.ns.TravelCanPickTrainer(tailor205, LEGGINGS),
		true,
		"TravelCanPickTrainer picks the Master trainer once base skill reaches 200"
	)
end

-- Issue #1344: when every trainer of a recipe this character can use has a minimum above the listed requirement,
-- ListedTraining raises the requirement without mutating TrainerFees, and late NPC reads invalidate cached plans.
do
	local TUNIC, CLOAK, SPEC_RECIPE, KNOWN = 10499, 10511, 10999, 10490
	local HAHRANA, CARYSSIA, SPEC_TRAINER = 11098, 7870, 7866
	local SPEC_SPELL = 10656
	local function LoadMaster(faction, withQuestie, ensureNow, hasSpec)
		local client = Client.load({
			boot = false,
			data = {
				Thresholds = {
					[KNOWN] = { 170, 195, 210, 225 },
					[TUNIC] = { 180, 200, 220, 240 },
					[CLOAK] = { 185, 205, 225, 245 },
					[SPEC_RECIPE] = { 180, 200, 220, 240 },
				},
				RecipeData = {
					[KNOWN] = { skillLine = LEATHERWORKING, reagents = { { itemID = THREAD, quantity = 10 } } },
					[TUNIC] = { skillLine = LEATHERWORKING, reagents = { { itemID = THREAD, quantity = 5 } } },
					[CLOAK] = { skillLine = LEATHERWORKING, reagents = { { itemID = THREAD, quantity = 1 } } },
					[SPEC_RECIPE] = { skillLine = LEATHERWORKING, reagents = { { itemID = THREAD, quantity = 5 } } },
				},
				TrainerFees = {
					[TUNIC] = { 3500, 180 },
					[CLOAK] = { 100, 185 },
					[SPEC_RECIPE] = { 3500, 180 },
				},
				TrainerSets = {
					[1] = { DRAKK, HAHRANA },
					[2] = { CARYSSIA, DRAKK, HAHRANA },
					[3] = { SPEC_TRAINER, DRAKK },
				},
				RecipeTrainerSets = { [TUNIC] = 1, [CLOAK] = 2, [SPEC_RECIPE] = 3 },
				TrainerAbilities = { [SPEC_TRAINER] = SPEC_SPELL },
				TrainerMinimumSkills = { [DRAKK] = 200, [HAHRANA] = 200 },
				TrainerRanks = { [LEATHERWORKING] = { { 300, 50000, 200, 35 } } },
				ItemSellPrices = {},
				GatheredBy = {},
				VendorPrices = { [THREAD] = 100 },
				ProfessionTrainers = { [LEATHERWORKING] = { { DRAKK, { 300 } }, { HAHRANA, { 300 } } } },
			},
			questie = withQuestie and {
				npcs = {
					[DRAKK] = { name = "Drakk Stonehand", spawns = { [10] = { { 1, 1 } } }, side = "A" },
					[HAHRANA] = { name = "Hahrana Ironhide", spawns = { [10] = { { 10, 10 } } }, side = "H" },
					[CARYSSIA] = { name = "Caryssia Moonhunter", spawns = { [10] = { { 50, 50 } } }, side = "A" },
					[SPEC_TRAINER] = { name = "Spec Trainer", spawns = { [10] = { { 60, 60 } } }, side = "A" },
				},
				items = { [THREAD] = { class = 7, vendors = {} } },
				areas = { [10] = 10 },
			} or nil,
		})
		client.maps = { [0] = { mapID = 10, name = "Feralas" } }
		client.areas = { [10] = "Feralas" }
		client.player.faction = faction
		client.professions = { { name = "Leatherworking", icon = 1, rank = 185, max = 225, id = LEATHERWORKING } }
		client.known[KNOWN] = true
		if hasSpec then
			client.known[SPEC_SPELL] = true
		end
		client.spells[KNOWN] = "Known Leather Recipe"
		client.spells[TUNIC] = "Nightscape Tunic"
		client.spells[CLOAK] = "Nightscape Cloak"
		client.spells[SPEC_RECIPE] = "Spec Recipe"
		client.Boot()
		client.ns.NoteLearnedRecipe(KNOWN, true)
		if ensureNow then
			client.ns.Catalogue.EnsureProfession(LEATHERWORKING)
			client.Advance(0)
		end
		return client, client.ns.PlayerProfessions()[LEATHERWORKING]
	end

	-- Recipe 10499: every trainer has minimum 200, so the floor is 200 even without QuestieDB.
	local bareHorde, bareProf = LoadMaster("Horde", false, false)
	local tunicRow = bareHorde.ns.ListedTraining(bareProf, TUNIC)
	equal(tunicRow and tunicRow[2], 200, "a recipe taught only by Master trainers raises its requirement to 200")
	equal(bareHorde.ns.TrainerFees[TUNIC][2], 180, "and never mutates ns.TrainerFees")
	equal(bareHorde.ns.LearnSource(bareProf, TUNIC).skill, 200, "LearnSource agrees with the raised requirement")
	local apiReq = bareHorde.G.SkillUpForever.API.RecipeRequirement(TUNIC)
	equal(apiReq and apiReq.skill, 200, "the public API agrees with the raised requirement")

	-- Account-wide visits record a recipe's own service requirement, not the trainer's speaking minimum, so the
	-- Master floor still applies (for both same-side and other-side visits) without mutating the saved row.
	local localVisit = { 3500, 180, 180, side = "H" }
	bareHorde.ns.db.trainer[LEATHERWORKING] = { [TUNIC] = localVisit }
	equal(
		bareHorde.ns.ListedTraining(bareProf, TUNIC)[2],
		200,
		"a same-side trainer visit still applies the Master floor"
	)
	equal(localVisit[2], 180, "and never mutates the saved same-side visit")
	localVisit.side = "A"
	equal(bareHorde.ns.ListedTraining(bareProf, TUNIC)[2], 200, "an other-side visit still applies the Master floor")
	equal(localVisit[2], 180, "and never mutates the saved other-side visit")

	local altHorde, altProf = LoadMaster("Horde", true, true)
	altHorde.ns.db.trainer[LEATHERWORKING] = { [TUNIC] = { 3500, 180, 180, side = "H" } }
	equal(
		altHorde.ns.NearestRecipeTrainer(altProf, TUNIC),
		HAHRANA,
		"after a 200+ alt saves a Master trainer visit, a lower-skill alt still gets Hahrana at 200"
	)

	-- Recipe 10511: Alliance has Caryssia (no minimum), so requirement stays 185 and skips closer Drakk at 185.
	local ally, allyProf = LoadMaster("Alliance", true, true)
	equal(ally.ns.ListedTraining(allyProf, CLOAK)[2], 185, "Alliance keeps 185 when Caryssia has no minimum")
	equal(ally.ns.NearestRecipeTrainer(allyProf, CLOAK), CARYSSIA, "and picks Caryssia over closer Drakk at 185")

	-- Recipe 10511 for Horde: before NPC reads, Caryssia's side is unknown so plan uses 185; once NPCs read,
	-- only Hahrana (200) is usable for Horde, invalidating the cached plan and raising the requirement to 200.
	local hordeLazy, hordeProf = LoadMaster("Horde", true, false)
	hordeLazy.ns.db.routeTargets[LEATHERWORKING] = 210
	local beforePlan = hordeLazy.ns.PlanRoute(hordeProf)
	local beforeReq
	for _, t in ipairs(beforePlan.training) do
		if t.recipeID == CLOAK then
			beforeReq = t.reqSkill
		end
	end
	equal(beforeReq, 185, "unread trainers initially leave Nightscape Cloak at 185 for Horde")
	hordeLazy.Advance(0)
	equal(hordeLazy.ns.ListedTraining(hordeProf, CLOAK)[2], 200, "once NPCs read, Horde raises Cloak to 200")
	local afterPlan = hordeLazy.ns.PlanRoute(hordeProf)
	local afterReq
	for _, t in ipairs(afterPlan.training) do
		if t.recipeID == CLOAK then
			afterReq = t.reqSkill
		end
	end
	equal(afterReq, 200, "the NPC read invalidated the plan so the route trains Cloak at 200")
	hordeLazy.ns.Catalogue.EnsureProfession(LEATHERWORKING)
	hordeLazy.Advance(0)
	equal(
		hordeLazy.ns.NearestRecipeTrainer(hordeProf, CLOAK),
		HAHRANA,
		"and Hahrana is still named for the step planned at 200"
	)

	-- Specialisation eligibility: ineligible non-Master trainer does not hold the floor down.
	local noSpec, noSpecProf = LoadMaster("Alliance", true, true, false)
	equal(
		noSpec.ns.ListedTraining(noSpecProf, SPEC_RECIPE)[2],
		200,
		"without the specialisation, only the Master trainer is eligible so the floor rises to 200"
	)
	local withSpec, withSpecProf = LoadMaster("Alliance", true, true, true)
	equal(
		withSpec.ns.ListedTraining(withSpecProf, SPEC_RECIPE)[2],
		180,
		"with the specialisation, the non-Master trainer keeps the requirement at 180"
	)
end

Client.report("recipe_trainer_spec")
