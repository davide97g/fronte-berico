extends SceneTree
## Bake Vicenza centro storico: data/raw/centro-osm.json.gz (Overpass dump, tools/map/centro.overpassql)
## -> data/map/tiles/<tx>_<tz>.json.gz + data/map/manifest.json, with ciamioncino's converter
## (scripts/geo/osm_convert.gd) in tile mode. Origin: Piazza dei Signori.
##
##   godot --headless --path . -s tools/map/bake_map.gd

const OsmConvert := preload("res://scripts/geo/osm_convert.gd")
const OsmTiles := preload("res://scripts/geo/osm_tiles.gd")
const RAW := "res://data/raw/centro-osm.json.gz"
const OUT := "res://data/map/"
const ORIGIN := Vector2(45.54715, 11.54640)   ## lat, lon
const HALF := 2                              ## tiles each side: 4 x 4 x 400 m = 1.6 km


func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var keys: Array = []
	for tx in range(-HALF, HALF):
		for tz in range(-HALF, HALF):
			keys.append(Vector2i(tx, tz))
	var gz := FileAccess.get_file_as_bytes(RAW)
	var body := gz.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if body.is_empty():
		push_error("cannot read %s" % RAW)
		quit(1)
		return
	var place := {"name": "Fronte Berico", "displayName": "Vicenza, centro storico",
		"lat": ORIGIN.x, "lon": ORIGIN.y, "radius": 0.0,
		"tiles": keys, "tile": OsmTiles.SIZE, "world_id": "centro"}
	var c := OsmConvert.new(body, place)
	c.run()
	if not c.error.is_empty():
		push_error("convert: " + c.error)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT + "tiles"))
	var written: Array = []
	for key: String in c.tiles:
		var w := FileAccess.open(OUT + "tiles/%s.json.gz" % key, FileAccess.WRITE)
		w.store_buffer(c.tiles[key].gz)
		w.close()
		written.append(key)
	written.sort()
	var man: Dictionary = c.doc.duplicate()
	man.merge({"version": 2, "id": "centro", "kind": "osm", "tiled": true, "tile": OsmTiles.SIZE,
		"center": {"lat": ORIGIN.x, "lon": ORIGIN.y}, "tiles": written,
		"bounds": [-HALF * OsmTiles.SIZE, -HALF * OsmTiles.SIZE, HALF * OsmTiles.SIZE, HALF * OsmTiles.SIZE],
		"attribution": "© OpenStreetMap contributors (ODbL)"}, true)
	var m := FileAccess.open(OUT + "manifest.json", FileAccess.WRITE)
	m.store_string(JSON.stringify(man))
	m.close()
	print("bake: %d tiles in %d ms, stats %s" % [written.size(), Time.get_ticks_msec() - t0, c.stats])
	quit(0)
