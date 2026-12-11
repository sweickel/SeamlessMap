"""Minimal BLP2 writer: DXT1 (no alpha) with full mip chain."""
import struct, numpy as np
from PIL import Image

def _565(c):  # c: (...,3) float 0..255 -> uint16
    r = np.clip(np.round(c[..., 0] * 31 / 255), 0, 31).astype(np.uint16)
    g = np.clip(np.round(c[..., 1] * 63 / 255), 0, 63).astype(np.uint16)
    b = np.clip(np.round(c[..., 2] * 31 / 255), 0, 31).astype(np.uint16)
    return (r << 11) | (g << 5) | b

def _un565(v):
    v = v.astype(np.float32)
    r = np.floor(v / 2048); g = np.floor((v % 2048) / 32); b = v % 32
    return np.stack([r * 255 / 31, g * 255 / 63, b * 255 / 31], -1)

def dxt1(img):
    """img: HxWx3 uint8 (H, W multiples of 4, or <4 padded) -> bytes"""
    h, w = img.shape[:2]
    ph, pw = max(4, -(-h // 4) * 4), max(4, -(-w // 4) * 4)
    if (ph, pw) != (h, w):
        img = np.pad(img, ((0, ph - h), (0, pw - w), (0, 0)), mode="edge")
    bl = img.reshape(ph // 4, 4, pw // 4, 4, 3).transpose(0, 2, 1, 3, 4).reshape(-1, 16, 3).astype(np.float32)
    mean = bl.mean(1, keepdims=True); d = bl - mean
    # principal axis (power iteration on covariance)
    cov = np.einsum("nki,nkj->nij", d, d)
    ax = np.ones((len(bl), 3), np.float32)
    for _ in range(6):
        ax = np.einsum("nij,nj->ni", cov, ax); ax /= np.linalg.norm(ax, axis=1, keepdims=True) + 1e-8
    t = np.einsum("nki,ni->nk", d, ax)
    lo = mean[:, 0] + ax * t.min(1, keepdims=True); hi = mean[:, 0] + ax * t.max(1, keepdims=True)
    c0, c1 = _565(hi), _565(lo)
    swap = c0 < c1
    c0, c1 = np.where(swap, c1, c0), np.where(swap, c0, c1)
    e0, e1 = _un565(c0), _un565(c1)
    pal = np.stack([e0, e1, (2 * e0 + e1) / 3, (e0 + 2 * e1) / 3], 1)  # n,4,3
    idx = np.argmin(((bl[:, :, None, :] - pal[:, None, :, :]) ** 2).sum(-1), axis=2).astype(np.uint32)
    idx[c0 == c1] = 0
    bits = (idx << (2 * np.arange(16, dtype=np.uint32))).sum(1, dtype=np.uint64).astype(np.uint32)
    out = np.zeros(len(bl), dtype=[("c0", "<u2"), ("c1", "<u2"), ("i", "<u4")])
    out["c0"], out["c1"], out["i"] = c0, c1, bits
    return out.tobytes()

def write_blp(path, img):
    """img: PIL RGB, power-of-two size"""
    w, h = img.size
    mips, lvl = [], img
    while True:
        mips.append(dxt1(np.asarray(lvl.convert("RGB"))))
        if lvl.size == (1, 1): break
        lvl = lvl.resize((max(1, lvl.size[0] // 2), max(1, lvl.size[1] // 2)), Image.LANCZOS)
        if len(mips) == 16: break
    header_size = 4 + 4 + 4 + 4 + 4 + 16 * 4 + 16 * 4 + 256 * 4
    offs, sizes, pos = [], [], header_size
    for m in mips: offs.append(pos); sizes.append(len(m)); pos += len(m)
    offs += [0] * (16 - len(offs)); sizes += [0] * (16 - len(sizes))
    with open(path, "wb") as f:
        f.write(b"BLP2" + struct.pack("<I", 1) + struct.pack("<BBBB", 2, 0, 0, 1) + struct.pack("<II", w, h))
        f.write(struct.pack("<16I", *offs) + struct.pack("<16I", *sizes) + b"\0" * 1024)
        for m in mips: f.write(m)

if __name__ == "__main__":
    import sys
    im = Image.open(sys.argv[1]).convert("RGB").crop((0, 0, 512, 512))
    write_blp("test.blp", im)
    back = Image.open("test.blp").convert("RGB")
    a, b = np.asarray(im).astype(int), np.asarray(back).astype(int)
    print("size", back.size, "mean abs err", np.abs(a - b).mean(), "psnr", 10 * np.log10(255**2 / ((a - b) ** 2).mean()))
