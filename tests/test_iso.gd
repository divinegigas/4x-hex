extends "res://tests/test_case.gd"

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const HexLayout = preload("res://src/view/hex_layout.gd")
const IsoMapGeometry = preload("res://src/view/iso_map_geometry.gd")


func test_squashed_layout_round_trip() -> void:
	var layout := HexLayout.new(48.0, 0.6)
	for c in Hex.within(Vector2i(1, 2), 4):
		var p := layout.to_pixel(c)
		check_eq(layout.to_hex(p), c, "centre")
		for corner in layout.corners(c, 0.9):
			check_eq(layout.to_hex(corner), c, "near corner")


func test_squash_shrinks_rows() -> void:
	var flat := HexLayout.new(48.0, 1.0)
	var iso := HexLayout.new(48.0, 0.6)
	var c := Vector2i(0, 4)
	check_eq(iso.to_pixel(c).y, flat.to_pixel(c).y * 0.6)
	check_eq(iso.to_pixel(c).x, flat.to_pixel(c).x)


func test_draw_order_is_back_to_front() -> void:
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6))
	geo.build(Hex.within(Vector2i.ZERO, 3), func(_c: Vector2i) -> float: return 1.0)
	for i in range(1, geo.order.size()):
		var a: Vector2i = geo.order[i - 1]
		var b: Vector2i = geo.order[i]
		check(a.y < b.y or (a.y == b.y and a.x < b.x), "%s before %s" % [a, b])


func test_flat_map_picks_tile_under_centre() -> void:
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6), 10.0, 6.0)
	var coords := Hex.within(Vector2i.ZERO, 4)
	geo.build(coords, func(_c: Vector2i) -> float: return 1.0)
	for c in coords:
		check_eq(geo.pick(geo.centers[c]), c)


func test_elevation_raises_top_face() -> void:
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6), 10.0, 6.0)
	geo.build([Vector2i(0, 0), Vector2i(3, 0)], func(c: Vector2i) -> float: return 3.0 if c.x == 3 else 0.0)
	var low: Vector2 = geo.centers[Vector2i(0, 0)]
	var high: Vector2 = geo.centers[Vector2i(3, 0)]
	check_eq(low.y - high.y, 30.0, "3 elevation x 10 units")


func test_tall_front_tile_occludes_tile_behind() -> void:
	# (0,1) is in front of (0,0); raise it enough to cover (0,0)'s lower half.
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6), 10.0, 6.0)
	geo.build([Vector2i(0, 0), Vector2i(0, 1)], func(c: Vector2i) -> float: return 4.0 if c.y == 1 else 0.0)
	var behind: Vector2 = geo.centers[Vector2i(0, 0)]
	var front_top: PackedVector2Array = geo.tops[Vector2i(0, 1)]
	# Pick a point inside the front tile's raised top that also lies over the back tile.
	var p := behind + Vector2(20, 10)
	check(Geometry2D.is_point_in_polygon(p, front_top), "test point should be on the raised front tile")
	check_eq(geo.pick(p), Vector2i(0, 1))


func test_terrain_elevations_load() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(data.terrain_elevation("mountains") > data.terrain_elevation("grassland"), "mountains above grassland")
	check(data.terrain_elevation("lake") <= data.terrain_elevation("swamp"), "lakes lowest")


func test_picking_matches_a_full_scan_on_a_big_map() -> void:
	# The pick uses a grid of buckets; it must agree with checking every tile.
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6), 10.0, 6.0)
	var coords: Array[Vector2i] = []
	for row in 30:
		for col in 40:
			coords.append(Hex.offset_to_axial(col, row))
	geo.build(coords, func(c: Vector2i) -> float: return float(posmod(c.x * 7 + c.y * 3, 5)))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var b := geo.bounds()
	for i in 400:
		var p := Vector2(rng.randf_range(b.position.x, b.end.x), rng.randf_range(b.position.y, b.end.y))
		check_eq(geo.pick(p), _scan_pick(geo, p), "pick at %s" % p)


func test_rebuilt_tile_is_picked_at_its_new_height() -> void:
	var geo := IsoMapGeometry.new(HexLayout.new(48.0, 0.6), 10.0, 6.0)
	var coords := Hex.within(Vector2i.ZERO, 3)
	geo.build(coords, func(_c: Vector2i) -> float: return 0.0)
	geo.rebuild_tile(Vector2i.ZERO, 4.0)
	check_eq(geo.centers[Vector2i.ZERO].y, HexLayout.new(48.0, 0.6).to_pixel(Vector2i.ZERO).y - 40.0, "raised")
	# The raised top now sits over the tile behind it, and wins the pick there.
	check_eq(geo.pick(geo.centers[Vector2i.ZERO]), Vector2i.ZERO)


func test_border_edges_face_the_right_neighbour() -> void:
	# The map draws a tile's border edge toward hex direction d on top-face edge
	# MapView.DIR_TO_EDGE[d]; that edge's midpoint must point at the neighbour.
	var MapView = load("res://src/view/map_view.gd")
	var layout := HexLayout.new(48.0, 0.6)
	var c := Vector2i(2, -1)
	var top := layout.corners(c)
	var centre := layout.to_pixel(c)
	for d in 6:
		var e: int = MapView.DIR_TO_EDGE[d]
		var mid := (top[e] + top[(e + 1) % 6]) * 0.5
		var toward := layout.to_pixel(c + Hex.DIRECTIONS[d]) - centre
		check((mid - centre).normalized().dot(toward.normalized()) > 0.99, "direction %d" % d)


func _scan_pick(geo, p: Vector2) -> Variant:
	# Front-most first, top face then walls, as IsoMapGeometry.pick does.
	for i in range(geo.order.size() - 1, -1, -1):
		var c: Vector2i = geo.order[i]
		if Geometry2D.is_point_in_polygon(p, geo.tops[c]):
			return c
		for w in geo.walls[c]:
			if Geometry2D.is_point_in_polygon(p, w):
				return c
	return null
