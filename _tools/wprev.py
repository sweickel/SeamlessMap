# Preview of the one-world-map view: world background with both continent bakes set in through their masks.
import sys; sys.path.insert(0, "./pycv")
import numpy as np, cv2
from PIL import Image
Image.MAX_IMAGE_PIXELS = None
RECT = {1414: (-0.1832, 0.6328, 0.0701, 0.8860), 1415: (0.3712, 1.1573, 0.0832, 0.8693)}   # minX maxX minY maxY on the world map (measured from a screenshot)
def preview(Z=2, bg="bake_947.png"):
    W, H = 1002 * Z, 668 * Z
    out = np.asarray(Image.open(bg).convert("RGB").resize((W, H), Image.LANCZOS)).astype(np.float32)
    for c, (a, b, t, u) in RECT.items():
        x0, x1, y0, y1 = int(round(a * W)), int(round(b * W)), int(round(t * H)), int(round(u * H))
        im = np.asarray(Image.open(f"bake_{c}.png").convert("RGB").resize((x1 - x0, y1 - y0), Image.LANCZOS)).astype(np.float32)
        m = np.asarray(Image.open(f"world_{c}.tga").convert("L").resize((x1 - x0, y1 - y0), Image.BILINEAR)).astype(np.float32)[..., None] / 255
        sx0, sy0, sx1, sy1 = max(0, x0), max(0, y0), min(W, x1), min(H, y1)
        sl = (slice(sy0 - y0, sy1 - y0), slice(sx0 - x0, sx1 - x0))
        out[sy0:sy1, sx0:sx1] = out[sy0:sy1, sx0:sx1] * (1 - m[sl]) + im[sl] * m[sl]
    return np.clip(out, 0, 255).astype(np.uint8)
if __name__ == "__main__":
    o = preview()
    Image.fromarray(o).save("wprev_full.png")
    Image.fromarray(o).resize((1400, 933), Image.LANCZOS).save("wprev.jpg", quality=90)
