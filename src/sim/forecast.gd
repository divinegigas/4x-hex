## What the end of this turn will change for one faction (UI research changes 3
## and 4): the per-turn change of each top-bar resource and where it comes
## from, as lines that add up to the total. Pure: reads the state, changes
## nothing. Follows GameState.end_round_steps: city economy first
## (Economy.project), then building and repairs, then supply (Supply.resolve),
## then road work that starts at the next turn's begin.
##
## Result: resource -> {"total": float, "lines": [{"label", "amount", "note"}]}
## for "gold", "wood", "stone", "food" (all your cities' stores) and "manpower".
## Known gaps (small and rare): reinforcements that join an army this turn eat
## from the next turn on here, and a cut-off camp running dry part way may make
## an army starve a turn earlier than shown.
extends RefCounted

const Supply = preload("res://src/sim/supply.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Merchants = preload("res://src/sim/merchants.gd")

const KEYS := ["gold", "wood", "stone", "food", "manpower"]


static func turn_changes(state, owner_id: int) -> Dictionary:
	var out := {}
	for k in KEYS:
		out[k] = {"total": 0.0, "lines": []}
	var data = state.data
	var city_food := {}
	var mine: Array = []
	for city in state.cities:
		if city.owner_id == owner_id:
			mine.append(city)
	for city in mine:
		var r: Dictionary = state.project_city(city)
		var prod: Dictionary = r["production"]
		var base: Dictionary = r["base_production"]
		var upkeep: Dictionary = r["upkeep"]
		var mult := float(r["output_multiplier"])
		for k in ["gold", "wood", "stone"]:
			var amount := float(prod[k])
			if absf(amount) < 0.0001:
				continue
			var note := "{%s %s} made × %s pace and morale" % [k, _n(float(base[k])), _n(mult, 2)]
			var tech_share: float = state.tech_mod(owner_id, "yield:" + k)
			if tech_share != 0.0:
				note += " × %s research" % _n(1.0 + tech_share, 2)
			if float(upkeep.get(k, 0.0)) > 0.0:
				note += ", minus {%s %s} upkeep" % [k, _n(float(upkeep[k]))]
			_add(out, k, city.city_name, amount, note)
		var net_food := float(r["food_after"]) - float(r["food_before"])
		var food_note := "grows {food %s}, people eat {food %s}" % [_n(float(prod["food"])), _n(float(r["food_eaten"]))]
		if float(r["food_wasted"]) > 0.0:
			food_note += "; {food %s} over the store cap spoils" % _n(float(r["food_wasted"]))
		if bool(r["starving"]):
			food_note += "; the store runs out: starving"
		_add(out, "food", city.city_name, net_food, food_note)
		city_food[city.id] = float(r["food_after"])
		var mp := float(r["manpower_produced"])
		if mp > 0.0001:
			_add(out, "manpower", city.city_name, mp, "population %s × pace, morale and stamina" % _n(city.population))

	# Caravans (src/sim/trade.gd): what unloads next turn, and what standing
	# routes send off the road (it is in neither city while it travels).
	for k in state.caravans:
		if int(k["owner_id"]) != owner_id or int(k["turns_left"]) > 1 or bool(k.get("stuck", false)):
			continue
		var to = state.get_city(int(k["to"]))
		var src = state.get_city(int(k["from"]))
		if to != null and KEYS.has(str(k["good"])):
			_add(out, str(k["good"]), to.city_name, float(k["amount"]), "caravan arriving%s" % ((" from " + src.city_name) if src != null else ""))
	for r in state.trade_routes:
		if int(r["owner_id"]) != owner_id or not KEYS.has(str(r["good"])):
			continue
		var a = state.get_city(int(r["from"]))
		var b = state.get_city(int(r["to"]))
		if a != null and b != null:
			_add(out, str(r["good"]), a.city_name, -float(r["amount"]), "route to %s sets off (up to this much)" % b.city_name)
	# Building and repairs (GameState._advance_building).
	for u in state.units:
		if u.owner_id != owner_id or u.job == "":
			continue
		if u.job == "clear" and u.job_progress + 1.0 >= u.job_work - 0.0001:
			var gain: Dictionary = state.clearing_for(u.coord).get("gain", {})
			for k in gain:
				if out.has(k) and k != "food":
					_add(out, k, "Land cleared", float(gain[k]), "engineers finish clearing this turn")
		elif u.job == "repair":
			var camp = state.camp_near(u.owner_id, u.coord)
			if camp != null and camp.health < camp.max_health:
				var cost: Dictionary = state.camp_value("repair_cost", {})
				if state._treasury_missing(u.owner_id, cost) == "":
					for k in cost:
						if out.has(k) and k != "food":
							_add(out, k, "Repairing %s" % camp.camp_name, -float(cost[k]), "each turn until it is whole")

	# Supply: armies and garrisons eat, connected camps refill (Supply.resolve).
	var faction = state.get_faction(owner_id)
	if faction != null and not faction.forages:
		var net := Supply.network(state, owner_id)
		var camp_food := {}
		for camp in state.camps:
			camp_food[camp.id] = camp.food
		var eaten := {}  # city id -> food armies and garrisons take from it
		for u in state.units:
			if u.owner_id != owner_id or u.type_id != "army" or u.merc_kind != "":
				continue
			var need := Supply.upkeep(state, u.troops.size())
			var src := Supply.source_at(state, owner_id, u.coord, net)
			_take(src, need, city_food, camp_food, eaten)
		for camp in state.camps:
			if camp.owner_id != owner_id or camp.garrison.is_empty():
				continue
			var need := Supply.upkeep(state, camp.garrison.size())
			var src := Supply.source_at(state, owner_id, camp.coord, net)
			if str(src["kind"]) == "store" or str(src["kind"]) == "none":
				src = {"kind": "store", "camp_id": camp.id}
			var got := _take(src, need, city_food, camp_food, eaten)
			if got < need - 0.0001 and str(src["kind"]) != "store":
				_take({"kind": "store", "camp_id": camp.id}, need - got, city_food, camp_food, eaten)
		var refills := {}
		var cap := Supply.camp_storage(state)
		var ids: Array = net["connected"].keys()
		ids.sort()
		for id in ids:
			var camp = state.get_camp(int(id))
			if camp == null or float(camp_food[camp.id]) >= cap:
				continue
			var cid := int(net["connected"][id]["city_id"])
			if not city_food.has(cid):
				continue
			var got := minf(cap - float(camp_food[camp.id]), maxf(float(city_food[cid]), 0.0))
			city_food[cid] = float(city_food[cid]) - got
			camp_food[camp.id] = float(camp_food[camp.id]) + got
			refills[cid] = float(refills.get(cid, 0.0)) + got
		for city in mine:
			if float(eaten.get(city.id, 0.0)) > 0.0001:
				_add(out, "food", "Armies and garrisons", -float(eaten[city.id]), "fed from %s (1 food per unit)" % city.city_name)
			if float(refills.get(city.id, 0.0)) > 0.0001:
				_add(out, "food", "Camp stores refilled", -float(refills[city.id]), "sent from %s along the roads" % city.city_name)

	# Hired mercenaries take their pay after the cities' economy (Mercenaries.pay_upkeep).
	var gold_left := float(faction.treasury.get("gold", 0.0)) + float(out["gold"]["total"]) if faction != null else 0.0
	var hired: Array = state.units.filter(func(u) -> bool: return u.owner_id == owner_id and u.merc_kind != "")
	hired.sort_custom(func(a, b) -> bool: return a.id < b.id)
	for u in hired:
		var cost := Mercenaries.upkeep(state, u)
		if gold_left < cost - 0.0001:
			_add(out, "gold", u.merc_name, 0.0, "can't be paid: they leave at the end of the turn")
			continue
		gold_left -= cost
		var left: int = u.contract_rounds - 1
		_add(out, "gold", u.merc_name, -cost, "mercenary pay; %s" % ("the contract ends this turn" if left <= 0 else "%d more turn%s on the contract" % [left, "" if left == 1 else "s"]))

	# Build step 11: trade pacts with city states pay at the start of the next resolution.
	for p in CityStates.pact_income(state, owner_id):
		var who: String = p["faction"].faction_name
		_add(out, "gold", who, float(p["gold"]), "trade pact")
		_add(out, "food", who, float(p["food"]), "trade pact, to %s" % p["city"].city_name)

	# Build step 13: merchant routes pay their owner, and a foreign partner its share.
	for r in state.merchant_routes:
		if not Merchants.still_open(state, r):
			continue
		var a = state.get_city(int(r["from"]))
		var b = state.get_city(int(r["to"]))
		var p := Merchants.payout(state, r)
		if int(r["owner_id"]) == owner_id:
			_add(out, "gold", "Merchant route", float(p["owner_gold"]), "%s to %s" % [a.city_name, b.city_name])
		elif int(p["partner_id"]) == owner_id:
			_add(out, "gold", "Merchant route", float(p["partner_gold"]), "their %s to your %s" % [a.city_name, b.city_name])

	# Road work: engineers laying a road start their next tile when the turn begins.
	for u in state.units:
		if u.owner_id != owner_id or not u.laying_road:
			continue
		var free_now: bool = u.job == "" or (u.job == "road" and u.job_progress + 1.0 >= u.job_work - 0.0001)
		if not free_now:
			continue
		var cost: Dictionary = state.road_cost(owner_id)
		for k in cost:
			if out.has(k) and k != "food":
				_add(out, k, "Road work", -float(cost[k]), "%s start the next tile" % state.unit_label(u))
	return out


## Take up to `amount` from a supply source in the scratch stores. Returns what it got.
static func _take(src: Dictionary, amount: float, city_food: Dictionary, camp_food: Dictionary, eaten: Dictionary) -> float:
	var kind := str(src.get("kind", "none"))
	if amount <= 0.0:
		return 0.0
	if kind == "city" or kind == "camp":
		var cid := int(src["city_id"])
		if not city_food.has(cid):
			return 0.0
		var got := minf(amount, maxf(float(city_food[cid]), 0.0))
		city_food[cid] = float(city_food[cid]) - got
		eaten[cid] = float(eaten.get(cid, 0.0)) + got
		return got
	if kind == "store":
		var id := int(src["camp_id"])
		var got := minf(amount, maxf(float(camp_food.get(id, 0.0)), 0.0))
		camp_food[id] = float(camp_food.get(id, 0.0)) - got
		return got
	return 0.0


static func _add(out: Dictionary, key: String, label: String, amount: float, note: String) -> void:
	out[key]["lines"].append({"label": label, "amount": amount, "note": note})
	out[key]["total"] = float(out[key]["total"]) + amount


static func _n(v: float, places: int = 1) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(roundi(v))
	return ("%." + str(places) + "f") % v
