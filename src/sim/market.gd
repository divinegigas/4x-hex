## The market (Arlo, Dec 17): buy and sell goods for gold. One world market
## shared by every side: each lot sold drops that good's price, each lot
## bought raises it, and prices drift back toward their base every turn.
## Wood and stone trade with the treasury, food with the city's stores.
## Tunables: data/market.json.
extends RefCounted

const Economy = preload("res://src/sim/economy.gd")


## Goods the market trades, in display order.
static func goods(data) -> Array[String]:
	var out: Array[String] = []
	for k in data.market.get("order", []):
		if (data.market.get("goods", {}) as Dictionary).has(k):
			out.append(str(k))
	return out


static func lot(data) -> int:
	return int(data.market.get("lot_size", 10))


static func base_price(data, good: String) -> float:
	return float((data.market.get("goods", {}) as Dictionary).get(good, {}).get("base", 1.0))


## Gold one unit of `good` is worth right now.
static func price(state, good: String) -> float:
	return float(state.market_prices.get(good, base_price(state.data, good)))


## True when the city has a market district (or a merged grand market).
static func has_market(state, city) -> bool:
	var kinds: Array = state.data.market.get("market_districts", [])
	for c in Economy.owned_tiles(state.map, city):
		var t = state.map.get_tile(c)
		if t != null and kinds.has(t.improvement) and not t.is_ravaged():
			return true
	return false


static func spread(state, city) -> float:
	var key := "market_spread" if has_market(state, city) else "spread"
	return maxf(0.0, float(state.data.market.get(key, 0.15)) + state.tech_mod(city.owner_id, "market_spread"))


## Gold paid for one lot sold from `city`.
static func sell_gold(state, city, good: String) -> int:
	return maxi(1, floori(lot(state.data) * price(state, good) * (1.0 - spread(state, city))))


## Gold it costs to buy one lot into `city`.
static func buy_gold(state, city, good: String) -> int:
	return ceili(lot(state.data) * price(state, good) * (1.0 + spread(state, city)))


static func _stock(state, city, good: String) -> float:
	if good == "food":
		return city.food
	var f = state.get_faction(city.owner_id)
	return float(f.treasury.get(good, 0.0)) if f != null else 0.0


static func _add(state, city, good: String, amount: float) -> void:
	if good == "food":
		city.food += amount
		return
	var f = state.get_faction(city.owner_id)
	f.treasury[good] = float(f.treasury.get(good, 0.0)) + amount


## Why `city` can't sell a lot of `good` now, or "".
static func can_sell(state, city, good: String) -> String:
	if not goods(state.data).has(good):
		return "The market doesn't trade that"
	var n := lot(state.data)
	if _stock(state, city, good) < n:
		return "Needs %d %s%s" % [n, good, " in this city" if good == "food" else ""]
	return ""


## Why `city` can't buy a lot of `good` now, or "".
static func can_buy(state, city, good: String) -> String:
	if not goods(state.data).has(good):
		return "The market doesn't trade that"
	var f = state.get_faction(city.owner_id)
	var cost := buy_gold(state, city, good)
	if f == null or float(f.treasury.get("gold", 0.0)) < cost:
		return "Needs %d gold" % cost
	if good == "food" and city.food + lot(state.data) > state.data.storage_cap("food"):
		return "The city's stores are full"
	return ""


## Sell one lot; returns the gold paid, or 0 when it can't.
static func sell(state, city, good: String) -> int:
	if can_sell(state, city, good) != "":
		return 0
	var gold := sell_gold(state, city, good)
	_add(state, city, good, -lot(state.data))
	state.get_faction(city.owner_id).treasury["gold"] = float(state.get_faction(city.owner_id).treasury.get("gold", 0.0)) + gold
	_move(state, good, -float(state.data.market.get("sell_drop", 0.05)))
	return gold


## Buy one lot; returns the gold spent, or 0 when it can't.
static func buy(state, city, good: String) -> int:
	if can_buy(state, city, good) != "":
		return 0
	var gold := buy_gold(state, city, good)
	var f = state.get_faction(city.owner_id)
	f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) - gold
	_add(state, city, good, lot(state.data))
	_move(state, good, float(state.data.market.get("buy_rise", 0.05)))
	return gold


static func _move(state, good: String, by: float) -> void:
	var base := base_price(state.data, good)
	var p := price(state, good) * (1.0 + by)
	var m: Dictionary = state.data.market
	state.market_prices[good] = clampf(p, base * float(m.get("min_mult", 0.3)), base * float(m.get("max_mult", 3.0)))


## Once a turn: every price moves part of the way back to its base.
static func end_round(state) -> void:
	var r := float(state.data.market.get("recover", 0.1))
	for good in goods(state.data):
		var base := base_price(state.data, good)
		var p := price(state, good)
		p += (base - p) * r
		if absf(p - base) < 0.005:
			state.market_prices.erase(good)
		else:
			state.market_prices[good] = p


## How the price stands against its base, in words for the market list.
static func trend(state, good: String) -> String:
	var ratio := price(state, good) / base_price(state.data, good)
	if ratio < 0.8:
		return "cheap"
	if ratio > 1.25:
		return "dear"
	return "usual"
