"""Scores conventions for Nikon's distortion block against the camera's own JPEG (LNS-20 research).

    python3 score.py FILE.NEF     needs numpy, opencv, pillow and rawpy; "outside" after it takes the scale out of the polynomial

Points matched between the uncorrected raw and the JPEG give where each JPEG point was recorded; a
convention's residual is what a free similarity (scale, shift, turn) leaves of its prediction."""
import itertools
import os
import sys

import cv2
import numpy as np
import rawpy

import nikon

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lns-02"))
import measure  # noqa: E402

path = sys.argv[1]
c = nikon.corrections(open(path, "rb").read())
jpeg, _ = measure.largest_jpeg(path)
with rawpy.imread(path) as raw:
    s = raw.sizes; print("raw", s, "jpeg", jpeg.shape)
    rgb = raw.postprocess(half_size=False, user_flip=0, use_camera_wb=True)
render = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
qa, qb, ha, hb, sa, sb = measure.matches(jpeg, render, 5400)
# pixels of the raw frame, from its centre; the JPEG's from its own
H, W = render.shape
P = qb * np.hypot(W, H) / 2
Q = qa * np.hypot(*jpeg.shape) / 2 * (c.get("crop", [0, 0, W, H])[2] / jpeg.shape[1])
crop = c.get("crop", [0, 0, W, H]); half = np.hypot(crop[2], crop[3]) / 2; full = np.hypot(W, H) / 2
print("matches", len(P), "half-diagonals", half, full, "mm unit 21.6")
c4, c3, c2 = c["distortion"]; s_ = c["scale"]; shift = np.array(c.get("centre", [0, 0]))
poly = lambda x: 1 + c4 * x**4 + c3 * x**3 + c2 * x**2
INSIDE = "outside" not in sys.argv
def recorded(points, unit, direction, scale, centre):
    d = points - centre; r = np.linalg.norm(d, axis=1) / unit
    k = {"none": 1, "1/(1+s)": 1 / (1 + s_), "1+s": 1 + s_}[scale]
    x = r * k if INSIDE else r
    if direction == "recorded = corrected x P": f = k * poly(x)
    elif direction == "none": f = np.ones_like(r)
    else:
        y = x.copy()
        for _ in range(50): y = x / poly(y)
        f = k * y / np.maximum(x, 1e-12)
    return centre + d * f[:, None]
# robust inliers from a free radial fit
fit = measure.fit_radial(qa, qb, hb); keep = fit[1]; print("free fit: %d inliers, rms %.2f px" % (keep.sum(), fit[2]))
P, Q = P[keep], Q[keep]; rows = []
for (un, unit), direction, scale, (cn, centre) in itertools.product((("crop", half), ("frame", full)), ("none", "recorded = corrected x P", "corrected = recorded x P"), ("none", "1/(1+s)", "1+s"), (("shifted", shift), ("+0", 0 * shift), ("mirrored", -shift))):
    M = recorded(Q, unit, direction, scale, centre)
    raw_rms = np.sqrt(np.mean(np.sum((M - P)**2, 1)))
    A = np.stack([M[:, 0] + 1j * M[:, 1], np.ones(len(M))], 1); z = P[:, 0] + 1j * P[:, 1]
    sol, *_ = np.linalg.lstsq(A, z, rcond=None); res = np.abs(A @ sol - z)
    rows.append((np.sqrt(np.mean(res**2)), raw_rms, abs(sol[0]), sol[1], direction, un, scale, cn))
for r in sorted(rows, key=lambda r: r[1])[:16]: print("free %.3f px | as is %.3f px | zoom left %.5f shift %.2f%+.2fi | %s, %s, scale %s, centre %s" % (r[0], r[1], r[2], r[3].real, r[3].imag, *r[4:]))
print("best by shape:"); 
for r in sorted(rows)[:4]: print("  %.3f | %.3f | zoom %.5f | %s" % (r[0], r[1], r[2], r[4:]))
none = [r for r in rows if r[4] == "none"][0]; print("uncorrected: free %.3f, as is %.3f, zoom %.5f" % none[:3])
