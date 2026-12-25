extends "res://tests/test_case.gd"
## Rival kingdoms (build step 12, src/sim/rivals.gd): placement, the rival's
## turn (training, settlers, engineers, generals), peace and war, armies that
## defend, march and take cities, the bounty when a rival city falls, a
## fallen rival and the debug spawn.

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
const Rivals = preload("res://src/sim/rivals.gd")


## A radius-20 grassland map with the player's capital at the centre and a
## rival (Elves) 12 tiles east.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(50, 50, 6)
	for c in Hex.within(Vector2i.ZERO, 20):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 12
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.setup_generals(f, city)
	f.treasury["gold"] = 500.0
	Rivals.found(state, Vector2i(12, 0))
	return state


func _rival(state: GameState):
	return Rivals.all(state)[0]


func _capital(state: GameState, f):
	return Rivals.cities_of(state, f)[0]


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


func _events(state: GameState, kind: String) -> Array:
	return state.last_round_events.filter(func(e) -> bool: return e["kind"] == kind)


func test_data_loads_and_setup_places_rivals() -> void:
	var data := GameData.new()
	check(not data.rivals.is_empty(), "rivals.json loads")
	check(data.errors.is_empty(), "data validates: %s" % ", ".join(data.errors))
	for r in data.rivals["races"]:
		check(data.races.has(str(r)), "race %s exists" % r)
		check(not bool(data.race(str(r)).get("playable", true)), "%s is not playable yet" % r)
	var map := MapGenerator.generate(data, 2024)
	var state := GameSetup.start(data, map)
	var list: Array = Rivals.all(state)
	var cfg: Dictionary = data.rivals["setup"]
	check(list.size() > 0 and list.size() <= int(cfg["count"]), "rivals placed (%d)" % list.size())
	var capital := state.cities[0]
	var names := {}
	var coords: Array = []
	for f in list:
		check(f.is_rival and not f.is_player and not f.is_city_state, "%s is a rival" % f.faction_name)
		check(not names.has(f.faction_name), "names differ")
		names[f.faction_name] = true
		var homes: Array = Rivals.cities_of(state, f)
		check_eq(homes.size(), 1, "%s starts with one city" % f.faction_name)
		var city = homes[0]
		check(Hex.distance(city.coord, capital.coord) >= int(int(cfg["min_player_distance"]) / 2.0), "not on top of the player")
		for other in coords:
			check(Hex.distance(city.coord, other) >= int(int(cfg["min_spacing"]) / 2.0), "spaced out")
		coords.append(city.coord)
		var mine: Array = state.units.filter(func(u) -> bool: return u.owner_id == f.id)
		check(mine.any(func(u) -> bool: return u.type_id == "settler"), "starts with a settler")
		check(mine.any(func(u) -> bool: return u.type_id == "engineer"), "starts with an engineer")
		check(Rivals._generals(state, f).size() >= 1, "starts with a general")
		check(not Rivals.at_war(state, f), "starts at peace")
	check_eq(list.map(func(f) -> String: return f.race_id), ["elves", "orcs", "dwarves"].slice(0, list.size()), "races in turn")


func test_setup_is_deterministic() -> void:
	var data := GameData.new()
	var a := GameSetup.start(data, MapGenerator.generate(data, 77))
	var b := GameSetup.start(data, MapGenerator.generate(data, 77))
	var ca: Array = Rivals.all(a).map(func(f) -> Vector2i: return Rivals.cities_of(a, f)[0].coord)
	var cb: Array = Rivals.all(b).map(func(f) -> Vector2i: return Rivals.cities_of(b, f)[0].coord)
	check(not ca.is_empty(), "rivals placed")
	check_eq(ca, cb, "same seed, same rivals")


func test_found_names_and_peace() -> void:
	var state := _state()
	var f = _rival(state)
	check_eq(f.faction_name, "Elven Court")
	check_eq(f.race_id, "elves")
	check(state.is_rival(f.id), "GameState knows it's a rival")
	var peace := int(state.data.rivals["war"]["peace_rounds"])
	check_eq(Rivals.war_round(state, f), state.round_number + peace)
	var twin = Rivals.found(state, Vector2i(-12, 0), "elves")
	check_eq(twin.faction_name, "Elven Court 2", "a second court of the same race is numbered")
	check(not Rivals.is_war_enemy(state, f, 0), "at peace with you")
	check(not Rivals.is_war_enemy(state, f, twin.id), "at peace with the other rival")
	f.ai["war_round"] = state.round_number
	check(Rivals.is_war_enemy(state, f, 0), "at war with you once peace runs out")
	check(Rivals.is_war_enemy(state, f, twin.id), "and with the other rivals")


func test_war_is_announced_once() -> void:
	var state := _state()
	var f = _rival(state)
	f.ai["war_round"] = state.round_number + 1
	state.end_round()
	var told := 0
	for i in 3:
		state.end_round()
		told += _events(state, "rival_war").size()
	check_eq(told, 1, "one rival_war event")


func test_attacking_a_rival_starts_its_war() -> void:
	var state := _state()
	var f = _rival(state)
	var settler = Rivals.units_of(state, f, "settler")[0]
	settler.coord = Vector2i(5, 0)
	var army := _army(state, 0, Vector2i(4, 0), ["cavalry", "infantry"])
	var report := state.attack(army, settler.coord)
	check(not report.is_empty(), "attacked")
	check(Rivals.at_war(state, f), "its war started")
	var ev := _events(state, "rival_war")
	check(not ev.is_empty() and int(ev[0]["provoked_by"]) == 0, "and says you started it")


func test_trains_a_garrison_first() -> void:
	var state := _state()
	var f = _rival(state)
	var city = _capital(state, f)
	city.food = 200.0
	city.manpower = 40.0
	check(Rivals.garrison_target(state, city) > city.reserve.size(), "wants a garrison")
	Rivals.take_turn(state)
	check(state.data.is_combat_unit(city.training), "trains a combat unit first (%s)" % city.training)
	for i in 20:
		state.end_round()
	check(city.reserve.size() >= mini(Rivals.garrison_target(state, city), 2), "has a garrison (%d)" % city.reserve.size())


func test_settler_founds_a_city() -> void:
	var state := _state()
	var f = _rival(state)
	var founded := false
	for i in 25:
		state.end_round()
		if not _events(state, "rival_city").is_empty():
			founded = true
			break
	check(founded, "rival_city event")
	var homes: Array = Rivals.cities_of(state, f)
	check_eq(homes.size(), 2, "the starting settler founded a second city")
	var econ: Dictionary = state.data.economy
	for c in homes:
		check(econ["city_site_terrains"].has(state.map.get_tile(c.coord).terrain), "on city site land")


func test_engineer_builds_for_its_cities() -> void:
	var state := _state()
	var f = _rival(state)
	for k in f.treasury:
		f.treasury[k] = 300.0
	var built := false
	for i in 30:
		state.end_round()
		for city in Rivals.cities_of(state, f):
			for c in Hex.within(city.coord, 3):
				var t = state.map.get_tile(c)
				if t != null and t.city_id == city.id and c != city.coord and t.improvement != "":
					built = true
		if built:
			break
	check(built, "the engineer built next to a rival city")


func test_hires_generals_as_war_nears() -> void:
	var state := _state()
	var f = _rival(state)
	f.treasury["gold"] = 400.0
	var before: int = Rivals._generals(state, f).size()
	Rivals.take_turn(state)
	check_eq(Rivals._generals(state, f).size(), before, "no hiring long before the war")
	f.ai["war_round"] = state.round_number + 2
	Rivals.take_turn(state)
	check_eq(Rivals._generals(state, f).size(), before + 1, "hires once war is near")


func test_sorties_against_savages_near_its_city() -> void:
	var state := _state()
	var f = _rival(state)
	var city = _capital(state, f)
	for i in 4:
		city.reserve.append(state.make_troop(f.id, "infantry"))
	var at: Vector2i = city.coord + Vector2i(3, 0)
	var band = Savages.spawn_band(state, "goblins", at, 1, at)
	band.coord = at
	state.last_round_events.clear()
	Rivals.take_turn(state)
	var out := not _events(state, "rival_sortie").is_empty()
	check(out, "an army came out")
	check(city.reserve.size() >= 1, "kept a unit home")
	for i in 8:
		if not state.units.has(band):
			break
		band.moves_left = 0.0
		for u in Rivals.units_of(state, f, "army"):
			u.moves_left = state.unit_max_moves(u)
		Rivals.take_turn(state)
	check(not state.units.has(band), "the band was beaten")


func test_marches_on_and_takes_an_undefended_city() -> void:
	var state := _state()
	var f = _rival(state)
	f.ai["war_round"] = 0
	f.ai["war_told"] = true
	var home = _capital(state, f)
	home.food = 300.0
	home.manpower = 60.0
	for i in 4:
		home.reserve.append(state.make_troop(f.id, "infantry"))
	var ashford := state.cities[0]
	ashford.reserve.clear()
	check(Rivals.war_targets(state, f, [home]).any(func(t) -> bool: return t["coord"] == ashford.coord), "Ashford is a target")
	var taken := false
	for i in 25:
		state.end_round()
		if ashford.owner_id == f.id:
			taken = true
			break
	check(taken, "the rival took Ashford (owner %d)" % ashford.owner_id)
	var hit := state.last_round_events.filter(func(e) -> bool: return e["kind"] == "rival_attack")
	check(not hit.is_empty() and bool(hit[0]["report"].get("captured", false)), "a rival_attack event with the capture")


func test_does_not_attack_a_city_it_would_lose_to() -> void:
	var state := _state()
	var f = _rival(state)
	f.ai["war_round"] = 0
	var ashford := state.cities[0]
	var guard := _army(state, 0, ashford.coord + Vector2i(1, 0), ["cavalry", "cavalry", "infantry", "infantry", "ranged", "ranged"], 3)
	var weak := _army(state, f.id, ashford.coord + Vector2i(3, 0), ["infantry"])
	check(Rivals.win_chance(state, weak, guard.coord) < float(state.data.rivals["war"]["attack_win_chance"]), "the odds are poor")
	f.ai["targets"] = {weak.id: ashford.coord}
	Rivals._field(state, f, Rivals.cities_of(state, f), weak, f.ai["targets"], [])
	check(_events(state, "rival_attack").is_empty(), "no attack it would lose")


func test_bounty_when_a_rival_city_falls() -> void:
	var state := _state()
	var f = _rival(state)
	f.treasury["gold"] = 200.0
	var city = _capital(state, f)
	city.reserve.clear()
	var army := _army(state, 0, city.coord + Vector2i(-1, 0), ["cavalry", "cavalry", "infantry", "infantry"], 3)
	var report := state.attack(army, city.coord)
	check(bool(report.get("captured", false)), "city taken")
	var b := Bounties.find(state, "faction", 0)
	check(not b.is_empty(), "the rival put a bounty on you")
	var cfg: Dictionary = state.data.rivals["bounty"]
	check_eq(float(b["pot"]), floorf(minf(200.0 * float(cfg["share"]), float(cfg["max"]))))
	check(Rivals.at_war(state, f), "and is at war with you")


func test_rival_with_nothing_left_falls() -> void:
	var state := _state()
	var f = _rival(state)
	var city = _capital(state, f)
	state.cities.erase(city)
	for u in Rivals.units_of(state, f, "settler"):
		state.remove_unit(u)
	state.last_round_events.clear()
	Rivals.take_turn(state)
	check(bool(f.ai.get("fallen", false)), "fallen")
	check(not state.units.any(func(u) -> bool: return u.owner_id == f.id), "its pieces are gone")
	check_eq(_events(state, "rival_fallen").size(), 1)
	check(not Rivals.alive(state).has(f), "no longer alive")


func test_debug_spawn_places_a_rival_ready_for_war() -> void:
	var state := _state()
	var n := Rivals.all(state).size()
	var f = Rivals.debug_spawn(state, Vector2i(-6, 0))
	check(f != null, "spawned")
	check_eq(Rivals.all(state).size(), n + 1)
	var city = _capital(state, f)
	var d := Hex.distance(city.coord, Vector2i(-6, 0))
	check(d >= 5 and d <= 13, "a few tiles from the spot (%d)" % d)
	var cfg: Dictionary = state.data.rivals["debug"]
	check_eq(Rivals.war_round(state, f), state.round_number + int(cfg["peace_rounds"]), "short peace")
	check_eq(city.reserve.size(), (cfg["head_start_units"] as Array).size(), "head start in the reserve")
	check_eq(_events(state, "rival_arrived").size(), 1)


func test_disabled_places_no_rivals() -> void:
	var data := GameData.new()
	data.rivals["enabled"] = false
	var state := GameSetup.start(data, MapGenerator.generate(data, 2024))
	check(Rivals.all(state).is_empty(), "no rivals when disabled")


## HUD tweaks Dec 24 (Arlo: "one at a time in sequence. With savages ending
## each turn"): the turn order and the end-of-turn plan follow it.
func test_turn_order_you_then_rivals_then_savages_last() -> void:
	var state := _state()
	Rivals.found(state, Vector2i(-12, 0))
	var order: Array = state.turn_order().map(func(s: Dictionary) -> String: return str(s["kind"]))
	check_eq(order[0], "player", "you move first")
	check_eq(order[1], "rival")
	check_eq(order[2], "rival", "each rival is its own side")
	check_eq(order[order.size() - 1], "savages", "savages end each turn")
	var keys: Array = state.turn_order().map(func(s: Dictionary) -> String: return str(s["key"]))
	var plan: Array = state.end_round_plan().map(func(e: Dictionary) -> String: return str(e["key"]))
	var moving: Array = plan.filter(func(k: String) -> bool: return k != "" and k != "you")
	check_eq(moving, keys.slice(1), "the plan runs the sides in the bar's order")
	check_eq(plan[plan.size() - 1], "you", "the plan ends by opening your next turn")
	var before := state.round_number
	for step in state.end_round_steps():
		step.call()
	check_eq(state.round_number, before + 1, "the steps still make one whole turn")


func test_a_fallen_rival_leaves_the_turn_order() -> void:
	var state := _state()
	var f = _rival(state)
	f.ai["fallen"] = true
	var kinds: Array = state.turn_order().map(func(s: Dictionary) -> String: return str(s["kind"]))
	check(not kinds.has("rival"), str(kinds))
