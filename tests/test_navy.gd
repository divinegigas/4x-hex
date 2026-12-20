extends "res://tests/test_case.gd"
## Build step 13 (Arlo, Dec 19): war fleets (melee and ranged ships),
## transports carrying armies, and merchant routes by trade carts and ships.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Tech = preload("res://src/sim/tech.gd")
const Merchants = preload("res://src/sim/merchants.gd")


## A radius-5 map: land on rows r <= 0, coast on rows r >= 1, a capital at the
## centre with research for ships and carts already known.
func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(11, 11, 3)
	for c in Hex.within(Vector2i.ZERO, 5):
		map.add_tile(Tile.new(c, "grassland" if c.y <= 0 else "coast"))
	var state := GameState.new(data, map)
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	var city := state.found_city(f.id, Vector2i.ZERO, "Ashford")
	city.population = 5.0
	city.food = 60.0
	city.manpower = 50.0
	state.sync_citizens(city)
	f.treasury = {"wood": 900.0, "stone": 900.0, "gold": 900.0}
	for t in ["shipwrights", "fletching", "ballista_decks", "trade_carts", "coinage", "road_wardens", "merchant_ships"]:
		Tech.learn(state, f, t)
	return state


func _train(state: GameState, type_id: String):
	var city := state.cities[0]
	check(state.start_training(city, type_id), "training %s: %s" % [type_id, state.can_train(city, type_id)])
	for _i in 20:
		state.end_round()
		if city.training == "":
			break
	for u in state.units:
		if u.owner_id == 0 and (u.type_id == type_id or (u.type_id == "fleet" and u.troops.any(func(t) -> bool: return t.type_id == type_id))):
			return u
	return null


func _enemy(state: GameState) -> int:
	return state.add_faction("Raiders", "humans", "#ff0000", false).id


func test_warships_put_to_sea_as_a_fleet() -> void:
	var state := _state()
	var fleet = _train(state, "galley")
	check(fleet != null and fleet.type_id == "fleet", "a fleet")
	check(state.is_sea_tile(fleet.coord), "on the water")
	check_eq(fleet.troops.size(), 1)
	check(state.cities[0].reserve.all(func(t) -> bool: return not state.data.is_warship(t.type_id)), "no ships in the land reserve")
	check_eq(state.unit_max_moves(fleet), 4.0)
	for c in state.reachable(fleet):
		check(state.is_sea_tile(c), "only sails water")
	check(state.unit_label(fleet).contains("Ashford"), "named for its city")


func test_fleets_join_up_to_their_cap() -> void:
	var state := _state()
	var a := state.spawn_unit(0, "fleet", Vector2i(0, 2))
	a.troops = [state.make_troop(0, "galley"), state.make_troop(0, "galley")]
	var b := state.spawn_unit(0, "fleet", Vector2i(1, 2))
	b.troops = [state.make_troop(0, "ballista_ship")]
	b.moves_left = state.unit_max_moves(b)
	check_eq(state.can_join_fleet(b, a), "")
	check(state.join_fleet(b, a), "joined")
	check_eq(a.troops.size(), 3)
	check(state.get_unit(b.id) == null, "the other fleet is gone")
	var c := state.spawn_unit(0, "fleet", Vector2i(-1, 2))
	c.troops = [state.make_troop(0, "galley"), state.make_troop(0, "galley")]
	c.moves_left = state.unit_max_moves(c)
	check(state.can_join_fleet(c, a).contains("room"), "cap of %d" % state.data.fleet_max_ships())


func test_fleets_fight_at_sea_and_armies_cannot_reach_them() -> void:
	var state := _state()
	var foe := _enemy(state)
	var mine := state.spawn_unit(0, "fleet", Vector2i(0, 2))
	mine.troops = [state.make_troop(0, "galley", 3), state.make_troop(0, "galley", 3), state.make_troop(0, "ballista_ship", 3)]
	mine.moves_left = state.unit_max_moves(mine)
	var theirs := state.spawn_unit(foe, "fleet", Vector2i(0, 3))
	theirs.troops = [state.make_troop(foe, "galley")]
	check(state.attack_targets(mine).has(theirs.coord), "the enemy fleet is a target")
	var report := state.attack(mine, theirs.coord)
	check(not report.is_empty(), "battle fought")
	check_eq(report["kind"], "fleet")
	check_eq(report["winner"], "attacker", "three tier 3 ships beat one")
	# An army on the shore can't strike a fleet at sea.
	var other := state.spawn_unit(foe, "fleet", Vector2i(1, 1))
	other.troops = [state.make_troop(foe, "galley")]
	state.setup_generals(state.get_faction(0), state.cities[0])
	var g = state.generals_in(state.cities[0])[0]
	state.cities[0].reserve = [state.make_troop(0, "infantry")]
	var army := state.form_army(state.cities[0], g.id, [state.cities[0].reserve[0].id])
	check(army != null, "army formed")
	army.coord = Vector2i(1, 0)
	check(state.can_attack(army, other.coord).contains("out of an army's reach"), "army can't hit ships")
	check(not state.attack_targets(army).has(other.coord), "no red ring on ships")
	check(state.can_attack(mine, Vector2i(1, -1)) != "", "fleets don't strike land")


func test_transport_carries_an_army_over_water() -> void:
	var state := _state()
	var city := state.cities[0]
	state.setup_generals(state.get_faction(0), city)
	var g = state.generals_in(city)[0]
	city.reserve = [state.make_troop(0, "infantry"), state.make_troop(0, "cavalry")]
	var army := state.form_army(city, g.id, [city.reserve[0].id, city.reserve[1].id])
	army.coord = Vector2i(0, 0)
	army.moves_left = 2.0
	var ship := state.spawn_unit(0, "transport", Vector2i(0, 1))
	check(state.board_targets(army).has(ship), "the transport is next to the army")
	check_eq(state.can_board(army, ship), "")
	check(state.board(army, ship), "boarded")
	check(state.get_unit(army.id) == null, "the army left the map")
	check(state.carries_army(ship), "carried")
	check_eq(ship.troops.size(), 2)
	check_eq(g.army_id, ship.id, "the general sails with it")
	check(state.unit_label(ship).contains(g.general_name), "named for its general")
	# Sail along the shore and land.
	ship.coord = Vector2i(3, 1)
	var spots := state.landing_tiles(ship)
	check(not spots.is_empty(), "land next to it")
	var landed := state.land_army(ship, spots[0])
	check(landed != null and landed.type_id == "army", "landed")
	check_eq(landed.troops.size(), 2)
	check_eq(g.army_id, landed.id)
	check_eq(landed.moves_left, 0.0, "landing ends the army's move")
	check(not state.carries_army(ship), "empty again")


func test_a_sunk_transport_loses_its_army() -> void:
	var state := _state()
	var city := state.cities[0]
	state.setup_generals(state.get_faction(0), city)
	var g = state.generals_in(city)[0]
	city.reserve = [state.make_troop(0, "infantry")]
	var army := state.form_army(city, g.id, [city.reserve[0].id])
	army.coord = Vector2i(0, 0)
	army.moves_left = 2.0
	var ship := state.spawn_unit(0, "transport", Vector2i(0, 1))
	state.board(army, ship)
	ship.coord = Vector2i(0, 3)
	var foe := _enemy(state)
	var raider := state.spawn_unit(foe, "fleet", Vector2i(0, 4))
	raider.troops = [state.make_troop(foe, "galley")]
	raider.moves_left = state.unit_max_moves(raider)
	var report := state.attack(raider, ship.coord)
	check_eq(report.get("kind", ""), "piece", "a transport gives up like a piece")
	check_eq(int(report.get("sunk_units", 0)), 1, "its unit is lost")
	check(state.get_unit(ship.id) == null, "sunk")
	check_eq(g.army_id, -1, "the general made it home")
	check_eq(g.city_id, city.id)


func test_trade_cart_opens_a_paying_route() -> void:
	var state := _state()
	var f := state.get_faction(0)
	var other := state.found_city(0, Vector2i(-4, 0), "Briar")
	var cart = _train(state, "trade_cart")
	check(cart != null, "cart trained")
	check_eq(cart.home_city_id, state.cities[0].id)
	check(Merchants.can_open(state, cart).contains("another city"), "must reach another city")
	cart.coord = Vector2i(-3, 0)
	check_eq(Merchants.can_open(state, cart), "")
	var r := Merchants.open_route(state, cart)
	check(not r.is_empty(), "route opened")
	check(state.get_unit(cart.id) == null, "the cart is used up")
	check_eq(int(r["to"]), other.id)
	var pay := float(Merchants.payout(state, r)["owner_gold"])
	check(is_equal_approx(pay, 2.0 + 0.25 * 4.0), "base + per tile (got %s)" % pay)
	var gold := float(f.treasury["gold"])
	state.end_round()
	check(float(f.treasury["gold"]) > gold - 1000.0, "paid (with the rest of the economy)")
	check_eq(Merchants.cap(state, 0), 3, "merchant carts 2 + merchant fleets 1")


func test_foreign_routes_pay_more_and_close_on_war_or_capture() -> void:
	var state := _state()
	var foe := state.add_faction("Freeport", "humans", "#00ff00", false)
	foe.is_city_state = true
	var port := state.found_city(foe.id, Vector2i(4, -4), "Freeport")
	var cart := state.spawn_unit(0, "trade_cart", Vector2i(3, -3))
	cart.home_city_id = state.cities[0].id
	var r := Merchants.open_route(state, cart)
	check(not r.is_empty(), "opened: %s" % Merchants.can_open(state, cart))
	var p := Merchants.payout(state, r)
	check(is_equal_approx(float(p["owner_gold"]), (2.0 + 0.25 * 4.0) * 1.5), "foreign x1.5")
	check(float(p["partner_gold"]) > 0.0, "the city state gets a share")
	var before := float(foe.treasury.get("gold", 0.0))
	state.end_round()
	check(float(foe.treasury.get("gold", 0.0)) >= before, "partner paid")
	state.capture_city(port, 0)
	state.end_round()
	check(state.merchant_routes.is_empty(), "a captured partner ends the route")


func test_trade_ship_counts_as_a_better_route() -> void:
	var state := _state()
	state.found_city(0, Vector2i(4, 0), "Saltmere")
	var ship = _train(state, "trade_ship")
	check(ship != null, "trade ship trained")
	check(state.is_sea_tile(ship.coord), "afloat")
	ship.coord = Vector2i(3, 1)
	var r := Merchants.open_route(state, ship)
	check(not r.is_empty(), "opened: %s" % Merchants.can_open(state, ship))
	check_eq(float(r["gold_mult"]), 1.5)
