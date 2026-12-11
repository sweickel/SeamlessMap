# Packages downloaded dungeon map tiles into the addon.
# usage: python export_dungeons.py <dplan.json> <dir with <fileDataID>.blp> <addon dir>
# Writes <addon>/Dungeons/<fileDataID>.blp (copied as-is) and <addon>/DungeonMaps.lua
import json, os, shutil, sys

plan = json.load(open(sys.argv[1])); SRC = sys.argv[2]; OUT = sys.argv[3]
os.makedirs(f"{OUT}/Dungeons", exist_ok=True)

# entrance name -> (art name, floors to offer (None = all), floor shown first)
MAP = {
    "Blackfathom Deeps": ("Blackfathom Deeps", None, 1),
    "Blackrock Depths": ("Blackrock Depths", None, 1),
    "Lower Blackrock Spire": ("Blackrock Spire", None, 1),
    "Upper Blackrock Spire": ("Blackrock Spire", None, 1),
    "Dire Maul: East": ("Dire Maul", None, 1),
    "Dire Maul: North": ("Dire Maul", None, 1),
    "Dire Maul: West": ("Dire Maul", None, 1),
    "Gnomeregan": ("Gnomeregan", None, 1),
    "Maraudon": ("Maraudon", None, 1),
    "Ragefire Chasm": ("Ragefire Chasm", None, 1),
    "Razorfen Downs": ("Razorfen Downs", None, 1),
    "Razorfen Kraul": ("Razorfen Kraul", None, 1),
    "Scarlet Monastery: Graveyard": ("Scarlet Monastery", None, 1),
    "Scarlet Monastery: Library": ("Scarlet Monastery", None, 2),
    "Scarlet Monastery: Armory": ("Scarlet Monastery", None, 3),
    "Scarlet Monastery: Cathedral": ("Scarlet Monastery", None, 4),
    "Scholomance": ("ScholomanceOLD", None, 1),
    "Shadowfang Keep": ("Shadowfang Keep", None, 1),
    "Stratholme: Living": ("Stratholme", None, 1),
    "Stratholme: Undead": ("Stratholme", None, 2),
    "Sunken Temple": ("The Temple of Atal'Hakkar", None, 1),
    "The Deadmines": ("The Deadmines", None, 1),
    "The Stockade": ("The Stockade", None, 1),
    "Uldaman": ("Uldaman", None, 1),
    "Wailing Caverns": ("Wailing Caverns", None, 1),
}

by = {}
for p in sorted(plan, key=lambda p: p["id"]):
    by.setdefault(p["name"], []).append([f for _, _, f in sorted(map(tuple, p["tiles"]))])

missing = 0
for floors in by.values():
    for tiles in floors:
        for f in tiles:
            src = f"{SRC}/{f}.blp"
            if os.path.exists(src):
                shutil.copyfile(src, f"{OUT}/Dungeons/{f}.blp")
            else:
                missing += 1

with open(f"{OUT}/DungeonMaps.lua", "w", encoding="utf-8", newline="\n") as f:
    f.write("-- Built-in dungeon maps (generated): 12 tiles of 256px per floor, row by row,\n")
    f.write("-- files in Dungeons\\<id>.blp. `start` is the floor shown first.\n")
    f.write("local _, ns = ...\nlocal F = {\n")
    for art in sorted(by):
        f.write(f'\t["{art}"] = {{\n')
        for tiles in by[art]:
            f.write("\t\t{ " + ", ".join(map(str, tiles)) + " },\n")
        f.write("\t},\n")
    f.write("}\nns.DungeonMaps = {\n")
    for name, (art, _, start) in sorted(MAP.items()):
        if art in by:
            f.write(f'\t["{name}"] = {{ floors = F["{art}"], start = {min(start, len(by[art]))} }},\n')
    f.write("}\n")
print(len(by), "dungeons,", sum(len(v) for v in by.values()), "floors, missing tiles:", missing)
