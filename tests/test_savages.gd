extends "res://tests/test_case.gd"
## Savages (build step 9, src/sim/savages.gd): lairs, bands that spawn,
## raid, plunder and can be cleared, and rebel bands.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Savages = preload("res://src/sim/savages.gd")


## A radius-12 grassland map: the player's capital at the centre and one
## savage lair 6 tiles east.
func _state(lair := Vector2i(6, 0)) -> GameState:
	var data := GameData.new()
	var map := HexMap.new(25, 25, 6)
	for c in Hex.within(Vector2i.ZERO, 12):
		map.add_tile(Tile.new(c, "grassland"))
	if lair != GameState.NO_TILE:
		map.get_tile(lair).savage_spawn = true
	var state := GameState.new(data, map)
	state.rng.seed = 11
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.setup_generals(f, city)
	Savages.place_lairs(state)
	return state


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


func _band(state: GameState, at: Vector2i, size: int = 2) -> Unit:
	return Savages.spawn_band(state, "barbarians", at, size, at)


func test_savages_data_loads_and_setup_places_lairs() -> void:
	var data := GameData.new()
	check(not data.savages.is_empty(), "savages.json loads")
	var map := MapGenerator.generate(data, 2024)
	var state := GameSetup.start(data, map)
	var lairs: Array = Savages.lairs(state)
	check_eq(lairs.size(), map.lair_coords().size())
	var f := state.savage_faction()
	check(f.is_savage and f.forages and not f.is_player, "savages forage and are not a player")
	for l in lairs:
		check_eq(l.owner_id, f.id)
		check(map.get_tile(l.coord).savage_spawn, "lair on a spawn tile")
		check_eq(l.garrison.size(), (data.savages["lair"]["guards"] as Array).size())
	check(Savages.bands(state).is_empty(), "no bands at the start")


func test_lair_sleeps_until_a_city_is_near() -> void:
	var state := _state(Vector2i(12, 0))
	state.data.savages["first_spawn_round"] = 1
	state.data.savages["lair"]["wake_range"] = 6
	for i in 10:
		state.end_round()
	check(Savages.bands(state).is_empty(), "a lair 12 tiles away stays asleep")
	state.data.savages["lair"]["wake_range"] = 14
	for i in 2:
		state.end_round()
	check(not Savages.bands(state).is_empty(), "it wakes when a city is in range")


func test_awake_lair_spawns_on_schedule_up_to_its_cap() -> void:
	var state := _state()
	var first := int(state.data.savages["first_spawn_round"])
	while state.round_number < first:
		check(Savages.bands(state).is_empty(), "nothing before round %d" % first)
		state.end_round()
	# The band may march off and fight; count spawns from the events.
	var spawned := 0
	for i in 40:
		state.end_round()
		for e in state.last_round_events:
			if e["kind"] == "savage_band":
				spawned += 1
		check(Savages.bands(state).size() <= int(state.data.savages["bands_per_lair"]), "at most bands_per_lair out")
	check(spawned >= 2, "the lair keeps sending bands (%d)" % spawned)


func test_band_attacks_an_army_in_reach() -> void:
	var state := _state(GameState.NO_TILE)
	var mine := _army(state, 0, Vector2i(3, 3), ["infantry"])
	var band := _band(state, Vector2i(5, 3))
	check(band != null, "band spawned")
	check_eq(band.owner_id, state.savage_faction().id)
	state.end_round()
	var attacked := false
	for e in state.last_round_events:
		if e["kind"] == "savage_attack" and e["report"]["attacker_owner"] == band.owner_id:
			attacked = true
	check(attacked, "the band attacked the army next to it")
	check(state.battle_log.size() > 0, "battle logged")
	var _unused = mine


func test_band_ravages_improved_tile_it_stands_on() -> void:
	var state := _state(GameState.NO_TILE)
	var city := state.cities[0]
	# Out of aggro range of the city, so ravaging is its best move.
	var at := Vector2i(-8, 8)
	state.place_improvement(city, "farm", at)
	var band := _band(state, at)
	band.coord = at
	state.end_round()
	check(state.map.get_tile(at).is_ravaged(), "the farm is ravaged")
	var seen := false
	for e in state.last_round_events:
		if e["kind"] == "ravaged" and e["coord"] == at:
			seen = true
	check(seen, "ravage event")


func test_band_that_wins_plunders_a_city_and_does_not_take_it() -> void:
	var state := _state(GameState.NO_TILE)
	var city := state.cities[0]
	city.population = 6.0
	state.get_faction(0).treasury["gold"] = 100.0
	var band := _band(state, Vector2i(1, 0), 1)
	band.troops.clear()
	for i in 5:
		band.troops.append(state.make_troop(band.owner_id, "infantry", 5))
	band.moves_left = state.unit_max_moves(band)
	var report := state.attack(band, city.coord)
	check_eq(report["winner"], "attacker")
	check(report.get("plundered", false), "plundered")
	check_eq(city.owner_id, 0, "the city stays the player's")
	check_eq(state.get_faction(0).treasury["gold"], 75.0)
	check_eq(city.population, 5.0)
	check_eq(city.plundered_round, state.round_number)


func test_no_bands_in_the_first_year() -> void:
	var state := _state()
	var first := int(state.data.savages["first_spawn_round"])
	check(first >= 12, "a year of grace (%d)" % first)
	while state.round_number < first - 1:
		state.end_round()
	check(Savages.bands(state).is_empty(), "no bands before round %d" % first)


func test_a_plundered_city_is_left_alone_for_a_while() -> void:
	var state := _state(GameState.NO_TILE)
	var city := state.cities[0]
	city.plundered_round = state.round_number
	var band := _band(state, Vector2i(1, 0))
	check(not Savages._hostile(state, band, city.coord), "not a target right after a plunder")
	state.round_number += int(state.data.savages["plunder_cooldown"])
	check(Savages._hostile(state, band, city.coord), "a target again after the cooldown")


func test_clearing_a_lair_stops_spawns_and_pays_a_reward() -> void:
	var state := _state()
	var lair := state.lair_at(Vector2i(6, 0))
	check(lair != null, "lair placed")
	lair.health = 1.0
	var gold := float(state.get_faction(0).treasury["gold"])
	var army := _army(state, 0, Vector2i(5, 0), ["infantry", "infantry", "cavalry", "ranged"], 4)
	check(state.is_enemy_target(0, lair.coord), "a lair can be attacked")
	var report := state.attack(army, lair.coord)
	check_eq(report["winner"], "attacker")
	check(report.get("lair_cleared", false), "lair cleared")
	check(state.lair_at(Vector2i(6, 0)) == null, "lair gone")
	check(not state.map.get_tile(Vector2i(6, 0)).savage_spawn, "tile no longer spawns")
	check_eq(float(state.get_faction(0).treasury["gold"]), gold + float(state.data.savages["clear_reward"]["gold"]))


func test_bands_do_not_attack_their_own_lairs() -> void:
	var state := _state()
	var band := _band(state, Vector2i(6, 0))
	var targets: Array = state.attack_targets(band).filter(func(c) -> bool: return Savages._hostile(state, band, c))
	check(not targets.has(Vector2i(6, 0)), "own lair is not a target")


func test_rebels_leave_as_a_band_and_disband_later() -> void:
	var state := _state(GameState.NO_TILE)
	var city := state.cities[0]
	city.rebels = 2.5
	state.end_round()
	var rebels: Array = Savages.bands(state).filter(func(u) -> bool: return u.band_kind == "rebels")
	check_eq(rebels.size(), 1)
	check(city.rebels < 2.0, "rebels left the city")
	var rounds := int(state.data.savages["rebels"]["savage_rounds"])
	for i in rounds + 1:
		state.end_round()
	rebels = Savages.bands(state).filter(func(u) -> bool: return u.band_kind == "rebels" and u.id == rebels[0].id)
	check(rebels.is_empty(), "the rebel band is gone after %d rounds" % rounds)


func test_a_destroyed_band_leaves_no_homeless_chieftain() -> void:
	var state := _state(GameState.NO_TILE)
	var band := _band(state, Vector2i(2, 2))
	var n := state.generals.size()
	state._army_destroyed(band)
	check_eq(state.generals.size(), n - 1)
