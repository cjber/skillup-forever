-- Run from the repository root: luajit tests/rank_trainer_spec.lua
-- Issue #1057: a rank step went to any trainer whose cap covered the rank, so Expert Leatherworking named an
-- Artisan trainer in the Hinterlands. Over the shipped data, every rank step may resolve only to a trainer
-- whose own rank list holds that rank.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local c = Client.load({ auctionator = false })
local ns = c.ns
local Catalogue = ns.Catalogue

local function Teaches(skillLine, npcID, cap)
	for _, row in ipairs(ns.ProfessionTrainers[skillLine]) do
		if row[1] == npcID then
			for _, taught in ipairs(row[2]) do
				if taught == cap then
					return true
				end
			end
		end
	end
	return false
end

local checked = 0
for skillLine, ranks in pairs(ns.TrainerRanks) do
	for _, rank in ipairs(ranks) do
		local cap = rank[1]
		for _, npcID in ipairs(Catalogue.Trainers(skillLine, cap)) do
			checked = checked + 1
			equal(
				Teaches(skillLine, npcID, cap),
				true,
				("skill %d rank %d: trainer %d teaches it"):format(skillLine, cap, npcID)
			)
		end
	end
end
for skillLine, trainers in pairs(ns.ProfessionTrainers) do
	local caps = {}
	for _, rank in ipairs(ns.TrainerRanks[skillLine] or {}) do
		caps[rank[1]] = true
	end
	for _, row in ipairs(trainers) do
		for _, cap in ipairs(row[2]) do
			equal(caps[cap], true, ("skill %d trainer %d: rank %d is a known rank"):format(skillLine, row[1], cap))
		end
	end
end

-- The reported case: Leatherworking Expert is Telonis and Una, never the Artisan trainers.
local expert = Catalogue.Trainers(165, 225)
table.sort(expert)
equal(table.concat(expert, ","), "3007,4212,7870", "Expert Leatherworking trainers")
for _, artisan in ipairs({ 11097, 11098 }) do
	equal(Teaches(165, artisan, 225), false, "Artisan trainer " .. artisan .. " does not teach Expert")
end
-- Brikk Keencraft teaches Artisan Blacksmithing in Forever, not Expert (#1135).
local brikk, expertSmithing = 2836, {}
for _, npcID in ipairs(Catalogue.Trainers(164, 225)) do
	expertSmithing[npcID] = true
end
equal(expertSmithing[brikk], nil, "Expert Blacksmithing never names Brikk Keencraft")
equal(expertSmithing[3355], true, "Saru Steelfury still teaches Expert Blacksmithing")
equal(expertSmithing[4258], true, "Bengus Deepforge still teaches Expert Blacksmithing")
equal(Teaches(164, brikk, 300), true, "Brikk Keencraft still teaches Artisan Blacksmithing")
-- Timothy teaches Artisan Tailoring in Forever. Expert routes still have a trainer on each faction.
local tailoring, timothy = 197, 11052
local expertTailoring = {}
for _, npcID in ipairs(Catalogue.Trainers(tailoring, 225)) do
	expertTailoring[npcID] = true
end
equal(expertTailoring[timothy], nil, "Expert Tailoring never names Timothy Worthington (#1148)")
equal(expertTailoring[1346], true, "Georgio Bolero still teaches Expert Tailoring")
equal(expertTailoring[4576], true, "Josef Gregorian still teaches Expert Tailoring")
equal(Teaches(tailoring, timothy, 300), true, "Timothy Worthington still teaches Artisan Tailoring")
equal(checked > 0, true, "the shipped rank trainers were read")

-- Issue #1344: Master trainers who list Expert rank in classic-db (such as Daryl Stack for Tailoring) still
-- refuse players below 200 base skill; NearestTrainer skips them below 200 and allows them at 200+.
do
	local stack, josef = 2399, 4576
	local function LoadHordeTailor(rank)
		local client = Client.load({
			boot = false,
			auctionator = false,
			questie = {
				npcs = {
					[stack] = { name = "Daryl Stack", spawns = { [10] = { { 1, 1 } } }, side = "H" },
					[josef] = { name = "Josef Gregorian", spawns = { [10] = { { 50, 50 } } }, side = "H" },
				},
				items = {},
				areas = { [10] = 10 },
			},
		})
		client.maps = { [0] = { mapID = 10, name = "Hillsbrad Foothills" } }
		client.areas = { [10] = "Hillsbrad Foothills" }
		client.player.faction = "Horde"
		client.professions = { { name = "Tailoring", icon = 1, rank = rank, max = 225, id = tailoring } }
		client.Boot()
		client.ns.Catalogue.EnsureProfession(tailoring)
		client.Advance(0)
		return client.ns, client.ns.PlayerProfessions()[tailoring]
	end

	local ns150, prof150 = LoadHordeTailor(150)
	equal(
		ns150.NearestTrainer(prof150, 225),
		josef,
		"Expert Tailoring at skill 150 skips closer Master trainer Daryl Stack for Josef Gregorian"
	)
	equal(
		ns150.NearestTrainer(prof150, 300),
		stack,
		"Artisan Tailoring (requires 200) still allows closer Master trainer Daryl Stack"
	)

	local ns205, prof205 = LoadHordeTailor(205)
	equal(
		ns205.NearestTrainer(prof205, 225),
		stack,
		"at skill 205 Master trainer Daryl Stack is eligible for rank training"
	)
end

Client.report("rank_trainer_spec")
