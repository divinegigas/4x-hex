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
	check_eq(view.draw_elevation(Vector2i(3, 0)), data.terrain_elevation("coast") + bank, "the river behind meets the estuary's banks")
	check(absf(view.draw_elevation(Vector2i(3, 0)) - data.terrain_elevation("river")) < 0.2, "so it barely steps from the river above it")
	check_eq(view.draw_elevation(Vector2i(4, 0)), data.terrain_elevation("river"), "farther up is unchanged")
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
	check_eq(view.draw_elevation(Vector2i(2, 4)), data.terrain_elevation("river"), "out on the grassland it runs at the usual height")
	check_eq(view.draw_elevation(Vector2i(2, 6)), data.terrain_elevation("coast"), "the mouth still sits at the water")
	check_eq(view.draw_elevation(Vector2i(2, 5)), data.terrain_elevation("coast") + bank, "and the tile behind it at the estuary's banks")
	var falls := view.river_falls_at(Vector2i(2, 2))
	check_eq(falls.size(), 1, "a waterfall where the river leaves the pass")
	if falls.size() == 1:
		check_eq(int(falls[0][0]), 5, "down the wall facing the river below")
		var drop := float(cfg["mountain_level"]) - data.terrain_elevation("river")
		check(absf(float(falls[0][1]) - drop * view.geometry.height_unit) < 0.01, "as tall as the step")
	check(view.river_foam_at(Vector2i(2, 3)).has(2), "foam where it lands")
	check(view.river_falls_at(Vector2i(2, 4)).is_empty(), "no waterfall on the flat")
	check(view.river_falls_at(Vector2i(2, 5)).is_empty(), "none into the river mouth")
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
			check_eq(view.draw_elevation(c), view._river_base_elevation(c), "rivers still meet their mouths without a step")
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
