extends "res://tests/test_case.gd"
## Main menu and new game setup (Dec 17, src/sim/game_options.gd): choices made
## valid, the per-game data copy (map size, rivals, city states, savages), a
## started game following them, the map preview picture, the end of round in
## steps, and the idle-unit prompt (GameState.idle_units, skip, hold).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const GameOptions = preload("res://src/sim/game_options.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Rivals = preload("res://src/sim/rivals.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Savages = preload("res://src/sim/savages.gd")
const MapThumbnail = preload("res://src/view/map_thumbnail.gd")

var _data: GameData


func _d() -> GameData:
	if _data == null:
		_data = GameData.new()
	return _data


func test_new_game_data_loads_clean() -> void:
	var data := _d()
	check(data.errors.is_empty(), "data errors: %s" % ", ".join(data.errors))
	check(not data.new_game.is_empty(), "new_game.json loaded")


func test_defaults_are_the_usual_game() -> void:
	var data := _d()
	var o := GameOptions.defaults(data)
	check_eq(o["map_type"], "continents")
	check_eq(o["map_size"], "large")
	check_eq(o["rivals"], 3)
	check_eq(o["city_states"], 6)
	check_eq(o["savages"], "normal")
	# The usual size is setup.json's map, so the default game is the same as before.
	var g = GameOptions.apply(data, o)
	check_eq(g.setup["map_width"], data.setup["map_width"])
	check_eq(g.setup["map_height"], data.setup["map_height"])
	check_eq(g.setup["savage_spawn_tiles"], data.setup["savage_spawn_tiles"])
	check_eq(g.rivals["setup"]["min_spacing"], data.rivals["setup"]["min_spacing"])
	check_eq(g.savages["spawn_every"], data.savages["spawn_every"])


func test_bad_choices_fall_back_or_clamp() -> void:
	var data := _d()
	var o := GameOptions.normalized(data, {"map_type": "nowhere", "map_size": "vast", "rivals": 99, "city_states": -4, "savages": "dragons", "seed": -5})
	check_eq(o["map_type"], "continents")
	check_eq(o["map_size"], "large")
	check_eq(o["rivals"], GameOptions.rival_range(data).y)
	check_eq(o["city_states"], 0)
	check_eq(o["savages"], "normal")
	check_eq(o["seed"], 0)
	check_eq(GameOptions.rival_range(data).y, mini(int(data.new_game["rivals"]["max"]), (data.rivals["races"] as Array).size()), "one rival per race")


func test_apply_leaves_the_loaded_data_alone() -> void:
	var data := _d()
	var before_tiles := int(data.setup["savage_spawn_tiles"])
	var before_count := int(data.rivals["setup"]["count"])
	var g = GameOptions.apply(data, {"map_size": "small", "rivals": 1, "city_states": 2, "savages": "swarming"})
	check(g != data, "a copy")
	check_eq(int(data.setup["savage_spawn_tiles"]), before_tiles)
	check_eq(int(data.rivals["setup"]["count"]), before_count)
	check_eq(int(g.rivals["setup"]["count"]), 1)
	check_eq(int(g.city_states["setup"]["count"]), 2)
	check(g.terrains == data.terrains, "untouched tables are shared")


func test_map_size_scales_lairs_and_spacing() -> void:
	var data := _d()
	var small = GameOptions.apply(data, {"map_size": "small"})
	var huge = GameOptions.apply(data, {"map_size": "huge"})
	check_eq(small.setup["map_width"], 120)
	check_eq(small.setup["map_height"], 82)
	check_eq(huge.setup["map_width"], 234)
	check(int(small.setup["savage_spawn_tiles"]) < int(data.setup["savage_spawn_tiles"]), "fewer lairs on a small map")
	check(int(huge.setup["savage_spawn_tiles"]) > int(data.setup["savage_spawn_tiles"]), "more lairs on a huge map")
	check(int(small.rivals["setup"]["min_spacing"]) < int(data.rivals["setup"]["min_spacing"]), "rivals closer on a small map")
	check(int(small.city_states["setup"]["min_spacing"]) < int(data.city_states["setup"]["min_spacing"]), "city states closer on a small map")


func test_savage_levels_order() -> void:
	var data := _d()
	var few = GameOptions.apply(data, {"savages": "few"})
	var normal = GameOptions.apply(data, {"savages": "normal"})
	var many = GameOptions.apply(data, {"savages": "many"})
	var none = GameOptions.apply(data, {"savages": "none"})
	check(int(few.setup["savage_spawn_tiles"]) < int(normal.setup["savage_spawn_tiles"]), "few lairs")
	check(int(many.setup["savage_spawn_tiles"]) > int(normal.setup["savage_spawn_tiles"]), "many lairs")
	check(int(few.savages["spawn_every"]) > int(normal.savages["spawn_every"]), "few: longer between bands")
	check(int(many.savages["spawn_every"]) < int(normal.savages["spawn_every"]), "many: shorter between bands")
	check(int(few.savages["first_spawn_round"]) > int(normal.savages["first_spawn_round"]), "few: later first band")
	check(int(many.savages["max_bands"]) > int(normal.savages["max_bands"]), "many: more bands at once")
	check_eq(int(none.setup["savage_spawn_tiles"]), 0)
	check_eq(int(none.savages["max_bands"]), 0)


func test_start_follows_the_choices() -> void:
	var data := _d()
	var state = GameOptions.start(data, {"map_size": "small", "seed": 77, "rivals": 2, "city_states": 3, "savages": "few"})
	check_eq(state.map.width, 120)
	check_eq(state.map.height, 82)
	check_eq(state.map.map_seed, 77)
	check_eq(Rivals.all(state).size(), 2)
	check_eq(state.factions.filter(func(f) -> bool: return f.is_city_state).size(), 3)
	check_eq(state.game_options["seed"], 77)
	check_eq(state.game_options["savages"], "few")
	check(state.cities.size() == 1 + 2 + 3, "a capital each: %d" % state.cities.size())
	for _i in 3:
		state.end_round()
	check_eq(state.round_number, 4)


func test_no_rivals_no_city_states_no_savages() -> void:
	var data := _d()
	var state = GameOptions.start(data, {"map_size": "small", "seed": 5, "rivals": 0, "city_states": 0, "savages": "none"})
	check_eq(Rivals.all(state).size(), 0)
	check_eq(state.factions.filter(func(f) -> bool: return f.is_city_state).size(), 0)
	check_eq(Savages.lairs(state).size(), 0)
	check_eq(state.cities.size(), 1)
	for _i in 2:
		state.end_round()
	check_eq(Savages.bands(state).size(), 0)


func test_start_reuses_a_previewed_map() -> void:
	var data := _d()
	var opts := {"map_size": "small", "seed": 31, "rivals": 0, "city_states": 1}
	var g = GameOptions.apply(data, opts)
	var map = GameOptions.generate_map(g, 31)
	var state = GameOptions.start(data, opts, map)
	check(state.map == map, "the preview's map is the game's map")
	check_eq(state.data.setup["map_width"], 120)


func test_same_seed_same_map() -> void:
	var data := _d()
	var g = GameOptions.apply(data, {"map_size": "small", "map_type": "islands"})
	var a = GameOptions.generate_map(g, 1234)
	var b = GameOptions.generate_map(g, 1234)
	var same := true
	for c in a.tiles:
		if not b.tiles.has(c) or b.tiles[c].terrain != a.tiles[c].terrain:
			same = false
			break
	check(same, "same seed and choices draw the same map")


func test_summary_reads_the_choices() -> void:
	var data := _d()
	var s := GameOptions.summary(data, {"map_size": "small", "rivals": 1, "city_states": 0, "savages": "none"})
	check(s.contains("Small"), s)
	check(s.contains("1 rival"), s)
	check(s.contains("no city states"), s)
	check(s.contains("no savages"), s)


func test_thumbnail_paints_terrain_and_lairs() -> void:
	var data := _d()
	var map := HexMap.new(4, 3, 1)
	for row in 3:
		for col in 4:
			map.add_tile(Tile.new(Hex.offset_to_axial(col, row), "grassland"))
	var lair := Hex.offset_to_axial(2, 1)
	map.get_tile(lair).savage_spawn = true
	var img := MapThumbnail.image(data, map, "summer", 4)
	check_eq(img.get_width(), 4 * 4 + 2)
	check_eq(img.get_height(), 12)
	check(img.get_pixel(1, 1).is_equal_approx(data.terrain_color("grassland", "summer")), "grass colour")
	# Row 1 is shifted half a tile: column 2 starts at x 10.
	check(img.get_pixel(11, 5).is_equal_approx(MapThumbnail.LAIR_COLOR), "lair dot")
	check_eq(img.get_pixel(0, 5).a, 0.0, "the half-tile gap on an odd row")


## A small open map with the player's capital and a settler and an engineer.
func _tiny() -> GameState:
	var data := _d()
	var map := HexMap.new(30, 30, 3)
	for c in Hex.within(Vector2i.ZERO, 8):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.spawn_unit(f.id, "settler", Vector2i(1, 0))
	state.spawn_unit(f.id, "engineer", Vector2i(-1, 0))
	for u in state.units:
		u.moves_left = state.unit_max_moves(u)
	return state


func test_idle_units_skip_and_hold() -> void:
	var state := _tiny()
	var settler = state.units[0]
	var engineer = state.units[1]
	check_eq(state.idle_units(0).size(), 2)
	state.skip_unit(settler)
	check_eq(state.idle_units(0), [engineer], "skipped for this round")
	state.hold_unit(engineer)
	check(state.idle_units(0).is_empty(), "held")
	state.end_round()
	check_eq(state.idle_units(0), [settler], "a skip lasts one round, a hold stays")
	check(state.move_unit(engineer, Vector2i(-2, 0)), "moves")
	check(not engineer.holding, "an order wakes a held piece")
	settler.moves_left = 0.0
	check(not state.idle_units(0).has(settler), "no moves left is not idle")


func test_end_round_steps_match_end_round() -> void:
	var data := _d()
	var opts := {"map_size": "small", "seed": 99, "rivals": 1, "city_states": 1, "savages": "normal"}
	var a = GameOptions.start(data, opts)
	var b = GameOptions.start(data, opts)
	for _i in 3:
		a.end_round()
		for step in b.end_round_steps():
			step.call()
	check_eq(b.round_number, a.round_number)
	check_eq(b.units.size(), a.units.size())
	check_eq(b.cities.size(), a.cities.size())
	check_eq(b.get_faction(0).treasury["gold"], a.get_faction(0).treasury["gold"])
	check_eq(b.cities[0].population, a.cities[0].population)


func test_menus_screen_builds_and_starts() -> void:
	var Menus = load("res://src/ui/menus.gd")
	var m = Menus.new(_d())
	m._ready()
	check_eq(m.screen, "main")
	check(not m._resume.visible, "no Resume before a game")
	check_eq(m._size_pick.item_count, GameOptions.size_ids(_d()).size())
	check_eq(m._rival_pick.item_count, GameOptions.rival_range(_d()).y + 1)
	check_eq(m._savage_pick.item_count, GameOptions.savage_ids(_d()).size())
	m.show_screen("new_game")
	m._set_opt("rivals", 1)
	m._set_opt("savages", "few")
	check(m._summary.text.contains("1 rival"), m._summary.text)
	var got := []
	m.start_requested.connect(func(o: Dictionary, map: Variant) -> void: got.append([o, map]))
	m._on_start()
	check_eq(got.size(), 1)
	if got.size() == 1:
		check_eq(got[0][0]["rivals"], 1)
		check_eq(got[0][0]["savages"], "few")
		check(got[0][1] == null, "no preview, so no map handed over")
	m.set_game_running(true)
	m.show_screen("main")
	check(m._resume.visible, "Resume once a game runs")
	m.free()


func test_turn_button_states() -> void:
	var TurnButton = load("res://src/ui/turn_button.gd")
	var tb = TurnButton.new()
	check_eq(tb.label_text(), "End turn")
	tb.set_idle_count(2)
	check_eq(tb.label_text(), "2 units waiting")
	tb.set_idle_count(1)
	check_eq(tb.label_text(), "1 unit waiting")
	tb.set_busy(true)
	check(tb.label_text() != "End turn" and not tb.label_text().contains("waiting"), "its own words while the others move")
	check_eq(tb._eyes.size(), 2, "two eye sockets from the baked art")
	tb.free()
