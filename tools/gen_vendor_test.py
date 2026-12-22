import unittest
from pathlib import Path

import gen_vendor


class SoldItemsTest(unittest.TestCase):
    def test_an_item_needs_a_vendor_row(self):
        sold = gen_vendor.sold_items([{"item": "2318"}], [{"item": "4400"}])
        self.assertEqual(sold, {2318, 4400})
        self.assertNotIn(15409, sold)

    def test_the_deeprock_salts_are_not_bundled(self):
        data = (Path(__file__).resolve().parent.parent / "Data" / "Vendor.lua").read_text(encoding="utf-8")
        for item in (8150, 15409):
            self.assertNotRegex(data, rf"\[{item}\]")


class PatternSellersTest(unittest.TestCase):
    def test_only_spawned_condition_free_vendors_and_their_side_count(self):
        sides = gen_vendor.pattern_sides(
            {200, 201, 202},
            [
                {"entry": "10", "item": "200", "condition_id": "0"},
                {"entry": "11", "item": "201", "condition_id": "1"},
            ],
            [{"entry": "20", "item": "202", "condition_id": "0"}],
            [{"id": "10"}, {"id": "12"}],
            [
                {"Entry": "10", "Faction": "100", "VendorTemplateId": "0"},
                {"Entry": "11", "Faction": "200", "VendorTemplateId": "0"},
                {"Entry": "12", "Faction": "200", "VendorTemplateId": "20"},
            ],
            {100: 2, 200: 4},
        )
        self.assertEqual(sides, {200: "A", 202: "H"})

    def test_reputation_items_are_not_pattern_sellers(self):
        self.assertEqual(
            gen_vendor.recipe_items(
                [
                    {"ID": "200", "RequiredSkill": "185", "RequiredSkillRank": "1", "MinFactionID": "0"},
                    {"ID": "201", "RequiredSkill": "185", "RequiredSkillRank": "1", "MinFactionID": "72"},
                ],
                [{"ID": "1", "SpellID": "101"}],
                [{"ItemID": "200", "ItemEffectID": "1"}, {"ItemID": "201", "ItemEffectID": "1"}],
            ),
            {200},
        )

    def test_an_item_sold_by_both_factions_is_unrestricted(self):
        rows = [
            {"entry": "10", "item": "200", "condition_id": "0"},
            {"entry": "11", "item": "200", "condition_id": "0"},
        ]
        sides = gen_vendor.pattern_sides(
            {200},
            rows,
            [],
            [{"id": "10"}, {"id": "11"}],
            [
                {"Entry": "10", "Faction": "100", "VendorTemplateId": "0"},
                {"Entry": "11", "Faction": "200", "VendorTemplateId": "0"},
            ],
            {100: 2, 200: 4},
        )
        self.assertEqual(sides, {200: ""})


class EventVendorsTest(unittest.TestCase):
    @staticmethod
    def templates(*npcs):
        return [{"Entry": str(npc), "Faction": "100", "VendorTemplateId": "0"} for npc in npcs]

    def test_all_spawns_in_an_event_are_event_vendors(self):
        vendors = [{"entry": "10", "item": "200", "condition_id": "0"}]
        found = gen_vendor.event_vendors(
            vendors,
            [],
            [{"guid": "1", "id": "10"}, {"guid": "2", "id": "10"}],
            self.templates(10),
            [{"guid": "1", "event": "2"}, {"guid": "2", "event": "2"}],
        )
        self.assertEqual(found, {10})

    def test_a_template_vendor_counts(self):
        found = gen_vendor.event_vendors(
            [],
            [{"entry": "20", "item": "200", "condition_id": "0"}],
            [{"guid": "1", "id": "10"}],
            [{"Entry": "10", "Faction": "100", "VendorTemplateId": "20"}],
            [{"guid": "1", "event": "2"}],
        )
        self.assertEqual(found, {10})

    def test_one_ordinary_spawn_keeps_the_vendor_out(self):
        found = gen_vendor.event_vendors(
            [{"entry": "10", "item": "200", "condition_id": "0"}],
            [],
            [{"guid": "1", "id": "10"}, {"guid": "2", "id": "10"}],
            self.templates(10),
            [{"guid": "1", "event": "2"}],
        )
        self.assertEqual(found, set())

    def test_a_negative_event_does_not_count(self):
        found = gen_vendor.event_vendors(
            [{"entry": "10", "item": "200", "condition_id": "0"}],
            [],
            [{"guid": "1", "id": "10"}],
            self.templates(10),
            [{"guid": "1", "event": "-27"}],
        )
        self.assertEqual(found, set())

    def test_an_item_sold_by_an_ordinary_vendor_too_stays_priced(self):
        vendors = [
            {"entry": "10", "item": "200", "condition_id": "0"},
            {"entry": "20", "item": "200", "condition_id": "0"},
            {"entry": "10", "item": "201", "condition_id": "0"},
        ]
        creature_rows = [{"guid": "1", "id": "10"}, {"guid": "2", "id": "20"}]
        templates = self.templates(10, 20)
        event_only = gen_vendor.event_vendors(vendors, [], creature_rows, templates, [{"guid": "1", "event": "2"}])
        self.assertEqual(event_only, {10})
        hidden = gen_vendor.event_only_items(vendors, [], creature_rows, templates, event_only)
        self.assertEqual(hidden, {201})


if __name__ == "__main__":
    unittest.main()
