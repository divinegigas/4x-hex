extends "res://tests/test_case.gd"
## Generals and armies (build step 5, piece 2).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")


## A radius-6 grassland map, a capital at the centre with its starting general,
## and a reserve of 3 infantry, 2 cavalry and 1 siege.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(13, 13, 5)
	for c in Hex.within(Vector2i.ZERO, 6):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	f.treasury = {"wood": 200.0, "stone": 100.0, "gold": 300.0}
	state.setup_generals(f, city)
	for type_id in ["infantry", "infantry", "infantry", "cavalry", "cavalry", "siege"]:
		city.reserve.append(state.make_troop(f.id, type_id))
	return state


func _ids(troops: Array) -> Array:
	return troops.map(func(t) -> int: return t.id)


func test_generals_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(int(data.generals.get("start_generals", 0)) >= 1, "at least one starting general")


func test_starting_general_and_pool() -> void:
	var state := _state()
	var city = state.cities[0]
	check_eq(state.generals_in(city).size(), 1, "one general waits in the capital")
	check_eq(state.generals[0].general_name, "Aldric Vane", "named from the race list")
	check_eq(state.get_faction(0).general_pool.size(), 3, "three more can be hired")


func test_new_game_has_a_general() -> void:
	var data := GameData.new()
	var map = MapGenerator.generate(data, 7)
	var state = GameSetup.start(data, map)
	check_eq(state.faction_generals(0).size(), 1, "a new game starts with one general")
	check_eq(state.generals_in(state.cities[0]).size(), 1, "waiting in the capital")


func test_army_cap_by_level() -> void:
	var state := _state()
	var g = state.generals[0]
	var caps := []
	for level in range(1, 7):
		g.level = level
		caps.append(state.army_cap(g))
	check_eq(caps, [2, 3, 4, 5, 6, 6], "2 at level 1, +1 a level, 6 at most")


func test_hire_general_costs_gold() -> void:
	var state := _state()
	var city = state.cities[0]
	var f = state.get_faction(0)
	var gold: float = f.treasury["gold"]
	var g = state.hire_general(city)
	check(g != null, "hired")
	check_eq(g.general_name, "Bertrand Hale", "next name in the pool")
	check_eq(f.treasury["gold"], gold - 60.0, "costs 60 gold")
	check_eq(state.generals_in(city).size(), 2, "waits in the city")
	check_eq(f.general_pool.size(), 2, "pool shrinks")


func test_cannot_hire_without_gold_or_pool() -> void:
	var state := _state()
	var city = state.cities[0]
	var f = state.get_faction(0)
	f.treasury["gold"] = 10.0
	check(state.can_hire_general(city).begins_with("Not enough"), "needs gold")
	f.treasury["gold"] = 1000.0
	for _i in 3:
		check(state.hire_general(city) != null, "hire")
	check(state.can_hire_general(city).begins_with("No generals left"), "pool empty")


func test_form_army_from_reserve() -> void:
	var state := _state()
	var city = state.cities[0]
	var g = state.generals[0]
	var pick := state.default_army_troops(city, g)
	check_eq(pick.size(), 2, "fills to the level-1 cap")
	var army = state.form_army(city, g.id, pick)
	check(army != null, "formed")
	check_eq(army.type_id, "army", "an army piece")
	check_eq(army.coord, city.coord, "stands on the city")
	check_eq(army.troops.size(), 2, "two units")
	check_eq(city.reserve.size(), 4, "reserve gave two")
	check_eq(g.army_id, army.id, "general leads it")
	check_eq(state.generals_in(city).size(), 0, "general left the city")
	check_eq(state.army_general(army), g, "army knows its general")


func test_army_too_big_is_refused() -> void:
	var state := _state()
	var city = state.cities[0]
	var g = state.generals[0]
	var why := state.can_form_army(city, g.id, _ids(city.reserve.slice(0, 3)))
	check(why.contains("can lead 2"), "cap enforced: %s" % why)
	check_eq(state.can_form_army(city, g.id, []).begins_with("The reserve is empty"), true, "needs units")


func test_army_moves_at_slowest_speed() -> void:
	var state := _state()
	var city = state.cities[0]
	var g = state.generals[0]
	g.level = 3
	var cav: Array = city.reserve.filter(func(t) -> bool: return t.type_id == "cavalry")
	var army = state.form_army(city, g.id, _ids(cav))
	check_eq(state.unit_max_moves(army), 4.0, "cavalry alone moves 4")
	var siege: Array = city.reserve.filter(func(t) -> bool: return t.type_id == "siege")
	check(state.add_to_army(army, siege[0].id), "siege joins")
	check_eq(state.unit_max_moves(army), 1.0, "siege slows it to 1")
	check_eq(army.moves_left, 1.0, "moves left cut to the new speed")
	state.end_round()
	check_eq(army.moves_left, 1.0, "next round starts at the slowest speed")


func test_army_spawns_next_to_a_busy_city() -> void:
	var state := _state()
	var city = state.cities[0]
	state.spawn_unit(0, "settler", city.coord)
	var g = state.generals[0]
	var army = state.form_army(city, g.id, state.default_army_troops(city, g))
	check(army != null, "formed")
	check_eq(Hex.distance(army.coord, city.coord), 1, "next to the city")


func test_one_army_per_tile() -> void:
	var state := _state()
	var city = state.cities[0]
	var a = state.form_army(city, state.generals[0].id, _ids(city.reserve.slice(0, 1)))
	var g2 = state.hire_general(city)
	var b = state.form_army(city, g2.id, _ids(city.reserve.slice(0, 1)))
	check(a.coord != b.coord, "second army takes another tile")
	check(not state.reachable(b).has(a.coord), "an army can't enter another's tile")


func test_return_and_disband_near_a_city_only() -> void:
	var state := _state()
	var city = state.cities[0]
	var g = state.generals[0]
	var army = state.form_army(city, g.id, state.default_army_troops(city, g))
	var first: int = army.troops[0].id
	check(state.return_to_reserve(army, first), "send one back")
	check_eq(city.reserve.size(), 5, "back in the reserve")
	check(state.can_return_to_reserve(army, army.troops[0].id).contains("at least one"), "keeps one unit")
	army.coord = Vector2i(3, 0)
	check(state.can_add_to_army(army, city.reserve[0].id).contains("in or next to"), "too far to add")
	check(state.can_disband_army(army) != "", "too far to disband")
	army.coord = Vector2i(1, 0)
	check(state.add_to_army(army, city.reserve[0].id), "adds from next door")
	check(state.disband_army(army), "disbands next to the city")
	check_eq(city.reserve.size(), 6, "all units back")
	check(state.get_unit(army.id) == null, "army gone")
	check_eq(state.generals_in(city).size(), 1, "general waits in the city again")


func test_generals_gain_xp_and_level_up() -> void:
	var state := _state()
	var g = state.generals[0]
	var need := state.general_next_xp(g)
	for _i in int(need):
		state.end_round()
	check_eq(g.level, 2, "level 2 after %d rounds" % int(need))
	var found := false
	for e in state.last_round_events:
		if e["kind"] == "general_level" and int(e["general_id"]) == g.id:
			found = true
	check(found, "level-up reported")
	for _i in 200:
		state.end_round()
	check_eq(g.level, state.general_max_level(), "stops at max level")
	check_eq(state.army_cap(g), 6, "leads 6 at max level")
