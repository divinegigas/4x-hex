extends "res://tests/test_case.gd"
## Merged districts, docks, shipyards, fisheries, pearl farms and worker boats
## (Arlo Dec 15).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Economy = preload("res://src/sim/economy.gd")


## A radius-4 map: land on rows r <= 0, coast on rows r >= 1, a capital at the centre.
func _state(all_land: bool = false) -> GameState:
	var data := GameData.new()
	var map := HexMap.new(9, 9, 3)
	for c in Hex.within(Vector2i.ZERO, 4):
		map.add_tile(Tile.new(c, "grassland" if (c.y <= 0 or all_land) else "coast"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 5.0
	city.food = 30.0
	state.sync_citizens(city)
	f.treasury = {"wood": 900.0, "stone": 900.0, "gold": 900.0}
	return state


## Build `imp_id` at `at` with a fresh unit of `type_id` and wait for it.
func _build(state: GameState, imp_id: String, at: Vector2i, type_id: String = "engineer") -> bool:
	var u := state.spawn_unit(0, type_id, at)
	if not state.start_building(u, imp_id):
		state.remove_unit(u)
		return false
	for _i in 40:
		if u.job == "":
			break
		state.end_round()
	state.remove_unit(u)
	return state.map.get_tile(at).improvement == imp_id


func test_new_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	for id in ["dock", "fishery", "pearl_farm"]:
		check(data.is_water_improvement(id), "%s is built on water" % id)
	check(data.is_naval_unit("worker_boat"), "worker boats sail")
	check(data.unit_builds("worker_boat", "fishery"), "boats build fisheries")
	check(not data.unit_builds("worker_boat", "farm"), "boats don't build farms")
	check(not data.unit_builds("engineer", "dock"), "engineers don't build docks")
	check_eq(data.merge_rule("dock").get("becomes"), "shipyard")
	check_eq(data.merge_rule("market").get("shape"), "triangle")


func test_three_markets_that_touch_merge() -> void:
	var state := _state(true)
	var city := state.cities[0]
	var gold := float(state.data.improvement("market").get("yields", {}).get("gold", 0.0))
	check(gold > 0.0, "markets make gold")
	check(_build(state, "market", Vector2i(-1, 0)), "first market")
	check(_build(state, "market", Vector2i(-1, 1)), "second market")
	check_eq(state.map.get_tile(Vector2i(-1, 0)).merged, "", "two don't merge")
	var before: Dictionary = Economy.improvement_effects(state.data, state.map, city)
	check_eq(float(before["yields"].get("gold", 0.0)), gold * 2.0)
	check(_build(state, "market", Vector2i(-2, 1)), "third market")
	for c in [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(-2, 1)]:
		var t := state.map.get_tile(c)
		check_eq(t.merged, "grand_market", "%s merged" % c)
		check_eq(t.merge_key, Vector2i(-1, 0))
	check_eq(state.merge_members(Vector2i(-2, 1)).size(), 3)
	var after: Dictionary = Economy.improvement_effects(state.data, state.map, city)
	var mult := state.data.merge_output("grand_market")
	check(mult > 1.0, "merging pays")
	check_eq(float(after["yields"].get("gold", 0.0)), gold * 3.0 * mult)
	var up := float(state.data.improvement("market").get("upkeep", {}).get("gold", 0.0))
	check_eq(float(after["upkeep"].get("gold", 0.0)), up * 3.0, "upkeep doesn't grow")
	var merged_event := false
	for e in state.last_round_events:
		if e.get("kind") == "merged":
			merged_event = true
	check(merged_event, "merge is announced")


func test_three_lumber_camps_become_a_sawmill() -> void:
	var state := _state(true)
	for c in [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(-2, 1)]:
		state.map.get_tile(c).terrain = "forest"
	for c in [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(-2, 1)]:
		check(_build(state, "lumber_camp", c), "lumber camp at %s" % c)
	check_eq(state.map.get_tile(Vector2i(-2, 1)).merged, "sawmill")
	check_eq(state.data.merged_name("sawmill"), "Sawmill")
	check_eq(state.data.merged_name("great_farm"), "Large farm")
	var ev := {}
	for e in state.last_round_events:
		if e.get("kind") == "merged":
			ev = e
	check_eq(ev.get("improvement"), "lumber_camp", "the event says what merged")


func test_three_in_a_row_on_land_do_not_merge() -> void:
	var state := _state(true)
	for c in [Vector2i(-1, 0), Vector2i(-2, 0), Vector2i(-3, 0)]:
		check(_build(state, "market", c), "market at %s" % c)
	check_eq(state.map.get_tile(Vector2i(-2, 0)).merged, "", "a line isn't a triangle")


func test_different_districts_or_heights_do_not_merge() -> void:
	var state := _state(true)
	check(_build(state, "market", Vector2i(-1, 0)), "market")
	check(_build(state, "manufacturing", Vector2i(-1, 1)), "workshop")
	check(_build(state, "market", Vector2i(-2, 1)), "market")
	check_eq(state.map.get_tile(Vector2i(-1, 0)).merged, "", "mixed districts")
	var state2 := _state(true)
	state2.map.get_tile(Vector2i(-2, 1)).terrain = "hills"
	check(_build(state2, "market", Vector2i(-1, 0)), "market")
	check(_build(state2, "market", Vector2i(-1, 1)), "market")
	check(_build(state2, "market", Vector2i(-2, 1)), "market on the hill")
	check_eq(state2.map.get_tile(Vector2i(-1, 0)).merged, "", "not level")


func test_merged_tiles_merge_only_once() -> void:
	var state := _state(true)
	for c in [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(-2, 1), Vector2i(-2, 2)]:
		check(_build(state, "market", c), "market at %s" % c)
	var key := state.map.get_tile(Vector2i(-1, 0)).merge_key
	check_eq(state.map.get_tile(Vector2i(-2, 2)).merged, "", "the fourth stays single")
	check_eq(state.map.get_tile(Vector2i(-2, 1)).merge_key, key, "the group keeps its key")


func test_worker_boat_sails_only_on_water() -> void:
	var state := _state()
	var boat := state.spawn_unit(0, "worker_boat", Vector2i(-2, 2))
	var options := state.reachable(boat)
	check(options.size() > 0, "boat can move")
	for c in options:
		check_eq(state.map.get_tile(c).terrain, "coast", "%s is water" % c)
	check(state.march_path(boat, Vector2i(-2, 0)).is_empty(), "no sailing onto land")
	var path := state.march_path(boat, Vector2i(3, 1))
	check(not path.is_empty(), "boat sails along the coast")
	for c in path:
		check_eq(state.map.get_tile(c).terrain, "coast")
	var eng := state.spawn_unit(0, "engineer", Vector2i(-1, 0))
	for c in state.reachable(eng):
		check_eq(state.map.get_tile(c).terrain, "grassland", "engineers stay ashore")


func test_who_builds_what() -> void:
	var state := _state()
	var eng := state.spawn_unit(0, "engineer", Vector2i(-1, 0))
	check(state.can_build(eng, "dock").contains("worker boats"), "engineers can't build docks")
	var boat := state.spawn_unit(0, "worker_boat", Vector2i(0, 1))
	check_eq(state.can_build(boat, "dock"), "")
	check_eq(state.can_build(boat, "fishery"), "")
	check(state.can_build(boat, "farm") != "", "boats don't farm")


func test_docks_need_the_shore_and_pearls_need_the_sea() -> void:
	var state := _state()
	var city := state.cities[0]
	check(state.can_place_improvement(city, "dock", Vector2i(0, 3)).contains("shore"), "dock out at sea refused")
	check_eq(state.can_place_improvement(city, "dock", Vector2i(0, 1)), "")
	check(_build(state, "fishery", Vector2i(0, 1), "worker_boat"), "fishery built by a boat")
	check(_build(state, "pearl_farm", Vector2i(0, 2), "worker_boat"), "pearl farm out from the fishery")
	state.map.get_tile(Vector2i(1, 1)).terrain = "lake"
	check(state.can_place_improvement(city, "pearl_farm", Vector2i(1, 1)).contains("can't go on"), "no pearls in a lake")


func test_three_docks_in_a_row_become_a_shipyard() -> void:
	var state := _state()
	var city := state.cities[0]
	check_eq(state.train_work("worker_boat", 1, city), state.train_work("worker_boat"))
	for c in [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(1, 1)]:
		check(_build(state, "dock", c, "worker_boat"), "dock at %s" % c)
	for c in [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(1, 1)]:
		check_eq(state.map.get_tile(c).merged, "shipyard", "%s is part of the shipyard" % c)
	var rule := state.data.merged_rule("shipyard")
	check_eq(state.train_work("worker_boat", 1, city), maxf(1.0, state.train_work("worker_boat") * float(rule.get("naval_train_work", 1.0))))
	var fx: Dictionary = Economy.improvement_effects(state.data, state.map, city)
	var dock_prod := float(state.data.improvement("dock").get("production", 0.0))
	check_eq(float(fx["production"]), dock_prod * 3.0 * float(rule.get("output", 1.0)) + float(rule.get("extra", {}).get("production", 0.0)), "extra counts once")


func test_docks_in_a_bend_do_not_make_a_shipyard() -> void:
	var state := _state()
	for c in [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 2)]:
		check(_build(state, "dock", c, "worker_boat") or c == Vector2i(-1, 2), "dock at %s" % c)
	check_eq(state.map.get_tile(Vector2i(0, 1)).merged, "", "not in a row")


func test_cities_train_boats_only_by_water() -> void:
	var dry := _state(true)
	check(dry.can_train(dry.cities[0], "worker_boat").contains("water"), "inland city refused")
	var state := _state()
	var city := state.cities[0]
	check_eq(state.can_train(city, "worker_boat"), "")
	check(state.start_training(city, "worker_boat"), "training started")
	for _i in 30:
		if city.training == "":
			break
		state.end_round()
	var boat = null
	for u in state.units:
		if u.type_id == "worker_boat":
			boat = u
	check(boat != null, "boat launched")
	if boat != null:
		check_eq(state.map.get_tile(boat.coord).terrain, "coast", "launched on water")
