import sys; sys.path.insert(0, "./pycv")
import numpy as np, cv2

def crisp_sea(sb1, S, strength=1.0, want_mask=False):
    """Upscale the painted sea xS and redraw its hatching as crisp ink lines.
    sb1: float/uint8 RGB at 1x. Returns float32 RGB at xS."""
    sb1 = sb1.astype(np.float32)
    h, w = sb1.shape[:2]
    W, H = w * S, h * S
    L = cv2.cvtColor(np.clip(sb1, 0, 255).astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    ev = cv2.GaussianBlur(np.abs(L - cv2.blur(L, (1, 7))), (0, 0), 4)
    eh = cv2.GaussianBlur(np.abs(L - cv2.blur(L, (7, 1))), (0, 0), 4)
    hatch = np.clip((ev - 3.0) / 2.5, 0, 1) * np.clip((ev / (eh + 1.0) - 1.15) / 0.3, 0, 1)
    hatch = cv2.GaussianBlur(hatch, (0, 0), 2)
    k = np.ones((7, 5), np.uint8)
    paper = cv2.GaussianBlur(cv2.dilate(sb1, k), (0, 0), 2.5)
    ink = cv2.GaussianBlur(cv2.erode(sb1, k), (0, 0), 2.5)
    up = lambda a, i=cv2.INTER_LINEAR: cv2.resize(a, (W, H), interpolation=i)
    soft = up(sb1)
    Lc = up(L, cv2.INTER_CUBIC)
    P, I = up(paper), up(ink)
    Pl = P @ np.array([0.299, 0.587, 0.114], np.float32); Il = I @ np.array([0.299, 0.587, 0.114], np.float32)
    Lc = cv2.GaussianBlur(Lc, (0, 0), sigmaX=1.6 * S, sigmaY=0.01)      # lines run along the rows: straighten their edges
    n = (Pl - Lc) / np.maximum(Pl - Il, 6.0)
    n0 = np.clip((Pl - up(L)) / np.maximum(Pl - Il, 6.0), 0, 1)          # the blurred profile the plain upscale has
    wd = 0.13
    m = np.clip((n - (0.48 - wd)) / (2 * wd), 0, 1); m = m * m * (3 - 2 * m)
    m = cv2.GaussianBlur(m, (0, 0), 0.5)
    sharp = soft + ((m - n0) * 0.9)[..., None] * (I - P)                 # paper texture stays, only the line profile changes
    hw = (up(hatch) * strength)[..., None]
    rng = np.random.default_rng(5)
    g = cv2.GaussianBlur(rng.normal(0, 1, (H, W)).astype(np.float32), (0, 0), 0.8) * 5.0   # a little paper tooth, so it is not vector-flat
    sharp = sharp + g[..., None]
    out = soft * (1 - hw) + sharp * hw
    return (out, hatch) if want_mask else out

if __name__ == "__main__":
    src = cv2.cvtColor(cv2.imread(sys.argv[1]), cv2.COLOR_BGR2RGB)
    x, y = int(sys.argv[2]), int(sys.argv[3])
    c = src[y:y + 150, x:x + 220]
    a = cv2.resize(c, None, fx=4, fy=4, interpolation=cv2.INTER_LINEAR)
    b = np.clip(crisp_sea(c, 4), 0, 255).astype(np.uint8)
    cv2.imwrite("crisp_cmp.png", cv2.cvtColor(np.vstack([a, b]), cv2.COLOR_RGB2BGR))
