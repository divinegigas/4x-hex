extends "res://tests/test_case.gd"
## The market (Arlo, Dec 17; src/sim/market.gd, data/market.json): buying
## and selling goods for gold, prices that fall as you sell and rise as you
## buy, drift back each turn, and a better rate with a market district.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")
const Market = preload("res://src/sim/market.gd")


func _state() -> GameState:
	var data := GameData.new()
	var map := HexMap.new(20, 20, 3)
	for c in Hex.within(Vector2i.ZERO, 6):
		map.add_tile(Tile.new(c, "grassland"))
	var state := GameState.new(data, map)
	state.rng.seed = 5
	var f := state.add_faction("Humans", "humans", "#ffffff", true)
	state.found_city(f.id, Vector2i.ZERO, "Ashford")
	f.treasury["gold"] = 200.0
	f.treasury["wood"] = 100.0
	f.treasury["stone"] = 0.0
	return state


func test_market_data_loads() -> void:
	var data := GameData.new()
	check(data.errors.is_empty(), "data validates: %s" % ", ".join(data.errors))
	check_eq(Market.goods(data), ["food", "wood", "stone"] as Array[String])
	check(Market.lot(data) > 0, "as expected")
	check(_has_term("market"), "the glossary explains the market")


func _has_term(key: String) -> bool:
	var g: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/glossary.json"))
	return g.has(key)


func test_selling_pays_gold_and_drops_the_price() -> void:
	var s := _state()
	var city = s.cities[0]
	var f = s.get_faction(0)
	var before := Market.price(s, "wood")
	var expect := Market.sell_gold(s, city, "wood")
	var gold := Market.sell(s, city, "wood")
	check_eq(gold, expect, "paid what the button said")
	check_eq(float(f.treasury["wood"]), 100.0 - Market.lot(s.data), "the wood left the treasury")
	check_eq(float(f.treasury["gold"]), 200.0 + gold)
	check(Market.price(s, "wood") < before, "selling drops the price")
	var second := Market.sell(s, city, "wood")
	check(second <= gold, "the next lot sells for no more")


func test_buying_costs_gold_and_raises_the_price() -> void:
	var s := _state()
	var city = s.cities[0]
	var f = s.get_faction(0)
	var before := Market.price(s, "stone")
	var cost := Market.buy(s, city, "stone")
	check(cost > 0, "bought")
	check_eq(float(f.treasury["stone"]), float(Market.lot(s.data)))
	check_eq(float(f.treasury["gold"]), 200.0 - cost)
	check(Market.price(s, "stone") > before, "buying raises the price")
	check(Market.buy_gold(s, city, "stone") >= cost, "the next lot costs no less")


func test_buying_then_selling_loses_gold() -> void:
	var s := _state()
	var city = s.cities[0]
	var f = s.get_faction(0)
	var spent := Market.buy(s, city, "wood")
	var got := Market.sell(s, city, "wood")
	check(got < spent, "no free money from trading back and forth (%d < %d)" % [got, spent])
	check(float(f.treasury["gold"]) < 200.0, "as expected")


func test_cannot_trade_without_the_goods_or_gold() -> void:
	var s := _state()
	var city = s.cities[0]
	check(Market.can_sell(s, city, "stone") != "", "no stone to sell")
	check_eq(Market.sell(s, city, "stone"), 0)
	s.get_faction(0).treasury["gold"] = 1.0
	check(Market.can_buy(s, city, "wood") != "", "no gold to buy with")
	check_eq(Market.buy(s, city, "wood"), 0)
	city.food = s.data.storage_cap("food")
	s.get_faction(0).treasury["gold"] = 500.0
	check(Market.can_buy(s, city, "food") != "", "the city's stores are full")
	check_eq(Market.can_sell(s, city, "food"), "", "but it can sell food from them")
	var had: float = city.food
	Market.sell(s, city, "food")
	check_eq(city.food, had - Market.lot(s.data), "food comes from the city's stores")


func test_prices_stay_in_bounds_and_drift_back() -> void:
	var s := _state()
	var city = s.cities[0]
	s.get_faction(0).treasury["wood"] = 100000.0
	for i in 200:
		Market.sell(s, city, "wood")
	var base := Market.base_price(s.data, "wood")
	check(Market.price(s, "wood") >= base * float(s.data.market["min_mult"]) - 0.0001, "never below the floor")
	var low := Market.price(s, "wood")
	Market.end_round(s)
	check(Market.price(s, "wood") > low, "drifts back up the next turn")
	for i in 200:
		Market.end_round(s)
	check_eq(Market.price(s, "wood"), base, "and in time is back to normal")
	check(not s.market_prices.has("wood"), "as expected")


func test_a_market_district_gives_a_better_rate() -> void:
	var s := _state()
	var city = s.cities[0]
	var plain := Market.sell_gold(s, city, "wood")
	var c := Vector2i(1, 0)
	var t := s.map.get_tile(c)
	t.city_id = city.id
	t.improvement = "market"
	check(Market.has_market(s, city), "the district counts")
	check(Market.spread(s, city) < float(s.data.market["spread"]), "as expected")
	check(Market.sell_gold(s, city, "wood") >= plain, "sells for at least as much")
	check(Market.buy_gold(s, city, "wood") <= ceili(Market.lot(s.data) * Market.price(s, "wood") * (1.0 + float(s.data.market["spread"]))), "as expected")


func test_the_end_of_a_round_moves_prices_back() -> void:
	var s := _state()
	var city = s.cities[0]
	Market.sell(s, city, "wood")
	var low := Market.price(s, "wood")
	s.end_round()
	check(Market.price(s, "wood") > low, "end_round runs the market")
