"""Bake the curated landmarks (spec.json) into data/map/landmarks.json for the game.

    python3 -I tools/landmarks/extract.py

Per landmark: footprint (from the baked tiles by OSM id, or the spec's pts / rect), centroid,
oriented bounding box (centre, size along/across, angle), and the 'face' / 'back' directions
(unit vectors from the centre toward the nearest race-route point or a named square)."""
import glob, gzip, json, math, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/map"))
import osmlib  # noqa: E402

spec = json.loads((Path(__file__).parent / "spec.json").read_text())
want = {i for l in spec["landmarks"] for i in l.get("ids", [])}
B = {}
for f in glob.glob(str(ROOT / "data/map/tiles/*.json.gz")):
    for b in json.loads(gzip.open(f).read())["buildings"]:
        if b["id"] in want:
            B[b["id"]] = b
nodes, ways, _, _ = osmlib.load()
way_by_id = {w["id"]: w for w in ways}
routes = json.loads((ROOT / "data/map/routes.json").read_text())["routes"]
route_pts = [p for r in routes.values() for p in r["pts"]]


def centroid(pts):
    a = cx = cz = 0.0
    for i in range(len(pts)):
        x0, z0 = pts[i - 1]; x1, z1 = pts[i]
        c = x0 * z1 - x1 * z0
        a += c; cx += (x0 + x1) * c; cz += (z0 + z1) * c
    if abs(a) < 1e-6:
        return [sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)]
    return [cx / (3 * a), cz / (3 * a)]


def obb(pts):
    best = None
    for i in range(len(pts)):
        a, b = pts[i - 1], pts[i]
        ang = math.atan2(b[1] - a[1], b[0] - a[0])
        c, s = math.cos(ang), math.sin(ang)
        us = [p[0] * c + p[1] * s for p in pts]; vs = [-p[0] * s + p[1] * c for p in pts]
        area = (max(us) - min(us)) * (max(vs) - min(vs))
        if best is None or area < best[0]:
            mu, mv = (max(us) + min(us)) / 2, (max(vs) + min(vs)) / 2
            centre = [mu * c - mv * s, mu * s + mv * c]
            L, W = max(us) - min(us), max(vs) - min(vs)
            if W > L:   # keep 'along' = the long side
                L, W, ang = W, L, ang + math.pi / 2
            best = (area, centre, L, W, ang)
    return {"c": [round(best[1][0], 2), round(best[1][1], 2)], "len": round(best[2], 2), "wid": round(best[3], 2), "ang": round(best[4], 4)}


def way_poly(wid):
    w = way_by_id[wid]
    return [list(osmlib.proj(*nodes[n])) for n in w["nodes"] if n in nodes]


squares = {k: way_poly(v) for k, v in spec["squares"].items()}


def toward(c, what):
    if what == "road":
        p = min(route_pts, key=lambda q: (q[0] - c[0]) ** 2 + (q[1] - c[1]) ** 2)
    elif what.startswith("square:"):
        p = centroid(squares[what[7:]])
    elif what.startswith("lm:"):   # toward another landmark's footprint centre
        o = next(l for l in spec["landmarks"] if l["key"] == what[3:])
        p = centroid(B[o["ids"][0]]["pts"])
    else:
        return None
    d = math.hypot(p[0] - c[0], p[1] - c[1]) or 1.0
    return [round((p[0] - c[0]) / d, 4), round((p[1] - c[1]) / d, 4)]


out = []
skip = []
for l in spec["landmarks"]:
    e = {"key": l["key"], "name": l["name"], "kind": l["kind"], "p": l.get("p", {})}
    if "ids" in l:
        missing = [i for i in l["ids"] if i not in B]
        if missing:
            print("missing in tiles:", l["key"], missing, file=sys.stderr)
        pts = B[l["ids"][0]]["pts"]
        skip += [i for i in l["ids"] if i in B]
    elif "pts" in l:
        pts = l["pts"]
    elif "rect" in l:
        r = l["rect"]; a = math.radians(r["deg"]); c, s = math.cos(a), math.sin(a)
        hx, hz = r["size"][0] / 2, r["size"][1] / 2
        pts = [[r["c"][0] + u * c - v * s, r["c"][1] + u * s + v * c] for u, v in ((-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz))]
    elif l["kind"] == "columns":
        sq = squares[l["square"]]
        # the two columns stand at the east end of the square: its point farthest along its own long axis to the east
        o = obb(sq)
        ax = [math.cos(o["ang"]), math.sin(o["ang"])]
        if ax[0] < 0:
            ax = [-ax[0], -ax[1]]
        end = [o["c"][0] + ax[0] * (o["len"] / 2 - 9), o["c"][1] + ax[1] * (o["len"] / 2 - 9)]
        e["c"] = [round(end[0], 2), round(end[1], 2)]
        e["axis"] = [round(ax[0], 4), round(ax[1], 4)]
        e["across"] = round(o["wid"], 2)
        out.append(e)
        continue
    e["pts"] = [[round(x, 2), round(z, 2)] for x, z in pts]
    e["centroid"] = [round(v, 2) for v in centroid(pts)]
    e["obb"] = obb(pts)
    for k in ("face", "back"):
        if k in l:
            e[k] = toward(e["obb"]["c"], l[k])
    out.append(e)
(ROOT / "data/map/landmarks.json").write_text(json.dumps({"landmarks": out, "skip": skip}, indent=1))
print(f"{len(out)} landmarks, {len(skip)} OSM buildings replaced -> data/map/landmarks.json")
