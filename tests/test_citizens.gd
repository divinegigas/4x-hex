extends "res://tests/test_case.gd"
## Citizens, production and the new buildables (Arlo, Dec 11): a city works one
## tile per whole person (centre free), the player moves people between tiles,
## a production stat sets training and building speed, manufacturing raises it,
## markets add gold, lumber camps add wood, and engineers clear forests.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Economy = preload("res://src/sim/economy.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")


## A radius-5 grassland map with a forest strip to the west and hills to the
## east, a capital of 5 at the centre.
func _state(population: float = 5.0) -> GameState:
	var data := GameData.new()
	var map := HexMap.new(11, 11, 3)
	for c in Hex.within(Vector2i.ZERO, 5):
		var t := "grassland"
		if c.x <= -2:
			t = "forest"
		elif c.x >= 2:
			t = "hills"
		map.add_tile(Tile.new(c, t))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = population
	city.food = 40.0
	state.sync_citizens(city)
	f.treasury = {"wood": 200.0, "stone": 200.0, "gold": 200.0}
	return state


func test_citizen_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	for id in ["lumber_camp", "market", "manufacturing"]:
		check(data.improvements.has(id), "%s defined" % id)
	check(data.improvement("manufacturing").get("production", 0.0) > 0.0, "manufacturing adds production")
	check(data.improvement_doc.get("clearing", {}).has("forest"), "forests can be cleared")


func test_works_one_tile_per_whole_person() -> void:
	var state := _state(5.7)
	var city := state.cities[0]
	check_eq(state.citizen_slots(city), 5)
	check_eq(city.worked.size(), 5)
	check(not city.worked.has(city.coord), "the centre needs no citizen")
	check_eq(state.project_city(city)["tiles_worked"], 6, "centre + 5")
	check_eq(state.free_citizens(city), 0)


func test_new_citizens_pick_the_best_tile_for_the_focus() -> void:
	var state := _state(1.0)
	var city := state.cities[0]
	check_eq(city.worked.size(), 1)
	var picked: Vector2i = city.worked[0]
	check_eq(state.map.get_tile(picked).terrain, "grassland", "balanced likes food")
	state.set_city_focus(city, "materials", true)
	check(["forest", "hills"].has(state.map.get_tile(city.worked[0]).terrain), "wood and stone focus picks forest or hills")


func test_growth_and_shrinking_follow_population() -> void:
	var state := _state(3.0)
	var city := state.cities[0]
	city.population = 6.0
	state.sync_citizens(city)
	check_eq(city.worked.size(), 6, "new people put to work")
	city.population = 2.0
	state.sync_citizens(city)
	check_eq(city.worked.size(), 2, "worst tiles are left when the city shrinks")


func test_moving_a_citizen_by_hand() -> void:
	var state := _state(2.0)
	var city := state.cities[0]
	var hill := Vector2i(2, 0)
	check(not city.worked.has(hill), "hills not worked at first")
	var before: float = state.project_city(city)["base_production"]["stone"]
	var from = state.work_tile(city, hill)
	check(from != null and from != hill, "with nobody free, someone moved over")
	check(city.worked.has(hill), "hill worked")
	check_eq(city.worked.size(), 2, "still two people at work")
	check(float(state.project_city(city)["base_production"]["stone"]) > before, "stone comes in")
	check(state.stop_working(city, hill), "taken off")
	check_eq(state.free_citizens(city), 1)
	check_eq(state.can_work_tile(city, city.coord), "The city centre is always worked")


func test_idle_citizens_go_back_to_work_at_round_end() -> void:
	var state := _state(3.0)
	var city := state.cities[0]
	state.stop_working(city, city.worked[0])
	check_eq(state.free_citizens(city), 1)
	state.end_round()
	check_eq(state.free_citizens(city), 0)


func test_unworked_farm_yields_nothing() -> void:
	var state := _state(1.0)
	var city := state.cities[0]
	var at := Vector2i(-1, 1)
	state.place_improvement(city, "farm", at)
	state.reassign_citizens(city)
	check(city.worked.has(at), "the farm is the best tile")
	var worked: float = state.project_city(city)["base_production"]["food"]
	state.work_tile(city, Vector2i(1, 0))
	check(not city.worked.has(at), "moved off the farm")
	check(float(state.project_city(city)["base_production"]["food"]) < worked, "an unworked farm adds no food")


func test_production_rate_formula() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var cfg: Dictionary = state.data.economy["production"]
	var expected := float(cfg["base"]) + float(cfg["per_population"]) * 5.0
	check_eq(state.production_rate(city), expected)
	city.pace = "high"
	check_eq(state.production_rate(city), expected * float(state.data.pace("high")["output"]))
	city.pace = "normal"
	city.morale = 50.0
	check_eq(state.production_rate(city), maxf(expected * 0.5, float(cfg["min"])))


func test_manufacturing_raises_production_and_speeds_training() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var slow := state.train_rounds("settler", city)
	var slow_market := state.build_rounds("market", city)
	var rate := state.production_rate(city)
	state.place_improvement(city, "manufacturing", Vector2i(1, -1))
	var bonus := float(state.data.improvement("manufacturing")["production"])
	check_eq(state.production_rate(city), rate + bonus)
	check(state.train_rounds("settler", city) < slow, "training is faster (%d -> %d)" % [slow, state.train_rounds("settler", city)])
	check(state.build_rounds("market", city) < slow_market, "building is faster")


func test_training_finishes_when_production_covers_the_work() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	state.start_training(city, "engineer")
	var rate := state.production_rate(city)
	state.end_round()
	check_eq(city.training_progress, rate, "one round of production")
	var rounds := state.training_rounds_left(city)
	for _i in rounds:
		state.end_round()
	check_eq(city.training, "", "done")
	check_eq(state.units.size(), 1)


func test_districts_need_no_worker_and_yield_to_the_city() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var at := Vector2i(1, -1)
	state.work_tile(city, at)
	var before := Economy.project(state.data, state.map, city, "summer")
	state.place_improvement(city, "market", at)
	check(not city.worked.has(at), "nobody works the district tile")
	check_eq(city.worked.size(), 5, "that citizen found another tile")
	check_eq(state.can_work_tile(city, at), "Districts need no workers")
	var after := Economy.project(state.data, state.map, city, "summer")
	var gold := float(state.data.improvement("market")["yields"]["gold"])
	check_eq(float(after["base_production"]["gold"]) - float(before["base_production"]["gold"]), gold)


func test_engineers_build_at_the_citys_production_rate() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var eng := state.spawn_unit(0, "engineer", Vector2i(-1, 0))
	check(state.start_building(eng, "farm"), "farm started")
	var rate := state.production_rate(city)
	state.end_round()
	check_eq(eng.job_progress, rate)
	var slow_state := _state(1.0)
	var slow_city := slow_state.cities[0]
	check(slow_state.build_rounds("market", slow_city) > state.build_rounds("market", city), "a small city builds slower")


func test_lumber_camp_on_forest_adds_wood_when_worked() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var at := Vector2i(-2, 0)
	state.place_improvement(city, "farm", Vector2i(-1, 0))
	var eng := state.spawn_unit(0, "engineer", at)
	check_eq(state.can_build(eng, "lumber_camp"), "")
	state.place_improvement(city, "lumber_camp", at)
	state.work_tile(city, at)
	var s := state.map.get_tile(at).stats(state.data, "summer")
	var wood := float(state.data.terrain("forest")["base"]["wood"]) + float(state.data.improvement("lumber_camp")["yields"]["wood"])
	check_eq(s["wood"], wood)
	var grass_eng := state.spawn_unit(0, "engineer", Vector2i(1, 0))
	check(state.can_build(grass_eng, "lumber_camp").contains("can't go on"), "no lumber camp on grassland")


func test_engineers_clear_a_forest_into_plains() -> void:
	var state := _state(5.0)
	var at := Vector2i(-2, 0)
	var rule: Dictionary = state.data.improvement_doc["clearing"]["forest"]
	var eng := state.spawn_unit(0, "engineer", at)
	var changed: Array = []
	state.terrain_changed.connect(func(c: Vector2i) -> void: changed.append(c))
	check_eq(state.can_clear(eng), "")
	check(state.start_clearing(eng), "clearing started")
	check_eq(state.reachable(eng).size(), 0, "busy")
	var rounds := int(rule["rounds"])
	for i in rounds - 1:
		state.end_round()
		check_eq(state.map.get_tile(at).terrain, "forest", "still forest after %d" % (i + 1))
	var wood := float(state.get_faction(0).treasury["wood"])
	state.end_round()
	check_eq(state.map.get_tile(at).terrain, str(rule["becomes"]))
	check_eq(state.get_faction(0).treasury["wood"], wood + float(rule["gain"]["wood"]) + float(state.cities[0].last_report["production"]["wood"]))
	check_eq(changed, [at], "view told")
	check_eq(eng.job, "")
	check(state.can_clear(eng).begins_with("Nothing to clear"), "plains can't be cleared")


func test_clearing_rules() -> void:
	var state := _state(5.0)
	var city := state.cities[0]
	var at := Vector2i(-2, 0)
	state.place_improvement(city, "lumber_camp", at)
	var eng := state.spawn_unit(0, "engineer", at)
	check_eq(state.can_clear(eng), "Not on a developed tile")
	var settlers := state.spawn_unit(0, "settler", Vector2i(-3, 0))
	check(state.can_clear(settlers).contains("cannot clear"), "only engineers clear")
	var other := state.add_faction("Others", "humans", "#ff0000", false)
	state.map.get_tile(Vector2i(-4, 0)).owner_id = other.id
	var eng2 := state.spawn_unit(0, "engineer", Vector2i(-4, 0))
	check_eq(state.can_clear(eng2), "This land belongs to someone else")


func test_map_is_about_one_and_a_half_times_the_156x107_map() -> void:
	var data := GameData.new()
	var area := int(data.setup["map_width"]) * int(data.setup["map_height"])
	check(area >= 1.5 * 156 * 107 * 0.97 and area <= 1.5 * 156 * 107 * 1.03, "about 1.5x 156x107 (%d tiles)" % area)


func test_rivers_scale_with_map_size() -> void:
	var data := GameData.new()
	var gen := {"lake_fraction": 0.0}
	var small := MapGenerator.generate(data, 77, {"map_width": 40, "map_height": 28, "generation": gen})
	var big := MapGenerator.generate(data, 77, {"map_width": 90, "map_height": 62, "generation": gen})
	var count := func(m) -> int:
		var n := 0
		for c in m.tiles:
			if m.tiles[c].terrain == "river":
				n += 1
		return n
	check(int(count.call(big)) > int(count.call(small)) * 3, "more river on the big map (%d vs %d)" % [count.call(big), count.call(small)])


func test_player_border_is_blue_and_not_water() -> void:
	var data := GameData.new()
	var border := Color.html(data.race_border_color("humans"))
	check(border.b > 0.8 and border.b > border.r + 0.4, "blue")
	for id in ["ocean", "coast", "lake", "river"]:
		for season_id in data.season_order:
			var w := data.terrain_color(id, season_id)
			var diff := absf(w.r - border.r) + absf(w.g - border.g) + absf(w.b - border.b)
			check(diff > 0.45, "%s in %s is a different shade (%.2f)" % [id, season_id, diff])
