extends "res://tests/test_case.gd"
## City control range and border growth (Arlo, Dec 11; Dec 14): a city claims
## land 2 tiles out; with high morale every new person adds one tile to the
## border (not a whole ring), and a tile can be bought with gold. Growth never
## takes land someone else owns.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-7 grassland map with a capital at the centre that grows each round
## (plenty of food) at high morale.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(15, 15, 5)
	for c in Hex.within(Vector2i.ZERO, 7):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 10.0
	city.food = 50.0
	city.morale = 150.0
	state.sync_citizens(city)
	f.treasury = {"wood": 0.0, "stone": 0.0, "gold": 500.0}
	return state


func _claimed(state: GameState, city_id: int) -> int:
	var n := 0
	for c in state.map.tiles:
		if state.map.get_tile(c).city_id == city_id:
			n += 1
	return n


func test_border_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check_eq(data.border_value("high_morale"), 110.0)
	check_eq(data.border_value("population_per_hex"), 1.0)


func test_city_starts_with_control_range_two() -> void:
	var state := _state()
	var city := state.cities[0]
	check_eq(city.border_radius, 2)
	check_eq(_claimed(state, city.id), 19)


func test_developed_border_tile_yields_only_when_worked() -> void:
	var state := _state()
	var city := state.cities[0]
	var far := Vector2i(2, 0)
	check_eq(state.map.get_tile(far).city_id, city.id, "ring-2 tile is claimed")
	state.stop_working(city, far)
	state.map.get_tile(far).improvement = "mine"
	state.map.get_tile(far).terrain = "hills"
	var before: float = state.project_city(city)["base_production"]["stone"]
	check(not city.worked.has(far), "nobody works the mine yet")
	state.work_tile(city, far)
	var after: float = state.project_city(city)["base_production"]["stone"]
	check(after > before, "worked mine now yields (%.1f -> %.1f)" % [before, after])
	check_eq(state.project_city(city)["tiles_worked"], 11, "centre + 10 citizens")


func test_border_grows_one_tile_with_population_at_high_morale() -> void:
	var state := _state()
	var city := state.cities[0]
	city.border_progress = 0.9
	var grown_before := city.population
	state.end_round()
	var grown := city.population - grown_before
	check(grown > 0.1 and grown < 1.0, "city grew less than one person (%.2f)" % grown)
	check_eq(_claimed(state, city.id), 20, "one tile, not a ring")
	check_eq(city.border_radius, 3)
	check_eq(city.border_tiles_added, 1)
	check(city.border_progress < 1.0 and city.border_progress >= 0.0, "progress carried over")
	var news := state.last_round_events.filter(func(e) -> bool: return e["kind"] == "border")
	check_eq(news.size(), 1, "border event reported")
	if news.size() == 1:
		check_eq(Hex.distance(news[0]["coord"], Vector2i.ZERO), 3, "the new tile touches the border")
		check_eq(int(news[0]["claimed"]), 1)


func test_border_takes_the_nearest_then_best_tile() -> void:
	var state := _state()
	var city := state.cities[0]
	var rich := Vector2i(3, -1)
	state.map.get_tile(rich).terrain = "hills"
	# Dec 18: hills give the stone this city lacks, so they come first (borders.diversity).
	check_eq(state.next_border_tile(city), rich, "the missing stone first")
	state.grow_border(city)
	state.map.get_tile(Vector2i(-3, 1)).terrain = "forest"
	check_eq(state.next_border_tile(city), Vector2i(-3, 1), "then the missing wood")
	state.grow_border(city)
	var pick := state.next_border_tile(city)
	check_eq(Hex.distance(pick, Vector2i.ZERO), 3, "nearest ring first")
	# With wood and stone in hand, a tile the focus scores higher wins among the nearest.
	var best := pick
	for c in state.border_candidates(city):
		if Hex.distance(c, Vector2i.ZERO) == 3:
			check(state.tile_score(city, c) <= state.tile_score(city, best) + 0.0001, "%s beats the pick" % c)
	# Fill the rest of ring 3 tile by tile; only then does ring 4 start.
	for i in 16:
		check_eq(state.grow_border(city), 1)
	check_eq(_claimed(state, city.id), 37, "ring 3 full after 18 tiles")
	check_eq(city.border_radius, 3)
	state.grow_border(city)
	check_eq(city.border_radius, 4)


func test_every_new_person_counts_toward_the_next_tile() -> void:
	var state := _state()
	var city := state.cities[0]
	city.population = 10.0
	state.end_round()
	var grown := city.population - 10.0
	check_eq(_claimed(state, city.id), 19 + int(floor(grown)), "one tile per whole person")
	check(is_equal_approx(city.border_progress, grown - floor(grown)), "the rest carries over")


func test_no_growth_without_high_morale() -> void:
	var state := _state()
	var city := state.cities[0]
	city.morale = 100.0
	city.population = 5.0
	city.border_progress = 0.9
	state.end_round()
	check(city.population > 5.0, "city still grew")
	check_eq(_claimed(state, city.id), 19)
	check_eq(city.border_progress, 0.9, "growth at normal morale doesn't count")


func test_shrinking_does_not_move_border() -> void:
	var state := _state()
	var city := state.cities[0]
	city.food = 0.0
	city.rations = "extra"
	city.population = 40.0
	city.border_progress = 0.5
	state.end_round()
	check(city.starving, "city starved")
	check_eq(_claimed(state, city.id), 19)
	check_eq(city.border_progress, 0.5)


func test_growth_never_takes_another_citys_land() -> void:
	var state := _state()
	var first := state.cities[0]
	var other := state.found_city(0, Vector2i(4, 0), "Greyhollow")
	var theirs: Array[Vector2i] = []
	for c in state.map.tiles:
		if state.map.get_tile(c).city_id == other.id:
			theirs.append(c)
	for i in 40:
		state.grow_border(first)
	for c in theirs:
		check_eq(state.map.get_tile(c).city_id, other.id, "%s stays Greyhollow's" % c)


func test_border_stops_at_max_radius() -> void:
	var state := _state()
	var city := state.cities[0]
	var max_r := state.border_max_radius()
	var guard := 0
	while state.grow_border(city) > 0 and guard < 500:
		guard += 1
	check_eq(city.border_radius, max_r)
	check_eq(_claimed(state, city.id), 91, "every tile within the max claimed")
	check_eq(state.grow_border(city), -1, "no growth past max")
	for c in state.map.tiles:
		if state.map.get_tile(c).city_id == city.id:
			check(Hex.distance(c, Vector2i.ZERO) <= max_r, "%s inside the max" % c)
	city.border_progress = 0.9
	state.end_round()
	check(city.border_progress <= 1.0, "progress capped at max")
	check_eq(state.can_buy_border(city), "Border is at its widest (%d tiles)" % max_r)


func test_buy_border_with_gold() -> void:
	var state := _state()
	var city := state.cities[0]
	var f := state.get_faction(0)
	var cost := state.border_buy_cost(city)
	check_eq(cost, state.data.border_value("buy_gold_base"))
	check_eq(state.can_buy_border(city), "")
	check(state.buy_border(city), "bought a tile")
	check_eq(_claimed(state, city.id), 20, "one tile bought")
	check_eq(f.treasury["gold"], 500.0 - cost)
	check_eq(state.border_buy_cost(city), cost + state.data.border_value("buy_gold_per_hex"), "next tile costs more")


func test_buying_needs_gold_and_free_land() -> void:
	var state := _state()
	var city := state.cities[0]
	state.get_faction(0).treasury["gold"] = 5.0
	check(state.can_buy_border(city).begins_with("Not enough"), "too poor: %s" % state.can_buy_border(city))
	check(not state.buy_border(city), "can't buy without gold")
	state.get_faction(0).treasury["gold"] = 500.0
	# Someone else owns the whole next ring.
	for c in Hex.ring(Vector2i.ZERO, 3):
		var t := state.map.get_tile(c)
		t.owner_id = 1
		t.city_id = 9
	check_eq(state.can_buy_border(city), "No free land next to the border")
	check(not state.buy_border(city), "nothing to buy")
	check_eq(state.get_faction(0).treasury["gold"], 500.0, "no gold spent")


func test_settlers_cannot_found_inside_a_border() -> void:
	var state := _state()
	var u := state.spawn_unit(0, "settler", Vector2i(5, 0))
	check_eq(state.can_found_city(u), "", "free land 5 tiles out")
	var guard := 0
	while state.map.get_tile(Vector2i(5, 0)).owner_id < 0 and guard < 100:
		state.grow_border(state.cities[0])
		guard += 1
	check_eq(state.can_found_city(u), "This land is already claimed")
