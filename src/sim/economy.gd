## City economy and condition (design doc sections 7 and 8), as pure functions.
## `project` computes a full, explainable report without changing anything, so
## the UI can always show the math; `apply` commits a report.
##
##   Output     = base yield x pace x morale/100 - upkeep   (all resources)
##   Manpower   = population x manpower_per_pop x pace x morale/100 x stamina/100
##   Food eaten = population x food_per_pop x rations
##   Food_next  = clamp(Food_now + Output_food - Food eaten, 0, Cap)
##
## Base yield: the centre and every tile a citizen works (season-adjusted terrain
## yields) plus the city-centre bonus (food part scaled by the season's farm output).
## Farms, mines and lumber camps add their yields to their tile (only while worked);
## districts yield to the city directly. Upkeep and stamina/morale effects are
## charged per city (see `improvement_effects`). The production rate (training
## and building speed) is separate: see `production_rate`.
## Starvation: the stock would go below zero -> food 0, population shrinks, morale
## drops and stamina cannot recover. Stamina and morale changes take effect next round.
##
## `mods` (build step 13) is the owning faction's Faction.tech_mods (techs.json
## _notes lists the keys): yield:<k> scales the city's yield of k before pace and
## morale, improvement:<id>:<k> adds to each tile with that improvement,
## improvement_production:<id> adds production per tile, production scales the
## production rate, merge_output raises merged buildings' output, food_cap the
## food store cap. GameState.project_city passes them; {} means no techs.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const Tile = preload("res://src/sim/tile.gd")

const YIELD_KEYS := ["food", "wood", "stone", "gold"]


static func morale_multiplier(data, morale: float) -> float:
	return maxf(morale / 100.0, data.condition_value("morale", "output_floor", 0.0))


## Citizens a city has to work tiles: one per whole person (the centre is free).
static func citizen_slots(city) -> int:
	return maxi(0, floori(city.population + 0.0001))


## True when a citizen of `city` may work tile `c`: the city claims it, it is
## not the centre, and no district stands on it (districts need no worker).
static func is_workable(data, map, city, c: Vector2i) -> bool:
	var tile = map.get_tile(c)
	if tile == null or tile.city_id != city.id or c == city.coord:
		return false
	if tile.improvement != "" and str(data.improvement(tile.improvement).get("kind", "")) == "district":
		return false
	return true


## Season-adjusted yield of the centre and the worked tiles plus the centre bonus
## and district yields, before modifiers. A city works its centre for free and
## one claimed tile per whole person (`city.worked`); other claimed tiles yield
## nothing, developed or not. "claimed" counts all its tiles, "tiles" the worked
## ones (centre included).
static func base_production(data, map, city, season_id: String, owned: Variant = null, mods: Dictionary = {}) -> Dictionary:
	if owned == null:
		owned = owned_tiles(map, city)
	var production := {"food": 0.0, "wood": 0.0, "stone": 0.0, "gold": 0.0, "tiles": 0, "claimed": owned.size()}
	var worked: Array[Vector2i] = [city.coord]
	var slots := citizen_slots(city)
	for c in city.worked:
		if worked.size() > slots:
			break
		if is_workable(data, map, city, c) and not worked.has(c):
			worked.append(c)
	for c in worked:
		var tile = map.get_tile(c)
		if tile == null:
			continue
		var s: Dictionary = tile.stats(data, season_id)
		for k in YIELD_KEYS:
			production[k] = float(production[k]) + float(s[k])
		production["tiles"] = int(production["tiles"]) + 1
		if not mods.is_empty() and tile.improvement != "" and tile.improvement != "city":
			# Tech bonuses on worked improvements (farms, mines, lumber camps...).
			for k in YIELD_KEYS:
				var add := float(mods.get("improvement:%s:%s" % [tile.improvement, k], 0.0))
				if add != 0.0:
					production[k] = float(production[k]) + add * (data.season_value(season_id, "farm_output", 1.0) if k == "food" else 1.0)
	var bonus: Dictionary = data.economy.get("city_centre_bonus", {})
	var food_mult: float = data.season_value(season_id, "farm_output", 1.0)
	for k in YIELD_KEYS:
		var b := float(bonus.get(k, 0.0))
		if k == "food":
			b *= food_mult
		production[k] = float(production[k]) + b
	var district: Dictionary = improvement_effects(data, map, city, owned, mods)["yields"]
	for k in YIELD_KEYS:
		production[k] = float(production[k]) + float(district.get(k, 0.0))
	return production


## Every tile the city claims. One pass over the map; project() takes it once
## and hands it on so a city's forecast scans the map a single time (seven
## cities scanning a 191x131 map several times each made the turn slow).
## The lists are kept until any tile changes city (Tile.claims_version), and
## one pass rebuilds them for every city on the map; treat them as read-only.
static var _owned_cache: Dictionary = {}

static func owned_tiles(map, city) -> Array:
	var key: int = map.get_instance_id()
	var version: int = Tile.claims_version
	var hit: Variant = _owned_cache.get(key)
	if hit == null or int(hit[0]) != version or int(hit[1]) != map.tiles.size():
		var by_city := {}
		for c in map.tiles:
			var id: int = map.tiles[c].city_id
			if id < 0:
				continue
			if not by_city.has(id):
				by_city[id] = []
			by_city[id].append(c)
		if _owned_cache.size() > 32:
			_owned_cache.clear()
		hit = [version, map.tiles.size(), by_city]
		_owned_cache[key] = hit
	return hit[2].get(city.id, [])


## Upkeep, stamina, morale, district yields and production from the improvements
## on a city's tiles. Returns {upkeep: {food, wood, stone, gold}, yields: {...},
## production: float, stamina: float, morale: {name: change}}.
static func improvement_effects(data, map, city, owned: Variant = null, mods: Dictionary = {}) -> Dictionary:
	if owned == null:
		owned = owned_tiles(map, city)
	var upkeep := {"food": 0.0, "wood": 0.0, "stone": 0.0, "gold": 0.0}
	var yields := {"food": 0.0, "wood": 0.0, "stone": 0.0, "gold": 0.0}
	var production := 0.0
	var stamina := 0.0
	var morale := {}
	for c in owned:
		var tile = map.tiles[c]
		if tile.city_id != city.id or tile.improvement == "" or tile.improvement == "city":
			continue
		var imp: Dictionary = data.improvement(tile.improvement)
		var up: Dictionary = imp.get("upkeep", {})
		for k in up:
			upkeep[k] = float(upkeep.get(k, 0.0)) + float(up[k])
		# Merged buildings (three alike side by side): more output, same upkeep.
		var mult: float = data.merge_output(tile.merged)
		if tile.merged != "":
			mult += float(mods.get("merge_output", 0.0))
		if str(imp.get("kind", "")) == "district":
			var y: Dictionary = imp.get("yields", {})
			for k in y:
				yields[k] = float(yields.get(k, 0.0)) + float(y[k]) * mult
			if not mods.is_empty():
				for k in YIELD_KEYS + ["research"]:
					var add := float(mods.get("improvement:%s:%s" % [tile.improvement, k], 0.0))
					if add != 0.0:
						yields[k] = float(yields.get(k, 0.0)) + add * mult
		production += float(imp.get("production", 0.0)) * mult
		production += float(mods.get("improvement_production:%s" % tile.improvement, 0.0)) * mult
		stamina += float(imp.get("stamina", 0.0)) * mult
		var m := float(imp.get("morale", 0.0)) * mult
		var label: String = str(imp.get("name", tile.improvement)) if tile.merged == "" else str(data.merged_name(tile.merged))
		if m != 0.0:
			morale[label] = float(morale.get(label, 0.0)) + m
		if tile.merged != "" and tile.merge_key == c:
			# A merged group's extra counts once, on its key tile.
			var extra: Dictionary = data.merged_rule(tile.merged).get("extra", {})
			for k in extra:
				if k == "production":
					production += float(extra[k])
				elif k == "stamina":
					stamina += float(extra[k])
				elif k == "morale":
					morale[label] = float(morale.get(label, 0.0)) + float(extra[k])
				else:
					yields[k] = float(yields.get(k, 0.0)) + float(extra[k])
	return {"upkeep": upkeep, "yields": yields, "production": production, "stamina": stamina, "morale": morale}


## The city's production rate this round and how it is made up:
## {base, from_population, from_districts, multiplier, rate}.
## rate = (base + per_population x population + districts) x pace x morale, at least min.
static func production_rate(data, map, city, owned: Variant = null, mods: Dictionary = {}) -> Dictionary:
	var cfg: Dictionary = data.economy.get("production", {})
	var base := float(cfg.get("base", 0.0))
	var from_pop: float = float(cfg.get("per_population", 0.0)) * city.population
	var from_districts := float(improvement_effects(data, map, city, owned, mods)["production"])
	var mult := float(data.pace(city.pace).get("output", 1.0)) * morale_multiplier(data, city.morale) * (1.0 + float(mods.get("production", 0.0)))
	var rate := maxf((base + from_pop + from_districts) * mult, float(cfg.get("min", 0.0)))
	return {"base": base, "from_population": from_pop, "from_districts": from_districts, "multiplier": mult, "rate": rate}


static func project(data, map, city, season_id: String, mods: Dictionary = {}) -> Dictionary:
	var owned := owned_tiles(map, city)
	var base := base_production(data, map, city, season_id, owned, mods)
	var effects := improvement_effects(data, map, city, owned, mods)
	var upkeep: Dictionary = effects["upkeep"]
	var pace: Dictionary = data.pace(city.pace)
	var rations: Dictionary = data.rations(city.rations)
	var pace_mult := float(pace.get("output", 1.0))
	var morale_mult := morale_multiplier(data, city.morale)
	var stamina_mult: float = city.stamina / 100.0
	var output_mult := pace_mult * morale_mult

	var rate := production_rate(data, map, city, owned, mods)
	var production := {}
	for k in YIELD_KEYS:
		production[k] = float(base[k]) * (1.0 + float(mods.get("yield:" + k, 0.0))) * output_mult - float(upkeep.get(k, 0.0))

	var pop: float = city.population
	var manpower: float = pop * data.econ("manpower_per_pop", 0.5) * output_mult * stamina_mult
	var ration_mult := float(rations.get("food_use", 1.0))
	var eaten: float = pop * data.econ("food_per_pop", 1.0) * ration_mult
	var cap: float = data.storage_cap("food") * (1.0 + float(mods.get("food_cap", 0.0)))
	var produced: float = production["food"]
	var raw: float = city.food + produced - eaten
	var starving := raw < 0.0
	var food_after := clampf(raw, 0.0, cap)

	var pop_after := pop
	if starving:
		pop_after = pop * (1.0 - data.econ("starvation_shrink_rate", 0.1))
	elif produced > eaten:
		pop_after = pop * (1.0 + data.econ("growth_rate", 0.0))
	pop_after = maxf(pop_after, data.econ("min_population", 1.0))

	# Stamina: set by this round's pace and rations; no recovery while starving.
	var stamina_delta := float(pace.get("stamina", 0.0)) + float(rations.get("stamina", 0.0)) + float(effects["stamina"])
	if starving:
		stamina_delta = minf(stamina_delta, 0.0)
	var stamina_after := clampf(city.stamina + stamina_delta, 0.0, data.condition_value("stamina", "max", 100.0))

	# Morale: each source listed so the UI can show why it moved.
	var morale_changes := {}
	var drift: float = data.season_value(season_id, "morale_drift", 0.0)
	if drift != 0.0:
		morale_changes[data.season_name(season_id)] = drift
	var ration_morale := float(rations.get("morale", 0.0))
	if ration_morale != 0.0:
		morale_changes[str(rations.get("name", city.rations))] = ration_morale
	var district_morale: Dictionary = effects["morale"]
	for k in district_morale:
		morale_changes[k] = float(district_morale[k])
	if starving:
		morale_changes["Starvation"] = data.condition_value("morale", "starvation", 0.0)
	var morale_delta := 0.0
	for k in morale_changes:
		morale_delta += float(morale_changes[k])
	var morale_after := clampf(city.morale + morale_delta,
		data.condition_value("morale", "min", 0.0), data.condition_value("morale", "max", 200.0))

	var threshold: float = data.condition_value("rebellion", "threshold", 50.0)
	var rebellion_chance := clampf((threshold - morale_after) * data.condition_value("rebellion", "chance_per_point", 0.01), 0.0, 1.0)

	return {
		"season": season_id,
		"tiles_worked": int(base["tiles"]),
		"tiles_claimed": int(base["claimed"]),
		"production_rate": float(rate["rate"]),
		"production_breakdown": rate,
		"base_production": base,
		"pace": city.pace,
		"rations": city.rations,
		"pace_multiplier": pace_mult,
		"morale_multiplier": morale_mult,
		"stamina_multiplier": stamina_mult,
		"output_multiplier": output_mult,
		"production": production,
		"upkeep": upkeep,
		"manpower_produced": manpower,
		"food_before": city.food,
		"food_eaten": eaten,
		"ration_multiplier": ration_mult,
		"food_net": produced - eaten,
		"food_after": food_after,
		"food_cap": cap,
		"food_wasted": maxf(0.0, raw - cap),
		"food_shortfall": maxf(0.0, -raw),
		"starving": starving,
		"population_before": pop,
		"population_after": pop_after,
		"stamina_before": city.stamina,
		"stamina_delta": stamina_delta,
		"stamina_after": stamina_after,
		"morale_before": city.morale,
		"morale_changes": morale_changes,
		"morale_after": morale_after,
		"rebellion_chance": rebellion_chance,
	}


## Commit a report. `rebelled` is the result of the caller's seeded roll against
## report.rebellion_chance; when true, part of the population rebels and leaves.
static func apply(data, report: Dictionary, city, faction, rebelled: bool = false) -> void:
	var pop_after := float(report["population_after"])
	var rebels := 0.0
	if rebelled:
		var min_pop: float = data.econ("min_population", 1.0)
		rebels = minf(pop_after * data.condition_value("rebellion", "population_share", 0.1), maxf(0.0, pop_after - min_pop))
		pop_after -= rebels
	report["rebelled"] = rebelled
	report["rebels"] = rebels

	city.food = float(report["food_after"])
	city.population = pop_after
	city.manpower += float(report["manpower_produced"])
	city.starving = bool(report["starving"])
	city.stamina = float(report["stamina_after"])
	city.morale = float(report["morale_after"])
	city.rebels += rebels
	city.last_report = report
	var production: Dictionary = report["production"]
	if faction != null:
		for k in ["wood", "stone", "gold"]:
			faction.treasury[k] = float(faction.treasury.get(k, 0.0)) + float(production[k])
