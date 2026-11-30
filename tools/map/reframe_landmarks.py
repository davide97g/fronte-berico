"""Re-frame Vicenza Underground's curated landmarks (VU map frame, origin 45.525/11.475) into
Fronte Berico's frame (origin = Piazza dei Signori), keeping those near the play area.

    python3 -I tools/map/reframe_landmarks.py ../vicenza-underground/data/map/landmarks.json
"""
import json, math, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC_O = (45.525, 11.475)
DST_O = (45.54715, 11.54640)   # Piazza dei Signori, between Basilica and Capitaniato
KEEP = 900.0                   # m from the new origin


def kx(lat):
    return 111320.0 * math.cos(math.radians(lat))


def conv(p):
    lat = SRC_O[0] - p[1] / 110540.0
    lon = SRC_O[1] + p[0] / kx(SRC_O[0])
    return [round((lon - DST_O[1]) * kx(DST_O[0]), 2), round(-(lat - DST_O[0]) * 110540.0, 2)]


def walk(v, key=""):
    if isinstance(v, list) and len(v) == 2 and all(isinstance(x, (int, float)) for x in v) and key not in ("axis", "face", "back"):
        return conv(v)
    if isinstance(v, list):
        return [walk(x, key) for x in v]
    if isinstance(v, dict):
        out = {}
        for k, x in v.items():
            if k == "c" or k in ("centroid", "pts", "rect", "obb") or isinstance(x, (list, dict)):
                out[k] = walk(x, k)
            else:
                out[k] = x
        return out
    return v


d = json.loads(Path(sys.argv[1]).read_text())
out = []
for l in d["landmarks"]:
    n = walk(l)
    c = n.get("centroid") or n.get("c")
    if math.hypot(c[0], c[1]) < KEEP:
        out.append(n)
        print(f"{l.get('key')}: {c}")
d["landmarks"] = out
(ROOT / "data/map/landmarks.json").write_text(json.dumps(d, indent=1))
print(len(out), "kept; origin", DST_O)
