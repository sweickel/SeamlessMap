# Place names cut by zone borders: for every painted name in a zone, work out how
# much of it survives once the zones are stacked. A name that is partly covered
# is either uncovered completely (the covering zones get a hole there, the zone's
# own mask is forced on) or, if most of it is gone, taken out cleanly.
# Writes adj_<zone>.npz (add / hole, mask-sized) used by masks.zone_mask.
# usage: python labelfix.py <cont>...
import sys, os; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2
exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
from sublab import word_boxes
SC = 2; CW, CH = 1002 * SC, 668 * SC

def regions(z):
    comp = base(z); ov = overlays(z); comp.alpha_composite(ov)
    oa = np.asarray(ov.getchannel("A")).astype(np.float32) / 255
    m = np.zeros((668, 1002), np.uint8)
    for (x0, y0, x1, y1) in word_boxes(np.asarray(comp.convert("RGB"))):
        x0, y0, x1, y1 = max(0, x0), max(0, y0), min(1002, x1), min(668, y1)
        if x1 > x0 and y1 > y0 and oa[y0:y1, x0:x1].mean() > 0.8:
            m[max(0, y0 - 13):y1 + 5, max(0, x0 - 22):x1 + 22] = 1      # whole name incl. short words / second line
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    return [tuple(int(v) for v in (st[i][0], st[i][1], st[i][0] + st[i][2], st[i][1] + st[i][3])) for i in range(1, n)], oa

def run(cont):
    zs = [(z, rect(z, cont)) for z in zones(cont)]
    zs = [(z, rc) for z, rc in zs if rc and ovs.get(art[z])]
    zs.sort(key=lambda t: (t[0] >= 2000, -(t[1][1]-t[1][0])*(t[1][3]-t[1][2])))
    place = {}; M = {}; words = {}; OA = {}
    for z, (u0, u1, v0, v1) in zs:
        X, Y, w, h = round(u0 * CW), round(v0 * CH), max(1, round((u1 - u0) * CW)), max(1, round((v1 - v0) * CH))
        place[z] = (X, Y, w, h)
        M[z] = cv2.resize(np.asarray(zone_mask(z, adj=False)).astype(np.float32) / 255, (w, h), interpolation=cv2.INTER_LINEAR)
        words[z], OA[z] = regions(z)
    add = {z: np.zeros((MS, MS), np.float32) for z, _ in zs}; hole = {z: np.zeros((MS, MS), np.float32) for z, _ in zs}; gone = {z: np.zeros((MS, MS), np.float32) for z, _ in zs}
    def mark(arr, x0, y0, x1, y1):       # zone px box -> mask px
        arr[max(0, int(y0 * MS / 668) - 1):int(np.ceil(y1 * MS / 668)) + 1, max(0, int(x0 * MS / 1002) - 1):int(np.ceil(x1 * MS / 1002)) + 1] = 1
    def window(z, cx0, cy0, cx1, cy1):   # canvas box -> slice of zone z's placed mask (or None)
        X, Y, w, h = place[z]
        a0, b0, a1, b1 = max(cx0 - X, 0), max(cy0 - Y, 0), min(cx1 - X, w), min(cy1 - Y, h)
        return (a0, b0, a1, b1) if a1 > a0 and b1 > b0 else None
    # ---- overlapping zones split along the middle of the overlap: at every point
    # the zone that reaches deeper into its own area shows, so a neighbour's
    # mountain fringe never buries another zone's interior (and its names).
    # The custom zones (ids 2000+) keep sitting on top of the classic ones.
    cut = {z: np.zeros((MS, MS), np.float32) for z, _ in zs}
    depth = {z: cv2.distanceTransform((M[z] > 0.5).astype(np.uint8), cv2.DIST_L2, 3) for z, _ in zs}
    for k, (u, _) in enumerate(zs):
        if u >= 2000: continue
        Xu, Yu, wu, hu = place[u]
        c = np.zeros((hu, wu), np.float32)
        for l, _ in zs[:k]:
            wl = window(l, Xu, Yu, Xu + wu, Yu + hu)
            if not wl: continue
            a0, b0, a1, b1 = wl; Xl, Yl, _, _ = place[l]
            su = (slice(b0 + Yl - Yu, b1 + Yl - Yu), slice(a0 + Xl - Xu, a1 + Xl - Xu))
            dl = depth[l][b0:b1, a0:a1]; du = depth[u][su]
            c[su] = np.maximum(c[su], np.clip((dl - du) / 10.0 + 0.5, 0, 1) * (M[l][b0:b1, a0:a1] > 0.5))
        if c.max() > 0:
            M[u] = M[u] * (1 - c)
            cut[u] = cv2.resize(c, (MS, MS), interpolation=cv2.INTER_AREA)
    stats = [0, 0, 0]
    for k, (z, _) in enumerate(zs):
        X, Y, w, h = place[z]
        for (x0, y0, x1, y1) in words[z]:
            cx0, cy0 = X + round(x0 * w / 1002), Y + round(y0 * h / 668); cx1, cy1 = X + round(x1 * w / 1002), Y + round(y1 * h / 668)
            own = M[z][cy0 - Y:cy1 - Y, cx0 - X:cx1 - X]
            if own.size == 0: continue
            keep = np.ones((cy1 - cy0, cx1 - cx0), np.float32); over = []
            for j, _ in zs[k + 1:]:
                wj = window(j, cx0, cy0, cx1, cy1)
                if not wj: continue
                a0, b0, a1, b1 = wj; Xj, Yj, _, _ = place[j]
                mj = M[j][b0:b1, a0:a1]
                if mj.max() > 0.03:
                    keep[b0 + Yj - cy0:b1 + Yj - cy0, a0 + Xj - cx0:a1 + Xj - cx0] *= 1 - mj
                    over.append(j)
            vis = float((own * keep[:own.shape[0], :own.shape[1]]).mean())
            if vis > 0.97 or vis < 0.06: continue                 # fully shown, or fully under another zone's own art
            at_edge = min(x0, y0, 1002 - x1, 668 - y1) < 30
            if not at_edge and OA[z][y0:y1, x0:x1].mean() > 0.6:
                stats[0] += 1; mark(add[z], x0, y0, x1, y1)
                for j in over:           # uncover it: hole in every zone drawn above
                    Xj, Yj, wj_, hj_ = place[j]
                    mark(hole[j], (cx0 - Xj) * 1002 / wj_, (cy0 - Yj) * 668 / hj_, (cx1 - Xj) * 1002 / wj_, (cy1 - Yj) * 668 / hj_)
            else:
                stats[1] += 1                               # left as it is: a hole here would only show bare filler
        stats[2] += len(words[z])
    for z, _ in zs:
        # a zone's own names are never punched out by a neighbour's
        own = np.zeros((MS, MS), np.float32)
        for b in words[z]: mark(own, *b)
        own *= 1 - gone[z]
        f = lambda a: np.clip(cv2.GaussianBlur(a, (0, 0), 1.0) * 1.6, 0, 1)
        hz = np.maximum(np.maximum(hole[z] * (1 - own), gone[z]), cut[z] * (1 - np.clip(add[z], 0, 1)))
        np.savez_compressed(f"adj_{z}.npz", add=(f(add[z] * (1 - gone[z])) * 255).astype(np.uint8), hole=(np.maximum(f(np.maximum(hole[z] * (1 - own), gone[z])), hz) * 255).astype(np.uint8))
    print(cont, "names:", stats[2], "uncovered:", stats[0], "removed:", stats[1])

if __name__ == "__main__":
    for c in sys.argv[1:]: run(int(c))
