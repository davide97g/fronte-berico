extends RefCounted
## Overpass JSON -> Ciamioncino map document v1 (docs/osm-map-format.md).
## GDScript port of the conversion half of tools/osm_fixture.py.
##
## Pure data, no scene access: safe to run on a worker Thread (native) or
## time-sliced on the main thread (web, single-threaded export):
##   var c := OsmConvert.new(body, place)   # place = {name, displayName, lat, lon, radius}
##   while not c.step(8000): await get_tree().process_frame   # or c.run() on a thread
##   c.doc / c.gz / c.error / c.stats
## Tile mode (streamed worlds): place also has {tiles: [Vector2i], tile, world_id}; the
## result is split per tile into c.tiles (osm_tiles.gd), c.doc is only the world header.
##
## Differences from the Python reference (both deliberate):
##   - a node that carries tags is never overwritten by its untagged "skel" copy
##     (Python loses e.g. traffic signals that are also way nodes);
##   - the map id is slugged to [a-z0-9-] so it is safe as a file name and URL.

const ROAD_WIDTH := {"motorway": 12.0, "trunk": 10.0, "primary": 9.0, "secondary": 8.0, "tertiary": 7.0,
	"unclassified": 6.0, "residential": 6.0, "living_street": 5.0, "service": 4.0, "track": 3.5,
	"pedestrian": 6.0, "footway": 2.0, "path": 1.8, "cycleway": 2.2, "steps": 2.0}
const WATERWAY_WIDTH := {"river": 25.0, "canal": 10.0, "stream": 3.0}
const DEFAULT_LEVELS := {0: 2, 1: 4, 2: 2, 3: 6, 4: 2, 5: 0, 6: 3, 7: 1, 8: 3, 9: 2}
const SPAWN_RANK := ["primary", "secondary", "tertiary", "residential", "unclassified", "living_street", "service"]
const POI_KINDS := ["tree", "traffic_signals", "stop", "give_way", "crossing", "street_lamp", "bench",
	"fountain", "cafe", "bar", "restaurant", "pharmacy", "bank", "fuel"]
const ATTRIBUTION := "© OpenStreetMap contributors (ODbL)"
const OsmTiles := preload("res://scripts/geo/osm_tiles.gd")

enum Phase { DECODE, PARSE, INDEX, WAYS, POIS, FINISH, DONE, FAILED }

var phase := Phase.DECODE
var error := ""
var doc := {}
var gz := PackedByteArray()
## Tile mode (place has "tiles": [Vector2i], "world_id", "tile"): key string -> {doc, gz};
## `doc` is then only the world header (spawn picked from the batch). See osm_tiles.gd.
var tiles := {}
var stats := {}            ## timings in ms per phase + counts
var progress := 0.0        ## 0..1 within the conversion

var _body: PackedByteArray
var _text := ""
var _place: Dictionary
var _lat := 0.0
var _lon := 0.0
var _kx := 1.0
var _ky := 110540.0
var _elements: Array = []
var _nodes := {}           ## id -> Vector2 (projected)
var _tagged := {}          ## id -> node element with tags (POIs)
var _ways: Array = []
var _i := 0
var _buildings: Array = []
var _roads: Array = []
var _areas: Array = []
var _pois: Array = []
var _t0 := 0


func _init(body: PackedByteArray, place: Dictionary) -> void:
	_body = body
	_place = place
	_lat = float(place.lat)
	_lon = float(place.lon)
	_kx = 111320.0 * cos(deg_to_rad(_lat))


## Run to completion (worker thread).
func run() -> void:
	while not step(1 << 30):
		pass


## Do up to `budget_us` of work. Returns true when finished (check `error`).
func step(budget_us: int) -> bool:
	var start := Time.get_ticks_usec()
	var done := _step(start, budget_us)
	var spent := (Time.get_ticks_usec() - start) / 1000.0
	stats["cpu_ms"] = snappedf(float(stats.get("cpu_ms", 0.0)) + spent, 0.1)
	stats["max_step_ms"] = snappedf(maxf(float(stats.get("max_step_ms", 0.0)), spent), 0.1)  # worst stall
	return done


func _step(start: int, budget_us: int) -> bool:
	while Time.get_ticks_usec() - start < budget_us:
		match phase:
			Phase.DECODE:
				_t0 = Time.get_ticks_msec()
				stats["osm_bytes"] = _body.size()
				_text = _body.get_string_from_utf8()
				_body = PackedByteArray()
				_mark("decode_ms")
				phase = Phase.PARSE
				progress = 0.05
			Phase.PARSE:
				var json := JSON.new()
				if json.parse(_text) != OK or typeof(json.data) != TYPE_DICTIONARY:
					return _fail("Risposta di OpenStreetMap non valida")
				_text = ""
				var data: Dictionary = json.data
				_elements = data.get("elements", [])
				if _elements.is_empty() and not (_place.has("tiles") and not data.has("remark")):
					var remark := str(data.get("remark", ""))
					return _fail("OpenStreetMap non ha dati qui" if remark.is_empty() else "OpenStreetMap: " + remark.left(120))
				_mark("parse_ms")
				phase = Phase.INDEX
				_i = 0
				progress = 0.25
			Phase.INDEX:
				var n := mini(_i + 4000, _elements.size())
				while _i < n:
					var e: Dictionary = _elements[_i]
					_i += 1
					var t := str(e.get("type", ""))
					if t == "node":
						var id := int(e.id)
						_nodes[id] = _proj(float(e.lat), float(e.lon))
						if e.has("tags") and not _tagged.has(id):
							_tagged[id] = e
					elif t == "way" and e.has("tags"):
						_ways.append(e)
				progress = 0.25 + 0.15 * _i / maxf(_elements.size(), 1.0)
				if _i >= _elements.size():
					_elements = []
					_mark("index_ms")
					phase = Phase.WAYS
					_i = 0
			Phase.WAYS:
				var n := mini(_i + 300, _ways.size())
				while _i < n:
					_way(_ways[_i])
					_i += 1
				progress = 0.4 + 0.45 * _i / maxf(_ways.size(), 1.0)
				if _i >= _ways.size():
					_mark("ways_ms")
					phase = Phase.POIS
			Phase.POIS:
				for id: int in _tagged:
					var e: Dictionary = _tagged[id]
					var tags: Dictionary = e.tags
					var kind := str(tags.get("highway", tags.get("natural", tags.get("amenity", ""))))
					if kind.is_empty():
						continue
					var p: Vector2 = _nodes[id]
					_pois.append({"kind": kind, "x": snappedf(p.x, 0.01), "z": snappedf(p.y, 0.01), "name": _str_or_null(tags, "name")})
				_tagged = {}
				phase = Phase.FINISH
				progress = 0.88
			Phase.FINISH:
				_finish()
				phase = Phase.DONE
				progress = 1.0
				return true
			Phase.DONE, Phase.FAILED:
				return true
	return phase == Phase.DONE or phase == Phase.FAILED


func _fail(msg: String) -> bool:
	error = msg
	phase = Phase.FAILED
	return true


func _mark(key: String) -> void:
	var now := Time.get_ticks_msec()
	stats[key] = now - _t0
	_t0 = now


func _proj(lat: float, lon: float) -> Vector2:
	return Vector2(snappedf((lon - _lon) * _kx, 0.01), snappedf(-(lat - _lat) * _ky, 0.01))


static func _str_or_null(t: Dictionary, k: String) -> Variant:
	return str(t[k]) if t.has(k) else null


static func _num(s: Variant) -> float:
	## float(...) of the first ';'-separated value, NAN when not a number (Python's ValueError).
	var txt := str(s).get_slice(";", 0).replace("m", "").strip_edges()
	return float(txt) if txt.is_valid_float() else NAN


func _way(w: Dictionary) -> void:
	var t: Dictionary = w.tags
	var pts: Array = []
	for nid in w.get("nodes", []):
		var p: Variant = _nodes.get(int(nid))
		if p != null:  # re-snap: Vector2 is float32, keep the JSON short ("9.36", not "9.35999965")
			pts.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01)])
	if pts.size() < 2:
		return
	var wid := int(w.id)
	if t.has("building") and pts.size() >= 4:
		if pts[0] == pts[-1]:
			pts.pop_back()
		var levels := _num(t.get("building:levels", ""))
		var h := _num(t.get("height", ""))
		var a := archetype(t)
		if is_nan(h):
			var lv: float = levels if not is_nan(levels) and levels != 0.0 else float(DEFAULT_LEVELS[a])
			h = (lv if lv != 0.0 else 3.0) * 3.2 + 0.6
			if a == 5:
				h = 14.0
		var addr: Variant = null
		if t.has("addr:street"):
			addr = (str(t["addr:street"]) + " " + str(t.get("addr:housenumber", ""))).strip_edges()
		_buildings.append({"id": wid, "type": a, "pts": pts, "height": snappedf(h, 0.1),
			"levels": int(levels) if not is_nan(levels) and levels != 0.0 else null,
			"name": _str_or_null(t, "name"), "roof": _str_or_null(t, "roof:shape"),
			"color": _str_or_null(t, "building:colour"), "addr": addr})
	elif t.has("highway") and ROAD_WIDTH.has(str(t.highway)):
		var k := str(t.highway)
		var lanes_f := _num(t.get("lanes", ""))
		var lanes: Variant = int(lanes_f) if not is_nan(lanes_f) and lanes_f >= 1.0 else null
		var width: float = ROAD_WIDTH[k]
		var wf := _num(t.get("width", ""))
		if not is_nan(wf):
			width = wf
		elif lanes != null:
			width = maxf(width, int(lanes) * 3.2)
		_roads.append({"id": wid, "kind": k, "pts": pts, "width": width, "lanes": lanes,
			"oneway": str(t.get("oneway", "")) in ["yes", "1", "true"], "name": _str_or_null(t, "name"),
			"ref": _str_or_null(t, "ref"), "bridge": t.has("bridge"), "tunnel": t.has("tunnel"),
			"surface": _str_or_null(t, "surface"), "maxspeed": _str_or_null(t, "maxspeed")})
	elif t.has("waterway"):
		var ww := str(t.waterway)
		_roads.append({"id": wid, "kind": "waterway_" + ww, "pts": pts, "width": WATERWAY_WIDTH.get(ww, 5.0),
			"lanes": null, "oneway": false, "name": _str_or_null(t, "name"), "ref": null, "bridge": false,
			"tunnel": false, "surface": null, "maxspeed": null})
	else:
		var kind := area_kind(t)
		if kind != "" and pts.size() >= 4:
			if pts[0] == pts[-1]:
				pts.pop_back()
			_areas.append({"id": wid, "kind": kind, "pts": pts, "holes": [], "name": _str_or_null(t, "name")})


static func area_kind(t: Dictionary) -> String:
	var lu := str(t.get("landuse", ""))
	var le := str(t.get("leisure", ""))
	var na := str(t.get("natural", ""))
	if le in ["park", "garden", "playground"] or lu in ["grass", "village_green", "recreation_ground", "meadow"]:
		return "park"
	if le == "pitch":
		return "pitch"
	if lu == "forest" or na in ["wood", "scrub"]:
		return "forest"
	if na == "water" or lu in ["reservoir", "basin"]:
		return "water"
	if lu in ["farmland", "orchard", "vineyard", "farmyard"]:
		return "farmland"
	if str(t.get("amenity", "")) == "parking":
		return "parking"
	if str(t.get("place", "")) == "square" or str(t.get("highway", "")) == "pedestrian":
		return "pedestrian"
	if lu in ["residential", "commercial", "retail", "industrial", "railway"]:
		return lu if lu in ["residential", "industrial"] else "commercial"
	if na == "sand":
		return "sand"
	return ""


static func archetype(t: Dictionary) -> int:
	var b := str(t.get("building", "yes"))
	var am := str(t.get("amenity", ""))
	if t.has("historic") or b in ["castle", "tower"] or t.has("heritage"):
		return 8
	if b in ["church", "chapel", "cathedral", "mosque", "temple"] or am == "place_of_worship":
		return 5
	if b in ["school", "university", "college", "hospital", "public", "civic", "government", "townhall", "train_station"] \
			or am in ["school", "townhall", "hospital", "library"]:
		return 6
	if b in ["industrial", "warehouse", "factory", "manufacture", "hangar", "barn", "farm_auxiliary"]:
		return 4
	if b in ["garage", "garages", "shed", "carport", "hut", "kiosk", "roof"]:
		return 7
	if b == "office" or t.has("office"):
		return 3
	if b in ["commercial", "retail", "supermarket", "shop"] or t.has("shop"):
		return 2
	if b in ["apartments", "residential", "dormitory", "terrace"]:
		return 1
	if b in ["house", "detached", "semidetached_house", "bungalow", "villa", "farm"]:
		return 0
	return 9


static func slug(s: String) -> String:
	const ACCENTS := {"à": "a", "á": "a", "â": "a", "ä": "a", "è": "e", "é": "e", "ê": "e", "ë": "e",
		"ì": "i", "í": "i", "î": "i", "ï": "i", "ò": "o", "ó": "o", "ô": "o", "ö": "o",
		"ù": "u", "ú": "u", "û": "u", "ü": "u", "ç": "c", "ñ": "n"}
	var out := ""
	var dash := false
	for ch in s.to_lower().strip_edges():
		ch = ACCENTS.get(ch, ch)
		var c := ch.unicode_at(0)
		if (c >= 97 and c <= 122) or (c >= 48 and c <= 57):
			out += ch
			dash = false
		elif not dash and not out.is_empty():
			out += "-"
			dash = true
	out = out.trim_suffix("-").left(40)
	return out if not out.is_empty() else "luogo"


static func map_id(name: String, lat: float, lon: float, radius: int) -> String:
	return "%s-%.4f-%.4f-r%d" % [slug(name), lat, lon, radius]


## Id of a streamed (tiled) world: name + centre + tile size.
static func tiled_id(name: String, lat: float, lon: float, tile := int(OsmTiles.SIZE)) -> String:
	return "%s-%.4f-%.4f-t%d" % [slug(name), lat, lon, tile]


## Spawn: point of the most important named road closest to the centre (as the reference).
static func pick_spawn(roads: Array) -> Dictionary:
	var best_d := INF
	var best := {"x": 0.0, "z": 0.0, "heading": 0.0}
	for r: Dictionary in roads:
		var rank := SPAWN_RANK.find(str(r.kind))
		if rank < 0:
			continue
		var pts: Array = r.pts
		for i in pts.size() - 1:
			var x: float = pts[i][0]
			var z: float = pts[i][1]
			var d := Vector2(x, z).length() + rank * 40.0
			if d < best_d:
				best_d = d
				var x2: float = pts[i + 1][0]
				var z2: float = pts[i + 1][1]
				best = {"x": x, "z": z, "heading": snappedf(atan2(x2 - x, z2 - z), 0.001)}
	return best


func _finish() -> void:
	if _place.has("tiles"):
		_finish_tiles()
		return
	var radius := int(_place.get("radius", 700))
	var pname := str(_place.get("name", "Luogo"))
	doc = {"version": 1, "id": map_id(pname, _lat, _lon, radius), "name": pname,
		"displayName": str(_place.get("displayName", pname)), "center": {"lat": _lat, "lon": _lon},
		"radius": radius, "attribution": ATTRIBUTION,
		"buildings": _buildings, "roads": _roads, "areas": _areas, "pois": _pois,
		"spawn": pick_spawn(_roads)}
	var raw := JSON.stringify(doc, "", false).to_utf8_buffer()
	gz = raw.compress(FileAccess.COMPRESSION_GZIP)
	_mark("finish_ms")
	stats.merge({"buildings": _buildings.size(), "roads": _roads.size(), "areas": _areas.size(),
		"pois": _pois.size(), "json_bytes": raw.size(), "gz_bytes": gz.size()})


## Tile mode: split the batch into per-tile docs (osm_tiles.gd), header in `doc`.
func _finish_tiles() -> void:
	var size := float(_place.get("tile", OsmTiles.SIZE))
	var keys: Array = _place.tiles
	var parts := OsmTiles.split({"buildings": _buildings, "roads": _roads, "areas": _areas, "pois": _pois}, keys, size)
	var wid := str(_place.get("world_id", ""))
	var json_bytes := 0
	var gz_bytes := 0
	for ks: String in parts:
		var td: Dictionary = parts[ks]
		td["version"] = 1
		td["kind"] = "osm_tile"
		td["id"] = wid
		td["center"] = {"lat": _lat, "lon": _lon}
		var raw := JSON.stringify(td, "", false).to_utf8_buffer()
		var tgz := raw.compress(FileAccess.COMPRESSION_GZIP)
		tiles[ks] = {"doc": td, "gz": tgz}
		json_bytes += raw.size()
		gz_bytes += tgz.size()
	var pname := str(_place.get("name", "Luogo"))
	doc = {"version": 1, "id": wid, "name": pname, "displayName": str(_place.get("displayName", pname)),
		"center": {"lat": _lat, "lon": _lon}, "tile": size, "attribution": ATTRIBUTION, "spawn": pick_spawn(_roads)}
	_mark("finish_ms")
	stats.merge({"tiles": tiles.size(), "buildings": _buildings.size(), "roads": _roads.size(), "areas": _areas.size(),
		"pois": _pois.size(), "json_bytes": json_bytes, "gz_bytes": gz_bytes})
