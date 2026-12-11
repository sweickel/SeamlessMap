# World (Azeroth) background for the one-world-map view: the painted continents
# and their titles are taken out (the real continents are drawn on top), the sea
# loses its blurry hatching, and the remaining islands get the same crisp
# shoreline as the continent maps.
import sys, json; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2
exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
from cleanup import land_mask
from sea import draw_sea, grain
S = 4; GRID = 128
KBOX = (110, 60, 360, 590); EBOX = (655, 95, 885, 560)                 # painted continents (art px)
TITLES = [(100, 298, 345, 338), (630, 358, 830, 418)]                   # their painted names

def dist(mask):  # px distance to the nearest True
    return cv2.distanceTransform((~mask).astype(np.uint8), cv2.DIST_L2, 5)

def wbake():
    W1 = np.asarray(Image.open("world_base.png").convert("RGB")); H, W = W1.shape[:2]
    # the frame: parchment-coloured border strip (kept exactly as painted)
    sat = land_mask(W1) > 0
    by, bx = np.mgrid[0:H, 0:W]
    bd = np.minimum(np.minimum(bx, W - 1 - bx), np.minimum(by, H - 1 - by))
    n, lab = cv2.connectedComponents((sat & (bd < 62)).astype(np.uint8))
    frame = np.isin(lab, np.unique(lab[(bd < 12) & (lab > 0)])) & (lab > 0)
    # land: bright yellow/orange (the sea is green-grey)
    f = cv2.GaussianBlur(W1, (0, 0), 1.5).astype(np.int32)
    land = ((f[..., 0] - f[..., 2] > 90) & (f[..., 0] > 150)).astype(np.uint8)
    land = cv2.morphologyEx(cv2.morphologyEx(land, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7))),
                            cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))) > 0
    n, lab, st, cen = cv2.connectedComponentsWithStats(land.astype(np.uint8))
    erase = np.zeros((H, W), bool); keep = np.zeros((H, W), bool)
    for i in range(1, n):
        cx, cy = cen[i]
        if bd[lab == i].min() < 50: continue                              # frame bits
        inbox = any(b[0] <= cx <= b[2] and b[1] <= cy <= b[3] for b in (KBOX, EBOX))
        if inbox: erase |= lab == i
        elif st[i][4] >= 12: keep |= lab == i
    # Teldrassil's painted island is a different colour; it belongs to Kalimdor
    erase[70:140, 120:205] |= True
    el = lambda k: cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k, k))
    erase = cv2.dilate(cv2.morphologyEx(erase.astype(np.uint8), cv2.MORPH_CLOSE, el(25)), el(11)) > 0
    keep = cv2.dilate(keep.astype(np.uint8), el(7)) > 0
    for x0, y0, x1, y1 in TITLES: erase[y0:y1, x0:x1] = True
    land = land | erase | keep
    # no painted islands either: the continents bring their own, and the leftovers
    # only showed up as blurry lumps half hidden under them
    erase = erase | keep
    C = W1.astype(np.float32)
    RW, RH = W * S, H * S
    up = lambda a, i=cv2.INTER_CUBIC: cv2.resize(a, (RW, RH), interpolation=i)
    # the painted sea, minus the blurry hatching, pulled in over what was erased
    dall = dist(land)
    dh = cv2.GaussianBlur(cv2.morphologyEx(W1, cv2.MORPH_CLOSE, np.ones((7, 1), np.uint8)), (0, 0), 1.6).astype(np.float32)
    wdh = np.clip((46 - dall) / 12.0, 0, 1)[..., None] * (~frame)[..., None]
    sea1 = C * (1 - wdh) + dh * wdh
    d_er = dist(erase)
    src = ((~land) & (d_er > 30) & (bd > 50)).astype(np.float32)
    fill = cv2.GaussianBlur(sea1, (0, 0), 90)
    for sg in (60, 30, 14):
        den = cv2.GaussianBlur(src, (0, 0), sg)[..., None]
        num = cv2.GaussianBlur(sea1 * src[..., None], (0, 0), sg)
        wgt = np.clip(den * 6, 0, 1)
        fill = fill * (1 - wgt) + num / (den + 1e-6) * wgt
    wq = np.clip((34 - d_er) / 10.0, 0, 1)[..., None]
    sb1 = sea1 * (1 - wq) + fill * wq
    fr = up(cv2.GaussianBlur(frame.astype(np.float32), (0, 0), 3))[..., None]
    out = up(sb1) + grain(RH, RW) * (1 - fr)
    out = out * (1 - fr) + up(C) * fr
    return np.clip(out, 0, 255).astype(np.uint8), dict(cont=947, x0=0, y0=0, cols=-(-W // GRID), rows=-(-H // GRID), grid=GRID, scale=S)

if __name__ == "__main__":
    out, meta = wbake()
    Image.fromarray(out).save("bake_947.png"); json.dump(meta, open("bake_947.json", "w"))
    print(meta, out.shape)
    Image.fromarray(out).resize((1400, 933), Image.LANCZOS).save("wbake.jpg", quality=88)
    Image.fromarray(np.hstack([out[1500:2100, 1300:2300], out[150:750, 2050:3050]])).save("wbake_d.jpg", quality=90)
