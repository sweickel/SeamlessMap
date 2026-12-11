import sys; sys.path.insert(0, "./pycv")
import numpy as np, cv2

def _ranks(a):
    r = np.empty(a.size, np.float32); r[np.argsort(a, axis=None)] = np.arange(a.size, dtype=np.float32) / a.size
    return r.reshape(a.shape)

def ink_sea(sb1, S, coast, hole, keep, seed=3, period=4.5, reach=46.0, ink_a=0.78):
    """Painted sea at xS with ALL coastal hatching redrawn from the new coastline.
    sb1: 1x RGB sea (holes already roughly filled). coast: 1x bool, land the hatching hugs.
    hole: 1x bool, refilled pixels. keep: 1x float 0..1, painting left alone (frame)."""
    sb1 = sb1.astype(np.float32); h, w = sb1.shape[:2]; W, H = w * S, h * S
    keep = keep.astype(np.float32)
    L = cv2.cvtColor(np.clip(sb1, 0, 255).astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    ev = cv2.GaussianBlur(np.abs(L - cv2.blur(L, (1, 7))), (0, 0), 4)
    eh = cv2.GaussianBlur(np.abs(L - cv2.blur(L, (7, 1))), (0, 0), 4)
    h0 = np.clip((ev - 2.6) / 2.0, 0, 1) * np.clip((ev / (eh + 1.0) - 1.1) / 0.25, 0, 1)
    h0 = np.clip(cv2.GaussianBlur(cv2.dilate(h0, np.ones((5, 5), np.uint8)), (0, 0), 2), 0, 1) * (1 - keep)
    k = np.ones((7, 5), np.uint8)
    P = cv2.GaussianBlur(cv2.dilate(sb1, k), (0, 0), 2.5)
    I = cv2.GaussianBlur(cv2.erode(sb1, k), (0, 0), 2.5)
    strong = h0 > 0.8
    ink = np.median(I[strong], axis=0) if strong.sum() > 500 else np.array([118, 78, 40], np.float32)
    # the local-max paper estimate runs a little pale: bring it back to the tone of open sea
    cd = cv2.dilate(coast.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (13, 13))) > 0
    plain = (h0 < 0.03) & ~hole & ~cd & (keep < 0.05)
    gain = sb1[plain].mean(0) / P[plain].mean(0)
    P = P * gain
    # refilled strips: smooth sea colour carried in from the painted sea around them
    val = ((~hole) & ~cd & (keep < 0.5) & (h0 < 0.2)).astype(np.float32)
    src = sb1 * (1 - h0[..., None]) + P * h0[..., None]
    col = cv2.GaussianBlur(src * val[..., None], (0, 0), 14) / (cv2.GaussianBlur(val, (0, 0), 14)[..., None] + 1e-4)
    w14 = cv2.GaussianBlur(val, (0, 0), 14)
    w45 = cv2.GaussianBlur(val, (0, 0), 45)
    col45 = cv2.GaussianBlur(src * val[..., None], (0, 0), 45) / (w45[..., None] + 1e-4)
    t14 = np.clip(w14 / 0.08, 0, 1)[..., None]
    col = col * t14 + col45 * (1 - t14)
    far = w45 < 0.01
    col[far] = cv2.GaussianBlur(src, (0, 0), 6)[far]
    hf = np.clip(cv2.GaussianBlur(cv2.dilate(hole.astype(np.uint8), np.ones((5, 5), np.uint8)).astype(np.float32), (0, 0), 2.5) * 1.3, 0, 1) * (1 - keep)
    hf = np.maximum(hf, h0)                                   # under removed hatching too: open-sea colour, not a smear
    hf = np.maximum(hf, np.clip(cv2.GaussianBlur(hf, (0, 0), 12) * 1.15, 0, 1)) * (1 - keep)   # and ease into the untouched sea, no tone step
    paper = sb1 * (1 - hf[..., None]) + col * hf[..., None]
    # mottling for the flattened parts, taken from a stretch of open painted sea
    hp = sb1 - cv2.GaussianBlur(sb1, (0, 0), 13)
    Q = 150
    busy = cv2.blur(h0 + cd + hole + keep + 0.02 * np.abs(cv2.Laplacian(L, cv2.CV_32F)), (Q, Q))
    busy[:Q, :] = 9; busy[-Q:, :] = 9; busy[:, :Q] = 9; busy[:, -Q:] = 9
    py, px = np.unravel_index(busy.argmin(), busy.shape)
    pt = hp[py - Q // 2:py + Q // 2, px - Q // 2:px + Q // 2]
    tile = np.vstack([np.hstack([pt, pt[:, ::-1]]), np.hstack([pt[::-1], pt[::-1, ::-1]])])
    mot = np.tile(tile, (-(-h // tile.shape[0]), -(-w // tile.shape[1]), 1))[:h, :w]
    lim = 2.2 * mot.std()
    mot = np.clip(mot, -lim, lim)                              # no specks or scratches repeating with the tile
    flat = hf[..., None]
    paper = paper + mot * flat
    up = lambda a, i=cv2.INTER_LINEAR: cv2.resize(a, (W, H), interpolation=i)
    out = up(paper)
    # ---- strokes
    rng = np.random.default_rng(seed)
    d = up(cv2.distanceTransform((~coast).astype(np.uint8), cv2.DIST_L2, 5))            # art px to the coast
    n2 = up(cv2.GaussianBlur(rng.normal(0, 1, (h // 4 + 1, w // 4 + 1)).astype(np.float32), (0, 0), 5))
    n2 /= n2.std() + 1e-6
    pS = period * S; K = int(H / pS) + 2
    def n1(sig):
        a = cv2.GaussianBlur(rng.normal(0, 1, (K, W)).astype(np.float32), (0, 0), sigmaX=sig, sigmaY=0.01)
        return a / (a.std() + 1e-6)
    U = _ranks(n1(2.0 * period * S)); Wn = n1(5.0 * period * S); Tn = n1(3.0 * period * S)
    yy = np.arange(H, dtype=np.float32) / pS
    kk = np.floor(yy).astype(np.int32); t = (yy - kk - 0.5)[:, None]
    dens = np.clip((reach - (d + n2 * reach * 0.22)) / (reach * 0.6), 0, 1) * 0.95
    pres = np.clip((dens - U[kk]) / 0.06, 0, 1)
    half = (0.19 + 0.045 * Tn[kk]) * (0.25 + 0.75 * pres)
    m = np.clip((half - np.abs(t - 0.10 * Wn[kk])) * pS / 1.1 + 0.5, 0, 1) * (pres > 0)
    m *= np.clip((d - 1.0) / 1.0, 0, 1) * (1 - up(keep))
    An = n1(7.0 * period * S)[kk] * 0.5 + n2 * 0.5                                        # ink runs thin and thick along a stroke
    m = (m * np.clip(ink_a + 0.14 * An, 0.3, 0.95))[..., None]
    g = cv2.GaussianBlur(rng.normal(0, 1, (H, W)).astype(np.float32), (0, 0), 0.8) * 4.0
    # ink soaks into the paper: the mottling shows through the strokes
    pm = cv2.GaussianBlur(out, (0, 0), 6.0 * S)
    inked = out * (ink / np.maximum(pm, 1.0)) * 0.55 + ink * 0.45
    out = out * (1 - m) + inked * m + (g * up(flat[..., 0]))[..., None] + g[..., None] * m
    return out
