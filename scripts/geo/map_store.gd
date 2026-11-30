extends RefCounted
## Map cache on disk: `<dir>/<id>.json.gz` (docs/osm-map-format.md) plus a small
## `index.cfg` with name/displayName/radius/time so the "recent places" list never
## has to decompress maps. Used by the server (`--maps-dir`, nginx serves the
## directory at /maps/) and by every client (user://maps, cache keyed by id).
## Streamed worlds (osm_tiles.gd) are a directory `<dir>/<id>/` with `manifest.json` and one
## `<tx>_<tz>.json.gz` per tile; they share the index (key `tiled = true`).

const OsmTiles := preload("res://scripts/geo/osm_tiles.gd")
const DEFAULT_DIR := "user://maps"
const INDEX := "index.cfg"
const MANIFEST := "manifest.json"
const MAX_MAPS := 120          ## prune oldest beyond this
const MAX_GZ_BYTES := 16 * 1024 * 1024
const MAX_JSON_BYTES := 96 * 1024 * 1024
## Bundled sample (offline demo / tests), shown in the recent list when the cache doesn't have it.
const SAMPLE_PATH := "res://assets/maps/sample_pontedera.json.gz"

var dir := DEFAULT_DIR


func _init(path := DEFAULT_DIR) -> void:
	dir = path if not path.is_empty() else DEFAULT_DIR
	DirAccess.make_dir_recursive_absolute(dir)


static func valid_id(id: String) -> bool:
	if id.is_empty() or id.length() > 100:
		return false
	for ch in id:
		var c := ch.unicode_at(0)
		if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57) or ch == "-" or ch == "." or ch == "_"):
			return false
	return not id.begins_with(".")


func path_of(id: String) -> String:
	return dir.path_join(id + ".json.gz")


func has(id: String) -> bool:
	return valid_id(id) and (FileAccess.file_exists(path_of(id)) or is_tiled(id))


# --- Streamed (tiled) worlds: <dir>/<id>/manifest.json + <dir>/<id>/<tx>_<tz>.json.gz ------

func tiled_dir(id: String) -> String:
	return dir.path_join(id)


func is_tiled(id: String) -> bool:
	return valid_id(id) and FileAccess.file_exists(tiled_dir(id).path_join(MANIFEST))


## {version, id, name, displayName, center, tile, spawn, attribution, tiles: [key_str]} or {}.
func load_manifest(id: String) -> Dictionary:
	if not is_tiled(id):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(tiled_dir(id).path_join(MANIFEST)))
	if typeof(d) != TYPE_DICTIONARY or str(d.get("id", "")) != id:
		return {}
	if typeof(d.get("tiles")) != TYPE_ARRAY:
		d["tiles"] = []
	return d


func save_manifest(m: Dictionary) -> bool:
	var id := str(m.get("id", ""))
	if not valid_id(id):
		return false
	DirAccess.make_dir_recursive_absolute(tiled_dir(id))
	if not _write_atomic(tiled_dir(id).path_join(MANIFEST), JSON.stringify(m, "", false).to_utf8_buffer()):
		return false
	var cfg := _index()
	var fresh := not cfg.has_section(id)
	cfg.set_value(id, "name", str(m.get("name", id)))
	cfg.set_value(id, "displayName", str(m.get("displayName", "")))
	cfg.set_value(id, "radius", 0)
	cfg.set_value(id, "kind", "osm")
	cfg.set_value(id, "tiled", true)
	if fresh:
		cfg.set_value(id, "time", int(Time.get_unix_time_from_system()))
	_prune(cfg)
	cfg.save(dir.path_join(INDEX))
	return true


func tile_path(id: String, key: String) -> String:
	return tiled_dir(id).path_join(key + ".json.gz")


func has_tile(id: String, key: String) -> bool:
	return valid_id(id) and OsmTiles.valid_key(key) and FileAccess.file_exists(tile_path(id, key))


func save_tile(id: String, key: String, gz: PackedByteArray) -> bool:
	if not valid_id(id) or not OsmTiles.valid_key(key) or gz.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(tiled_dir(id))
	return _write_atomic(tile_path(id, key), gz)


func load_tile_bytes(id: String, key: String) -> PackedByteArray:
	if not has_tile(id, key):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(tile_path(id, key))


func _write_atomic(path: String, bytes: PackedByteArray) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("[maps] cannot write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return false
	f.store_buffer(bytes)
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK


func load_bytes(id: String) -> PackedByteArray:
	if not has(id):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path_of(id))


## Atomic-ish write (tmp + rename) so nginx never serves a half-written file.
func save(doc: Dictionary, gz: PackedByteArray) -> bool:
	var id := str(doc.get("id", ""))
	if not valid_id(id) or gz.is_empty():
		return false
	var tmp := path_of(id) + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("[maps] cannot write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return false
	f.store_buffer(gz)
	f.close()
	var da := DirAccess.open(dir)
	if da == null or da.rename(tmp, path_of(id)) != OK:
		return false
	var cfg := _index()
	cfg.set_value(id, "name", str(doc.get("name", id)))
	cfg.set_value(id, "displayName", str(doc.get("displayName", "")))
	cfg.set_value(id, "radius", int(doc.get("radius", 0)))
	cfg.set_value(id, "kind", str(doc.get("kind", "osm")))  # "scene" = trip scene (map v2, docs/trips.md)
	cfg.set_value(id, "time", int(Time.get_unix_time_from_system()))
	_prune(cfg)
	cfg.save(dir.path_join(INDEX))
	return true


func touch(id: String) -> void:
	var cfg := _index()
	if cfg.has_section(id):
		cfg.set_value(id, "time", int(Time.get_unix_time_from_system()))
		cfg.save(dir.path_join(INDEX))


func info(id: String) -> Dictionary:
	var cfg := _index()
	if not cfg.has_section(id) or not has(id):
		return {}
	return {"id": id, "name": str(cfg.get_value(id, "name", id)),
		"displayName": str(cfg.get_value(id, "displayName", "")), "radius": int(cfg.get_value(id, "radius", 0)),
		"time": int(cfg.get_value(id, "time", 0)), "tiled": is_tiled(id)}


## Newest first: [{id, name, displayName, radius, time}]
func list_recent(limit := 8) -> Array:
	var cfg := _index()
	var out: Array = []
	for id in cfg.get_sections():
		if has(id) and str(cfg.get_value(id, "kind", "osm")) != "scene":  # scenes live in trips
			out.append(info(id))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.time > b.time)
	return out.slice(0, limit)


func _index() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(dir.path_join(INDEX))
	return cfg


func _prune(cfg: ConfigFile) -> void:
	var ids := cfg.get_sections()
	if ids.size() <= MAX_MAPS:
		return
	var arr := Array(ids)
	arr.sort_custom(func(a: String, b: String) -> bool:
		return int(cfg.get_value(a, "time", 0)) > int(cfg.get_value(b, "time", 0)))
	for id: String in arr.slice(MAX_MAPS):
		cfg.erase_section(id)
		DirAccess.remove_absolute(path_of(id))
		if valid_id(id) and DirAccess.dir_exists_absolute(tiled_dir(id)):
			for f in DirAccess.get_files_at(tiled_dir(id)):
				DirAccess.remove_absolute(tiled_dir(id).path_join(f))
			DirAccess.remove_absolute(tiled_dir(id))


## gzip bytes -> document, or {} when broken. Basic shape checks only.
static func decode(gz: PackedByteArray) -> Dictionary:
	if gz.is_empty() or gz.size() > MAX_GZ_BYTES:
		return {}
	var raw := gz.decompress_dynamic(MAX_JSON_BYTES, FileAccess.COMPRESSION_GZIP)
	if raw.is_empty():
		return {}
	var d: Variant = JSON.parse_string(raw.get_string_from_utf8())
	# v1 = OSM map, v2 = trip scene (docs/trips.md): same base fields.
	if typeof(d) != TYPE_DICTIONARY or not int(d.get("version", 0)) in [1, 2] or not valid_id(str(d.get("id", ""))):
		return {}
	for k in ["buildings", "roads", "areas", "pois"]:
		if typeof(d.get(k)) != TYPE_ARRAY:
			d[k] = []
	if typeof(d.get("spawn")) != TYPE_DICTIONARY:
		d["spawn"] = {"x": 0.0, "z": 0.0, "heading": 0.0}
	return d


static var _sample_id := "?"


## Sample map summary for the offline recent list ({} when missing or already cached here).
func sample_info() -> Dictionary:
	if _sample_id == "?":
		_sample_id = str(decode(FileAccess.get_file_as_bytes(SAMPLE_PATH)).get("id", "")) \
			if FileAccess.file_exists(SAMPLE_PATH) else ""
	if _sample_id.is_empty() or has(_sample_id):
		return {}
	return {"id": _sample_id, "name": "Pontedera (esempio)", "displayName": "Mappa di prova inclusa nel gioco",
		"radius": 700, "time": 0, "sample": true}
