extends "res://tests/test_case.gd"
## Second tweak batch (Arlo, Dec 17): borders grow toward a missing wood or
## stone source, starting capitals get wood and stone in reach, and a settler's
## new city starts with one infantry.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


func _map(radius: int = 7) -> HexMap:
	var map := HexMap.new(15, 15, 5)
	for c in Hex.within(Vector2i.ZERO, radius):
		map.add_tile(Tile.new(c, "grassland"))
	return map


func _state(map: HexMap) -> GameState:
	var state := GameState.new(GameData.new(), map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 4.0
	state.sync_citizens(city)
	return state


func test_border_prefers_a_missing_resource_one_ring_out() -> void:
	var map := _map()
	# A forest one ring past the border's nearest free ring.
	var forest := Vector2i(4, 0)
	map.get_tile(forest).terrain = "forest"
	var state := _state(map)
	var city := state.cities[0]
	check(state.missing_resources(city).has("wood"), "no wood yet")
	check(not state.border_candidates(city).has(forest), "not touching the border yet")
	# Take the ring-3 tile in front of the forest so it touches the border.
	var front := state.map.get_tile(Vector2i(3, 0))
	front.owner_id = city.owner_id
	front.city_id = city.id
	check_eq(state.next_border_tile(city), forest, "the forest comes before the rest of ring 3")
	state.grow_border(city)
	check(not state.missing_resources(city).has("wood"), "wood found")


func test_border_without_a_gap_takes_the_nearest() -> void:
	var state := _state(_map())
	var city := state.cities[0]
	check_eq(Hex.distance(state.next_border_tile(city), city.coord), 3, "plain land: nearest ring first")


func test_nothing_missing_once_the_city_has_both() -> void:
	var map := _map()
	map.get_tile(Vector2i(1, 0)).terrain = "forest"
	map.get_tile(Vector2i(-1, 0)).terrain = "hills"
	var state := _state(map)
	check(state.missing_resources(state.cities[0]).is_empty(), "wood and stone both in the border")


func test_start_gets_wood_and_stone_in_reach() -> void:
	var map := _map()
	var state := GameState.new(GameData.new(), map)
	var changed := state.ensure_start_resources(Vector2i.ZERO)
	check_eq(changed.size(), 2, "one forest and one hill made")
	var terrains := {}
	for c in Hex.within(Vector2i.ZERO, 2):
		terrains[map.get_tile(c).terrain] = true
	check(terrains.has("forest") and terrains.has("hills"), "both sources within 2 tiles")
	check_eq(map.get_tile(Vector2i.ZERO).terrain, "grassland", "the city tile stays")


func test_start_already_with_sources_is_left_alone() -> void:
	var map := _map()
	map.get_tile(Vector2i(2, 0)).terrain = "forest"
	map.get_tile(Vector2i(0, 2)).terrain = "mountains"
	var state := GameState.new(GameData.new(), map)
	check_eq(state.ensure_start_resources(Vector2i.ZERO).size(), 0, "nothing changed")


func test_new_settlement_gets_one_infantry() -> void:
	var state := _state(_map())
	var settler := state.spawn_unit(0, "settler", Vector2i(6, 0))
	var city = state.found_city_with(settler)
	check(city != null, "city founded")
	check_eq(city.reserve.size(), 1, "one troop in reserve")
	check_eq(city.reserve[0].type_id, "infantry")


const Deposits = preload("res://src/sim/deposits.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")


func test_deposit_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	check(Deposits.kinds(data).has("gold"), "gold deposits exist")
	check(float(Deposits.def(data, "gold")["yields"]["gold"]) > 0.0, "gold deposits give gold")


func test_deposit_adds_its_yield_and_more_when_mined() -> void:
	var data := GameData.new()
	var t := Tile.new(Vector2i.ZERO, "hills")
	var before := float(t.neutral_stats(data)["gold"])
	t.deposit = "gold"
	var with_deposit := float(t.neutral_stats(data)["gold"])
	check_eq(with_deposit - before, 3.0, "deposit yield")
	t.improvement = "mine"
	check(float(t.neutral_stats(data)["gold"]) > with_deposit + 1.9, "a mine adds more")


func test_deposits_keep_away_from_starts_and_have_lairs() -> void:
	var map := _map(12)
	var state := GameState.new(GameData.new(), map)
	state.data.deposits["gold"]["min_count"] = 2
	state.data.deposits["gold"]["min_start_distance"] = 6
	state.data.deposits["gold"]["min_spacing"] = 4
	for c in map.tiles:
		map.get_tile(c).terrain = "hills" if posmod(c.x + c.y, 3) == 0 else "plains"
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	state.found_city(f.id, Vector2i.ZERO, "Ashford")
	var placed := Deposits.place(state, true)
	check(placed.size() >= 2, "at least two placed (%d)" % placed.size())
	for c in placed:
		check(Hex.distance(c, Vector2i.ZERO) >= 6, "%s far from the start" % c)
		var guarded := false
		for n in Hex.within(c, 2):
			if map.get_tile(n) != null and map.get_tile(n).savage_spawn:
				guarded = true
		check(guarded, "%s has a lair spawn within 2" % c)


func test_a_new_game_has_deposits_and_rivals_keep_clear() -> void:
	var data := GameData.new()
	var map = MapGenerator.generate(data, 20251218)
	var state = GameSetup.start(data, map)
	var placed := Deposits.coords(state)
	check(placed.size() >= int(data.deposits["gold"]["min_count"]), "deposits placed (%d)" % placed.size())
	var min_start := int(data.deposits["gold"]["min_start_distance"])
	for city in state.cities:
		var f = state.get_faction(city.owner_id)
		if f.is_city_state:
			continue
		for c in placed:
			check(Hex.distance(c, city.coord) >= min_start, "%s too near %s" % [c, city.city_name])
	var lairs: Array = state.camps.filter(func(cp) -> bool: return cp.lair_kind != "")
	for c in placed:
		var near := false
		for l in lairs:
			if Hex.distance(l.coord, c) <= int(data.deposits["gold"]["lair_radius"]):
				near = true
		check(near, "%s guarded by a lair" % c)
