import csv, json, os, subprocess, sys, time
VER = "5.5.4.71317"; OUT = "dtex"
os.makedirs(OUT, exist_ok=True)
R = lambda n: list(csv.DictReader(open(f"db2d/{n}.csv", encoding="utf-8")))
want = ['Blackfathom Deeps','Blackrock Depths','Blackrock Spire','Dire Maul','Gnomeregan','Maraudon','Ragefire Chasm','Razorfen Downs','Razorfen Kraul','Scarlet Monastery','ScholomanceOLD','Shadowfang Keep','Stratholme','The Deadmines','The Stockade',"The Temple of Atal'Hakkar",'Uldaman','Wailing Caverns']
maps = [r for r in R("UiMap") if r["Type"] == "4" and r["Name_lang"] in want and r["ID"] not in ("435", "436")]
x = {r["UiMapID"]: r["UiMapArtID"] for r in R("UiMapXMapArt")}
tiles = {}
for t in R("UiMapArtTile"):
    if t["LayerIndex"] == "0": tiles.setdefault(t["UiMapArtID"], []).append((int(t["RowIndex"]), int(t["ColIndex"]), int(t["FileDataID"])))
plan = []
for m in sorted(maps, key=lambda r: int(r["ID"])):
    a = x.get(m["ID"]); ts = sorted(tiles.get(a, []))
    plan.append(dict(id=int(m["ID"]), name=m["Name_lang"], parent=int(m["ParentUiMapID"]), tiles=ts))
json.dump(plan, open("dplan.json", "w"))
fids = sorted({f for p in plan for _, _, f in p["tiles"]})
print(len(plan), "floors", len(fids), "files", [len(p["tiles"]) for p in plan][:12])
if len(sys.argv) > 1 and sys.argv[1] == "go":
    for i, fid in enumerate(fids):
        b = f"{OUT}/{fid}.blp"
        if os.path.exists(b) and os.path.getsize(b) > 1000: continue
        for attempt in range(6):
            r = subprocess.run(["curl", "-s", "-o", b, "-w", "%{http_code}", f"https://wago.tools/api/casc/{fid}?version={VER}"], capture_output=True, text=True)
            if r.stdout.strip() == "200": break
            if os.path.exists(b): os.remove(b)
            print("retry", fid, r.stdout.strip(), flush=True); time.sleep(60)
        time.sleep(1.5)
        if i % 50 == 0: print(i, "/", len(fids), flush=True)
    print("done", len([f for f in os.listdir(OUT)]), flush=True)
