extends "res://tests/test_case.gd"

const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")


func _state_with_tile(terrain: String) -> GameState:
	var data := GameData.new()
	var map := HexMap.new(1, 1, 1)
	map.add_tile(Tile.new(Vector2i.ZERO, terrain))
	return GameState.new(data, map)


func test_data_loads_cleanly() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), "data errors: %s" % ", ".join(data.errors))
	check_eq(data.season_order.size(), 4)


## A state whose winter never shifts, for calendar tests.
func _calendar_state() -> GameState:
	var state := _state_with_tile("grassland")
	state.data.winter_shift = {}
	return state


func test_rounds_cycle_seasons_and_years() -> void:
	var state := _calendar_state()
	check_eq(state.data.rounds_per_season, 3)
	check_eq(state.rounds_per_year(), 12)
	var seen: Array[String] = []
	for i in 13:
		seen.append(state.season())
		state.end_round()
	check_eq(seen, ["spring", "spring", "spring", "summer", "summer", "summer",
		"fall", "fall", "fall", "winter", "winter", "winter", "spring"] as Array[String])
	check_eq(state.round_number, 14)
	check_eq(state.year(), 2)
	check_eq(state.month(), 1)
	check_eq(state.month_of_season(), 2)


func test_months_count_1_to_12_from_the_start_of_spring() -> void:
	var state := _calendar_state()
	var months: Array[int] = []
	for i in 13:
		months.append(state.month_of_year())
		if i == 0:
			check_eq(state.season(), "spring")
		state.end_round()
	check_eq(months, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 1] as Array[int])


func test_season_changed_signal() -> void:
	var state := _calendar_state()
	var got: Array[String] = []
	state.season_changed.connect(func(s: String) -> void: got.append(s))
	for i in 6:
		state.end_round()
	check_eq(got, ["summer", "fall"] as Array[String])


func test_season_change_is_news() -> void:
	var state := _calendar_state()
	state.end_round()
	check(state.last_round_events.is_empty(), "no news mid-season")
	state.end_round()
	state.end_round()
	check_eq(state.last_round_events, [{"kind": "season", "season": "summer", "shift": ""}])


func test_winter_shift_chances_are_small() -> void:
	var data := GameData.new()
	var early := float(data.winter_shift["early_chance"])
	var late := float(data.winter_shift["late_chance"])
	check(early > 0.0 and early <= 0.02, "early chance %s" % early)
	check(late > 0.0 and late <= 0.02, "late chance %s" % late)


func test_winter_can_come_early() -> void:
	var state := _state_with_tile("grassland")
	state.data.winter_shift = {"season": "winter", "early_chance": 1.0, "late_chance": 0.0}
	# Months 7-9 are fall; with an early winter the ninth month is winter.
	check_eq(state.season_at(8), "fall")
	check_eq(state.season_at(9), "winter")
	check_eq(state.season_shift_at(9), "early")
	check_eq(state.season_at(10), "winter")
	check_eq(state.season_at(13), "spring")
	for i in 8:
		state.end_round()
	check_eq(state.season(), "winter")
	check_eq(state.last_round_events, [{"kind": "season", "season": "winter", "shift": "early"}])
	state.end_round()
	check(state.last_round_events.is_empty(), "winter's calendar start is not news when it came early")


func test_winter_can_stay_late() -> void:
	var state := _state_with_tile("grassland")
	state.data.winter_shift = {"season": "winter", "early_chance": 0.0, "late_chance": 1.0}
	check_eq(state.season_at(1), "spring", "the first spring has no winter before it")
	check_eq(state.season_at(9), "fall")
	check_eq(state.season_at(13), "winter")
	check_eq(state.season_shift_at(13), "late")
	check_eq(state.season_at(14), "spring")
	check_eq(state.year(), 1)
	for i in 12:
		state.end_round()
	check_eq(state.year(), 2)
	check_eq(state.season(), "winter")
	check_eq(state.month_of_season(), 4)
	check_eq(state.last_round_events, [{"kind": "season", "season": "winter", "shift": "late"}])
	state.end_round()
	check_eq(state.season(), "spring")


func test_winter_shifts_are_rare_and_repeatable() -> void:
	var state := _state_with_tile("grassland")
	var early := 0
	var late := 0
	for y in range(1, 2001):
		var roll := state.winter_roll(y)
		early += int(roll["early"])
		late += int(roll["late"])
	# 2% of 2000 years is 40; allow plenty of room for chance.
	check(early > 15 and early < 75, "early winters: %d" % early)
	check(late > 15 and late < 75, "late winters: %d" % late)
	var again := _state_with_tile("grassland")
	for y in range(1, 200):
		check_eq(again.winter_roll(y), state.winter_roll(y), "year %d" % y)


func test_seasonal_stats_follow_doc() -> void:
	var state := _state_with_tile("grassland")
	var tile := state.map.get_tile(Vector2i.ZERO)
	var base: Dictionary = state.data.terrain("grassland")["base"]
	var base_food := float(base["food"])
	var base_move := float(base["move_cost"])
	var spring := tile.stats(state.data, "spring")
	var summer := tile.stats(state.data, "summer")
	var fall := tile.stats(state.data, "fall")
	var winter := tile.stats(state.data, "winter")
	check_eq(spring["food"], base_food * 0.5, "spring farm output x0.5")
	check_eq(summer["food"], base_food, "summer baseline")
	check_eq(fall["food"], base_food * 2.0, "fall farm output x2")
	check(float(winter["food"]) < base_food * 0.25, "winter food almost none")
	check_eq(summer["move_cost"], base_move * 0.5, "summer movement x0.5")
	check_eq(winter["move_cost"], base_move * 2.0, "winter movement x2")


func test_season_override_applies_before_multipliers() -> void:
	var state := _state_with_tile("grassland")
	state.data.terrains["grassland"]["season_overrides"] = {"winter": {"food": 10.0, "passable": false}}
	var tile := state.map.get_tile(Vector2i.ZERO)
	var winter := tile.stats(state.data, "winter")
	check_eq(winter["food"], 10.0 * state.data.season_value("winter", "farm_output"))
	check_eq(winter["passable"], false)
	check_eq(tile.stats(state.data, "summer")["passable"], true)


func test_ravaged_tiles_recover_over_seasons() -> void:
	var state := _state_with_tile("forest")
	var tile := state.map.get_tile(Vector2i.ZERO)
	var normal_wood := float(tile.stats(state.data, "summer")["wood"])
	state.data.winter_shift = {}
	tile.ravaged_seasons = 2
	var mult := float(state.data.setup["ravaged_yield_multiplier"])
	check_eq(tile.stats(state.data, "summer")["wood"], normal_wood * mult)
	for i in 3:
		state.end_round()
	check(tile.is_ravaged(), "still ravaged after one season")
	state.end_round()
	check(tile.is_ravaged(), "a month is not a season")
	state.end_round()
	state.end_round()
	check(not tile.is_ravaged(), "recovered after two seasons")
	check_eq(tile.stats(state.data, "summer")["wood"], normal_wood)
