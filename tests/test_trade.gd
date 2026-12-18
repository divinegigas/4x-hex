extends "res://tests/test_case.gd"
## Moving food and manpower between your own cities over roads (Arlo, Dec 17;
## src/sim/trade.gd, data/trade.json).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Trade = preload("res://src/sim/trade.gd")


## Two cities 8 tiles apart on a strip of grassland; `road` lays a road
## between them.
func _state(road: bool) -> GameState:
	var data := GameData.new()
	var map := HexMap.new(30, 10, 3)
	for q in range(-2, 12):
		for r in range(-2, 3):
			map.add_tile(Tile.new(Vector2i(q, r), "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 5
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	state.found_city(f.id, Vector2i(0, 0), "Ashford")
	state.found_city(f.id, Vector2i(8, 0), "Brightwater")
	if road:
		for q in range(1, 8):
			map.get_tile(Vector2i(q, 0)).road_owner = f.id
	state.cities[0].food = 50.0
	state.cities[1].food = 0.0
	return state


func test_trade_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), "data validates: %s" % ", ".join(data.errors))
	check_eq(Trade.goods(data), ["food", "manpower"] as Array[String])


func test_no_road_no_caravan() -> void:
	var s := _state(false)
	var a = s.cities[0]
	var b = s.cities[1]
	check_eq(Trade.road_distance(s, a, b), -1)
	check(Trade.can_send(s, a, b, "food", 10.0).begins_with("No road"), "needs a road")
	check(not Trade.send(s, a, b, "food", 10.0), "nothing leaves")
	check_eq(a.food, 50.0)


func test_a_caravan_takes_the_road_and_arrives() -> void:
	var s := _state(true)
	var a = s.cities[0]
	var b = s.cities[1]
	check_eq(Trade.road_distance(s, a, b), 8)
	var turns := Trade.travel_turns(s.data, 8)
	check_eq(turns, 2, "8 road tiles at 6 a turn")
	check(Trade.send(s, a, b, "food", 10.0), "sent")
	check_eq(a.food, 40.0, "left at once")
	check_eq(float(Trade.incoming(s, b).get("food", 0.0)), 10.0, "on its way")
	Trade.end_round(s)
	check_eq(b.food, 0.0, "still on the road after one turn")
	Trade.end_round(s)
	check_eq(b.food, 10.0, "unloaded on the second")
	check(s.caravans.is_empty(), "the caravan is done")


func test_a_cut_road_holds_the_caravan() -> void:
	var s := _state(true)
	var a = s.cities[0]
	var b = s.cities[1]
	Trade.send(s, a, b, "food", 10.0)
	s.map.get_tile(Vector2i(4, 0)).road_owner = -1
	Trade.end_round(s)
	Trade.end_round(s)
	check_eq(b.food, 0.0, "waits while the road is cut")
	check_eq(s.caravans.size(), 1)
	s.map.get_tile(Vector2i(4, 0)).road_owner = 0
	Trade.end_round(s)
	check_eq(b.food, 10.0, "goes on once mended")


func test_a_route_sends_every_turn() -> void:
	var s := _state(true)
	var a = s.cities[0]
	var b = s.cities[1]
	var id := Trade.add_route(s, a, b, "food", 5.0)
	check(id > 0, "route made")
	check(Trade.can_add_route(s, a, b, "food") != "", "not twice")
	for i in 3:
		Trade.end_round(s)
	check_eq(a.food, 35.0, "5 a turn left for three turns")
	check_eq(b.food, 5.0, "the first one has arrived")
	check(Trade.remove_route(s, id), "removed")
	check(s.trade_routes.is_empty(), "gone")


func test_a_route_stops_when_the_city_is_empty() -> void:
	var s := _state(true)
	var a = s.cities[0]
	a.food = 3.0
	Trade.add_route(s, a, s.cities[1], "food", 5.0)
	Trade.end_round(s)
	check_eq(a.food, 0.0, "sends what there is")
	Trade.end_round(s)
	check_eq(str(s.trade_routes[0]["status"]), "nothing to send")


func test_stores_cap_what_can_be_sent() -> void:
	var s := _state(true)
	var b = s.cities[1]
	b.food = s.data.storage_cap("food") - 4.0
	check(Trade.can_send(s, s.cities[0], b, "food", 10.0).contains("room"), "the far stores are nearly full")


func test_manpower_moves_too() -> void:
	var s := _state(true)
	s.cities[0].manpower = 12.0
	check(Trade.send(s, s.cities[0], s.cities[1], "manpower", 10.0), "sent")
	Trade.end_round(s)
	Trade.end_round(s)
	check_eq(s.cities[1].manpower, 10.0)


func test_losing_the_city_loses_the_caravan() -> void:
	var s := _state(true)
	Trade.send(s, s.cities[0], s.cities[1], "food", 10.0)
	s.cities[1].owner_id = 99
	Trade.end_round(s)
	check(s.caravans.is_empty(), "lost")
	check(s.last_round_events.any(func(e) -> bool: return e["kind"] == "caravan_lost"), "reported")
