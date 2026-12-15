extends "res://tests/test_case.gd"
## Per-turn change forecast for the top bar (src/sim/forecast.gd): its lines
## add up to its totals, and the totals match what ending the turn does.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Supply = preload("res://src/sim/supply.gd")
const Camp = preload("res://src/sim/camp.gd")
const Forecast = preload("res://src/sim/forecast.gd")


func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(73, 73, 7)
	for c in Hex.within(Vector2i.ZERO, 36):
		map.add_tile(Tile.new(c, "grassland" if (c.x + c.y) % 3 != 0 else "forest"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	city.food = 200.0
	city.manpower = 30.0
	state.sync_citizens(city)
	f.treasury = {"wood": 500.0, "stone": 100.0, "gold": 500.0}
	state.setup_generals(f, city)
	state.generals[0].level = 3
	for i in 4:
		city.reserve.append(state.make_troop(f.id, "infantry"))
	return state


## Current top-bar values: treasury plus food and manpower of all cities.
func _totals(state: GameState) -> Dictionary:
	var f = state.get_faction(0)
	var out := {"gold": f.treasury["gold"], "wood": f.treasury["wood"], "stone": f.treasury["stone"], "food": 0.0, "manpower": 0.0}
	for city in state.cities:
		if city.owner_id == 0:
			out["food"] += city.food
			out["manpower"] += city.manpower
	return out


func _check_matches_end_of_turn(state: GameState, what: String) -> void:
	var fc := Forecast.turn_changes(state, 0)
	var before := _totals(state)
	state.end_round()
	var after := _totals(state)
	for k in Forecast.KEYS:
		var sum := 0.0
		for line in fc[k]["lines"]:
			sum += float(line["amount"])
		check(absf(sum - float(fc[k]["total"])) < 0.001, "%s: %s lines add up to the total" % [what, k])
		var real := float(after[k]) - float(before[k])
		check(absf(real - float(fc[k]["total"])) < 0.01, "%s: %s forecast %.2f, real %.2f" % [what, k, float(fc[k]["total"]), real])


func test_a_city_alone() -> void:
	var state := _state()
	_check_matches_end_of_turn(state, "city alone")
	_check_matches_end_of_turn(state, "second turn")


func test_a_starving_city_cannot_go_below_zero() -> void:
	var state := _state()
	state.cities[0].food = 1.0
	state.cities[0].population = 14.0
	_check_matches_end_of_turn(state, "starving")
	check(state.cities[0].food >= 0.0, "food never below zero")


func test_a_full_store_spills() -> void:
	var state := _state()
	state.cities[0].food = state.data.storage_cap("food")
	_check_matches_end_of_turn(state, "full store")


func test_armies_and_camps_eat_from_the_city() -> void:
	var state := _state()
	var city = state.cities[0]
	var ids: Array = []
	for t in city.reserve:
		ids.append(t.id)
	var army = state.form_army(city, state.generals[0].id, ids.slice(0, 3))
	check(army != null, "army formed")
	army.coord = Vector2i(2, 0)
	var camp := Camp.new(state._next_camp_id, "Camp 0", 0, Vector2i(5, 0), 200.0)
	state._next_camp_id += 1
	state.camps.append(camp)
	camp.garrison.append(city.reserve[city.reserve.size() - 1])
	city.reserve.remove_at(city.reserve.size() - 1)
	for q in range(1, 5):
		state.map.get_tile(Vector2i(q, 0)).road_owner = 0
	var fc := Forecast.turn_changes(state, 0)
	var labels: Array = fc["food"]["lines"].map(func(l) -> String: return str(l["label"]))
	check(labels.has("Armies and garrisons"), "army food is its own line")
	check(labels.has("Camp stores refilled"), "camp refill is its own line")
	_check_matches_end_of_turn(state, "army and camp")
	_check_matches_end_of_turn(state, "army and camp, next turn")


func test_upkeep_shows_in_the_city_line() -> void:
	var state := _state()
	var city = state.cities[0]
	state.place_improvement(city, "market", Vector2i(1, 0))
	var fc := Forecast.turn_changes(state, 0)
	check(not fc["gold"]["lines"].is_empty(), "the city has a gold line")
	_check_matches_end_of_turn(state, "with a market")
