# Line-art version of a baked continent for the see-through overlay: bright
# outlines on black, drawn additively in game (black = fully transparent).
# Built from map data rather than edge detection: the coastline, the zone
# borders, and lakes/rivers as a faint fill.
# usage: python lines.py <cont>...   (needs bake_<cont>.png/.json and aux_<cont>.npz from bake.py)
import sys, json; sys.path.insert(0, "./pycv")
import numpy as np, cv2
from PIL import Image
Image.MAX_IMAGE_PIXELS = None

def glow(m, core, halo, k=0.45):
    m = m.astype(np.float32)
    return np.clip(cv2.GaussianBlur(m, (0, 0), core) * 1.6, 0, 1) + k * np.clip(cv2.GaussianBlur(m, (0, 0), halo) * 2.2, 0, 1)

def lines(cont):
    m = json.load(open(f"bake_{cont}.json"))
    im = Image.open(f"bake_{cont}.png").convert("RGB")
    if im.width != 1002 * 4: im = im.resize((1002 * 4, 668 * 4), Image.LANCZOS)   # line art is drawn at 4x continent art
    aux = np.load(f"aux_{cont}.npz")
    ax0, ay0 = int(aux["x0"]), int(aux["y0"])                         # the redrawn region (art px)
    land = aux["land"]; zid = aux["zid"]
    H = min(land.shape[0], im.height - ay0 * 4); W = min(land.shape[1], im.width - ax0 * 4)
    land = land[:H, :W] > 0; zid = zid[:H, :W]
    rgb = np.asarray(im).astype(np.float32)[ay0 * 4:ay0 * 4 + H, ax0 * 4:ax0 * 4 + W]
    k3 = np.ones((3, 3), np.uint8)

    # coastline: the edge of the land, small specks dropped
    l8 = cv2.morphologyEx(land.astype(np.uint8), cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
    coast = cv2.morphologyEx(l8, cv2.MORPH_GRADIENT, k3) > 0

    # zone borders: where two different zones meet (or a zone meets filler land), smoothed
    zs = cv2.medianBlur(zid, 9)
    border = (cv2.dilate(zs, k3) != cv2.erode(zs, k3)) & (cv2.erode(l8, np.ones((9, 9), np.uint8)) > 0)

    # inland water (lakes, rivers): bluish and inside the land
    bl = cv2.GaussianBlur(rgb[..., 2] - rgb[..., 0], (0, 0), 2.5)
    water = (bl > -18) & (cv2.erode(l8, np.ones((7, 7), np.uint8)) > 0)
    water = cv2.morphologyEx(water.astype(np.uint8), cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)))
    n, lab, st, _ = cv2.connectedComponentsWithStats(water, connectivity=8)
    water = (st[:, cv2.CC_STAT_AREA] > 220)[lab] & (lab > 0)
    water = water.astype(np.uint8)
    shore = cv2.morphologyEx(water, cv2.MORPH_GRADIENT, k3) > 0

    gold = np.array([255, 226, 150], np.float32); pale = np.array([200, 190, 160], np.float32)
    blue = np.array([120, 185, 255], np.float32); tan = np.array([255, 205, 130], np.float32)
    out = np.zeros((H, W, 3), np.float32)
    out += glow(coast, 1.1, 5.0)[..., None] * gold
    out += (glow(border, 0.9, 3.0, 0.2) * 0.55)[..., None] * pale
    out += (glow(shore, 0.9, 3.0, 0.3) * 0.75)[..., None] * blue
    out += (cv2.GaussianBlur(water.astype(np.float32), (0, 0), 1.5) * 0.16)[..., None] * blue
    # a whisper of land fill so the continent reads as a shape
    out += (cv2.GaussianBlur(l8.astype(np.float32), (0, 0), 2) * 0.05)[..., None] * gold
    out = np.clip(out, 0, 255).astype(np.uint8)
    Image.fromarray(out).save(f"lines_{cont}.png")
    json.dump(dict(cont=cont, x0=ax0, y0=ay0, cols=-(-W // 512), rows=-(-H // 512), grid=128, scale=4, pxw=W, pxh=H),
              open(f"lines_{cont}.json", "w"))
    return out

if __name__ == "__main__":
    for c in sys.argv[1:]:
        o = lines(int(c)); print(c, o.shape)
        if c == "1415":
            crop = o[1500:2100, 300:1300]
            bg = np.asarray(Image.open("scene.jpg").convert("RGB").resize((1000, 600))).astype(np.float32) if __import__("os").path.exists("scene.jpg") else np.full(crop.shape, (70, 90, 60), np.float32)
            Image.fromarray(np.hstack([crop, np.clip(bg + crop * 0.9, 0, 255).astype(np.uint8)])).save("lines_prev.jpg", quality=90)
            Image.fromarray(o).resize((o.shape[1] // 3, o.shape[0] // 3), Image.LANCZOS).save("lines_all.jpg", quality=88)
