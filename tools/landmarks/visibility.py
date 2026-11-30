"""Which landmarks can a driver actually see? Line of sight from the race routes.

    python3 -I tools/landmarks/visibility.py [max_dist_m]

For every famous building (wikidata / historic / church / tower / gate…) within max_dist of
a route, samples the routes every 10 m and casts a ray from the driver's eye (1.4 m) to a
few points of the landmark (centre at 60% of its height, and the top). The ray is blocked by
any other building footprint it crosses whose height is above the ray there (tile data:
data/map/tiles). Prints metres of route from which it is visible and the closest view."""
import gzip, json, math, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MAX_D = float(sys.argv[1]) if len(sys.argv) > 1 else 400.0
routes = json.loads((ROOT / "data/map/routes.json").read_text())["routes"]

# all buildings (dedup by id) from the baked tiles
B = {}
for f in (ROOT / "data/map/tiles").glob("*.json.gz"):
    for b in json.loads(gzip.open(f).read())["buildings"]:
        B[b["id"]] = b
print(f"{len(B)} buildings", file=sys.stderr)
CELL = 50.0
grid = {}
for bid, b in B.items():
    xs = [p[0] for p in b["pts"]]; zs = [p[1] for p in b["pts"]]
    b["bb"] = (min(xs), min(zs), max(xs), max(zs))
    b["h"] = float(b.get("height") or (float(b["levels"]) * 3.2 if b.get("levels") else 9.0))
    for gx in range(int(b["bb"][0] // CELL), int(b["bb"][2] // CELL) + 1):
        for gz in range(int(b["bb"][1] // CELL), int(b["bb"][3] // CELL) + 1):
            grid.setdefault((gx, gz), []).append(bid)


def seg_hits_poly(a, b, pts):
    """Parameter t (0..1) of the first crossing of segment a-b with polygon edges, or None."""
    best = None
    n = len(pts)
    for i in range(n):
        p, q = pts[i], pts[(i + 1) % n]
        d = (b[0] - a[0]) * (q[1] - p[1]) - (b[1] - a[1]) * (q[0] - p[0])
        if abs(d) < 1e-9:
            continue
        t = ((p[0] - a[0]) * (q[1] - p[1]) - (p[1] - a[1]) * (q[0] - p[0])) / d
        u = ((p[0] - a[0]) * (b[1] - a[1]) - (p[1] - a[1]) * (b[0] - a[0])) / d
        if 0 <= t <= 1 and 0 <= u <= 1:
            best = t if best is None else min(best, t)
    return best


def visible(eye, tgt, th, skip):
    """eye (x,z) at 1.4 m -> target (x,z) at height th; blocked by a taller building."""
    L = math.hypot(tgt[0] - eye[0], tgt[1] - eye[1])
    seen = set()
    steps = max(int(L / CELL) + 1, 1)
    for k in range(steps + 1):
        x = eye[0] + (tgt[0] - eye[0]) * k / steps
        z = eye[1] + (tgt[1] - eye[1]) * k / steps
        for dx in (-1, 0, 1):
            for dz in (-1, 0, 1):
                for bid in grid.get((int(x // CELL) + dx, int(z // CELL) + dz), []):
                    if bid in seen or bid in skip:
                        continue
                    seen.add(bid)
                    b = B[bid]
                    t = seg_hits_poly(eye, tgt, b["pts"])
                    if t is not None and t < 0.995:
                        ray_h = 1.4 + (th - 1.4) * t
                        if b["h"] > ray_h:
                            return False
    return True


CAND = Path(__file__).parent / "candidates.json"   # {building id: real height m} (curated)
FAMOUS = {int(k): float(v) for k, v in json.loads(CAND.read_text()).items()} if CAND.exists() else None
if FAMOUS:
    for bid, h in FAMOUS.items():
        if bid in B:
            B[bid]["h"] = h
samples = []
for rid, r in routes.items():
    acc, prev = 0.0, None
    for x, z in r["pts"]:
        if prev is not None:
            acc += math.hypot(x - prev[0], z - prev[1])
        if prev is None or acc >= 10.0:
            samples.append((rid, x, z)); acc = 0.0
        prev = (x, z)

out = []
for bid, b in B.items():
    if FAMOUS is not None and bid not in FAMOUS:
        continue
    if FAMOUS is None and not b.get("name"):
        continue
    cx = sum(p[0] for p in b["pts"]) / len(b["pts"]); cz = sum(p[1] for p in b["pts"]) / len(b["pts"])
    near = [(rid, x, z, math.hypot(x - cx, z - cz)) for rid, x, z in samples if math.hypot(x - cx, z - cz) < MAX_D]
    if not near:
        continue
    vis, best, by = 0, 1e9, {}
    # aim at the nearest footprint vertex too (a facade on the street is seen even if the centre is hidden)
    for rid, x, z, d in near:
        nv = min(b["pts"], key=lambda p: math.hypot(p[0] - x, p[1] - z))
        tg = [((cx, cz), b["h"] * 0.6), ((cx, cz), b["h"]), (tuple(nv), b["h"] * 0.5)]
        if any(visible((x, z), t, h, {bid}) for t, h in tg):
            vis += 10; best = min(best, d); by[rid] = by.get(rid, 0) + 10
    if vis:
        out.append((vis, best, b["h"], b.get("name") or "?", bid, sorted(by.items(), key=lambda kv: -kv[1])))
out.sort(key=lambda r: -r[0])
for vis, best, h, name, bid, by in out:
    print(f"{vis:5d} m visible  closest {best:4.0f} m  h={h:4.1f}  {name[:42]:42s} {bid}  {by[:3]}")
