# One sea for every map: a flat colour with fine paper grain (a 512px tile that
# repeats exactly, so open-sea tiles are all the same file), crisp horizontal
# hatching thinning out from the coast, and a clean pale rim at the shore.
import numpy as np, cv2

SEA = np.array([136, 139, 114], np.float32)
PALE = np.array([182, 190, 172], np.float32)
INK = np.array([74, 58, 40], np.float32)
T = 512

_tile = None
def grain_tile():
    """512x512x3 float paper grain, periodic in both directions, mean 0."""
    global _tile
    if _tile is None:
        rng = np.random.default_rng(1234)
        fy = np.fft.fftfreq(T)[:, None]; fx = np.fft.fftfreq(T)[None, :]
        f = np.sqrt(fx * fx + fy * fy)
        def band(lo, hi, seed):
            n = np.fft.fft2(np.random.default_rng(seed).standard_normal((T, T)))
            w = np.exp(-(f / hi) ** 2) * (1 - np.exp(-(f / lo) ** 2))
            g = np.real(np.fft.ifft2(n * w)); return g / g.std()
        lum = band(0.03, 0.22, 1) * 3.2 + band(0.004, 0.03, 2) * 0.9      # fine fibres + soft mottling
        col = band(0.01, 0.08, 3) * 1.2
        _tile = np.dstack([lum + col, lum, lum - col]).astype(np.float32)
    return _tile

def grain(RH, RW, oy=0, ox=0):
    t = grain_tile()
    ys = (np.arange(RH) + oy) % T; xs = (np.arange(RW) + ox) % T
    return t[ys][:, xs]

def flat_sea(RH, RW, oy=0, ox=0):
    return SEA + grain(RH, RW, oy, ox)

def draw_sea(d_land, quiet, S, seed, oy=0, ox=0, step=13, reach=30, line=None, base=None, gw=1.0):
    """Sea for a window whose top-left is (ox, oy) px in the whole image.
    d_land: px distance to land; quiet: 0..1 weight (0 = leave plain, e.g. by the frame);
    S: px per map-art px; reach: hatching width in art px; line: weight for an inked shoreline."""
    RH, RW = d_land.shape
    # base: the painted sea colour (else the flat colour); gw: grain weight
    sea = flat_sea(RH, RW, oy, ox) if base is None else base + grain(RH, RW, oy, ox) * gw
    rng = np.random.default_rng(seed)
    nrow = (RH + oy) // step + 2
    noise = cv2.GaussianBlur(rng.standard_normal((nrow, RW)).astype(np.float32), (0, 0), sigmaX=22, sigmaY=0.01)
    noise /= noise.std()
    yy = np.arange(RH)[:, None] + oy; xx = np.arange(RW)[None, :] + ox
    row = np.clip((yy + step // 2) // step, 0, nrow - 1)
    cy = row * step + np.sin(xx / 47.0 + row * 1.7)
    prof = np.clip(1.25 - np.abs(yy - cy), 0, 1).astype(np.float32)          # ~2px crisp stroke
    dn = d_land / (reach * S)
    thr = -1.9 + 3.7 * dn ** 0.9
    on = np.clip((np.take_along_axis(noise, np.broadcast_to(row, (RH, RW)).astype(np.int64), 0) - thr) * 6.0, 0, 1)
    hatch = quiet * prof * on * np.clip((d_land - 3.2 * S) / (0.6 * S), 0, 1) * np.clip((1 - dn) * 4, 0, 1)
    sea = sea * (1 - 0.62 * hatch[..., None]) + INK * 0.62 * hatch[..., None]
    # shore: a defined pale ribbon, then a faint wider tint
    rib = np.clip(1 - (d_land - 1.3 * S) / (0.5 * S), 0, 1) * 0.78 + np.exp(-d_land / (6.0 * S)) * 0.16
    rib = (np.clip(rib, 0, 0.85) * quiet * np.clip((reach * S - d_land) / (6.0 * S), 0, 1))[..., None]
    pale = PALE if base is None else base * 0.4 + PALE * 0.6
    sea = sea * (1 - rib) + (pale + grain(RH, RW, oy, ox) * 0.6) * rib
    if line is not None:
        ln = (quiet * line * np.clip(1 - np.abs(d_land - 1.5) / 1.5, 0, 1))[..., None]
        sea = sea * (1 - 0.75 * ln) + INK * 0.75 * ln
    return sea
