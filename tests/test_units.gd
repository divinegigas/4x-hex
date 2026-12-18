extends "res://tests/test_case.gd"
## Settlers and engineers: training, movement and founding cities (build step 4).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-6 grassland map with a capital at the centre, well stocked.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(13, 13, 5)
	for c in Hex.within(Vector2i.ZERO, 6):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	city.food = 40.0
	state.sync_citizens(city)
	f.treasury = {"wood": 100.0, "stone": 100.0, "gold": 100.0}
	return state


func _settler_type(state: GameState) -> Dictionary:
	return state.data.unit_type("settler")


func test_unit_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(data.unit_type("settler").has("founds_city"), "settlers found cities")
	check(bool(data.unit_type("engineer").get("builds", false)), "engineers build")


func test_training_settlers_costs_food_gold_and_people() -> void:
	var state := _state()
	var city := state.cities[0]
	var t := _settler_type(state)
	var gold_before := float(state.get_faction(0).treasury["gold"])
	check(state.start_training(city, "settler"), "training started")
	check_eq(city.food, 40.0 - float(t["train_cost"]["food"]))
	check_eq(state.get_faction(0).treasury["gold"], gold_before - float(t["train_cost"]["gold"]))
	check_eq(city.population, 6.0 - float(t["train_population"]))
	check_eq(state.units.size(), 0)


func test_training_takes_rounds() -> void:
	var state := _state()
	var city := state.cities[0]
	state.start_training(city, "settler")
	var rounds := state.training_rounds_left(city)
	check(rounds >= 2, "settlers take more than one round")
	for i in rounds - 1:
		state.end_round()
		check_eq(state.units.size(), 0, "not ready after %d round(s)" % (i + 1))
	state.end_round()
	check_eq(state.units.size(), 1)
	var u := state.units[0]
	check_eq(u.type_id, "settler")
	check_eq(u.coord, city.coord)
	check_eq(u.moves_left, float(_settler_type(state)["moves"]))
	check_eq(city.training, "")


func test_one_unit_at_a_time() -> void:
	var state := _state()
	var city := state.cities[0]
	check(state.start_training(city, "settler"), "first")
	check(state.can_train(city, "engineer").begins_with("Already training"), "second refused while busy")
	check(not state.start_training(city, "engineer"), "nothing started")
	for _i in state.train_rounds("settler", city):
		state.end_round()
	check_eq(state.can_train(city, "engineer"), "")


func test_trained_unit_appears_next_to_a_busy_city() -> void:
	var state := _state()
	var city := state.cities[0]
	state.spawn_unit(0, "settler", city.coord)
	check(state.start_training(city, "engineer"), "training with a unit in the city")
	for _i in state.train_rounds("engineer", city):
		state.end_round()
	var fresh := state.units[1]
	check_eq(fresh.type_id, "engineer")
	check_eq(Hex.distance(fresh.coord, city.coord), 1)


func test_training_needs_resources_and_people() -> void:
	var state := _state()
	var city := state.cities[0]
	city.food = 1.0
	check(state.can_train(city, "settler").begins_with("Not enough"), "food shortage reported")
	city.food = 40.0
	city.population = 3.0
	check(state.can_train(city, "settler").begins_with("Needs population"), "small city refused")
	check(not state.start_training(city, "settler"), "nothing trained")
	check_eq(city.food, 40.0)
	check_eq(state.can_train(city, "engineer"), "")


func test_movement_budget_follows_season() -> void:
	var state := _state()
	var u := state.spawn_unit(0, "settler", Vector2i.ZERO)
	var moves := int(state.unit_max_moves(u))
	# Spring: grassland costs 1, so settlers reach `moves` tiles out.
	var spring := state.reachable(u)
	for c in spring:
		check(Hex.distance(c, Vector2i.ZERO) <= moves, "spring reach %s" % c)
	check(spring.has(Vector2i(moves, 0)), "spring reaches %d tiles" % moves)
	# Summer halves move costs: twice as far.
	state.data.winter_shift = {}
	for i in state.data.rounds_per_season:
		state.end_round()
	u.moves_left = state.unit_max_moves(u)
	check_eq(state.season(), "summer")
	check(state.reachable(u).has(Vector2i(moves * 2, 0)), "summer doubles reach")
	# Winter doubles them, but a unit with points left can always take one step.
	for i in state.data.rounds_per_season * 2:
		state.end_round()
	check_eq(state.season(), "winter")
	var winter := state.reachable(u)
	check(winter.has(Vector2i(1, 0)), "winter still allows one step")
	check(not winter.has(Vector2i(2, 0)), "winter stops after one grassland step")


func test_move_spends_points_and_resets_next_round() -> void:
	var state := _state()
	var u := state.spawn_unit(0, "settler", Vector2i.ZERO)
	check(state.move_unit(u, Vector2i(1, 0)), "moved one tile")
	check_eq(u.coord, Vector2i(1, 0))
	check_eq(u.moves_left, state.unit_max_moves(u) - 1.0)
	check(not state.move_unit(u, Vector2i(5, 0)), "too far is refused")
	state.end_round()
	check_eq(u.moves_left, state.unit_max_moves(u))


func test_water_and_other_units_block_movement() -> void:
	var state := _state()
	state.map.get_tile(Vector2i(1, 0)).terrain = "lake"
	state.spawn_unit(0, "settler", Vector2i(0, 1))
	var u := state.spawn_unit(0, "settler", Vector2i.ZERO)
	var reach := state.reachable(u)
	check(not reach.has(Vector2i(1, 0)), "lake is impassable")
	check(not reach.has(Vector2i(0, 1)), "occupied tile is blocked")
	check(not reach.has(Vector2i.ZERO), "start tile is not a destination")


func test_settlers_found_a_city() -> void:
	var state := _state()
	var site := Vector2i(5, 0)
	var u := state.spawn_unit(0, "settler", site)
	check_eq(state.can_found_city(u), "")
	var city := state.found_city_with(u)
	check(city != null, "city founded")
	var settle: Dictionary = _settler_type(state)["founds_city"]
	check_eq(city.population, float(settle["population"]))
	check_eq(city.food, float(settle["food"]))
	check_eq(city.city_name, "Greyhollow")
	check_eq(state.units.size(), 0)
	check_eq(state.map.get_tile(site).improvement, "city")
	check_eq(state.map.get_tile(Vector2i(4, 0)).city_id, city.id)


func test_settlers_cannot_found_too_close_or_on_bad_land() -> void:
	var state := _state()
	var near := state.spawn_unit(0, "settler", Vector2i(2, 0))
	check(state.can_found_city(near) != "", "inside the capital's claim")
	near.coord = Vector2i(3, 0)
	check(state.can_found_city(near).begins_with("Too close"), "closer than city_min_distance")
	var far := Vector2i(5, 0)
	state.map.get_tile(far).terrain = "swamp"
	near.coord = far
	check(state.can_found_city(near).begins_with("Cities can only"), "swamp refused")
	state.map.get_tile(far).terrain = "grassland"
	state.map.get_tile(far).savage_spawn = true
	check_eq(state.can_found_city(near), "Not on a savage lair")
	check(state.found_city_with(near) == null, "nothing founded")
	check_eq(state.cities.size(), 1)


func test_new_city_runs_its_own_economy() -> void:
	var state := _state()
	var city := state.found_city_with(state.spawn_unit(0, "settler", Vector2i(-5, 0)))
	var food_before := city.food
	state.end_round()
	check(city.last_report.has("food_after"), "second city resolved")
	check(city.food != food_before or city.population != 2.0, "second city changed")


func test_game_starts_with_settlers_at_the_capital() -> void:
	var data := GameData.new()
	var state := GameSetup.start(data, MapGenerator.generate(data, 2024))
	var start: Dictionary = data.race("humans").get("starting_units", {})
	var total := 0
	for k in start:
		total += int(start[k])
	# The player's own pieces (rival kingdoms, step 12, start with theirs).
	var mine: Array = state.units.filter(func(u) -> bool: return u.owner_id == 0)
	check_eq(mine.size(), total)
	var types := {}
	for u in mine:
		types[u.type_id] = true
		check(Hex.distance(u.coord, state.cities[0].coord) <= 2, "%s starts near the capital" % u.type_id)
	check(types.has("settler"), "starts with settlers")
	check(types.has("engineer"), "starts with engineers")
