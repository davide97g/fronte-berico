"""List landmark / POI candidates near the race routes from the OSM corridor dump.

    python3 -I tools/landmarks/scan.py [max_dist_m]

Prints: distance to the nearest route, footprint size, height hints, name and key tags,
ranked by a crude "visible from the road" score (big + tall + close + famous)."""
import json, math, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "map"))
import osmlib  # noqa: E402

MAX_D = float(sys.argv[1]) if len(sys.argv) > 1 else 350.0
nodes, ways, rels, tnodes = osmlib.load()
way_by_id = {w["id"]: w for w in ways}
routes = json.loads((Path(__file__).resolve().parents[2] / "data/map/routes.json").read_text())["routes"]
CELL = 100.0
grid = {}
for rid, r in routes.items():
    for x, z in r["pts"]:
        grid.setdefault((int(x // CELL), int(z // CELL)), []).append((x, z, rid))


def near(x, z):
    best, rid = 1e9, ""
    cx, cz = int(x // CELL), int(z // CELL)
    rr = int(MAX_D // CELL) + 1
    for dx in range(-rr, rr + 1):
        for dz in range(-rr, rr + 1):
            for px, pz, r in grid.get((cx + dx, cz + dz), []):
                d = math.hypot(px - x, pz - z)
                if d < best:
                    best, rid = d, r
    return best, rid


KEYS = ("historic", "tourism", "amenity", "building", "man_made", "wikidata", "wikipedia", "height", "building:levels", "heritage", "denomination", "religion")
out = []
items = [(w["id"], w.get("tags", {}), w["nodes"]) for w in ways]
for r in rels:   # multipolygon buildings: outer rings
    ring = []
    for m in r.get("members", []):
        if m["type"] == "way" and m.get("role") in ("outer", "") and m["ref"] in way_by_id:
            ring += way_by_id[m["ref"]]["nodes"]
    if ring:
        items.append(("r%d" % r["id"], r.get("tags", {}), ring))
for wid, t, wnodes in items:
    if "building" not in t and "building:part" not in t and t.get("man_made") not in ("tower", "campanile") and "historic" not in t:
        continue
    famous = any(k in t for k in ("wikidata", "wikipedia", "heritage", "historic")) or t.get("tourism") in ("attraction", "museum") \
        or t.get("amenity") == "place_of_worship" or t.get("building") in ("church", "cathedral", "chapel", "castle", "tower", "basilica", "train_station", "palace") \
        or t.get("man_made") in ("tower", "campanile")
    if not famous and "name" not in t:
        continue
    pts = [osmlib.proj(*nodes[n]) for n in wnodes if n in nodes]
    if len(pts) < 3:
        continue
    cx = sum(p[0] for p in pts) / len(pts)
    cz = sum(p[1] for p in pts) / len(pts)
    area = abs(sum(pts[i][0] * pts[i - 1][1] - pts[i - 1][0] * pts[i][1] for i in range(len(pts)))) / 2
    d, rid = near(cx, cz)
    if d > MAX_D:
        continue
    h = t.get("height") or (str(float(t["building:levels"]) * 3.2) if t.get("building:levels", "").replace(".", "").isdigit() else "")
    score = (2 if famous else 0) + (1 if "wikidata" in t else 0) + min(area / 800, 3) - d / 150
    out.append((score, d, rid, area, h, t.get("name", "?"), {k: t[k] for k in KEYS if k in t}, wid, (round(cx), round(cz))))
for e in tnodes:   # point POIs (historic / tourism / worship) without a mapped footprint
    t = e["tags"]
    if not any(k in t for k in ("historic", "tourism")) and t.get("amenity") != "place_of_worship":
        continue
    x, z = osmlib.proj(e["lat"], e["lon"])
    d, rid = near(x, z)
    if d <= MAX_D:
        out.append(((1 if "wikidata" in t else 0) + 0.5 - d / 150, d, rid, 0, "", t.get("name", "?"), {k: t[k] for k in KEYS if k in t}, "n%d" % e["id"], (round(x), round(z))))
out.sort(key=lambda r: -r[0])
for s, d, rid, a, h, name, tags, wid, c in out:
    print(f"{s:5.1f} {d:4.0f}m {rid:20s} {a:7.0f}m2 h={h:5s} {name[:44]:44s} way {wid} at {c} {tags}")
