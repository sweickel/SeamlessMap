import csv, sys, math, collections
d = sys.argv[1]; out = sys.argv[2]
def rows(n): return list(csv.DictReader(open(f"{d}/{n}.csv", encoding="utf-8")))
names = {int(r["ID"]): r["Name_lang"] for r in rows("UiMap")}
art = collections.defaultdict(list)
for r in rows("UiMapXMapArt"):
    art[int(r["UiMapID"])].append((int(r["PhaseID"]), int(r["UiMapArtID"])))
tiles = collections.defaultdict(list)
for r in rows("WorldMapOverlayTile"):
    tiles[int(r["WorldMapOverlayID"])].append((int(r["LayerIndex"]), int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
ov = collections.defaultdict(list)
for r in rows("WorldMapOverlay"):
    ov[int(r["UiMapArtID"])].append(r)
lines = ["-- Generated from wago.tools DB2 (WorldMapOverlay/WorldMapOverlayTile) for wowf build 1.60.1.71309.",
         "-- [uiMapID] = { {textureWidth, textureHeight, offsetX, offsetY, fileDataID, ...}, ... }",
         "local _, ns = ...", "ns.Overlays = {"]
report = []
for mid in sorted(names):
    arts = sorted(art.get(mid, []))
    if not arts: continue
    artid = arts[0][1]
    ents = []
    for r in sorted(ov.get(artid, []), key=lambda r: int(r["ID"])):
        w, h = int(r["TextureWidth"]), int(r["TextureHeight"])
        t = sorted(x for x in tiles[int(r["ID"])] if x[0] == 0)
        cols, rws = math.ceil(w/256), math.ceil(h/256)
        if len(t) != cols*rws:
            report.append(f"  tile mismatch map {mid} overlay {r['ID']}: {len(t)} vs {cols}x{rws}")
            continue
        ids = [x[3] for x in sorted(t, key=lambda x: (x[1], x[2]))]
        ents.append("{%d,%d,%s,%s,%s}" % (w, h, r["OffsetX"], r["OffsetY"], ",".join(map(str, ids))))
    report.append(f"{mid} {names[mid]}: art {artid} phases {len(arts)} overlays {len(ents)}")
    if ents:
        lines.append(f"\t[{mid}] = {{ -- {names[mid]}")
        lines += ["\t\t" + e + "," for e in ents]
        lines.append("\t},")
lines.append("}")
open(out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
print("\n".join(report))
