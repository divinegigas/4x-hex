extends "res://tests/test_case.gd"
## Supply network, roads and starvation (build step 6, src/sim/supply.gd).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Supply = preload("res://src/sim/supply.gd")
const Camp = preload("res://src/sim/camp.gd")


## A radius-36 grassland map, a well stocked capital at the centre, a level 3
## general and four infantry in the reserve.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(73, 73, 7)
	for c in Hex.within(Vector2i.ZERO, 36):
		map.add_tile(Tile.new(c, "grassland"))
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


## A camp placed directly (no engineer), for network checks.
func _put_camp(state: GameState, at: Vector2i) -> Camp:
	var camp := Camp.new(state._next_camp_id, "Camp %d" % state._next_camp_id, 0, at, 200.0)
	state._next_camp_id += 1
	state.camps.append(camp)
	return camp


func _road(state: GameState, from_q: int, to_q: int) -> void:
	for q in range(from_q, to_q + 1):
		state.map.get_tile(Vector2i(q, 0)).road_owner = 0


func _army(state: GameState, at: Vector2i):
	var city = state.cities[0]
	var ids: Array = []
	for t in city.reserve:
		ids.append(t.id)
	var u = state.form_army(city, state.generals[0].id, ids.slice(0, 3))
	check(u != null, "army formed")
	u.coord = at
	return u


func test_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(Supply.city_radius(GameState.new(data, HexMap.new(1, 1, 1))) >= 1, "city radius")
	check(bool(data.unit_type("engineer").get("builds_roads", false)), "engineers lay roads")
	check(bool(data.unit_type("combat_engineer").get("builds_roads", false)), "combat engineers lay roads")


func test_a_road_connects_a_camp_to_its_city() -> void:
	var state := _state()
	var camp := _put_camp(state, Vector2i(6, 0))
	var net := state.supply_network(0)
	check(not net["connected"].has(camp.id), "no road: cut off")
	check(net["cut"].has(camp.id), "listed as cut")
	_road(state, 1, 5)
	net = state.supply_network(0)
	check(net["connected"].has(camp.id), "road: connected")
	check_eq(int(net["connected"][camp.id]["city_id"]), state.cities[0].id, "fed by Ashford")
	check_eq(net["lines"].size(), 1, "one supply line")
	check_eq(net["lines"][0].size(), 7, "the line runs along the road, camp to city")


func test_a_gap_in_the_road_cuts_the_line() -> void:
	var state := _state()
	var camp := _put_camp(state, Vector2i(6, 0))
	_road(state, 1, 5)
	state.map.get_tile(Vector2i(3, 0)).road_owner = -1
	check(not state.supply_network(0)["connected"].has(camp.id), "gap: cut off")


func test_camps_chain_out_past_the_city_radius() -> void:
	var state := _state()
	var r := Supply.city_radius(state)
	var cr := Supply.camp_radius(state)
	var first := _put_camp(state, Vector2i(r, 0))
	var second := _put_camp(state, Vector2i(r + cr, 0))
	_road(state, 1, r + cr - 1)
	var net := state.supply_network(0)
	check(net["connected"].has(first.id), "first camp inside the city radius")
	check(net["connected"].has(second.id), "second camp through the first")
	check_eq(int(net["connected"][second.id]["chain"]), 2, "two camps out")
	check(state.in_supply(0, Vector2i(r + cr + cr, 0)), "the zone reaches the second camp's radius")
	check(not state.in_supply(0, Vector2i(r + cr + cr + 1, 0)), "and stops there")


func test_a_line_cannot_skip_past_a_radius() -> void:
	var state := _state()
	var far := _put_camp(state, Vector2i(Supply.city_radius(state) + 2, 0))
	_road(state, 1, Supply.city_radius(state) + 1)
	check(not state.supply_network(0)["connected"].has(far.id), "beyond the city's reach with no camp between")


func test_chains_stop_at_max_chain() -> void:
	var state := _state()
	var r := Supply.city_radius(state)
	var step := Supply.camp_radius(state)
	var limit := Supply.max_chain(state)
	var made: Array = []
	for i in limit + 1:
		made.append(_put_camp(state, Vector2i(r + i * step, 0)))
	_road(state, 1, r + limit * step)
	var net := state.supply_network(0)
	for i in limit:
		check(net["connected"].has(made[i].id), "camp %d connected" % (i + 1))
	check(not net["connected"].has(made[limit].id), "one past max_chain is cut off")


func test_an_army_in_range_eats_from_its_city() -> void:
	var state := _state()
	var city = state.cities[0]
	var army = _army(state, Vector2i(3, 0))
	var before: float = city.food
	var report := state.project_city(city)
	state.end_round()
	check_eq(army.supply, "city", "fed by the city")
	check_eq(army.starving_rounds, 0, "not starving")
	var expected: float = before + float(report["food_net"]) - Supply.upkeep(state, 3)
	check(absf(city.food - expected) < 0.01 or city.food < before, "the army's food came out of Ashford (%.1f, expected about %.1f)" % [city.food, expected])


func test_an_army_out_of_supply_starves_and_breaks_up() -> void:
	var state := _state()
	var army = _army(state, Vector2i(20, 0))
	var g = state.army_general(army)
	state.end_round()
	check_eq(army.supply, "none", "no source")
	check_eq(army.starving_rounds, 1, "starving")
	check(army.morale < 100.0, "morale fell")
	var t = army.troops[0]
	check(t.health < state.troop_max_health(t.type_id, t.tier), "units lose health")
	var events := state.last_round_events.filter(func(e) -> bool: return e["kind"] == "army_starving")
	check_eq(events.size(), 1, "starving event")
	for _i in 10:
		if state.get_unit(army.id) == null:
			break
		state.end_round()
	check(state.get_unit(army.id) == null, "every unit starved, the army is gone")
	check_eq(g.army_id, -1, "the general leads nothing")
	check_eq(g.city_id, state.cities[0].id, "and went home")


func test_a_fed_army_recovers() -> void:
	var state := _state()
	var army = _army(state, Vector2i(20, 0))
	state.end_round()
	var low: float = army.morale
	var hp: float = army.troops[0].health
	army.coord = Vector2i(2, 0)
	state.end_round()
	check(army.morale > low, "morale comes back")
	check(army.troops[0].health > hp, "units heal")
	check_eq(army.starving_rounds, 0, "starving stops")


func test_a_cut_off_camp_feeds_from_its_store_until_it_runs_dry() -> void:
	var state := _state()
	var r := Supply.city_radius(state)
	var camp := _put_camp(state, Vector2i(r, 0))
	_road(state, 1, r - 1)
	state.end_round()
	check(camp.food >= Supply.camp_storage(state) - 0.01, "connected camp is filled from the city")
	# Cut the road and put an army past the city's reach but in the camp's.
	state.map.get_tile(Vector2i(2, 0)).road_owner = -1
	var army = _army(state, Vector2i(r + 3, 0))
	state.end_round()
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "supply_cut" and int(e["camp_id"]) == camp.id), "supply cut event")
	check_eq(army.supply, "store", "fed from the camp's store")
	check_eq(army.starving_rounds, 0, "not starving yet")
	check(absf(camp.food - (Supply.camp_storage(state) - Supply.upkeep(state, 3))) < 0.01, "the store went down")
	for _i in 8:
		state.end_round()
	check(army.starving_rounds > 0, "the store ran out and the army starves")
	check_eq(camp.food, 0.0, "empty")


func test_reconnecting_refills_and_says_so() -> void:
	var state := _state()
	var camp := _put_camp(state, Vector2i(5, 0))
	_road(state, 1, 4)
	state.end_round()
	state.map.get_tile(Vector2i(2, 0)).road_owner = -1
	state.end_round()
	state.map.get_tile(Vector2i(2, 0)).road_owner = 0
	state.end_round()
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "supply_restored"), "restored event")
	check(camp.connected, "connected again")


func test_engineers_lay_a_road_along_a_route() -> void:
	var state := _state()
	var f = state.factions[0]
	var eng = state.spawn_unit(0, "engineer", Vector2i(1, 0))
	var wood: float = f.treasury["wood"]
	check_eq(state.can_lay_road_to(eng, Vector2i(5, 0)), "", "can order a road")
	check(state.order_road(eng, Vector2i(5, 0)), "ordered")
	check_eq(eng.job, "road", "starts on its own tile")
	check(float(f.treasury["wood"]) < wood, "the first tile is paid for")
	for _i in 8:
		state.end_round()
	for q in range(1, 6):
		check(state.has_road(Vector2i(q, 0)), "road on (%d, 0)" % q)
	check(not eng.laying_road, "order finished")
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "road_done") or eng.coord == Vector2i(5, 0), "arrived")


func test_roads_make_moving_cheaper() -> void:
	var state := _state()
	var c := Vector2i(3, 2)
	var before := state.move_cost(c)
	state.map.get_tile(c).road_owner = 0
	check(state.move_cost(c) < before, "a road tile costs less to enter")


func test_a_road_needs_its_cost_and_open_ground() -> void:
	var state := _state()
	state.factions[0].treasury = {"wood": 0.0, "stone": 0.0, "gold": 0.0}
	var eng = state.spawn_unit(0, "engineer", Vector2i(2, 0))
	check(state.can_build_road(eng).begins_with("Not enough"), "costs wood and gold")
	var settler = state.spawn_unit(0, "settler", Vector2i(3, 0))
	check(state.can_build_road(settler) != "", "settlers don't lay roads")
	var on_city = state.spawn_unit(0, "engineer", Vector2i(0, 1))
	state.factions[0].treasury = {"wood": 50.0, "stone": 0.0, "gold": 50.0}
	on_city.coord = Vector2i.ZERO
	check_eq(state.can_build_road(on_city), "Cities and camps carry supply already", "a city counts as road")


func test_camps_must_go_inside_the_supply_zone() -> void:
	var state := _state()
	var far = state.spawn_unit(0, "combat_engineer", Vector2i(20, 0))
	check(state.can_build_camp(far).contains("supply zone"), "too far out")
	var near = state.spawn_unit(0, "combat_engineer", Vector2i(5, 0))
	check_eq(state.can_build_camp(near), "", "inside the city's radius")


func test_a_garrison_far_from_supply_starves() -> void:
	var state := _state()
	var camp := _put_camp(state, Vector2i(20, 0))
	camp.garrison.append(state.make_troop(0, "infantry"))
	state.end_round()
	check(camp.garrison[0].health < state.troop_max_health("infantry", 1), "hungry garrison loses health")
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "garrison_starving"), "garrison event")
