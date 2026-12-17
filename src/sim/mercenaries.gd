## Mercenaries (design doc sections 4 and 12, build step 10): war camps that
## muster free companies, companies that hunt bounties, hiring them on a
## contract with gold upkeep, and rebel bands that turn mercenary. Numbers live
## in data/mercenaries.json. Pure functions on the game state, run from
## GameState's end-of-round resolution.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Unit = preload("res://src/sim/unit.gd")
const Camp = preload("res://src/sim/camp.gd")
const Savages = preload("res://src/sim/savages.gd")
const Bounties = preload("res://src/sim/bounties.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.mercenaries.get(key, default)


static func hire_value(key: String, state, default: Variant = null) -> Variant:
	return (value(state, "hire", {}) as Dictionary).get(key, default)


static func enabled(state) -> bool:
	return bool(value(state, "enabled", true)) and not state.data.mercenaries.is_empty()


static func company_def(state, kind: String) -> Dictionary:
	if kind == "rebels":
		var r: Dictionary = value(state, "rebels", {})
		var sav: Dictionary = state.data.savages.get("rebels", {})
		return {"name": "Rebel company", "captain": str(sav.get("chief", "Rebel leader")), "units": sav.get("units", ["infantry"]), "figure": str(r.get("figure", "unit_rogue"))}
	return (value(state, "companies", {}) as Dictionary).get(kind, {})


static func is_company(u) -> bool:
	return u != null and u.merc_kind != ""


## A company nobody has hired: it belongs to the Mercenaries.
static func is_free(state, u) -> bool:
	return is_company(u) and state.is_mercenary(u.owner_id)


## A company under contract to some faction.
static func is_hired(state, u) -> bool:
	return is_company(u) and not state.is_mercenary(u.owner_id)


## The map figure for a company (a sprite name in data/view.json
## tile_art.units), or "" for other units.
static func company_figure(state, u) -> String:
	if not is_company(u):
		return ""
	return str(company_def(state, u.merc_kind).get("figure", "unit_knight"))


## What a war camp on `c` musters ("Sellsword war camp"), or "" when none.
static func war_camp_at(state, c: Vector2i):
	var camp = state.camp_at(c)
	return camp if camp != null and camp.war_kind != "" else null


static func camp_kind_at(state, c: Vector2i) -> String:
	var kinds: Array = value(state, "camp_kinds", [])
	if kinds.is_empty():
		return ""
	return str(kinds[posmod(c.x * 5 + c.y * 11, kinds.size())])


static func war_camps(state) -> Array:
	return state.camps.filter(func(cp) -> bool: return cp.war_kind != "")


static func companies(state) -> Array:
	return state.units.filter(func(u) -> bool: return u.merc_kind != "")


static func free_companies(state) -> Array:
	return state.units.filter(func(u) -> bool: return is_free(state, u))


## A stable order for candidate sites that doesn't use the game's dice.
static func _site_hash(c: Vector2i) -> int:
	return ((c.x * 73856093) ^ (c.y * 19349663) ^ 0x5bd1e995) & 0x7fffffff


## War camps at setup: open land far from cities, lairs and each other.
static func place_war_camps(state) -> void:
	if not enabled(state):
		return
	var cfg: Dictionary = value(state, "war_camps", {})
	var want := int(cfg.get("count", 3))
	if want <= 0:
		return
	var min_city := int(cfg.get("min_city_distance", 9))
	var min_lair := int(cfg.get("min_lair_distance", 5))
	var spacing := int(cfg.get("min_spacing", 14))
	var lairs: Array = state.map.lair_coords()
	var sites: Array = []
	for c in state.map.tiles:
		var t = state.map.tiles[c]
		if t.savage_spawn or t.owner_id >= 0 or state.data.terrain_water(t.terrain) != "" or not state.is_walkable(c):
			continue
		if state.unit_at(c) != null or state.city_at(c) != null or state.camp_at(c) != null:
			continue
		sites.append(c)
	sites.sort_custom(func(a, b) -> bool: return _site_hash(a) < _site_hash(b))
	var placed: Array = []
	for pass_spacing in [spacing, maxi(4, int(spacing / 2.0))]:
		for c in sites:
			if placed.size() >= want:
				break
			if placed.has(c):
				continue
			var ok := true
			for city in state.cities:
				if Hex.distance(city.coord, c) < min_city:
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
	var f = state.mercenary_faction()
	for c in placed:
		var kind := camp_kind_at(state, c)
		var camp = Camp.new(state._next_camp_id, str(company_def(state, kind).get("camp", "War camp")), f.id, c, float(cfg.get("health", 200.0)))
		state._next_camp_id += 1
		camp.war_kind = kind
		camp.connected = true
		camp.ever_connected = true
		for t in cfg.get("guards", []):
			camp.garrison.append(state.make_troop(f.id, str(t)))
		state.camps.append(camp)


static func company_size(state) -> int:
	var grow := maxi(1, int(value(state, "grow_every", 24)))
	@warning_ignore("integer_division")
	var extra := maxi(0, state.round_number - 1) / grow
	return mini(int(value(state, "company_size", 3)) + extra, int(value(state, "company_size_max", 6)))


## The next company name from mercenaries.json names, then "Company N".
static func next_name(state) -> String:
	var names: Array = value(state, "names", [])
	var i: int = state.merc_names_used
	state.merc_names_used += 1
	if i < names.size():
		return str(names[i])
	return "Company %d" % (i + 1)


## A free company of `kind` on a free walkable tile next to `at`, led by a
## captain. null when there's no room.
static func spawn_company(state, kind: String, at: Vector2i, size: int, home: Vector2i) -> Variant:
	var def := company_def(state, kind)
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
	var f = state.mercenary_faction()
	var g = state._add_general(f.id, str(def.get("captain", "Mercenary captain")), null)
	while state.army_cap(g) < size and g.level < 20:
		g.level += 1  # a bigger company has a captain who can lead it
	var u = Unit.new(state._next_unit_id, "army", f.id, spot)
	state._next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	u.merc_kind = kind
	u.merc_name = next_name(state)
	u.merc_home = home
	for i in size:
		u.troops.append(state.make_troop(f.id, str(mix[i % mix.size()])))
	u.moves_left = 0.0
	state.units.append(u)
	return u


## War camps send out companies on their schedule.
static func muster(state) -> void:
	if not enabled(state) or state.round_number < int(value(state, "first_muster_round", 6)):
		return
	var every := maxi(1, int(value(state, "muster_every", 8)))
	var cap := int(value(state, "max_companies", 8))
	var per_camp := int(value(state, "companies_per_camp", 2))
	var out: Array = companies(state)
	var counts := {}
	for u in out:
		if is_free(state, u):
			counts[u.merc_home] = int(counts.get(u.merc_home, 0)) + 1
	var sorted: Array = war_camps(state)
	sorted.sort_custom(func(a, b) -> bool: return Savages._less(a.coord, b.coord))
	for camp in sorted:
		if out.size() >= cap:
			return
		if int(counts.get(camp.coord, 0)) >= per_camp or state.round_number - camp.last_spawn_round < every:
			continue
		var u = spawn_company(state, camp.war_kind, camp.coord, company_size(state), camp.coord)
		if u == null:
			continue
		camp.last_spawn_round = state.round_number
		out.append(u)
		counts[camp.coord] = int(counts.get(camp.coord, 0)) + 1
		state.last_round_events.append({"kind": "company_mustered", "unit_id": u.id, "coord": u.coord, "camp": camp.camp_name})


# --- Hiring ---

static func _tier_growth(state, u) -> float:
	var g := float(hire_value("tier_growth", state, 1.5))
	var total := 0.0
	for t in u.troops:
		total += pow(g, maxi(0, int(t.tier) - 1))
	return total


## Gold to hire the company: per unit (more for higher tiers), more for a
## seasoned captain.
static func hire_price(state, u) -> float:
	var g = state.army_general(u)
	var lvl: int = g.level if g != null else 1
	var per := float(hire_value("gold_per_unit", state, 20.0))
	return roundf(per * _tier_growth(state, u) * (1.0 + float(hire_value("level_share", state, 0.1)) * (lvl - 1)))


## Gold the company costs every round while hired.
static func upkeep(state, u) -> float:
	return roundf(float(hire_value("upkeep_per_unit", state, 1.0)) * _tier_growth(state, u) * 10.0) / 10.0


static func extend_price(state, u) -> float:
	return roundf(hire_price(state, u) * float(hire_value("extend_share", state, 0.5)))


## Is the company close enough to one of `owner_id`'s cities or armies to hire?
static func in_hire_range(state, owner_id: int, u) -> bool:
	var reach := int(hire_value("range", state, 3))
	for city in state.cities:
		if city.owner_id == owner_id and Hex.distance(city.coord, u.coord) <= reach:
			return true
	for a in state.units:
		if a.owner_id == owner_id and a.type_id == "army" and Hex.distance(a.coord, u.coord) <= reach:
			return true
	return false


static func can_hire(state, owner_id: int, u) -> String:
	if not is_company(u):
		return "Not a mercenary company"
	if not is_free(state, u):
		return "Already under contract"
	if state.is_savage(owner_id) or state.is_mercenary(owner_id):
		return "They won't take that contract"
	if not in_hire_range(state, owner_id, u):
		return "Too far: bring a city or army within %d tiles" % int(hire_value("range", state, 3))
	var price := hire_price(state, u)
	var f = state.get_faction(owner_id)
	if f == null or float(f.treasury.get("gold", 0.0)) < price - 0.0001:
		return "Not enough gold: %d needed" % roundi(price)
	return ""


## The company and its captain (with lieutenants) change sides.
static func _set_owner(state, u, owner_id: int) -> void:
	u.owner_id = owner_id
	for t in u.troops:
		t.owner_id = owner_id
	var g = state.army_general(u)
	if g != null:
		for m in state.general_chain(g):
			m.owner_id = owner_id


static func hire(state, owner_id: int, u) -> bool:
	if can_hire(state, owner_id, u) != "":
		return false
	var f = state.get_faction(owner_id)
	f.treasury["gold"] = float(f.treasury["gold"]) - hire_price(state, u)
	_set_owner(state, u, owner_id)
	u.contract_rounds = int(hire_value("contract_rounds", state, 12))
	u.marching = false
	state.last_round_events.append({"kind": "company_hired", "unit_id": u.id, "owner_id": owner_id})
	return true


static func can_extend(state, u) -> String:
	if not is_hired(state, u):
		return "Not under contract"
	var f = state.get_faction(u.owner_id)
	var price := extend_price(state, u)
	if f == null or float(f.treasury.get("gold", 0.0)) < price - 0.0001:
		return "Not enough gold: %d needed" % roundi(price)
	return ""


static func extend(state, u) -> bool:
	if can_extend(state, u) != "":
		return false
	var f = state.get_faction(u.owner_id)
	f.treasury["gold"] = float(f.treasury["gold"]) - extend_price(state, u)
	u.contract_rounds += int(hire_value("extend_rounds", state, 12))
	return true


## The company leaves its employer and goes back to hunting (why: "dismissed",
## "unpaid" or "contract_over").
static func release(state, u, why: String) -> void:
	var was: int = u.owner_id
	_set_owner(state, u, state.mercenary_faction().id)
	u.contract_rounds = 0
	u.marching = false
	u.laying_road = false
	if state.city_at(u.coord) != null or state.camp_at(u.coord) != null:
		var spot: Variant = null
		for radius in range(1, 4):
			for c in Hex.ring(u.coord, radius):
				if state.map.get_tile(c) != null and state.is_walkable(c) and state.unit_at(c) == null and state.city_at(c) == null and state.camp_at(c) == null:
					spot = c
					break
			if spot != null:
				break
		if spot != null:
			u.coord = spot
	state.last_round_events.append({"kind": "company_left", "unit_id": u.id, "owner_id": was, "why": why, "name": u.merc_name})


## End of round, after the cities' economy: every hired company counts down
## its contract and takes its pay; unpaid or done, it leaves.
static func pay_upkeep(state) -> void:
	var list: Array = companies(state).filter(func(u) -> bool: return is_hired(state, u))
	list.sort_custom(func(a, b) -> bool: return a.id < b.id)
	for u in list:
		var f = state.get_faction(u.owner_id)
		var cost := upkeep(state, u)
		if f == null or float(f.treasury.get("gold", 0.0)) < cost - 0.0001:
			release(state, u, "unpaid")
			continue
		f.treasury["gold"] = float(f.treasury["gold"]) - cost
		u.contract_rounds -= 1
		if u.contract_rounds <= 0:
			release(state, u, "contract_over")
		elif u.contract_rounds == 1:
			state.last_round_events.append({"kind": "contract_ending", "unit_id": u.id, "owner_id": u.owner_id})


# --- Rebels ---

## A rebel band that lasted out its savage rounds becomes a free company,
## keeping its units, tiers and leader. Returns false when mercenaries are off.
static func turn_rebels(state, u) -> bool:
	if not enabled(state):
		return false
	var home: Vector2i = u.coord
	var best := 1 << 30
	for camp in war_camps(state):
		var d := Hex.distance(camp.coord, u.coord)
		if d < best:
			best = d
			home = camp.coord
	_set_owner(state, u, state.mercenary_faction().id)
	u.band_kind = ""
	u.band_rounds = 0
	u.merc_kind = "rebels"
	u.merc_name = str((value(state, "rebels", {}) as Dictionary).get("name_prefix", "Free ")) + next_name(state)
	u.merc_home = home
	state.last_round_events.append({"kind": "rebels_mercenary", "unit_id": u.id, "coord": u.coord, "name": u.merc_name})
	return true


# --- Free companies' turn ---

## Every free company acts: buy a recruit at its camp, then go for the richest
## bounty in reach, else wait near its camp.
static func take_turn(state) -> void:
	if not enabled(state):
		return
	var list: Array = free_companies(state)
	if list.is_empty():
		return
	list.sort_custom(func(a, b) -> bool: return a.id < b.id)
	var hunter: int = state.mercenary_faction().id
	var spots: Array = Bounties.hunt_spots(state, hunter)
	var hunt := int(value(state, "hunt_range", 14))
	var wander := int(value(state, "wander_range", 2))
	for u in list:
		if not state.units.has(u) or not is_free(state, u):
			continue
		_recruit(state, u)
		u.moves_left = state.unit_max_moves(u)
		# The best place to collect, by pot over distance.
		var goal: Variant = null
		var goal_raid := false
		var best := 0.0
		for s in spots:
			var c: Vector2i = s["coord"]
			var d := Hex.distance(u.coord, c)
			if d > hunt:
				continue
			if not bool(s["raid"]) and not state.is_enemy_target(u.owner_id, c):
				continue
			var score := float(s["pot"]) / (1.0 + d)
			if score > best + 0.0001 or (absf(score - best) <= 0.0001 and goal != null and Savages._less(c, goal)):
				best = score
				goal = c
				goal_raid = bool(s["raid"])
		if goal == null:
			_wait_home(state, u, wander)
			continue
		if goal_raid and goal == u.coord:
			var t = state.map.get_tile(u.coord)
			t.ravaged_seasons = int(state.data.savages.get("ravage_seasons", 2))
			u.moves_left = 0.0
			state.last_round_events.append({"kind": "ravaged", "coord": u.coord, "unit_id": u.id, "owner_id": t.owner_id, "by": "mercenaries"})
			Bounties.on_ravage(state, u.owner_id, t.owner_id)
			spots = Bounties.hunt_spots(state, hunter)
			continue
		if not goal_raid and state.can_attack(u, goal) == "":
			var report: Dictionary = state.attack(u, goal)
			if not report.is_empty():
				state.last_round_events.append({"kind": "mercenary_attack", "report": report})
			spots = Bounties.hunt_spots(state, hunter)
			continue
		Savages._step_toward(state, u, goal, state.reachable(u))


static func _wait_home(state, u, wander: int) -> void:
	if Hex.distance(u.coord, u.merc_home) > wander:
		Savages._step_toward(state, u, u.merc_home, state.reachable(u))


## A company at (or next to) its standing war camp buys a unit with the
## Mercenaries' bounty gold while it has room.
static func _recruit(state, u) -> void:
	var camp = war_camp_at(state, u.merc_home)
	if camp == null or Hex.distance(u.coord, camp.coord) > 1:
		return
	var f = state.get_faction(u.owner_id)
	var cost := float(value(state, "recruit_cost", 40.0))
	var room: int = mini(state.army_room(u), int(value(state, "company_size_max", 6)) - u.troops.size())
	var mix: Array = company_def(state, u.merc_kind).get("units", [])
	if f == null or mix.is_empty() or room <= 0 or float(f.treasury.get("gold", 0.0)) < cost - 0.0001:
		return
	f.treasury["gold"] = float(f.treasury["gold"]) - cost
	u.troops.append(state.make_troop(u.owner_id, str(mix[u.troops.size() % mix.size()])))
	state.last_round_events.append({"kind": "company_recruited", "unit_id": u.id})
