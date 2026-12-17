extends "res://tests/test_case.gd"
## The bounty purse (build step 10, src/sim/bounties.gd): posting, payouts per
## kill, for a general's army and for a city, refunds, and companies hunting.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Unit = preload("res://src/sim/unit.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const Savages = preload("res://src/sim/savages.gd")


## Grassland, radius 14: you (faction 0, capital at the centre), raiders
## (faction 1) with a town to the east, and a third side, "Rivals" (faction 2).
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(30, 30, 6)
	for c in Hex.within(Vector2i.ZERO, 14):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 3
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	state.setup_generals(f, city)
	f.treasury["gold"] = 500.0
	var raiders := state.debug_raiders()
	state.found_city(raiders.id, Vector2i(10, 0), "Raider town")
	var rivals := state.add_faction("Rivals", "humans", "#3366aa", false)
	rivals.forages = true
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


func _gold(state: GameState, owner: int) -> float:
	return float(state.get_faction(owner).treasury["gold"])


func test_posting_a_bounty() -> void:
	var state := _state()
	var min_post := float(state.data.bounties["min_post"])
	check(Bounties.can_post(state, 0, "faction", 0, 50.0) != "", "not on yourself")
	check(Bounties.can_post(state, 0, "faction", 1, min_post - 1.0) != "", "a new bounty needs min_post")
	state.get_faction(0).treasury["gold"] = 10.0
	check(Bounties.can_post(state, 0, "faction", 1, 25.0).begins_with("Not enough gold"), "needs the gold")
	state.get_faction(0).treasury["gold"] = 500.0
	var b := Bounties.post(state, 0, "faction", 1, 25.0)
	check(not b.is_empty(), "posted")
	check_eq(_gold(state, 0), 475.0)
	Bounties.post(state, 0, "faction", 1, 5.0)  # adding to an open bounty has no minimum
	state.get_faction(2).treasury["gold"] = 100.0
	Bounties.post(state, 2, "faction", 1, 100.0)
	check_eq(state.bounties.size(), 1, "one pot per target")
	check_eq(float(b["pot"]), 130.0)
	check_eq(float(b["funders"][0]), 30.0)
	check_eq(float(b["funders"][2]), 100.0)
	check_eq(Bounties.funded_by(state, 0), 30.0)
	check_eq(Bounties.bounty_name(state, b), "Raiders (debug)")


func test_kills_pay_the_killer_by_tier_and_damage_alone_pays_nothing() -> void:
	var state := _state()
	var b := Bounties.post(state, 0, "faction", 1, 100.0)
	var share := float(state.data.bounties["kill_share"])
	var dead := [state.make_troop(1, "infantry", 1)]
	var paid := Bounties.on_kills(state, 2, dead, 1)
	check_eq(paid, 100.0 * share)
	check_eq(_gold(state, 2), 100.0 * share)
	var pot := float(b["pot"])
	paid = Bounties.on_kills(state, 2, [state.make_troop(1, "infantry", 3)], 1)
	check_eq(paid, pot * share * pow(float(state.data.bounties["tier_growth"]), 2), "higher tiers pay more")
	check_eq(Bounties.on_kills(state, 2, [], 1), 0.0, "no deaths, no pay")


func test_funders_the_target_and_savages_cannot_claim() -> void:
	var state := _state()
	var b := Bounties.post(state, 0, "faction", 1, 100.0)
	check(not Bounties.can_claim(state, b, 0), "the funder can't claim")
	check(not Bounties.can_claim(state, b, 1), "the target can't claim")
	check(not Bounties.can_claim(state, b, state.savage_faction().id), "savages can't claim")
	check(Bounties.can_claim(state, b, 2), "a third side can")
	check(Bounties.can_claim(state, b, state.mercenary_faction().id), "mercenaries can")


func test_a_battle_pays_the_side_that_kills() -> void:
	var state := _state()
	Bounties.post(state, 0, "faction", 1, 200.0)
	var raider := _army(state, 1, Vector2i(5, 0), ["infantry"])
	var rival := _army(state, 2, Vector2i(4, 0), ["infantry", "infantry", "cavalry", "ranged", "infantry"], 5)
	var report := state.attack(rival, raider.coord)
	check_eq(report["winner"], "attacker")
	check(float(report["bounty_won"]) > 0.0, "the rivals collected")
	check_eq(_gold(state, 2), float(report["bounty_won"]))
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "bounty_paid" and int(e["claimer"]) == 2), "bounty event")


func test_your_own_kills_do_not_pay_your_bounty() -> void:
	var state := _state()
	Bounties.post(state, 0, "faction", 1, 200.0)
	var raider := _army(state, 1, Vector2i(5, 0), ["infantry"])
	var mine := _army(state, 0, Vector2i(4, 0), ["infantry", "infantry", "cavalry", "ranged", "infantry"], 5)
	var gold := _gold(state, 0)
	var report := state.attack(mine, raider.coord)
	check_eq(report["winner"], "attacker")
	check_eq(float(report["bounty_won"]), 0.0)
	check_eq(_gold(state, 0), gold)
	check_eq(float(state.bounties[0]["pot"]), 200.0, "the pot is untouched")


func test_wiping_out_a_generals_army_pays_the_whole_pot() -> void:
	var state := _state()
	var raider := _army(state, 1, Vector2i(5, 0), ["infantry"])
	var g = state.army_general(raider)
	Bounties.post(state, 0, "general", g.id, 80.0)
	check_eq(Bounties.bounty_name(state, state.bounties[0]), g.general_name)
	# Boxed in, so a beaten army can't fall back and is lost.
	for c in Hex.ring(raider.coord, 1):
		if c != Vector2i(4, 0) and state.unit_at(c) == null:
			_army(state, 1, c, ["infantry"])
	var rival := _army(state, 2, Vector2i(4, 0), ["infantry", "infantry", "cavalry", "ranged", "infantry"], 5)
	var report := state.attack(rival, raider.coord)
	check_eq(report["winner"], "attacker")
	check(report["defender_fate"] in ["lost", "surrounded"], "the army is gone")
	check(state.bounties.is_empty(), "the bounty is paid out")
	check_eq(_gold(state, 2), 80.0)


func test_taking_a_city_pays_its_bounty_and_a_funder_taking_it_gets_a_refund() -> void:
	var state := _state()
	var town := state.city_at(Vector2i(10, 0))
	Bounties.post(state, 0, "city", town.id, 60.0)
	Bounties.post(state, 0, "faction", 1, 100.0)
	var paid := Bounties.on_city_fall(state, 2, town)
	check_eq(paid, 60.0 + 100.0 * float(state.data.bounties["city_share"]))
	check(Bounties.find(state, "city", town.id).is_empty(), "city bounty closed")
	# A funder that takes the city itself gets its gold back.
	var state2 := _state()
	var town2 := state2.city_at(Vector2i(10, 0))
	Bounties.post(state2, 0, "city", town2.id, 60.0)
	var gold := _gold(state2, 0)
	Bounties.on_city_fall(state2, 0, town2)
	check_eq(_gold(state2, 0), gold + 60.0)
	check(state2.bounties.is_empty(), "closed with a refund")


func test_a_bounty_whose_target_is_gone_is_refunded() -> void:
	var state := _state()
	var raider := _army(state, 1, Vector2i(5, 0), ["infantry"])
	var g = state.army_general(raider)
	Bounties.post(state, 0, "general", g.id, 40.0)
	state.get_faction(2).treasury["gold"] = 40.0
	Bounties.post(state, 2, "general", g.id, 40.0)
	var gold := _gold(state, 0)
	state.generals.erase(g)
	state.end_round()
	check(state.bounties.is_empty(), "closed")
	check(_gold(state, 0) >= gold + 40.0 - 0.001, "you got your share back")
	check(state.last_round_events.any(func(e) -> bool: return e["kind"] == "bounty_refunded"), "refund event")


func test_free_company_hunts_the_richest_bounty_in_reach() -> void:
	var state := _state()
	var raider := _army(state, 1, Vector2i(6, 3), ["infantry"])
	var company: Unit = Mercenaries.spawn_company(state, "sellswords", Vector2i(6, -3), 5, Vector2i(6, -3))
	for t in company.troops:
		t.tier = 4
		t.health = state.troop_max_health(t.type_id, 4)
	state.army_general(company).level = 6
	Bounties.post(state, 0, "general", state.army_general(raider).id, 100.0)
	var start := company.coord
	for i in 4:
		state.end_round()
		if state.battle_log.any(func(r) -> bool: return int(r["attacker_id"]) == company.id):
			break
	check(state.battle_log.any(func(r) -> bool: return int(r["attacker_id"]) == company.id and int(r["defender_owner"]) == 1), "the company attacked the target")
	check(float(state.mercenary_faction().treasury["gold"]) > 0.0, "and collected bounty gold")
	var _unused = start


func test_company_ignores_bounties_out_of_hunt_range() -> void:
	var state := _state()
	state.data.mercenaries["hunt_range"] = 3
	var raider := _army(state, 1, Vector2i(8, 4), ["infantry"])
	var company: Unit = Mercenaries.spawn_company(state, "sellswords", Vector2i(-8, 0), 3, Vector2i(-8, 0))
	Bounties.post(state, 0, "general", state.army_general(raider).id, 100.0)
	state.end_round()
	check(Hex.distance(company.coord, Vector2i(-8, 0)) <= 3, "stays home")
	check(state.battle_log.is_empty(), "no attack")


func test_hired_company_collects_for_its_employer() -> void:
	var state := _state()
	state.get_faction(2).treasury["gold"] = 100.0
	Bounties.post(state, 2, "faction", 1, 100.0)
	var company: Unit = Mercenaries.spawn_company(state, "sellswords", Vector2i(2, 0), 5, Vector2i(2, 0))
	for t in company.troops:
		t.tier = 5
		t.health = state.troop_max_health(t.type_id, 5)
	state.army_general(company).level = 6
	state.get_faction(0).treasury["gold"] = 5000.0
	check(Mercenaries.hire(state, 0, company), "hired")
	var raider := _army(state, 1, Vector2i(5, 0), ["infantry"])
	company.coord = Vector2i(4, 0)
	company.moves_left = state.unit_max_moves(company)
	var gold := _gold(state, 0)
	var report := state.attack(company, raider.coord)
	check_eq(report["winner"], "attacker")
	check(_gold(state, 0) > gold, "you collected")


func test_mercenary_ravage_pays_a_share_of_a_faction_bounty() -> void:
	var state := _state()
	var town := state.city_at(Vector2i(10, 0))
	var farm_at := Vector2i(11, -1)
	state.place_improvement(town, "farm", farm_at)
	check_eq(state.map.get_tile(farm_at).owner_id, 1)
	Bounties.post(state, 0, "faction", 1, 100.0)
	var mf := state.mercenary_faction()
	var paid := Bounties.on_ravage(state, mf.id, 1)
	check_eq(paid, 100.0 * float(state.data.bounties["ravage_share"]))
	check_eq(Bounties.on_ravage(state, state.savage_faction().id, 1), 0.0, "savages never collect")
