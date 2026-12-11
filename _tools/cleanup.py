import sys; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2
from PIL import Image

TITLE_BOX = {1415: (345, 360, 655, 432), 1414: (348, 320, 644, 362)}  # continent-art px (x0,y0,x1,y1); filled per continent

def land_mask(rgb, box=None):
    """uint8 0/255 land mask of continent art (1x). Inside `box` (the painted
    title) the test is stricter: the letters' pale glow is not land."""
    hsv = cv2.cvtColor(rgb, cv2.COLOR_RGB2HSV)
    s = cv2.GaussianBlur(hsv[..., 1], (0, 0), 2)
    m = (s > 135).astype(np.uint8) * 255
    if box:  # pale glow hugging real sea is sea, not land
        glow = cv2.dilate(text_mask(rgb, box), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (13, 13))) > 0
        near_sea = cv2.dilate((s <= 135).astype(np.uint8), np.ones((15, 15), np.uint8)) > 0
        m[glow & (s < 172) & near_sea] = 0
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7))
    m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, k)
    m = cv2.morphologyEx(m, cv2.MORPH_OPEN, k)
    # fill enclosed holes (lakes inside land count as land for gap filling)
    n, lab, stats, _ = cv2.connectedComponentsWithStats(255 - m)
    for i in range(1, n):
        x, y, w, h, area = stats[i]
        if x > 0 and y > 0 and x + w < m.shape[1] and y + h < m.shape[0] and area < 4000:
            m[lab == i] = 255
    return m

def text_mask(rgb, box):
    """Mask of big dark painted lettering inside box (thin border lines excluded)."""
    m = np.zeros(rgb.shape[:2], np.uint8)
    if not box: return m
    x0, y0, x1, y1 = box
    L = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)[y0:y1, x0:x1]
    local = cv2.GaussianBlur(L, (0, 0), 6)
    dark = ((L < 115) & (L.astype(int) < local.astype(int) - 22)).astype(np.uint8) * 255
    dark = cv2.morphologyEx(dark, cv2.MORPH_OPEN, np.ones((2, 2), np.uint8))   # drop 1px lines
    dark = cv2.dilate(dark, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)))  # include glow edge
    m[y0:y1, x0:x1] = dark
    return m

def shift_fill(rgb, mask, land=None, shifts=(40, -40, 70, -70, 100, -100, 140, -140, 180, -180, 230, -230, 280, -280, 330, -330), axis=1):
    """Fill masked px by copying from the same row shifted sideways (keeps the
    sea's horizontal stripes and the land's texture), then feather the seam."""
    out = rgb.copy(); todo = mask > 0
    for dx in shifts:
        src_ok = ~np.roll(mask > 0, -dx, axis=axis)
        if land is not None:
            src_ok &= np.roll(land > 0, -dx, axis=axis) == (land > 0)
        take = todo & src_ok
        out[take] = np.roll(rgb, -dx, axis=axis)[take]
        todo &= ~take
        if not todo.any(): break
    out = cv2.inpaint(out, todo.astype(np.uint8) * 255, 3, cv2.INPAINT_TELEA) if todo.any() else out
    soft = cv2.GaussianBlur((mask > 0).astype(np.float32), (0, 0), 1.5)[..., None]
    blurred = cv2.GaussianBlur(out, (0, 0), 0.8)
    edge = np.clip(soft * (1 - soft) * 4, 0, 1)
    return (out * (1 - edge) + blurred * edge).astype(np.uint8)

def best_shift_fill(rgb, mask, land):
    """Per connected patch, copy from the (dx, dy) offset whose surrounding ring
    best matches the patch's own surroundings (same land/sea class required)."""
    out = rgb.copy(); f = rgb.astype(np.float32)
    n, lab = cv2.connectedComponents((mask > 0).astype(np.uint8))
    Hh, Ww = mask.shape
    failed = np.zeros(mask.shape, np.uint8)
    for i in range(1, n):
        comp = (lab == i).astype(np.uint8)
        ys, xs = np.nonzero(comp)
        ring = (cv2.dilate(comp, np.ones((7, 7), np.uint8)) > 0) & (comp == 0) & (mask == 0)
        ry, rx = np.nonzero(ring)
        best = None
        for dy in range(-96, 97, 4):
            for dx in range(-40, 41, 8):  # stay at a similar distance from the coast
                if abs(dy) < 8 and abs(dx) < 8: continue
                sy, sx = ys + dy, xs + dx
                if sy.min() < 0 or sx.min() < 0 or sy.max() >= Hh or sx.max() >= Ww: continue
                if mask[sy, sx].any(): continue
                if (land[sy, sx] > 0).mean() != (land[ys, xs] > 0).mean() and abs((land[sy, sx] > 0).mean() - (land[ys, xs] > 0).mean()) > 0.12: continue
                qy, qx = ry + dy, rx + dx
                ok = (qy >= 0) & (qx >= 0) & (qy < Hh) & (qx < Ww)
                if ok.mean() < 0.9: continue
                d = np.abs(f[qy[ok], qx[ok]] - f[ry[ok], rx[ok]]).mean() + 200 * ((land[qy[ok], qx[ok]] > 0) != (land[ry[ok], rx[ok]] > 0)).mean()
                if best is None or d < best[0]: best = (d, dx, dy)
        if best:
            _, dx, dy = best
            out[ys, xs] = rgb[ys + dy, xs + dx]
        else:
            failed = np.maximum(failed, comp * 255)
    if failed.any():  # nothing matched: copy from rows above/below instead
        src = out.copy()
        todo = failed > 0
        far = cv2.dilate((land > 0).astype(np.uint8), np.ones((13, 13), np.uint8)) == 0
        for ax, shifts, strict in ((1, (-50, 50, -80, 80, -110, 110, -150, 150, -200, 200, -260, 260), True), (0, (40, -40, 56, -56, 72, -72, 96, -96), True),
                                   (1, (-30, 30, -50, 50, -80, 80, -110, 110, -150, 150), False), (0, (24, -24, 40, -40, 56, -56, 72, -72), False)):
            for d in shifts:  # sea only: open sea from the same row first, then rows above/below
                ok = ~np.roll(mask > 0, -d, axis=ax) & (np.roll(land > 0, -d, axis=ax) == 0) & (land == 0)
                # keep clear of the coast so no stray coastline is copied in
                if strict: ok &= np.roll(far, -d, axis=ax)
                take = todo & ok
                out[take] = np.roll(src, -d, axis=ax)[take]
                todo &= ~take
        if todo.any(): out = cv2.inpaint(out, todo.astype(np.uint8) * 255, 4, cv2.INPAINT_TELEA)
    soft = cv2.GaussianBlur((mask > 0).astype(np.float32), (0, 0), 1.2)
    edge = np.clip(soft * (1 - soft) * 4, 0, 1)[..., None]
    return (out * (1 - edge) + cv2.GaussianBlur(out, (0, 0), 0.8) * edge).astype(np.uint8)

def clean_base(rgb, cont):
    # two passes: the lettering's pale glow reads as "land" at first, so redo the
    # land/sea split on the first cleaned result
    return _clean_base(rgb, cont, land_mask(rgb, TITLE_BOX.get(cont)))

def _clean_base(rgb, cont, land):
    tm = text_mask(rgb, TITLE_BOX.get(cont))
    box = np.zeros_like(tm)
    if TITLE_BOX.get(cont):
        x0, y0, x1, y1 = TITLE_BOX[cont]; box[y0:y1, x0:x1] = 255
    # sea: each letter (plus its light glow) becomes its own patch, refilled from
    # the best-matching nearby sea
    glow = cv2.dilate(tm, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (11, 11)))
    sea_part = np.where((land == 0) & (box > 0) & (glow > 0), 255, 0).astype(np.uint8)
    out = best_shift_fill(rgb, sea_part, land)
    # land: letters only, refilled with land texture from just above/below
    land_part = np.where(land > 0, cv2.dilate(tm, np.ones((3, 3), np.uint8)), 0).astype(np.uint8)
    out = best_shift_fill(out, land_part, land)
    # redraw the coastline where lettering crossed it: pale rim just off the land,
    # dark rim just inside it (colours sampled from untouched coast)
    touched = cv2.dilate(np.maximum(sea_part, land_part), np.ones((9, 9), np.uint8)) > 0
    lb = (land > 0).astype(np.uint8)
    outer = (cv2.dilate(lb, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (9, 9))) > 0) & (lb == 0)
    inner = (lb > 0) & (cv2.erode(lb, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7))) == 0)
    clean = ~cv2.dilate(np.maximum(sea_part, land_part), np.ones((25, 25), np.uint8)).astype(bool)
    if (outer & clean).any() and (inner & clean).any():
        oc = np.median(rgb[outer & clean], axis=0); ic = np.median(rgb[inner & clean], axis=0)
        o2 = out.astype(np.float32)
        wo = cv2.GaussianBlur((outer & touched).astype(np.float32), (0, 0), 1.0)[..., None]
        wi = cv2.GaussianBlur((inner & touched).astype(np.float32), (0, 0), 1.0)[..., None] * 0.8
        o2 = o2 * (1 - wo) + oc * wo
        o2 = o2 * (1 - wi) + ic * wi
        out = np.clip(o2, 0, 255).astype(np.uint8)
    return out, np.maximum(sea_part, land_part)

if __name__ == "__main__":
    rgb = np.asarray(Image.open("ek_base.png").convert("RGB"))
    lm = land_mask(rgb); out, tm = clean_base(rgb, 1415)
    vis = out.copy(); vis[lm == 0] = (vis[lm == 0] * 0.4).astype(np.uint8)
    Image.fromarray(np.hstack([rgb[300:480, 320:680], out[300:480, 320:680], vis[300:480, 320:680]])).resize((2160//2*1, 180*3//1)).save("clean_check.png")
    Image.fromarray(vis).resize((501, 334)).save("land_check.png")
