# World (Azeroth) background for the one-world-map view. The game's painting is
# kept as it is (sea, hatching, maelstrom, creatures, frame, far islands); only
# the two painted continents, their names and the islets hugging them are taken
# out, because the stitched continents are drawn there instead. What they leave
# is refilled with the painting's own sea texture (psea.reflect_fill) - nothing
# is blurred or drawn.
import sys, json; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2
from PIL import Image
from psea import reflect_fill
Image.MAX_IMAGE_PIXELS = None
S = 4; GRID = 128
KBOX = (100, 55, 385, 600); EBOX = (640, 40, 905, 575)                  # painted continents with their islets (art px)
TITLES = [(102, 302, 140, 338), (634, 360, 700, 420)]; RIMK = 39
el = lambda k: cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k, k))

def wbake():
    W1 = np.asarray(Image.open("world_base.png").convert("RGB")); H, W = W1.shape[:2]
    by, bx = np.mgrid[0:H, 0:W]
    bd = np.minimum(np.minimum(bx, W - 1 - bx), np.minimum(by, H - 1 - by))
    f = cv2.GaussianBlur(W1, (0, 0), 1.2).astype(np.int32)
    warm = f[..., 0] - f[..., 2]
    # land: yellow/orange/pink, clearly warmer than the green-grey sea
    land = ((warm > 70) & (f[..., 0] > 140)).astype(np.uint8)
    land = cv2.morphologyEx(land, cv2.MORPH_OPEN, el(3))
    n, lab, st, cen = cv2.connectedComponentsWithStats(land)
    frame = np.zeros((H, W), bool); erase = np.zeros((H, W), bool); far = np.zeros((H, W), bool)
    for i in range(1, n):
        m = lab == i
        if bd[m].min() < 14: frame |= m; continue                       # the parchment border
        x, y, w, h = st[i][:4]
        if any(b[0] <= x and x + w <= b[2] and b[1] <= y and y + h <= b[3] for b in (KBOX, EBOX)): erase |= m
        else: far |= m
    t = (warm[62:145, 118:212] > 45).astype(np.uint8)                    # Teldrassil's pink island
    tn, tl, ts, _ = cv2.connectedComponentsWithStats(t)
    if tn > 1: erase[62:145, 118:212] |= tl == 1 + int(np.argmax(ts[1:, 4]))
    # with the pale rim and the dark outline around each piece
    # small islets and rings hugging a continent go with it
    near = cv2.dilate(erase.astype(np.uint8), el(45)) > 0
    wn, wl, ws, _ = cv2.connectedComponentsWithStats(((warm > 45) & (f[..., 0] > 120) & ~erase & ~frame).astype(np.uint8))
    for k in range(1, wn):
        m = wl == k
        if 6 <= ws[k][4] < 500 and near[m].all() and bd[m].min() > 45: erase |= m
    erase = cv2.dilate(cv2.morphologyEx(erase.astype(np.uint8), cv2.MORPH_CLOSE, el(15)), el(RIMK)) > 0
    for x0, y0, x1, y1 in TITLES: erase[y0:y1, x0:x1] = True             # the letters that stick out over the sea
    erase &= ~frame & (bd >= 40)
    landish = (warm > 70) & (f[..., 0] > 140)                             # never copy parchment or island colour into the sea
    bad = frame | (cv2.dilate((far | landish).astype(np.uint8), el(15)) > 0) | (bd < 30)
    g = cv2.cvtColor(W1, cv2.COLOR_RGB2GRAY).astype(np.float32)
    ev = cv2.blur(np.abs(cv2.Sobel(g, cv2.CV_32F, 0, 1, ksize=3)), (15, 5))   # horizontal strokes
    eh = cv2.blur(np.abs(cv2.Sobel(g, cv2.CV_32F, 1, 0, ksize=3)), (15, 5))
    pref = (ev > 4.5) & (ev / (eh + 1.0) > 1.2)
    out1, deep = reflect_fill(W1.copy(), erase, bad=bad, pref=pref, vpen=60.0)
    np.save("w_erase.npy", erase)
    out = cv2.resize(out1, (W * S, H * S), interpolation=cv2.INTER_LINEAR)   # the same soft upscale the game gives its own art
    return out, out1, erase, dict(cont=947, x0=0, y0=0, cols=-(-W // GRID), rows=-(-H // GRID), grid=GRID, scale=S)

if __name__ == "__main__":
    out, out1, erase, meta = wbake()
    Image.fromarray(out).save("bake_947.png"); json.dump(meta, open("bake_947.json", "w"))
    Image.fromarray(out1).save("w_new1.png")
    v = np.asarray(Image.open("world_base.png").convert("RGB")).copy(); v[erase] = v[erase] // 2 + np.array([120, 0, 90], np.uint8)
    Image.fromarray(np.vstack([v, out1])).save("w_new.jpg", quality=92)
    print(meta, out.shape, "erased", erase.mean())
