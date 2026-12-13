extends "res://tests/test_case.gd"
## Reinforcements and pathfinding (build step 5, piece 3).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-8 grassland map, a capital at the centre, a general at level 3
## (leads 4) and a reserve of 4 infantry and 2 cavalry.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(17, 17, 5)
	for c in Hex.within(Vector2i.ZERO, 8):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	f.treasury = {"wood": 200.0, "stone": 100.0, "gold": 300.0}
	state.setup_generals(f, city)
	state.generals[0].level = 3
	for type_id in ["infantry", "infantry", "infantry", "infantry", "cavalry", "cavalry"]:
		city.reserve.append(state.make_troop(f.id, type_id))
	return state


## Lead one infantry out and park the army `far` tiles east of the city.
func _army(state: GameState, far: int):
	var city = state.cities[0]
	var army = state.form_army(city, state.generals[0].id, [city.reserve[0].id])
	army.coord = Vector2i(far, 0)
	return army


func _rounds(state: GameState, n: int) -> void:
	for _i in n:
		state.end_round()


func test_find_path_goes_around_water() -> void:
	var state := _state()
	for r in range(-8, 2):
		state.map.get_tile(Vector2i(2, r)).terrain = "ocean"
	var path := state.find_path(Vector2i(0, 0), Vector2i(4, 0))
	check(not path.is_empty(), "found a route")
	check_eq(path[0], Vector2i(0, 0), "starts here")
	check_eq(path[-1], Vector2i(4, 0), "ends at the goal")
	for c in path:
		check(state.is_walkable(c), "every step is walkable")
	for i in range(1, path.size()):
		check_eq(Hex.distance(path[i - 1], path[i]), 1, "steps are neighbours")
	check(path.size() > 5, "detour around the water")


func test_reinforcements_next_to_the_city_join_at_once() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 1)
	var got = state.send_reinforcements(city, army, [city.reserve[0].id])
	check_eq(got, army, "joined straight away")
	check_eq(army.troops.size(), 2, "two units now")
	check_eq(city.reserve.size(), 4, "reserve gave one")


func test_detachment_marches_and_joins() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 6)
	var ids := state.default_reinforcements(city, army)
	check_eq(ids.size(), 3, "fills the three free places")
	var d = state.send_reinforcements(city, army, ids)
	check_eq(d.type_id, "detachment", "a detachment sets out")
	check_eq(d.troops.size(), 3, "carrying three")
	check_eq(state.reachable(d).size(), 0, "it moves on its own, not by orders")
	var eta := state.detachment_rounds_left(d)
	check(eta >= 2, "takes a few rounds (%d)" % eta)
	_rounds(state, eta)
	check(state.get_unit(d.id) == null, "detachment gone")
	check_eq(army.troops.size(), 4, "army is full")
	var reported := false
	for e in state.last_round_events:
		if e["kind"] == "reinforced" and int(e["army_id"]) == army.id:
			reported = true
	check(reported, "reinforcement reported")


func test_detachment_moves_at_slowest_speed() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 7)
	var cav: Array = city.reserve.filter(func(t) -> bool: return t.type_id == "cavalry")
	var d = state.send_reinforcements(city, army, [cav[0].id])
	var start: Vector2i = d.coord
	state.end_round()
	check_eq(Hex.distance(start, d.coord), 4, "cavalry alone marches 4 tiles")


func test_full_army_takes_what_fits_and_the_rest_wait() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 3)
	var d = state.send_reinforcements(city, army, state.default_reinforcements(city, army))
	check(d != null, "sent")
	# The army levels down to cap 2 before they arrive: only one more fits.
	state.generals[0].level = 1
	state.generals[0].xp = -100.0
	_rounds(state, 3)
	check_eq(army.troops.size(), 2, "army took what fits")
	check(state.get_unit(d.id) != null, "the rest wait beside it")
	check_eq(d.troops.size(), 2, "two still waiting")
	check(state.can_send_reinforcements(city, army, [city.reserve[0].id]).contains("full"), "can't send to a full army")


func test_detachment_goes_home_when_the_army_is_gone() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 6)
	var d = state.send_reinforcements(city, army, [city.reserve[0].id, city.reserve[1].id])
	state.end_round()
	army.coord = Vector2i(1, 0)
	check(state.disband_army(army), "army disbanded")
	var before: int = city.reserve.size()
	_rounds(state, 5)
	check(state.get_unit(d.id) == null, "detachment back home")
	check_eq(city.reserve.size(), before + 2, "units back in the reserve")


func test_recalled_detachment_returns() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 7)
	var d = state.send_reinforcements(city, army, [city.reserve[0].id])
	state.end_round()
	state.recall_detachment(d)
	check(state.unit_label(d).contains("going home"), "label says so")
	_rounds(state, 5)
	check(state.get_unit(d.id) == null, "back home")
	check_eq(army.troops.size(), 1, "army got nothing")


func test_units_on_the_way_count_against_the_room() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, 6)
	state.send_reinforcements(city, army, [city.reserve[0].id, city.reserve[1].id])
	check_eq(state.army_incoming(army), 2, "two on the way")
	check_eq(state.default_reinforcements(city, army).size(), 1, "only one more place to fill")
	state.send_reinforcements(city, army, state.default_reinforcements(city, army))
	check(state.can_send_reinforcements(city, army, [city.reserve[0].id]).contains("already on the way"), "no more needed")
