import csv, math, os, sys, collections, urllib.request, concurrent.futures as cf
from PIL import Image
D = "db2"; TEX = "tex"; VER = "1.60.1.71309"
def rows(n): return list(csv.DictReader(open(f"{D}/{n}.csv", encoding="utf-8")))
names = {int(r["ID"]): r for r in rows("UiMap")}
assign = {}
for r in rows("UiMapAssignment"):
    m = int(r["UiMapID"])
    if r["OrderIndex"] == "0" and m not in assign: assign[m] = r
art = {int(r["UiMapID"]): int(r["UiMapArtID"]) for r in rows("UiMapXMapArt") if r["PhaseID"] == "0"}
arttiles = collections.defaultdict(list)
for r in rows("UiMapArtTile"):
    if r["LayerIndex"] == "0": arttiles[int(r["UiMapArtID"])].append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
otiles = collections.defaultdict(list)
for r in rows("WorldMapOverlayTile"):
    if r["LayerIndex"] == "0": otiles[int(r["WorldMapOverlayID"])].append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
ovs = collections.defaultdict(list)
for r in rows("WorldMapOverlay"): ovs[int(r["UiMapArtID"])].append(r)

def fetch(fid):
    import subprocess, time
    p = f"{TEX}/{fid}.png"
    if os.path.exists(p): return p
    b = f"{TEX}/{fid}.blp"
    for attempt in range(4):
        r = subprocess.run(["curl", "-s", "-o", b, "-w", "%{http_code}", f"https://wago.tools/api/casc/{fid}?version={VER}"], capture_output=True, text=True)
        if r.stdout == "200": break
        print("http", r.stdout, fid, flush=True); time.sleep(60 * (attempt + 1))
    else:
        raise SystemExit(f"giving up on {fid}")
    Image.open(b).convert("RGBA").save(p); os.remove(b)
    time.sleep(1.5)
    return p
def img(fid): return Image.open(fetch(fid))

def rect(zone, cont):
    z, c = assign[zone], assign[cont]
    if z["MapID"] != c["MapID"]: return None
    f = lambda r, k: float(r[k])
    X0, Y0, X1, Y1 = f(c,"Region_0"), f(c,"Region_1"), f(c,"Region_3"), f(c,"Region_4")
    x0, y0, x1, y1 = f(z,"Region_0"), f(z,"Region_1"), f(z,"Region_3"), f(z,"Region_4")
    return ((Y1-y1)/(Y1-Y0), (Y1-y0)/(Y1-Y0), (X1-x1)/(X1-X0), (X1-x0)/(X1-X0))

def base(mapid):
    """1002x668 RGBA of a map's base art."""
    out = Image.new("RGBA", (1024, 768))
    for r, c, fid in arttiles[art[mapid]]: out.paste(img(fid), (c*256, r*256))
    return out.crop((0, 0, 1002, 668))

def overlays(mapid, dest=None):
    """All overlays composed on transparent 1002x668."""
    out = dest or Image.new("RGBA", (1002, 668))
    for o in ovs.get(art.get(mapid), []):
        w, h, ox, oy = int(o["TextureWidth"]), int(o["TextureHeight"]), int(o["OffsetX"]), int(o["OffsetY"])
        t = otiles[int(o["ID"])]
        if len(t) != math.ceil(w/256)*math.ceil(h/256): continue
        for r, c, fid in t:
            im = img(fid)
            pw = min(256, w - c*256); ph = min(256, h - r*256)
            im = im.crop((0, 0, pw, ph))
            out.alpha_composite(im, (ox + c*256, oy + r*256))
    return out

def zones(cont):
    return [m for m, r in names.items() if int(r["ParentUiMapID"]) == cont and r["Type"] == "3" and m in art]

def prefetch(cont, zonebase=False):
    fids = [f for _,_,f in arttiles[art[cont]]]
    for z in zones(cont):
        for o in ovs.get(art[z], []): fids += [f for _,_,f in otiles[int(o["ID"])]]
    if zonebase:
        for z in zones(cont): fids += [f for _,_,f in arttiles[art[z]]]
    seen = set(); todo = [f for f in fids if not (f in seen or seen.add(f))]
    missing = [f for f in todo if not os.path.exists(f"{TEX}/{f}.png")]
    print("missing", len(missing), "of", len(todo), flush=True)
    for i, f in enumerate(missing):
        fetch(f)
        if i % 50 == 0: print(i, flush=True)

if __name__ == "__main__":
    cont = int(sys.argv[1]); S = int(sys.argv[2]); prefetch(cont)
    W, H = 1002*S, 668*S
    canvas = base(cont).resize((W, H), Image.BICUBIC)
    for z in zones(cont):
        rc = rect(z, cont)
        if not rc: continue
        u0,u1,v0,v1 = rc
        layer = overlays(z).resize((max(1,round((u1-u0)*W)), max(1,round((v1-v0)*H))), Image.BICUBIC)
        canvas.alpha_composite(layer, (round(u0*W), round(v0*H)))
    canvas.convert("RGB").save(f"out_{cont}_current.jpg", quality=88)
