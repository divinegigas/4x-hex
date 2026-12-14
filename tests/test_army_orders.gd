extends "res://tests/test_case.gd"
## Army orders: march orders, route schedule and enemy blocking (build step 5, piece 5).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


## A radius-10 grassland map; the player's capital at the centre with an army
## of 2 infantry (2 moves) on it, and a rival city 6 tiles east.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(21, 21, 5)
	for c in Hex.within(Vector2i.ZERO, 10):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var rival := state.add_faction("Rivals", "humans", "#aa2222", false)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.found_city(rival.id, Vector2i(6, 0), "Grimhold")
	state.setup_generals(f, city)
	for type_id in ["infantry", "infantry"]:
		city.reserve.append(state.make_troop(f.id, type_id))
	state.form_army(city, state.generals[0].id, state.default_army_troops(city, state.generals[0]))
	return state


func _army(state: GameState):
	return state.units.filter(func(u) -> bool: return u.type_id == "army")[0]


func test_march_takes_several_rounds() -> void:
	var state := _state()
	var army = _army(state)
	var dest := Vector2i(0, -7)
	check(state.order_march(army, dest), "march ordered")
	check_eq(Hex.distance(army.coord, Vector2i.ZERO), 2, "set off at once with this round's moves")
	check_eq(army.moves_left, 0.0, "moves spent")
	check(army.marching, "still marching")
	check_eq(state.march_rounds_left(army), 3, "arrives in 3 more rounds")
	for _i in 3:
		state.end_round()
	check_eq(army.coord, dest, "arrived")
	check(not army.marching, "order done")


func test_schedule_marks_rounds() -> void:
	var state := _state()
	var army = _army(state)
	var path := state.march_path(army, Vector2i(0, -5))
	check_eq(path.size(), 6, "five steps")
	var sched := state.march_schedule(army, path)
	check_eq(sched, [0, 1, 1, 2, 2, 3], "two steps a round")
	army.moves_left = 0.0
	check_eq(state.march_schedule(army, path)[1], 2, "no moves left: starts next round")


func test_cannot_enter_enemy_city() -> void:
	var state := _state()
	var army = _army(state)
	army.coord = Vector2i(5, 0)
	army.moves_left = 2.0
	check(not state.reachable(army).has(Vector2i(6, 0)), "rival city not reachable")
	check(state.can_march(army, Vector2i(6, 0)).contains("another faction"), "no march into it")
	var path := state.find_path(Vector2i(4, 0), Vector2i(8, 0), [], 0)
	check(not path.is_empty(), "a way around")
	check(not path.has(Vector2i(6, 0)), "goes around the rival city")


func test_cannot_enter_enemy_army() -> void:
	var state := _state()
	var army = _army(state)
	var rival_army = state.spawn_unit(1, "settler", Vector2i(0, -1))
	rival_army.type_id = "army"
	check(not state.reachable(army).has(Vector2i(0, -1)), "occupied by an enemy")
	check(state.can_march(army, Vector2i(0, -1)).contains("Another piece"), "no march onto it")


func test_own_city_is_fine() -> void:
	var state := _state()
	var army = _army(state)
	army.coord = Vector2i(1, 0)
	army.moves_left = 2.0
	check(state.reachable(army).has(Vector2i(0, 0)), "can walk into your own city")


func test_moving_by_hand_cancels_the_march() -> void:
	var state := _state()
	var army = _army(state)
	check(state.order_march(army, Vector2i(0, -8)), "ordered")
	state.end_round()
	army.moves_left = 2.0
	check(state.move_unit(army, army.coord + Vector2i(1, 0)) or state.move_unit(army, army.coord + Vector2i(-1, 0)), "moved by hand")
	check(not army.marching, "order cancelled")


func test_blocked_march_stops_and_reports() -> void:
	var state := _state()
	var army = _army(state)
	check(state.order_march(army, Vector2i(0, -8)), "ordered")
	state.spawn_unit(0, "settler", Vector2i(0, -8))
	state.end_round()
	check(not army.marching, "order dropped")
	var seen := false
	for e in state.last_round_events:
		if e["kind"] == "march_blocked":
			seen = true
	check(seen, "reported")
