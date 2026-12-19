## The tech tree (build step 13; data/techs.json, rules in its _notes).
## Pure static functions over GameState: research made by cities and academies,
## which techs are open, picking one, finishing it and applying its effects to
## the faction (unit tiers, combat multipliers, tech_mods). GameState reads the
## results through `has`, `mod` and `unit_tier`.
##
## Research per turn = sum over a side's cities of
##   (capital bonus + per_city + academies' research) x pace x morale/100
## x (1 + the side's research mods). Academies merged into a university count
## x the merge output, plus the merge rule's extra.
extends RefCounted

const Economy = preload("res://src/sim/economy.gd")


static func doc(state) -> Dictionary:
	return state.data.techs


static func all_techs(state) -> Dictionary:
	return doc(state).get("techs", {})


static func info(state, tech_id: String) -> Dictionary:
	return all_techs(state).get(tech_id, {})


static func tech_name(state, tech_id: String) -> String:
	return str(info(state, tech_id).get("name", tech_id.capitalize()))


## Line ids in screen order (military, trade, production).
static func line_ids(state) -> Array:
	return doc(state).get("lines", {}).keys()


static func line_name(state, line_id: String) -> String:
	return str(doc(state).get("lines", {}).get(line_id, {}).get("name", line_id.capitalize()))


static func max_tier(state, line_id: String = "") -> int:
	var top := 1
	for id in all_techs(state):
		var t: Dictionary = all_techs(state)[id]
		if line_id == "" or str(t.get("line", "")) == line_id:
			top = maxi(top, int(t.get("tier", 1)))
	return top


## The techs of one line and tier, in techs.json order.
static func techs_at(state, line_id: String, tier: int) -> Array:
	var out: Array = []
	for id in all_techs(state):
		var t: Dictionary = all_techs(state)[id]
		if str(t.get("line", "")) == line_id and int(t.get("tier", 1)) == tier:
			out.append(str(id))
	return out


static func cost(state, tech_id: String) -> float:
	var t := info(state, tech_id)
	if t.has("cost"):
		return float(t["cost"])
	var c: Dictionary = doc(state).get("cost", {})
	return float(c.get("base", 20.0)) * pow(float(c.get("growth", 1.6)), maxi(0, int(t.get("tier", 1)) - 1))


static func has(faction, tech_id: String) -> bool:
	return faction != null and faction.techs.has(tech_id)


## "" when `faction` may research `tech_id` now, otherwise why not.
static func why_locked(state, faction, tech_id: String) -> String:
	var t := info(state, tech_id)
	if t.is_empty():
		return "No such tech"
	if has(faction, tech_id):
		return "Already known"
	var tier := int(t.get("tier", 1))
	if tier > 1:
		var below := false
		for other in techs_at(state, str(t.get("line", "")), tier - 1):
			if has(faction, other):
				below = true
				break
		if not below:
			return "Needs a tier %d %s tech first" % [tier - 1, line_name(state, str(t.get("line", ""))).to_lower()]
	for req in t.get("requires", []):
		if not has(faction, str(req)):
			return "Needs %s first" % tech_name(state, str(req))
	return ""


static func is_open(state, faction, tech_id: String) -> bool:
	return why_locked(state, faction, tech_id) == ""


## Every tech the faction could pick now, in techs.json order.
static func open_techs(state, faction) -> Array:
	var out: Array = []
	for id in all_techs(state):
		if is_open(state, faction, str(id)):
			out.append(str(id))
	return out


static func set_research(state, faction, tech_id: String) -> bool:
	if faction == null or not is_open(state, faction, tech_id):
		return false
	faction.researching = tech_id
	return true


## Research one city makes this turn (before the faction's research mods):
## {capital, per_city, academies, multiplier, rate}.
static func city_research(state, city) -> Dictionary:
	var r: Dictionary = doc(state).get("research", {})
	var capital := float(r.get("capital", 0.0)) if is_capital(state, city) else 0.0
	var per_city := float(r.get("per_city", 0.0))
	var fx: Dictionary = Economy.improvement_effects(state.data, state.map, city, null, state.tech_mods(city.owner_id))
	var academies := float(fx["yields"].get("research", 0.0))
	var mult := float(state.data.pace(city.pace).get("output", 1.0)) * Economy.morale_multiplier(state.data, city.morale)
	return {"capital": capital, "per_city": per_city, "academies": academies, "multiplier": mult,
		"rate": maxf(0.0, (capital + per_city + academies) * mult)}


## A side's first city still standing is its capital.
static func is_capital(state, city) -> bool:
	for c in state.cities:
		if c.owner_id == city.owner_id:
			return c == city
	return false


## Research the side makes this turn: {total, cities: [{city, rate}], bonus}.
static func research_rate(state, owner_id: int) -> Dictionary:
	var sum := 0.0
	var rows: Array = []
	for city in state.cities:
		if city.owner_id != owner_id:
			continue
		var r := float(city_research(state, city)["rate"])
		sum += r
		rows.append({"city": city, "rate": r})
	var bonus := float(state.tech_mod(owner_id, "research"))
	return {"total": sum * (1.0 + bonus), "cities": rows, "bonus": bonus}


## Turns until the current tech is done at this turn's rate (-1: never / none).
static func turns_left(state, faction) -> int:
	if faction == null or faction.researching == "":
		return -1
	var rate: float = float(research_rate(state, faction.id)["total"])
	var need: float = cost(state, faction.researching) - faction.research_progress
	if need <= 0.0:
		return 1
	if rate <= 0.0001:
		return -1
	return maxi(1, ceili(need / rate - 0.0001))


## End of round: every side with cities puts its research in; AI sides pick
## when they have nothing to research. Finished techs are applied and reported.
static func end_round(state) -> void:
	for f in state.factions:
		if f.is_savage or f.is_mercenary:
			continue
		var rate := float(research_rate(state, f.id)["total"])
		if rate <= 0.0 and f.researching == "":
			continue
		if f.researching == "" and not f.is_player:
			ai_pick(state, f)
		f.research_progress += rate
		var finished := false
		while f.researching != "" and f.research_progress >= cost(state, f.researching) - 0.0001:
			var done: String = f.researching
			f.research_progress -= cost(state, done)
			learn(state, f, done)
			state.last_round_events.append({"kind": "tech_done", "owner_id": f.id, "tech_id": done})
			f.researching = ""
			finished = true
			if not f.is_player:
				ai_pick(state, f)
		if f.researching == "":
			f.research_progress = minf(f.research_progress, float(doc(state).get("research", {}).get("bank_cap", 200.0)))
			if f.is_player and finished and not open_techs(state, f).is_empty():
				state.last_round_events.append({"kind": "research_idle", "owner_id": f.id})


## Know a tech and apply its effects (no cost; end_round pays for it).
static func learn(state, faction, tech_id: String) -> void:
	if has(faction, tech_id):
		return
	faction.techs.append(tech_id)
	for e in info(state, tech_id).get("effects", []):
		match str(e.get("kind", "")):
			"unit_tier":
				for u in e.get("units", []):
					faction.unit_tiers[str(u)] = maxi(int(faction.unit_tiers.get(str(u), 1)), int(e.get("tier", 1)))
			"combat":
				var k := str(e.get("key", ""))
				faction.combat_mods[k] = float(faction.combat_mods.get(k, 1.0)) * float(e.get("mult", 1.0))
			"mod":
				var k := str(e.get("key", ""))
				faction.tech_mods[k] = float(faction.tech_mods.get(k, 0.0)) + float(e.get("add", 0.0))


## AI sides (rivals, city states): the cheapest open tech, looking at the lines
## in ai_order; ties go to the line order, then techs.json order.
static func ai_pick(state, faction) -> String:
	var order: Array = doc(state).get("ai_order", line_ids(state))
	var best := ""
	var best_cost := INF
	var best_rank := 0
	for id in open_techs(state, faction):
		var rank := order.find(str(info(state, id).get("line", "")))
		if rank < 0:
			rank = order.size()
		var c := cost(state, id)
		if best == "" or c < best_cost - 0.0001 or (absf(c - best_cost) < 0.0001 and rank < best_rank):
			best = id
			best_cost = c
			best_rank = rank
	faction.researching = best
	return best


## The tech that unlocks a unit type or improvement ("" for none).
static func unit_requires(state, type_id: String) -> String:
	return str(state.data.unit_type(type_id).get("requires_tech", ""))


static func improvement_requires(state, imp_id: String) -> String:
	return str(state.data.improvement(imp_id).get("requires_tech", ""))


## Units and improvements a tech unlocks, for the research screen.
static func unlocks(state, tech_id: String) -> Dictionary:
	var units: Array = []
	for id in state.data.units:
		if unit_requires(state, str(id)) == tech_id:
			units.append(str(id))
	var imps: Array = []
	for id in state.data.improvements:
		if improvement_requires(state, str(id)) == tech_id:
			imps.append(str(id))
	return {"units": units, "improvements": imps}
