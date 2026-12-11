import sys; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
exec(open("render.py").read().split(chr(10) + "if __name__")[0])
from PIL import Image, ImageFilter, ImageChops
MS = 256  # mask texture size
EDGE = 0.06  # edge fade width, fraction of the zone rect

def _trim_riverglades():
    import numpy as np
    y, x = np.mgrid[0:MS, 0:MS] / (MS - 1.0)
    w = np.clip((x - 0.14) / 0.08, 0, 1) * np.clip((x - y + 0.38) / 0.08, 0, 1) * np.clip((x + y - 0.40) / 0.10, 0, 1)
    return Image.fromarray((w * 255).astype("uint8"), "L")
TRIM = {2548: _trim_riverglades}

def zone_mask(z, lo=0.55, hi=0.90, close=9, blur=1.0, runtime=False, adj=True):
    """MS x MS mask (L) of a zone's real outline, from the union of its overlays' alpha."""
    a = overlays(z).getchannel("A").resize((MS, MS), Image.BILINEAR)
    lut = [0 if v < lo*255 else 255 if v > hi*255 else int((v - lo*255) / ((hi - lo)*255) * 255) for v in range(256)]
    m = a.point(lut)
    m = m.filter(ImageFilter.MaxFilter(close)).filter(ImageFilter.MinFilter(close))  # fill holes/gaps
    m = m.filter(ImageFilter.GaussianBlur(blur))
    # fade to 0 at the zone rectangle's edges so cut-off art blends into neighbours
    ramp = Image.new("L", (MS, MS))
    e = max(1, int(MS * EDGE))
    ramp.putdata([min(255, int(255 * min(x, y, MS - 1 - x, MS - 1 - y, e) / e)) for y in range(MS) for x in range(MS)])
    m = ImageChops.multiply(m, ramp)
    if z in TRIM:  # hand trim where a zone's filler art would bury its neighbours
        m = ImageChops.multiply(m, TRIM[z]())
    import os
    if adj and os.path.exists(f"adj_{z}.npz"):  # place names at zone borders: shown whole or not at all (labelfix.py)
        import numpy as np
        d = np.load(f"adj_{z}.npz")
        m = ImageChops.lighter(m, Image.fromarray(d["add"], "L"))
        m = ImageChops.multiply(m, ImageChops.invert(Image.fromarray(d["hole"], "L")))
    if runtime:  # live overlays are drawn raw, so hide the painted names via the mask
        hole = zone_labels(z).resize((MS, MS), Image.BILINEAR).filter(ImageFilter.MaxFilter(3))
        m = ImageChops.multiply(m, ImageChops.invert(hole))
    return m

_grain = None
def soft_base(z):
    """Zone background with its painted neighbour-zone names (and line art)
    smoothed away: keeps the colours, re-adds plain parchment grain."""
    global _grain
    import numpy as np, cv2
    b = np.asarray(base(z).convert("RGB")).astype(np.float32)
    if _grain is None:
        p = np.asarray(base(1431).convert("RGB"))[150:450, 300:700].astype(np.float32)
        d = p - cv2.GaussianBlur(p, (0, 0), 6)
        t = np.vstack([np.hstack([d, d[:, ::-1]]), np.hstack([d[::-1], d[::-1, ::-1]])])
        _grain = np.tile(t, (2, 2, 1))[:668, :1002]
    out = cv2.GaussianBlur(b, (0, 0), 9) + _grain
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).convert("RGBA")

_clean = {}
def clean_base_zone(z):
    """Zone background with its painted neighbour-zone names replaced by real
    terrain: each name is covered with a matching text-free patch of the same
    painting, blended in seamlessly (falls back to the smoothed fill)."""
    if z in _clean: return _clean[z].copy()
    import numpy as np, cv2
    b = np.asarray(base(z).convert("RGB")).copy()
    H, W = b.shape[:2]
    lab = cv2.dilate((np.asarray(zone_labels(z)) > 30).astype(np.uint8), np.ones((9, 9), np.uint8))
    soft = np.asarray(soft_base(z).convert("RGB"))
    low = cv2.GaussianBlur(b, (0, 0), 3).astype(np.float32)
    integ = cv2.integral(lab)
    n, cc, st, _ = cv2.connectedComponentsWithStats(lab, connectivity=8)
    rng = np.random.default_rng(z)
    out = b.copy()
    CH = 150                                                        # long names are replaced a stretch at a time
    for i in sorted(range(1, n), key=lambda i: -st[i][4]):
        x, y, w, h = [int(v) for v in st[i][:4]]
        nch = max(1, -(-w // CH))
        for c in range(nch):
            cx0 = x + c * w // nch; cx1 = x + (c + 1) * w // nch
            x0, y0, x1, y1 = max(1, cx0 - 10), max(1, y - 10), min(W - 1, cx1 + 10), min(H - 1, y + h + 10)
            pw, ph = x1 - x0, y1 - y0
            m = (cc[y0:y1, x0:x1] == i)
            m[:, :max(0, cx0 - 4 - x0)] = False; m[:, max(0, cx1 + 4 - x0):] = False
            if not m.any(): continue
            ring = ~(lab[y0:y1, x0:x1] > 0)
            best = None
            if ring.sum() > 50 and pw < W - 4 and ph < H - 4:
                tgt = low[y0:y1, x0:x1][ring]
                for _ in range(500):
                    sx = int(rng.integers(1, W - pw - 1)); sy = int(rng.integers(1, H - ph - 1))
                    if integ[sy + ph, sx + pw] - integ[sy, sx + pw] - integ[sy + ph, sx] + integ[sy, sx] > 0: continue
                    d = np.abs(low[sy:sy + ph, sx:sx + pw][ring] - tgt).mean()
                    if best is None or d < best[0]: best = (d, sx, sy)
            done = False
            if best:
                _, sx, sy = best
                mm = np.zeros((ph, pw), np.uint8); mm[m] = 255
                mm[0] = mm[-1] = 0; mm[:, 0] = mm[:, -1] = 0
                try:
                    out = cv2.seamlessClone(b[sy:sy + ph, sx:sx + pw], out, mm, (x0 + pw // 2, y0 + ph // 2), cv2.NORMAL_CLONE)
                    done = True
                except cv2.error:
                    pass
            if not done:
                sel = np.zeros((H, W), bool); sel[y0:y1, x0:x1] = m
                out[sel] = soft[sel]
    _clean[z] = Image.fromarray(out).convert("RGBA")
    return _clean[z].copy()

def city_boxes(z):
    """Zone-px boxes around capital cities that sit on this zone's map (their banners)."""
    out = []
    for cid, r in names.items():
        if r["Type"] == "3" and r["Flags"] == "0" and cid in assign and cid != z and z in assign:
            rc = rect(cid, z)
            if rc and rc[0] < 1 and rc[1] > 0 and rc[2] < 1 and rc[3] > 0:
                out.append((int(rc[0]*1002) - 90, int(rc[2]*668) - 90, int(rc[1]*1002) + 90, int(rc[3]*668) + 60))
    return out

_labels = {}
def zone_labels(z):
    """L image (zone px): neighbour-zone names painted into this zone's art."""
    if z not in _labels:
        import numpy as np
        from labels import label_mask
        lm = label_mask(np.asarray(base(z).convert("RGB")), np.asarray(overlays(z)), city_boxes(z))
        _labels[z] = Image.fromarray(lm).filter(ImageFilter.GaussianBlur(2))
    return _labels[z]

def zone_composite(z, mask):
    ov = overlays(z)
    # punch painted neighbour names out of the overlays -> smooth parchment shows
    ov.putalpha(ImageChops.multiply(ov.getchannel("A"), ImageChops.invert(zone_labels(z))))
    out = clean_base_zone(z); out.alpha_composite(ov)
    out.putalpha(ImageChops.multiply(out.getchannel("A"), mask.resize(out.size, Image.BILINEAR)))
    return out

if __name__ == "__main__":
    z = int(sys.argv[1])
    m = zone_mask(z); c = zone_composite(z, m)
    bg = Image.new("RGBA", c.size, (255, 0, 255, 255)); bg.alpha_composite(c)
    bg.convert("RGB").resize((751, 501)).save(f"mask_{z}.jpg", quality=85)
