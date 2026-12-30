"""Picture work: scan or photo, flatten, keep the whole page, whiten the paper, measure."""
import io, json, os, subprocess, sys, tempfile
from pathlib import Path
import cv2
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
FLATTENER = Path(os.environ.get("PURRDOC_MODELS", ROOT / "models")) / "flattener/manifest.json"


def measure(img):
    """Fraction of pure white, fraction of mid tones, sharpness (plain Laplacian at one fixed size)."""
    h, w = img.shape[:2]
    small = cv2.resize(img, (400, max(1, int(400 * h / w))), interpolation=cv2.INTER_AREA).max(2)
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    s = 2000 / max(g.shape)
    g = cv2.resize(g, None, fx=s, fy=s, interpolation=cv2.INTER_AREA if s < 1 else cv2.INTER_CUBIC)
    return dict(white=round(float((small > 245).mean()), 3), midtone=round(float(((small > 40) & (small < 215)).mean()), 3),
                sharpness=round(float(cv2.Laplacian(g, cv2.CV_64F).var())))


def clean(img):
    """Estimate bare paper color everywhere, divide it out, keep ink color. Returns picture and shadow depth 0-100."""
    h, w = img.shape[:2]
    s = min(1, 700 / max(h, w))
    sm = cv2.resize(img, None, fx=s, fy=s, interpolation=cv2.INTER_AREA)
    lum = sm.max(axis=2)
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (25, 25))
    guess = cv2.medianBlur(cv2.morphologyEx(lum, cv2.MORPH_CLOSE, k), 21).astype(np.float32)
    lab = cv2.cvtColor(sm, cv2.COLOR_BGR2LAB).astype(np.float32)
    chroma = np.hypot(lab[..., 1] - np.median(lab[..., 1]), lab[..., 2] - np.median(lab[..., 2]))
    paper = ((lum > 0.90 * guess) & (chroma < 14)).astype(np.float32)
    f, bg = sm.astype(np.float32), None
    for sig in (60, 25, 10, 5):
        wt = cv2.GaussianBlur(paper, (0, 0), sig)
        est = cv2.GaussianBlur(f * paper[..., None], (0, 0), sig) / np.maximum(wt, 1e-4)[..., None]
        a = np.clip((wt - 0.25) / 0.35, 0, 1)[..., None]
        bg = est if bg is None else bg * (1 - a) + est * a
    lo, hi = np.percentile(bg.max(axis=2), (5, 95))
    bg = cv2.resize(bg, (w, h), interpolation=cv2.INTER_CUBIC)
    out = np.empty_like(img)
    for y in range(0, h, 512):     # in strips, to keep memory low
        part = img[y:y + 512].astype(np.float32) / np.maximum(bg[y:y + 512], 20)
        out[y:y + 512] = (np.clip((part - 0.12) / 0.81, 0, 1) * 255).astype(np.uint8)
    return out, round(float(100 * (1 - lo / max(hi, 1))))


def _whole_page(img, record):
    """Render from Flattener's own map, continued to the photo's edge where it left paper out."""
    H, W = img.shape[:2]
    g = np.array(record["plan"]["grid"], np.float64)
    gh, gw = g.shape[:2]
    oh, ow = record["plan"]["output"]["height"], record["plan"]["output"]["width"]

    def extend(g, side):
        a = g if side in "tb" else g.transpose(1, 0, 2)
        if side in "br": a = a[::-1]
        step = (a[0] - a[5]) / 5
        x = np.arange(len(step))
        step = np.stack([np.polyval(np.polyfit(x, step[:, c], 1), x) for c in (0, 1)], 1)
        a = np.vstack([(a[0] + step)[None], a])
        if side in "br": a = a[::-1]
        return a if side in "tb" else a.transpose(1, 0, 2)

    for side in "tblr":
        for _ in range(20):
            e = extend(g, side)
            edge = {"t": e[0], "b": e[-1], "l": e[:, 0], "r": e[:, -1]}[side]
            if (np.abs(edge) <= 1).all(1).mean() < .08: break
            g = e

    def matrix(n_out, n_in):       # exact smooth (Catmull-Rom) interpolation
        t = np.linspace(0, n_in - 1, n_out)
        i = np.minimum(t.astype(int), n_in - 2)
        f, M, r = t - i, np.zeros((n_out, n_in)), np.arange(n_out)
        for k, w in ((-1, -.5*f + f**2 - .5*f**3), (0, 1 - 2.5*f**2 + 1.5*f**3), (1, .5*f + 2*f**2 - 1.5*f**3), (2, -.5*f**2 + .5*f**3)):
            np.add.at(M, (r, np.clip(i + k, 0, n_in - 1)), w)
        return M

    R = matrix(int(oh / (gh - 1) * (g.shape[0] - 1)), g.shape[0])
    C = matrix(int(ow / (gw - 1) * (g.shape[1] - 1)), g.shape[1])
    mx, my = ((R @ g[..., c] @ C.T).astype(np.float32) for c in (0, 1))
    return cv2.remap(img, (mx + 1) * (W - 1) / 2, (my + 1) * (H - 1) / 2, cv2.INTER_CUBIC,
                     borderMode=cv2.BORDER_CONSTANT, borderValue=(255, 255, 255))


def flatten(img):
    """Flat, upright page from a photo. Returns (picture or None, note)."""
    exe = Path(sys.executable).with_name("flattener-scan.exe")
    with tempfile.TemporaryDirectory(prefix="purrdoc_") as t:
        src, out = Path(t) / "in.png", Path(t) / "out.png"
        src.write_bytes(cv2.imencode(".png", img, [cv2.IMWRITE_PNG_COMPRESSION, 1])[1].tobytes())
        try:
            r = subprocess.run([str(exe), "-i", str(src), str(out), "--bundle", str(FLATTENER), "--record", "--pages", "1", "-y"],
                               capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=180,
                               stdin=subprocess.DEVNULL, env={**os.environ, "PYTHONUTF8": "1"},
                               creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except (OSError, subprocess.TimeoutExpired) as e:
            return None, f"could not flatten ({type(e).__name__})"
        rec = Path(t) / "out.json"
        record = json.loads(rec.read_text("utf-8")) if rec.exists() else {}
        if r.returncode or not out.exists() or record.get("status") != "success":
            return None, f"could not flatten ({record.get('status') or 'exit ' + str(r.returncode)})"
        if "page_region_larger" in [x["code"] for x in record["reasons"]]:
            return _whole_page(img, record), "flattened, kept to the photo's edge"
        return cv2.imdecode(np.frombuffer(out.read_bytes(), np.uint8), cv2.IMREAD_COLOR), "flattened"


def adjust(img, rotate=0, crop=None, bright=0, contrast=0):
    """The user's own changes, in the order the page window shows them: turn, crop, then brightness and contrast (-100 to 100)."""
    if rotate % 360: img = np.ascontiguousarray(np.rot90(img, -(rotate % 360) // 90))
    if crop:                                       # fractions of the turned page: left, top, right, bottom
        h, w = img.shape[:2]
        x0, y0, x1, y1 = (min(1, max(0, float(v))) for v in crop)
        if x1 - x0 < .02 or y1 - y0 < .02: raise ValueError("that crop is too small")
        img = img[round(y0 * h):round(y1 * h), round(x0 * w):round(x1 * w)].copy()
    if bright or contrast:
        k = 1 + contrast / 100 if contrast < 0 else 1 + contrast / 25
        img = cv2.LUT(img, np.clip((np.arange(256) - 128.) * k + 128 + bright * 1.28, 0, 255).astype(np.uint8))
    return img


def turned_width(w, h, degrees): return int(h * abs(np.sin(np.radians(degrees))) + w * abs(np.cos(np.radians(degrees))))


def unturn(w, h, degrees):
    """From the straightened picture back to the same page left as it was (w x h). Returns a function for boxes."""
    M = cv2.getRotationMatrix2D((w / 2, h / 2), degrees, 1)
    nw, nh = turned_width(w, h, degrees), int(h * abs(M[0, 0]) + w * abs(M[0, 1]))
    M[0, 2] += nw / 2 - w / 2
    M[1, 2] += nh / 2 - h / 2
    I = cv2.invertAffineTransform(M)

    def box(b):
        q = np.array([[b[0], b[1], 1], [b[2], b[1], 1], [b[2], b[3], 1], [b[0], b[3], 1]], float) @ I.T
        return [*q.min(0), *q.max(0)]
    return box


def turn(img, quarter, degrees):
    """Apply the reader's own turn, so its word boxes line up with our picture."""
    if quarter: img = np.ascontiguousarray(np.rot90(img, -quarter // 90))
    if abs(degrees) < .01: return img
    h, w = img.shape[:2]
    M = cv2.getRotationMatrix2D((w / 2, h / 2), degrees, 1)
    nw, nh = int(h * abs(M[0, 1]) + w * abs(M[0, 0])), int(h * abs(M[0, 0]) + w * abs(M[0, 1]))
    M[0, 2] += nw / 2 - w / 2
    M[1, 2] += nh / 2 - h / 2
    return cv2.warpAffine(img, M, (nw, nh), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_CONSTANT, borderValue=(255, 255, 255))


def jpeg(img, quality=85):
    return cv2.imencode(".jpg", img, [cv2.IMWRITE_JPEG_QUALITY, quality])[1].tobytes()
