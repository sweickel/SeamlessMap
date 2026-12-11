import sys, json; sys.path.insert(0, "./pycv"); sys.path.insert(0, ".")
import numpy as np, cv2
exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
from cleanup import clean_base, land_mask, TITLE_BOX
from sea import draw_sea, flat_sea, grain
from psea import reflect_fill
from hatch import ink_sea
ZLO, ZHI = 0.62, 0.92
DUMP_ONLY = '--dump' in sys.argv
FRINGE = 13   # art px of zone-painted coastal water that may be cut away
S = 4; GRID = 128; HALO = 9; HATCH = 30; SYN = 78; MARGIN = 100  # 1x px per 512px output tile

FLAT_E = 7.5                              # filler with less high-pass energy than this counts as cloud
RIM = 9                                   # art px of pale rim / dark halo around painted land
RIMCOL = np.array([150, 152, 132], np.float32)
MSRC = 2548   # zone whose background is a full terrain painting
MSKIP = [(100, 50, 335, 110), (45, 245, 230, 320), (105, 560, 325, 630)]   # its painted names

def mountains(gap, zscale, seed):
    """High-pass mountain detail (float RGB, 0 where no gap) covering `gap`."""
    src = np.asarray(base(MSRC).convert("RGB")).astype(np.float32)
    bad = np.zeros(src.shape[:2], np.float32)
    for x0, y0, x1, y1 in MSKIP: bad[y0:y1, x0:x1] = 1
    bad[:45] = 1; bad[-45:] = 1; bad[:, :45] = 1; bad[:, -45:] = 1
    bad[(src[..., 2] > src[..., 0] - 8)] = 1                                  # water
    bad = cv2.dilate(bad, np.ones((9, 9), np.uint8))
    gray = cv2.cvtColor(src.astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    edge = cv2.GaussianBlur(np.abs(cv2.Sobel(gray, cv2.CV_32F, 1, 0)) + np.abs(cv2.Sobel(gray, cv2.CV_32F, 0, 1)), (0, 0), 7)
    hp = src - cv2.GaussianBlur(src, (0, 0), 9)
    P = 84
    cands = []
    for y in range(0, src.shape[0] - P, 10):
        for x in range(0, src.shape[1] - P, 10):
            if bad[y:y + P, x:x + P].mean() < 0.01:
                cands.append((edge[y:y + P, x:x + P].mean(), x, y))
    cands.sort(reverse=True)
    cands = cands[:max(12, len(cands) // 4)]
    print("mountain patches:", len(cands))
    Q = int(P * zscale * 1.15)
    win = np.outer(np.hanning(Q), np.hanning(Q)).astype(np.float32) ** 0.7
    rng = np.random.default_rng(seed + 7)
    H, W = gap.shape
    acc = np.zeros((H, W, 3), np.float32); wsum = np.zeros((H, W), np.float32)
    core = cv2.erode((gap > 0.6).astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (41, 41)))
    step = int(Q * 0.55)
    for cy in range(0, H, step):
        for cx in range(0, W, step):
            jx = cx + int(rng.integers(-step // 3, step // 3 + 1)); jy = cy + int(rng.integers(-step // 3, step // 3 + 1))
            x0, y0 = jx - Q // 2, jy - Q // 2
            if x0 < 0 or y0 < 0 or x0 + Q > W or y0 + Q > H: continue
            if core[y0:y0 + Q:8, x0:x0 + Q:8].max() == 0: continue
            _, sx, sy = cands[int(rng.integers(len(cands)))]
            patch = cv2.resize(hp[sy:sy + P, sx:sx + P], (Q, Q), interpolation=cv2.INTER_CUBIC)
            if rng.random() < 0.5: patch = patch[:, ::-1]
            w4 = win ** 3
            acc[y0:y0 + Q, x0:x0 + Q] += patch * w4[..., None]
            wsum[y0:y0 + Q, x0:x0 + Q] += w4
    out = acc / np.maximum(wsum, 0.15)[..., None]
    return out * np.clip((gap - 0.3) / 0.5, 0, 1)[..., None]

DONOR = 2482                         # zone whose background is wall-to-wall mountain ranges
OURS_BOX = {1414: [(368, 572, 482, 646)], 1415: [(540, 0, 705, 84)]}   # painted land that runs into the frame but is the continent's (art px)

def terrain(RH, RW, zscale):
    """Mountain-range line work (high-pass, float RGB) tiled over the whole region,
    taken from a text-free zone painting at the zones' own scale."""
    d = np.asarray(clean_base_zone(DONOR).convert("RGB")).astype(np.float32)[90:630, 70:930]
    hp = d - cv2.GaussianBlur(d, (0, 0), 28)
    hp[cv2.dilate((d[..., 2] > d[..., 0] - 14).astype(np.uint8), np.ones((9, 9), np.uint8)) > 0] = 0   # no lakes
    hp = cv2.GaussianBlur(hp, (0, 0), 0.01) if False else hp
    hp = cv2.resize(hp, None, fx=zscale, fy=zscale, interpolation=cv2.INTER_LANCZOS4)
    # repeat with cross-faded overlaps (no mirror symmetry)
    h, w = hp.shape[:2]; ov = 110
    wy = np.minimum(np.minimum(np.arange(h) + 1, h - np.arange(h)) / ov, 1.0).astype(np.float32)
    wx = np.minimum(np.minimum(np.arange(w) + 1, w - np.arange(w)) / ov, 1.0).astype(np.float32)
    wgt = np.outer(wy, wx)
    acc = np.zeros((RH + h, RW + w, 3), np.float32); ws = np.zeros((RH + h, RW + w), np.float32)
    row = 0
    for y in range(-ov, RH, h - ov):
        off = (row * (w // 3)) % (w - ov); row += 1                    # stagger rows so repeats do not line up
        for x in range(-ov - off, RW, w - ov):
            ys, xs = max(0, y), max(0, x)
            ye, xe = min(RH, y + h), min(RW, x + w)
            if ye <= ys or xe <= xs: continue
            acc[ys:ye, xs:xe] += hp[ys - y:ye - y, xs - x:xe - x] * wgt[ys - y:ye - y, xs - x:xe - x, None]
            ws[ys:ye, xs:xe] += wgt[ys - y:ye - y, xs - x:xe - x]
    return acc[:RH, :RW] / np.maximum(ws[:RH, :RW], 1e-3)[..., None]

def bake(cont):
    raw = np.asarray(base(cont).convert("RGB"))
    C1, _ = clean_base(raw, cont)
    land1 = land_mask(raw, TITLE_BOX.get(cont))
    zs = []
    for z in zones(cont):
        rc = rect(z, cont)
        if rc and ovs.get(art[z]): zs.append((z, rc))
    # bigger zones underneath; the custom zones (ids 2000+) sit on top of the classic ones they overlap
    zs.sort(key=lambda t: (t[0] >= 2000, -(t[1][1]-t[1][0])*(t[1][3]-t[1][2])))
    # zone coverage at 1x, to tell the continent's own land from the parchment frame
    A1 = np.zeros((668, 1002), np.uint8)
    for z, (u0, u1, v0, v1) in zs:
        w1, h1 = max(1, round((u1-u0)*1002)), max(1, round((v1-v0)*668))
        zm = (np.asarray(zone_mask(z).resize((w1, h1), Image.BILINEAR)) > 127).astype(np.uint8)
        X, Y = round(u0*1002), round(v0*668)
        sx0, sy0 = max(0, -X), max(0, -Y); ex, ey = min(w1, 1002 - X), min(h1, 668 - Y)
        if ex > sx0 and ey > sy0: A1[Y+sy0:Y+ey, X+sx0:X+ex] |= zm[sy0:ey, sx0:ex]
    # the painted sea hatching next to the frame is not land
    Lg = cv2.cvtColor(raw, cv2.COLOR_RGB2GRAY).astype(np.float32)
    ev = cv2.GaussianBlur(np.abs(Lg - cv2.blur(Lg, (1, 7))), (0, 0), 4)
    eh = cv2.GaussianBlur(np.abs(Lg - cv2.blur(Lg, (7, 1))), (0, 0), 4)
    stripe = cv2.dilate(((ev > 5.5) & (ev / (eh + 1.0) > 1.5)).astype(np.uint8), np.ones((7, 7), np.uint8)) > 0
    land1 = land1.copy(); land1[stripe & (cv2.dilate(A1, np.ones((31, 31), np.uint8)) == 0)] = 0
    hh, ww = land1.shape
    by, bxx = np.mgrid[0:hh, 0:ww]
    bd1 = np.minimum(np.minimum(bxx, ww - 1 - bxx), np.minimum(by, hh - 1 - by))
    n, lab = cv2.connectedComponents(((land1 > 0) & (bd1 < 62)).astype(np.uint8))
    frame1 = np.isin(lab, np.unique(lab[(bd1 < 12) & (lab > 0)]))
    frame1 &= cv2.dilate(A1, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (61, 61))) == 0   # land by the zones is ours
    for bx0, by0, bx1, by1 in OURS_BOX.get(cont, []): frame1[by0:by1, bx0:bx1] = False
    ours = ((land1 > 0) & ~frame1).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(ours)
    nearz = cv2.dilate(A1, np.ones((9, 9), np.uint8)) > 0
    for i in range(1, n):                                            # painted specks and sea decorations go
        if not nearz[lab == i].any(): ours[lab == i] = 0
    ours1 = ours * 255
    fm1 = np.clip((cv2.GaussianBlur(cv2.dilate(frame1.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (11, 11))).astype(np.float32), (0, 0), 4) - 0.03) * 1.25, 0, 1)
    # region (1x px), grid aligned: every bit of land that gets redrawn
    ys_, xs_ = np.nonzero((ours > 0) | (A1 > 0))
    x0 = max(0, (int(xs_.min()) - 44) // GRID * GRID); y0 = max(0, (int(ys_.min()) - 44) // GRID * GRID)
    x1 = min(1002, -(-(int(xs_.max()) + 44) // GRID) * GRID); y1 = min(668, -(-(int(ys_.max()) + 44) // GRID) * GRID)
    cols, rows = -(-(x1 - x0) // GRID), -(-(y1 - y0) // GRID)
    RW, RH = cols * GRID * S, rows * GRID * S
    # continent layer at 8x (pad 1x crop to full grid with edge pixels)
    crop = np.pad(C1, ((0, 668), (0, 1002), (0, 0)), mode="edge")[y0:y0 + rows*GRID, x0:x0 + cols*GRID]
    Cb = cv2.resize(crop, (RW, RH), interpolation=cv2.INTER_CUBIC).astype(np.float32)
    lcrop = np.pad(land1, ((0, 668), (0, 1002)), mode="edge")[y0:y0 + rows*GRID, x0:x0 + cols*GRID]
    Lw = cv2.GaussianBlur(cv2.resize(lcrop, (RW, RH), interpolation=cv2.INTER_LINEAR).astype(np.float32) / 255, (0, 0), 0.75 * S)
    # zones layer
    Z = Image.new("RGBA", (RW, RH))
    ZID = np.zeros((RH, RW), np.uint8)
    for z, (u0, u1, v0, v1) in zs:
        w, h = round((u1-u0)*1002*S), round((v1-v0)*668*S)
        layer = zone_composite(z, zone_mask(z)).resize((w, h), Image.LANCZOS)
        Z.alpha_composite(layer, (round((u0*1002 - x0)*S), round((v0*668 - y0)*S)))
        ox, oy = round((u0*1002 - x0)*S), round((v0*668 - y0)*S)
        la = np.asarray(layer)[..., 3]
        sx0, sy0 = max(0, ox), max(0, oy); sx1, sy1 = min(RW, ox + w), min(RH, oy + h)
        sub = ZID[sy0:sy1, sx0:sx1]
        sub[la[sy0-oy:sy1-oy, sx0-ox:sx1-ox] > 127] = len(zs) and (zs.index((z, (u0, u1, v0, v1))) + 1)
    Za = np.asarray(Z).astype(np.float32) / 255
    A = Za[..., 3:4]; Zrgb = Za[..., :3] * 255
    # the zone masks fade out over a wide band, which showed each zone painting's
    # murky surroundings as a dark smudge around it: end the zone art on a tight edge instead
    A = np.clip((A - ZLO) / (ZHI - ZLO), 0, 1); A = A * A * (3 - 2 * A)
    # gap fill: zone colour field + continent brush detail, on land only
    sig = 5 * S
    field = cv2.GaussianBlur(Zrgb * A, (0, 0), sig) / (cv2.GaussianBlur(A[..., 0], (0, 0), sig)[..., None] + 1e-4)
    near = np.clip(cv2.GaussianBlur(A[..., 0], (0, 0), sig) * 3, 0, 1)[..., None]
    # parchment texture from a zone's plain background, at zone-art scale, mirror-tiled
    pz = np.asarray(base(1431).convert("RGB"))[150:450, 300:700].astype(np.float32)
    zscale = np.median([(r[1]-r[0])*1002*S/1002 for _, r in zs])
    pz = cv2.resize(pz, None, fx=zscale, fy=zscale, interpolation=cv2.INTER_AREA)
    pd = pz - cv2.GaussianBlur(pz, (0, 0), 6)
    # drop map symbols caught in the sample (they would repeat with the tile)
    mag = cv2.GaussianBlur(np.abs(pd).max(2), (0, 0), 3)
    bad = cv2.dilate((mag > mag.mean() * 2.2).astype(np.uint8), np.ones((25, 25), np.uint8)) > 0
    for sh in (90, -90, 180, -180, 270):
        ok = bad & ~np.roll(bad, sh, axis=1)
        pd[ok] = np.roll(pd, sh, axis=1)[ok]; bad &= ~ok
    pd[bad] = 0
    print("grain specks patched; left:", int(bad.sum()))
    tile = np.vstack([np.hstack([pd, pd[:, ::-1]]), np.hstack([pd[::-1], pd[::-1, ::-1]])])
    reps = (-(-RH // tile.shape[0]), -(-RW // tile.shape[1]), 1)
    parch = np.tile(tile, reps)[:RH, :RW]
    detail = Cb - cv2.GaussianBlur(Cb, (0, 0), 5)
    # all land: colour = zone colour field near zones, continent colour elsewhere;
    # texture = parchment everywhere + continent's own lines where zones are far
    color = cv2.GaussianBlur(cv2.resize(cv2.GaussianBlur(cv2.resize(Cb, (RW // 8, RH // 8), interpolation=cv2.INTER_AREA), (0, 0), 4), (RW, RH), interpolation=cv2.INTER_LINEAR), (0, 0), 3) * (1 - near) + field * near
    # pull uncovered land toward the zone maps' own parchment tone
    pmean = pz.reshape(-1, 3).mean(0)
    color = color * 0.6 + pmean * 0.4
    landfill = color + parch * 1.5
    # bare land between zones gets mountain ranges: text-free mountain art from a
    # zone background, stamped as line detail in the local colour
    gap = cv2.GaussianBlur((cv2.resize(lcrop, (RW, RH), interpolation=cv2.INTER_LINEAR) > 127).astype(np.float32) * (1 - A[..., 0]), (0, 0), 3)
    TER = terrain(RH, RW, zscale)
    landfill = landfill + TER * np.clip((gap - 0.3) / 0.5, 0, 1)[..., None]
    # better filler: every zone's own background painting already draws the
    # terrain around it (the mountains toward its neighbours). Use that, with the
    # neighbours' names taken out, wherever a zone's rectangle reaches into a gap.
    F = np.zeros((RH, RW, 3), np.float32); Fw = np.zeros((RH, RW), np.float32); Fm = np.zeros((RH, RW), np.float32)
    for z, (u0, u1, v0, v1) in zs:
        b = np.asarray(clean_base_zone(z).convert("RGB")).astype(np.float32)
        hz, wz = b.shape[:2]
        yy0, xx0 = np.mgrid[0:hz, 0:wz].astype(np.float32)
        ramp = np.clip(np.minimum(np.minimum(xx0, wz - 1 - xx0) / wz, np.minimum(yy0, hz - 1 - yy0) / hz) / 0.10 - 0.45, 0, 1)
        water = cv2.GaussianBlur(((b[..., 2] > b[..., 0] - 12)).astype(np.float32), (0, 0), 4)
        ramp = ramp * np.clip(1 - water * 2.5, 0, 1)
        w, h = round((u1-u0)*1002*S), round((v1-v0)*668*S)
        X, Y = round((u0*1002 - x0)*S), round((v0*668 - y0)*S)
        bb = cv2.resize(b, (w, h), interpolation=cv2.INTER_LANCZOS4); rr = cv2.resize(ramp, (w, h), interpolation=cv2.INTER_LINEAR)
        sx0, sy0 = max(0, -X), max(0, -Y); ex, ey = min(w, RW - X), min(h, RH - Y)
        if ex <= sx0 or ey <= sy0: continue
        sl = (slice(Y + sy0, Y + ey), slice(X + sx0, X + ex)); r2 = rr[sy0:ey, sx0:ex]
        wt = r2 ** 5 + 1e-6 * (r2 > 0)
        F[sl] += bb[sy0:ey, sx0:ex] * wt[..., None]; Fw[sl] += wt; Fm[sl] = np.maximum(Fm[sl], r2)
    t = np.clip(Fm * 3.0, 0, 1)[..., None]
    Fi = F / (Fw[..., None] + 1e-9)
    # where a zone painting has only soft cloud to offer, draw the mountain line work over it
    fe = cv2.GaussianBlur(np.abs(Fi - cv2.GaussianBlur(Fi, (0, 0), 1.5 * S)).mean(2), (0, 0), 2.0 * S)
    flat = np.clip((FLAT_E - fe) / (FLAT_E * 0.25), 0, 1)
    print("filler detail energy percentiles:", np.percentile(fe[Fm > 0.3], [10, 30, 50, 70, 90]).round(1))
    landfill = landfill * (1 - t) + (Fi + TER * (flat * np.clip((gap - 0.3) / 0.5, 0, 1))[..., None]) * t
    # ---- crisp coast: land = zone art, plus continent land that is not just a
    # halo hugging the sea; the whole sea is redrawn (flat, grained, hatched)
    # the zone paintings carry their own coastal water and hatching, at their own
    # scale and softness. Cut that fringe off so the whole coast gets one drawn hatching.
    a0 = A[..., 0]
    zb = cv2.GaussianBlur(Zrgb, (0, 0), 1.5)
    water = (zb[..., 2] - zb[..., 0]) > -45                           # painted shallows, rivers, lakes
    zh = cv2.cvtColor(np.clip(cv2.GaussianBlur(Zrgb, (0, 0), 3), 0, 255).astype(np.uint8), cv2.COLOR_RGB2HSV)
    dull = ((zh[..., 1] < 128) & (zh[..., 2] < 140)) | ((zh[..., 1] < 70) & (zh[..., 2] < 185))                    # the grey-brown hatched strip beyond the shallows
    inz = a0 >= 0.3
    lfull = np.pad(ours1, ((0, 668), (0, 1002)), mode="edge")[y0:y0 + rows*GRID, x0:x0 + cols*GRID]
    lfull = cv2.resize(lfull, (RW, RH), interpolation=cv2.INTER_LINEAR) > 127
    le = cv2.erode(lfull.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * HALO * S + 1, 2 * HALO * S + 1))) > 0
    sea0 = (~inz) & ~le                                              # open sea (the painted land's outer halo counts as sea)
    R = FRINGE * S
    hs = (RW // 2, RH // 2)
    cand = cv2.resize(((water | dull) & inz).astype(np.uint8), hs, interpolation=cv2.INTER_NEAREST)
    cand = cv2.morphologyEx(cand, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    grow = cv2.resize(sea0.astype(np.uint8), hs, interpolation=cv2.INTER_NEAREST)
    k3 = np.ones((3, 3), np.uint8)
    for _ in range(int(R / 2)):
        grow = cv2.dilate(grow, k3) & (cand | grow)
    cut = cv2.morphologyEx(grow & cand, cv2.MORPH_OPEN, k3)
    cut = cv2.morphologyEx(cut, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)))
    cut = cv2.GaussianBlur(cv2.resize(cut.astype(np.float32), (RW, RH), interpolation=cv2.INTER_LINEAR), (0, 0), 1.2)
    print("zone coastal fringe cut: %.2f%% of region" % (100 * float((cut > 0.5).mean())))
    dbg_ = np.clip(Zrgb * a0[..., None], 0, 255).astype(np.uint8)[..., ::-1].copy()
    dbg_[cut > 0.5] = (255, 0, 255)
    cv2.imwrite(f"dbg_cut_{cont}.jpg", cv2.resize(dbg_, (RW // 2, RH // 2), interpolation=cv2.INTER_AREA))
    A = A * (1 - np.clip(cut * 1.6, 0, 1))[..., None]
    # scraps of the fringe left standing on their own go too (real islets are colourful and stay)
    k9 = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (9, 9))
    n_, lab_, st_, _ = cv2.connectedComponentsWithStats(cv2.morphologyEx((A[..., 0] > 0.5).astype(np.uint8), cv2.MORPH_OPEN, k9))
    big_ = np.zeros((RH, RW), np.uint8)
    for i_ in range(1, n_):
        bx, by_, bw, bh, ar = st_[i_]
        sl_ = (slice(by_, by_ + bh), slice(bx, bx + bw)); c_ = lab_[sl_] == i_
        if ar <= 150 * S * S and np.median(zh[..., 1][sl_][c_]) < 145 and np.median(zh[..., 2][sl_][c_]) < 140: continue
        big_[sl_][c_] = 1
    keep_ = cv2.dilate(big_, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (13, 13)))   # what the opening shaved off the keepers comes back
    A = A * cv2.GaussianBlur(keep_.astype(np.float32), (0, 0), 1.0)[..., None]
    Ab = (A[..., 0] > 0.5).astype(np.uint8)
    def up1(a, interp=cv2.INTER_LINEAR):
        c = np.pad(a, ((0, 668), (0, 1002)), mode="edge")[y0:y0 + rows*GRID, x0:x0 + cols*GRID]
        return cv2.resize(c, (RW, RH), interpolation=interp)
    Lup = (up1(ours1) > 127).astype(np.uint8)
    fm = up1(fm1)[..., None]
    Fup = (fm[..., 0] > 0.5).astype(np.uint8)
    d_sea0 = cv2.distanceTransform(Lup | Fup, cv2.DIST_L2, 3)
    land = ((Lup > 0) & (d_sea0 > HALO * S)) | (Ab > 0)
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (10 * S + 1, 10 * S + 1))
    land = (cv2.morphologyEx(land.astype(np.uint8), cv2.MORPH_CLOSE, k) > 0) & ((Lup > 0) | (Ab > 0))
    land = cv2.morphologyEx(land.astype(np.uint8), cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * S - 1, 2 * S - 1))) | Ab
    # filler land that was cut off along a ruler-straight line gets an uneven shore
    rs = np.random.default_rng(cont)
    wob = cv2.resize(cv2.GaussianBlur(rs.normal(0, 1, (RH // 8 + 1, RW // 8 + 1)).astype(np.float32), (0, 0), 1.6 * S), (RW, RH), interpolation=cv2.INTER_CUBIC)
    wob /= wob.std() + 1e-6
    land = ((cv2.GaussianBlur(land.astype(np.float32), (0, 0), 3.0 * S) + wob * 0.22 > 0.5) | (Ab > 0)).astype(np.uint8)
    # filler islets that run off the side of the redrawn region would be cut in half there: drop them
    n_, lab_ = cv2.connectedComponents(land)
    edge_ = np.zeros((RH, RW), bool)
    if x0 > 0: edge_[:, :2] = True
    if x0 + cols * GRID < 1002: edge_[:, -2:] = True
    if y0 > 0: edge_[:2] = True
    if y0 + rows * GRID < 668: edge_[-2:] = True
    for i_ in np.unique(lab_[edge_ & (lab_ > 0)]):
        c_ = lab_ == i_
        if not Ab[c_].any(): land[c_] = 0
    d_land = cv2.distanceTransform(1 - land, cv2.DIST_L2, 3)       # px into the sea
    np.savez_compressed(f"aux_{cont}.npz", land=land.astype(np.uint8), zid=ZID, x0=x0, y0=y0)
    d_zone = cv2.distanceTransform(1 - Ab, cv2.DIST_L2, 3)
    landsoft = cv2.GaussianBlur(land.astype(np.float32), (0, 0), 0.25 * S)[..., None]
    quiet = 1 - fm[..., 0]
    # The sea is the game's own painting, untouched: mottling, hatching, names,
    # compass and creatures. Only the painted continent itself (its land, dark
    # outline and pale rim) is taken out where the stitched zones do not cover
    # it, and that strip is refilled with the real painted hatching next to it
    # (mirrored across the old coastline), never blurred or redrawn.
    mine = (ours > 0) | (A1 > 0)
    obox = np.zeros(A1.shape, bool)
    for bx0, by0, bx1, by1 in OURS_BOX.get(cont, []): obox[by0:by1, bx0:bx1] = True
    nearme = cv2.dilate(mine.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (161, 161))) > 0
    painted = ((land1 > 0) | (land_mask(raw, TITLE_BOX.get(cont)) > 0))
    # dense hatching reads as "land" to the colour test; real land has no horizontal stripes
    sat_ = cv2.GaussianBlur(cv2.cvtColor(raw, cv2.COLOR_RGB2HSV)[..., 1], (0, 0), 0.6) > 125
    solid_ = cv2.morphologyEx(sat_.astype(np.uint8), cv2.MORPH_OPEN, np.ones((9, 1), np.uint8))
    solid_ = cv2.morphologyEx(solid_, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
    painted &= cv2.dilate(solid_, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))) > 0
    stripe_ = cv2.morphologyEx(((ev > 5.5) & (ev / (eh + 1.0) > 1.5)).astype(np.uint8), cv2.MORPH_OPEN, np.ones((5, 5), np.uint8)) > 0
    painted &= ~stripe_
    painted = cv2.morphologyEx(painted.astype(np.uint8), cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))) > 0
    # whole patches of hatching over warm parchment still pass: drop components that are striped throughout
    n_, lab_ = cv2.connectedComponents(painted.astype(np.uint8))
    core_ = cv2.erode(painted.astype(np.uint8), np.ones((7, 7), np.uint8)) > 0
    for i_ in range(1, n_):
        c_ = lab_ == i_
        cc_ = c_ & core_
        rr_ = ev / (eh + 1.0)
        m_ = float(np.median(rr_[cc_])) if cc_.any() else float(np.median(rr_[c_]))
        if c_.sum() > 150: print("  land patch", int(c_.sum()), "stripe energy %.1f" % m_)
        if m_ > 1.12: painted[c_] = False
    solidland = painted.copy()
    painted &= ~frame1 & nearme
    tb_ = TITLE_BOX.get(cont)
    if tb_:   # a painted islet the map title ran across was left cut in half when the title was painted out
        n_, lab_ = cv2.connectedComponents((solidland & ~frame1).astype(np.uint8))
        tbm_ = np.zeros(A1.shape, bool); tbm_[max(0, tb_[1] - 6):tb_[3] + 6, max(0, tb_[0] - 6):tb_[2] + 6] = True
        for i_ in np.unique(lab_[tbm_ & (lab_ > 0)]):
            c_ = lab_ == i_
            if c_.sum() < 3000 and not A1[c_].any(): painted |= c_
    cv2.imwrite(f"dbg_painted_{cont}.png", painted.astype(np.uint8) * 255)
    # border parchment that merely comes close to the zones is not the continent: leave it as painted
    n_, lab_ = cv2.connectedComponents(painted.astype(np.uint8))
    for i_ in np.unique(lab_[(bd1 < 8) & (lab_ > 0)]):
        c_ = lab_ == i_
        if A1[c_].mean() < 0.2 and not obox[c_].any(): painted[c_] = False
    hole = cv2.dilate(painted.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * RIM + 1, 2 * RIM + 1))) > 0
    hole = cv2.morphologyEx(hole.astype(np.uint8), cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (15, 15))) > 0   # ring islets, lagoons, slivers between islets
    # scraps of border land next to the kept frame stay as painted (only pieces that reach the zones go)
    n_, lab_ = cv2.connectedComponents(hole.astype(np.uint8))
    nearf_ = cv2.dilate(frame1.astype(np.uint8), np.ones((25, 25), np.uint8)) > 0
    for i_ in np.unique(lab_[nearf_ & (lab_ > 0)]):
        c_ = lab_ == i_
        if not (c_ & (A1 > 0)).any(): hole[c_] = False
    hole &= ~(cv2.dilate(frame1.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0)
    hole &= (bd1 >= 26) | obox
    nl = cv2.resize(land.astype(np.float32), (cols * GRID, rows * GRID), interpolation=cv2.INTER_AREA)
    newland1 = np.zeros((668, 1002), bool)
    newland1[y0:min(668, y0 + rows * GRID), x0:min(1002, x0 + cols * GRID)] = nl[:668 - y0, :1002 - x0] > 0.02
    landish = cv2.dilate(solidland.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * RIM + 3, 2 * RIM + 3))) > 0
    cv2.imwrite(f"dbg_hole_{cont}.png", (hole * 255).astype(np.uint8))
    sb1, deep = reflect_fill(C1, hole, bad=frame1 | landish | (bd1 < 3), pref=(ev > 4.5) & (ev / (eh + 1.0) > 1.2), vpen=60.0)
    print('unfilled sea px outside new land:', int((deep & ~newland1).sum()))
    sb1 = sb1.astype(np.float32)
    cv2.imwrite(f"dbg_sea_{cont}.png", cv2.cvtColor(np.clip(sb1, 0, 255).astype(np.uint8), cv2.COLOR_RGB2BGR))
    tb = TITLE_BOX.get(cont)
    touched = cv2.dilate((hole | newland1).astype(np.uint8), np.ones((9, 9), np.uint8)) > 0
    if tb: touched[tb[1]:tb[3], tb[0]:tb[2]] = True                   # the continent title was painted out there
    FW, FH = 1002 * S, 668 * S
    # the painted sea keeps its paper and mottling; every coastal hatch line is drawn anew
    # from the new coastline, so nothing is copied, mirrored or left ending in a straight edge
    isl_ = (solidland & ~hole & ~frame1 & (bd1 >= 40)).astype(np.uint8)
    n_, lab_, st_, _ = cv2.connectedComponentsWithStats(isl_)
    big_ = np.isin(lab_, [i_ for i_ in range(1, n_) if st_[i_, cv2.CC_STAT_AREA] >= 400])   # real painted islands only
    coast1 = newland1 | (big_ & (cv2.distanceTransform((~newland1).astype(np.uint8), cv2.DIST_L2, 5) < 110))
    fullsea = ink_sea(sb1, S, coast1, hole, np.maximum(fm1, (bd1 < 3).astype(np.float32)), seed=cont, period=1.4, reach=17.0, ink_a=0.74)   # same fine pitch as the zone maps' own coastal hatching
    touched[:] = True
    sea = np.pad(fullsea, ((0, max(0, y0 * S + RH - FH)), (0, max(0, x0 * S + RW - FW)), (0, 0)), mode="edge")[y0 * S:y0 * S + RH, x0 * S:x0 * S + RW].copy()
    # the pale band the painting has along every shore, at the new coastline
    rim = np.clip(1 - (d_land - 1.6 * S) / (1.1 * S), 0, 1) * 0.55 * quiet
    rim = cv2.GaussianBlur(rim.astype(np.float32), (0, 0), 0.3 * S)[..., None]
    pale = cv2.GaussianBlur(sea, (0, 0), 2 * S) * 0.35 + RIMCOL * 0.65
    sea = sea * (1 - rim) + pale * rim
    bg = sea
    lm = landsoft * (1 - fm)
    under = bg * (1 - lm) + landfill * lm
    # mask for the one-world-map view: the land plus the sea right around it
    wm8 = np.clip(1 - (d_land - 46 * S) / (34.0 * S), 0, 1) * quiet
    wm8 = np.maximum(wm8, np.clip(A[..., 0] * 2, 0, 1))
    wm1 = np.zeros((668, 1002), np.float32)
    small = cv2.resize(wm8, (cols * GRID, rows * GRID), interpolation=cv2.INTER_AREA)
    wm1[y0:min(668, y0 + rows * GRID), x0:min(1002, x0 + cols * GRID)] = small[:668 - y0, :1002 - x0]
    wimg = Image.fromarray((cv2.resize(wm1, (512, 512), interpolation=cv2.INTER_AREA) * 255).astype(np.uint8), "L")
    Image.merge("RGBA", (wimg, wimg, wimg, wimg)).save(f"world_{cont}.tga")
    out = under * (1 - A) + Zrgb * A
    out = np.clip(out, 0, 255).astype(np.uint8)
    del under, bg, sea, landfill, Cb
    # whole map: the painted sea everywhere, the redrawn region set in (identical along its border)
    full = np.clip(fullsea, 0, 255).astype(np.uint8)
    rh = min(out.shape[0], FH - y0 * S); rw = min(out.shape[1], FW - x0 * S)
    full[y0 * S:y0 * S + rh, x0 * S:x0 * S + rw] = out[:rh, :rw]
    out = full
    print("region", x0, y0, cols, rows)
    x0r, y0r = x0, y0
    x0 = y0 = 0; cols = -(-1002 // GRID); rows = -(-668 // GRID)
    # tiles the bake leaves exactly as painted are not shipped (the game's own art shows there)
    skip = [r * cols + c for r in range(rows) for c in range(cols)
            if not touched[r * GRID:(r + 1) * GRID, c * GRID:(c + 1) * GRID].any()]
    json.dump(skip, open(f"bake_{cont}.plain.json", "w"))
    meta = dict(cont=cont, x0=x0, y0=y0, cols=cols, rows=rows, grid=GRID, scale=S, rx0=x0r, ry0=y0r)
    return out, meta

if __name__ == "__main__":
    cont = int(sys.argv[1])
    out, meta = bake(cont)
    Image.fromarray(out).save(f"bake_{cont}.png")
    json.dump(meta, open(f"bake_{cont}.json", "w"))
    print(meta, out.shape)
