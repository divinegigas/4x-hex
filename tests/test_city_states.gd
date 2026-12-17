extends "res://tests/test_case.gd"
## City states (build step 11, src/sim/city_states.gd): placement, the
## mini-AI (garrison, engineer, warden), attitude, gifts, trade pacts and
## the bounty a hostile city state posts.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Savages = preload("res://src/sim/savages.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Forecast = preload("res://src/sim/forecast.gd")


## A radius-16 grassland map with the player's capital at the centre and a
## city state 8 tiles east.
func _state(kind := "trade") -> GameState:
	var data := GameData.new()
	var map := HexMap.new(40, 40, 6)
	for c in Hex.within(Vector2i.ZERO, 16):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 11
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.setup_generals(f, city)
	f.treasury["gold"] = 500.0
	CityStates.found(state, Vector2i(8, 0), kind)
	return state


func _cs(state: GameState):
	return CityStates.all(state)[0]


func _army(state: GameState, owner: int, at: Vector2i, types: Array, tier: int = 1) -> Unit:
	var g = state._add_general(owner, "G%d" % state.generals.size(), null)
	g.level = 5
	var u := Unit.new(state._next_unit_id, "army", owner, at)
	state._next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	for t in types:
		u.troops.append(state.make_troop(owner, str(t), tier))
	u.moves_left = state.unit_max_moves(u)
	state.units.append(u)
	return u


func test_data_loads_and_setup_places_city_states() -> void:
	var data := GameData.new()
	check(not data.city_states.is_empty(), "city_states.json loads")
	check(data.errors.is_empty(), "data validates: %s" % ", ".join(data.errors))
	var map := MapGenerator.generate(data, 2024)
	var state := GameSetup.start(data, map)
	var list: Array = CityStates.all(state)
	var cfg: Dictionary = data.city_states["setup"]
	check(list.size() > 0 and list.size() <= int(cfg["count"]), "city states placed (%d)" % list.size())
	var capital := state.cities[0]
	var sites: Array = data.economy["city_site_terrains"]
	var coords: Array = []
	for f in list:
		check(f.is_city_state and not f.is_player and not f.forages, "%s is a city state that eats from its city" % f.faction_name)
		var homes: Array = state.cities.filter(func(c) -> bool: return c.owner_id == f.id)
		check_eq(homes.size(), 1, "%s has one city" % f.faction_name)
		var city = homes[0]
		check(sites.has(map.get_tile(city.coord).terrain), "on city site land")
		check(Hex.distance(city.coord, capital.coord) >= int(cfg["min_player_distance"]), "far from the player")
		for l in map.lair_coords():
			check(Hex.distance(city.coord, l) >= int(cfg["min_lair_distance"]), "clear of lairs")
		for other in coords:
			check(Hex.distance(city.coord, other) >= int(int(cfg["min_spacing"]) / 2.0), "spaced out")
		coords.append(city.coord)
		check_eq(city.population, float(cfg["start_population"]))
		var def := CityStates.kind_def(state, f.cs_kind)
		check(not def.is_empty(), "has a kind")
		check_eq(city.focus, str(def["focus"]))
		check_eq(city.reserve.size(), (def["garrison"] as Array).size(), "starts with its garrison")
		var w = CityStates.warden(state, f)
		check(w != null and w.city_id == city.id, "a warden waits in the city")
		check_eq(w.level, int(data.city_states["ai"]["warden_level"]))
		check(f.border_html != "" and Color.html_is_valid(f.border_html), "its own border colour")


func test_setup_mixes_the_kinds() -> void:
	var data := GameData.new()
	var state := GameSetup.start(data, MapGenerator.generate(data, 7))
	var order: Array = data.city_states["kind_order"]
	var list: Array = CityStates.all(state)
	check(list.size() >= order.size(), "room for every kind (%d placed)" % list.size())
	for i in list.size():
		check_eq(list[i].cs_kind, str(order[i % order.size()]), "%s takes the next kind in turn" % list[i].faction_name)


func test_city_states_do_not_wake_lairs() -> void:
	var state := _state()
	# A lair 6 tiles past the city state: well inside its wake range, 14 from the player.
	state.map.get_tile(Vector2i(14, 0)).savage_spawn = true
	Savages.place_lairs(state)
	var lair = state.camp_at(Vector2i(14, 0))
	check(lair != null, "lair placed")
	check(not Savages.is_awake(state, lair), "a city state alone leaves the lair asleep")
	state.data.city_states["wakes_lairs"] = true
	check(Savages.is_awake(state, lair), "with wakes_lairs on it stirs")
	state.data.city_states["wakes_lairs"] = false
	state.found_city(state.factions[0].id, Vector2i(10, 0), "Brackwell")
	check(Savages.is_awake(state, lair), "a player city nearby still wakes it")


func test_setup_is_deterministic() -> void:
	var data := GameData.new()
	var a := GameSetup.start(data, MapGenerator.generate(data, 77))
	var b := GameSetup.start(data, MapGenerator.generate(data, 77))
	var ca: Array = CityStates.all(a).map(func(f) -> Vector2i: return CityStates.home(a, f).coord)
	var cb: Array = CityStates.all(b).map(func(f) -> Vector2i: return CityStates.home(b, f).coord)
	check_eq(ca, cb)


func test_trains_a_garrison_and_never_settlers() -> void:
	var state := _state()
	var f = _cs(state)
	var city = CityStates.home(state, f)
	city.population = 8.0
	city.food = 200.0
	city.manpower = 40.0
	f.treasury["gold"] = 300.0
	var want := CityStates.garrison_target(state, city)
	check(want > city.reserve.size(), "wants more units at population 8 (%d)" % want)
	for i in 30:
		state.end_round()
		check(city.training != "settler", "never trains settlers")
	check(not state.units.any(func(u) -> bool: return u.owner_id == f.id and u.type_id == "settler"), "no settlers on the map")
	check(CityStates.garrison_count(state, f, city) >= mini(want, CityStates.garrison_target(state, city)), "reserve filled to %d (has %d)" % [want, city.reserve.size()])
	check(city.reserve.size() <= int(state.data.city_states["ai"]["garrison_max"]), "no more than garrison_max")
	check_eq(state.cities.filter(func(c) -> bool: return c.owner_id == f.id).size(), 1, "never founds a city")


func test_engineer_builds_for_the_city() -> void:
	var state := _state()
	var f = _cs(state)
	var city = CityStates.home(state, f)
	city.food = 200.0
	city.manpower = 40.0
	for k in f.treasury:
		f.treasury[k] = 300.0
	var built := false
	var had_engineer := false
	for i in 40:
		state.end_round()
		if state.units.any(func(u) -> bool: return u.owner_id == f.id and u.type_id == "engineer"):
			had_engineer = true
		for c in Hex.within(city.coord, 3):
			var t = state.map.get_tile(c)
			if t != null and t.city_id == city.id and c != city.coord and t.improvement != "":
				built = true
		if built:
			break
	check(had_engineer, "trains an engineer")
	check(built, "the engineer builds next to the city")


func test_warden_leads_out_against_savages_and_comes_home() -> void:
	var state := _state("war")
	var f = _cs(state)
	var city = CityStates.home(state, f)
	for i in 4:
		city.reserve.append(state.make_troop(f.id, "infantry"))
	var band = Savages.spawn_band(state, "barbarians", city.coord + Vector2i(3, 0), 1, city.coord + Vector2i(3, 0))
	band.coord = city.coord + Vector2i(3, 0)
	var before: int = city.reserve.size()
	state.last_round_events.clear()
	CityStates.take_turn(state)
	var army = CityStates.warden_army(state, f)
	var fought := state.last_round_events.any(func(e) -> bool: return e["kind"] == "city_state_attack")
	check(army != null or fought, "the warden led an army out")
	check(city.reserve.size() < before, "units left the reserve")
	check(city.reserve.size() >= 1, "kept one unit home")
	for i in 8:
		if state.units.has(band):
			band.moves_left = 0.0
		CityStates.take_turn(state)
	check(not state.units.has(band), "the band was beaten")
	check(CityStates.warden_army(state, f) == null, "the warden came home")
	check_eq(CityStates.warden(state, f).city_id, city.id)


func test_gifts_raise_attitude_and_standings_name_it() -> void:
	var state := _state()
	var f = _cs(state)
	check_eq(CityStates.attitude(state, f, 0), 0.0)
	check_eq(CityStates.standing(state, 0.0), "Neutral")
	check_eq(CityStates.standing(state, -100.0), "Hostile")
	check_eq(CityStates.standing(state, 100.0), "Allied")
	var gold: float = state.get_faction(0).treasury["gold"]
	check(CityStates.gift(state, 0, f, 100.0), "gift")
	check_eq(state.get_faction(0).treasury["gold"], gold - 100.0)
	check_eq(CityStates.attitude(state, f, 0), 100.0 * float(state.data.city_states["attitude"]["gift_per_gold"]))
	check_eq(CityStates.standing(state, CityStates.attitude(state, f, 0)), "Friendly")
	state.get_faction(0).treasury["gold"] = 10.0
	check(CityStates.can_gift(state, 0, f, 25.0) != "", "needs the gold")
	check(CityStates.can_gift(state, state.savage_faction().id, f, 25.0) != "", "savages can't gift")


func test_attitude_drifts_back() -> void:
	var state := _state()
	var f = _cs(state)
	f.attitude[0] = 5.0
	CityStates.take_turn(state)
	check_eq(CityStates.attitude(state, f, 0), 4.0)
	f.attitude[0] = -0.5
	CityStates.take_turn(state)
	check_eq(CityStates.attitude(state, f, 0), 0.0)


func test_trade_pact_needs_friends_in_range_and_pays() -> void:
	var state := _state()
	var f = _cs(state)
	check(CityStates.can_sign_pact(state, 0, f) != "", "not friendly yet")
	f.attitude[0] = 40.0
	check_eq(CityStates.can_sign_pact(state, 0, f), "")
	check(CityStates.sign_pact(state, 0, f), "signed")
	check(CityStates.can_sign_pact(state, 0, f) != "", "only one pact")
	var me := state.get_faction(0)
	var gold: float = me.treasury["gold"]
	var cs_gold: float = f.treasury["gold"]
	var ash := state.cities[0]
	var food := ash.food
	var income: Array = CityStates.pact_income(state, 0)
	check_eq(income.size(), 1)
	CityStates.take_turn(state)
	var pact: Dictionary = state.data.city_states["pact"]
	check_eq(me.treasury["gold"], gold + float(pact["gold_to_you"]))
	check_eq(ash.food, food + float(pact["food_to_you"]))
	check(float(f.treasury["gold"]) >= cs_gold + float(pact["gold_to_them"]) - 20.0, "they earn from it too")
	# The pact ends when the mood sours.
	f.attitude[0] = float(pact["break_below"]) - 1.0
	CityStates.take_turn(state)
	check(not CityStates.has_pact(f, 0), "pact broke")
	# Too far away: a city state 20 tiles off.
	var far = CityStates.found(state, Vector2i(-15, 0), "farm")
	far.attitude[0] = 50.0
	check(CityStates.can_sign_pact(state, 0, far).begins_with("Too far"), "too far: %s" % CityStates.can_sign_pact(state, 0, far))


func test_attacking_a_city_state_angers_it_and_ends_the_pact() -> void:
	var state := _state()
	var f = _cs(state)
	var city = CityStates.home(state, f)
	f.attitude[0] = 40.0
	CityStates.sign_pact(state, 0, f)
	var army := _army(state, 0, city.coord + Vector2i(-2, 0), ["cavalry", "cavalry", "infantry", "infantry"], 2)
	var report := state.attack(army, city.coord)
	check(not report.is_empty(), "attacked")
	check(CityStates.attitude(state, f, 0) < 40.0 + float(state.data.city_states["attitude"]["attacked"]) + 0.5, "mood dropped")
	check(not CityStates.has_pact(f, 0), "pact ended")


func test_taking_a_city_state_angers_the_others() -> void:
	var state := _state()
	var a = _cs(state)
	var b = CityStates.found(state, Vector2i(-8, 0), "farm")
	var city = CityStates.home(state, a)
	city.reserve.clear()
	var army := _army(state, 0, city.coord + Vector2i(-1, 0), ["cavalry", "cavalry", "infantry", "infantry"], 3)
	var report := state.attack(army, city.coord)
	check(bool(report.get("captured", false)), "city taken")
	check_eq(city.owner_id, 0)
	check(CityStates.attitude(state, b, 0) <= float(state.data.city_states["attitude"]["conquest"]) + 0.01, "the other city state is upset")
	CityStates.take_turn(state)
	check(not state.units.any(func(u) -> bool: return u.owner_id == a.id), "the fallen city state's pieces are gone")
	check(CityStates.home(state, a) == null, "no home left")


func test_beating_savages_near_a_city_state_pleases_it() -> void:
	var state := _state()
	var f = _cs(state)
	var city = CityStates.home(state, f)
	var band = Savages.spawn_band(state, "goblins", city.coord + Vector2i(-3, 0), 1, city.coord)
	band.coord = city.coord + Vector2i(-3, 0)
	var army := _army(state, 0, band.coord + Vector2i(-1, 0), ["cavalry", "cavalry", "infantry", "infantry"], 3)
	var report := state.attack(army, band.coord)
	check_eq(report.get("winner", ""), "attacker")
	check_eq(CityStates.attitude(state, f, 0), float(state.data.city_states["attitude"]["defended"]))


func test_pillage_near_and_lair_cleared() -> void:
	var state := _state()
	var f = _cs(state)
	var city = CityStates.home(state, f)
	var at: Vector2i = city.coord + Vector2i(-2, 0)
	state.map.get_tile(at).road_owner = f.id
	var army := _army(state, 0, at, ["infantry"])
	check(state.pillage_road(army), "pillaged")
	var pil := float(state.data.city_states["attitude"]["pillage_near"])
	check_eq(CityStates.attitude(state, f, 0), pil)
	CityStates.on_lair_cleared(state, 0, city.coord + Vector2i(0, 9))
	check_eq(CityStates.attitude(state, f, 0), pil + float(state.data.city_states["attitude"]["lair_cleared"]))
	CityStates.on_lair_cleared(state, 0, city.coord + Vector2i(0, 15))
	check_eq(CityStates.attitude(state, f, 0), pil + float(state.data.city_states["attitude"]["lair_cleared"]), "too far to care")


func test_hostile_city_state_posts_a_bounty_and_attacks_your_pieces() -> void:
	var state := _state("war")
	var f = _cs(state)
	var city = CityStates.home(state, f)
	f.treasury["gold"] = 200.0
	f.attitude[0] = -90.0
	check(CityStates.is_hostile(state, f, 0), "hostile")
	var eng := state.spawn_unit(0, "engineer", city.coord + Vector2i(-3, 0))
	CityStates.take_turn(state)
	var b := Bounties.find(state, "faction", 0)
	check(not b.is_empty(), "a bounty on you")
	var cfg: Dictionary = state.data.city_states["bounty"]
	check_eq(float(b["pot"]), minf(float(cfg["max"]), 200.0 * float(cfg["share"])))
	check(CityStates.warden_army(state, f) != null, "its warden came out")
	var pot := float(b["pot"])
	CityStates.take_turn(state)
	check(not state.units.has(eng), "its warden caught your engineer")
	check_eq(float(Bounties.find(state, "faction", 0)["pot"]), pot, "not again so soon")


func test_neutral_city_state_leaves_your_pieces_alone() -> void:
	var state := _state("war")
	var f = _cs(state)
	var city = CityStates.home(state, f)
	var eng := state.spawn_unit(0, "engineer", city.coord + Vector2i(-3, 0))
	CityStates.take_turn(state)
	check(state.units.has(eng), "left alone")
	check(CityStates.warden_army(state, f) == null, "the warden stays in")


func test_forecast_shows_pact_income() -> void:
	var state := _state()
	var f = _cs(state)
	f.attitude[0] = 40.0
	CityStates.sign_pact(state, 0, f)
	var fc: Dictionary = Forecast.turn_changes(state, 0)
	var lines: Array = fc["gold"]["lines"].filter(func(l) -> bool: return str(l["label"]).contains(f.faction_name))
	check_eq(lines.size(), 1, "a gold line for the pact")
	check_eq(float(lines[0]["amount"]), float(state.data.city_states["pact"]["gold_to_you"]))


func test_debug_spawn_places_a_city_state() -> void:
	var state := _state()
	var n := CityStates.all(state).size()
	var f = CityStates.debug_spawn(state, Vector2i.ZERO)
	check(f != null, "spawned")
	check_eq(CityStates.all(state).size(), n + 1)
	check(CityStates.home(state, f) != null, "with a city")
