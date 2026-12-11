"""Find a zone's own painted place names (small cream lettering with a dark outline)."""
import sys; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2

def word_boxes(rgb, alpha=None):
    out = []
    for thr in (13, 8):                                              # second pass for faint lettering
        out += _word_boxes(rgb, thr)
    return out + _glow_boxes(rgb)

def _glow_boxes(rgb):
    """Words whose letters run together: a row of dark strokes of lettering height
    sitting in the pale glow the art puts behind every name."""
    L = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
    d = L - cv2.GaussianBlur(L, (0, 0), 4)
    dark = (d < -22).astype(np.uint8)
    joined = cv2.morphologyEx(dark, cv2.MORPH_CLOSE, np.ones((1, 6), np.uint8))
    n, lab, st, _ = cv2.connectedComponentsWithStats(joined, connectivity=8)
    out = []
    for i in range(1, n):
        x, y, w, h, a = [int(v) for v in st[i]]
        if not (6 <= h <= 14 and 18 <= w <= 150 and w >= 2.2 * h): continue
        box = dark[y:y + h, x:x + w] > 0
        if not (0.22 <= box.mean() <= 0.72): continue
        if d[y:y + h, x:x + w][~box].mean() < 14: continue           # no glow behind it: terrain strokes
        if box.any(0).mean() < 0.6: continue
        out.append((x - 3, y - 3, x + w + 3, y + h + 3))
    return out

def _word_boxes(rgb, thr):
    """List of (x0, y0, x1, y1) zone-px boxes, one per painted word."""
    L = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
    loc = cv2.GaussianBlur(L, (0, 0), 4)
    dark = ((L < loc - thr)).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(dark, connectivity=8)
    cand = []
    for i in range(1, n):
        x, y, w, h, a = [int(v) for v in st[i]]
        if 6 <= h <= 13 and 1 <= w <= 14 and a >= 6 and a <= 0.8 * w * h + 8:
            cand.append((x, y, w, h))
    cand.sort()
    used = set(); out = []
    for k, (x, y, w, h) in enumerate(cand):
        if k in used: continue
        chain = [k]; right = x + w; base = y + h
        for q in range(k + 1, len(cand)):
            cx, cy, cw, ch = cand[q]
            if cx - right > 9: 
                if cx - right > 40: break
                continue
            if q in used or cx < right - 3: continue
            if abs((cy + ch) - base) <= 1 and ch >= 6:
                chain.append(q); right = cx + cw
        if len(chain) >= (4 if thr > 10 else 5):
            hs = [cand[q][3] for q in chain]
            # small caps: letters share a height (the first may be taller); mountains do not
            if np.std(sorted(hs)[:-1]) <= 1.3:
                used.update(chain)
                x0 = cand[chain[0]][0]; y0 = min(cand[q][1] for q in chain)
                out.append((x0 - 3, y0 - 3, right + 3, base + 3))
    return out

if __name__ == "__main__":
    exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
    from PIL import ImageDraw
    for z in [int(a) for a in sys.argv[1:]]:
        comp = base(z); comp.alpha_composite(overlays(z)); im = comp.convert("RGB")
        bx = word_boxes(np.asarray(im)); d = ImageDraw.Draw(im)
        for b in bx: d.rectangle(b, outline=(255, 0, 255))
        print(z, len(bx)); im.save(f"sl_{z}.jpg", quality=90)
