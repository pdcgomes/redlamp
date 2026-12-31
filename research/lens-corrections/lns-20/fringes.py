"""Nikon's fringe block against the raw's own colour planes (LNS-20 research): where red and blue sit
relative to green, by patches, against each sign.   python3 fringes.py FILE.NEF"""
import sys
import numpy as np, rawpy, cv2, nikon
path = sys.argv[1]; c = nikon.corrections(open(path, "rb").read())
with rawpy.imread(path) as raw:
    m = raw.raw_image_visible.astype(np.float32); col = raw.raw_colors_visible
    black = float(np.mean(raw.black_level_per_channel))
    print("black", black)
def plane(i):
    y, x = np.argwhere(col[:2, :2] == i)[0]; return m[y::2, x::2], (x, y)
R, rp = plane(0); G1, g1 = plane(1); B, bp = plane(2); G2, g2 = plane(3)
H, W = m.shape; half = np.hypot(W, H) / 2; ctr = np.array([W / 2, H / 2]) + c["centre"]; n = 128
def measure(A, ap, k3, k2, k0):
    out = []
    for y in range(8, R.shape[0] - n - 8, 48):
        for x in range(8, R.shape[1] - n - 8, 48):
            s = slice(y, y + n), slice(x, x + n); a = np.log(np.maximum(A[s] - black + 60, 1)); 
            total = 0; ok = True; parts = []
            for g, gp in ((G1, g1), (G2, g2)):
                b = np.log(np.maximum(g[s] - black + 60, 1))
                hp = lambda q: q - cv2.GaussianBlur(q, (0, 0), 4)
                ha, hb = hp(np.nan_to_num(a, neginf=0)), hp(b)
                if hb.std() < 0.03: ok = False; break
                cc = (ha * hb).mean() / (ha.std() * hb.std() + 1e-9)
                if cc < 0.45: ok = False; break
                (dx, dy), q = cv2.phaseCorrelate(hb.astype(np.float64), ha.astype(np.float64), cv2.createHanningWindow((n, n), cv2.CV_64F))
                parts.append(np.array([dx * 2 + ap[0] - gp[0], dy * 2 + ap[1] - gp[1]]))
            if not ok: continue
            d = np.mean(parts, 0); p = np.array([2 * x + n, 2 * y + n]) - ctr; r = np.hypot(*p)
            if r > 200 and np.hypot(*d) < 12: out.append((r / half, d @ p / r, (k3 * (r/half)**3 + k2 * (r/half)**2 + k0) * r))
    return np.array(out)
for name, A, ap in (("red", R, rp), ("blue", B, bp)):
    o = measure(A, ap, *c[name]); print(name, c[name], len(o), "patches; slope of measured on predicted:", end=" ")
    if len(o) < 5: print("too few"); continue
    keep = np.abs(o[:, 1] - np.median(o[:, 1])) < 8
    for _ in range(5):
        k = (o[keep, 1] @ o[keep, 2]) / (o[keep, 2] @ o[keep, 2]); keep = np.abs(o[:, 1] - k * o[:, 2]) < 0.8
    print("%.3f (%d kept)" % (k, keep.sum()))
    for a, b in ((0, .25), (.25, .4), (.4, .55), (.55, .7), (.7, .85), (.85, 1)):
        q = o[(o[:, 0] >= a) & (o[:, 0] < b)]
        if len(q): print("   r %.2f-%.2f  n %3d  measured %+.2f px  predicted %+.2f px" % (a, b, len(q), np.median(q[:, 1]), np.median(q[:, 2])))
