extends "res://tests/test_case.gd"
## Map feedback (Arlo, Dec 14): city models grow with population, a ripple runs
## when a city is founded or grows, rivers open into the sea through an
## estuary, swamps sit level with the land, deserts have dune tiles, and a light
## end-of-turn cue that is gentler than the season change.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const TileArt = preload("res://src/view/tile_art.gd")
const MapView = preload("res://src/view/map_view.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")


func _view() -> MapView:
	return MapView.new()


func test_city_models_grow_with_population() -> void:
	var view := _view()
	var steps: Array = MapView.load_view_config()["city_tiers"]["population"]
	check_eq(view.city_tier(5.0), 1, "a new city (5 people) is a hamlet")
	check_eq(view.city_tier(float(steps[1]) - 0.1), 1)
	check_eq(view.city_tier(float(steps[1])), 2)
	check_eq(view.city_tier(float(steps[2])), 3)
	check_eq(view.city_tier(float(steps[3]) + 50.0), 4)
	var last := 0
	for p in range(0, 60):
		var t := view.city_tier(float(p))
		check(t >= last, "never shrinks as it grows (%d people)" % p)
		last = t
	for tier in [1, 2, 3, 4]:
		check_eq(view.city_sprite_kind(tier), "city_%d" % tier)
	view.free()


func test_ripple_settings_are_gentle() -> void:
	var rc: Dictionary = MapView.load_view_config()["city_ripple"]
	check(int(rc["radius"]) >= 1 and int(rc["radius"]) <= 5, "a few rings")
	check(float(rc["amplitude"]) > 0.0 and float(rc["amplitude"]) <= 0.25, "a small lift")
	var layer := MapView.RippleLayer.new()
	layer.radius = int(rc["radius"])
	layer.speed = float(rc["speed"])
	layer.tile_time = float(rc["tile_time"])
	check(layer.duration() < 2.0, "over in under 2 seconds (%.2f)" % layer.duration())
	layer.ripples.append({"t": 0.0, "tiles": []})
	check(layer.busy(), "running")
	layer.step(layer.duration() + 0.01)
	check(not layer.busy(), "finished")
	layer.free()


func test_end_of_turn_cue_is_lighter_than_the_season_change() -> void:
	var cfg := MapView.load_view_config()
	var turn: Dictionary = cfg["turn_transition"]
	var season: Dictionary = cfg["season_transition"]
	check(float(turn["darken"]) < float(season.get("darken", 0.35)), "dims less")
	var turn_time := float(turn["fade_in"]) + float(turn["hold"]) + float(turn["fade_out"])
	var season_time := float(season.get("blur_in", 0.45)) + float(season.get("title_hold", 2.4)) + float(season.get("title_fade", 0.6))
	check(turn_time < season_time, "shorter (%.2f s against %.2f s)" % [turn_time, season_time])
	check(int(turn["title_px"]) < int(season.get("title_px", 54)), "smaller title")


## A strip: land to the east, a river running west into a coast tile, open sea.
func _river_state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(10, 3, 1)
	for x in 8:
		var terrain := "grassland"
		if x == 0:
			terrain = "ocean"
		elif x == 1:
			terrain = "coast"
		elif x <= 4:
			terrain = "river"
		map.add_tile(Tile.new(Vector2i(x, 0), terrain))
	return GameState.new(data, map)


func test_river_mouths_drop_to_the_water() -> void:
	var view := _view()
	view.state = _river_state()
	var data := view.state.data
	check_eq(view.river_mouth(Vector2i(2, 0)), "coast", "the river tile next to the coast is a mouth")
	check_eq(view.river_mouth(Vector2i(3, 0)), "", "the next one up is not")
	check_eq(view.river_mouth(Vector2i(5, 0)), "", "land is not")
	check_eq(view.draw_elevation(Vector2i(2, 0)), data.terrain_elevation("coast"), "the mouth sits at the water")
	var bank := float(MapView.load_view_config()["river_mouth"]["bank_height"])
	var falls: Dictionary = MapView.load_view_config()["river_falls"]
	var flat := float(falls["flat_level"])
	var feeder := maxf(data.terrain_elevation("coast") + bank + float(falls["mouth_drop"]), flat)
	check_eq(view.draw_elevation(Vector2i(3, 0)), feeder, "the river behind sits a step above the estuary's banks")
	check(view.draw_elevation(Vector2i(3, 0)) - (data.terrain_elevation("coast") + bank) >= float(falls["min_drop"]) - 0.001, "so it falls into the mouth")
	check_eq(view.draw_elevation(Vector2i(4, 0)), flat, "farther up it runs level with the land")
	check_eq(view.draw_elevation(Vector2i(6, 0)), data.terrain_elevation("grassland"))
	view.free()


func test_river_mouth_sides() -> void:
	var view := _view()
	view.state = _river_state()
	# One row: the river runs east-west; north and south of it is off the map.
	var sides := view.mouth_sides(Vector2i(2, 0))
	check_eq(int(sides["river"]), 0, "the river comes in from the east (direction 0)")
	check_eq(int(sides["water"]) & (1 << 3), 1 << 3, "the coast to the west is water")
	check_eq(int(sides["water"]) & 1, 0, "the river side is not water")
	var bake: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tools/kaykit_bake.json"))
	check_eq(float(MapView.load_view_config()["river_mouth"]["bank_height"]), float(bake["shores"]["estuary"]["bank_height"]), "view and bake agree on the bank height")
	view.free()


func test_every_river_mouth_has_a_tile() -> void:
	var art := TileArt.new(MapView.load_view_config())
	var count := 0
	for water in range(1, 63):
		for river in 6:
			if water & (1 << river):
				continue
			count += 1
			var name := art.estuary_sprite(water, river)
			check(name != "", "a river mouth tile for water sides %d, river side %d" % [water, river])
			check(art.sprites.has(name), "%s is in the atlas" % name)
			check(art.estuary_sprite(water, river, true) != "", "a winter river mouth for %d/%d" % [water, river])
	check_eq(count, 186, "every coast shape with a river coming in from a land side")


## A river running down the screen (direction 5) from a spring under two
## mountains, through a mountain pass (x 1 and 3, rows 1-2), out onto the
## grassland and into the coast at row 7.
func _falls_state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(6, 9, 1)
	for y in 9:
		for x in 6:
			var terrain := "grassland"
			if y == 8:
				terrain = "ocean"
			elif y == 7:
				terrain = "coast"
			elif x == 2 and y >= 1:
				terrain = "river"
			elif y == 0 and (x == 2 or x == 3):
				terrain = "mountains"
			elif (x == 1 or x == 3) and y <= 2:
				terrain = "mountains"
			map.add_tile(Tile.new(Vector2i(x, y), terrain))
	return GameState.new(data, map)


func test_rivers_step_down_out_of_the_mountains() -> void:
	var view := _view()
	view.state = _falls_state()
	view._plan_rivers()
	var cfg: Dictionary = MapView.load_view_config()["river_falls"]
	var data := view.state.data
	var bank := float(MapView.load_view_config()["river_mouth"]["bank_height"])
	check_eq(view.draw_elevation(Vector2i(2, 2)), float(cfg["mountain_level"]), "a river in a mountain pass runs high")
	check_eq(view.draw_elevation(Vector2i(2, 1)), float(cfg["mountain_level"]))
	var flat := float(cfg["flat_level"])
	check_eq(view.draw_elevation(Vector2i(2, 4)), flat, "out on the grassland it runs level with the land")
	check_eq(view.draw_elevation(Vector2i(2, 6)), data.terrain_elevation("coast"), "the mouth still sits at the water")
	check_eq(view.draw_elevation(Vector2i(2, 5)), maxf(data.terrain_elevation("coast") + bank + float(cfg["mouth_drop"]), flat), "and the tile behind it a step above the estuary's banks")
	var falls := view.river_falls_at(Vector2i(2, 2))
	check_eq(falls.size(), 1, "a waterfall where the river leaves the pass")
	if falls.size() == 1:
		check_eq(int(falls[0][0]), 5, "down the wall facing the river below")
		var drop := float(cfg["mountain_level"]) - flat
		check(absf(float(falls[0][1]) - drop * view.geometry.height_unit) < 0.01, "as tall as the step")
	check(view.river_foam_at(Vector2i(2, 3)).has(2), "foam where it lands")
	check(view.river_falls_at(Vector2i(2, 4)).is_empty(), "no waterfall on the flat")
	var into_mouth := view.river_falls_at(Vector2i(2, 5))
	check_eq(into_mouth.size(), 1, "and a small one down into the river mouth")
	if into_mouth.size() == 1:
		check_eq(int(into_mouth[0][0]), 5, "facing the mouth below it")
		var mouth_drop := view.draw_elevation(Vector2i(2, 5)) - data.terrain_elevation("coast") - bank
		check(absf(float(into_mouth[0][1]) - mouth_drop * view.geometry.height_unit) < 0.01, "as tall as the step to the estuary banks")
	view.free()


func test_a_river_starts_with_a_waterfall_off_the_mountain() -> void:
	var view := _view()
	view.state = _falls_state()
	view._plan_rivers()
	var spring := view.river_falls_at(Vector2i(3, 0))
	spring.append_array(view.river_falls_at(Vector2i(2, 0)))
	check_eq(spring.size(), 1, "one waterfall down a mountain behind the river's first tile")
	if spring.size() == 1:
		check([4, 5].has(int(spring[0][0])), "on a wall facing the viewer")
	check(not view.river_foam_at(Vector2i(2, 1)).is_empty(), "with foam on the river below it")
	view.free()


func test_falls_on_a_real_map() -> void:
	var data := GameData.new()
	var view := _view()
	view.state = GameSetup.start(data, MapGenerator.generate(data, 3))
	view._plan_rivers()
	var cfg: Dictionary = MapView.load_view_config()["river_falls"]
	var falls := 0
	for c in view.state.map.tiles.keys():
		for f in view.river_falls_at(c):
			falls += 1
			check(float(f[1]) >= float(cfg["min_drop"]) * view.geometry.height_unit - 0.01, "every waterfall is a real drop")
			check([4, 5].has(int(f[0])), "and faces the viewer")
		var tile = view.state.map.get_tile(c)
		if tile.terrain == "river" and view.river_mouth(c) == "" and view._feeds_mouth(c):
			# At its base height, or lower on the way down from a lake.
			check(view.draw_elevation(c) <= view._river_base_elevation(c) + 0.001, "rivers never rise into their mouths")
		if tile.terrain == "lake":
			check(view.draw_elevation(c) > data.terrain_elevation("ocean"), "inland lakes sit above the sea")
	check(falls > 0, "the generated map has waterfalls (%d)" % falls)
	view.free()


func test_swamp_sits_level_with_the_land() -> void:
	var data := GameData.new()
	check_eq(data.terrain_elevation("swamp"), data.terrain_elevation("grassland"))


func test_deserts_and_swamps_have_their_own_tiles() -> void:
	var art := TileArt.new(MapView.load_view_config())
	for c in [Vector2i(0, 0), Vector2i(1, 0)]:
		check(art.terrain_sprite("desert", c, false).begins_with("desert_"), "dunes in summer")
		check(art.terrain_sprite("desert", c, true).begins_with("desert_"), "dunes in winter (no snow on the sand)")
		check(not art.terrain_sprite("desert", c, true).ends_with("@winter"), "deserts get no snow")
		check(art.terrain_sprite("swamp", c, true).ends_with("@winter"), "swamps freeze in winter")


func test_the_capital_does_not_start_in_the_dunes() -> void:
	var data := GameData.new()
	var max_desert := int(data.econ("city_site_max_desert"))
	for map_seed in [0, 7, 42]:
		var state := GameSetup.start(data, MapGenerator.generate(data, map_seed))
		var cap := state.cities[0]
		var dry := 0
		for c in Hex.within(cap.coord, int(data.econ("city_claim_radius"))):
			var t := state.map.get_tile(c)
			if t != null and t.terrain == "desert":
				dry += 1
		check(dry <= max_desert, "seed %d: %d desert tiles by the capital" % [map_seed, dry])


## A lake along the top row; a river runs up into it at x=2, and another
## runs west into a lake column at x=0 along row 4.
func _lake_state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(7, 7, 1)
	for y in 7:
		for x in 7:
			var terrain := "grassland"
			if y == 0 or x == 0:
				terrain = "lake"
			elif x == 2 and y <= 3:
				terrain = "river"
			elif y == 5 and x >= 1:
				terrain = "river"
			map.add_tile(Tile.new(Vector2i(x, y), terrain))
	return GameState.new(data, map)


func test_rivers_fall_into_lakes_out_of_sight_too() -> void:
	var view := _view()
	view.state = _lake_state()
	view._plan_rivers()
	var data := view.state.data
	var bank := float(MapView.load_view_config()["river_mouth"]["bank_height"])
	check_eq(view.river_mouth(Vector2i(2, 1)), "lake", "the river tile next to the lake is a mouth")
	check(view.draw_elevation(Vector2i(2, 2)) > data.terrain_elevation("lake") + bank, "the tile behind it sits above the banks")
	# The river runs away from the camera into the lake (north-west side),
	# so the drop is hidden behind the tile: white water runs to that edge.
	check(view.river_falls_at(Vector2i(2, 2)).is_empty(), "no wall to pour down on the far side")
	var rapids := view.river_rapids_at(Vector2i(2, 2))
	check_eq(rapids.size(), 1, "white water toward the hidden drop")
	if rapids.size() == 1:
		check_eq(int(rapids[0][0]), 2, "on the side facing the lake mouth")
		check(bool(rapids[0][1]), "running out to the edge")
	view.free()


func test_a_river_pours_sideways_into_a_lake() -> void:
	var view := _view()
	view.state = _lake_state()
	view._plan_rivers()
	check_eq(view.river_mouth(Vector2i(1, 5)), "lake", "the river tile beside the lake column is a mouth")
	var rapids := view.river_rapids_at(Vector2i(1, 5))
	check_eq(rapids.size(), 1, "white water pours onto the mouth from the side")
	if rapids.size() == 1:
		check_eq(int(rapids[0][0]), 0, "from the east, where the river comes in")
		check(not bool(rapids[0][1]), "landing on the lower tile")
	check(view.river_foam_at(Vector2i(1, 5)).has(0), "with foam where it lands")
	view.free()


func test_no_single_tile_lakes() -> void:
	var data := GameData.new()
	for seed in [3, 11]:
		var map := MapGenerator.generate(data, seed)
		var lone := 0
		var lakes := 0
		for c in map.tiles:
			if map.get_tile(c).terrain != "lake":
				continue
			lakes += 1
			var alone := true
			for d in 6:
				var nt = map.get_tile(c + Hex.DIRECTIONS[d])
				if nt != null and nt.terrain == "lake":
					alone = false
			if alone:
				lone += 1
		check(lakes > 0, "seed %d still has lakes" % seed)
		check_eq(lone, 0, "seed %d has no lake on its own" % seed)


func test_lakes_are_at_least_two_wide() -> void:
	var data := GameData.new()
	for seed in [3, 11, 27]:
		var map := MapGenerator.generate(data, seed)
		var assigned := {}
		for c in map.tiles:
			assigned[c] = map.get_tile(c).terrain
		var lakes := 0
		var thin := 0
		for c in assigned:
			if assigned[c] != "lake":
				continue
			lakes += 1
			if MapGenerator._lake_is_thin(c, assigned):
				thin += 1
		check(lakes > 0, "seed %d still has lakes" % seed)
		check_eq(thin, 0, "seed %d has no one-wide lake or neck" % seed)
		var strips := 0
		var seen := {}
		for c in assigned:
			if assigned[c] != "lake" or seen.has(c):
				continue
			var body := MapGenerator._flood(c, assigned, "lake")
			var basin := false
			for g in body:
				seen[g] = true
				var ringed := true
				for nb in Hex.neighbors(g):
					if assigned.get(nb, "") != "lake":
						ringed = false
				if ringed:
					basin = true
			if not basin and not MapGenerator._is_pond(body, assigned):
				strips += 1
		check_eq(strips, 0, "seed %d has only basins and ponds, no strips" % seed)


func test_lakes_are_basins_and_thin_arms_become_land() -> void:
	var coords: Array[Vector2i] = []
	var assigned := {}
	var elev := {}
	for q in range(-8, 9):
		for r in range(-8, 9):
			var c := Vector2i(q, r)
			coords.append(c)
			assigned[c] = "grassland"
			elev[c] = 0.5
	# A basin: a tile ringed by lake, plus a two-row arm running east from it.
	var centre := Vector2i(-4, 0)
	assigned[centre] = "lake"
	elev[centre] = 0.1
	for nb in Hex.neighbors(centre):
		assigned[nb] = "lake"
		elev[nb] = 0.1
	var arm: Array[Vector2i] = []
	for q in range(-2, 4):
		arm.append(Vector2i(q, 0))
		arm.append(Vector2i(q, -1))
	for c in arm:
		assigned[c] = "lake"
		elev[c] = 0.1
	# A small pond of three tiles away from it all.
	var pond: Array[Vector2i] = [Vector2i(2, 5), Vector2i(3, 5), Vector2i(2, 6)]
	for c in pond:
		assigned[c] = "lake"
	MapGenerator._shape_lakes(coords, assigned, elev)
	check_eq(assigned[centre], "lake", "the basin stays a lake")
	for nb in Hex.neighbors(centre):
		check_eq(assigned[nb], "lake", "the basin's rim %s stays a lake" % str(nb))
	var arm_left := 0
	for c in arm:
		if assigned[c] == "lake":
			arm_left += 1
	check_eq(arm_left, 0, "the thin arm is no longer lake")
	check_eq(assigned[Vector2i(0, 0)], "grassland", "the arm is low land for a river")
	check(float(elev[Vector2i(0, 0)]) <= 0.1, "and stays as low as the old lake bed")
	for c in pond:
		check_eq(assigned[c], "lake", "the compact pond stays")


func test_a_thin_sea_inlet_becomes_a_river_valley() -> void:
	var coords: Array[Vector2i] = []
	var assigned := {}
	var elev := {}
	for q in range(-8, 9):
		for r in range(-8, 9):
			var c := Vector2i(q, r)
			coords.append(c)
			assigned[c] = "ocean" if q <= -3 else "grassland"
			elev[c] = -1.0 if q <= -3 else 0.5
	for r in range(-8, 9):
		assigned[Vector2i(-3, r)] = "coast"
	# A one-wide arm of sea winding four tiles into the land.
	var arm: Array[Vector2i] = [Vector2i(-2, 0), Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, -1)]
	for c in arm:
		assigned[c] = "coast"
		elev[c] = -1.0
	var starts := MapGenerator._shape_inlets(coords, assigned, elev)
	for c in arm:
		check(not ["ocean", "coast"].has(assigned[c]), "the arm tile %s is land now" % str(c))
		check(float(elev[c]) < 0.5, "and lower than the land around it")
	check_eq(starts.size(), 1, "one river starts in the old arm")
	if starts.size() == 1:
		check_eq(starts[0], Vector2i(1, -1), "at its far end")
	check_eq(assigned[Vector2i(-6, 0)], "ocean", "open sea stays")
	check_eq(assigned[Vector2i(-3, 0)], "coast", "the sea beside the old arm is coast")


func _mist_vertices(view: MapView, season: String) -> int:
	var coords: Array[Vector2i] = []
	for c in view.geometry.order:
		coords.append(c)
	var mesh := view._build_band_mesh(coords, season)
	var count := 0
	for s in mesh.get_surface_count():
		var uvs: PackedVector2Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_TEX_UV]
		for uv in uvs:
			if uv.x > 8.5:
				count += 1
	return count


func test_mist_over_the_falls_but_not_in_winter() -> void:
	var view := _view()
	view.state = _falls_state()
	view._plan_rivers()
	view.geometry.build(view.state.map.tiles.keys(), view.draw_elevation)
	var clouds := _mist_vertices(view, "spring")
	check(clouds > 0, "mist hangs over the waterfalls")
	check_eq(clouds % 6, 0, "each cloud is a whole quad")
	check_eq(_mist_vertices(view, "winter"), 0, "the falls freeze in winter, so no mist")
	view.free()


## A lake up in the hills with a river running from it down to the sea.
func _hill_lake_state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(7, 10, 1)
	for y in 10:
		for x in 7:
			var terrain := "grassland"
			if y == 9:
				terrain = "ocean"
			elif y == 8:
				terrain = "coast"
			elif y == 1 and (x == 2 or x == 3):
				terrain = "lake"
			elif x == 2 and y >= 2:
				terrain = "river"
			elif y <= 3:
				terrain = "hills"
			map.add_tile(Tile.new(Vector2i(x, y), terrain))
	return GameState.new(data, map)


func test_a_hill_lake_sits_high_and_its_river_runs_down() -> void:
	var view := _view()
	view.state = _hill_lake_state()
	view._plan_rivers()
	var data := view.state.data
	var cfg: Dictionary = MapView.load_view_config()
	var below := float(cfg["lakes"]["below_land"])
	var lake := view.draw_elevation(Vector2i(2, 1))
	check_eq(lake, data.terrain_elevation("hills") - below, "the lake sits just under the hills around it")
	check_eq(view.draw_elevation(Vector2i(3, 1)), lake, "the whole lake at one height")
	check(lake > data.terrain_elevation("ocean") + 1.0, "well above the sea")
	check_eq(view.river_mouth(Vector2i(2, 2)), "lake", "the river leaves the lake through a river mouth")
	check_eq(view.mouth_water_level(Vector2i(2, 2)), lake, "at the lake's level")
	var bake: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tools/kaykit_bake.json"))
	check_eq(below, float(bake["shores"]["lake"]["land_height"]), "view and bake agree on the lake beach")
	check_eq(view.mouth_bank(Vector2i(2, 2)), float(bake["shores"]["lake"]["bank_height"]), "and on the lake mouth's banks")
	var top := lake + view.mouth_bank(Vector2i(2, 2))
	for y in range(3, 8):
		var h := view.draw_elevation(Vector2i(2, y))
		check(h <= top + 0.001, "the river never climbs on its way to the sea (row %d)" % y)
		top = h
	check(view.draw_elevation(Vector2i(2, 7)) < lake + view.mouth_bank(Vector2i(2, 2)), "and ends lower than it started")
	view.free()


func test_lake_shores_have_their_own_low_tiles() -> void:
	var art := TileArt.new(MapView.load_view_config())
	var sea := art.coast_sprite(7)
	var lake := art.coast_sprite(7, true)
	check(sea != "" and lake != "", "both kinds of shore are baked")
	check(lake != sea, "lakes use the low-beach tiles")
	check(art.is_shore(lake), "and they count as shore tiles")
	check(art.estuary_sprite(7, 4, false, true) != art.estuary_sprite(7, 4), "lake river mouths too")
	check(art.estuary_sprite(7, 4, true, true).ends_with("@winter"), "with a winter version")


## The season flip cuts the tiles out of the band meshes already built, so
## each tile's vertex range has to cover the band exactly, in order.
func test_flip_cards_slice_the_band_meshes() -> void:
	var view := _view()
	view.state = _falls_state()
	view._plan_rivers()
	view.geometry.build(view.state.map.tiles.keys(), view.draw_elevation)
	var coords: Array[Vector2i] = []
	for c in view.geometry.order:
		coords.append(c)
	var ranges := {}
	var mesh := view._build_band_mesh(coords, "spring", ranges)
	var arrays: Array = mesh.surface_get_arrays(0)
	var total: int = (arrays[Mesh.ARRAY_VERTEX] as PackedVector2Array).size()
	check_eq(ranges.size(), coords.size(), "every tile has a range")
	var at := 0
	for c in coords:
		var r: Vector2i = ranges[c]
		check_eq(r.x, at, "ranges follow on with no gaps")
		check(r.y > r.x, "and are not empty")
		at = r.y
	check_eq(at, total, "and end at the last vertex")
	var band_of := {}
	for c in coords:
		band_of[c] = 0
	var one: Array[Vector2i] = [coords[3]]
	var cut: ArrayMesh = view._slice_mesh(one, band_of, {0: [arrays, ranges]})
	var alone := view._build_band_mesh(one, "spring")
	check_eq(cut.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], alone.surface_get_arrays(0)[Mesh.ARRAY_VERTEX],
		"a cut-out tile matches the same tile built alone")
	view.free()


## Citizens tab (Arlo, Dec 17): one icon per whole unit a tile makes, at
## least one for any yield, never more than the cap.
func test_citizen_view_icons_follow_the_yield() -> void:
	check_eq(MapView.citizen_icons({"food": 2.0, "wood": 1.0}, 8), ["food", "food", "wood"] as Array[String])
	check_eq(MapView.citizen_icons({"gold": 0.5}, 8), ["gold"] as Array[String], "a little still shows")
	check_eq(MapView.citizen_icons({"food": 0.0}, 8).size(), 0, "nothing made, no icons")
	check_eq(MapView.citizen_icons({"food": 6.0, "stone": 5.0}, 8).size(), 8, "capped")
	var cfg: Dictionary = MapView.load_view_config()["citizen_view"]
	check(int(cfg["max_icons"]) >= 4 and int(cfg["per_row"]) >= 2, "room for a few icons")


func test_swamp_fx_config_is_sane() -> void:
	var cfg: Dictionary = MapView.load_view_config()["swamp_fx"]
	check(float(cfg["fog_alpha"]) > 0.0 and float(cfg["fog_alpha"]) <= 1.0, "fog shows but isn't solid")
	check(float(cfg["winter_fog"]) >= 0.0 and float(cfg["winter_fog"]) <= 1.0, "winter fog is a share")
	check(float(cfg["bubble_speed"]) > 0.0, "bubbles move")
	var pools: Dictionary = cfg["pools"]
	check(pools.has("swamp_a") and pools.has("swamp_b"), "both swamp tiles have pools")
	for key in pools:
		for p in pools[key]:
			var pos := Vector2(float(p[0]), float(p[1]))
			check(pos.length() + float(p[2]) < 1.0, "%s pool stays on the tile" % key)
