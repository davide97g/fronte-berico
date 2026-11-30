"""Shared helpers for the Vicenza Underground map tools: load the corridor OSM dump,
project to local metres, build a road graph and route through waypoints.

Frame: equirectangular around ORIGIN (same convention as ciamioncino):
x = east metres, z = -north metres (north is -Z in Godot).
"""
import gzip
import heapq
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "data" / "raw" / "centro-osm.json.gz"
ORIGIN = (45.54715, 11.54640)
KX = 111320.0 * math.cos(math.radians(ORIGIN[0]))
KY = 110540.0

# Cost multiplier per highway class: the router prefers the big roads a race would use.
ROUTE_COST = {
    "motorway": 3.0, "trunk": 1.0, "primary": 1.0, "secondary": 1.0, "tertiary": 1.3,
    "primary_link": 1.2, "secondary_link": 1.2, "tertiary_link": 1.4, "trunk_link": 1.4,
    "unclassified": 1.8, "residential": 2.2, "living_street": 3.0, "service": 4.0,
    "pedestrian": 1.6, "road": 2.0,
}


def proj(lat: float, lon: float) -> tuple[float, float]:
    return ((lon - ORIGIN[1]) * KX, -(lat - ORIGIN[0]) * KY)


def unproj(x: float, z: float) -> tuple[float, float]:
    return (ORIGIN[0] - z / KY, ORIGIN[1] + x / KX)


def load():
    d = json.load(gzip.open(RAW))
    nodes, ways, rels, tagged_nodes = {}, [], [], []
    for e in d["elements"]:
        if e["type"] == "node":
            nodes[e["id"]] = (e["lat"], e["lon"])
            if e.get("tags"):
                tagged_nodes.append(e)
        elif e["type"] == "way":
            ways.append(e)
        else:
            rels.append(e)
    return nodes, ways, rels, tagged_nodes


MAJOR = {"trunk", "primary", "secondary", "tertiary", "primary_link", "secondary_link", "pedestrian"}


def road_graph(nodes, ways, allow_pedestrian=True):
    g: dict[int, list] = {}
    g_major: set = set()
    for w in ways:
        t = w.get("tags", {})
        hw = t.get("highway")
        if hw not in ROUTE_COST or (hw == "pedestrian" and not allow_pedestrian):
            continue
        k = ROUTE_COST[hw]
        ow = t.get("oneway") == "yes" and hw != "pedestrian"
        ns = [n for n in w["nodes"] if n in nodes]
        if hw in MAJOR:
            g_major.update(ns)
        for a, b in zip(ns, ns[1:]):
            pa, pb = proj(*nodes[a]), proj(*nodes[b])
            dist = math.dist(pa, pb)
            g.setdefault(a, []).append((b, dist * k, w["id"]))
            if not ow:
                g.setdefault(b, []).append((a, dist * k, w["id"]))
    road_graph.major = g_major
    return g


def nearest(nodes, g, lat, lon, major_only=True):
    """Nearest graph node, on a major road unless major_only is False."""
    p = proj(lat, lon)
    pool = [n for n in g.keys() if n in getattr(road_graph, "major", ())] if major_only else []
    pool = pool or [n for n in g.keys() if g[n] and not all(c > d * 3.9 for _, c, _ in g[n] for d in [1])]
    pool = pool or list(g.keys())
    return min(pool, key=lambda n: math.dist(proj(*nodes[n]), p))


def dijkstra(g, a, b):
    dist = {a: 0.0}
    prev = {}
    pq = [(0.0, a)]
    while pq:
        d, u = heapq.heappop(pq)
        if u == b:
            break
        if d > dist.get(u, 1e18):
            continue
        for v, c, _ in g.get(u, []):
            nd = d + c
            if nd < dist.get(v, 1e18):
                dist[v] = nd
                prev[v] = u
                heapq.heappush(pq, (nd, v))
    if b not in dist:
        raise RuntimeError(f"no path {a} -> {b}")
    path = [b]
    while path[-1] != a:
        path.append(prev[path[-1]])
    return path[::-1]


def route(nodes, g, waypoints, major_only=True):
    ids = [nearest(nodes, g, *w, major_only=major_only) for w in waypoints]
    out = []
    for a, b in zip(ids, ids[1:]):
        seg = dijkstra(g, a, b)
        out += seg if not out else seg[1:]
    # Drop out-and-back spurs (a waypoint snapped onto a side branch).
    changed = True
    while changed:
        changed = False
        for i in range(1, len(out) - 1):
            if out[i - 1] == out[i + 1]:
                del out[i:i + 2]
                changed = True
                break
    return out


def polyline_length(pts):
    return sum(math.dist(a, b) for a, b in zip(pts, pts[1:]))
