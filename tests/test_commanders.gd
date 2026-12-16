extends "res://tests/test_case.gd"
## Generals' bonuses, lieutenants, splitting and joining armies, the growing
## general pool and battle XP (build step 8; design doc section 11).

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Battle = preload("res://src/sim/battle.gd")


## A radius-6 grassland map, a capital at the centre with its starting general
## and a reserve of 4 infantry and 2 cavalry.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(13, 13, 5)
	for c in Hex.within(Vector2i.ZERO, 6):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 6.0
	f.treasury = {"wood": 200.0, "stone": 100.0, "gold": 500.0}
	state.setup_generals(f, city)
	for type_id in ["infantry", "infantry", "infantry", "infantry", "cavalry", "cavalry"]:
		city.reserve.append(state.make_troop(f.id, type_id))
	return state


func _ids(troops: Array) -> Array:
	return troops.map(func(t) -> int: return t.id)


## The starting general at level 5 (with the lieutenant that brings) leading
## all six reserve units out of the capital.
func _big_army(state: GameState) -> Unit:
	var g = state.generals[0]
	for _i in 4:
		state.debug_level_up(g)
	var city = state.cities[0]
	return state.form_army(city, g.id, _ids(city.reserve))


func test_every_general_has_a_bonus_from_their_name() -> void:
	var state := _state()
	var g = state.generals[0]
	check(state.bonus_ids().has(g.bonus_id), "a known bonus: %s" % g.bonus_id)
	check_eq(state.pick_bonus(g.general_name), g.bonus_id, "the same name gets the same bonus")
	var per := float(state.bonus_info(g.bonus_id)["per_level"])
	check_eq(state.general_bonus(g), per, "per_level at level 1")
	g.level = 4
	check_eq(state.general_bonus(g), per * 4.0, "grows with level")


func test_bonus_types_cover_all_kinds() -> void:
	var state := _state()
	var seen := {}
	for i in 60:
		seen[state.pick_bonus("Name %d" % i)] = true
	check_eq(seen.size(), state.bonus_ids().size(), "names spread over every bonus type")


func test_level_five_brings_a_lieutenant_once() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	check_eq(g.level, 5, "level 5")
	var lt = state.get_general(g.lieutenant_id)
	check(lt != null, "gained a lieutenant")
	check_eq(lt.superior_id, g.id, "serves the general")
	check_eq(lt.army_id, a.id, "travels with the army")
	check_eq(lt.level, 1, "starts at level 1")
	check_eq(lt.general_name, "Garrick Thorne", "next name on the race list after the start and pool")
	check_eq(state.general_chain(g), [g, lt], "a chain of two")
	check_eq(state.chain_head(lt), g, "the head of the chain")
	check_eq(state.army_cap(g), 6, "the general's cap sets the army's size")
	state.split_army(a, state.default_split_troops(a))
	state.gain_general_xp(g, 100.0)
	check_eq(g.lieutenant_id, -1, "no second free lieutenant after one split off")


func test_chain_bonuses_add_up() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var lt = state.get_general(g.lieutenant_id)
	g.bonus_id = "infantry"
	lt.bonus_id = "infantry"
	var per := float(state.bonus_info("infantry")["per_level"])
	check_eq(state.general_mult(a, "infantry", "attacker", "army"), 1.0 + per * 5.0 + per * 1.0, "both bonuses count")
	check_eq(state.general_mult(a, "cavalry", "attacker", "army"), 1.0, "not for other unit types")
	lt.bonus_id = "assault"
	var ap := float(state.bonus_info("assault")["per_level"])
	check_eq(state.general_mult(a, "cavalry", "attacker", "city"), 1.0 + ap, "assault counts against a city")
	check_eq(state.general_mult(a, "cavalry", "attacker", "army"), 1.0, "but not against an army")
	check_eq(state.general_mult(a, "cavalry", "defender", "city"), 1.0, "nor when defending")
	lt.bonus_id = "defence"
	check_eq(state.general_mult(a, "cavalry", "defender", "army"), 1.0 + float(state.bonus_info("defence")["per_level"]), "defence when attacked")


func test_battle_fighters_use_the_chain() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	g.bonus_id = "infantry"
	var foe := state.debug_spawn_enemy_army(Vector2i(3, 0), 1)
	check(foe != null, "a raider army")
	var eng: Dictionary = Battle.engagement(state, a, foe.coord)
	var mults: Array = eng["attacker"]["fighters"].map(func(f) -> float: return float(f["general"]))
	check(mults.max() > mults.min(), "infantry hit harder than cavalry: %s" % str(mults))


func test_split_sends_the_lieutenant_off_with_some_units() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var lt = state.get_general(g.lieutenant_id)
	check(state.can_split_army(a, _ids(a.troops)).begins_with("Leave at least one"), "can't take everyone")
	check(state.can_split_army(a, _ids(a.troops.slice(0, 3))).contains("can lead 2"), "a level 1 lieutenant leads 2")
	var ids := state.default_split_troops(a)
	check_eq(ids.size(), 2, "half the army, capped at the lieutenant's 2")
	var b := state.split_army(a, ids)
	check(b != null, "split")
	check_eq(Hex.distance(a.coord, b.coord), 1, "next to the army")
	check_eq(state.army_general(b), lt, "the lieutenant leads it")
	check_eq(lt.superior_id, -1, "now heads their own chain")
	check_eq(g.lieutenant_id, -1, "the general's place is empty")
	check_eq(lt.army_id, b.id, "with the new army")
	check_eq(a.troops.size() + b.troops.size(), 6, "no units lost")
	check_eq(b.troops.size(), 2, "two went")
	check(state.open_lieutenant_place(g) == g, "the general has room for a lieutenant again")


func test_split_takes_the_lieutenants_own_lieutenant() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var lt = state.get_general(g.lieutenant_id)
	for _i in 4:
		state.debug_level_up(lt)
	var sub = state.get_general(lt.lieutenant_id)
	check(sub != null, "the lieutenant gained their own at level 5")
	check_eq(state.general_chain(g).size(), 3, "a chain of three")
	var b := state.split_army(a, _ids(a.troops.slice(0, 3)))
	check(b != null, "split three units off")
	check_eq(sub.army_id, b.id, "the second lieutenant went too")
	check_eq(state.general_chain(lt), [lt, sub], "their chain stays whole")


func test_split_needs_a_lieutenant() -> void:
	var state := _state()
	var city = state.cities[0]
	var a := state.form_army(city, state.generals[0].id, _ids(city.reserve.slice(0, 2)))
	check(state.can_split_army(a, _ids(a.troops.slice(0, 1))).contains("level 5"), state.can_split_army(a, [a.troops[0].id]))


func test_joining_back_fills_the_open_place() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var b := state.split_army(a, state.default_split_troops(a))
	var lt = state.army_general(b)
	check(state.join_outcome(b, a).contains("lieutenant"), state.join_outcome(b, a))
	check(state.join_army(b, a), "joined")
	check(state.get_unit(b.id) == null, "one army again")
	check_eq(a.troops.size(), 6, "all units back")
	check_eq(g.lieutenant_id, lt.id, "lieutenant again")
	check_eq(lt.army_id, a.id, "with the army")


func test_joining_without_room_sends_the_general_home() -> void:
	var state := _state()
	var city = state.cities[0]
	var a := state.form_army(city, state.generals[0].id, _ids(city.reserve.slice(0, 1)))
	var g2 = state.hire_general(city)
	var b := state.form_army(city, g2.id, _ids(city.reserve.slice(0, 1)))
	check(b != null and Hex.distance(a.coord, b.coord) == 1, "two armies side by side")
	check(state.join_targets(b).has(a), "can join")
	check(state.join_outcome(b, a).contains("goes home"), state.join_outcome(b, a))
	check(state.join_army(b, a), "joined")
	check_eq(a.troops.size(), 2, "both units in one army")
	check_eq(g2.army_id, -1, "no longer leads an army")
	check_eq(g2.city_id, city.id, "waits in Ashford")
	var c := state.form_army(city, g2.id, _ids(city.reserve.slice(0, 1)))
	check(c != null, "a third army")
	if c != null and Hex.distance(c.coord, a.coord) == 1:
		check(state.can_join_army(c, a).contains("can lead 2"), "over the cap: %s" % state.can_join_army(c, a))


func test_appoint_a_waiting_general() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var city = state.cities[0]
	var spare = state.hire_general(city)
	check(state.can_appoint_lieutenant(a, spare.id) != "", "no room while the first lieutenant is there")
	state.split_army(a, state.default_split_troops(a))
	check_eq(state.can_appoint_lieutenant(a, spare.id), "", "room after the split")
	check(state.appoint_lieutenant(a, spare.id), "appointed")
	check_eq(g.lieutenant_id, spare.id, "the new lieutenant")
	check_eq(spare.army_id, a.id, "joins the army")
	check(not state.generals_in(city).has(spare), "no longer waiting")


func test_disbanding_keeps_the_chain_together() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var lt = state.get_general(g.lieutenant_id)
	var city = state.cities[0]
	check(state.disband_army(a), "disbanded")
	check_eq(lt.city_id, city.id, "the lieutenant waits in Ashford too")
	check_eq(state.generals_in(city), [g], "only the general is listed")
	var b := state.form_army(city, g.id, _ids(city.reserve.slice(0, 2)))
	check_eq(lt.army_id, b.id, "and marches out with them again")


func test_the_pool_grows_in_spring() -> void:
	var state := _state()
	var f := state.get_faction(0)
	check_eq(state.season(), "spring", "the game starts in spring")
	state.end_round()
	check_eq(f.general_pool.size(), 4, "one more name each spring round")
	check_eq(f.general_pool.back(), "Garrick Thorne", "the next name on the list")
	for _i in 40:
		state.end_round()
	check_eq(f.general_pool.size(), int(state.general_value("pool_max")), "never more than pool_max")


func test_winter_doubles_xp() -> void:
	var state := _state()
	var g = state.generals[0]
	for r in range(1, 30):
		if state.season_at(r) == "winter":
			state.round_number = r
			break
	check_eq(state.xp_multiplier(), 2.0, "x2 in winter")
	state._advance_generals()
	check_eq(g.xp, 2.0 * float(state.general_value("xp_per_round")), "doubled")


func test_battles_give_xp() -> void:
	var state := _state()
	var city = state.cities[0]
	var a := state.form_army(city, state.generals[0].id, _ids(city.reserve.slice(0, 2)))
	var g = state.army_general(a)
	var foe := state.debug_spawn_enemy_army(a.coord, 1)
	check(foe != null, "a raider army")
	var fg = state.army_general(foe)
	a.moves_left = 3.0
	a.coord = state.attack_from(a, foe.coord) if state.attack_from(a, foe.coord) != null else a.coord
	var r := state.attack(a, foe.coord)
	check(not r.is_empty(), "fought: %s" % state.can_attack(a, foe.coord))
	var gxp: Dictionary = state.general_value("battle_xp")
	var mult := state.xp_multiplier()
	var won: bool = r.get("winner", "") == "attacker"
	check_eq(g.xp, (float(gxp["fight"]) + (float(gxp["win"]) if won else 0.0)) * mult, "the general learned from it")
	check_eq(fg.xp, (float(gxp["fight"]) + (0.0 if won else float(gxp["win"]))) * mult, "so did theirs")
	var alive: Array = a.troops.filter(func(t) -> bool: return t.health > 0.0)
	check(alive.is_empty() or alive[0].xp > 0.0, "surviving units gained XP")


func test_units_rise_a_tier_only_when_it_can_be_trained() -> void:
	var state := _state()
	var t = state.cities[0].reserve[0]
	var need := state.troop_next_xp(t)
	check(need > 0.0, "tier 1 needs XP to rise")
	check(not state.gain_troop_xp(t, need), "tier 2 can't be trained yet")
	check_eq(t.tier, 1, "still tier 1")
	check(state.troop_waits_for_tech(t), "ready once tech allows")
	state.data.combat["unlocked_tier"] = 3
	t.health = state.troop_max_health(t.type_id, 1) / 2.0
	check(state.gain_troop_xp(t, 0.0), "rises now")
	check_eq(t.tier, 2, "tier 2")
	check_eq(t.health, state.troop_max_health(t.type_id, 2) / 2.0, "keeps its share of health")


func test_morale_bonus_softens_a_loss() -> void:
	var state := _state()
	var a := _big_army(state)
	var g = state.army_general(a)
	var lt = state.get_general(g.lieutenant_id)
	g.bonus_id = "morale"
	lt.bonus_id = "cavalry"
	var loss := float(state.battle_value("morale")["loss"])
	a.morale = 100.0
	state._battle_morale(a, false, 0)
	check_eq(a.morale, 100.0 - loss * (1.0 - state.general_bonus(g)), "a smaller drop")


func test_the_main_script_compiles() -> void:
	var script: GDScript = load("res://src/main.gd")
	check(script != null and script.can_instantiate(), "src/main.gd parses (its army buttons live there)")
