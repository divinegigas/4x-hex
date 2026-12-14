extends "res://tests/test_case.gd"
## Combat engineers and military camps (build step 5, piece 4).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-8 grassland map, a stocked capital at the centre, a general at
## level 3 and a reserve of 3 infantry and 1 cavalry.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(17, 17, 5)
	for c in Hex.within(Vector2i.ZERO, 8):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	city.food = 80.0
	city.manpower = 30.0
	state.sync_citizens(city)
	f.treasury = {"wood": 300.0, "stone": 100.0, "gold": 300.0}
	state.setup_generals(f, city)
	state.generals[0].level = 3
	for type_id in ["infantry", "infantry", "infantry", "cavalry"]:
		city.reserve.append(state.make_troop(f.id, type_id))
	return state


func _camp(state: GameState, at: Vector2i):
	var eng = state.spawn_unit(0, "combat_engineer", at)
	check(state.start_camp(eng), "camp started at %s" % str(at))
	for _i in 10:
		if eng.job == "":
			break
		state.end_round()
	return state.camp_at(at)


func test_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(data.is_military_unit("combat_engineer"), "trained in the Military tab")
	check(not data.is_combat_unit("combat_engineer"), "not a combat unit")


func test_combat_engineers_train_onto_the_map() -> void:
	var state := _state()
	var city = state.cities[0]
	check(state.start_training(city, "combat_engineer"), "training")
	for _i in 20:
		if city.training == "":
			break
		state.end_round()
	var found := state.units.filter(func(u) -> bool: return u.type_id == "combat_engineer")
	check_eq(found.size(), 1, "a combat engineer piece on the map")
	check_eq(city.reserve.size(), 4, "not in the reserve")


func test_build_camp_over_rounds() -> void:
	var state := _state()
	var f = state.get_faction(0)
	var wood: float = f.treasury["wood"]
	var eng = state.spawn_unit(0, "combat_engineer", Vector2i(4, 0))
	check(state.start_camp(eng), "started")
	check_eq(f.treasury["wood"], wood - 30.0, "paid 30 wood")
	check_eq(state.job_rounds_left(eng), 4, "4 rounds")
	check_eq(state.reachable(eng).size(), 0, "busy, can't move")
	for _i in 3:
		state.end_round()
	check(state.camp_at(Vector2i(4, 0)) == null, "not done after 3")
	state.end_round()
	var camp = state.camp_at(Vector2i(4, 0))
	check(camp != null, "camp stands after 4")
	check_eq(camp.camp_name, "Ashford camp", "named after the nearest city")
	check_eq(camp.health, 200.0, "full health")
	check_eq(eng.job, "", "engineer free again")


func test_camp_placement_rules() -> void:
	var state := _state()
	var on_city = state.spawn_unit(0, "combat_engineer", Vector2i(0, 0))
	check_eq(state.can_build_camp(on_city), "Not on a city", "not on a city")
	_camp(state, Vector2i(4, 0))
	var near = state.spawn_unit(0, "combat_engineer", Vector2i(5, 0))
	check(state.can_build_camp(near).begins_with("Too close"), "spacing")
	var plain = state.spawn_unit(0, "engineer", Vector2i(-4, 0))
	check(state.can_build_camp(plain).contains("cannot build camps"), "only combat engineers")
	state.get_faction(0).treasury["wood"] = 0.0
	var poor = state.spawn_unit(0, "combat_engineer", Vector2i(-4, 2))
	check(state.can_build_camp(poor).begins_with("Not enough"), "needs the cost")


func test_repair_damaged_camp() -> void:
	var state := _state()
	var camp = _camp(state, Vector2i(4, 0))
	var eng = state.unit_at(Vector2i(4, 0))
	check(state.can_repair_camp(eng).contains("not damaged"), "nothing to repair")
	state.damage_camp(camp, 120.0)
	check_eq(camp.health, 80.0, "damaged")
	eng.coord = Vector2i(5, 0)
	check(state.start_repair(eng), "repairs from next door")
	check_eq(state.job_rounds_left(eng), 3, "3 rounds at 50 a round")
	var wood: float = state.get_faction(0).treasury["wood"]
	for _i in 3:
		state.end_round()
	check_eq(camp.health, 200.0, "repaired")
	check_eq(eng.job, "", "engineer free")
	check_eq(state.get_faction(0).treasury["wood"], wood - 15.0, "5 wood a round")


func test_station_and_take_units() -> void:
	var state := _state()
	var city = state.cities[0]
	var camp = _camp(state, Vector2i(4, 0))
	var g = state.generals[0]
	var army = state.form_army(city, g.id, state.default_army_troops(city, g))
	army.coord = Vector2i(3, 0)
	var t: int = army.troops[0].id
	check(state.station_troop(army, t), "stationed")
	check_eq(camp.garrison.size(), 1, "in the garrison")
	check_eq(army.troops.size(), 3, "army gave one")
	check(state.take_from_garrison(army, t), "taken back")
	check_eq(camp.garrison.size(), 0, "garrison empty")
	army.coord = Vector2i(7, 0)
	check(state.can_station(army, t).contains("on or next to"), "too far")


func test_reserve_units_march_to_a_camp() -> void:
	var state := _state()
	var city = state.cities[0]
	var camp = _camp(state, Vector2i(6, 0))
	var ids := state.default_garrison(city, camp)
	check_eq(ids.size(), 4, "the whole reserve fits")
	var d = state.send_to_camp(city, camp, ids)
	check(d != null, "sent")
	check(state.unit_label(d).contains("Ashford camp"), "label names the camp")
	for _i in 6:
		state.end_round()
	check_eq(camp.garrison.size(), 4, "stationed at the camp")
	check(state.get_unit(d.id) == null, "detachment gone")
	check_eq(state.default_garrison(city, camp).size(), 0, "nothing left to send")
