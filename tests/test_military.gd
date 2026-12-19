extends "res://tests/test_case.gd"
## Combat units and the city reserve (build step 5, piece 1).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-6 grassland map with a well-stocked capital at the centre.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(13, 13, 5)
	for c in Hex.within(Vector2i.ZERO, 6):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	city.food = 60.0
	city.manpower = 30.0
	state.sync_citizens(city)
	f.treasury = {"wood": 200.0, "stone": 100.0, "gold": 300.0}
	return state


func _train_to_end(state: GameState, city, type_id: String) -> void:
	check(state.start_training(city, type_id), "started %s" % type_id)
	for _i in 20:
		if city.training == "":
			return
		state.end_round()


func test_combat_units_load() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	for id in ["infantry", "cavalry", "ranged", "siege"]:
		check(data.is_combat_unit(id), "%s is a combat unit" % id)
		check(data.unit_type(id).has("train_cost"), "%s has a cost" % id)
		check(data.unit_type(id)["train_cost"].has("manpower"), "%s costs manpower" % id)
	check(not data.is_combat_unit("settler"), "settlers are civilians")
	check_eq(data.land_combat_unit_ids().size(), 4)
	check_eq(data.combat_unit_ids().size(), 6, "plus the two warships (step 13)")


func test_rock_paper_scissors() -> void:
	var data := GameData.new()
	check_eq(data.unit_type("infantry")["counters"], "cavalry")
	check_eq(data.unit_type("cavalry")["counters"], "ranged")
	check_eq(data.unit_type("ranged")["counters"], "infantry")
	var siege: Dictionary = data.unit_type("siege")
	check(float(siege["vs_structures"]) > 1.0, "siege strong against walls and camps")
	check(float(siege["vs_units"]) < 1.0, "siege weak against units")


func test_tier_stats() -> void:
	var state := _state()
	check_eq(state.troop_max_health("infantry", 1), 100.0)
	check_eq(state.troop_damage("infantry", 1), 10.0)
	check_eq(state.troop_max_health("infantry", 2), 150.0)
	check_eq(state.troop_damage("infantry", 2), 15.0)
	check_eq(state.troop_max_health("cavalry", 3), 225.0)
	check(is_equal_approx(state.troop_damage("ranged", 3), 22.5), "tier 3 damage 22.5")


func test_training_costs_food_gold_and_manpower() -> void:
	var state := _state()
	var city := state.cities[0]
	var cost: Dictionary = state.data.unit_type("infantry")["train_cost"]
	var gold := float(state.get_faction(0).treasury["gold"])
	check(state.start_training(city, "infantry"), "started")
	check_eq(city.food, 60.0 - float(cost["food"]))
	check_eq(city.manpower, 30.0 - float(cost["manpower"]))
	check_eq(state.get_faction(0).treasury["gold"], gold - float(cost["gold"]))
	check_eq(city.population, 6.0, "combat units cost no population")


func test_not_enough_manpower() -> void:
	var state := _state()
	var city := state.cities[0]
	city.manpower = 1.0
	var why := state.can_train(city, "infantry")
	check(why.contains("Manpower"), "refused for manpower: %s" % why)
	check(not state.start_training(city, "infantry"), "nothing started")


func test_finished_units_wait_in_the_reserve() -> void:
	var state := _state()
	var city := state.cities[0]
	_train_to_end(state, city, "infantry")
	check_eq(city.training, "")
	check_eq(city.reserve.size(), 1)
	check_eq(state.units.size(), 0, "no piece on the map")
	var t = city.reserve[0]
	check_eq(t.type_id, "infantry")
	check_eq(t.tier, 1)
	check_eq(t.health, 100.0)
	var found := false
	for e in state.last_round_events:
		if e["kind"] == "trained" and e.get("troop_id", -1) == t.id:
			found = true
	check(found, "trained event names the unit")


func test_reserve_grows_and_ids_are_unique() -> void:
	var state := _state()
	var city := state.cities[0]
	_train_to_end(state, city, "infantry")
	_train_to_end(state, city, "ranged")
	check_eq(city.reserve.size(), 2)
	check(city.reserve[0].id != city.reserve[1].id, "ids differ")
	check_eq(state.reserve_troop(city, city.reserve[1].id).type_id, "ranged")


func test_higher_tiers_are_locked() -> void:
	var state := _state()
	var city := state.cities[0]
	check_eq(state.can_train(city, "infantry", 1), "")
	check(state.can_train(city, "infantry", 2).contains("military research"), "tier 2 locked")
	check(not state.start_training(city, "infantry", 2), "nothing started")
	check(state.can_train(city, "settler", 2) != "", "civilians have no tiers")


func test_higher_tiers_cost_more() -> void:
	var state := _state()
	var c1 := state.train_cost("cavalry", 1)
	var c2 := state.train_cost("cavalry", 2)
	check_eq(float(c2["gold"]), float(c1["gold"]) * 1.5)
	check_eq(state.train_work("cavalry", 2), state.train_work("cavalry", 1) * 1.5)


func test_civilians_still_appear_on_the_map() -> void:
	var state := _state()
	var city := state.cities[0]
	_train_to_end(state, city, "engineer")
	check_eq(state.units.size(), 1)
	check_eq(city.reserve.size(), 0)
