"""Find neighbour-zone names painted into a zone's art (same in base + overlays)."""
import sys; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2

def label_mask(base_rgb, ov_rgba, protect=()):
    """uint8 mask (zone px) of painted lettering that is identical in base and overlay,
    or sits where no overlay covers at all."""
    b = base_rgb.astype(np.float32); o = ov_rgba[..., :3].astype(np.float32); a = ov_rgba[..., 3].astype(np.float32) / 255
    same = (np.abs(cv2.GaussianBlur(b, (0, 0), 1.5) - cv2.GaussianBlur(o, (0, 0), 1.5)).max(2) < 14) | (a < 0.5)
    L = cv2.cvtColor(base_rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
    dark = (L < cv2.GaussianBlur(L, (0, 0), 8) - 16).astype(np.uint8)
    n, lab, st, cen = cv2.connectedComponentsWithStats(dark, connectivity=8)
    cand = []
    for i in range(1, n):
        x, y, w, h, area = st[i]
        if 13 <= h <= 30 and 2 <= w <= 34 and area >= 10 and area <= 0.75 * w * h + 12:
            cand.append((i, x, y, w, h))
    out = np.zeros(L.shape, np.uint8)
    for (i, x, y, w, h) in cand:
        mates = [c for c in cand if c[0] != i and abs((c[2] + c[4]) - (y + h)) <= 4 and abs(c[4] - h) <= 7 and abs(c[1] - x) < 190]
        if len(mates) >= 3:
            out[lab == i] = 255
    letters = out
    words = cv2.dilate(letters, np.ones((15, 49), np.uint8))       # whole words incl. any missed letter
    # a word is a neighbour's name if a fair part of it shows through the zone's
    # own art (base == overlay there, or nothing drawn over it); then every
    # see-through pixel of that word goes, even amid terrain or at the art's edge
    n, lab = cv2.connectedComponents(words)
    out = np.zeros(L.shape, np.uint8)
    for i in range(1, n):
        comp = lab == i
        lt = comp & (letters > 0)
        if lt.sum() and same[lt].mean() >= 0.25:
            out[comp] = 255
    out = cv2.dilate(out, np.ones((5, 5), np.uint8))
    for (x0, y0, x1, y1) in protect:  # capital-city banners are the zone's own labels
        out[max(0, y0):max(0, y1), max(0, x0):max(0, x1)] = 0
    return out

if __name__ == "__main__":
    exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
    for z in [int(a) for a in sys.argv[1:]]:
        b = np.asarray(base(z).convert("RGB")); o = np.asarray(overlays(z))
        m = label_mask(b, o, city_boxes(z))
        comp = base(z); comp.alpha_composite(overlays(z)); vis = np.asarray(comp.convert("RGB")).copy()
        vis[m > 0] = (255, 0, 255)
        Image.fromarray(vis).save(f"lab_{z}.jpg", quality=88)
