## Gold deposits (Arlo, Dec 17): rich tiles away from the starts, each guarded
## by a savage lair. Placement and yields; data in data/deposits.json. Pure and
## deterministic (same map, same deposits).
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const CityStates = preload("res://src/sim/city_states.gd")


static func kinds(data) -> Array:
	return data.deposits.keys().filter(func(k) -> bool: return not str(k).begins_with("_"))


static func def(data, kind: String) -> Dictionary:
	return data.deposits.get(kind, {})


## Extra yields a deposit gives its tile (with the mine bonus when mined).
static func yields(data, kind: String, improvement: String) -> Dictionary:
	var d := def(data, kind)
	var out: Dictionary = d.get("yields", {}).duplicate()
	if improvement == "mine":
		var bonus: Dictionary = d.get("mine_bonus", {})
		for k in bonus:
			out[k] = float(out.get(k, 0.0)) + float(bonus[k])
	return out


static func coords(state, kind: String = "") -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in state.map.tiles:
		var t = state.map.tiles[c]
		if t.deposit != "" and (kind == "" or t.deposit == kind):
			out.append(c)
	return out


## The nearest deposit's distance from `c` (a large number when none).
static func nearest_distance(state, c: Vector2i) -> int:
	var best := 1 << 30
	for d in coords(state):
		best = mini(best, Hex.distance(c, d))
	return best


## Place every kind's deposits, away from the cities already on the map (the
## capital), each with a lair spawn near it. Returns the coords placed.
static func place(state, savages_on: bool = true) -> Array[Vector2i]:
	var placed: Array[Vector2i] = []
	var land := 0
	for c in state.map.tiles:
		if state.data.terrain_water(state.map.tiles[c].terrain) == "":
			land += 1
	for kind in kinds(state.data):
		var d := def(state.data, kind)
		var want := clampi(roundi(float(land) / maxf(1.0, float(d.get("tiles_per_deposit", 900)))), int(d.get("min_count", 0)), int(d.get("max_count", 99)))
		var terrains: Array = d.get("terrains", [])
		var min_start := int(d.get("min_start_distance", 10))
		var spacing := int(d.get("min_spacing", 8))
		var sites: Array = []
		for c in state.map.tiles:
			var t = state.map.tiles[c]
			if terrains.has(t.terrain) and t.owner_id < 0 and not t.savage_spawn and t.deposit == "":
				sites.append(c)
		sites.sort_custom(func(a, b) -> bool: return CityStates._site_hash(a) < CityStates._site_hash(b))
		var mine: Array[Vector2i] = coords(state, kind)
		for c in sites:
			if mine.size() >= want:
				break
			var ok := true
			for city in state.cities:
				if Hex.distance(c, city.coord) < min_start:
					ok = false
					break
			if not ok:
				continue
			for p in mine:
				if Hex.distance(c, p) < spacing:
					ok = false
					break
			if not ok:
				continue
			if savages_on and not _guard(state, c, int(d.get("lair_radius", 2))):
				continue
			state.map.get_tile(c).deposit = kind
			placed.append(c)
			mine.append(c)
	return placed


## Make sure a lair spawn lies within `radius` of `c`: use one that's there, or
## mark the nearest free land tile. False when there's no room for one.
static func _guard(state, c: Vector2i, radius: int) -> bool:
	for n in Hex.within(c, radius):
		var t = state.map.get_tile(n)
		if t != null and t.savage_spawn:
			return true
	for r in range(1, radius + 1):
		for n in Hex.ring(c, r):
			var t = state.map.get_tile(n)
			if t == null or t.owner_id >= 0 or t.deposit != "" or not state.is_walkable(n) or state.data.terrain_water(t.terrain) != "":
				continue
			if state.city_at(n) != null or state.camp_at(n) != null:
				continue
			t.savage_spawn = true
			return true
	return false
