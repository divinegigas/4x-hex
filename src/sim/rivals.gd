## Rival kingdoms (design doc section 4, build step 12): AI sides that play
## the same game the player does. Each rival is its own faction of a race
## (Elves, Orcs, Dwarves for now, on the baseline Human rules) that starts like
## the player, with a capital, a settler, an engineer and generals, and then
## grows: it trains units, sends settlers to found cities and engineers to
## build, hires generals, defends its cities, clears savage lairs and, once its
## peace runs out, marches its armies on the weakest enemy city it can reach.
## It uses GameState's own rules for everything (training, founding, building,
## armies, supply, battles), so it can do nothing the player can't. Numbers
## live in data/rivals.json. Pure functions on the game state, run from
## GameState's end-of-round resolution, right after the city states.
## Not yet: diplomacy, camps and roads, hiring mercenaries, posting bounties
## other than when a city falls, tech, race rules.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Savages = preload("res://src/sim/savages.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Battle = preload("res://src/sim/battle.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.rivals.get(key, default)


static func sub(state, section: String, key: String, default: Variant = null) -> Variant:
	return (value(state, section, {}) as Dictionary).get(key, default)


static func enabled(state) -> bool:
	return bool(value(state, "enabled", true)) and not state.data.rivals.is_empty()


static func is_rival(state, owner_id: int) -> bool:
	var f = state.get_faction(owner_id)
	return f != null and f.is_rival


## Every rival faction, in id order (fallen ones too).
static func all(state) -> Array:
	return state.factions.filter(func(f) -> bool: return f.is_rival)


## Rivals still in the game.
static func alive(state) -> Array:
	return all(state).filter(func(f) -> bool: return not bool(f.ai.get("fallen", false)))


static func cities_of(state, f) -> Array:
	return state.cities.filter(func(c) -> bool: return c.owner_id == f.id)


static func units_of(state, f, type_id: String) -> Array:
	var out: Array = state.units.filter(func(u) -> bool: return u.owner_id == f.id and u.type_id == type_id)
	out.sort_custom(func(a, b) -> bool: return a.id < b.id)
	return out


## The round a rival's war starts (it attacks you, the other rivals and the
## city states from then on).
static func war_round(state, f) -> int:
	return int(f.ai.get("war_round", int(sub(state, "war", "peace_rounds", 24)) + 1))


static func at_war(state, f) -> bool:
	return state.round_number >= war_round(state, f)


## Does rival `f` make war on `other_id` now? Never on savages or mercenaries
## (it fights them anyway when they come near or sit in a lair).
static func is_war_enemy(state, f, other_id: int) -> bool:
	var o = state.get_faction(other_id)
	if o == null or o.id == f.id or o.is_savage or o.is_mercenary:
		return false
	if o.is_city_state and not bool(sub(state, "war", "attack_city_states", true)):
		return CityStates.is_hostile(state, o, f.id)
	return at_war(state, f)


# --- Setup ---

## The lair tiles, read once a round (reading them scans the whole map).
static var _lair_cache := {}


static func lair_tiles(state) -> Array:
	var key := "%d:%d:%d" % [state.map.get_instance_id(), state.round_number, state.camps.size()]
	if not _lair_cache.has(key):
		_lair_cache.clear()
		_lair_cache[key] = state.map.lair_coords()
	return _lair_cache[key]


## Could a rival's capital go on `c`? A settler's land rules, clear of lairs
## and of the dunes.
static func _site_ok(state, c: Vector2i, min_lair: int, lairs: Array) -> bool:
	if not CityStates._site_ok(state, c):
		return false
	for l in lairs:
		if Hex.distance(l, c) < min_lair:
			return false
	# Dec 18: no capital near a gold deposit (deposits.json min_start_distance).
	if _near_deposit(state, c):
		return false
	var dry := 0
	for n in Hex.within(c, int(state.data.econ("city_claim_radius", 2))):
		var t = state.map.get_tile(n)
		if t != null and t.terrain == "desert":
			dry += 1
	return dry <= int(state.data.econ("city_site_max_desert", 3))


static func _near_deposit(state, c: Vector2i) -> bool:
	for kind in state.data.deposits:
		if str(kind).begins_with("_"):
			continue
		var reach := int(state.data.deposits[kind].get("min_start_distance", 10))
		for p in Hex.within(c, reach - 1):
			var t = state.map.get_tile(p)
			if t != null and t.deposit == kind:
				return true
	return false


## Rivals at setup: each on a free site as near ideal_distance tiles from
## your capital as it can be, at least min_player_distance from it and
## min_spacing from the other capitals. The distances halve once if there's
## no room.
static func place_rivals(state) -> void:
	if not enabled(state):
		return
	var want := int(sub(state, "setup", "count", 3))
	if want <= 0:
		return
	var terrains: Array = state.data.economy.get("city_site_terrains", [])
	var sites: Array = []
	for c in state.map.tiles:
		var t = state.map.tiles[c]
		if terrains.has(t.terrain) and not t.savage_spawn and t.owner_id < 0:
			sites.append(c)
	sites.sort_custom(func(a, b) -> bool: return CityStates._site_hash(a) < CityStates._site_hash(b))
	var lairs: Array = state.map.lair_coords()
	var min_player := int(sub(state, "setup", "min_player_distance", 22))
	var spacing := int(sub(state, "setup", "min_spacing", 22))
	var ideal := int(sub(state, "setup", "ideal_distance", 30))
	var min_lair := int(sub(state, "setup", "min_lair_distance", 6))
	for _i in want:
		var capitals: Array = state.cities.map(func(c) -> Vector2i: return c.coord)
		var player_caps: Array = state.cities.filter(func(c) -> bool: return state.get_faction(c.owner_id).is_player).map(func(c) -> Vector2i: return c.coord)
		var placed := false
		for loose in [1.0, 0.5]:
			var best: Variant = null
			var best_off := 1 << 30
			for c in sites:
				var ok := true
				var off := 0
				for p in player_caps:
					var d := Hex.distance(p, c)
					if d < int(min_player * loose):
						ok = false
						break
					off = maxi(off, absi(d - ideal))
				if not ok or off >= best_off:
					continue
				for p in capitals:
					if Hex.distance(p, c) < int(spacing * loose):
						ok = false
						break
				if ok and _site_ok(state, c, int(min_lair * loose), lairs):
					best = c
					best_off = off
					if off == 0:
						break
			if best != null:
				found(state, best)
				placed = true
				break
		if not placed:
			break


## The race of the next rival: races in turn.
static func next_race(state) -> String:
	var races: Array = value(state, "races", ["humans"])
	if races.is_empty():
		return "humans"
	return str(races[all(state).size() % races.size()])


## A new rival on `at`: its own faction, capital, starting stores, units and
## generals, like the player's start. Returns the faction.
static func found(state, at: Vector2i, race_id: String = ""):
	if race_id == "":
		race_id = next_race(state)
	var race: Dictionary = state.data.race(race_id)
	var fname := str(race.get("faction_name", race.get("name", race_id)))
	var same := all(state).filter(func(o) -> bool: return o.race_id == race_id).size()
	if same > 0:
		fname = "%s %d" % [fname, same + 1]
	var f = state.add_faction(fname, race_id, str(race.get("color", "#ffffff")), false)
	f.is_rival = true
	f.ai = {"war_round": state.round_number + int(sub(state, "war", "peace_rounds", 24))}
	var start: Dictionary = race.get("starting_resources", {})
	for k in f.treasury:
		f.treasury[k] = float(start.get(k, 0.0))
	state.ensure_start_resources(at)
	var city = state.found_city(f.id, at, state.next_city_name(f.id))
	city.population = float(race.get("starting_population", 5.0))
	city.food = float(start.get("food", 0.0))
	city.manpower = float(start.get("manpower", 0.0))
	state.sync_citizens(city)
	var counts: Dictionary = race.get("starting_units", {})
	var types: Array = counts.keys()
	types.sort()
	for type_id in types:
		for _n in int(counts[type_id]):
			var spot = state.free_tile_near(at, str(type_id), 3)
			if spot != null:
				state.spawn_unit(f.id, str(type_id), spot)
	state.setup_generals(f, city)
	return f


## Debug: a rival on free land a few tiles from `near` (null when there's no
## room), with a short peace and a head start (debug in rivals.json).
static func debug_spawn(state, near: Vector2i):
	var lairs: Array = state.map.lair_coords()
	for strict in [true, false]:
		for radius in range(5, 14):
			for c in Hex.ring(near, radius):
				var t = state.map.get_tile(c)
				if t == null:
					continue
				if strict and not _site_ok(state, c, 3, lairs):
					continue
				if not strict and (t.owner_id >= 0 or t.savage_spawn or not state.is_walkable(c) or state.unit_at(c) != null or state.city_at(c) != null or state.camp_at(c) != null or state.data.terrain_water(t.terrain) != ""):
					continue
				var f = found(state, c)
				# A short peace and a ready army's worth of units, so you can
				# watch a war soon.
				f.ai["war_round"] = state.round_number + int(sub(state, "debug", "peace_rounds", 3))
				var city = state.city_at(c)
				for type_id in sub(state, "debug", "head_start_units", []):
					city.reserve.append(state.make_troop(f.id, str(type_id)))
				state.last_round_events.append({"kind": "rival_arrived", "faction_id": f.id})
				return f
	return null


# --- Hooks from GameState ---

## After a battle: attacking a rival before its war starts starts it now.
static func on_battle(state, report: Dictionary) -> void:
	var def = state.get_faction(int(report.get("defender_owner", -1)))
	var att = state.get_faction(int(report.get("attacker_owner", -1)))
	if def == null or att == null or not def.is_rival or att.is_savage or att.is_mercenary:
		return
	if not at_war(state, def):
		def.ai["war_round"] = state.round_number
		def.ai["war_told"] = true
		state.last_round_events.append({"kind": "rival_war", "faction_id": def.id, "provoked_by": att.id})


## A rival's city fell to `taker`: the rival puts a share of its gold on them.
static func on_city_fall(state, taker: int, city) -> void:
	var f = state.get_faction(city.owner_id)
	if f == null or not f.is_rival:
		return
	var t = state.get_faction(taker)
	if t == null or t.is_savage or t.is_mercenary:
		return
	var gold := float(f.treasury.get("gold", 0.0))
	if gold < float(sub(state, "bounty", "min_gold", 30.0)) - 0.0001:
		return
	var amount := floorf(minf(gold * float(sub(state, "bounty", "share", 0.3)), float(sub(state, "bounty", "max", 80.0))))
	if Bounties.can_post(state, f.id, "faction", taker, amount) != "":
		return
	Bounties.post(state, f.id, "faction", taker, amount)
	state.last_round_events.append({"kind": "rival_bounty", "faction_id": f.id, "other_id": taker, "amount": amount})


# --- The rivals' turn ---

## Every rival acts, one after another: generals, training,
## settlers, engineers, then its armies.
static func take_turn(state) -> void:
	if not enabled(state):
		return
	for f in alive(state):
		turn_for(state, f)


## One rival's turn (HUD tweaks Dec 24: the sides now move one at a time,
## GameState.end_round_plan).
static func turn_for(state, f) -> void:
	if f == null or not enabled(state) or bool(f.ai.get("fallen", false)):
		return
	var mine: Array = cities_of(state, f)
	if mine.is_empty() and units_of(state, f, "settler").is_empty():
		_fallen(state, f)
		return
	if at_war(state, f) and not bool(f.ai.get("war_told", false)):
		f.ai["war_told"] = true
		state.last_round_events.append({"kind": "rival_war", "faction_id": f.id, "provoked_by": -1})
	_hire(state, f, mine)
	for city in mine:
		_train(state, f, city, mine)
	_settlers(state, f, mine)
	_engineers(state, f, mine)
	_armies(state, f, mine)


## A rival with no cities and no settler left is out of the game: its pieces
## leave the map and its generals go.
static func _fallen(state, f) -> void:
	f.ai["fallen"] = true
	for u in state.units.duplicate():
		if u.owner_id == f.id:
			state.remove_unit(u)
	for g in state.generals.duplicate():
		if g.owner_id == f.id:
			state.generals.erase(g)
	state.last_round_events.append({"kind": "rival_fallen", "faction_id": f.id})


static func _generals(state, f) -> Array:
	var out: Array = state.generals.filter(func(g) -> bool: return g.owner_id == f.id and g.superior_id < 0)
	out.sort_custom(func(a, b) -> bool: return a.id < b.id)
	return out


## Hire a general when there are fewer than max_generals, war is near and
## there's gold to spare.
static func _hire(state, f, mine: Array) -> void:
	if mine.is_empty() or state.round_number < war_round(state, f) - int(sub(state, "war", "prepare_rounds", 8)):
		return
	if _generals(state, f).size() >= int(sub(state, "ai", "max_generals", 3)):
		return
	var cost := float(state.hire_cost().get("gold", 60.0))
	if float(f.treasury.get("gold", 0.0)) - cost < float(sub(state, "ai", "hire_gold_reserve", 30.0)):
		return
	var best = mine[0]
	for city in mine:
		if city.reserve.size() > best.reserve.size():
			best = city
	if state.can_hire_general(best) == "":
		state.hire_general(best)


## How many combat units a city keeps home.
static func garrison_target(state, city) -> int:
	var want: float = float(sub(state, "ai", "garrison_base", 1)) + float(sub(state, "ai", "garrison_per_population", 0.25)) * city.population
	return mini(int(sub(state, "ai", "garrison_max", 4)), floori(want + 0.0001))


## Combat units the rival holds: reserves plus armies in the field.
static func field_count(state, f, mine: Array) -> int:
	var n := 0
	for city in mine:
		n += city.reserve.size()
	for u in units_of(state, f, "army"):
		n += u.troops.size()
	return n


static func _army_pick(state, have: int) -> String:
	var mix: Array = sub(state, "ai", "army_units", ["infantry"])
	return str(mix[have % mix.size()]) if not mix.is_empty() else "infantry"


## Combat units train at the best tier the rival's research allows (step 13).
static func _try_train(state, city, type_id: String) -> bool:
	var tier: int = state.best_tier(city.owner_id, type_id) if state.data.is_combat_unit(type_id) else 1
	if state.can_train(city, type_id, tier) == "":
		state.start_training(city, type_id, tier)
		return true
	return false


## One city's training pick: defence, garrison, a settler, an engineer, then
## the field army as war comes near.
static func _train(state, f, city, mine: Array) -> void:
	if city.training != "":
		return
	var threatened: bool = not threats(state, f, city, int(sub(state, "defence", "defend_range", 5))).is_empty()
	if threatened and city.reserve.size() < int(sub(state, "ai", "garrison_max", 4)) + 2:
		if _try_train(state, city, _army_pick(state, city.reserve.size())):
			return
	if city.reserve.size() < garrison_target(state, city):
		if _try_train(state, city, _army_pick(state, city.reserve.size())):
			return
	if _wants_settler(state, f, city, mine) and _try_train(state, city, "settler"):
		return
	var engineers := units_of(state, f, "engineer").size()
	if engineers < int(sub(state, "ai", "engineers_per_city", 1)) * mine.size() and not _training(mine, "engineer"):
		if not _build_plan(state, city, city.coord).is_empty() and _try_train(state, city, "engineer"):
			return
	if state.round_number >= war_round(state, f) - int(sub(state, "war", "prepare_rounds", 8)):
		# Generals first: save up for one before training more of the field army.
		var short := _generals(state, f).size() < int(sub(state, "ai", "max_generals", 3))
		if short and not f.general_pool.is_empty() and float(f.treasury.get("gold", 0.0)) < float(state.hire_cost().get("gold", 60.0)) + float(sub(state, "ai", "hire_gold_reserve", 30.0)):
			return
		# Field units gather where a general waits, so an army can form there.
		if city != muster_city(state, f, mine):
			return
		var gens := maxi(1, _generals(state, f).size())
		var want := mini(int(sub(state, "ai", "field_max", 12)), gens * int(sub(state, "ai", "field_per_general", 4)) + garrison_target(state, city) * mine.size())
		var have := field_count(state, f, mine)
		if have < want:
			_try_train(state, city, _army_pick(state, have))


## Where the field army gathers: the city with a waiting general and the
## biggest reserve, else the rival's first city.
static func muster_city(state, f, mine: Array):
	var best = null
	for g in _generals(state, f):
		if g.army_id >= 0 or g.city_id < 0:
			continue
		var city = state.get_city(g.city_id)
		if city != null and city.owner_id == f.id and (best == null or city.reserve.size() > best.reserve.size() or (city.reserve.size() == best.reserve.size() and city.id < best.id)):
			best = city
	if best == null and not mine.is_empty():
		best = mine[0]
	return best


static func _training(mine: Array, type_id: String) -> bool:
	for c in mine:
		if c.training == type_id:
			return true
	return false


static func _wants_settler(state, f, city, mine: Array) -> bool:
	if mine.size() >= int(sub(state, "ai", "max_cities", 6)):
		return false
	if city.population < float(sub(state, "ai", "settler_min_population", 5)) - 0.0001:
		return false
	if not units_of(state, f, "settler").is_empty() or _training(mine, "settler"):
		return false
	if state.can_train(city, "settler") != "":
		return false
	# Looking for a site is the costly part: when there was none, look again
	# only every few rounds.
	if state.round_number < int(f.ai.get("no_site_until", -1)):
		return false
	if best_site(state, f, city.coord) == null:
		f.ai["no_site_until"] = state.round_number + 5
		return false
	return true


# --- Settlers ---

## Is `c` a place this rival could found a city? A settler's rules, clear of
## lairs and the dunes, and not where an enemy army stands next to it.
static func _found_ok(state, c: Vector2i, lairs: Array) -> bool:
	return _site_ok(state, c, int(state.data.econ("city_min_lair_distance", 4)), lairs)


## The best site for a new city within settle_range of the rival's cities
## (or of `from` when it has none): site_values of the land around it, less
## site_distance_cost per tile from `from`. null when nothing fits.
static func best_site(state, f, from: Vector2i, lairs: Variant = null):
	if lairs == null:
		lairs = lair_tiles(state)
	var reach := int(sub(state, "ai", "settle_range", 9))
	var centres: Array = cities_of(state, f).map(func(c) -> Vector2i: return c.coord)
	if centres.is_empty():
		centres = [from]
	var values: Dictionary = sub(state, "ai", "site_values", {})
	var cost := float(sub(state, "ai", "site_distance_cost", 0.6))
	var terrains: Array = state.data.economy.get("city_site_terrains", [])
	var seen := {}
	var best: Variant = null
	var best_score := -INF
	for centre in centres:
		for c in Hex.within(centre, reach):
			if seen.has(c):
				continue
			seen[c] = true
			var t = state.map.get_tile(c)
			if t == null or not terrains.has(t.terrain) or t.owner_id >= 0:
				continue
			if not _found_ok(state, c, lairs):
				continue
			var score := -cost * Hex.distance(from, c)
			for n in Hex.within(c, 2):
				var nt = state.map.get_tile(n)
				if nt != null and nt.owner_id < 0:
					score += float(values.get(nt.terrain, 0.0))
			if score > best_score or (score == best_score and Savages._less(c, best)):
				best = c
				best_score = score
	return best


## Step `u` along the cheapest route toward `goal`, as far as it gets this
## round. Falls back to the straight-line step when there's no route.
static func walk_toward(state, u, goal: Vector2i) -> void:
	var reach: Dictionary = state.reachable(u)
	if reach.is_empty():
		return
	if reach.has(goal):
		state.move_unit(u, goal)
		return
	var path: Array = state.find_path(u.coord, goal)
	var pick: Variant = null
	for i in range(1, path.size()):
		if reach.has(path[i]):
			pick = path[i]
	if pick != null:
		state.move_unit(u, pick)
	else:
		Savages._step_toward(state, u, goal, reach)


static func _settlers(state, f, mine: Array) -> void:
	var goals: Dictionary = f.ai.get("settle_goals", {})
	var list: Array = units_of(state, f, "settler")
	if list.is_empty():
		return
	var lairs: Array = lair_tiles(state)
	for u in list:
		if not state.units.has(u):
			continue
		if state.can_found_city(u) == "" and _found_ok(state, u.coord, lairs) and (goals.get(u.id) == u.coord or mine.is_empty()):
			var city = state.found_city_with(u)
			goals.erase(u.id)
			if city != null:
				state.last_round_events.append({"kind": "rival_city", "faction_id": f.id, "city_id": city.id})
			continue
		var goal: Variant = goals.get(u.id)
		if goal == null or not _found_ok(state, goal, lairs) or (state.unit_at(goal) != null and goal != u.coord):
			goal = best_site(state, f, u.coord, lairs)
			if goal == null:
				goals.erase(u.id)
				continue
			goals[u.id] = goal
		if u.coord != goal:
			walk_toward(state, u, goal)
		if u.coord == goal and state.can_found_city(u) == "":
			var city = state.found_city_with(u)
			goals.erase(u.id)
			if city != null:
				state.last_round_events.append({"kind": "rival_city", "faction_id": f.id, "city_id": city.id})
	f.ai["settle_goals"] = goals


# --- Engineers ---

static func _build_plan(state, city, from: Vector2i) -> Dictionary:
	return CityStates.plan_build(state, city, sub(state, "ai", "builds", ["farm"]), from, int(sub(state, "ai", "build_range", 3)))


## Each engineer works for the nearest of the rival's cities that has
## something to build (trying the three nearest).
static func _engineers(state, f, mine: Array) -> void:
	if mine.is_empty():
		return
	for u in units_of(state, f, "engineer"):
		if u.job != "":
			continue
		var order: Array = mine.duplicate()
		order.sort_custom(func(a, b) -> bool:
			var da := Hex.distance(a.coord, u.coord)
			var db := Hex.distance(b.coord, u.coord)
			return da < db or (da == db and a.id < b.id))
		var plan := {}
		for i in mini(3, order.size()):
			plan = _build_plan(state, order[i], u.coord)
			if not plan.is_empty():
				break
		if plan.is_empty():
			continue
		var at: Vector2i = plan["coord"]
		if u.coord != at:
			walk_toward(state, u, at)
		if u.coord == at and state.can_build(u, str(plan["improvement"])) == "":
			state.start_building(u, str(plan["improvement"]))


# --- Armies ---

## Is the army or piece on `c` one the rival fights near its cities? Savage
## bands, free mercenaries, and the armies of anyone it's at war with.
static func _threat(state, f, u) -> bool:
	if u.owner_id == f.id or u.type_id != "army":
		return false
	if state.is_savage(u.owner_id) or state.is_mercenary(u.owner_id):
		return true
	return is_war_enemy(state, f, u.owner_id)


## Enemy armies within `reach` of the city, nearest first.
static func threats(state, f, city, reach: int) -> Array:
	var out: Array = []
	for u in state.units:
		if Hex.distance(u.coord, city.coord) <= reach and _threat(state, f, u):
			out.append(u.coord)
	out.sort_custom(func(a, b) -> bool:
		var da := Hex.distance(a, city.coord)
		var db := Hex.distance(b, city.coord)
		return da < db or (da == db and Savages._less(a, b)))
	return out


## The chance the army wins against `target`: the fight played battle_samples
## times on copies (lone pieces are a sure win).
static func win_chance(state, u, target: Vector2i) -> float:
	var eng: Dictionary = Battle.engagement(state, u, target)
	if eng.is_empty():
		return 0.0
	if eng["kind"] == "piece":
		return 1.0
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([state.round_number, u.id, target, "rival"])
	var n := maxi(1, int(sub(state, "war", "battle_samples", 24)))
	var wins := 0
	for _i in n:
		if Battle.simulate(state, eng, rng)["winner"] == "attacker":
			wins += 1
	return float(wins) / float(n)


static func army_health(state, u) -> float:
	var have := 0.0
	var top := 0.0
	for t in u.troops:
		have += t.health
		top += state.troop_full_health(t)
	return have / top if top > 0.0 else 0.0


static func _nearest_city(mine: Array, at: Vector2i):
	var best = null
	for city in mine:
		if best == null or Hex.distance(city.coord, at) < Hex.distance(best.coord, at) or (Hex.distance(city.coord, at) == Hex.distance(best.coord, at) and city.id < best.id):
			best = city
	return best


## Enemy cities worth marching on from `from`, best first: [{coord, score}].
static func war_targets(state, f, mine: Array) -> Array:
	var reach := int(sub(state, "war", "target_range", 11))
	var per_unit := float(sub(state, "war", "target_strength_cost", 2.0))
	var cs_cost := float(sub(state, "war", "city_state_cost", 4.0))
	var out: Array = []
	for city in state.cities:
		if city.owner_id == f.id or not is_war_enemy(state, f, city.owner_id):
			continue
		var home = _nearest_city(mine, city.coord)
		if home == null:
			continue
		var d := Hex.distance(home.coord, city.coord)
		if d > reach:
			continue
		var defenders: int = city.reserve.size()
		var on = state.unit_at(city.coord)
		if on != null and on.owner_id == city.owner_id:
			defenders += on.troops.size()
		var score := float(d) + per_unit * defenders
		if state.is_city_state(city.owner_id):
			score += cs_cost
		out.append({"coord": city.coord, "score": score})
	out.sort_custom(func(a, b) -> bool:
		return float(a["score"]) < float(b["score"]) or (float(a["score"]) == float(b["score"]) and Savages._less(a["coord"], b["coord"])))
	return out


## Awake savage lairs within lair_range of the rival's cities, nearest first.
static func lair_targets(state, f, mine: Array) -> Array:
	var reach := int(sub(state, "war", "lair_range", 7))
	var out: Array = []
	for camp in state.camps:
		if camp.lair_kind == "" or not Savages.is_awake(state, camp):
			continue
		var home = _nearest_city(mine, camp.coord)
		if home != null and Hex.distance(home.coord, camp.coord) <= reach:
			out.append(camp.coord)
	out.sort_custom(func(a, b) -> bool:
		var da := Hex.distance(_nearest_city(mine, a).coord, a)
		var db := Hex.distance(_nearest_city(mine, b).coord, b)
		return da < db or (da == db and Savages._less(a, b)))
	return out


## Defence first (a waiting general leads the reserve out at a threat), then
## new field armies once war is near, then every army in the field acts.
static func _armies(state, f, mine: Array) -> void:
	var defend := int(sub(state, "defence", "defend_range", 5))
	var min_army := int(sub(state, "war", "min_army", 3))
	var keep := int(sub(state, "war", "garrison_keep", 1))
	var waiting: Array = _generals(state, f).filter(func(g) -> bool: return g.army_id < 0 and g.city_id >= 0)
	var lairs: Array = lair_targets(state, f, mine)
	for city in mine:
		var g = null
		for w in waiting:
			if w.city_id == city.id:
				g = w
				break
		if g == null or city.reserve.is_empty():
			continue
		var sortie: bool = not threats(state, f, city, defend).is_empty()
		var campaign: bool = not sortie and city.reserve.size() >= keep + mini(min_army, state.army_cap(g)) \
			and (at_war(state, f) or not lairs.is_empty())
		if not sortie and not campaign:
			continue
		var ids: Array = state.default_army_troops(city, g)
		if not sortie:
			while ids.size() > 0 and city.reserve.size() - ids.size() < keep:
				ids.pop_back()
		elif ids.size() >= city.reserve.size() and ids.size() > 1:
			ids.pop_back()  # Keep one unit home to hold the city.
		if ids.is_empty():
			continue
		var army = state.form_army(city, g.id, ids)
		if army != null:
			waiting.erase(g)
			if sortie:
				state.last_round_events.append({"kind": "rival_sortie", "faction_id": f.id, "unit_id": army.id})
	var targets: Dictionary = f.ai.get("targets", {})
	for u in units_of(state, f, "army"):
		if not state.units.has(u) or u.job != "":
			continue
		if u.troops.is_empty():
			# An army left with no units breaks up; its general goes home.
			targets.erase(u.id)
			state._army_destroyed(u)
			continue
		_field(state, f, mine, u, targets, lairs)
	f.ai["targets"] = targets


## One army's round.
static func _field(state, f, mine: Array, u, targets: Dictionary, lairs: Array) -> void:
	var chance_needed := float(sub(state, "war", "attack_win_chance", 0.6))
	var min_army := int(sub(state, "war", "min_army", 3))
	var home = _nearest_city(mine, u.coord)
	# 1. Any enemy in reach it can beat: armies near its cities, lone pieces
	# and whatever it is marching on.
	var goal: Variant = targets.get(u.id)
	for c in state.attack_targets(u):
		var other = state.unit_at(c)
		var foe := false
		if goal != null and c == goal:
			foe = true
		elif other != null and other.owner_id != u.owner_id and (_threat(state, f, other) or (other.type_id != "army" and other.type_id != "detachment" and is_war_enemy(state, f, other.owner_id))):
			foe = true
		var needed := chance_needed
		if home != null and Hex.distance(c, home.coord) <= int(sub(state, "defence", "defend_range", 5)):
			needed = float(sub(state, "defence", "defend_win_chance", 0.4))
		if foe and win_chance(state, u, c) >= needed - 0.0001:
			var report: Dictionary = state.attack(u, c)
			if not report.is_empty():
				state.last_round_events.append({"kind": "rival_attack", "faction_id": f.id, "report": report})
			return
	# 2. Worn down: go home and refill.
	var weak: bool = u.troops.size() < mini(min_army, _cap(state, u)) \
		or army_health(state, u) < float(sub(state, "war", "retreat_health", 0.5)) \
		or u.morale < float(sub(state, "war", "retreat_morale", 60.0))
	# Worn but still able to take the city it marches on: press on.
	if weak and goal != null and state.city_at(goal) != null and _goal_ok(state, f, goal) \
			and win_chance(state, u, goal) >= chance_needed - 0.0001:
		weak = false
	if weak and home != null:
		targets.erase(u.id)
		_go_home(state, u, home)
		return
	# 3. Threats near its cities it can beat: close in. An army marching on an
	# enemy city only turns back for threats right by its cities.
	if home != null:
		var reach := int(sub(state, "defence", "chase_range", 7))
		if goal != null and state.city_at(goal) != null and _goal_ok(state, f, goal):
			reach = int(sub(state, "defence", "defend_range", 5))
		var near: Array = threats(state, f, home, reach)
		if not near.is_empty() and win_chance(state, u, near[0]) >= float(sub(state, "defence", "defend_win_chance", 0.4)) - 0.0001:
			walk_toward(state, u, near[0])
			return
	# 4. March on its target (a war target, else an awake lair).
	if goal != null and not _goal_ok(state, f, goal):
		goal = null
	var since := int(f.ai.get("target_round_%d" % u.id, -1000))
	# A lair picked before the war started gives way to a war target at once.
	var war_began: bool = at_war(state, f) and since < war_round(state, f) and goal != null and state.city_at(goal) == null
	if goal == null or war_began or state.round_number - since >= int(sub(state, "war", "retarget_rounds", 6)):
		goal = _pick_goal(state, f, mine, u, lairs)
		f.ai["target_round_%d" % u.id] = state.round_number
	if goal == null:
		targets.erase(u.id)
		if home != null:
			_go_home(state, u, home)
		return
	targets[u.id] = goal
	if Hex.distance(u.coord, goal) <= 1:
		return  # In place; waits for better odds (or reinforcements next round).
	walk_toward(state, u, goal)


static func _cap(state, u) -> int:
	var g = state.army_general(u)
	return state.army_cap(g) if g != null else 1


## Still a target? An enemy city it makes war on, or a lair camp.
static func _goal_ok(state, f, goal: Vector2i) -> bool:
	var city = state.city_at(goal)
	if city != null:
		return city.owner_id != f.id and is_war_enemy(state, f, city.owner_id)
	var camp = state.camp_at(goal)
	return camp != null and camp.lair_kind != ""


static func _pick_goal(state, f, mine: Array, u, lairs: Array):
	if at_war(state, f):
		var list: Array = war_targets(state, f, mine)
		for i in mini(3, list.size()):
			var c: Vector2i = list[i]["coord"]
			if _can_reach(state, f, u, c):
				return c
	for i in mini(2, lairs.size()):
		if _can_reach(state, f, u, lairs[i]):
			return lairs[i]
	return null


## Is there a land route from the army to `goal`? A miss (across the sea, say)
## searches the whole land mass, so misses are remembered for 10 rounds.
static func _can_reach(state, f, u, goal: Vector2i) -> bool:
	var misses: Dictionary = f.ai.get("no_route", {})
	var key := "%d,%d>%d,%d" % [goal.x, goal.y, u.coord.x, u.coord.y]
	if state.round_number < int(misses.get(key, -1)):
		return false
	if not state.find_path(u.coord, goal).is_empty():
		return true
	for k in misses.keys():
		if int(misses[k]) <= state.round_number:
			misses.erase(k)
	misses[key] = state.round_number + 10
	f.ai["no_route"] = misses
	return false


## Walk home; once in or next to the city, top up from the reserve (keeping
## garrison_keep home) or, if there's nothing to add and it's worn, disband.
static func _go_home(state, u, home) -> void:
	if Hex.distance(u.coord, home.coord) > 1:
		walk_toward(state, u, home.coord)
	if Hex.distance(u.coord, home.coord) > 1:
		return
	var keep := int(sub(state, "war", "garrison_keep", 1))
	for t in home.reserve.duplicate():
		if home.reserve.size() <= keep or state.army_room(u) <= 0:
			break
		state.add_to_army(u, t.id)
	var min_army := int(sub(state, "war", "min_army", 3))
	if u.troops.size() < mini(min_army, _cap(state, u)) and state.can_disband_army(u) == "":
		state.disband_army(u)
