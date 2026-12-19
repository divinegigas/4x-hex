## Merchant routes (build step 13, Arlo Dec 19: "trade ships" and "trade carts").
## A trade cart or trade ship (units.json trades) on or next to another city
## opens a route from its home city to that city and is used up; the route pays
## gold every turn. Numbers in data/trade.json "merchant" (see its _notes).
## Caravans that move food and manpower between your own cities are
## src/sim/trade.gd; this is the gold-for-distance trade with other cities.
##
## A route is a dictionary: {id, owner_id, from (home city id), to (city id),
## gold_mult (the unit's route_gold), opened (round), to_owner (the partner
## city's owner when it opened)}.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Rivals = preload("res://src/sim/rivals.gd")
const CityStates = preload("res://src/sim/city_states.gd")


static func cfg(state) -> Dictionary:
	return state.data.trade.get("merchant", {})


static func is_trader(state, u) -> bool:
	return u != null and bool(state.data.unit_type(u.type_id).get("trades", false))


## How many routes `owner_id` may hold: base_cap + route_cap techs.
static func cap(state, owner_id: int) -> int:
	return maxi(0, int(cfg(state).get("base_cap", 0)) + int(state.tech_mod(owner_id, "route_cap")))


static func routes_of(state, owner_id: int) -> Array:
	return state.merchant_routes.filter(func(r) -> bool: return int(r["owner_id"]) == owner_id)


## The partner city a trader could open a route to: a city on its tile or
## next to it that isn't its home, nearest first (ties: lowest id). null if none.
static func partner_for(state, u):
	var best = null
	for city in state.cities:
		if city.id == u.home_city_id:
			continue
		var d: int = Hex.distance(city.coord, u.coord)
		if d <= 1 and (best == null or Hex.distance(best.coord, u.coord) > d):
			best = city
	return best


## Do the two sides trade? Savages and mercenaries never do; a rival at war
## with you or a city state hostile to you won't.
static func will_trade(state, owner_id: int, other_id: int) -> bool:
	if owner_id == other_id:
		return true
	var o = state.get_faction(other_id)
	var me = state.get_faction(owner_id)
	if o == null or me == null or o.is_savage or o.is_mercenary or me.is_savage or me.is_mercenary:
		return false
	if o.is_rival and Rivals.is_war_enemy(state, o, owner_id):
		return false
	if me.is_rival and Rivals.is_war_enemy(state, me, other_id):
		return false
	if o.is_city_state and CityStates.is_hostile(state, o, owner_id):
		return false
	return true


## Gold a route between `a` and `b` would pay its owner each turn.
static func route_gold(state, owner_id: int, a, b, gold_mult: float) -> float:
	var c := cfg(state)
	var tiles: int = mini(Hex.distance(a.coord, b.coord), int(c.get("max_tiles", 24)))
	var g := float(c.get("base", 2.0)) + float(c.get("per_tile", 0.25)) * tiles
	if b.owner_id != owner_id:
		g *= float(c.get("foreign", 1.5))
	return g * gold_mult * (1.0 + state.tech_mod(owner_id, "route_gold"))


static func _has_route(state, a_id: int, b_id: int) -> bool:
	for r in state.merchant_routes:
		if (int(r["from"]) == a_id and int(r["to"]) == b_id) or (int(r["from"]) == b_id and int(r["to"]) == a_id):
			return true
	return false


## "" when the trader can open a route where it stands, otherwise why not.
static func can_open(state, u) -> String:
	if not is_trader(state, u):
		return "Only trade carts and trade ships open routes"
	var home = state.get_city(u.home_city_id)
	if home == null or home.owner_id != u.owner_id:
		return "Its home city is gone"
	var to = partner_for(state, u)
	if to == null:
		return "Take it to another city (on or next to it)"
	if not will_trade(state, u.owner_id, to.owner_id):
		return "%s won't trade with you" % to.city_name
	if _has_route(state, home.id, to.id):
		return "%s and %s already trade" % [home.city_name, to.city_name]
	if routes_of(state, u.owner_id).size() >= cap(state, u.owner_id):
		return "All %d merchant routes are in use (research more)" % cap(state, u.owner_id)
	return ""


## Open the route and use up the unit. Returns the route, or {}.
static func open_route(state, u) -> Dictionary:
	if can_open(state, u) != "":
		return {}
	var home = state.get_city(u.home_city_id)
	var to = partner_for(state, u)
	var r := {"id": state.next_merchant_route_id, "owner_id": u.owner_id, "from": home.id, "to": to.id,
		"gold_mult": float(state.data.unit_type(u.type_id).get("route_gold", 1.0)), "opened": state.round_number,
		"to_owner": to.owner_id}
	state.next_merchant_route_id += 1
	state.merchant_routes.append(r)
	state.remove_unit(u)
	return r


## What the route pays this turn: {owner_gold, partner_gold, partner_id}.
static func payout(state, r: Dictionary) -> Dictionary:
	var a = state.get_city(int(r["from"]))
	var b = state.get_city(int(r["to"]))
	if a == null or b == null:
		return {"owner_gold": 0.0, "partner_gold": 0.0, "partner_id": -1}
	var g := route_gold(state, int(r["owner_id"]), a, b, float(r["gold_mult"]))
	var partner := -1
	var share := 0.0
	if b.owner_id != int(r["owner_id"]):
		partner = b.owner_id
		share = g * float(cfg(state).get("partner_share", 0.5))
	return {"owner_gold": g, "partner_gold": share, "partner_id": partner}


## Is the route still standing: both cities as they were (its home still the
## owner's) and the sides still willing to trade.
static func still_open(state, r: Dictionary) -> bool:
	var a = state.get_city(int(r["from"]))
	var b = state.get_city(int(r["to"]))
	if a == null or b == null or a.owner_id != int(r["owner_id"]):
		return false
	if b.owner_id != int(r["to_owner"]):
		return false
	return will_trade(state, int(r["owner_id"]), b.owner_id)


## End of round: routes that broke close (merchant_route_closed event); the
## rest pay their owner, and a foreign partner its share.
static func end_round(state) -> void:
	for r in state.merchant_routes.duplicate():
		if not still_open(state, r):
			state.merchant_routes.erase(r)
			state.last_round_events.append({"kind": "merchant_route_closed", "owner_id": int(r["owner_id"]), "from": int(r["from"]), "to": int(r["to"])})
			continue
		var p: Dictionary = payout(state, r)
		var f = state.get_faction(int(r["owner_id"]))
		if f != null:
			f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) + float(p["owner_gold"])
		var other = state.get_faction(int(p["partner_id"]))
		if other != null:
			other.treasury["gold"] = float(other.treasury.get("gold", 0.0)) + float(p["partner_gold"])
