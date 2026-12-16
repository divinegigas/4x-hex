extends "res://tests/test_case.gd"
## City expansion: engineers build farms, mines and districts on adjoining tiles
## over several rounds (build step 4).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Economy = preload("res://src/sim/economy.gd")


## A radius-4 grassland map with hills to the east, a capital at the centre.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(9, 9, 3)
	for c in Hex.within(Vector2i.ZERO, 4):
		map.add_tile(Tile.new(c, "hills" if c.x >= 2 else "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 5.0
	city.food = 30.0
	state.sync_citizens(city)
	f.treasury = {"wood": 200.0, "stone": 200.0, "gold": 200.0}
	return state


func test_improvement_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	for id in ["farm", "mine", "entertainment"]:
		check(data.improvements.has(id), "%s defined" % id)
		check(float(data.improvement(id).get("build_work", 0)) >= 8.0, "%s takes work" % id)


func test_water_improvements_only_on_water() -> void:
	var data := GameData.new()
	for id in data.improvements:
		var on_water := data.is_water_improvement(id)
		for t in data.improvement(id).get("terrains", []):
			check_eq(data.terrain_water(str(t)) != "", on_water, "%s on %s" % [id, t])
			check(str(t) != "river", "%s not on a river" % id)


func test_farm_refused_on_a_river() -> void:
	var state := _state()
	var at := Vector2i(-1, 0)
	state.map.get_tile(at).terrain = "river"
	var eng := state.spawn_unit(0, "engineer", at)
	check(state.can_build(eng, "farm").contains("can't go on"), "no farm on a river")


## Build `imp_id` at `at` with a fresh engineer and wait until it is finished.
func _build(state: GameState, imp_id: String, at: Vector2i) -> bool:
	var eng := state.spawn_unit(0, "engineer", at)
	if not state.start_building(eng, imp_id):
		state.remove_unit(eng)
		return false
	for _i in 30:
		if eng.job == "":
			break
		state.end_round()
	state.remove_unit(eng)
	return state.map.get_tile(at).improvement == imp_id


func test_engineer_builds_farm_over_rounds() -> void:
	var state := _state()
	var city := state.cities[0]
	var cost: Dictionary = state.data.improvement("farm")["cost"]
	var at := Vector2i(-1, 0)
	var eng := state.spawn_unit(0, "engineer", at)
	check_eq(state.can_build(eng, "farm"), "")
	check(state.start_building(eng, "farm"), "work started")
	var treasury: Dictionary = state.get_faction(0).treasury
	check_eq(treasury["wood"], 200.0 - float(cost.get("wood", 0)))
	check_eq(treasury["gold"], 200.0 - float(cost.get("gold", 0)))
	check_eq(state.reachable(eng).size(), 0)
	var rounds := state.job_rounds_left(eng)
	check_eq(rounds, state.build_rounds("farm", city))
	check(rounds >= 2, "a farm takes more than a round")
	for i in rounds - 1:
		state.end_round()
		check_eq(state.map.get_tile(at).improvement, "", "unfinished after %d round(s)" % (i + 1))
		check_eq(eng.moves_left, 0.0)
	state.end_round()
	var tile := state.map.get_tile(at)
	check_eq(tile.improvement, "farm")
	check_eq(tile.city_id, city.id)
	check_eq(eng.job, "")
	check(state.reachable(eng).size() > 0, "free to move again")


func test_only_engineers_build() -> void:
	var state := _state()
	var settlers := state.spawn_unit(0, "settler", Vector2i(-1, 0))
	check(state.can_build(settlers, "farm").contains("cannot build"), "settlers refused")


func test_stopping_loses_the_work() -> void:
	var state := _state()
	var at := Vector2i(-1, 0)
	var eng := state.spawn_unit(0, "engineer", at)
	state.start_building(eng, "farm")
	state.end_round()
	state.stop_building(eng)
	for _i in 3:
		state.end_round()
	check_eq(state.map.get_tile(at).improvement, "")
	check(state.reachable(eng).size() > 0, "free to move")


func test_expansion_grows_outward_from_development() -> void:
	var state := _state()
	var city := state.cities[0]
	var far := Vector2i(-2, 0)
	check(state.can_place_improvement(city, "farm", far).begins_with("Must adjoin"), "two tiles out needs a link")
	check(_build(state, "farm", Vector2i(-1, 0)), "link farm")
	check_eq(state.can_place_improvement(city, "farm", far), "")
	check(_build(state, "farm", far), "chain farm")
	check_eq(state.map.get_tile(far).city_id, city.id)


func test_terrain_rules() -> void:
	var state := _state()
	var city := state.cities[0]
	check(state.can_place_improvement(city, "mine", Vector2i(-1, 0)).contains("can't go on"), "no mine on grassland")
	check(state.can_place_improvement(city, "farm", Vector2i(1, 0)) == "", "farm on grassland")
	state.map.get_tile(Vector2i(1, 0)).terrain = "hills"
	check_eq(state.can_place_improvement(city, "mine", Vector2i(1, 0)), "")
	check(state.can_place_improvement(city, "farm", Vector2i.ZERO) != "", "not on the city centre")


func test_cannot_build_without_resources() -> void:
	var state := _state()
	state.get_faction(0).treasury["wood"] = 0.0
	var eng := state.spawn_unit(0, "engineer", Vector2i(-1, 0))
	check(state.can_build(eng, "farm").begins_with("Not enough"), "reports shortage")
	check(not state.start_building(eng, "farm"), "refused")
	check_eq(eng.job, "")


func test_farm_food_swings_with_seasons() -> void:
	var state := _state()
	var city := state.cities[0]
	var at := Vector2i(-1, 0)
	state.work_tile(city, at)
	var before := Economy.project(state.data, state.map, city, "fall")
	state.place_improvement(city, "farm", at)
	var farm_food := float(state.data.improvement("farm")["yields"]["food"])
	var raw := float(state.data.terrain("grassland")["base"]["food"])
	for season_id in ["spring", "summer", "fall", "winter"]:
		var s := state.map.get_tile(at).stats(state.data, season_id)
		check_eq(s["food"], (raw + farm_food) * state.data.season_value(season_id, "farm_output"), season_id)
	var after := Economy.project(state.data, state.map, city, "fall")
	var fall_mult := state.data.season_value("fall", "farm_output")
	check_eq(float(after["production"]["food"]) - float(before["production"]["food"]), farm_food * fall_mult)


func test_mine_adds_stone() -> void:
	var state := _state()
	var city := state.cities[0]
	var at := Vector2i(1, 0)
	state.map.get_tile(at).terrain = "hills"
	state.work_tile(city, at)
	var before := Economy.project(state.data, state.map, city, "summer")
	state.place_improvement(city, "mine", at)
	var after := Economy.project(state.data, state.map, city, "summer")
	var stone := float(state.data.improvement("mine")["yields"]["stone"])
	check_eq(float(after["production"]["stone"]) - float(before["production"]["stone"]), stone)


func test_district_costs_upkeep_and_lifts_morale() -> void:
	var state := _state()
	var city := state.cities[0]
	var before := Economy.project(state.data, state.map, city, "summer")
	state.place_improvement(city, "entertainment", Vector2i(-1, 0))
	var imp: Dictionary = state.data.improvement("entertainment")
	var after := Economy.project(state.data, state.map, city, "summer")
	check_eq(float(after["upkeep"]["gold"]), float(imp["upkeep"]["gold"]))
	check_eq(float(before["production"]["gold"]) - float(after["production"]["gold"]), float(imp["upkeep"]["gold"]))
	check_eq(float(after["morale_changes"][imp["name"]]), float(imp["morale"]))
	check_eq(float(after["morale_after"]) - float(before["morale_after"]), float(imp["morale"]))


func test_cannot_take_another_citys_land() -> void:
	var state := _state()
	var other := state.found_city(0, Vector2i(-4, 2), "Greyhollow")
	var city := state.cities[0]
	var their_tile := Vector2i(-3, 2)
	check_eq(state.map.get_tile(their_tile).city_id, other.id)
	check_eq(state.can_place_improvement(city, "farm", their_tile), "Belongs to another city")


func test_engineer_works_for_the_right_city() -> void:
	var state := _state()
	var other := state.found_city(0, Vector2i(-4, 2), "Greyhollow")
	var at := Vector2i(-3, 2)
	var eng := state.spawn_unit(0, "engineer", at)
	check_eq(state.improvement_city(0, "farm", at), other)
	check(state.start_building(eng, "farm"), "builds for Greyhollow")
	check_eq(eng.job_city_id, other.id)
