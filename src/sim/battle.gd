## Auto-resolved battles (design doc section 10, build step 7). Pure static
## functions over GameState: the player never controls the fight, they pick
## the target, read the battle preview and decide whether to attack.
## Numbers live in data/battle.json (see its _notes).
##
## A battle is two sides. Each side is a list of fighters: a Troop plus the
## multipliers it fights with (morale, stamina, general, season, fortification).
## `simulate` plays the fight on copies of the units' health, so the preview can
## run it many times; `GameState.attack` applies one real run.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.battle.get(key, default)


## Season multiplier for "attacker" or "defender" in the current season.
static func season_mult(state, role: String) -> float:
	var by_season: Dictionary = value(state, "season", {}).get(role, {})
	return float(by_season.get(state.season(), 1.0))


static func _fighter(troop, morale: float, stamina: float, season: float, fort: String, general: float, stance: float = 1.0) -> Dictionary:
	return {"troop": troop, "morale": morale, "stamina": stamina, "season": season, "fort": fort, "general": general, "stance": stance}


## An army's fighters. Each unit's general multiplier comes from the army's
## chain of general and lieutenants (GameState.general_mult, build step 8).
static func _army_fighters(state, u, role: String, kind: String) -> Array:
	var out: Array = []
	var mult := season_mult(state, role)
	var stamina := float(value(state, "army_stamina", 1.0))
	for t in u.troops:
		out.append(_fighter(t, u.morale, stamina, mult, "", state.general_mult(u, t.type_id, role, kind), state.stance_mult(u.owner_id, t.type_id, role)))
	return out


## What an army attacking tile `target` would face, or {} when there is
## nothing of another faction's there. Keys: kind ("army", "detachment",
## "city", "camp" or "piece"), attacker / defender sides, and the things
## involved (unit, city, camp).
static func engagement(state, attacker, target: Vector2i) -> Dictionary:
	var unit = state.unit_at(target)
	var city = state.city_at(target)
	var camp = state.camp_at(target)
	if unit != null and unit.owner_id == attacker.owner_id:
		return {}
	if city != null and city.owner_id == attacker.owner_id:
		city = null
	if camp != null and camp.owner_id == attacker.owner_id:
		camp = null
	if unit == null and city == null and camp == null:
		return {}
	var kind := "piece"
	if city != null:
		kind = "city"
	elif camp != null:
		kind = "camp"
	elif unit.type_id == "army":
		kind = "army"
	elif unit.type_id == "detachment":
		kind = "detachment"
	elif unit.type_id == "fleet":
		kind = "fleet"
	var defender_owner: int = (city.owner_id if city != null else (camp.owner_id if camp != null else unit.owner_id))
	var def_fighters: Array = []
	var dseason := season_mult(state, "defender")
	if unit != null and unit.owner_id == defender_owner and (unit.type_id == "army" or unit.type_id == "detachment" or unit.type_id == "fleet"):
		var fort := "city" if city != null else ("camp" if camp != null else "")
		for t in unit.troops:
			def_fighters.append(_fighter(t, unit.morale, float(value(state, "army_stamina", 1.0)), dseason, fort,
				state.general_mult(unit, t.type_id, "defender", kind) if unit.type_id == "army" else 1.0, state.stance_mult(unit.owner_id, t.type_id, "defender")))
	if city != null:
		for t in city.reserve:
			def_fighters.append(_fighter(t, city.morale, city.stamina / 100.0, dseason, "city", 1.0, state.stance_mult(city.owner_id, t.type_id, "defender")))
	if camp != null:
		for t in camp.garrison:
			def_fighters.append(_fighter(t, float(value(state, "garrison_morale", 100.0)), 1.0, dseason, "camp", 1.0, state.stance_mult(camp.owner_id, t.type_id, "defender")))
	return {
		"kind": kind,
		"target": target,
		"attacker_unit": attacker,
		"unit": unit if unit != null and unit.owner_id == defender_owner else null,
		"city": city,
		"camp": camp,
		"defender_owner": defender_owner,
		"attacker": {"owner_id": attacker.owner_id, "fighters": _army_fighters(state, attacker, "attacker", kind)},
		"defender": {"owner_id": defender_owner, "fighters": def_fighters},
	}


## Fortification multiplier for a defender fighting behind `fort` ("city",
## "camp" or ""), given the camp's current wall health share.
static func fort_mult(state, fort: String, wall_share: float) -> float:
	var f: Dictionary = value(state, "fortification", {})
	match fort:
		"city":
			return float(f.get("city", 1.0))
		"camp":
			return 1.0 + float(f.get("camp_bonus", 0.0)) * clampf(wall_share, 0.0, 1.0)
	return 1.0


## Type multiplier of `attacker_type` striking a unit of `target_type`
## ("" = a camp's walls).
static func type_mult(state, attacker_type: String, target_type: String) -> float:
	var u: Dictionary = state.data.unit_type(attacker_type)
	if target_type == "":
		return float(u.get("vs_structures", 1.0))
	var m := float(u.get("vs_units", 1.0))
	if str(u.get("counters", "")) == target_type:
		m *= state.data.combat_value("counter_multiplier", 2.0)
	return m


## One hit before luck: the doc's Base x Type x Morale/100 x Stamina x
## Commander x Season (x fortification for defenders).
static func hit_before_luck(state, f: Dictionary, target_type: String, wall_share: float) -> float:
	var t = f["troop"]
	return state.troop_damage(t.type_id, t.tier, t.rank) * type_mult(state, t.type_id, target_type) \
		* float(f["morale"]) / 100.0 * float(f["stamina"]) * float(f["general"]) * float(f["season"]) \
		* float(f.get("stance", 1.0)) * fort_mult(state, str(f["fort"]), wall_share)


## Which living enemy a fighter strikes: the type it counters if one is
## alive, otherwise the weakest (ties: the first in the list). -1 if none.
static func pick_target(state, f: Dictionary, enemies: Array, health: Array) -> int:
	var counters := str(state.data.unit_type(f["troop"].type_id).get("counters", ""))
	var best := -1
	var best_counter := false
	for i in enemies.size():
		if float(health[i]) <= 0.0:
			continue
		var is_counter: bool = counters != "" and enemies[i]["troop"].type_id == counters
		if best < 0 or (is_counter and not best_counter) or (is_counter == best_counter and float(health[i]) < float(health[best])):
			best = i
			best_counter = is_counter
	return best


static func _total(health: Array) -> float:
	var s := 0.0
	for h in health:
		s += maxf(0.0, float(h))
	return s


## Play the battle once with `rng`, without changing any unit. Returns
## winner ("attacker" / "defender"), exchanges fought, the health each
## fighter ends on (attacker_health / defender_health, in fighter order),
## damage dealt by each side, the camp's walls at the end (walls, or -1),
## and each side's health share at the end.
static func simulate(state, eng: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var att: Array = eng["attacker"]["fighters"]
	var dfn: Array = eng["defender"]["fighters"]
	var ah: Array = []
	var dh: Array = []
	for f in att:
		ah.append(float(f["troop"].health))
	for f in dfn:
		dh.append(float(f["troop"].health))
	var camp = eng.get("camp")
	var walls: float = camp.health if camp != null else -1.0
	var wall_max: float = camp.max_health if camp != null else 1.0
	var a_start := _total(ah)
	var d_start := _total(dh)
	var out := {"winner": "attacker", "exchanges": 0, "attacker_dealt": 0.0, "defender_dealt": 0.0, "wall_damage": 0.0}
	if d_start <= 0.0:
		out["attacker_health"] = ah
		out["defender_health"] = dh
		out["walls"] = walls
		out["attacker_share"] = 1.0
		out["defender_share"] = 0.0
		return out
	var spread := float(value(state, "rng_spread", 0.15))
	var brk := float(value(state, "break_share", 0.4))
	var a_share := 1.0
	var d_share := 1.0
	var winner := ""
	for e in int(value(state, "exchanges", 8)):
		out["exchanges"] = e + 1
		var to_d: Array = []
		var to_a: Array = []
		to_d.resize(dh.size())
		to_d.fill(0.0)
		to_a.resize(ah.size())
		to_a.fill(0.0)
		var to_walls := 0.0
		var share := walls / wall_max if walls >= 0.0 else 1.0
		for i in att.size():
			if float(ah[i]) <= 0.0:
				continue
			var f: Dictionary = att[i]
			var luck := 1.0 + spread * (rng.randf() * 2.0 - 1.0)
			if walls > 0.0 and float(state.data.unit_type(f["troop"].type_id).get("vs_structures", 1.0)) > 1.0:
				to_walls += hit_before_luck(state, f, "", share) * luck
				continue
			var j := pick_target(state, f, dfn, dh)
			if j >= 0:
				to_d[j] += hit_before_luck(state, f, dfn[j]["troop"].type_id, share) * luck
		for i in dfn.size():
			if float(dh[i]) <= 0.0:
				continue
			var f: Dictionary = dfn[i]
			var luck := 1.0 + spread * (rng.randf() * 2.0 - 1.0)
			var j := pick_target(state, f, att, ah)
			if j >= 0:
				to_a[j] += hit_before_luck(state, f, att[j]["troop"].type_id, share) * luck
		for j in dh.size():
			out["attacker_dealt"] += minf(float(to_d[j]), maxf(0.0, float(dh[j])))
			dh[j] = maxf(0.0, float(dh[j]) - float(to_d[j]))
		for j in ah.size():
			out["defender_dealt"] += minf(float(to_a[j]), maxf(0.0, float(ah[j])))
			ah[j] = maxf(0.0, float(ah[j]) - float(to_a[j]))
		if walls > 0.0 and to_walls > 0.0:
			out["wall_damage"] += minf(to_walls, walls)
			walls = maxf(0.0, walls - to_walls)
		a_share = _total(ah) / a_start
		d_share = _total(dh) / d_start
		var a_broke := a_share < brk
		var d_broke := d_share < brk
		if a_broke and d_broke:
			winner = "attacker" if a_share > d_share else "defender"
		elif a_broke:
			winner = "defender"
		elif d_broke:
			winner = "attacker"
		if winner != "":
			break
	if winner == "":
		winner = "attacker" if a_share > d_share else "defender"
	out["winner"] = winner
	out["attacker_health"] = ah
	out["defender_health"] = dh
	out["walls"] = walls
	out["attacker_share"] = a_share
	out["defender_share"] = d_share
	return out


static func _deaths(health: Array) -> int:
	var n := 0
	for h in health:
		if float(h) <= 0.0:
			n += 1
	return n


## The battle preview (doc section 10): run the fight preview_samples times
## with its own seeded luck (the game's dice are not touched) and report the
## odds, the damage range each side deals (10th-90th percentile) and the
## average losses. "lines" are the hit math for each kind of unit on each side.
static func preview(state, eng: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([state.round_number, eng["attacker_unit"].id, eng["target"]])
	var n := maxi(1, int(value(state, "preview_samples", 200)))
	var wins := 0
	var dealt: Array[float] = []
	var taken: Array[float] = []
	var a_dead := 0.0
	var d_dead := 0.0
	var walls := 0.0
	for _i in n:
		var r := simulate(state, eng, rng)
		if r["winner"] == "attacker":
			wins += 1
		dealt.append(float(r["attacker_dealt"]))
		taken.append(float(r["defender_dealt"]))
		a_dead += _deaths(r["attacker_health"])
		d_dead += _deaths(r["defender_health"])
		walls += float(r["wall_damage"])
	dealt.sort()
	taken.sort()
	var lo := int(floor((n - 1) * 0.1))
	var hi := int(ceil((n - 1) * 0.9))
	return {
		"win_chance": float(wins) / float(n),
		"dealt_low": dealt[lo], "dealt_high": dealt[hi],
		"taken_low": taken[lo], "taken_high": taken[hi],
		"attacker_losses": a_dead / float(n),
		"defender_losses": d_dead / float(n),
		"wall_damage": walls / float(n),
		"attacker_count": eng["attacker"]["fighters"].size(),
		"defender_count": eng["defender"]["fighters"].size(),
		"lines": {"attacker": hit_lines(state, eng, "attacker"), "defender": hit_lines(state, eng, "defender")},
	}


## One line of hit math for each kind of unit (type and tier) on `role`'s side,
## against its likely target: "Infantry t1 vs Cavalry: 10 x2 type x1.00 morale ...".
static func hit_lines(state, eng: Dictionary, role: String) -> PackedStringArray:
	var mine: Array = eng[role]["fighters"]
	var theirs: Array = eng["defender" if role == "attacker" else "attacker"]["fighters"]
	var camp = eng.get("camp")
	var share: float = (camp.health / camp.max_health) if camp != null else 1.0
	var seen := {}
	var out: PackedStringArray = []
	var hp: Array = []
	for f in theirs:
		hp.append(float(f["troop"].health))
	for f in mine:
		var t = f["troop"]
		var key := "%s%d" % [t.type_id, t.tier]
		if seen.has(key):
			continue
		seen[key] = true
		var vs := ""
		var vs_name := ""
		if role == "attacker" and camp != null and camp.health > 0.0 and float(state.data.unit_type(t.type_id).get("vs_structures", 1.0)) > 1.0:
			vs_name = "the walls"
		else:
			var j := pick_target(state, f, theirs, hp)
			if j < 0:
				continue
			vs = theirs[j]["troop"].type_id
			vs_name = state.data.unit_name(vs)
		var parts: PackedStringArray = ["%s" % _num(state.troop_damage(t.type_id, t.tier, t.rank))]
		parts.append("x%s type" % _num(type_mult(state, t.type_id, vs)))
		parts.append("x%s morale" % _num(float(f["morale"]) / 100.0))
		parts.append("x%s stamina" % _num(float(f["stamina"])))
		parts.append("x%s general" % _num(float(f["general"])))
		parts.append("x%s season" % _num(float(f["season"])))
		if str(f["fort"]) != "":
			parts.append("x%s %s" % [_num(fort_mult(state, str(f["fort"]), share)), "walls" if f["fort"] == "city" else "camp walls"])
		var hit := hit_before_luck(state, f, vs, share)
		out.append("%s t%d vs %s: %s = %s a hit (±%d%%)" % [state.data.unit_name(t.type_id), t.tier, vs_name,
			" ".join(parts), _num(hit), roundi(float(value(state, "rng_spread", 0.15)) * 100.0)])
	return out


static func _num(x: float) -> String:
	if is_equal_approx(x, roundf(x)):
		return str(int(roundf(x)))
	return "%.2f" % x
