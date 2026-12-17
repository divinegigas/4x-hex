extends "res://tests/test_case.gd"
## Mercenaries (build step 10, src/sim/mercenaries.gd): war camps, free
## companies, hiring on a contract with gold upkeep, and rebels turning mercenary.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Camp = preload("res://src/sim/camp.gd")
const Savages = preload("res://src/sim/savages.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const Forecast = preload("res://src/sim/forecast.gd")


## A radius-14 grassland map with the player's capital at the centre.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(30, 30, 6)
	for c in Hex.within(Vector2i.ZERO, 14):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 7
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.setup_generals(f, city)
	f.treasury["gold"] = 500.0
	return state


func _war_camp(state: GameState, at: Vector2i, kind := "sellswords") -> Camp:
	var f := state.mercenary_faction()
	var camp := Camp.new(state._next_camp_id, "War camp", f.id, at, 200.0)
	state._next_camp_id += 1
	camp.war_kind = kind
	state.camps.append(camp)
	return camp


func _company(state: GameState, at: Vector2i, size := 3, kind := "sellswords") -> Unit:
	var u: Unit = Mercenaries.spawn_company(state, kind, at, size, at)
	u.coord = at
	u.moves_left = state.unit_max_moves(u)
	return u


func _army(state: GameState, owner: int, at: Vector2i, types: Array, tier: int = 1) -> Unit:
	var g = state._add_general(owner, "G%d" % state.generals.size(), null)
	var u := Unit.new(state._next_unit_id, "army", owner, at)
	state._next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	for t in types:
		u.troops.append(state.make_troop(owner, str(t), tier))
	u.moves_left = state.unit_max_moves(u)
	state.units.append(u)
	return u


func test_mercenary_data_loads_and_setup_places_war_camps() -> void:
	var data := GameData.new()
	check(not data.mercenaries.is_empty(), "mercenaries.json loads")
	check(not data.bounties.is_empty(), "bounties.json loads")
	check(data.errors.is_empty(), "data validates: %s" % ", ".join(data.errors))
	var map := MapGenerator.generate(data, 2024)
	var state := GameSetup.start(data, map)
	var camps: Array = Mercenaries.war_camps(state)
	var cfg: Dictionary = data.mercenaries["war_camps"]
	check(camps.size() > 0 and camps.size() <= int(cfg["count"]), "war camps placed (%d)" % camps.size())
	var f := state.mercenary_faction()
	check(f.is_mercenary and f.forages and not f.is_player and not f.is_savage, "mercenaries forage and are their own faction")
	for cp in camps:
		check_eq(cp.owner_id, f.id)
		check(Hex.distance(cp.coord, state.cities[0].coord) >= int(cfg["min_city_distance"]), "camp far from the capital")
		for l in map.lair_coords():
			check(Hex.distance(cp.coord, l) >= int(cfg["min_lair_distance"]), "camp clear of lairs")
		check_eq(cp.garrison.size(), (cfg["guards"] as Array).size())
	check(Mercenaries.companies(state).is_empty(), "no companies at the start")
	# The same map places the same camps.
	var again := GameSetup.start(data, MapGenerator.generate(data, 2024))
	check_eq(Mercenaries.war_camps(again).map(func(cp) -> Vector2i: return cp.coord), camps.map(func(cp) -> Vector2i: return cp.coord))


func test_war_camps_muster_companies_on_schedule() -> void:
	var state := _state()
	state.data.mercenaries["first_muster_round"] = 1
	state.data.mercenaries["muster_every"] = 2
	state.data.mercenaries["companies_per_camp"] = 2
	_war_camp(state, Vector2i(10, 0))
	state.end_round()
	var list: Array = Mercenaries.companies(state)
	check_eq(list.size(), 1, "one company mustered")
	var u: Unit = list[0]
	check_eq(u.owner_id, state.mercenary_faction().id)
	check_eq(u.merc_kind, "sellswords")
	check_eq(u.merc_name, str(state.data.mercenaries["names"][0]))
	check_eq(u.troops.size(), Mercenaries.company_size(state))
	check(state.army_cap(state.army_general(u)) >= u.troops.size(), "the captain can lead the company")
	check_eq(state.unit_label(u), u.merc_name)
	for i in 8:
		state.end_round()
	check_eq(Mercenaries.companies(state).size(), 2, "up to companies_per_camp")


func test_free_company_without_a_bounty_stays_home_and_leaves_you_alone() -> void:
	var state := _state()
	var u := _company(state, Vector2i(6, 0))
	var mine := _army(state, 0, Vector2i(7, 0), ["infantry"])
	for i in 3:
		state.end_round()
	check(state.battle_log.is_empty(), "no attack without a bounty")
	check(Hex.distance(u.coord, u.merc_home) <= int(state.data.mercenaries["wander_range"]), "waits near its camp")
	var _unused = mine


func test_hiring_needs_range_and_gold_and_changes_sides() -> void:
	var state := _state()
	var u := _company(state, Vector2i(9, 0))
	check(Mercenaries.can_hire(state, 0, u).begins_with("Too far"), "out of range")
	u.coord = Vector2i(3, 0)
	state.get_faction(0).treasury["gold"] = 1.0
	check(Mercenaries.can_hire(state, 0, u).begins_with("Not enough gold"), "needs gold")
	state.get_faction(0).treasury["gold"] = 500.0
	var price := Mercenaries.hire_price(state, u)
	check(price > 0.0, "has a price")
	check(Mercenaries.hire(state, 0, u), "hired")
	check_eq(float(state.get_faction(0).treasury["gold"]), 500.0 - price)
	check_eq(u.owner_id, 0)
	for t in u.troops:
		check_eq(t.owner_id, 0)
	for m in state.general_chain(state.army_general(u)):
		check_eq(m.owner_id, 0)
	check_eq(u.contract_rounds, int(state.data.mercenaries["hire"]["contract_rounds"]))
	check(Mercenaries.is_hired(state, u), "under contract")
	check(Mercenaries.can_hire(state, 0, u) != "", "can't hire twice")


func test_hire_price_grows_with_tier_and_captain_level() -> void:
	var state := _state()
	var u := _company(state, Vector2i(3, 0))
	var base := Mercenaries.hire_price(state, u)
	check_eq(base, float(state.data.mercenaries["hire"]["gold_per_unit"]) * u.troops.size() * (1.0 + 0.1 * (state.army_general(u).level - 1)))
	u.troops[0].tier = 2
	check(Mercenaries.hire_price(state, u) > base, "a tier 2 unit costs more")
	var t2 := Mercenaries.hire_price(state, u)
	state.army_general(u).level += 2
	check(Mercenaries.hire_price(state, u) > t2, "a seasoned captain costs more")


func test_hired_company_keeps_to_itself_and_eats_no_supply() -> void:
	var state := _state()
	var city := state.cities[0]
	var u := _company(state, Vector2i(1, 0))
	Mercenaries.hire(state, 0, u)
	city.reserve.append(state.make_troop(0, "infantry"))
	check(state.can_add_to_army(u, city.reserve[0].id) != "", "can't add from the reserve")
	check(state.can_return_to_reserve(u, u.troops[0].id) != "", "can't send units back")
	check(state.can_split_army(u, [u.troops[0].id]) != "", "can't split")
	check(state.can_disband_army(u) != "", "can't disband")
	var mine := _army(state, 0, Vector2i(1, 1), ["infantry"])
	check(not state.join_targets(mine).has(u), "not a join target")
	check(state.can_join_army(mine, u) != "", "can't join it")
	check(state.can_send_reinforcements(city, u, [city.reserve[0].id]) != "", "can't reinforce it")
	var food := city.food
	u.coord = Vector2i(12, 0)  # far out of supply
	state.remove_unit(mine)
	city.reserve.clear()
	state.end_round()
	check_eq(u.starving_rounds, 0, "doesn't starve out of supply")
	var lines: Array = Forecast.turn_changes(state, 0)["food"]["lines"]
	check(not lines.any(func(l) -> bool: return str(l["label"]) == "Armies and garrisons"), "eats nothing from the cities")
	var _unused = food


func test_upkeep_is_paid_each_turn_and_the_contract_runs_out() -> void:
	var state := _state()
	state.data.mercenaries["hire"]["contract_rounds"] = 3
	var u := _company(state, Vector2i(2, 0))
	Mercenaries.hire(state, 0, u)
	var cost := Mercenaries.upkeep(state, u)
	check(cost > 0.0, "costs gold to keep")
	var fc: Dictionary = Forecast.turn_changes(state, 0)["gold"]
	check(fc["lines"].any(func(l) -> bool: return str(l["label"]) == u.merc_name and absf(float(l["amount"]) + cost) < 0.001), "the forecast shows their pay")
	state.end_round()
	check_eq(u.contract_rounds, 2)
	check_eq(u.owner_id, 0)
	state.end_round()
	state.end_round()
	check_eq(u.owner_id, state.mercenary_faction().id, "back to the Mercenaries when the contract ends")
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "company_left" and e["why"] == "contract_over"), "contract-over event")
	check(state.army_general(u).owner_id == u.owner_id, "the captain goes with them")


func test_unpaid_company_walks_off() -> void:
	var state := _state()
	var u := _company(state, Vector2i(2, 0))
	Mercenaries.hire(state, 0, u)
	state.data.mercenaries["hire"]["upkeep_per_unit"] = 1000.0  # more than the treasury holds
	state.end_round()
	check(Mercenaries.is_free(state, u), "left unpaid")
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "company_left" and e["why"] == "unpaid"), "unpaid event")


func test_extending_a_contract_costs_gold_and_adds_turns() -> void:
	var state := _state()
	var u := _company(state, Vector2i(2, 0))
	Mercenaries.hire(state, 0, u)
	var gold := float(state.get_faction(0).treasury["gold"])
	var price := Mercenaries.extend_price(state, u)
	var before := u.contract_rounds
	check(Mercenaries.extend(state, u), "extended")
	check_eq(u.contract_rounds, before + int(state.data.mercenaries["hire"]["extend_rounds"]))
	check_eq(float(state.get_faction(0).treasury["gold"]), gold - price)


func test_dismissed_company_steps_off_your_city() -> void:
	var state := _state()
	var u := _company(state, Vector2i(1, 0))
	Mercenaries.hire(state, 0, u)
	state.move_unit(u, Vector2i.ZERO)
	u.coord = Vector2i.ZERO
	Mercenaries.release(state, u, "dismissed")
	check(Mercenaries.is_free(state, u), "free again")
	check(state.city_at(u.coord) == null, "not left standing in your city")


func test_rebels_that_last_out_their_time_turn_mercenary() -> void:
	var state := _state()
	var home := _war_camp(state, Vector2i(12, -6))
	var band: Unit = Savages.spawn_band(state, "rebels", Vector2i(-10, 5), 2, Vector2i(-10, 5))
	band.band_rounds = 1
	var g = state.army_general(band)
	var tiers: Array = band.troops.map(func(t) -> int: return t.tier)
	state.end_round()
	check(state.units.has(band), "the band is still on the map")
	check_eq(band.band_kind, "")
	check_eq(band.merc_kind, "rebels")
	check(band.merc_name.begins_with("Free "), "named as a free company: %s" % band.merc_name)
	check_eq(band.owner_id, state.mercenary_faction().id)
	check_eq(band.merc_home, home.coord)
	check(state.army_general(band) == g and g.owner_id == band.owner_id, "keeps its leader")
	check_eq(band.troops.map(func(t) -> int: return t.tier), tiers)
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "rebels_mercenary"), "event")


func test_a_destroyed_company_leaves_no_homeless_captain() -> void:
	var state := _state()
	var u := _company(state, Vector2i(2, 2))
	Mercenaries.hire(state, 0, u)
	var n := state.generals.size()
	state._army_destroyed(u)
	check_eq(state.generals.size(), n - 1, "the captain doesn't join your generals")


func test_company_at_its_camp_recruits_with_bounty_gold() -> void:
	var state := _state()
	var camp := _war_camp(state, Vector2i(10, 0))
	var u := _company(state, Vector2i(10, 1), 2)
	u.merc_home = camp.coord
	state.army_general(u).level = 5
	state.mercenary_faction().treasury["gold"] = 100.0
	state.end_round()
	check_eq(u.troops.size(), 3, "bought a unit")
	check_eq(float(state.mercenary_faction().treasury["gold"]), 100.0 - float(state.data.mercenaries["recruit_cost"]))


func test_free_company_that_beats_a_city_plunders_it() -> void:
	var state := _state()
	var city := state.cities[0]
	var u := _company(state, Vector2i(1, 0), 5)
	for t in u.troops:
		t.tier = 5
		t.health = state.troop_max_health(t.type_id, 5)
	var report := state.attack(u, city.coord)
	check_eq(report["winner"], "attacker")
	check(report.get("plundered", false), "plundered")
	check_eq(city.owner_id, 0, "not taken")
