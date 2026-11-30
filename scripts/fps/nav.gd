extends RefCounted
## Walk graph for the soldiers: every street, lane, contrà and footway of the OSM map inside
## the arena, resampled every STEP m, junctions merged (OSM ways share node coordinates), plus
## shortcut links across open squares (pairs of nodes < LINK m apart with a clear line of
## sight). A* on top (AStar3D, y = 0: the centro is flat enough).

const STEP := 5.0
const MERGE := 1.6
const LINK := 14.0

var astar := AStar3D.new()
var pts := PackedVector3Array()   ## node id -> position (ground height filled in)
var _grid := {}                   ## Vector2i cell (10 m) -> Array[int]
var bounds := Rect2()


func build(world: Node3D, arena: Rect2, space: PhysicsDirectSpaceState3D) -> void:
	bounds = arena
	for r in world.roads:
		if r.dead or r.water or r.tunnel or r.pts.size() < 2:
			continue
		if r.kind in ["steps", "motorway", "trunk", "construction", "proposed", "corridor"]:
			continue
		var prev := -1
		for i in r.pts.size() - 1:
			var a: Vector2 = r.pts[i]
			var b: Vector2 = r.pts[i + 1]
			var n := maxi(1, int(ceil(a.distance_to(b) / STEP)))
			for j in n + (1 if i == r.pts.size() - 2 else 0):
				var p := a.lerp(b, float(j) / n)
				if not arena.has_point(p):
					prev = -1
					continue
				var id := _node(p, world)
				if prev >= 0 and prev != id:
					astar.connect_points(prev, id)
				prev = id
	# shortcut links across piazze (only with a clear line of sight at chest height)
	var added := 0
	for id in pts.size():
		var p := pts[id]
		for other in _near(Vector2(p.x, p.z), LINK):
			if other <= id or astar.are_points_connected(id, other):
				continue
			var q := pts[other]
			if p.distance_to(q) < STEP * 1.2:
				continue
			if _clear(space, p, q):
				astar.connect_points(id, other)
				added += 1
	_prune()
	print("nav: %d nodes, %d shortcut links" % [astar.get_point_count(), added])


func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / 10.0), floori(p.y / 10.0))


func _near(p: Vector2, r: float) -> Array[int]:
	var out: Array[int] = []
	var c := _cell(p)
	var k := int(ceil(r / 10.0))
	for dz in range(-k, k + 1):
		for dx in range(-k, k + 1):
			for id: int in _grid.get(c + Vector2i(dx, dz), []):
				if Vector2(pts[id].x, pts[id].z).distance_to(p) <= r:
					out.append(id)
	return out


func _node(p: Vector2, world: Node3D) -> int:
	for id in _near(p, MERGE):
		return id
	var id := pts.size()
	var y: float = world.height_at(p.x, p.y)
	pts.append(Vector3(p.x, y, p.y))
	astar.add_point(id, Vector3(p.x, 0, p.y))
	var c := _cell(p)
	if not _grid.has(c):
		_grid[c] = []
	_grid[c].append(id)
	return id


func _clear(space: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> bool:
	for h in [0.6, 1.4]:
		var q := PhysicsRayQueryParameters3D.create(a + Vector3(0, h, 0), b + Vector3(0, h, 0), 1)
		if not space.intersect_ray(q).is_empty():
			return false
	return true


## Keep only the biggest connected component (no soldier spawns on an island).
func _prune() -> void:
	var seen := {}
	var best: Array = []
	for id in pts.size():
		if seen.has(id) or not astar.has_point(id):
			continue
		var comp: Array = []
		var stack: Array[int] = [id]
		seen[id] = true
		while not stack.is_empty():
			var c: int = stack.pop_back()
			comp.append(c)
			for n in astar.get_point_connections(c):
				if not seen.has(n):
					seen[n] = true
					stack.append(n)
		if comp.size() > best.size():
			best = comp
	var keep := {}
	for id in best:
		keep[id] = true
	for id in pts.size():
		if not keep.has(id) and astar.has_point(id):
			astar.set_point_disabled(id, true)


func usable(id: int) -> bool:
	return astar.has_point(id) and not astar.is_point_disabled(id)


func closest(p: Vector3) -> int:
	return astar.get_closest_point(Vector3(p.x, 0, p.z))


## Path from a to b as world points (ground height), [] when none.
func path(a: Vector3, b: Vector3) -> PackedVector3Array:
	var ia := closest(a)
	var ib := closest(b)
	if ia < 0 or ib < 0:
		return PackedVector3Array()
	var ids := astar.get_id_path(ia, ib)
	var out := PackedVector3Array()
	for id in ids:
		out.append(pts[id])
	return out


func random_node(rng: RandomNumberGenerator) -> int:
	for _i in 60:
		var id := rng.randi() % pts.size()
		if usable(id):
			return id
	return closest(Vector3.ZERO)
