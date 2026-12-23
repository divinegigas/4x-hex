## Loads and validates the tunable game data in res://data.
## Everything balance-related comes from here, never from literals in code.
extends RefCounted

const YIELD_KEYS := ["food", "wood", "stone", "gold"]

var terrains: Dictionary = {}
var seasons: Dictionary = {}
var season_order: PackedStringArray = []
## Rounds (months) in each season; a year is season_order.size() of these.
var rounds_per_season: int = 1
## seasons.json "winter_shift": {season, early_chance, late_chance}.
var winter_shift: Dictionary = {}
var setup: Dictionary = {}
var economy: Dictionary = {}
var races: Dictionary = {}
var condition: Dictionary = {}
var map_types: Dictionary = {}
## Unit types (units.json "units").
var units: Dictionary = {}
## Combat rules for units (units.json "combat"): tier stats and growth.
var combat: Dictionary = {}
## War fleets (units.json "fleet", step 13): name, max_ships, sails.
var fleet: Dictionary = {}
## generals.json: start, pool, hiring, XP and army size by level.
var generals: Dictionary = {}
## camps.json: building, health, repair and garrison of military camps.
var camps: Dictionary = {}
## supply.json: supply radius, camp stores, roads and starvation (build step 6).
var supply: Dictionary = {}
## battle.json: auto-resolved battles, raids and pillage (build step 7).
var battle: Dictionary = {}
## savages.json: lairs, savage bands and rebels (build step 9).
var savages: Dictionary = {}
## mercenaries.json: war camps, free companies and hiring (build step 10).
var mercenaries: Dictionary = {}
## bounties.json: the bounty purse (build step 10).
var bounties: Dictionary = {}
## city_states.json: neutral towns with a mini-AI (build step 11).
var city_states: Dictionary = {}
## rivals.json: rival kingdoms with the full AI (build step 12).
var rivals: Dictionary = {}
## market.json: buying and selling goods for gold (src/sim/market.gd).
var market: Dictionary = {}
## trade.json: caravans between your own cities (src/sim/trade.gd).
var trade: Dictionary = {}
var deposits: Dictionary = {}
## techs.json: the tech tree (build step 13, src/sim/tech.gd).
var techs: Dictionary = {}
## new_game.json: the choices on the New game screen (map size, rivals, city
## states, savages); src/sim/game_options.gd applies them.
var new_game: Dictionary = {}
## City improvements (improvements.json "improvements").
var improvements: Dictionary = {}
## The whole improvements.json (its "clearing" block too).
var improvement_doc: Dictionary = {}
## Empty when all data loaded and validated.
var errors: PackedStringArray = []


## `data_dir` "" makes an empty GameData for clone() to fill.
func _init(data_dir: String = "res://data") -> void:
	if data_dir == "":
		return
	var terrain_doc := _load_json(data_dir.path_join("terrain.json"))
	terrains = terrain_doc.get("terrains", {})
	var season_doc := _load_json(data_dir.path_join("seasons.json"))
	var order: Array = season_doc.get("order", [])
	season_order = PackedStringArray(order)
	seasons = season_doc.get("seasons", {})
	rounds_per_season = int(season_doc.get("rounds_per_season", 1))
	winter_shift = season_doc.get("winter_shift", {})
	setup = _load_json(data_dir.path_join("setup.json"))
	economy = _load_json(data_dir.path_join("economy.json"))
	var race_doc := _load_json(data_dir.path_join("races.json"))
	races = race_doc.get("races", {})
	condition = _load_json(data_dir.path_join("condition.json"))
	map_types = _load_json(data_dir.path_join("map_types.json"))
	var unit_doc := _load_json(data_dir.path_join("units.json"))
	units = unit_doc.get("units", {})
	combat = unit_doc.get("combat", {})
	fleet = unit_doc.get("fleet", {})
	generals = _load_json(data_dir.path_join("generals.json"))
	camps = _load_json(data_dir.path_join("camps.json"))
	supply = _load_json(data_dir.path_join("supply.json"))
	battle = _load_json(data_dir.path_join("battle.json"))
	savages = _load_json(data_dir.path_join("savages.json"))
	mercenaries = _load_json(data_dir.path_join("mercenaries.json"))
	bounties = _load_json(data_dir.path_join("bounties.json"))
	city_states = _load_json(data_dir.path_join("city_states.json"))
	rivals = _load_json(data_dir.path_join("rivals.json"))
	market = _load_json(data_dir.path_join("market.json"))
	trade = _load_json(data_dir.path_join("trade.json"))
	deposits = _load_json(data_dir.path_join("deposits.json"))
	techs = _load_json(data_dir.path_join("techs.json"))
	new_game = _load_json(data_dir.path_join("new_game.json"))
	improvement_doc = _load_json(data_dir.path_join("improvements.json"))
	improvements = improvement_doc.get("improvements", {})
	_validate()


## A copy that shares every table with this one (no files read). Callers that
## change a table for one game replace it with their own deep copy first
## (GameOptions.apply), so the loaded data stays as it was.
func clone():
	var c = get_script().new("")
	for p in get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			c.set(p["name"], get(p["name"]))
	return c


func has_terrain(id: String) -> bool:
	return terrains.has(id)


func terrain(id: String) -> Dictionary:
	return terrains.get(id, {})


func terrain_name(id: String) -> String:
	return str(terrain(id).get("name", id))


## Height of the terrain (used by the isometric view; later by terrain effects).
func terrain_elevation(id: String) -> float:
	return float(terrain(id).get("elevation", 0.0))


## "salt", "fresh" or "" (land).
func terrain_water(id: String) -> String:
	return str(terrain(id).get("water", ""))


func terrain_color(id: String, season_id: String) -> Color:
	var colors: Dictionary = terrain(id).get("colors", {})
	var hex_str := str(colors.get(season_id, ""))
	if Color.html_is_valid(hex_str):
		return Color.html(hex_str)
	return Color.MAGENTA  # Missing art shows up loudly.


## A global seasonal multiplier or value from seasons.json.
func season_value(season_id: String, key: String, default_value: float = 1.0) -> float:
	var s: Dictionary = seasons.get(season_id, {})
	return float(s.get(key, default_value))


func rounds_per_year() -> int:
	return season_order.size() * rounds_per_season


func season_name(season_id: String) -> String:
	var s: Dictionary = seasons.get(season_id, {})
	return str(s.get("name", season_id.capitalize()))


func econ(key: String, default_value: float = 0.0) -> float:
	return float(economy.get(key, default_value))


## A value from economy.json's "borders" block, e.g. border_value("high_morale").
func border_value(key: String, default_value: float = 0.0) -> float:
	var b: Dictionary = economy.get("borders", {})
	return float(b.get(key, default_value))


## Storage cap for a resource, or INF when it has none.
func storage_cap(resource: String) -> float:
	var caps: Dictionary = economy.get("storage_caps", {})
	return float(caps.get(resource, INF))


## A value from a section of condition.json, e.g. condition_value("morale", "max").
func condition_value(section: String, key: String, default_value: float = 0.0) -> float:
	var sec: Dictionary = condition.get(section, {})
	return float(sec.get(key, default_value))


## A pace setting ("low", "normal", "high"); unknown ids fall back to normal.
func pace(id: String) -> Dictionary:
	var all: Dictionary = condition.get("pace", {})
	return all.get(id, all.get("normal", {}))


## A ration setting ("half", "normal", "extra"); unknown ids fall back to normal.
func rations(id: String) -> Dictionary:
	var all: Dictionary = condition.get("rations", {})
	return all.get(id, all.get("normal", {}))


## Map type ids in file order.
func map_type_ids() -> PackedStringArray:
	var types: Dictionary = map_types.get("types", {})
	return PackedStringArray(types.keys())


func map_type_name(id: String) -> String:
	var types: Dictionary = map_types.get("types", {})
	var t: Dictionary = types.get(id, {})
	return str(t.get("name", id.capitalize()))


## Full generation settings for a map type: defaults overlaid with the type's changes.
## Unknown ids fall back to the default type.
func generation_params(type_id: String) -> Dictionary:
	var types: Dictionary = map_types.get("types", {})
	if not types.has(type_id):
		type_id = str(map_types.get("default", ""))
	var params: Dictionary = map_types.get("defaults", {}).duplicate(true)
	var t: Dictionary = types.get(type_id, {})
	var changes: Dictionary = t.get("generation", {})
	for k in changes:
		params[k] = changes[k]
	return params


## Border line colour for a race (races.json border_color, else its color).
func race_border_color(id: String) -> String:
	var r: Dictionary = race(id)
	return str(r.get("border_color", r.get("color", "#ffffff")))


func race(id: String) -> Dictionary:
	return races.get(id, {})


func unit_type(id: String) -> Dictionary:
	return units.get(id, {})


func unit_name(id: String) -> String:
	if id == "army":
		return "Army"
	if id == "detachment":
		return "Reinforcements"
	if id == "fleet":
		return str(fleet.get("name", "War fleet"))
	return str(unit_type(id).get("name", id.capitalize()))


## "civilian", "combat" (step 5) or "" for an unknown type.
## Trained in the Military tab: combat units (to the reserve) and support units (on the map).
func is_military_unit(id: String) -> bool:
	return unit_class(id) == "combat" or unit_class(id) == "support"


func unit_class(id: String) -> String:
	return str(unit_type(id).get("class", ""))


func is_combat_unit(id: String) -> bool:
	return unit_class(id) == "combat"


## Combat unit type ids in units.json order.
func combat_unit_ids() -> PackedStringArray:
	var out: PackedStringArray = []
	for id in units:
		if is_combat_unit(str(id)):
			out.append(str(id))
	return out


func combat_value(key: String, default_value: float = 0.0) -> float:
	return float(combat.get(key, default_value))


## (1 + tier_growth)^(tier - 1): 1 at tier 1, 1.5 at tier 2 with the default growth.
func tier_multiplier(tier: int) -> float:
	return pow(1.0 + combat_value("tier_growth", 0.5), maxi(0, tier - 1))


func max_tier() -> int:
	return int(combat_value("max_tier", 5.0))


## Highest tier that can be trained before military tech (build step 13).
func unlocked_tier() -> int:
	return int(combat_value("unlocked_tier", 1.0))


func improvement(id: String) -> Dictionary:
	return improvements.get(id, {})


func improvement_name(id: String) -> String:
	if id == "city":
		return "City centre"
	return str(improvement(id).get("name", id.capitalize()))


## The build menu on the command card that holds an improvement (improvements.json
## "menu": economy, districts or military; districts when unset).
func improvement_menu(id: String) -> String:
	var imp := improvement(id)
	return str(imp.get("menu", "districts" if str(imp.get("kind", "")) == "district" else "economy"))


## Water improvements (docks, fisheries, pearl farms) are built by worker boats.
func is_water_improvement(id: String) -> bool:
	return bool(improvement(id).get("water", false))


## True when units of this type may build improvement `imp_id`
## (engineers: land improvements, worker boats: water ones).
func unit_builds(type_id: String, imp_id: String) -> bool:
	var key := "builds_water" if is_water_improvement(imp_id) else "builds"
	return bool(unit_type(type_id).get(key, false))


## Ships and boats move only on the terrains in their `sails` list.
## War fleets (type_id "fleet", units.json "fleet") are naval too.
func is_naval_unit(id: String) -> bool:
	if id == "fleet":
		return true
	return bool(unit_type(id).get("naval", false))


## The terrains a naval piece may sail.
func unit_sails(id: String) -> Array:
	if id == "fleet":
		return fleet.get("sails", [])
	return unit_type(id).get("sails", [])


## Combat units that fight on land (in armies), units.json order.
func land_combat_unit_ids() -> PackedStringArray:
	var out: PackedStringArray = []
	for id in combat_unit_ids():
		if not is_naval_unit(id):
			out.append(id)
	return out


## Warships: combat units with naval true (they form war fleets).
func is_warship(id: String) -> bool:
	return is_combat_unit(id) and is_naval_unit(id)


func fleet_max_ships() -> int:
	return int(fleet.get("max_ships", 4))


## The merge rule for an improvement (improvements.json "merges"), or {}.
func merge_rule(imp_id: String) -> Dictionary:
	return improvement_doc.get("merges", {}).get(imp_id, {})


## The merge rule whose merged building is `merged_id` ("shipyard"), or {}.
func merged_rule(merged_id: String) -> Dictionary:
	var all: Dictionary = improvement_doc.get("merges", {})
	for k in all:
		if str(all[k].get("becomes", "")) == merged_id:
			return all[k]
	return {}


## Output multiplier of a merged tile (1 when not merged).
func merge_output(merged_id: String) -> float:
	if merged_id == "":
		return 1.0
	return float(merged_rule(merged_id).get("output", 1.0))


func merged_name(merged_id: String) -> String:
	return str(merged_rule(merged_id).get("name", merged_id.capitalize()))


## techs.json: lines, tiers, requires and effects name real things; units and
## improvements' requires_tech name real techs; ranks are set out.
func _validate_techs() -> void:
	var all: Dictionary = techs.get("techs", {})
	var lines: Dictionary = techs.get("lines", {})
	if all.is_empty() or lines.is_empty():
		errors.append("techs.json: needs lines and techs")
	for id in all:
		var t: Dictionary = all[id]
		if not lines.has(str(t.get("line", ""))):
			errors.append("techs.json: '%s' has unknown line '%s'" % [id, t.get("line", "")])
		if int(t.get("tier", 0)) < 1:
			errors.append("techs.json: '%s' tier must be 1 or more" % id)
		if not t.has("name") or not t.has("text"):
			errors.append("techs.json: '%s' needs a name and a text" % id)
		for r in t.get("requires", []):
			if not all.has(str(r)):
				errors.append("techs.json: '%s' requires unknown tech '%s'" % [id, r])
		for e in t.get("effects", []):
			match str(e.get("kind", "")):
				"unit_tier":
					for u in e.get("units", []):
						if not is_combat_unit(str(u)):
							errors.append("techs.json: '%s' raises the tier of '%s', which isn't a combat unit" % [id, u])
					if int(e.get("tier", 0)) < 2 or int(e.get("tier", 0)) > max_tier():
						errors.append("techs.json: '%s' unit_tier must be 2 to %d" % [id, max_tier()])
				"combat", "mod":
					if str(e.get("key", "")) == "":
						errors.append("techs.json: '%s' has an effect with no key" % id)
				_:
					errors.append("techs.json: '%s' has an unknown effect kind '%s'" % [id, e.get("kind", "")])
	for id in units:
		var req := str(units[id].get("requires_tech", ""))
		if req != "" and not all.has(req):
			errors.append("units.json: '%s' requires unknown tech '%s'" % [id, req])
	for id in improvements:
		var req := str(improvements[id].get("requires_tech", ""))
		if req != "" and not all.has(req):
			errors.append("improvements.json: '%s' requires unknown tech '%s'" % [id, req])
	var vet: Dictionary = combat.get("veterancy", {})
	if (vet.get("rank_xp", []) as Array).size() != int(vet.get("max_rank", 1)) - 1:
		errors.append("units.json: veterancy.rank_xp needs max_rank - 1 entries")
	for id in units:
		if is_naval_unit(str(id)) and (units[id].get("sails", []) as Array).is_empty():
			errors.append("units.json: naval unit '%s' has no sails" % id)


## savages.json: every band's units are combat unit types, lair kinds name bands.
func _validate_savages(errors: Array) -> void:
	if savages.is_empty():
		return
	var band_defs: Dictionary = savages.get("bands", {})
	var all := band_defs.duplicate()
	all["rebels"] = savages.get("rebels", {})
	for k in all:
		var mix: Array = (all[k] as Dictionary).get("units", [])
		if mix.is_empty():
			errors.append("savages.json: band '%s' has no units" % k)
		for t in mix:
			if not units.has(str(t)) or str(units[t].get("class", "")) != "combat":
				errors.append("savages.json: band '%s' uses '%s', which is not a combat unit" % [k, t])
	for k in savages.get("lair_kinds", []):
		if not band_defs.has(str(k)):
			errors.append("savages.json: lair kind '%s' is not a band" % k)
	var wk := str(savages.get("winter_kind", ""))
	if wk != "" and not band_defs.has(wk):
		errors.append("savages.json: winter kind '%s' is not a band" % wk)
	for t in (savages.get("lair", {}) as Dictionary).get("guards", []):
		if not units.has(str(t)):
			errors.append("savages.json: lair guard '%s' is not a unit" % t)


## mercenaries.json and bounties.json (build step 10): company mixes are
## combat units, camp kinds name companies, and the numbers make sense.
func _validate_city_states(errors: Array) -> void:
	if city_states.is_empty():
		errors.append("city_states.json: missing or empty")
		return
	for key in ["setup", "kinds", "kind_order", "ai", "defence", "attitude", "standings", "hostile_below", "bounty", "pact", "names", "colors"]:
		if not city_states.has(key):
			errors.append("city_states.json: missing '%s'" % key)
	if not races.has(str(city_states.get("race", ""))):
		errors.append("city_states.json: race '%s' is not in races.json" % city_states.get("race", ""))
	var kinds: Dictionary = city_states.get("kinds", {})
	var focus: Dictionary = economy.get("citizens", {}).get("focus", {})
	for k in kinds:
		var def: Dictionary = kinds[k]
		if not focus.has(str(def.get("focus", ""))):
			errors.append("city_states.json: kind '%s' has focus '%s', which is not in economy.json citizens.focus" % [k, def.get("focus", "")])
		for imp in def.get("builds", []):
			if not improvements.has(str(imp)):
				errors.append("city_states.json: kind '%s' builds '%s', which is not an improvement" % [k, imp])
		for key in ["train", "garrison"]:
			if (def.get(key, []) as Array).is_empty() and key == "train":
				errors.append("city_states.json: kind '%s' trains nothing" % k)
			for t in def.get(key, []):
				if not is_combat_unit(str(t)):
					errors.append("city_states.json: kind '%s' %s '%s', which is not a combat unit" % [k, key, t])
	for k in city_states.get("kind_order", []):
		if not kinds.has(str(k)):
			errors.append("city_states.json: kind_order has '%s', which is not a kind" % k)
	for c in city_states.get("colors", []):
		if not Color.html_is_valid(str(c)):
			errors.append("city_states.json: colour '%s' is not valid" % c)
	if (city_states.get("colors", []) as Array).is_empty():
		errors.append("city_states.json: colors is empty")
	var last := -1000.0
	for s in city_states.get("standings", []):
		if float(s.get("min", 0.0)) <= last:
			errors.append("city_states.json: standings must go up by min")
		last = float(s.get("min", 0.0))
	var pact: Dictionary = city_states.get("pact", {})
	if float(pact.get("break_below", 0.0)) > float(pact.get("min_attitude", 0.0)):
		errors.append("city_states.json: pact.break_below is above pact.min_attitude")


## market.json: every good has a base price, the price limits make sense and
## the market districts are improvements.
func _validate_market(errors: Array) -> void:
	if market.is_empty():
		errors.append("market.json: missing or empty")
		return
	var goods: Dictionary = market.get("goods", {})
	for k in market.get("order", []):
		if not goods.has(k):
			errors.append("market.json: order has '%s', which is not in goods" % k)
	for k in goods:
		if not ["food", "wood", "stone"].has(str(k)):
			errors.append("market.json: good '%s' can't be traded (food, wood or stone)" % k)
		if float((goods[k] as Dictionary).get("base", 0.0)) <= 0.0:
			errors.append("market.json: good '%s' needs a base price above 0" % k)
	if int(market.get("lot_size", 0)) < 1:
		errors.append("market.json: lot_size must be at least 1")
	if float(market.get("min_mult", 0.0)) <= 0.0 or float(market.get("min_mult", 0.0)) > 1.0 or float(market.get("max_mult", 0.0)) < 1.0:
		errors.append("market.json: min_mult must be above 0 and at most 1, max_mult at least 1")
	for key in ["spread", "market_spread", "sell_drop", "buy_rise", "recover"]:
		var v := float(market.get(key, -1.0))
		if v < 0.0 or v >= 1.0:
			errors.append("market.json: %s must be from 0 up to (not including) 1" % key)
	for imp in market.get("market_districts", []):
		if not improvements.has(str(imp)):
			errors.append("market.json: market_districts has '%s', which is not an improvement" % imp)


## rivals.json (build step 12): races exist, unit and improvement lists name
## real ones, and the chances make sense.
func _validate_rivals(errors: Array) -> void:
	if rivals.is_empty():
		errors.append("rivals.json: missing or empty")
		return
	for key in ["setup", "races", "ai", "war", "defence", "bounty"]:
		if not rivals.has(key):
			errors.append("rivals.json: missing '%s'" % key)
	var race_list: Array = rivals.get("races", [])
	if race_list.is_empty():
		errors.append("rivals.json: races is empty")
	for r in race_list:
		if not races.has(str(r)):
			errors.append("rivals.json: race '%s' is not in races.json" % r)
	var ai: Dictionary = rivals.get("ai", {})
	var mix: Array = ai.get("army_units", [])
	if mix.is_empty():
		errors.append("rivals.json: ai.army_units is empty")
	for t in mix:
		if not is_combat_unit(str(t)):
			errors.append("rivals.json: ai.army_units has '%s', which is not a combat unit" % t)
	for t in (rivals.get("debug", {}) as Dictionary).get("head_start_units", []):
		if not is_combat_unit(str(t)):
			errors.append("rivals.json: debug.head_start_units has '%s', which is not a combat unit" % t)
	for imp in ai.get("builds", []):
		if not improvements.has(str(imp)):
			errors.append("rivals.json: ai.builds has '%s', which is not an improvement" % imp)
	for t in (ai.get("site_values", {}) as Dictionary).keys():
		if not terrains.has(str(t)):
			errors.append("rivals.json: ai.site_values has '%s', which is not a terrain" % t)
	var war: Dictionary = rivals.get("war", {})
	for key in ["attack_win_chance"]:
		var p := float(war.get(key, 0.5))
		if p < 0.0 or p > 1.0:
			errors.append("rivals.json: war.%s must be between 0 and 1" % key)
	var dwin := float((rivals.get("defence", {}) as Dictionary).get("defend_win_chance", 0.4))
	if dwin < 0.0 or dwin > 1.0:
		errors.append("rivals.json: defence.defend_win_chance must be between 0 and 1")
	if int(war.get("battle_samples", 24)) < 1:
		errors.append("rivals.json: war.battle_samples must be at least 1")


func _validate_mercenaries(errors: Array) -> void:
	if mercenaries.is_empty():
		errors.append("mercenaries.json: missing or empty")
	else:
		var kinds: Dictionary = mercenaries.get("companies", {})
		if kinds.is_empty():
			errors.append("mercenaries.json: no companies defined")
		for k in kinds:
			var mix: Array = kinds[k].get("units", [])
			if mix.is_empty():
				errors.append("mercenaries.json: company '%s' has no units" % k)
			for t in mix:
				if not is_combat_unit(str(t)):
					errors.append("mercenaries.json: company '%s' uses '%s', which is not a combat unit" % [k, t])
		for k in mercenaries.get("camp_kinds", []):
			if not kinds.has(str(k)):
				errors.append("mercenaries.json: camp kind '%s' is not a company" % k)
		for t in (mercenaries.get("war_camps", {}) as Dictionary).get("guards", []):
			if not units.has(str(t)):
				errors.append("mercenaries.json: war camp guard '%s' is not a unit" % t)
		if not Color.html_is_valid(str(mercenaries.get("color", ""))):
			errors.append("mercenaries.json: color is not a valid colour")
		var hire: Dictionary = mercenaries.get("hire", {})
		for key in ["range", "gold_per_unit", "tier_growth", "contract_rounds", "upkeep_per_unit", "extend_rounds", "extend_share"]:
			if not hire.has(key):
				errors.append("mercenaries.json: hire is missing '%s'" % key)
		if int(hire.get("contract_rounds", 1)) < 1:
			errors.append("mercenaries.json: hire.contract_rounds must be at least 1")
		if int(mercenaries.get("company_size", 1)) > int(mercenaries.get("company_size_max", 1)):
			errors.append("mercenaries.json: company_size is above company_size_max")
	if bounties.is_empty():
		errors.append("bounties.json: missing or empty")
	else:
		for key in ["min_post", "post_amounts", "kill_share", "tier_growth", "city_share", "ravage_share", "close_below"]:
			if not bounties.has(key):
				errors.append("bounties.json: missing '%s'" % key)
		for key in ["kill_share", "city_share", "ravage_share"]:
			var v := float(bounties.get(key, 0.0))
			if v < 0.0 or v > 1.0:
				errors.append("bounties.json: %s must be between 0 and 1" % key)
		for a in bounties.get("post_amounts", []):
			if float(a) <= 0.0:
				errors.append("bounties.json: post_amounts must be above 0")


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		errors.append("Missing data file: %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		errors.append("Could not parse %s as a JSON object" % path)
		return {}
	return parsed


func _validate_new_game() -> void:
	if new_game.is_empty():
		return
	var d: Dictionary = new_game.get("defaults", {})
	var sizes: Dictionary = new_game.get("map_sizes", {})
	for id in new_game.get("map_size_order", []):
		var sz: Dictionary = sizes.get(str(id), {})
		if int(sz.get("width", 0)) < 20 or int(sz.get("height", 0)) < 20:
			errors.append("new_game.json: map size '%s' needs a width and height of at least 20" % id)
	if not sizes.has(str(d.get("map_size", ""))):
		errors.append("new_game.json: defaults.map_size is not one of map_sizes")
	if not (map_types.get("types", {}) as Dictionary).has(str(d.get("map_type", ""))):
		errors.append("new_game.json: defaults.map_type is not a map_types.json type")
	var levels: Dictionary = new_game.get("savages", {})
	for id in new_game.get("savage_order", []):
		var lv: Dictionary = levels.get(str(id), {})
		for k in ["lairs", "spawn_every", "max_bands"]:
			if not lv.has(k) or float(lv[k]) < 0.0:
				errors.append("new_game.json: savages '%s' needs %s of 0 or more" % [id, k])
		if float(lv.get("spawn_every", 1.0)) <= 0.0:
			errors.append("new_game.json: savages '%s' spawn_every must be above 0" % id)
	if not levels.has(str(d.get("savages", ""))):
		errors.append("new_game.json: defaults.savages is not one of savages")
	for k in ["rivals", "city_states"]:
		var r: Dictionary = new_game.get(k, {})
		if int(r.get("min", 0)) < 0 or int(r.get("max", 0)) < int(r.get("min", 0)):
			errors.append("new_game.json: %s needs 0 <= min <= max" % k)
		if int(d.get(k, 0)) < int(r.get("min", 0)) or int(d.get(k, 0)) > int(r.get("max", 0)):
			errors.append("new_game.json: defaults.%s is outside its min and max" % k)


func _validate() -> void:
	_validate_new_game()
	_validate_techs()
	if season_order.is_empty():
		errors.append("seasons.json: 'order' is empty")
	if rounds_per_season < 1:
		errors.append("seasons.json: 'rounds_per_season' must be at least 1")
	if not winter_shift.is_empty():
		if not season_order.has(str(winter_shift.get("season", ""))):
			errors.append("seasons.json: winter_shift season '%s' is not in 'order'" % winter_shift.get("season", ""))
		for k in ["early_chance", "late_chance"]:
			var v := float(winter_shift.get(k, 0.0))
			if v < 0.0 or v > 1.0:
				errors.append("seasons.json: winter_shift %s must be between 0 and 1" % k)
	for s in season_order:
		if not seasons.has(s):
			errors.append("seasons.json: season '%s' is in 'order' but has no entry" % s)
	if terrains.is_empty():
		errors.append("terrain.json: no terrains defined")
	for id in terrains:
		var t: Dictionary = terrains[id]
		var elev: Variant = t.get("elevation", 0.0)
		if typeof(elev) != TYPE_FLOAT and typeof(elev) != TYPE_INT:
			errors.append("terrain.json: '%s' elevation is not a number" % id)
		if not t.has("base"):
			errors.append("terrain.json: '%s' has no 'base' block" % id)
		var colors: Dictionary = t.get("colors", {})
		for s in season_order:
			if not Color.html_is_valid(str(colors.get(s, ""))):
				errors.append("terrain.json: '%s' has no valid %s colour" % [id, s])
	for key in ["food_per_pop", "manpower_per_pop", "starvation_shrink_rate", "growth_rate", "min_population", "city_claim_radius", "production", "citizens"]:
		if not economy.has(key):
			errors.append("economy.json: missing '%s'" % key)
	var borders: Dictionary = economy.get("borders", {})
	for key in ["high_morale", "population_per_hex", "max_radius", "buy_gold_base", "buy_gold_per_hex"]:
		if not borders.has(key):
			errors.append("economy.json: borders is missing '%s'" % key)
	if float(borders.get("population_per_hex", 1.0)) <= 0.0:
		errors.append("economy.json: borders.population_per_hex must be above 0")
	if int(borders.get("max_radius", 0)) < int(economy.get("city_claim_radius", 0)):
		errors.append("economy.json: borders.max_radius is below city_claim_radius")
	var prod: Dictionary = economy.get("production", {})
	for key in ["base", "per_population", "min"]:
		if not prod.has(key):
			errors.append("economy.json: production is missing '%s'" % key)
	var focus: Dictionary = economy.get("citizens", {}).get("focus", {})
	if focus.is_empty():
		errors.append("economy.json: citizens.focus has no focus settings")
	if not focus.has(str(economy.get("citizens", {}).get("default_focus", ""))):
		errors.append("economy.json: citizens.default_focus is not one of citizens.focus")
	var site_terrains: Array = economy.get("city_site_terrains", [])
	for id in site_terrains:
		if not terrains.has(str(id)):
			errors.append("economy.json: city site terrain '%s' is not defined" % id)
	for pair in [["pace", ["low", "normal", "high"]], ["rations", ["half", "normal", "extra"]]]:
		var sec: Dictionary = condition.get(pair[0], {})
		for id in pair[1]:
			if not sec.has(id):
				errors.append("condition.json: %s has no '%s' setting" % [pair[0], id])
	for sec_name in ["stamina", "morale", "rebellion"]:
		if not condition.has(sec_name):
			errors.append("condition.json: missing '%s' section" % sec_name)
	for id in ["ocean", "coast", "lake", "river", "grassland", "plains", "desert", "forest", "hills", "mountains", "swamp"]:
		if not terrains.has(id):
			errors.append("terrain.json: map generator needs terrain '%s'" % id)
	var types: Dictionary = map_types.get("types", {})
	if types.is_empty():
		errors.append("map_types.json: no map types defined")
	if not types.has(str(map_types.get("default", ""))):
		errors.append("map_types.json: default type '%s' is not defined" % map_types.get("default", ""))
	var defaults: Dictionary = map_types.get("defaults", {})
	for id in types:
		var changes: Dictionary = types[id].get("generation", {})
		for k in changes:
			if not defaults.has(k):
				errors.append("map_types.json: '%s' sets unknown setting '%s'" % [id, k])
	if not types.has(str(setup.get("map_type", ""))):
		errors.append("setup.json: map_type '%s' is not in map_types.json" % setup.get("map_type", ""))
	if races.is_empty():
		errors.append("races.json: no races defined")
	for id in races:
		var r: Dictionary = races[id]
		for key in ["name", "color", "starting_population", "starting_resources", "city_names"]:
			if not r.has(key):
				errors.append("races.json: '%s' is missing '%s'" % [id, key])
		if not Color.html_is_valid(str(r.get("color", ""))):
			errors.append("races.json: '%s' color is not a valid colour" % id)
	if not races.has(str(setup.get("player_race", ""))):
		errors.append("setup.json: player_race '%s' is not in races.json" % setup.get("player_race", ""))
	for id in races:
		var start_units: Dictionary = races[id].get("starting_units", {})
		for u in start_units:
			if not units.has(str(u)):
				errors.append("races.json: '%s' starts with unknown unit '%s'" % [id, u])
	for id in units:
		var u: Dictionary = units[id]
		for key in ["name", "class", "moves", "train_cost", "train_work"]:
			if not u.has(key):
				errors.append("units.json: '%s' is missing '%s'" % [id, key])
		if not ["civilian", "combat", "support"].has(str(u.get("class", ""))):
			errors.append("units.json: '%s' class must be civilian, combat or support" % id)
		var tc: Dictionary = u.get("train_cost", {})
		for k in tc:
			if not (YIELD_KEYS.has(str(k)) or str(k) == "manpower"):
				errors.append("units.json: '%s' train_cost has unknown resource '%s'" % [id, k])
		var counters := str(u.get("counters", ""))
		if counters != "" and not units.has(counters):
			errors.append("units.json: '%s' counters unknown unit '%s'" % [id, counters])
	for key in ["base_health", "base_damage", "tier_growth", "max_tier", "unlocked_tier"]:
		if not combat.has(key):
			errors.append("units.json: combat is missing '%s'" % key)
	for key in ["cost", "build_rounds", "max_health", "min_distance", "garrison_cap", "repair_per_round", "repair_cost"]:
		if not camps.has(key):
			errors.append("camps.json: missing '%s'" % key)
	for key in ["city_radius", "camp_radius", "max_chain", "camp_storage", "food_per_unit", "starving", "fed", "road"]:
		if not supply.has(key):
			errors.append("supply.json: missing '%s'" % key)
	if int(supply.get("city_radius", 1)) < 1 or int(supply.get("camp_radius", 1)) < 1:
		errors.append("supply.json: radii must be at least 1")
	for key in ["exchanges", "break_share", "rng_spread", "army_stamina", "garrison_morale", "commander_multiplier", "season", "fortification", "morale", "city_capture_morale", "raid_share", "raid_damage", "preview_samples"]:
		if not battle.has(key):
			errors.append("battle.json: missing '%s'" % key)
	if int(battle.get("exchanges", 1)) < 1:
		errors.append("battle.json: exchanges must be at least 1")
	_validate_savages(errors)
	_validate_mercenaries(errors)
	_validate_city_states(errors)
	_validate_rivals(errors)
	_validate_market(errors)
	for g in trade.get("goods", []):
		if not ["food", "manpower"].has(g):
			errors.append("trade.json: caravans carry food and manpower, not '%s'" % g)
	if int(trade.get("tiles_per_turn", 0)) < 1 or int(trade.get("lot", 0)) < 1:
		errors.append("trade.json: tiles_per_turn and lot must be at least 1")
	if float(battle.get("break_share", 0.4)) < 0.0 or float(battle.get("break_share", 0.4)) >= 1.0:
		errors.append("battle.json: break_share must be from 0 up to (not including) 1")
	for side in battle.get("season", {}):
		for s_id in battle["season"][side]:
			if not season_order.has(str(s_id)):
				errors.append("battle.json: season %s has unknown season '%s'" % [side, s_id])
	for key in ["start_generals", "pool_size", "hire_cost", "xp_per_round", "level_xp", "army_size"]:
		if not generals.has(key):
			errors.append("generals.json: missing '%s'" % key)
	var lx: Array = generals.get("level_xp", [])
	for i in range(1, lx.size()):
		if float(lx[i]) <= float(lx[i - 1]):
			errors.append("generals.json: level_xp must rise")
	for reserved in ["army", "detachment"]:
		if units.has(reserved):
			errors.append("units.json: '%s' is reserved" % reserved)
	if unlocked_tier() < 1 or unlocked_tier() > max_tier():
		errors.append("units.json: combat.unlocked_tier must be between 1 and max_tier")
	if improvements.is_empty():
		errors.append("improvements.json: no improvements defined")
	for id in improvements:
		var imp: Dictionary = improvements[id]
		for key in ["name", "terrains", "cost", "build_work"]:
			if not imp.has(key):
				errors.append("improvements.json: '%s' is missing '%s'" % [id, key])
		if not ["farm", "mine", "lumber", "district", "fishery"].has(str(imp.get("kind", ""))):
			errors.append("improvements.json: '%s' kind must be farm, mine, lumber, fishery or district" % id)
		if imp.has("menu") and not ["economy", "districts", "military"].has(str(imp["menu"])):
			errors.append("improvements.json: '%s' menu must be economy, districts or military" % id)
		var on_water := bool(imp.get("water", false))
		for t in imp.get("terrains", []):
			if not terrains.has(str(t)):
				errors.append("improvements.json: '%s' allows unknown terrain '%s'" % [id, t])
			elif (terrain_water(str(t)) != "") != on_water or str(t) == "river":
				errors.append("improvements.json: '%s' can't go on %s (water improvements go on open water, others on land)" % [id, t])
		for block in ["cost", "yields", "upkeep"]:
			var b: Dictionary = imp.get(block, {})
			for k in b:
				# Districts may yield research (build step 13, academies).
				var research_ok: bool = str(k) == "research" and block == "yields" and str(imp.get("kind", "")) == "district"
				if not YIELD_KEYS.has(str(k)) and not research_ok:
					errors.append("improvements.json: '%s' %s has unknown resource '%s'" % [id, block, k])
	var merges: Dictionary = improvement_doc.get("merges", {})
	for id in merges:
		var m: Dictionary = merges[id]
		if not improvements.has(str(id)):
			errors.append("improvements.json: merge for unknown improvement '%s'" % id)
		if not ["triangle", "line"].has(str(m.get("shape", ""))):
			errors.append("improvements.json: merge '%s' shape must be triangle or line" % id)
		if str(m.get("becomes", "")) == "" or float(m.get("output", 0.0)) < 1.0:
			errors.append("improvements.json: merge '%s' needs 'becomes' and an output of at least 1" % id)
	for id in units:
		if bool(units[id].get("naval", false)):
			for t in units[id].get("sails", []):
				if terrain_water(str(t)) == "" or str(t) == "river":
					errors.append("units.json: '%s' sails on '%s', which is not open water" % [id, t])
	var clearing: Dictionary = improvement_doc.get("clearing", {})
	for t in clearing:
		if not terrains.has(str(t)):
			errors.append("improvements.json: clearing for unknown terrain '%s'" % t)
		var becomes := str(clearing[t].get("becomes", ""))
		if not terrains.has(becomes):
			errors.append("improvements.json: clearing %s becomes unknown terrain '%s'" % [t, becomes])
	var spawn_terrains: Array = setup.get("savage_spawn_terrains", [])
	for id in spawn_terrains:
		if not terrains.has(str(id)):
			errors.append("setup.json: savage spawn terrain '%s' is not defined" % id)
