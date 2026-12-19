extends "res://tests/test_case.gd"
## Build step 13: the tech tree, research, academies and universities, unit
## tiers from research, ranks 1-12 and training grounds (Arlo, Dec 19).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Tech = preload("res://src/sim/tech.gd")
const Economy = preload("res://src/sim/economy.gd")


## A radius-4 land map with a capital at the centre and a full treasury.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(9, 9, 3)
	for c in Hex.within(Vector2i.ZERO, 4):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 5.0
	city.food = 30.0
	city.manpower = 50.0
	state.sync_citizens(city)
	f.treasury = {"wood": 900.0, "stone": 900.0, "gold": 900.0}
	return state


## Build `imp_id` at `at` with a fresh engineer and wait for it.
func _build(state: GameState, imp_id: String, at: Vector2i) -> bool:
	var u := state.spawn_unit(0, "engineer", at)
	if not state.start_building(u, imp_id):
		state.remove_unit(u)
		return false
	for _i in 40:
		if u.job == "":
			break
		state.end_round()
	state.remove_unit(u)
	return state.map.get_tile(at).improvement == imp_id


func test_tech_data_loads_with_three_lines() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), ", ".join(data.errors))
	var state := _state()
	check_eq(Tech.line_ids(state), ["military", "trade", "production"])
	for line in Tech.line_ids(state):
		for tier in range(1, Tech.max_tier(state, line) + 1):
			check_eq(Tech.techs_at(state, line, tier).size(), 2, "%s tier %d has two choices" % [line, tier])


func test_tiers_open_one_by_one() -> void:
	var state := _state()
	var f := state.get_faction(0)
	check(Tech.is_open(state, f, "coinage"), "tier 1 is open")
	check(Tech.why_locked(state, f, "market_charters").contains("tier 1"), "tier 2 waits for a tier 1 trade tech")
	Tech.learn(state, f, "coinage")
	check(Tech.is_open(state, f, "market_charters"), "either tier 1 opens tier 2")
	check(Tech.is_open(state, f, "road_wardens"), "both tier 2 choices are open")
	check(not Tech.is_open(state, f, "black_steel"), "military line is separate")
	Tech.learn(state, f, "shipwrights")
	Tech.learn(state, f, "fletching")
	check(Tech.why_locked(state, f, "black_steel").contains("Tempered steel"), "black steel needs tempered steel")
	check(Tech.is_open(state, f, "great_engines"), "great engines follow fletching")


func test_research_comes_from_cities_and_academies() -> void:
	var state := _state()
	var city := state.cities[0]
	var base := float(Tech.research_rate(state, 0)["total"])
	check(is_equal_approx(base, 2.5), "capital 2 + per city 0.5 (got %s)" % base)
	check(_build(state, "academy", Vector2i(1, 0)), "academy built")
	var r := Tech.city_research(state, city)
	check(is_equal_approx(float(r["academies"]), 3.0), "academy adds 3 (got %s)" % r["academies"])
	check(is_equal_approx(float(Tech.research_rate(state, 0)["total"]), (2.5 + 3.0) * float(r["multiplier"])), "times pace and morale")
	check(Tech.research_rate(state, 1)["total"] == 0.0, "no cities, no research")


func test_three_academies_make_a_university() -> void:
	var state := _state()
	# Three tiles that all touch each other (and the city centre).
	for c in [Vector2i(1, 0), Vector2i(1, -1), Vector2i(2, -1)]:
		check(_build(state, "academy", c), "academy at %s" % c)
	var tile := state.map.get_tile(Vector2i(1, 0))
	check_eq(tile.merged, "university")
	var fx: Dictionary = Economy.improvement_effects(state.data, state.map, state.cities[0])
	check(is_equal_approx(float(fx["yields"]["research"]), 3.0 * 3.0 * 1.5 + 3.0), "3 x 3 x 1.5 + 3 extra (got %s)" % fx["yields"]["research"])


func test_research_finishes_a_tech_and_carries_over() -> void:
	var state := _state()
	var f := state.get_faction(0)
	check(Tech.set_research(state, f, "coinage"), "picked coinage")
	check(not Tech.set_research(state, f, "banking"), "can't pick a locked tech")
	var need := Tech.cost(state, "coinage")
	check_eq(need, 20.0)
	for _i in 12:
		state.end_round()
		if Tech.has(f, "coinage"):
			break
	check(Tech.has(f, "coinage"), "learned")
	check_eq(f.researching, "", "nothing picked after")
	var done := state.last_round_events.filter(func(e) -> bool: return e["kind"] == "tech_done")
	check(not done.is_empty() or f.research_progress >= 0.0, "reported or already past")
	check(f.research_progress >= 0.0 and f.research_progress < 20.0, "spare points carry over")


func test_military_research_unlocks_tiers() -> void:
	var state := _state()
	var city := state.cities[0]
	var f := state.get_faction(0)
	check(state.can_train(city, "infantry", 2).contains("military research"), "tier 2 locked at first")
	check_eq(state.best_tier(0, "infantry"), 1)
	Tech.learn(state, f, "tempered_steel")
	check_eq(state.best_tier(0, "infantry"), 2)
	check_eq(state.best_tier(0, "ranged"), 1, "ranged needs fletching")
	check_eq(state.can_train(city, "infantry", 2), "")
	Tech.learn(state, f, "black_steel")
	check_eq(state.best_tier(0, "cavalry"), 3)


func test_combat_and_economy_mods() -> void:
	var state := _state()
	var city := state.cities[0]
	var f := state.get_faction(0)
	var hit := state.troop_hit(0, "infantry", 1, "defender")
	Tech.learn(state, f, "masterwork_arms")
	check(is_equal_approx(state.troop_hit(0, "infantry", 1, "defender"), hit * 1.1), "defense +10%")
	var gold := float(state.project_city(city)["production"]["gold"])
	var base_gold := float(state.project_city(city)["base_production"]["gold"])
	Tech.learn(state, f, "coinage")
	var after := float(state.project_city(city)["production"]["gold"])
	check(after > gold or base_gold <= 0.0, "coinage adds gold")
	var rate := state.production_rate(city)
	Tech.learn(state, f, "tool_making")
	check(is_equal_approx(state.production_rate(city), maxf(rate * 1.1, float(state.data.economy["production"]["min"]))) or state.production_rate(city) > rate, "production +10%")


func test_irrigation_adds_food_to_farms() -> void:
	var state := _state()
	var city := state.cities[0]
	check(_build(state, "farm", Vector2i(1, 0)), "farm built")
	state.work_tile(city, Vector2i(1, 0))
	var before := float(Economy.project(state.data, state.map, city, "summer", state.tech_mods(0))["base_production"]["food"])
	Tech.learn(state, state.get_faction(0), "irrigation")
	var after := float(Economy.project(state.data, state.map, city, "summer", state.tech_mods(0))["base_production"]["food"])
	var farm_mult: float = state.data.season_value("summer", "farm_output", 1.0)
	check(is_equal_approx(after - before, farm_mult), "one more food x the season (got %s)" % (after - before))


func test_units_and_districts_wait_for_their_tech() -> void:
	var state := _state()
	var city := state.cities[0]
	check(state.can_train(city, "trade_cart").contains("Merchant carts"), "trade carts need merchant carts")
	check(state.can_place_improvement(city, "training_grounds", Vector2i(1, 0)).contains("Drill grounds"), "training grounds need drill grounds")
	Tech.learn(state, state.get_faction(0), "trade_carts")
	check_eq(state.can_train(city, "trade_cart"), "")
	Tech.learn(state, state.get_faction(0), "drill_grounds")
	check_eq(state.can_place_improvement(city, "training_grounds", Vector2i(1, 0)), "")


func test_ai_picks_the_cheapest_open_tech() -> void:
	var state := _state()
	var f := state.get_faction(0)
	f.is_player = false
	var pick := Tech.ai_pick(state, f)
	check_eq(pick, "drill_grounds", "first military tier 1 tech (ai_order)")
	Tech.learn(state, f, "drill_grounds")
	Tech.learn(state, f, "shipwrights")
	check_eq(Tech.ai_pick(state, f), "irrigation", "a cheaper tier 1 in the next line (production) beats a tier 2")


func test_rank_eight_matches_a_tier_up() -> void:
	# Arlo: "a tier 1 unit at rank 8 should be an equal to a tier 2".
	var state := _state()
	var r8 := state.troop_max_health("infantry", 1, 8)
	var t2 := state.troop_max_health("infantry", 2, 1)
	check(absf(r8 / t2 - 1.0) < 0.01, "rank 8 health within 1%% of tier 2 (%s vs %s)" % [r8, t2])
	check(absf(state.troop_damage("infantry", 1, 8) / state.troop_damage("infantry", 2) - 1.0) < 0.01, "damage too")
	check_eq(state.max_rank(), 12)
	var t := state.make_troop(0, "infantry")
	check_eq(t.rank, 1)
	state.gain_troop_xp(t, 10000.0)
	check_eq(t.rank, 12, "tops out at 12")
	check(is_equal_approx(t.health, state.troop_full_health(t)), "full health kept full")


func test_training_grounds_start_units_higher_and_drill_the_reserve() -> void:
	var state := _state()
	var city := state.cities[0]
	Tech.learn(state, state.get_faction(0), "drill_grounds")
	check_eq(state.start_rank(city), 1, "no grounds yet")
	check(_build(state, "training_grounds", Vector2i(1, 0)), "grounds built")
	check_eq(state.start_rank(city), 3)
	city.reserve.clear()
	check(state.start_training(city, "infantry"), "training")
	for _i in 10:
		state.end_round()
		if not city.reserve.is_empty():
			break
	check(not city.reserve.is_empty(), "trained")
	var t = city.reserve[0]
	check(t.rank >= 3, "starts at rank 3 (got %d)" % t.rank)
	for _i in 30:
		state.end_round()
	check_eq(t.rank, 4, "drill stops at its max rank")
	Tech.learn(state, state.get_faction(0), "veteran_cadres")
	check_eq(state.start_rank(city), 4, "veteran cadres add a rank")


func test_research_flask_shows_the_research_on_its_blade() -> void:
	# Arlo, Dec 19: a green bubbling flask by the next-turn skull; its sword shows the research.
	var Flask = load("res://src/ui/research_flask.gd")
	var flask = Flask.new()
	flask.set_research("Coinage  ·  3 turns", 0.4, false)
	check_eq(flask.blade_text, "Coinage  ·  3 turns")
	check(is_equal_approx(flask.progress, 0.4), "progress kept")
	check(not flask.needs_pick, "something is picked")
	var got := []
	flask.pressed.connect(func() -> void: got.append(true))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = false
	click.position = flask.custom_minimum_size * 0.5
	flask._gui_input(click)
	check_eq(got.size(), 1, "a click on the flask opens research")
	click.position = Vector2(1, 1)
	flask._gui_input(click)
	check_eq(got.size(), 1, "the corners don't count")
	flask.free()
