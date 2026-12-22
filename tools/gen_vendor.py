#!/usr/bin/env python3
"""Generate vendor prices and recipe pattern sellers from the pinned Forever client (stdlib only)."""

import argparse
import re
import sys
from collections import defaultdict

from gen_thresholds import BUILD, ROOT, SOURCE_DATE, db2, download
from gen_trainer import CLASSICDB_COMMIT, classicdb, dump_tables

# Which items vendors sell is server data the client doesn't ship, so the list
# comes from LibPeriodicTable, kept to the items a vendor row of classic-db's npc_vendor or npc_vendor_template
# offers (LibPeriodicTable also lists items made by a spell or sold only in later expansions, #1070); the prices
# come from this build's ItemSparse.
PT_COMMIT = "130c6a9f73671f4ba80d17caa95f2f4cf3dbf81c"
PT_URL = (
    "https://raw.githubusercontent.com/doadin/libperiodictable-3-1/"
    f"{PT_COMMIT}/LibPeriodicTable-3.1-Tradeskill/LibPeriodicTable-3.1-Tradeskill.lua"
)
PT_SET = re.compile(r'\["Tradeskill\.Mat\.BySource\.Vendor"\]="([^"]*)"')
OUTPUT = ROOT / "Data" / "Vendor.lua"


def vendor_items(content):
    match = PT_SET.search(content)
    if not match:
        raise ValueError("LibPeriodicTable: Tradeskill.Mat.BySource.Vendor set not found")
    return sorted({int(entry.split(":")[0]) for entry in match[1].split(",") if entry})


def sold_items(vendor_rows, template_rows):
    """The items some classic-db vendor row offers."""
    return {int(row["item"]) for row in (*vendor_rows, *template_rows)}


def recipe_items(sparse_rows, effect_rows, effect_link_rows):
    """Client recipe items with a profession learn requirement and an item effect."""
    effect_ids = {int(row["ID"]) for row in effect_rows}
    linked = {int(row["ItemID"]) for row in effect_link_rows if int(row["ItemEffectID"]) in effect_ids}
    sparse = {int(row["ID"]): row for row in sparse_rows}
    return {
        item
        for item in linked
        if item in sparse
        and int(sparse[item].get("RequiredSkill") or 0) > 0
        and int(sparse[item].get("RequiredSkillRank") or 0) > 0
        and int(sparse[item].get("MinFactionID") or 0) == 0
        and not int(sparse[item].get("Flags_0") or 0) & 0x10
    }


ALLIANCE_GROUP, HORDE_GROUP = 2, 4


def faction_side(faction, faction_rows):
    """The side a classic-db creature faction serves: A or H when its FactionTemplate FriendGroup holds only that
    player group (Stormwind's 12 is FriendGroup 2, EnemyGroup 4), else "" for a vendor either side can use."""
    friends = faction_rows.get(int(faction), 0)
    alliance, horde = friends & ALLIANCE_GROUP, friends & HORDE_GROUP
    if alliance and not horde:
        return "A"
    if horde and not alliance:
        return "H"
    return ""


def vendor_items_by_npc(vendor_rows, template_rows, creature_templates, condition_free=False):
    """[npc] = items its own npc_vendor rows and its creature_template's VendorTemplateId rows offer."""
    direct, templates = defaultdict(set), defaultdict(set)
    for row in vendor_rows:
        if not condition_free or row["condition_id"] == "0":
            direct[int(row["entry"])].add(int(row["item"]))
    for row in template_rows:
        if not condition_free or row["condition_id"] == "0":
            templates[int(row["entry"])].add(int(row["item"]))
    items = {npc: set(found) for npc, found in direct.items()}
    for row in creature_templates:
        npc = int(row["Entry"])
        items.setdefault(npc, set()).update(templates[int(row["VendorTemplateId"] or 0)])
    return {npc: found for npc, found in items.items() if found}


def event_vendors(vendor_rows, template_rows, creature_rows, creature_templates, event_rows):
    """The NPCs whose vendors offer an item and whose every spawn is only during a positive game event."""
    items = vendor_items_by_npc(vendor_rows, template_rows, creature_templates)
    events = defaultdict(list)
    for row in event_rows:
        events[int(row["guid"])].append(int(row["event"]))
    spawns = defaultdict(list)
    for row in creature_rows:
        spawns[int(row["id"])].append(events.get(int(row["guid"])))
    return {
        npc
        for npc, offered in items.items()
        if offered and spawns.get(npc) and all(found and all(event > 0 for event in found) for found in spawns[npc])
    }


def event_only_items(vendor_rows, template_rows, creature_rows, creature_templates, event_only):
    """The items whose only spawned sellers are event-only vendors."""
    items = vendor_items_by_npc(vendor_rows, template_rows, creature_templates)
    spawned = {int(row["id"]) for row in creature_rows}
    sellers = defaultdict(set)
    for npc, offered in items.items():
        if npc in spawned:
            for item in offered:
                sellers[item].add(npc)
    return {item for item, npcs in sellers.items() if npcs <= event_only}


def pattern_sides(patterns, vendor_rows, template_rows, creature_rows, creature_templates, faction_rows):
    """[recipe item] = A, H or both, for condition-free vendors that have a spawn."""
    items = vendor_items_by_npc(vendor_rows, template_rows, creature_templates, condition_free=True)
    spawned = {int(row["id"]) for row in creature_rows}
    sides = defaultdict(set)
    for row in creature_templates:
        npc = int(row["Entry"])
        if npc not in spawned:
            continue
        side = faction_side(row["Faction"], faction_rows)
        for item in items.get(npc, ()):
            if item in patterns:
                sides[item].add(side)
    return {item: "" if "" in found or len(found) > 1 else next(iter(found)) for item, found in sorted(sides.items())}


def render(prices, patterns, event_vendors):
    lines = [
        "-- Generated by tools/gen_vendor.py; do not edit.",
        f"-- Items: LibPeriodicTable-3.1 Tradeskill.Mat.BySource.Vendor @ {PT_COMMIT[:12]} (LGPL-2.1),",
        f"-- kept to items an npc_vendor or npc_vendor_template row of CMaNGOS classic-db @ "
        f"{CLASSICDB_COMMIT[:7]} offers.",
        f"-- Prices: wago.tools ItemSparse BuyPrice / VendorStackCount, wow_classic_beta {BUILD}, {SOURCE_DATE}.",
        "-- Pattern sides: creature_template spawns and FactionTemplate FriendGroup, condition_id 0.",
        "-- Event vendors: game_event_creature spawns with a positive event and no other spawn.",
        "---@type string, SkillUpNamespace",
        "local _, ns = ...",
        "",
        "-- [itemID] = copper per unit",
        "ns.VendorPrices = {",
    ]
    for item_id, name, copper in prices:
        value = int(copper) if copper == int(copper) else copper
        lines.append(f"\t[{item_id}] = {value}, -- {name}")
    lines += [
        "}",
        "",
        '-- [recipe item] = "A", "H" or "" for condition-free spawned vendors',
        "-- stylua: ignore",
        "ns.VendorPatternSides = {",
    ]
    lines += [f'\t[{item}] = "{side}",' for item, side in sorted(patterns.items())]
    lines += [
        "}",
        "",
        "-- [npc] = true for vendors that spawn only during a game event, so they are a source only once visited",
        "ns.EventVendors = {",
    ]
    lines += [f"\t[{npc}] = true, -- {name}" for npc, name in sorted(event_vendors.items())]
    lines.append("}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--refresh", action="store_true", help="redownload the pinned sources")
    mode.add_argument("--offline", action="store_true", help="use cached sources only")
    args = parser.parse_args()

    tables = dump_tables(
        classicdb(args.refresh, args.offline),
        ("npc_vendor", "npc_vendor_template", "creature", "creature_template", "game_event_creature"),
    )
    event_only = event_vendors(
        tables["npc_vendor"],
        tables["npc_vendor_template"],
        tables["creature"],
        tables["creature_template"],
        tables["game_event_creature"],
    )
    hidden = event_only_items(
        tables["npc_vendor"],
        tables["npc_vendor_template"],
        tables["creature"],
        tables["creature_template"],
        event_only,
    )
    sold = sold_items(tables["npc_vendor"], tables["npc_vendor_template"])
    listed = vendor_items(download(PT_URL, f"PT-Tradeskill-{PT_COMMIT}.lua", args.refresh, args.offline))
    unsold = [item_id for item_id in listed if item_id not in sold]
    listed = [item_id for item_id in listed if item_id in sold and item_id not in hidden]
    items = {
        int(row["ID"]): row
        for row in db2(
            "ItemSparse",
            [
                "ID",
                "Display_lang",
                "BuyPrice",
                "VendorStackCount",
                "MinFactionID",
                "Flags_0",
                "RequiredSkill",
                "RequiredSkillRank",
            ],
            args.refresh,
            args.offline,
        )
    }
    patterns = recipe_items(
        list(items.values()),
        db2("ItemEffect", ["ID", "SpellID"], args.refresh, args.offline),
        db2("ItemXItemEffect", ["ItemID", "ItemEffectID"], args.refresh, args.offline),
    )
    faction_rows = {
        int(row["ID"]): int(row["FriendGroup"])
        for row in db2("FactionTemplate", ["ID", "FriendGroup"], args.refresh, args.offline)
    }
    sides = pattern_sides(
        patterns,
        tables["npc_vendor"],
        tables["npc_vendor_template"],
        tables["creature"],
        tables["creature_template"],
        faction_rows,
    )
    sides = {item: side for item, side in sides.items() if item not in hidden}
    prices, absent = [], []
    price_ids = sorted(set(listed) | set(sides))
    for item_id in price_ids:
        row = items.get(item_id)
        if not row or int(row["MinFactionID"] or 0) != 0 or int(row["BuyPrice"]) <= 0:
            absent.append(item_id)
            continue
        stack = int(row["VendorStackCount"])
        if stack <= 0:
            raise ValueError(f"ItemSparse {item_id}: VendorStackCount {stack}, so no unit price")
        per_unit = int(row["BuyPrice"]) / stack
        prices.append((item_id, row["Display_lang"], per_unit))
    sides = {item: side for item, side in sides.items() if item in {row[0] for row in prices}}
    names = {int(row["Entry"]): row["Name"] for row in tables["creature_template"]}
    event_names = {npc: names[npc] for npc in event_only}
    OUTPUT.write_text(render(prices, sides, event_names), encoding="utf-8")
    print(
        f"{len(prices)} vendor items written, including {len(sides)} patterns; "
        f"{len(absent)} missing prices or reputation gates: {absent}; "
        f"{len(unsold)} listed items with no classic-db vendor row: {unsold}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
