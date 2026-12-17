#!/usr/bin/env python3
"""Compares groupings of the photos with the albums of the user.
Run: python3 tools/grouping-eval.py <file of KL_DUMP>. Needs numpy and scipy."""
import json, sys, itertools
import numpy as np
from scipy.cluster.hierarchy import linkage, fcluster
from scipy.spatial.distance import squareform

d = json.load(open(sys.argv[1]))
P = d["photos"]; n = len(P)
names = [p["name"] for p in P]
idx = {nm: i for i, nm in enumerate(names)}
prints = np.array(d["prints"])

truth = np.full(n, -1)
for k, a in enumerate(d["truth"]["albums"]):
    for p in a["photos"]:
        if p in idx: truth[idx[p]] = k
nxt = truth.max() + 1
for i in range(n):
    if truth[i] < 0: truth[i] = nxt; nxt += 1

W = np.array([max(p["w"], p["h"]) for p in P]); H = np.array([min(p["w"], p["h"]) for p in P])
chroma = np.array([p["chroma"] for p in P]); tone = np.array([p["tone"] for p in P])
corner = np.array([p["corner"] for p in P])
ctype = np.where(corner < 1.0, 0, np.where((corner > 1.5) & (corner < 3.5), 1, -1))
order = np.array([p.get("order", -1) for p in P], float)
created = np.array([p.get("created", np.nan) for p in P], float)

def parts(paper_w=0.5, big=1.5, corner_w=0.5, bw_w=3, cast_w=0.5, print_w=1.0):
    m = np.maximum(abs(W[:, None] - W[None]), abs(H[:, None] - H[None]))
    paper = np.maximum(0, m - 0.6) * paper_w + np.where(m > 3, big, 0)
    cc = (ctype[:, None] >= 0) & (ctype[None] >= 0) & (ctype[:, None] != ctype[None])
    paper = paper + np.where(cc, corner_w, 0)
    c = np.minimum(chroma, 0.15)
    bw = abs(c[:, None] - c[None]) * bw_w
    cast = abs(tone[:, None, :] - tone[None, :, :]).sum(-1) * cast_w
    return print_w * prints + paper + bw + cast

def cluster(D, t):
    D = D.copy(); np.fill_diagonal(D, 0); D = np.maximum(D, 0)
    D = (D + D.T) / 2
    Z = linkage(squareform(D, checks=False), "average")
    return fcluster(Z, t, criterion="distance")

def score(lab):
    same_t = truth[:, None] == truth[None]; same_p = lab[:, None] == lab[None]
    iu = np.triu_indices(n, 1)
    st, sp = same_t[iu], same_p[iu]
    tp = (st & sp).sum(); prec = tp / max(sp.sum(), 1); rec = tp / max(st.sum(), 1)
    # Work of the user: moves of photos out of the majority, and merges of split albums.
    moves = 0; owner = {}
    for c in np.unique(lab):
        mem = np.where(lab == c)[0]
        vals, cnt = np.unique(truth[mem], return_counts=True)
        maj = vals[cnt.argmax()]
        moves += len(mem) - cnt.max()
        owner.setdefault(maj, []).append(c)
    merges = sum(len(v) - 1 for v in owner.values())
    groups = sum(1 for c in np.unique(lab) if (lab == c).sum() > 1)
    return dict(P=round(float(prec), 3), R=round(float(rec), 3), F=round(float(2 * prec * rec / max(prec + rec, 1e-9)), 3),
                work=int(moves + merges), moves=int(moves), merges=int(merges), groups=groups)

def report(label, D, ts):
    best = None
    for t in ts:
        s = score(cluster(D, t))
        if best is None or s["work"] < best[1]["work"]: best = (t, s)
    print(f"{label:40s} t={best[0]:.2f} {best[1]}")
    return best

def bonus(x, a, s):
    """A smaller distance for photos that are near in the scan order or in the time of the scan."""
    if a == 0: return 0
    g = abs(x[:, None] - x[None])
    g = np.where(np.isnan(g), np.inf, g)
    return a * np.exp(-g / s)

if __name__ == "__main__":
    ts = np.arange(0.4, 1.6, 0.05)
    tl = truth
    print("truth albums >1:", sum(1 for c in np.unique(tl) if (tl == c).sum() > 1), "photos", n)
    print("baseline t=0.9:", score(cluster(parts(), 0.9)))
    report("baseline", parts(), ts)
    have_order = (order >= 0).sum(); have_time = np.isfinite(created).sum()
    print("photos with scan order:", int(have_order), "with time:", int(have_time))
    if have_time:
        dt = np.diff(np.sort(created[np.isfinite(created)]))
        print("time gaps s: median", float(np.median(dt)), "p90", float(np.percentile(dt, 90)))
    results = []
    for cast_w, bw_w, paper_w in itertools.product([0.25, 0.5, 1.0], [1.5, 3, 6], [0.25, 0.5, 1.0]):
        base = parts(paper_w=paper_w, bw_w=bw_w, cast_w=cast_w)
        for a, sc in [(0, 1)] + list(itertools.product([0.1, 0.2, 0.3, 0.45], [1, 2, 4, 8])):
            D = base - bonus(order, a, sc)
            for t in ts:
                results.append(((cast_w, bw_w, paper_w, "order", a, sc, round(t, 2)), score(cluster(D, t))))
        if have_time:
            for a, sc in itertools.product([0.1, 0.2, 0.3, 0.45], [30, 120, 600]):
                D = base - bonus(created, a, sc)
                for t in ts:
                    results.append(((cast_w, bw_w, paper_w, "time", a, sc, round(t, 2)), score(cluster(D, t))))
    results.sort(key=lambda r: (r[1]["work"], -r[1]["F"]))
    print("best 15 (cast, bw, paper, kind, bonus, scale, t):")
    for k, s in results[:15]: print(" ", k, s)
    noadj = [r for r in results if r[0][4] == 0]
    print("best without order or time:")
    for k, s in noadj[:5]: print(" ", k, s)
