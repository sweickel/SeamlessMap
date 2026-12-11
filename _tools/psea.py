# Refill a hole in the painted sea with the painting's own texture. The sea's
# hatching runs horizontally, so each hole pixel copies its mirror image across
# the nearest hole edge in its own row (lines carry straight on); where the row
# has no sea nearby (north and south coasts) it mirrors up or down instead.
# Nothing is blurred or invented.
import numpy as np, cv2

def _edge_dist(hole, axis, rev):
    """distance (px) from each pixel to the nearest non-hole pixel before it along axis."""
    h = np.moveaxis(hole, axis, 1)
    if rev: h = h[:, ::-1]
    n = h.shape[1]
    idx = np.arange(n)[None, :]
    last = np.maximum.accumulate(np.where(~h, idx, -10**6), axis=1)
    d = idx - last
    if rev: d = d[:, ::-1]
    return np.moveaxis(d, 1, axis)

def _run(good, axis, rev):
    """number of consecutive good pixels ending at each pixel, counted against the scan direction."""
    g = np.moveaxis(good, axis, 1)
    if rev: g = g[:, ::-1]
    n = g.shape[1]; idx = np.arange(n)[None, :]
    lastbad = np.maximum.accumulate(np.where(~g, idx, -1), axis=1)
    r = idx - lastbad
    if rev: r = r[:, ::-1]
    return np.moveaxis(r, 1, axis)

def reflect_fill(rgb, hole, bad=None, pref=None, vpen=6.0, maxd=400, LMAX=40, SKIP=2):
    """pref: mask of the texture to prefer as source (the hatched band). A hole
    pixel then samples back and forth inside the run of preferred pixels just
    past the hole edge, so hatching stays hatching however wide the hole is."""
    H, W = hole.shape
    out = rgb.copy()
    invalid = hole if bad is None else (hole | bad)
    good = ~invalid if pref is None else (~invalid & pref)
    yy, xx = np.mgrid[0:H, 0:W]
    best = np.full((H, W), 1e9, np.float32); sy = yy.copy(); sx = xx.copy()
    for axis, rev, pen in ((1, False, 1.0), (1, True, 1.0), (0, False, vpen), (0, True, vpen)):
        d = _edge_dist(hole, axis, rev)                       # the hole edge is d px back (rev: ahead)
        step = -1 if not rev else 1
        if axis == 0:
            # neighbouring columns must read the same source rows or the hatching breaks up:
            # use the edge position averaged along the row
            hf = hole.astype(np.float32)
            e = (yy + step * np.minimum(d, 10**5)).astype(np.float32)
            es = cv2.blur(e * hf, (31, 1)) / np.maximum(cv2.blur(hf, (31, 1)), 1e-6)
            d = np.where(hole & (d < 10**5), np.maximum(1, np.rint((yy - es) * -step)).astype(d.dtype), d)
        # run of good pixels beyond the edge, read at the edge pixel (shifted SKIP px past it)
        run = _run(good, axis, rev)
        if axis == 1:
            ey, ex = yy, np.clip(xx + step * (d + SKIP), 0, W - 1)
        else:
            ey, ex = np.clip(yy + step * (d + SKIP), 0, H - 1), xx
        L = np.minimum(run[ey, ex], LMAX)
        Ls = np.maximum(L, 1)
        t = (d - 1) % (2 * Ls)
        o = np.where(t < Ls, t, 2 * Ls - 1 - t)                # back and forth inside the run
        if axis == 1: qy, qx = yy, xx + step * (d + SKIP + o)
        else:         qy, qx = yy + step * (d + SKIP + o), xx
        inb = (qy >= 0) & (qy < H) & (qx >= 0) & (qx < W) & (d < maxd) & (L >= 12)
        qyc, qxc = np.clip(qy, 0, H - 1), np.clip(qx, 0, W - 1)
        ok = hole & inb & ~invalid[qyc, qxc]
        cost = d.astype(np.float32) * pen * np.where(d > 2 * L, 4.0, 1.0)   # short runs repeat visibly over long distances
        take = ok & (cost < best)
        best[take] = cost[take]; sy[take] = qyc[take]; sx[take] = qxc[take]
    # no hatched run next to the hole: plain mirror across the edge
    for axis, rev, pen in ((1, False, 1.0), (1, True, 1.0), (0, False, vpen), (0, True, vpen)):
        d = _edge_dist(hole, axis, rev)
        step = -1 if not rev else 1
        if axis == 1: qy, qx = yy, xx + step * (2 * d - 1)
        else:         qy, qx = yy + step * (2 * d - 1), xx
        inb = (qy >= 0) & (qy < H) & (qx >= 0) & (qx < W) & (d < maxd)
        qyc, qxc = np.clip(qy, 0, H - 1), np.clip(qx, 0, W - 1)
        ok = hole & inb & ~invalid[qyc, qxc]
        cost = d.astype(np.float32) * pen + 1e4
        take = ok & (cost < best)
        best[take] = cost[take]; sy[take] = qyc[take]; sx[take] = qxc[take]
    done = hole & (best < 1e9)
    out[done] = rgb[sy[done], sx[done]]
    left = hole & ~done
    if left.any():                                            # no mirror source: copy the same rows from further along
        todo = left.copy()
        for k in range(16, 400, 6):
            for dx in (k, -k):
                src_bad = np.roll(invalid, -dx, axis=1)
                if dx > 0: src_bad[:, W - dx:] = True
                else: src_bad[:, :-dx] = True
                take = todo & ~src_bad
                out[take] = np.roll(rgb, -dx, axis=1)[take]
                todo &= ~take
            if not todo.any(): break
        left = todo
    if left.any():                                            # deep inside the old land (hidden under the new land anyway)
        d, lab = cv2.distanceTransformWithLabels(left.astype(np.uint8), cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
        zy, zx = np.nonzero(~left)
        ly = np.zeros(lab.max() + 1, np.int32); lx = np.zeros(lab.max() + 1, np.int32)
        ly[lab[zy, zx]] = zy; lx[lab[zy, zx]] = zx
        out[left] = out[ly[lab[left]], lx[lab[left]]]
    return out, left
