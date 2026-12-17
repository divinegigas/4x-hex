## Supply network (design doc section 9, build step 6). Pure rules, no Nodes:
## every function takes the GameState (`state`) and reads data/supply.json
## through it.
##
## How it works (version 1 of the doc: delivery is instant, no capacity limit):
## - Cities are the sources. Every city of a faction supplies the tiles within
##   supply.json city_radius of it.
## - A camp is connected when roads (or city and camp tiles, which count as
##   road) join it to a city, or to an already connected camp, without leaving
##   that city's or camp's radius. A chain of camps can reach max_chain camps
##   away from its city. A connected camp supplies the tiles within camp_radius
##   and is refilled from its city's food every turn, up to camp_storage.
## - A camp with no connection is cut off: it still feeds the armies near it and
##   its garrison from its own store until that runs out.
## - Each turn (end of round) every army eats food_per_unit for each unit in it,
##   from the nearest city in range, then the nearest connected camp (that food
##   comes from the camp's city), then a cut-off camp's store. An army that is
##   not fully fed is starving: it loses morale and its units lose health, and
##   units at 0 health die. Fed armies win morale and health back.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.supply.get(key, default)


static func city_radius(state) -> int:
	return int(value(state, "city_radius", 8))


static func camp_radius(state) -> int:
	return int(value(state, "camp_radius", 6))


static func max_chain(state) -> int:
	return int(value(state, "max_chain", 3))


static func camp_storage(state) -> float:
	return float(value(state, "camp_storage", 12.0))


## True when the tile carries a road of `owner_id`'s, or is one of their cities
## or camps (which count as road for supply lines).
static func carries_supply(state, owner_id: int, c: Vector2i) -> bool:
	var tile = state.map.get_tile(c)
	if tile == null:
		return false
	if tile.road_owner == owner_id:
		return true
	var city = state.city_at(c)
	if city != null and city.owner_id == owner_id:
		return true
	var camp = state.camp_at(c)
	return camp != null and camp.owner_id == owner_id


## The faction's supply network this turn:
## {"connected": {camp_id: {"chain": int, "city_id": int, "from": Vector2i}},
##  "lines": [[Vector2i, ...], ...] (the road route from each connected camp
##  back to the city or camp that reached it, for drawing supply lines),
##  "cut": [camp_id, ...] (the faction's camps with no connection)}.
## Ties break by id, so the same map gives the same network.
static func network(state, owner_id: int) -> Dictionary:
	var connected := {}
	var lines: Array = []
	# Nodes reached so far, in order: [coord, radius, chain, city_id].
	var frontier: Array = []
	for city in state.cities:
		if city.owner_id == owner_id:
			frontier.append([city.coord, city_radius(state), 0, city.id])
	var mine: Array = state.camps.filter(func(c) -> bool: return c.owner_id == owner_id)
	var limit := max_chain(state)
	var i := 0
	while i < frontier.size():
		var node: Array = frontier[i]
		i += 1
		var start: Vector2i = node[0]
		var radius: int = node[1]
		var chain: int = node[2]
		if chain >= limit:
			continue
		# Flood along roads from this node, staying inside its radius.
		var came_from := {start: start}
		var open: Array[Vector2i] = [start]
		var head := 0
		while head < open.size():
			var c: Vector2i = open[head]
			head += 1
			for n in state.map.neighbors_of(c):
				if came_from.has(n) or Hex.distance(start, n) > radius:
					continue
				if not carries_supply(state, owner_id, n):
					continue
				came_from[n] = c
				open.append(n)
		for camp in mine:
			if connected.has(camp.id) or not came_from.has(camp.coord):
				continue
			connected[camp.id] = {"chain": chain + 1, "city_id": node[3], "from": start}
			var line: Array[Vector2i] = []
			var at: Vector2i = camp.coord
			while at != start:
				line.append(at)
				at = came_from[at]
			line.append(start)
			lines.append(line)
			frontier.append([camp.coord, camp_radius(state), chain + 1, node[3]])
	var cut: Array = []
	for camp in mine:
		if not connected.has(camp.id):
			cut.append(camp.id)
	return {"connected": connected, "lines": lines, "cut": cut}


## Where an army of `owner_id` on `c` draws food from, given `net` (network()):
## {"kind": "city", "city_id"} inside a city's radius, {"kind": "camp",
## "camp_id", "city_id"} inside a connected camp's radius, {"kind": "store",
## "camp_id"} inside a cut-off camp's radius while it still has food, or
## {"kind": "none"}. The nearest one of each kind wins (ties: lower id).
static func source_at(state, owner_id: int, c: Vector2i, net: Dictionary) -> Dictionary:
	var best_city = null
	for city in state.cities:
		if city.owner_id != owner_id or Hex.distance(city.coord, c) > city_radius(state):
			continue
		if best_city == null or Hex.distance(city.coord, c) < Hex.distance(best_city.coord, c):
			best_city = city
	if best_city != null:
		return {"kind": "city", "city_id": best_city.id}
	var best_camp = null
	var best_store = null
	for camp in state.camps:
		if camp.owner_id != owner_id or Hex.distance(camp.coord, c) > camp_radius(state):
			continue
		if net["connected"].has(camp.id):
			if best_camp == null or Hex.distance(camp.coord, c) < Hex.distance(best_camp.coord, c):
				best_camp = camp
		elif camp.food > 0.0:
			if best_store == null or Hex.distance(camp.coord, c) < Hex.distance(best_store.coord, c):
				best_store = camp
	if best_camp != null:
		return {"kind": "camp", "camp_id": best_camp.id, "city_id": int(net["connected"][best_camp.id]["city_id"])}
	if best_store != null:
		return {"kind": "store", "camp_id": best_store.id}
	return {"kind": "none"}


## Every tile the faction supplies -> true for a connected source (city or
## connected camp), false where only a cut-off camp's store reaches.
static func zone(state, owner_id: int, net: Dictionary) -> Dictionary:
	var out := {}
	var cut := {}
	for city in state.cities:
		if city.owner_id == owner_id:
			_paint(state, out, city.coord, city_radius(state), true)
	for camp in state.camps:
		if camp.owner_id != owner_id:
			continue
		if net["connected"].has(camp.id):
			_paint(state, out, camp.coord, camp_radius(state), true)
		elif camp.food > 0.0:
			_paint(state, cut, camp.coord, camp_radius(state), false)
	for c in cut:
		if not out.has(c):
			out[c] = false
	return out


static func _paint(state, out: Dictionary, center: Vector2i, radius: int, connected: bool) -> void:
	for c in Hex.within(center, radius):
		if state.map.get_tile(c) != null:
			out[c] = connected or bool(out.get(c, false))


## Food an army or garrison of `count` units eats each turn.
static func upkeep(state, count: int) -> float:
	return float(count) * float(value(state, "food_per_unit", 1.0))


## Take up to `amount` food from the source (a city's store or a camp's).
## Returns what it got.
static func _draw_food(state, src: Dictionary, amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	var kind := str(src.get("kind", "none"))
	if kind == "city" or kind == "camp":
		var city = state.get_city(int(src["city_id"]))
		if city == null:
			return 0.0
		var got := minf(amount, maxf(city.food, 0.0))
		city.food -= got
		return got
	if kind == "store":
		var camp = state.get_camp(int(src["camp_id"]))
		if camp == null:
			return 0.0
		var got := minf(amount, maxf(camp.food, 0.0))
		camp.food -= got
		return got
	return 0.0


## End of round: feed armies and garrisons, starve the unfed, refill connected
## camps. Adds round events to state.last_round_events.
static func resolve(state) -> void:
	var owners := {}
	for f in state.factions:
		if not f.forages:
			owners[f.id] = true
	for owner_id in owners:
		var net := network(state, owner_id)
		_note_connections(state, owner_id, net)
		for u in state.units.duplicate():
			if u.owner_id == owner_id and u.type_id == "army" and u.merc_kind == "":
				_feed_army(state, u, net)  # hired mercenaries live off their pay (step 10)
		for camp in state.camps:
			if camp.owner_id == owner_id:
				_feed_garrison(state, camp, net)
		_refill_camps(state, owner_id, net)


## Remember whether each camp was connected, and say when that changes.
static func _note_connections(state, owner_id: int, net: Dictionary) -> void:
	for camp in state.camps:
		if camp.owner_id != owner_id:
			continue
		var now: bool = net["connected"].has(camp.id)
		if camp.connected and not now:
			state.last_round_events.append({"kind": "supply_cut", "camp_id": camp.id})
		elif not camp.connected and now and camp.ever_connected:
			state.last_round_events.append({"kind": "supply_restored", "camp_id": camp.id})
		camp.connected = now
		camp.ever_connected = camp.ever_connected or now


static func _feed_army(state, u, net: Dictionary) -> void:
	var need := upkeep(state, u.troops.size())
	var src := source_at(state, u.owner_id, u.coord, net)
	var got := _draw_food(state, src, need)
	# A cut-off camp that runs dry part way: try any other store in reach.
	if got < need - 0.0001 and str(src["kind"]) == "store":
		var again := source_at(state, u.owner_id, u.coord, net)
		if str(again["kind"]) == "store":
			got += _draw_food(state, again, need - got)
	u.supply = str(src["kind"])
	if got >= need - 0.0001:
		_recover(state, u)
		return
	_starve(state, u, "army")


## A fed army: starving stops, morale and health come back a little.
static func _recover(state, u) -> void:
	u.starving_rounds = 0
	var fed: Dictionary = value(state, "fed", {})
	u.morale = minf(float(fed.get("morale_cap", 100.0)), u.morale + float(fed.get("morale_gain", 5.0)))
	for t in u.troops:
		var top: float = state.troop_max_health(t.type_id, t.tier)
		t.health = minf(top, t.health + top * float(fed.get("heal", 0.1)))


## Starving (doc section 9): morale drops and units lose health; the dead leave.
## `who` is "army" or "garrison" for the round event.
static func _starve(state, holder, who: String) -> void:
	var st: Dictionary = value(state, "starving", {})
	var dead := 0
	for t in holder.troops if who == "army" else holder.garrison:
		var top: float = state.troop_max_health(t.type_id, t.tier)
		t.health -= top * float(st.get("health_loss", 0.2))
	var keep: Array = []
	for t in holder.troops if who == "army" else holder.garrison:
		if t.health > 0.0001:
			keep.append(t)
		else:
			dead += 1
	if who == "army":
		holder.troops = keep
		holder.starving_rounds += 1
		holder.morale = maxf(float(st.get("morale_floor", 0.0)), holder.morale - float(st.get("morale_loss", 15.0)))
		state.last_round_events.append({"kind": "army_starving", "unit_id": holder.id, "dead": dead, "owner_id": holder.owner_id})
		if holder.troops.is_empty():
			state.starve_out_army(holder)
	else:
		holder.garrison = keep
		state.last_round_events.append({"kind": "garrison_starving", "camp_id": holder.id, "dead": dead, "owner_id": holder.owner_id})


static func _feed_garrison(state, camp, net: Dictionary) -> void:
	if camp.garrison.is_empty():
		return
	# Like an army on the camp's tile, but a cut-off camp eats its own store first.
	var need := upkeep(state, camp.garrison.size())
	var src := source_at(state, camp.owner_id, camp.coord, net)
	if str(src["kind"]) == "store" or str(src["kind"]) == "none":
		src = {"kind": "store", "camp_id": camp.id}
	var got := _draw_food(state, src, need)
	if got < need - 0.0001 and str(src["kind"]) != "store":
		got += _draw_food(state, {"kind": "store", "camp_id": camp.id}, need - got)
	if got < need - 0.0001:
		_starve(state, camp, "garrison")
	else:
		var fed: Dictionary = value(state, "fed", {})
		for t in camp.garrison:
			var top: float = state.troop_max_health(t.type_id, t.tier)
			t.health = minf(top, t.health + top * float(fed.get("heal", 0.1)))


## Connected camps are topped up from their city's food (instant delivery).
static func _refill_camps(state, owner_id: int, net: Dictionary) -> void:
	var cap := camp_storage(state)
	var ids: Array = net["connected"].keys()
	ids.sort()
	for id in ids:
		var camp = state.get_camp(int(id))
		if camp == null or camp.food >= cap:
			continue
		var city = state.get_city(int(net["connected"][id]["city_id"]))
		if city == null:
			continue
		var got := minf(cap - camp.food, maxf(city.food, 0.0))
		city.food -= got
		camp.food += got


## How many turns a camp's store feeds what eats from it now (its garrison and
## armies within its radius that would draw on it if cut off). -1 when nothing eats.
static func store_turns(state, camp) -> int:
	var eaters: int = camp.garrison.size()
	for u in state.units:
		if u.owner_id == camp.owner_id and u.type_id == "army" and Hex.distance(u.coord, camp.coord) <= camp_radius(state):
			eaters += u.troops.size()
	if eaters <= 0:
		return -1
	return int(floor(camp.food / maxf(upkeep(state, eaters), 0.0001)))
