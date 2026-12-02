"""Builds BigAuction/Data/Recipes.lua: who teaches each profession recipe, and where.

    python3 -I tools/recipe-db/build.py <ClassicDB_1_12_1_*.sql> <pfQuest dir> BigAuction/Data/Recipes.lua

Facts about the original world (1.12):
  - CMaNGOS classic-db (https://github.com/cmangos/classic-db): which trainers
    teach which recipe (skill required, cost), which merchants sell recipe
    items, which quests reward them, which item teaches which recipe.
  - pfQuest's database (https://github.com/shagu/pfQuest, MIT License): NPC and
    object names in English and Korean, where they stand, and who drops what.
Both are read as data: the Lua files are parsed, never run.
"""
import os
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luadata  # noqa: E402
import sqldump  # noqa: E402

PROFESSIONS = {171: "Alchemy", 164: "Blacksmithing", 333: "Enchanting", 202: "Engineering", 165: "Leatherworking",
               197: "Tailoring", 185: "Cooking", 129: "First Aid", 186: "Mining"}
LEARN, CREATE_ITEM, ENCHANT_ITEM = 36, 24, 53
MAX_DROPS = 3        # mobs listed per recipe item
WORLD_DROP = 12      # more mobs than this: a world drop
MAX_OBJECTS = 2
MAX_QUESTS = 3


def main(sql_path, pfquest_dir, out_path):
    db = sqldump.load(sql_path, {
        "creature_template", "npc_trainer", "npc_trainer_template", "npc_vendor", "npc_vendor_template",
        "item_template", "spell_template", "quest_template", "creature_questrelation",
    })
    pf = {}
    for file in ("units.lua", "objects.lua", "items.lua", "enUS/units.lua", "koKR/units.lua", "enUS/objects.lua",
                 "koKR/objects.lua", "enUS/quests.lua", "koKR/quests.lua", "enUS/zones.lua", "koKR/zones.lua",
                 "enUS/items.lua", "koKR/items.lua"):
        pf.update(luadata.load(os.path.join(pfquest_dir, "db", file)))
    units, objects, pf_items = pf[("units", "data")], pf[("objects", "data")], pf[("items", "data")]

    spells = {row["Id"]: row for row in db["spell_template"]}

    def taught(spell_id):
        """The recipe a "learn" spell teaches."""
        spell = spells.get(spell_id)
        if not spell:
            return None
        for k in (1, 2, 3):
            if spell["Effect%d" % k] == LEARN and spell["EffectTriggerSpell%d" % k]:
                return spell["EffectTriggerSpell%d" % k]
        return None

    def crafted(spell_id):
        """The item a recipe makes (0 for enchantments), None when it is no recipe."""
        spell = spells.get(spell_id)
        if not spell:
            return None
        for k in (1, 2, 3):
            if spell["Effect%d" % k] == CREATE_ITEM and spell["EffectItemType%d" % k]:
                return spell["EffectItemType%d" % k]
        if any(spell["Effect%d" % k] == ENCHANT_ITEM for k in (1, 2, 3)):
            return 0
        return None

    def spawned(table, npc_id):
        entry = table.get(npc_id)
        return bool(entry and entry.get("coords"))

    templates = {row["Entry"]: row for row in db["creature_template"]}
    recipes = defaultdict(lambda: {"trainers": set(), "items": set(), "skill": None, "rank": None, "cost": None})

    # trainers
    trainer_rows = defaultdict(list)
    for row in db["npc_trainer"]:
        trainer_rows[("npc", row["entry"])].append(row)
    for row in db["npc_trainer_template"]:
        trainer_rows[("template", row["entry"])].append(row)
    for npc_id, template in templates.items():
        if not spawned(units, npc_id):
            continue
        rows = trainer_rows.get(("npc", npc_id), []) + trainer_rows.get(("template", template["TrainerTemplateId"]), [])
        for row in rows:
            if row["reqskill"] not in PROFESSIONS:
                continue
            recipe_id = taught(row["spell"]) or row["spell"]
            if crafted(recipe_id) is None:
                continue
            recipe = recipes[recipe_id]
            recipe["trainers"].add(npc_id)
            recipe["skill"] = row["reqskill"]
            recipe["rank"] = row["reqskillvalue"]
            if row["spellcost"] and (recipe["cost"] is None or row["spellcost"] < recipe["cost"]):
                recipe["cost"] = row["spellcost"]

    # recipe items and how to get them
    vendors = defaultdict(dict)  # itemID -> {npc: limited}
    vendor_rows = defaultdict(list)
    for row in db["npc_vendor"]:
        vendor_rows[("npc", row["entry"])].append(row)
    for row in db["npc_vendor_template"]:
        vendor_rows[("template", row["entry"])].append(row)
    for npc_id, template in templates.items():
        if not spawned(units, npc_id):
            continue
        for row in vendor_rows.get(("npc", npc_id), []) + vendor_rows.get(("template", template["VendorTemplateId"]), []):
            vendors[row["item"]][npc_id] = vendors[row["item"]].get(npc_id, False) or (row["maxcount"] or 0) > 0

    givers = defaultdict(list)
    for row in db["creature_questrelation"]:
        givers[row["quest"]].append(row["id"])
    rewards = defaultdict(list)  # itemID -> quests
    for quest in db["quest_template"]:
        for column in ["RewItemId%d" % k for k in range(1, 5)] + ["RewChoiceItemId%d" % k for k in range(1, 7)]:
            if quest[column]:
                rewards[quest[column]].append(quest["entry"])

    items = {}
    for item in db["item_template"]:
        if item["class"] != 9:
            continue
        recipe_id = None
        for k in range(1, 6):
            recipe_id = recipe_id or taught(item["spellid_%d" % k])
        if not recipe_id or crafted(recipe_id) is None:
            continue
        item_id = item["entry"]
        sources = pf_items.get(item_id, {})
        drops = sorted(((chance, npc) for npc, chance in (sources.get("U") or {}).items() if spawned(units, npc)), reverse=True)
        chests = sorted(((chance, obj) for obj, chance in (sources.get("O") or {}).items() if spawned(objects, obj)), reverse=True)
        sellers = vendors.get(item_id, {})
        quests = sorted(set(q for q in rewards.get(item_id, []) if (q in pf[("quests", "enUS")])))
        if not (drops or chests or sellers or quests):
            continue  # nobody in the world hands it out
        entry = {
            "rank": item["RequiredSkillRank"] or None,
            "price": item["BuyPrice"] or None,
            "vendors": sorted(sellers),
            "limited": sorted(npc for npc, limited in sellers.items() if limited),
            "drops": [(npc, chance) for chance, npc in drops[:MAX_DROPS]],
            "dropCount": len(drops),
            "objects": [(obj, chance) for chance, obj in chests[:MAX_OBJECTS]],
            "quests": quests[:MAX_QUESTS],
            "rep": (item["RequiredReputationFaction"], item["RequiredReputationRank"])
            if item["RequiredReputationFaction"] else None,
        }
        items[item_id] = entry
        recipe = recipes[recipe_id]
        recipe["items"].add(item_id)
        recipe["skill"] = recipe["skill"] or item["RequiredSkill"]
        if recipe["rank"] is None and item["RequiredSkillRank"]:
            recipe["rank"] = item["RequiredSkillRank"]

    # keep profession recipes only
    recipes = {rid: r for rid, r in recipes.items() if r["skill"] in PROFESSIONS and (r["trainers"] or r["items"])}

    # trainers come in groups that teach the same: store each group once
    groups, group_index = [], {}
    for recipe in recipes.values():
        key = tuple(sorted(recipe["trainers"]))
        if key and key not in group_index:
            group_index[key] = len(groups) + 1
            groups.append(key)
        recipe["group"] = group_index.get(key)

    products = defaultdict(set)
    for rid in recipes:
        product = crafted(rid)
        if product:
            products[product].add(rid)

    # everyone and everything named in it
    names = {kind: (pf[(kind, "enUS")], pf[(kind, "koKR")]) for kind in ("units", "objects", "quests", "zones")}
    npc_ids, object_ids, quest_ids = set(), set(), set()
    for group in groups:
        npc_ids.update(group)
    for entry in items.values():
        npc_ids.update(entry["vendors"])
        npc_ids.update(npc for npc, _ in entry["drops"])
        object_ids.update(obj for obj, _ in entry["objects"])
        quest_ids.update(entry["quests"])
    for quest in quest_ids:
        for npc in givers.get(quest, [])[:1]:
            if spawned(units, npc):
                npc_ids.add(npc)

    areas = set()

    def place(table, ident):
        coords = luadata.array(table[ident]["coords"])
        first = luadata.array(coords[0])
        areas.add(first[2])
        return first[2], round(first[0], 1), round(first[1], 1), len(coords)

    def localized(kind, ident, fallback=None):
        en, ko = names[kind][0].get(ident), names[kind][1].get(ident)
        if isinstance(en, dict):
            en, ko = en.get("T"), (ko or {}).get("T")
        en = en or fallback
        return en, (ko if ko and ko != en else None)

    npcs = {}
    for npc in sorted(npc_ids):
        en, ko = localized("units", npc, templates.get(npc, {}).get("Name"))
        area, x, y, count = place(units, npc)
        npcs[npc] = (en, ko, area, x, y, units[npc].get("fac") or "", count)
    objs = {}
    for obj in sorted(object_ids):
        en, ko = localized("objects", obj)
        area, x, y, count = place(objects, obj)
        objs[obj] = (en, ko, area, x, y, count)
    quests = {}
    for quest in sorted(quest_ids):
        en, ko = localized("quests", quest)
        giver = next((npc for npc in givers.get(quest, []) if npc in npcs), None)
        quests[quest] = (en, ko, giver)
    zones = {}
    for area in sorted(areas):
        en, ko = localized("zones", area)
        zones[area] = (en, ko)

    write(out_path, recipes, groups, items, npcs, objs, quests, zones, products)
    print("recipes %d (trainer %d, item %d), recipe items %d, trainer groups %d, npcs %d, objects %d, quests %d" % (
        len(recipes), sum(1 for r in recipes.values() if r["trainers"]), sum(1 for r in recipes.values() if r["items"]),
        len(items), len(groups), len(npcs), len(objs), len(quests)))


def lua(value):
    if value is None:
        return "nil"
    if value is True or value is False:
        return "true" if value else "false"
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'
    if isinstance(value, float):
        text = ("%.1f" % value).rstrip("0").rstrip(".")
        return text
    if isinstance(value, (list, tuple)):
        return "{" + ",".join(lua(v) for v in value) + "}"
    return str(value)


def write(path, recipes, groups, items, npcs, objs, quests, zones, products):
    out = []
    w = out.append
    w("-- GENERATED by tools/recipe-db/build.py from CMaNGOS classic-db and pfQuest's database")
    w("-- (MIT License, see THIRD_PARTY_NOTICES.md). Do not edit by hand.")
    w("--")
    w("-- recipes[recipeID] = { skill, rank, cost, trainer group, { recipe items } }")
    w("-- groups[n]         = { trainer NPCs }")
    w("-- items[itemID]     = { rank, price, { vendors }, { limited vendors }, { mob, chance, ... }, mobs dropping it,")
    w("--                       { object, chance, ... }, { quests }, reputation faction, reputation rank }")
    w("-- npcs[npcID]       = { enUS name, koKR name, area, x, y, faction (A/H/AH), spawns }")
    w("-- objects[id]       = { enUS name, koKR name, area, x, y, spawns }")
    w("-- quests[questID]   = { enUS title, koKR title, quest giver }")
    w("-- zones[areaID]     = { enUS name, koKR name }")
    w("-- products[itemID]  = recipeID making it (only when one recipe does)")
    w("local _, ns = ...")
    w("local D = {}")
    w("ns.RecipeData = D")
    w("D.recipes = {")
    for rid in sorted(recipes):
        r = recipes[rid]
        w("[%d]={%s,%s,%s,%s,%s}," % (rid, lua(r["skill"]), lua(r["rank"]), lua(r["cost"]), lua(r["group"]),
                                     lua(sorted(r["items"])) if r["items"] else "nil"))
    w("}")
    w("D.groups = {")
    for group in groups:
        w(lua(list(group)) + ",")
    w("}")
    w("D.items = {")
    for item_id in sorted(items):
        e = items[item_id]
        drops = [v for pair in e["drops"] for v in pair]
        chests = [v for pair in e["objects"] for v in pair]
        rep = e["rep"] or (None, None)
        w("[%d]={%s,%s,%s,%s,%s,%s,%s,%s,%s,%s}," % (
            item_id, lua(e["rank"]), lua(e["price"]), lua(e["vendors"]), lua(e["limited"]), lua(drops),
            lua(e["dropCount"]), lua(chests), lua(e["quests"]), lua(rep[0]), lua(rep[1])))
    w("}")
    w("D.npcs = {")
    for npc, row in sorted(npcs.items()):
        w("[%d]=%s," % (npc, lua(list(row))))
    w("}")
    w("D.objects = {")
    for obj, row in sorted(objs.items()):
        w("[%d]=%s," % (obj, lua(list(row))))
    w("}")
    w("D.quests = {")
    for quest, row in sorted(quests.items()):
        w("[%d]=%s," % (quest, lua(list(row))))
    w("}")
    w("D.zones = {")
    for area, row in sorted(zones.items()):
        w("[%d]=%s," % (area, lua(list(row))))
    w("}")
    w("D.products = {")
    for product in sorted(products):
        if len(products[product]) == 1:
            w("[%d]=%d," % (product, next(iter(products[product]))))
    w("}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(out) + "\n")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
