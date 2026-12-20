## Moving goods between your own cities (Arlo, Dec 17): food and manpower sit
## in each city's stores, and a caravan carries them along a road to another of
## your cities. One-off sends leave at once; standing routes send a set amount
## at the end of every turn. Both need an unbroken road (your road tiles,
## cities and camps) between the two cities. Tunables: data/trade.json.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Supply = preload("res://src/sim/supply.gd")


static func goods(data) -> Array[String]:
	var out: Array[String] = []
	for g in data.trade.get("goods", []):
		out.append(str(g))
	return out


static func lot(data) -> int:
	return int(data.trade.get("lot", 10))


static func stock(city, good: String) -> float:
	return city.food if good == "food" else city.manpower


static func _add(city, good: String, amount: float) -> void:
	if good == "food":
		city.food += amount
	else:
		city.manpower += amount


## Road tiles from `a` to `b` (both cities) along the owner's roads, cities
## and camps, counting the steps; -1 when no road joins them.
static func road_distance(state, a, b) -> int:
	if a == null or b == null or a.owner_id != b.owner_id:
		return -1
	if a.coord == b.coord:
		return 0
	var owner: int = a.owner_id
	var dist := {a.coord: 0}
	var open: Array[Vector2i] = [a.coord]
	var i := 0
	while i < open.size():
		var c: Vector2i = open[i]
		i += 1
		for n in Hex.neighbors(c):
			if dist.has(n) or not Supply.carries_supply(state, owner, n):
				continue
			dist[n] = int(dist[c]) + 1
			if n == b.coord:
				return int(dist[n])
			open.append(n)
	return -1


## Turns a caravan takes over `tiles` road tiles (at least 1). `extra` is the
## owner's caravan_turns tech mod (negative: sooner).
static func travel_turns(data, tiles: int, extra: float = 0.0) -> int:
	return maxi(1, ceili(float(tiles) / maxf(1.0, float(data.trade.get("tiles_per_turn", 6)))) + int(extra))


## What a standing route sends each turn for `owner_id` (route_amount tech mods).
static func route_amount(state, owner_id: int) -> float:
	return float(state.data.trade.get("route_amount", 5)) * (1.0 + state.tech_mod(owner_id, "route_amount"))


## What is already on its way to `city`: good -> amount.
static func incoming(state, city) -> Dictionary:
	var out := {}
	for k in state.caravans:
		if int(k["to"]) == city.id:
			out[k["good"]] = float(out.get(k["good"], 0.0)) + float(k["amount"])
	return out


## Room left in `city` for `good`, counting what is already on its way.
static func room(state, city, good: String) -> float:
	var cap: float = state.data.storage_cap(good)
	return maxf(0.0, cap - stock(city, good) - float(incoming(state, city).get(good, 0.0)))


## Why `amount` of `good` can't go from `from` to `to` now, or "".
static func can_send(state, from, to, good: String, amount: float) -> String:
	if from == null or to == null or from.id == to.id:
		return "Pick another of your cities"
	if from.owner_id != to.owner_id:
		return "Only between your own cities"
	if not goods(state.data).has(good):
		return "Caravans don't carry that"
	if stock(from, good) < amount:
		return "%s has only %d %s" % [from.city_name, floori(stock(from, good)), good]
	if room(state, to, good) < amount:
		return "%s's stores have room for only %d more %s" % [to.city_name, floori(room(state, to, good)), good]
	if road_distance(state, from, to) < 0:
		return "No road joins %s and %s yet" % [from.city_name, to.city_name]
	return ""


## Send `amount` of `good` now; the caravan arrives in travel_turns turns
## (delivered at the end of turns). Returns false when it can't go.
static func send(state, from, to, good: String, amount: float, route_id: int = -1) -> bool:
	if can_send(state, from, to, good, amount) != "":
		return false
	_add(from, good, -amount)
	var turns := travel_turns(state.data, road_distance(state, from, to), state.tech_mod(from.owner_id, "caravan_turns"))
	state.caravans.append({"from": from.id, "to": to.id, "owner_id": from.owner_id, "good": good, "amount": amount, "turns_left": turns, "route_id": route_id})
	return true


## Why a standing route can't be set up, or "".
static func can_add_route(state, from, to, good: String) -> String:
	if from == null or to == null or from.id == to.id:
		return "Pick another of your cities"
	if from.owner_id != to.owner_id:
		return "Only between your own cities"
	if not goods(state.data).has(good):
		return "Caravans don't carry that"
	if routes_from(state, from).size() >= int(state.data.trade.get("max_routes", 3)):
		return "%s already runs %d routes" % [from.city_name, int(state.data.trade.get("max_routes", 3))]
	for r in state.trade_routes:
		if int(r["from"]) == from.id and int(r["to"]) == to.id and r["good"] == good:
			return "That route already runs"
	if road_distance(state, from, to) < 0:
		return "No road joins %s and %s yet" % [from.city_name, to.city_name]
	return ""


## A route that sends `amount` of `good` from `from` to `to` every turn.
## Returns its id, or -1.
static func add_route(state, from, to, good: String, amount: float) -> int:
	if can_add_route(state, from, to, good) != "":
		return -1
	state.next_route_id += 1
	state.trade_routes.append({"id": state.next_route_id, "from": from.id, "to": to.id, "owner_id": from.owner_id, "good": good, "amount": amount, "status": ""})
	return state.next_route_id


static func remove_route(state, route_id: int) -> bool:
	var before: int = state.trade_routes.size()
	state.trade_routes = state.trade_routes.filter(func(r) -> bool: return int(r["id"]) != route_id)
	return state.trade_routes.size() < before


static func routes_from(state, city) -> Array:
	return state.trade_routes.filter(func(r) -> bool: return int(r["from"]) == city.id)


static func routes_to(state, city) -> Array:
	return state.trade_routes.filter(func(r) -> bool: return int(r["to"]) == city.id)


## End of turn: caravans on the road move on and those that arrive unload;
## then every standing route sends what it can. A caravan whose road is cut
## waits where it is until the road is mended; one whose city was lost or
## changed hands is lost with it.
static func end_round(state) -> void:
	var still: Array = []
	for k in state.caravans:
		var to = state.get_city(int(k["to"]))
		var from = state.get_city(int(k["from"]))
		if to == null or to.owner_id != int(k["owner_id"]):
			state.last_round_events.append({"kind": "caravan_lost", "owner_id": int(k["owner_id"]), "good": k["good"], "amount": k["amount"], "city_id": int(k["from"])})
			continue
		k["turns_left"] = int(k["turns_left"]) - 1
		if int(k["turns_left"]) > 0:
			still.append(k)
			continue
		if from != null and from.owner_id == to.owner_id and road_distance(state, from, to) < 0:
			k["turns_left"] = 1
			k["stuck"] = true
			still.append(k)
			continue
		var cap: float = state.data.storage_cap(str(k["good"]))
		_add(to, str(k["good"]), minf(float(k["amount"]), maxf(0.0, cap - stock(to, str(k["good"])))))
		state.last_round_events.append({"kind": "caravan_arrived", "owner_id": to.owner_id, "good": k["good"], "amount": k["amount"], "city_id": to.id, "from_id": int(k["from"]), "route_id": int(k.get("route_id", -1))})
	state.caravans = still
	var keep: Array = []
	for r in state.trade_routes:
		var from = state.get_city(int(r["from"]))
		var to = state.get_city(int(r["to"]))
		if from == null or to == null or from.owner_id != int(r["owner_id"]) or to.owner_id != int(r["owner_id"]):
			continue  # a city was lost: the route ends
		keep.append(r)
		var good := str(r["good"])
		var amount := minf(float(r["amount"]), minf(floorf(stock(from, good)), floorf(room(state, to, good))))
		if road_distance(state, from, to) < 0:
			r["status"] = "no road"
		elif amount < 1.0:
			r["status"] = "nothing to send" if stock(from, good) < 1.0 else "stores full"
		else:
			r["status"] = ""
			send(state, from, to, good, amount, int(r["id"]))
	state.trade_routes = keep


## Caravans of `owner_id` on the road, for the Stores tab and the map.
static func caravans_of(state, owner_id: int) -> Array:
	return state.caravans.filter(func(k) -> bool: return int(k["owner_id"]) == owner_id)
