## Savages (design doc section 4, build step 9): lairs that wake when a city
## comes near, bands that spawn from them and raid, and rebel bands from
## cities in revolt. Numbers live in data/savages.json. Pure functions on the
## game state, run from GameState's end-of-round resolution.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Unit = preload("res://src/sim/unit.gd")
const Camp = preload("res://src/sim/camp.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.savages.get(key, default)


static func enabled(state) -> bool:
	return bool(value(state, "enabled", true)) and not state.data.savages.is_empty()


static func band_def(state, kind: String) -> Dictionary:
	if kind == "rebels":
		return value(state, "rebels", {})
	return (value(state, "bands", {}) as Dictionary).get(kind, {})


## What a band calls itself ("Barbarians", "Rebels"), or "" for other units.
static func band_name(state, u) -> String:
	if u == null or u.band_kind == "":
		return ""
	return str(band_def(state, u.band_kind).get("name", u.band_kind.capitalize()))


## The map figure for a band (a sprite name in data/view.json tile_art.units),
## or "" for other units.
static func band_figure(state, u) -> String:
	if u == null or u.band_kind == "":
		return ""
	return str(band_def(state, u.band_kind).get("figure", "unit_savage"))


## What a lair on `c` is called ("Goblin warren"), or "" when `c` has none.
static func lair_name(state, c: Vector2i) -> String:
	var camp = state.lair_at(c)
	if camp == null:
		return ""
	return str(band_def(state, camp.lair_kind).get("lair", "Savage lair"))


## The kind of band a lair on `c` sends out (by coordinate, so it is stable).
static func lair_kind_at(state, c: Vector2i) -> String:
	var kinds: Array = value(state, "lair_kinds", [])
	if kinds.is_empty():
		return ""
	return str(kinds[posmod(c.x * 7 + c.y * 13, kinds.size())])


## Lairs on every savage spawn tile: camps of the Savages faction with guards.
static func place_lairs(state) -> void:
	if not enabled(state):
		return
	var f = state.savage_faction()
	var lair: Dictionary = value(state, "lair", {})
	for c in state.map.lair_coords():
		if state.camp_at(c) != null or state.city_at(c) != null:
			continue
		var kind := lair_kind_at(state, c)
		var camp = Camp.new(state._next_camp_id, str(band_def(state, kind).get("lair", "Lair")), f.id, c, float(lair.get("health", 150.0)))
		state._next_camp_id += 1
		camp.lair_kind = kind
		camp.connected = true
		camp.ever_connected = true
		for t in lair.get("guards", []):
			camp.garrison.append(state.make_troop(f.id, str(t)))
		state.camps.append(camp)


static func lairs(state) -> Array:
	return state.camps.filter(func(cp) -> bool: return cp.lair_kind != "")


static func bands(state) -> Array:
	return state.units.filter(func(u) -> bool: return u.band_kind != "")


## A lair is awake once a city of another faction is within wake_range.
## City states don't wake lairs unless city_states.json wakes_lairs is on
## (step 11): the wilds stir for the empires, not the old towns.
static func is_awake(state, lair) -> bool:
	var reach := int((value(state, "lair", {}) as Dictionary).get("wake_range", 14))
	var cs_wake := bool(state.data.city_states.get("wakes_lairs", false))
	for city in state.cities:
		if city.owner_id != lair.owner_id and Hex.distance(city.coord, lair.coord) <= reach:
			if not cs_wake and state.is_city_state(city.owner_id):
				continue
			return true
	return false


static func band_size(state) -> int:
	var grow := maxi(1, int(value(state, "grow_every", 18)))
	@warning_ignore("integer_division")
	var extra := maxi(0, state.round_number - 1) / grow
	return mini(int(value(state, "band_size", 2)) + extra, int(value(state, "band_size_max", 5)))


## A band of `kind` (troops from its unit mix) on a free walkable tile next to
## `at`, led by a chieftain. null when there's no room.
static func spawn_band(state, kind: String, at: Vector2i, size: int, home: Vector2i) -> Variant:
	var def := band_def(state, kind)
	var mix: Array = def.get("units", [])
	if mix.is_empty() or size <= 0:
		return null
	var spot: Variant = null
	for radius in range(1, 4):
		for c in Hex.ring(at, radius):
			if state.map.get_tile(c) != null and state.is_walkable(c) and state.unit_at(c) == null and state.city_at(c) == null and state.camp_at(c) == null:
				spot = c
				break
		if spot != null:
			break
	if spot == null:
		return null
	var f = state.savage_faction()
	var g = state._add_general(f.id, str(def.get("chief", "Savage chieftain")), null)
	while state.army_cap(g) < size and g.level < 20:
		g.level += 1  # a bigger band has a stronger chief who can lead it
	var u = Unit.new(state._next_unit_id, "army", f.id, spot)
	state._next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	u.band_kind = kind
	u.band_home = home
	for i in size:
		u.troops.append(state.make_troop(f.id, str(mix[i % mix.size()])))
	u.moves_left = 0.0
	state.units.append(u)
	return u


## Awake lairs send out bands on their schedule (doc: savages spawn from lair tiles).
static func spawn_from_lairs(state) -> void:
	if state.round_number < int(value(state, "first_spawn_round", 4)):
		return
	var winter: bool = state.season() == "winter"
	var every := int(value(state, "winter_spawn_every" if winter else "spawn_every", 6))
	var cap := int(value(state, "max_bands", 30))
	var per_lair := int(value(state, "bands_per_lair", 2))
	var out: Array = bands(state)
	var counts := {}
	for u in out:
		counts[u.band_home] = int(counts.get(u.band_home, 0)) + 1
	var sorted: Array = lairs(state)
	sorted.sort_custom(func(a, b) -> bool: return a.coord.y < b.coord.y or (a.coord.y == b.coord.y and a.coord.x < b.coord.x))
	for lair in sorted:
		if out.size() >= cap:
			return
		if int(counts.get(lair.coord, 0)) >= per_lair or not is_awake(state, lair):
			continue
		if state.round_number - lair.last_spawn_round < every:
			continue
		var kind: String = lair.lair_kind
		var wk := str(value(state, "winter_kind", ""))
		if winter and wk != "" and state.rng.randf() < 0.5:
			kind = wk
		var u = spawn_band(state, kind, lair.coord, band_size(state), lair.coord)
		if u == null:
			continue
		lair.last_spawn_round = state.round_number
		out.append(u)
		counts[lair.coord] = int(counts.get(lair.coord, 0)) + 1
		state.last_round_events.append({"kind": "savage_band", "unit_id": u.id, "coord": u.coord, "lair": lair.camp_name})


## Rebels gathered in a city leave as rebel bands.
static func spawn_rebels(state) -> void:
	var r: Dictionary = value(state, "rebels", {})
	var per := float(r.get("population_per_band", 2.0))
	if per <= 0.0:
		return
	for city in state.cities:
		while city.rebels >= per:
			city.rebels -= per
			var u = spawn_band(state, "rebels", city.coord, int(r.get("band_size", 2)), city.coord)
			if u == null:
				break
			u.band_rounds = int(r.get("savage_rounds", 12))
			state.last_round_events.append({"kind": "rebel_band", "unit_id": u.id, "coord": u.coord, "city_id": city.id})


## What a band goes for: something of another faction's it can attack (not
## other savages), or an improved tile of another faction's to ravage.
static func _hostile(state, u, c: Vector2i) -> bool:
	if not state.is_enemy_target(u.owner_id, c):
		return false
	var other = state.unit_at(c)
	if other != null and other.owner_id == u.owner_id:
		return false
	var camp = state.camp_at(c)
	if camp != null and camp.lair_kind != "":
		return false
	var city = state.city_at(c)
	if city != null and other == null and state.round_number - city.plundered_round < int(value(state, "plunder_cooldown", 6)):
		return false  # plundered lately: nothing left worth the fight
	return true


static func _raid_tile(state, u, c: Vector2i) -> bool:
	var t = state.map.get_tile(c)
	return t != null and t.owner_id >= 0 and t.owner_id != u.owner_id and t.improvement != "" and not t.is_ravaged() and state.city_at(c) == null


static func _less(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y or (a.y == b.y and a.x < b.x)


## Every band takes its turn: attack, close in, ravage or wander.
static func take_turn(state) -> void:
	var aggro := int(value(state, "aggro_range", 5))
	var wander := int(value(state, "wander_range", 3))
	var list: Array = bands(state)
	list.sort_custom(func(a, b) -> bool: return a.id < b.id)
	for u in list:
		if not state.units.has(u):
			continue
		if u.band_kind == "rebels":
			u.band_rounds -= 1
			if u.band_rounds <= 0:
				# Step 10: rebels that last out their time turn mercenary
				# (Mercenaries.turn_rebels); with mercenaries off they disband.
				if not state.rebels_turn_mercenary(u):
					state.last_round_events.append({"kind": "rebels_gone", "coord": u.coord})
					state._army_destroyed(u)
				continue
		u.moves_left = state.unit_max_moves(u)
		# 1. Attack the nearest thing in reach.
		var targets: Array = state.attack_targets(u).filter(func(c) -> bool: return _hostile(state, u, c))
		if not targets.is_empty():
			targets.sort_custom(func(a, b) -> bool:
				var da := Hex.distance(a, u.coord)
				var db := Hex.distance(b, u.coord)
				return da < db or (da == db and _less(a, b)))
			var report: Dictionary = state.attack(u, targets[0])
			if not report.is_empty():
				state.last_round_events.append({"kind": "savage_attack", "report": report})
			continue
		# 2. Close in on the nearest target or raid site within aggro range.
		var goal: Variant = null
		var best := 1 << 30
		# Pieces, cities and camps within range looked up once (step 12: the
		# per-tile list scans were slow with rivals on the map).
		var things := {}
		var towns := {}
		for o in state.units:
			if Hex.distance(o.coord, u.coord) <= aggro:
				things[o.coord] = true
		for city in state.cities:
			if Hex.distance(city.coord, u.coord) <= aggro:
				things[city.coord] = true
				towns[city.coord] = true
		for camp in state.camps:
			if Hex.distance(camp.coord, u.coord) <= aggro:
				things[camp.coord] = true
		for c in Hex.within(u.coord, aggro):
			if c == u.coord:
				continue
			var t = state.map.get_tile(c)
			if t == null:
				continue
			var raid: bool = t.owner_id >= 0 and t.owner_id != u.owner_id and t.improvement != "" and not t.is_ravaged() and not towns.has(c)
			if raid or (things.has(c) and _hostile(state, u, c)):
				var d := Hex.distance(u.coord, c)
				if d < best or (d == best and goal != null and _less(c, goal)):
					best = d
					goal = c
		var here_raid := _raid_tile(state, u, u.coord)
		if here_raid and (goal == null or not _hostile(state, u, goal)):
			# 3. Ravage the improved tile it stands on.
			var t = state.map.get_tile(u.coord)
			t.ravaged_seasons = int(value(state, "ravage_seasons", 2))
			u.moves_left = 0.0
			state.last_round_events.append({"kind": "ravaged", "coord": u.coord, "unit_id": u.id, "owner_id": t.owner_id})
			continue
		var reach: Dictionary = state.reachable(u)
		if goal != null:
			_step_toward(state, u, goal, reach)
			continue
		# 4. Wander near home.
		var options: Array = []
		for c in reach.keys():
			if Hex.distance(c, u.band_home) <= wander:
				options.append(c)
		if options.is_empty():
			if Hex.distance(u.coord, u.band_home) > wander:
				_step_toward(state, u, u.band_home, reach)
			continue
		options.sort_custom(func(a, b) -> bool: return _less(a, b))
		if state.rng.randf() < 0.5:
			state.move_unit(u, options[state.rng.randi_range(0, options.size() - 1)])


## Move to the reachable tile nearest `goal` (ties: most moves left, then lowest coordinate).
static func _step_toward(state, u, goal: Vector2i, reach: Dictionary) -> void:
	var pick: Variant = null
	var best_d := Hex.distance(u.coord, goal)
	var best_left := -1.0
	for c in reach.keys():
		var d := Hex.distance(c, goal)
		var left := float(reach[c])
		if d < best_d or (d == best_d and pick != null and (left > best_left or (left == best_left and _less(c, pick)))):
			pick = c
			best_d = d
			best_left = left
	if pick != null:
		state.move_unit(u, pick)


## A band beat a city: it plunders and moves on instead of taking it.
static func plunder(state, u, city, report: Dictionary) -> void:
	var f = state.get_faction(city.owner_id)
	var gold := 0.0
	if f != null:
		gold = float(f.treasury.get("gold", 0.0)) * float(value(state, "plunder_gold_share", 0.25))
		f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) - gold
	var people := minf(float(value(state, "plunder_population", 1.0)), maxf(0.0, city.population - 1.0))
	city.population -= people
	city.morale = maxf(0.0, city.morale - float(value(state, "city_morale", 15.0)))
	city.plundered_round = state.round_number
	report["plundered"] = true
	report["gold_taken"] = gold
	report["people_taken"] = people


## A lair cleared: the tile stops spawning, its bands lose their home and the
## winner's side takes the reward.
static func clear_lair(state, camp, winner_owner: int, report: Dictionary) -> void:
	var tile = state.map.get_tile(camp.coord)
	if tile != null:
		tile.savage_spawn = false
	var f = state.get_faction(winner_owner)
	var reward: Dictionary = value(state, "clear_reward", {})
	if f != null:
		for k in reward:
			if f.treasury.has(k):
				f.treasury[k] = float(f.treasury[k]) + float(reward[k])
	report["lair_cleared"] = true
	report["reward"] = reward.duplicate()
