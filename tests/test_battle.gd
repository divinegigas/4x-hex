extends "res://tests/test_case.gd"
## Auto-resolved battles, the battle preview, capturing cities, raiding camps
## and pillaging roads (build step 7, src/sim/battle.gd + GameState.attack).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Camp = preload("res://src/sim/camp.gd")
const Battle = preload("res://src/sim/battle.gd")


## A radius-10 grassland map: the player's capital at the centre, a rival
## city 6 tiles east, a rival general waiting in it.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(21, 21, 5)
	for c in Hex.within(Vector2i.ZERO, 10):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 7
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var rival := state.add_faction("Rivals", "humans", "#aa2222", false)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	var rcity := state.found_city(rival.id, Vector2i(6, 0), "Grimhold")
	state.setup_generals(f, city)
	state.setup_generals(rival, rcity)
	return state


## An army of `types` for `owner` at `at` (general made on the spot).
func _army(state: GameState, owner: int, at: Vector2i, types: Array) -> Unit:
	var g = state._add_general(owner, "G%d" % state.generals.size(), null)
	var u := Unit.new(state._next_unit_id, "army", owner, at)
	state._next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	for t in types:
		u.troops.append(state.make_troop(owner, str(t)))
	u.moves_left = state.unit_max_moves(u)
	state.units.append(u)
	return u


func _winter(state: GameState) -> void:
	for r in range(1, 30):
		if state.season_at(r) == "winter":
			state.round_number = r
			return


func test_data_loads_without_errors() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), "no data errors: %s" % ", ".join(data.errors))
	check(data.battle.has("_notes"), "battle.json explains itself")


func test_hit_follows_the_formula() -> void:
	var state := _state()
	var u := _army(state, 0, Vector2i(3, 0), ["infantry"])
	var f: Dictionary = Battle.engagement(state, u, Vector2i(6, 0))["attacker"]["fighters"][0]
	var base := state.troop_damage("infantry", 1) * Battle.season_mult(state, "attacker") \
		* state.general_mult(u, "infantry", "attacker", "city")
	check_eq(Battle.hit_before_luck(state, f, "cavalry", 1.0), base * 2.0, "x2 against the type it counters")
	check_eq(Battle.hit_before_luck(state, f, "ranged", 1.0), base, "x1 otherwise")
	u.morale = 50.0
	f = Battle.engagement(state, u, Vector2i(6, 0))["attacker"]["fighters"][0]
	check_eq(Battle.hit_before_luck(state, f, "ranged", 1.0), base * 0.5, "morale 50 halves it")


func test_siege_is_weak_against_units_and_strong_against_walls() -> void:
	var state := _state()
	check_eq(Battle.type_mult(state, "siege", "infantry"), 0.5, "weak vs units")
	check_eq(Battle.type_mult(state, "siege", ""), 2.0, "strong vs walls")
	check_eq(Battle.type_mult(state, "infantry", ""), 1.0, "others hit walls normally")


func test_winter_slows_attackers() -> void:
	var state := _state()
	_winter(state)
	check_eq(Battle.season_mult(state, "attacker"), 0.8, "attacking in winter")
	check_eq(Battle.season_mult(state, "defender"), 1.0, "defending in winter")


func test_units_strike_what_they_counter() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(5, -1), ["infantry"])
	var them := _army(state, 1, Vector2i(5, 0), ["ranged", "cavalry", "infantry"])
	var eng: Dictionary = Battle.engagement(state, me, them.coord)
	var hp: Array = [100.0, 100.0, 100.0]
	check_eq(Battle.pick_target(state, eng["attacker"]["fighters"][0], eng["defender"]["fighters"], hp), 1, "infantry go for the cavalry")
	hp = [30.0, 0.0, 100.0]
	check_eq(Battle.pick_target(state, eng["attacker"]["fighters"][0], eng["defender"]["fighters"], hp), 0, "no cavalry left: the weakest")


func test_same_dice_same_battle() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(5, -1), ["infantry", "ranged", "cavalry"])
	var them := _army(state, 1, Vector2i(5, 0), ["infantry", "ranged", "cavalry"])
	var eng: Dictionary = Battle.engagement(state, me, them.coord)
	var a := RandomNumberGenerator.new()
	a.seed = 42
	var b := RandomNumberGenerator.new()
	b.seed = 42
	check_eq(Battle.simulate(state, eng, a), Battle.simulate(state, eng, b), "same seed, same fight")


func test_preview_gives_odds_and_ranges_without_touching_the_game() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(4, -2), ["infantry", "infantry", "infantry", "infantry"])
	var them := _army(state, 1, Vector2i(4, -1), ["cavalry"])
	var before := state.rng.state
	var p := state.battle_preview(me, them.coord)
	check(not p.is_empty(), "preview made")
	check_eq(state.rng.state, before, "the game's dice are untouched")
	check_eq(them.troops[0].health, 100.0, "no one is hurt by a preview")
	check(float(p["win_chance"]) > 0.95, "four infantry beat one cavalry (%.2f)" % float(p["win_chance"]))
	check(float(p["dealt_low"]) <= float(p["dealt_high"]), "a damage range")
	check(not (p["lines"]["attacker"] as PackedStringArray).is_empty(), "hit math shown")
	check(str(p["lines"]["attacker"][0]).contains("x2 type"), "shows the counter: %s" % p["lines"]["attacker"][0])


func test_wiped_army_is_lost_and_its_general_goes_home() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(4, -2), ["infantry", "infantry", "infantry", "infantry"])
	var them := _army(state, 1, Vector2i(4, -1), ["cavalry"])
	them.troops[0].health = 5.0
	var g = state.army_general(them)
	var r := state.attack(me, them.coord)
	check_eq(r["winner"], "attacker", "won")
	check_eq(r["defender_fate"], "lost", "the one cavalry unit fell")
	check(state.get_unit(them.id) == null, "army gone")
	check_eq(g.city_id, state.city_at(Vector2i(6, 0)).id, "its general went home to Grimhold")
	check_eq(me.moves_left, state.unit_max_moves(me) - 1.0, "a won attack costs one move (repeat attacks, Dec 17)")
	check(me.morale > 100.0, "winning lifts morale")
	check_eq(state.battle_log.size(), 1, "logged")


func test_beaten_army_falls_back_away_from_the_attacker() -> void:
	var state := _state()
	var them := _army(state, 1, Vector2i(2, -4), ["infantry", "infantry", "infantry"])
	var back: Variant = state.retreat_tile(them, Vector2i(1, -4))
	check(back != null, "somewhere to go")
	check_eq(Hex.distance(back, Vector2i(1, -4)), 2, "steps away from the attacker")
	check_eq(Hex.distance(back, them.coord), 1, "one tile")


func test_boxed_in_army_is_lost() -> void:
	var state := _state()
	var them := _army(state, 1, Vector2i(2, -4), ["infantry"])
	for c in Hex.ring(them.coord, 1):
		state.spawn_unit(0, "settler", c)
	check(state.retreat_tile(them, Vector2i(1, -4)) == null, "no way out")


func test_attack_needs_reach_and_moves() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(0, -5), ["infantry"])
	var them := _army(state, 1, Vector2i(0, -2), ["infantry"])
	check(state.can_attack(me, them.coord).begins_with("Too far"), "three tiles away with 2 moves: %s" % state.can_attack(me, them.coord))
	me.coord = Vector2i(0, -4)
	check_eq(state.can_attack(me, them.coord), "", "one step, then attack")
	check(state.attack_targets(me).has(them.coord), "ringed in red")
	var r := state.attack(me, them.coord)
	check(not r.is_empty(), "fought")
	check(Hex.distance(me.coord, them.coord) <= 1 or state.get_unit(them.id) == null or r["defender_fate"] == "fell back", "stepped next to it")
	me.moves_left = 0.0
	check_eq(state.can_attack(me, Vector2i(6, 0)), "No moves left this turn", "no moves")
	var settlers = state.spawn_unit(0, "settler", Vector2i(-3, 3))
	check(state.can_attack(settlers, Vector2i(6, 0)).contains("army"), "only armies attack")


func test_taking_an_empty_city() -> void:
	var state := _state()
	var rcity := state.city_at(Vector2i(6, 0))
	var waiting: Array = state.generals_in(rcity)
	check_eq(waiting.size(), 1, "a rival general waits there")
	var me := _army(state, 0, Vector2i(5, 0), ["infantry", "infantry"])
	var r := state.attack(me, rcity.coord)
	check_eq(r["winner"], "attacker", "no defenders")
	check(r.get("captured", false), "captured")
	check_eq(rcity.owner_id, 0, "Grimhold is ours")
	check_eq(state.map.get_tile(Vector2i(7, 0)).owner_id, 0, "its land came with it")
	check_eq(me.coord, rcity.coord, "the army marched in")
	check(not state.generals.has(waiting[0]), "their general had nowhere to flee")
	check(rcity.morale < 100.0, "the city is unhappy")


func test_reserve_defends_its_city() -> void:
	var state := _state()
	var rcity := state.city_at(Vector2i(6, 0))
	for i in 6:
		rcity.reserve.append(state.make_troop(1, "infantry"))
	var me := _army(state, 0, Vector2i(5, 0), ["infantry"])
	var r := state.attack(me, rcity.coord)
	check_eq(r["winner"], "defender", "six defenders behind walls hold")
	check_eq(rcity.owner_id, 1, "still theirs")
	check(me.morale < 100.0, "losing hurts morale")


func test_raiding_a_camp() -> void:
	var state := _state()
	var camp := Camp.new(0, "Rival camp", 1, Vector2i(0, 5), 200.0)
	camp.food = 12.0
	state.camps.append(camp)
	var me := _army(state, 0, Vector2i(0, 4), ["infantry"])
	var r := state.attack(me, camp.coord)
	check_eq(r["winner"], "attacker", "empty camp")
	check_eq(camp.food, 12.0 * 0.8, "a fifth of its food taken")
	check_eq(camp.health, 150.0, "walls battered by a quarter")
	camp.health = 30.0
	me.moves_left = 2.0
	r = state.attack(me, camp.coord)
	check(r.get("camp_destroyed", false), "knocked down")
	check(state.camp_at(Vector2i(0, 5)) == null, "gone from the map")


func test_siege_batters_camp_walls() -> void:
	var state := _state()
	var camp := Camp.new(0, "Rival camp", 1, Vector2i(0, 5), 200.0)
	for i in 3:
		camp.garrison.append(state.make_troop(1, "infantry"))
	state.camps.append(camp)
	var me := _army(state, 0, Vector2i(0, 4), ["siege", "infantry", "infantry", "infantry"])
	var eng: Dictionary = Battle.engagement(state, me, camp.coord)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var r := Battle.simulate(state, eng, rng)
	check(float(r["wall_damage"]) > 0.0, "the siege unit hit the walls")
	check(Battle.fort_mult(state, "camp", 1.0) > Battle.fort_mult(state, "camp", 0.5), "battered walls protect less")


func test_civilians_are_taken_without_a_fight() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(0, -3), ["infantry"])
	var settlers = state.spawn_unit(1, "settler", Vector2i(0, -4))
	var r := state.attack(me, settlers.coord)
	check_eq(r["winner"], "attacker", "taken")
	check(state.get_unit(settlers.id) == null, "gone")


func test_pillaging_an_enemy_road() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(0, -3), ["infantry"])
	state.map.get_tile(me.coord).road_owner = 0
	check_eq(state.can_pillage(me), "No enemy road here", "our own road")
	state.map.get_tile(me.coord).road_owner = 1
	check(state.pillage_road(me), "pillaged")
	check_eq(state.map.get_tile(me.coord).road_owner, -1, "road gone")
	check_eq(me.moves_left, 0.0, "took the rest of the turn")


func test_raiders_live_off_the_land() -> void:
	var state := _state()
	var raider := state.debug_spawn_enemy_army(Vector2i(0, -6))
	check(raider != null, "spawned")
	var f = state.get_faction(raider.owner_id)
	check(f.forages, "raiders forage")
	for _i in 3:
		state.end_round()
	check_eq(raider.morale, 100.0, "never starving")
	check_eq(raider.troops.size(), 3, "no one starved")
	check(state.debug_spawn_enemy_camp(Vector2i(0, -6)) != null, "a raider camp")
	check(state.debug_spawn_enemy_town(Vector2i(0, -6)) != null, "a raider town")


func test_reinforcements_of_a_lost_city_find_another_home() -> void:
	var state := _state()
	var rcity := state.city_at(Vector2i(6, 0))
	var d := state.spawn_unit(1, "detachment", Vector2i(8, -3))
	d.home_city_id = rcity.id
	state.capture_city(rcity, 0)
	check_eq(d.home_city_id, -1, "no longer heading for a city that isn't theirs")


# --- Repeat attacks and attack / defense (Arlo, Dec 17) ---

func test_a_second_attack_costs_morale_and_more_each_time() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(4, -2), ["infantry", "infantry", "infantry", "infantry"])
	me.moves_left = 5.0
	check_eq(state.attack_morale_cost(me), 0.0, "the first is free")
	var a := _army(state, 1, Vector2i(4, -1), ["cavalry"])
	a.troops[0].health = 5.0
	state.attack(me, a.coord)
	check_eq(me.attacks_made, 1)
	var cost := state.attack_morale_cost(me)
	check_eq(cost, 10.0, "the second costs morale_cost")
	var b := _army(state, 1, Vector2i(3, -1), ["cavalry"])
	b.troops[0].health = 5.0
	var before := me.morale
	var r := state.attack(me, b.coord)
	check(not r.is_empty(), "attacked again")
	check_eq(r["attack_number"], 2)
	check_eq(r["morale_spent"], 10.0)
	check(me.morale < before + 15.0, "paid morale before the win lifted it")
	check_eq(state.attack_morale_cost(me), 20.0, "the third costs more")


func test_a_worn_army_cannot_attack_again() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(4, -2), ["infantry", "infantry"])
	var them := _army(state, 1, Vector2i(4, -1), ["cavalry"])
	me.attacks_made = 1
	me.morale = 35.0
	check(state.can_attack(me, them.coord).begins_with("Too worn"), "morale would fall under the floor")
	me.attacks_made = 0
	check_eq(state.can_attack(me, them.coord), "", "a fresh turn's first attack is fine")


func test_attack_and_defense_change_the_hits() -> void:
	var state := _state()
	check(state.stance_mult(0, "cavalry", "attacker") > state.stance_mult(0, "cavalry", "defender"), "cavalry charge better than they hold")
	check(state.stance_mult(0, "infantry", "defender") > state.stance_mult(0, "infantry", "attacker"), "infantry hold better than they charge")
	var base := state.stance_mult(0, "infantry", "attacker")
	state.get_faction(0).combat_mods["infantry:attack"] = 1.5
	check_eq(state.stance_mult(0, "infantry", "attacker"), base * 1.5, "tech can raise it later")
	check_eq(state.troop_hit(0, "infantry", 1, "attacker"), state.troop_damage("infantry", 1) * base * 1.5)


func test_attack_move_marches_then_strikes() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(-4, 0), ["infantry", "infantry", "infantry", "infantry"])
	var them := _army(state, 1, Vector2i(3, -2), ["cavalry"])
	them.troops[0].health = 5.0
	check(state.can_attack(me, them.coord) != "", "too far for a plain attack")
	check_eq(state.can_attack_move(me, them.coord), "", "but an attack move is fine")
	check(state.order_attack_move(me, them.coord), "ordered")
	check(me.attack_moving, "on its way")
	var struck := false
	for i in 8:
		state.end_round()
		for e in state.last_round_events:
			if str(e.get("kind", "")) == "attack_move_battle" and int(e["unit_id"]) == me.id:
				struck = true
		if struck:
			break
	check(struck, "it reached the target and attacked")
	check(not me.attack_moving, "the order is done")


func test_attack_move_stops_when_the_target_is_gone() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(-4, 0), ["infantry"])
	var them := _army(state, 1, Vector2i(3, -2), ["cavalry"])
	check(state.order_attack_move(me, them.coord), "ordered")
	state.units.erase(them)
	state.end_round()
	var gone := false
	for e in state.last_round_events:
		if str(e.get("kind", "")) == "attack_move_gone":
			gone = true
	check(gone, "told the player the target vanished")
	check(not me.attack_moving and not me.marching, "and stopped")


func test_attack_move_needs_an_enemy() -> void:
	var state := _state()
	var me := _army(state, 0, Vector2i(-4, 0), ["infantry"])
	check(state.can_attack_move(me, Vector2i(2, 2)) != "", "empty grass is no target")
	check(not state.order_attack_move(me, Vector2i(2, 2)), "no order given")
