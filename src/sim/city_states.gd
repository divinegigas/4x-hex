## City states (design doc section 4, build step 11): neutral towns that grow
## like a player's city but never found new ones. Each is its own faction with
## one city, a warden (general) and a mini-AI: it trains a garrison, sends an
## engineer out to build, leads its warden out against armies that come near,
## and keeps a mood (attitude) toward every other side that gifts, trade pacts,
## fighting and pillage change. Numbers live in data/city_states.json. Pure
## functions on the game state, run from GameState's end-of-round resolution.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Savages = preload("res://src/sim/savages.gd")
const Bounties = preload("res://src/sim/bounties.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.city_states.get(key, default)


static func sub(state, section: String, key: String, default: Variant = null) -> Variant:
	return (value(state, section, {}) as Dictionary).get(key, default)


static func enabled(state) -> bool:
	return bool(value(state, "enabled", true)) and not state.data.city_states.is_empty()


static func is_city_state(state, owner_id: int) -> bool:
	var f = state.get_faction(owner_id)
	return f != null and f.is_city_state


## Every city-state faction, in id order.
static func all(state) -> Array:
	return state.factions.filter(func(f) -> bool: return f.is_city_state)


## The city a city state lives in (null once it has fallen).
static func home(state, f):
	for city in state.cities:
		if city.owner_id == f.id:
			return city
	return null


static func kind_def(state, kind: String) -> Dictionary:
	return (value(state, "kinds", {}) as Dictionary).get(kind, {})


## What a city state calls itself by kind: "Trade town".
static func kind_name(state, f) -> String:
	return str(kind_def(state, f.cs_kind).get("name", f.cs_kind.capitalize()))


## The kind of the next city state: kind_order in turn, so a map gets a mix.
static func next_kind(state) -> String:
	var order: Array = value(state, "kind_order", [])
	if order.is_empty():
		return ""
	return str(order[all(state).size() % order.size()])


## The warden: the general who waits in (or leads out from) the city.
static func warden(state, f):
	for g in state.generals:
		if g.owner_id == f.id and g.superior_id < 0:
			return g
	return null


## The warden's army on the map, or null.
static func warden_army(state, f):
	var g = warden(state, f)
	return state.get_unit(g.army_id) if g != null and g.army_id >= 0 else null


# --- Setup ---

static func _site_hash(c: Vector2i) -> int:
	return ((c.x * 83492791) ^ (c.y * 2971215073) ^ 0x2545f491) & 0x7fffffff


## Could a city state be founded on `c`? Same land rules as a settler.
static func _site_ok(state, c: Vector2i) -> bool:
	var t = state.map.get_tile(c)
	if t == null or t.savage_spawn or t.owner_id >= 0 or not state.is_walkable(c):
		return false
	if not (state.data.economy.get("city_site_terrains", []) as Array).has(t.terrain):
		return false
	if state.unit_at(c) != null or state.city_at(c) != null or state.camp_at(c) != null:
		return false
	var min_city := int(state.data.econ("city_min_distance", 4))
	for city in state.cities:
		if Hex.distance(city.coord, c) < min_city:
			return false
	return true


## City states at setup: on city-site land, far from the players' cities, the
## lairs and each other. The spacing halves once if there isn't room.
static func place_city_states(state) -> void:
	if not enabled(state):
		return
	var want := int(sub(state, "setup", "count", 6))
	if want <= 0:
		return
	var min_player := int(sub(state, "setup", "min_player_distance", 12))
	var min_lair := int(sub(state, "setup", "min_lair_distance", 4))
	var spacing := int(sub(state, "setup", "min_spacing", 14))
	var lairs: Array = state.map.lair_coords()
	var players: Array = state.cities.filter(func(c) -> bool: return not is_city_state(state, c.owner_id))
	var sites: Array = []
	for c in state.map.tiles:
		if _site_ok(state, c):
			sites.append(c)
	sites.sort_custom(func(a, b) -> bool: return _site_hash(a) < _site_hash(b))
	var placed: Array = []
	for pass_spacing in [spacing, maxi(5, int(spacing / 2.0))]:
		for c in sites:
			if placed.size() >= want:
				break
			if placed.has(c):
				continue
			var ok := true
			for city in players:
				if Hex.distance(city.coord, c) < min_player:
					ok = false
					break
			if ok:
				for l in lairs:
					if Hex.distance(l, c) < min_lair:
						ok = false
						break
			if ok:
				for p in placed:
					if Hex.distance(p, c) < pass_spacing:
						ok = false
						break
			if ok:
				placed.append(c)
	for c in placed:
		if _site_ok(state, c):
			found(state, c)


## The next city state name from city_states.json names, then "Free city N".
static func _next_name(state) -> String:
	var names: Array = value(state, "names", [])
	var used := {}
	for city in state.cities:
		used[city.city_name] = true
	for n in names:
		if not used.has(str(n)):
			return str(n)
	return "Free city %d" % (all(state).size() + 1)


## A new city state on `at`: its own faction, city, starting stores,
## garrison and warden. Returns the faction.
static func found(state, at: Vector2i, kind: String = ""):
	if kind == "":
		kind = next_kind(state)
	var def := kind_def(state, kind)
	var colors: Array = value(state, "colors", ["#7fa86b"])
	var color := str(colors[all(state).size() % colors.size()])
	var city_name := _next_name(state)
	var f = state.add_faction(city_name, str(value(state, "race", "humans")), color, false)
	f.is_city_state = true
	f.cs_kind = kind
	f.border_html = color
	var start: Dictionary = sub(state, "setup", "start_resources", {})
	for k in f.treasury:
		f.treasury[k] = float(start.get(k, 0.0))
	var city = state.found_city(f.id, at, city_name)
	city.population = float(sub(state, "setup", "start_population", 4))
	city.food = float(start.get("food", 0.0))
	city.manpower = float(start.get("manpower", 0.0))
	state.set_city_focus(city, str(def.get("focus", "balanced")), true)
	for t in def.get("garrison", []):
		city.reserve.append(state.make_troop(f.id, str(t)))
	var g = state._add_general(f.id, str(value(state, "warden_name", "Warden of %s")) % city_name, city)
	g.level = int(sub(state, "ai", "warden_level", 3))
	state.sync_citizens(city)
	return f


## Debug: a city state on free land a few tiles from `near` (null when there's no room).
static func debug_spawn(state, near: Vector2i):
	for strict in [true, false]:
		for radius in range(4, 12):
			for c in Hex.ring(near, radius):
				var t = state.map.get_tile(c)
				if t == null:
					continue
				if strict and not _site_ok(state, c):
					continue
				if not strict and (t.owner_id >= 0 or t.savage_spawn or not state.is_walkable(c) or state.unit_at(c) != null or state.city_at(c) != null or state.camp_at(c) != null or state.data.terrain_water(t.terrain) != ""):
					continue
				return found(state, c)
	return null


# --- Attitude ---

## Can this side be on a city state's books at all? Savages, free mercenaries
## and other city states are not.
static func has_mood_toward(state, other_id: int) -> bool:
	var o = state.get_faction(other_id)
	return o != null and not o.is_savage and not o.is_mercenary and not o.is_city_state


static func attitude(state, f, other_id: int) -> float:
	return float(f.attitude.get(other_id, float(sub(state, "attitude", "start", 0.0))))


## The word for an attitude: "Friendly".
static func standing(state, amount: float) -> String:
	var word := ""
	for s in value(state, "standings", []):
		if amount >= float(s.get("min", 0.0)) - 0.0001:
			word = str(s.get("name", ""))
	if word == "":
		var list: Array = value(state, "standings", [])
		word = str(list[0].get("name", "")) if not list.is_empty() else ""
	return word


static func is_hostile(state, f, other_id: int) -> bool:
	return has_mood_toward(state, other_id) and attitude(state, f, other_id) < float(value(state, "hostile_below", -50.0))


## Change how `f` feels about `other_id` (clamped to -100..100) with an event.
static func change(state, f, other_id: int, amount: float, why: String) -> void:
	if not has_mood_toward(state, other_id) or absf(amount) < 0.0001:
		return
	var before := attitude(state, f, other_id)
	var after := clampf(before + amount, -100.0, 100.0)
	f.attitude[other_id] = after
	var was := standing(state, before)
	var now := standing(state, after)
	if why != "drift" and why != "pact":
		state.last_round_events.append({"kind": "city_state_mood", "faction_id": f.id, "other_id": other_id, "amount": after - before, "why": why})
	if was != now:
		state.last_round_events.append({"kind": "city_state_standing", "faction_id": f.id, "other_id": other_id, "standing": now, "up": after > before})


## City states within `reach` of `at` (by their city).
static func near(state, at: Vector2i, reach: int) -> Array:
	var out: Array = []
	for f in all(state):
		var city = home(state, f)
		if city != null and Hex.distance(city.coord, at) <= reach:
			out.append(f)
	return out


# --- Hooks from GameState ---

## After a battle (GameState.attack): a side that attacks a city state angers
## it (and loses its pact); beating savages or free mercenaries near a city
## state pleases it.
static func on_battle(state, report: Dictionary) -> void:
	if not enabled(state):
		return
	var att := int(report.get("attacker_owner", -1))
	var def := int(report.get("defender_owner", -1))
	var defender = state.get_faction(def)
	if defender != null and defender.is_city_state and has_mood_toward(state, att):
		change(state, defender, att, float(sub(state, "attitude", "attacked", -40.0)), "attacked")
		end_pact(state, defender, att, "attacked")
	var won: bool = str(report.get("winner", "")) == "attacker"
	var winner := att if won else def
	var loser := def if won else att
	if has_mood_toward(state, winner) and (state.is_savage(loser) or state.is_mercenary(loser)):
		var at: Vector2i = report.get("target", Vector2i.ZERO)
		for f in near(state, at, int(sub(state, "attitude", "near_range", 6))):
			change(state, f, winner, float(sub(state, "attitude", "defended", 10.0)), "defended")


## A city state's city was taken or plundered by `taker`: every other city
## state thinks less of them.
static func on_city_fall(state, taker: int, city) -> void:
	if not enabled(state) or not is_city_state(state, city.owner_id):
		return
	for f in all(state):
		if f.id != city.owner_id:
			change(state, f, taker, float(sub(state, "attitude", "conquest", -25.0)), "conquest")


## `who` tore up a road at `at`.
static func on_pillage(state, who: int, at: Vector2i) -> void:
	if not enabled(state):
		return
	for f in near(state, at, int(sub(state, "attitude", "near_range", 6))):
		change(state, f, who, float(sub(state, "attitude", "pillage_near", -10.0)), "pillage")


## `who` cleared a savage lair at `at`.
static func on_lair_cleared(state, who: int, at: Vector2i) -> void:
	if not enabled(state):
		return
	for f in near(state, at, int(sub(state, "attitude", "near_range", 6)) * 2):
		change(state, f, who, float(sub(state, "attitude", "lair_cleared", 15.0)), "lair")


# --- Gifts and trade pacts ---

static func gift_amounts(state) -> Array:
	return sub(state, "attitude", "gift_amounts", [25, 100])


static func can_gift(state, giver: int, f, amount: float) -> String:
	if f == null or not f.is_city_state or home(state, f) == null:
		return "Not a city state"
	if not has_mood_toward(state, giver):
		return "They won't take that"
	var g = state.get_faction(giver)
	if amount <= 0.0:
		return "Give some gold"
	if g == null or float(g.treasury.get("gold", 0.0)) < amount - 0.0001:
		return "Not enough gold: %d needed" % roundi(amount)
	return ""


static func gift(state, giver: int, f, amount: float) -> bool:
	if can_gift(state, giver, f, amount) != "":
		return false
	var g = state.get_faction(giver)
	g.treasury["gold"] = float(g.treasury["gold"]) - amount
	f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) + amount
	change(state, f, giver, amount * float(sub(state, "attitude", "gift_per_gold", 0.4)), "gift")
	return true


static func has_pact(f, other_id: int) -> bool:
	return f != null and f.pacts.has(other_id)


## `other_id`'s city nearest the city state, within pact range (null if none).
static func pact_city(state, f, other_id: int):
	var city = home(state, f)
	if city == null:
		return null
	var best = null
	for c in state.cities:
		if c.owner_id != other_id:
			continue
		var d := Hex.distance(c.coord, city.coord)
		if d <= int(sub(state, "pact", "range", 14)) and (best == null or d < Hex.distance(best.coord, city.coord) or (d == Hex.distance(best.coord, city.coord) and c.id < best.id)):
			best = c
	return best


static func can_sign_pact(state, other_id: int, f) -> String:
	if f == null or not f.is_city_state or home(state, f) == null:
		return "Not a city state"
	if not has_mood_toward(state, other_id):
		return "They won't trade with them"
	if has_pact(f, other_id):
		return "You already trade with %s" % f.faction_name
	var need := float(sub(state, "pact", "min_attitude", 30.0))
	if attitude(state, f, other_id) < need - 0.0001:
		return "%s must be %s first (attitude %d, needs %d)" % [f.faction_name, standing(state, need).to_lower(), roundi(attitude(state, f, other_id)), roundi(need)]
	if pact_city(state, f, other_id) == null:
		return "Too far: one of your cities must be within %d tiles" % int(sub(state, "pact", "range", 14))
	return ""


static func sign_pact(state, other_id: int, f) -> bool:
	if can_sign_pact(state, other_id, f) != "":
		return false
	f.pacts[other_id] = state.round_number
	state.last_round_events.append({"kind": "pact_signed", "faction_id": f.id, "other_id": other_id})
	return true


## The pact ends (why: "ended", "attacked", "mood", "range" or "fallen").
static func end_pact(state, f, other_id: int, why: String) -> void:
	if not has_pact(f, other_id):
		return
	f.pacts.erase(other_id)
	state.last_round_events.append({"kind": "pact_ended", "faction_id": f.id, "other_id": other_id, "why": why})


## What `owner_id` gets from its trade pacts next turn: [{"faction", "gold", "food", "city"}].
static func pact_income(state, owner_id: int) -> Array:
	var out: Array = []
	for f in all(state):
		if not has_pact(f, owner_id):
			continue
		var city = pact_city(state, f, owner_id)
		if city == null or attitude(state, f, owner_id) < float(sub(state, "pact", "break_below", 10.0)):
			continue
		out.append({"faction": f, "gold": float(sub(state, "pact", "gold_to_you", 3.0)), "food": float(sub(state, "pact", "food_to_you", 2.0)), "city": city})
	return out


# --- The city states' turn ---

## Every city state acts, first in the end of the round: mood and pacts,
## a bounty on a side it hates, training, its engineer and its warden.
static func take_turn(state) -> void:
	if not enabled(state):
		return
	for f in all(state):
		var city = home(state, f)
		if city == null:
			_fallen(state, f)
			continue
		_moods(state, f)
		_pacts(state, f)
		_bounties(state, f)
		_train(state, f, city)
		_engineers(state, f, city)
		_defend(state, f, city)


## A city state with no city left: its pieces leave the map and its pacts end.
static func _fallen(state, f) -> void:
	for id in f.pacts.keys():
		end_pact(state, f, int(id), "fallen")
	for u in state.units.duplicate():
		if u.owner_id == f.id:
			state.remove_unit(u)
	for g in state.generals.duplicate():
		if g.owner_id == f.id:
			state.generals.erase(g)


static func _moods(state, f) -> void:
	var start := float(sub(state, "attitude", "start", 0.0))
	var drift := float(sub(state, "attitude", "drift", 1.0))
	var ids: Array = f.attitude.keys()
	ids.sort()
	for id in ids:
		var a := float(f.attitude[id])
		if absf(a - start) <= drift:
			f.attitude[id] = start
		else:
			change(state, f, int(id), -drift if a > start else drift, "drift")


static func _pacts(state, f) -> void:
	var ids: Array = f.pacts.keys()
	ids.sort()
	for id in ids:
		var other := int(id)
		var o = state.get_faction(other)
		if attitude(state, f, other) < float(sub(state, "pact", "break_below", 10.0)) - 0.0001:
			end_pact(state, f, other, "mood")
			continue
		var city = pact_city(state, f, other)
		if city == null or o == null:
			end_pact(state, f, other, "range")
			continue
		o.treasury["gold"] = float(o.treasury.get("gold", 0.0)) + float(sub(state, "pact", "gold_to_you", 3.0))
		city.food += float(sub(state, "pact", "food_to_you", 2.0))
		f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) + float(sub(state, "pact", "gold_to_them", 2.0))
		change(state, f, other, float(sub(state, "attitude", "pact_per_round", 1.0)), "pact")


## A city state that hates a side puts a share of its gold on that side's head,
## at most once every bounty.min_rounds_between rounds.
static func _bounties(state, f) -> void:
	var ids: Array = f.attitude.keys()
	ids.sort()
	for id in ids:
		var other := int(id)
		if not is_hostile(state, f, other):
			continue
		var last := int(f.bounty_rounds.get(other, -100000))
		if state.round_number - last < int(sub(state, "bounty", "min_rounds_between", 12)):
			continue
		var gold := float(f.treasury.get("gold", 0.0))
		if gold < float(sub(state, "bounty", "min_gold", 20.0)) - 0.0001:
			continue
		var amount := floorf(minf(gold * float(sub(state, "bounty", "share", 0.5)), float(sub(state, "bounty", "max", 100.0))))
		if Bounties.can_post(state, f.id, "faction", other, amount) != "":
			continue
		Bounties.post(state, f.id, "faction", other, amount)
		f.bounty_rounds[other] = state.round_number
		state.last_round_events.append({"kind": "city_state_bounty", "faction_id": f.id, "other_id": other, "amount": amount})


## How many combat units the city state wants: its reserve plus the warden's army.
static func garrison_target(state, city) -> int:
	var want: float = float(sub(state, "ai", "garrison_base", 2)) + float(sub(state, "ai", "garrison_per_population", 0.25)) * city.population
	return mini(int(sub(state, "ai", "garrison_max", 6)), floori(want + 0.0001))


static func garrison_count(state, f, city) -> int:
	var n: int = city.reserve.size()
	var army = warden_army(state, f)
	if army != null:
		n += army.troops.size()
	return n


static func _engineers_of(state, f) -> Array:
	return state.units.filter(func(u) -> bool: return u.owner_id == f.id and u.type_id == "engineer")


static func _train(state, f, city) -> void:
	if city.training != "":
		return
	var def := kind_def(state, f.cs_kind)
	var have := garrison_count(state, f, city)
	if have < garrison_target(state, city):
		var mix: Array = def.get("train", ["infantry"])
		var pick := str(mix[have % mix.size()])
		if state.can_train(city, pick) == "":
			state.start_training(city, pick)
			return
	if _engineers_of(state, f).size() < int(sub(state, "ai", "engineers", 1)) and not _plan(state, f, city, city.coord).is_empty():
		if state.can_train(city, "engineer") == "":
			state.start_training(city, "engineer")


## What the city state's engineer should build next and where:
## {"improvement", "coord"} or {} when nothing fits. The improvement cycles
## through its kind's builds list by how much the city has developed; sites
## are the free tiles within ai.build_range of the city, nearest `from` first.
static func _plan(state, f, city, from: Vector2i) -> Dictionary:
	return plan_build(state, city, kind_def(state, f.cs_kind).get("builds", []), from, int(sub(state, "ai", "build_range", 3)))


## The engineer plan shared with the rival AI (step 12): the improvement
## cycles through `builds` by how much the city has developed; sites are the
## free tiles within `reach` of the city, nearest `from` first.
static func plan_build(state, city, builds: Array, from: Vector2i, reach: int) -> Dictionary:
	if builds.is_empty():
		return {}
	var developed := 0
	for c in Hex.within(city.coord, int(state.border_max_radius()) + 1):
		var t = state.map.get_tile(c)
		if t != null and t.city_id == city.id and t.improvement != "" and c != city.coord:
			developed += 1
	var taken := {}
	for u in state.units:
		if u.job != "":
			taken[u.coord] = true
	for i in builds.size():
		var imp := str(builds[(developed + i) % builds.size()])
		if state._missing_cost(city, state.data.improvement(imp).get("cost", {})) != "":
			continue
		var best: Variant = null
		for c in Hex.within(city.coord, reach):
			if taken.has(c) or state.can_place_improvement(city, imp, c) != "" or not state.can_enter("engineer", c):
				continue
			var other = state.unit_at(c)
			if other != null and other.coord != from:
				continue
			if best == null or Hex.distance(c, from) < Hex.distance(best, from) or (Hex.distance(c, from) == Hex.distance(best, from) and Savages._less(c, best)):
				best = c
		if best != null:
			return {"improvement": imp, "coord": best}
	return {}


static func _engineers(state, f, city) -> void:
	var list: Array = _engineers_of(state, f)
	list.sort_custom(func(a, b) -> bool: return a.id < b.id)
	for u in list:
		if u.job != "":
			continue
		var plan := _plan(state, f, city, u.coord)
		if plan.is_empty():
			if Hex.distance(u.coord, city.coord) > 2:
				Savages._step_toward(state, u, city.coord, state.reachable(u))
			continue
		var at: Vector2i = plan["coord"]
		if u.coord != at:
			var reach: Dictionary = state.reachable(u)
			if reach.has(at):
				state.move_unit(u, at)
			else:
				Savages._step_toward(state, u, at, reach)
		if u.coord == at and state.can_build(u, str(plan["improvement"])) == "":
			state.start_building(u, str(plan["improvement"]))


## Is the piece on `c` one the city state fights? Savage bands, free
## mercenaries, and anything of a side it is hostile to.
static func _threat(state, f, c: Vector2i) -> bool:
	var u = state.unit_at(c)
	if u == null or u.owner_id == f.id:
		return false
	if state.is_savage(u.owner_id) or state.is_mercenary(u.owner_id):
		return u.type_id == "army"
	return is_hostile(state, f, u.owner_id) and u.type_id != "detachment"


## Threats within `reach` of the city, nearest it first.
static func threats(state, f, city, reach: int) -> Array:
	var out: Array = []
	for u in state.units:
		if Hex.distance(u.coord, city.coord) <= reach and _threat(state, f, u.coord):
			out.append(u.coord)
	out.sort_custom(func(a, b) -> bool:
		var da := Hex.distance(a, city.coord)
		var db := Hex.distance(b, city.coord)
		return da < db or (da == db and Savages._less(a, b)))
	return out


## The warden leads out the reserve against a threat near the city, fights it,
## and comes home (back into the reserve) once nothing is left.
static func _defend(state, f, city) -> void:
	var army = warden_army(state, f)
	var defend := int(sub(state, "defence", "defend_range", 4))
	var chase := int(sub(state, "defence", "chase_range", 6))
	if army == null:
		var g = warden(state, f)
		if g == null or g.city_id != city.id or city.reserve.size() < int(sub(state, "defence", "min_army", 2)):
			return
		if threats(state, f, city, defend).is_empty():
			return
		var ids: Array = state.default_army_troops(city, g)
		# Keep one unit home to hold the city when the warden can lead them all.
		if ids.size() >= city.reserve.size() and ids.size() > int(sub(state, "defence", "min_army", 2)):
			ids.pop_back()
		army = state.form_army(city, g.id, ids)
		if army == null:
			return
		state.last_round_events.append({"kind": "city_state_sortie", "faction_id": f.id, "unit_id": army.id})
	army.moves_left = state.unit_max_moves(army)
	var targets: Array = threats(state, f, city, chase)
	if not targets.is_empty():
		var pick: Vector2i = targets[0]
		var best := 1 << 30
		for c in targets:
			var d := Hex.distance(army.coord, c)
			if d < best or (d == best and Savages._less(c, pick)):
				best = d
				pick = c
		if state.can_attack(army, pick) == "":
			var report: Dictionary = state.attack(army, pick)
			if not report.is_empty():
				state.last_round_events.append({"kind": "city_state_attack", "faction_id": f.id, "report": report})
			return
		# Close in, but never further than chase range from the city.
		var reach: Dictionary = state.reachable(army)
		for c in reach.keys():
			if Hex.distance(c, city.coord) > chase:
				reach.erase(c)
		Savages._step_toward(state, army, pick, reach)
		return
	if state.can_disband_army(army) == "":
		state.disband_army(army)
		return
	Savages._step_toward(state, army, city.coord, state.reachable(army))
	if state.get_unit(army.id) != null and state.can_disband_army(army) == "":
		state.disband_army(army)
