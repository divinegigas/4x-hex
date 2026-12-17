## The bounty purse (design doc section 12, build step 10): gold put on a
## faction, a general or a city, paid out per kill, per city taken and per
## improved tile ravaged, never for damage alone. Numbers live in
## data/bounties.json. Bounties are plain dictionaries in GameState.bounties:
##   {"id", "kind" ("faction" | "general" | "city"), "target_id", "pot",
##    "funders": {faction id: gold put in}, "posted_round"}
## Pure functions on the game state; GameState calls the on_* hooks from its
## battle code and tidy() at the end of every round.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")

const KINDS := ["faction", "general", "city"]


static func value(state, key: String, default: Variant = null) -> Variant:
	return state.data.bounties.get(key, default)


## The open bounty on a target, or {}.
static func find(state, kind: String, target_id: int) -> Dictionary:
	for b in state.bounties:
		if str(b["kind"]) == kind and int(b["target_id"]) == target_id:
			return b
	return {}


static func get_bounty(state, id: int) -> Dictionary:
	for b in state.bounties:
		if int(b["id"]) == id:
			return b
	return {}


## Who the target belongs to now (-1 when it is gone).
static func target_owner(state, kind: String, target_id: int) -> int:
	match kind:
		"faction":
			return target_id if state.get_faction(target_id) != null else -1
		"general":
			var g = state.get_general(target_id)
			return g.owner_id if g != null else -1
		"city":
			var city = state.get_city(target_id)
			return city.owner_id if city != null else -1
	return -1


## "the Savages", "Aldric Vane", "Ashford"; "" when the target is gone.
static func target_name(state, kind: String, target_id: int) -> String:
	match kind:
		"faction":
			var f = state.get_faction(target_id)
			return f.faction_name if f != null else ""
		"general":
			var g = state.get_general(target_id)
			if g == null:
				return ""
			var army = state.get_unit(g.army_id)
			if army != null and army.merc_name != "":
				return "%s of the %s" % [g.general_name, army.merc_name]
			return g.general_name
		"city":
			var city = state.get_city(target_id)
			return city.city_name if city != null else ""
	return ""


static func bounty_name(state, b: Dictionary) -> String:
	return target_name(state, str(b["kind"]), int(b["target_id"]))


## Why `funder` can't add `amount` gold to a bounty on the target ("" if it can).
static func can_post(state, funder: int, kind: String, target_id: int, amount: float) -> String:
	if not KINDS.has(kind):
		return "Not something a bounty can be put on"
	var f = state.get_faction(funder)
	if f == null:
		return "No such faction"
	var owner := target_owner(state, kind, target_id)
	if owner < 0:
		return "That target is gone"
	if owner == funder:
		return "You can't put a bounty on your own"
	if amount <= 0.0:
		return "Put in some gold"
	if find(state, kind, target_id).is_empty() and amount < float(value(state, "min_post", 20.0)) - 0.0001:
		return "A new bounty needs at least %d gold" % roundi(float(value(state, "min_post", 20.0)))
	if float(f.treasury.get("gold", 0.0)) < amount - 0.0001:
		return "Not enough gold: %d needed" % roundi(amount)
	return ""


## Put `amount` gold on the target: opens a bounty, or adds to the pot.
## Returns the bounty, or {} when it can't.
static func post(state, funder: int, kind: String, target_id: int, amount: float) -> Dictionary:
	if can_post(state, funder, kind, target_id, amount) != "":
		return {}
	var f = state.get_faction(funder)
	f.treasury["gold"] = float(f.treasury["gold"]) - amount
	var b := find(state, kind, target_id)
	if b.is_empty():
		b = {"id": state._next_bounty_id, "kind": kind, "target_id": target_id, "pot": 0.0, "funders": {}, "posted_round": state.round_number}
		state._next_bounty_id += 1
		state.bounties.append(b)
	b["pot"] = float(b["pot"]) + amount
	var funders: Dictionary = b["funders"]
	funders[funder] = float(funders.get(funder, 0.0)) + amount
	return b


## Gold this faction has in open bounties.
static func funded_by(state, funder: int) -> float:
	var total := 0.0
	for b in state.bounties:
		total += float((b["funders"] as Dictionary).get(funder, 0.0))
	return total


## Can `claimer` collect on `b`? Not its funders, not the target's own side,
## not savages.
static func can_claim(state, b: Dictionary, claimer: int) -> bool:
	if claimer < 0 or state.get_faction(claimer) == null or state.is_savage(claimer):
		return false
	if (b["funders"] as Dictionary).has(claimer):
		return false
	return target_owner(state, str(b["kind"]), int(b["target_id"])) != claimer


## Pay `amount` (capped at the pot) from `b` to `claimer`, with an event.
static func _pay(state, b: Dictionary, claimer: int, amount: float, why: String) -> float:
	amount = minf(amount, float(b["pot"]))
	if float(b["pot"]) - amount < float(value(state, "close_below", 2.0)):
		amount = float(b["pot"])
	if amount <= 0.0:
		return 0.0
	var name := bounty_name(state, b)
	b["pot"] = float(b["pot"]) - amount
	var f = state.get_faction(claimer)
	f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) + amount
	state.last_round_events.append({"kind": "bounty_paid", "bounty_kind": b["kind"], "target": name, "claimer": claimer,
		"amount": amount, "why": why, "funders": (b["funders"] as Dictionary).keys(), "closed": float(b["pot"]) <= 0.0001})
	if float(b["pot"]) <= 0.0001:
		state.bounties.erase(b)
	return amount


## What one kill of a unit of `tier` pays from `b`.
static func kill_payout(state, b: Dictionary, tier: int) -> float:
	var growth := pow(float(value(state, "tier_growth", 1.5)), maxi(0, tier - 1))
	return float(b["pot"]) * float(value(state, "kill_share", 0.1)) * growth


## Units of `victim` (troops) killed by `killer` in a fight: faction bounties
## on the victim pay per kill, and so do bounties on the victim army's
## generals (`general_ids`) and on the city the dead defended (`city_id`).
static func on_kills(state, killer: int, dead: Array, victim: int, general_ids: Array = [], city_id: int = -1) -> float:
	if dead.is_empty():
		return 0.0
	var paid := 0.0
	for b in state.bounties.duplicate():
		var kind := str(b["kind"])
		var tid := int(b["target_id"])
		var hit := (kind == "faction" and tid == victim) or (kind == "general" and general_ids.has(tid)) or (kind == "city" and tid == city_id)
		if not hit or not can_claim(state, b, killer):
			continue
		for t in dead:
			if not state.bounties.has(b):
				break
			paid += _pay(state, b, killer, kill_payout(state, b, int(t.tier)), "kill")
	return paid


## A target general's army was wiped out by `killer`: the general's whole pot.
static func on_army_destroyed(state, killer: int, general_ids: Array) -> float:
	var paid := 0.0
	for b in state.bounties.duplicate():
		if str(b["kind"]) == "general" and general_ids.has(int(b["target_id"])) and can_claim(state, b, killer):
			paid += _pay(state, b, killer, float(b["pot"]), "army")
	return paid


## `killer` took or plundered `city`: the city's whole pot, and a share of a
## bounty on its owner. A funder taking the city ends its bounty with a refund.
static func on_city_fall(state, killer: int, city) -> float:
	var paid := 0.0
	for b in state.bounties.duplicate():
		var kind := str(b["kind"])
		if kind == "city" and int(b["target_id"]) == city.id:
			if (b["funders"] as Dictionary).has(killer):
				refund(state, b)
			elif can_claim(state, b, killer):
				paid += _pay(state, b, killer, float(b["pot"]), "city")
		elif kind == "faction" and int(b["target_id"]) == city.owner_id and can_claim(state, b, killer):
			paid += _pay(state, b, killer, float(b["pot"]) * float(value(state, "city_share", 0.3)), "city")
	return paid


## `ravager` wrecked an improved tile of `owner`'s.
static func on_ravage(state, ravager: int, owner: int) -> float:
	var paid := 0.0
	for b in state.bounties.duplicate():
		if str(b["kind"]) == "faction" and int(b["target_id"]) == owner and can_claim(state, b, ravager):
			paid += _pay(state, b, ravager, float(b["pot"]) * float(value(state, "ravage_share", 0.05)), "ravage")
	return paid


## Give what is left of `b` back to its funders, in proportion, and close it.
static func refund(state, b: Dictionary) -> void:
	var funders: Dictionary = b["funders"]
	var put := 0.0
	for k in funders:
		put += float(funders[k])
	var left := float(b["pot"])
	for k in funders:
		var f = state.get_faction(int(k))
		if f != null and put > 0.0:
			f.treasury["gold"] = float(f.treasury.get("gold", 0.0)) + left * float(funders[k]) / put
	state.last_round_events.append({"kind": "bounty_refunded", "bounty_kind": b["kind"], "target": bounty_name(state, b),
		"amount": left, "funders": funders.keys()})
	state.bounties.erase(b)


## End of round: bounties whose target is gone go back to their funders.
static func tidy(state) -> void:
	for b in state.bounties.duplicate():
		if target_owner(state, str(b["kind"]), int(b["target_id"])) < 0:
			refund(state, b)


## Where a hunter of `hunter`'s side could collect: [{"coord", "pot", "raid"}]
## for every open bounty it can claim. Faction bounties: that faction's armies,
## cities and camps, and its improved tiles to ravage ("raid": true). General
## bounties: the general's army. City bounties: the city.
static func hunt_spots(state, hunter: int) -> Array:
	var out: Array = []
	for b in state.bounties:
		if not can_claim(state, b, hunter):
			continue
		var pot := float(b["pot"])
		var tid := int(b["target_id"])
		match str(b["kind"]):
			"faction":
				for u in state.units:
					if u.owner_id == tid:
						out.append({"coord": u.coord, "pot": pot, "raid": false})
				for city in state.cities:
					if city.owner_id == tid:
						out.append({"coord": city.coord, "pot": pot, "raid": false})
				for camp in state.camps:
					if camp.owner_id == tid:
						out.append({"coord": camp.coord, "pot": pot, "raid": false})
				for c in state.map.tiles:
					var t = state.map.tiles[c]
					if t.owner_id == tid and t.improvement != "" and not t.is_ravaged() and state.city_at(c) == null:
						out.append({"coord": c, "pot": pot * float(value(state, "ravage_share", 0.05)), "raid": true})
			"general":
				var g = state.get_general(tid)
				var army = state.get_unit(g.army_id) if g != null else null
				if army != null:
					out.append({"coord": army.coord, "pot": pot, "raid": false})
			"city":
				var city = state.get_city(tid)
				if city != null:
					out.append({"coord": city.coord, "pot": pot, "raid": false})
	return out
