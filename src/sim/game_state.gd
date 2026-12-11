## Whole-game simulation state and the round loop (design doc section 2).
## No nodes, no UI: the view listens to signals, and tests or AI-vs-AI runs
## can drive it headless.
extends RefCounted

signal season_changed(season_id: String)

const GameData = preload("res://src/sim/game_data.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Hex = preload("res://src/sim/hex.gd")
const Faction = preload("res://src/sim/faction.gd")
const City = preload("res://src/sim/city.gd")
const Economy = preload("res://src/sim/economy.gd")
const Unit = preload("res://src/sim/unit.gd")

var data: GameData
var map: HexMap
## 1-based. Every round is one season.
var round_number: int = 1
var factions: Array[Faction] = []
## Seeded from the map, so the same seed replays the same rebellions.
var rng := RandomNumberGenerator.new()
var cities: Array[City] = []
var units: Array[Unit] = []
var _next_unit_id: int = 0


func _init(game_data: GameData, hex_map: HexMap) -> void:
	data = game_data
	map = hex_map
	rng.seed = hex_map.map_seed * 31 + 7


func season_index() -> int:
	return (round_number - 1) % data.season_order.size()


func season() -> String:
	return data.season_order[season_index()]


func year() -> int:
	@warning_ignore("integer_division")
	return (round_number - 1) / data.season_order.size() + 1


func add_faction(display_name: String, race_id: String, color_html: String, is_player: bool) -> Faction:
	var f := Faction.new(factions.size(), display_name, race_id, color_html, is_player)
	factions.append(f)
	return f


func get_faction(id: int) -> Faction:
	if id < 0 or id >= factions.size():
		return null
	return factions[id]


## Found a city at `at` and claim unowned tiles within city_claim_radius.
func found_city(owner_id: int, at: Vector2i, display_name: String) -> City:
	var city := City.new(cities.size(), display_name, owner_id, at)
	city.stamina = data.condition_value("stamina", "start", 100.0)
	city.morale = data.condition_value("morale", "start", 100.0)
	cities.append(city)
	var radius := int(data.econ("city_claim_radius", 1))
	for c in Hex.within(at, radius):
		var tile := map.get_tile(c)
		if tile == null or (tile.owner_id >= 0 and c != at):
			continue
		tile.owner_id = owner_id
		tile.city_id = city.id
	map.get_tile(at).improvement = "city"
	return city


func city_at(c: Vector2i) -> City:
	for city in cities:
		if city.coord == c:
			return city
	return null


func get_city(id: int) -> City:
	if id < 0 or id >= cities.size():
		return null
	return cities[id]


## Change a city's pace ("low"/"normal"/"high"); returns false for an unknown id.
func set_city_pace(city: City, pace_id: String) -> bool:
	if not data.condition.get("pace", {}).has(pace_id):
		return false
	city.pace = pace_id
	return true


## Change a city's rations ("half"/"normal"/"extra"); returns false for an unknown id.
func set_city_rations(city: City, rations_id: String) -> bool:
	if not data.condition.get("rations", {}).has(rations_id):
		return false
	city.rations = rations_id
	return true


## What a city's economy will do at the end of this round (nothing is changed).
func project_city(city: City) -> Dictionary:
	return Economy.project(data, map, city, season())


# --- Units and movement (build step 4: Settlers; step 5 adds the rest) ---

func get_unit(id: int) -> Unit:
	for u in units:
		if u.id == id:
			return u
	return null


func unit_at(c: Vector2i) -> Unit:
	for u in units:
		if u.coord == c:
			return u
	return null


func unit_max_moves(u: Unit) -> float:
	return float(data.unit_type(u.type_id).get("moves", 1.0))


## Put a new unit on the map with full movement points.
func spawn_unit(owner_id: int, type_id: String, at: Vector2i) -> Unit:
	var u := Unit.new(_next_unit_id, type_id, owner_id, at)
	_next_unit_id += 1
	u.moves_left = unit_max_moves(u)
	units.append(u)
	return u


func remove_unit(u: Unit) -> void:
	units.erase(u)


## Can a unit stand on this tile at all (ignoring other units)?
func is_walkable(c: Vector2i) -> bool:
	var tile := map.get_tile(c)
	if tile == null:
		return false
	return bool(tile.stats(data, season())["passable"])


## Season-adjusted cost of stepping into `c`.
func move_cost(c: Vector2i) -> float:
	return float(map.get_tile(c).stats(data, season())["move_cost"])


## Tiles the unit can reach this round -> movement points left on arrival.
## A step is allowed while the unit has any points left; it costs the tile's
## season-adjusted move cost, and the unit ends on zero if that is more than it has.
## Tiles with another unit on them are blocked (one unit per tile for now).
func reachable(u: Unit) -> Dictionary:
	var best := {u.coord: u.moves_left}
	var open: Array[Vector2i] = [u.coord]
	while not open.is_empty():
		# Expand the tile with the most points left (ties: lowest coordinate).
		var pick := 0
		for i in range(1, open.size()):
			var a: Vector2i = open[i]
			var b: Vector2i = open[pick]
			if float(best[a]) > float(best[b]) or (float(best[a]) == float(best[b]) and (a.y < b.y or (a.y == b.y and a.x < b.x))):
				pick = i
		var c: Vector2i = open[pick]
		open.remove_at(pick)
		var left: float = best[c]
		if left <= 0.0:
			continue
		for n in map.neighbors_of(c):
			if not is_walkable(n) or (unit_at(n) != null and n != u.coord):
				continue
			var after := maxf(0.0, left - move_cost(n))
			if not best.has(n) or after > float(best[n]):
				best[n] = after
				if not open.has(n):
					open.append(n)
	best.erase(u.coord)
	return best


func move_unit(u: Unit, dest: Vector2i) -> bool:
	var options := reachable(u)
	if not options.has(dest):
		return false
	u.coord = dest
	u.moves_left = float(options[dest])
	return true


# --- Training (doc section 6: one unit per city per round) ---

## "" when the city can train this unit type now, otherwise the reason it can't.
func can_train(city: City, type_id: String) -> String:
	var t: Dictionary = data.unit_type(type_id)
	if t.is_empty():
		return "Unknown unit"
	if city.trained_this_round:
		return "Already trained a unit this round"
	if unit_at(city.coord) != null:
		return "Move the unit out of the city first"
	var pop_cost := float(t.get("train_population", 0.0))
	var keep := float(t.get("min_city_population_after_training", 1.0))
	if city.population - pop_cost < keep:
		return "Needs population %.0f (has %.1f)" % [pop_cost + keep, city.population]
	var missing := _missing_cost(city, t.get("train_cost", {}))
	if missing != "":
		return missing
	return ""


func train_unit(city: City, type_id: String) -> Unit:
	if can_train(city, type_id) != "":
		return null
	var t: Dictionary = data.unit_type(type_id)
	_pay(city, t.get("train_cost", {}))
	city.population -= float(t.get("train_population", 0.0))
	city.trained_this_round = true
	return spawn_unit(city.owner_id, type_id, city.coord)


# --- Founding cities (Settlers) ---

## "" when this unit can found a city where it stands, otherwise the reason it can't.
func can_found_city(u: Unit) -> String:
	if not data.unit_type(u.type_id).has("founds_city"):
		return "%s cannot found cities" % data.unit_name(u.type_id)
	var tile := map.get_tile(u.coord)
	var sites: Array = data.economy.get("city_site_terrains", [])
	if not sites.has(tile.terrain):
		return "Cities can only be founded on %s" % ", ".join(sites.map(func(t): return data.terrain_name(str(t)).to_lower()))
	if tile.savage_spawn:
		return "Not on a savage lair"
	if tile.owner_id >= 0:
		return "This land is already claimed"
	var min_dist := int(data.econ("city_min_distance", 4))
	for city in cities:
		if Hex.distance(city.coord, u.coord) < min_dist:
			return "Too close to %s (needs %d tiles)" % [city.city_name, min_dist]
	return ""


func found_city_with(u: Unit) -> City:
	if can_found_city(u) != "":
		return null
	var settle: Dictionary = data.unit_type(u.type_id)["founds_city"]
	var city := found_city(u.owner_id, u.coord, next_city_name(u.owner_id))
	city.population = float(settle.get("population", 1.0))
	city.food = float(settle.get("food", 0.0))
	remove_unit(u)
	return city


## The first name from the faction's race list not used yet, then "City N".
func next_city_name(owner_id: int) -> String:
	var faction := get_faction(owner_id)
	var names: Array = data.race(faction.race_id if faction != null else "").get("city_names", [])
	var used := {}
	for city in cities:
		used[city.city_name] = true
	for n in names:
		if not used.has(str(n)):
			return str(n)
	return "City %d" % (cities.size() + 1)


# --- City expansion (doc section 6: one improvement per city per round) ---

## "" when the city could build this improvement somewhere this round
## (ignoring placement), otherwise the reason it can't.
func can_afford_improvement(city: City, improvement_id: String) -> String:
	var imp: Dictionary = data.improvement(improvement_id)
	if imp.is_empty():
		return "Unknown improvement"
	if city.built_this_round:
		return "Already built this round"
	return _missing_cost(city, imp.get("cost", {}))


## "" when the improvement can go on tile `at`, otherwise the reason it can't.
func can_place_improvement(city: City, improvement_id: String, at: Vector2i) -> String:
	var imp: Dictionary = data.improvement(improvement_id)
	var tile := map.get_tile(at)
	if tile == null:
		return "Off the map"
	if tile.improvement != "":
		return "Already developed"
	if tile.savage_spawn:
		return "Not on a savage lair"
	if tile.owner_id >= 0 and tile.city_id != city.id:
		return "Belongs to another city"
	var allowed: Array = imp.get("terrains", [])
	if not allowed.has(tile.terrain):
		return "%s can't go on %s" % [imp.get("name", improvement_id), data.terrain_name(tile.terrain).to_lower()]
	for n in map.neighbors_of(at):
		var nt := map.get_tile(n)
		if nt.city_id == city.id and nt.improvement != "":
			return ""
	return "Must adjoin %s or its development" % city.city_name


## Tiles where the city could put this improvement now, sorted by coordinate.
func improvement_sites(city: City, improvement_id: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if can_afford_improvement(city, improvement_id) != "":
		return out
	for c in map.tiles:
		if can_place_improvement(city, improvement_id, c) == "":
			out.append(c)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	return out


func build_improvement(city: City, improvement_id: String, at: Vector2i) -> bool:
	if can_afford_improvement(city, improvement_id) != "" or can_place_improvement(city, improvement_id, at) != "":
		return false
	_pay(city, data.improvement(improvement_id).get("cost", {}))
	var tile := map.get_tile(at)
	tile.improvement = improvement_id
	tile.owner_id = city.owner_id
	tile.city_id = city.id
	city.built_this_round = true
	return true


## "" when city food + faction treasury cover `cost`, else what is missing.
func _missing_cost(city: City, cost: Dictionary) -> String:
	var faction := get_faction(city.owner_id)
	var short: PackedStringArray = []
	for k in cost:
		var need := float(cost[k])
		var have := 0.0
		if k == "food":
			have = city.food
		elif faction != null:
			have = float(faction.treasury.get(k, 0.0))
		if have < need:
			short.append("%s %d/%d" % [str(k).capitalize(), floori(have), ceili(need)])
	if short.is_empty():
		return ""
	return "Not enough: " + ", ".join(short)


func _pay(city: City, cost: Dictionary) -> void:
	var faction := get_faction(city.owner_id)
	for k in cost:
		if k == "food":
			city.food -= float(cost[k])
		elif faction != null:
			faction.treasury[k] = float(faction.treasury.get(k, 0.0)) - float(cost[k])


## Round flow: end-of-round resolution, then the next round starts with a season flip.
## Faction turns (in Leader-stat order) slot in between from build step 5 onwards.
func end_round() -> void:
	_resolve_end_of_round()
	round_number += 1
	_begin_round()


func _resolve_end_of_round() -> void:
	# Food production and consumption use the season of the round just played.
	# Stamina, morale and rebellion rolls resolve here too (doc section 8).
	for city in cities:
		var report := project_city(city)
		var rebelled := rng.randf() < float(report["rebellion_chance"])
		Economy.apply(data, report, city, get_faction(city.owner_id), rebelled)
	# Build steps 5-6: army condition, supply connectivity, army starvation.


func _begin_round() -> void:
	map.on_season_flip()
	for u in units:
		u.moves_left = unit_max_moves(u)
	for city in cities:
		city.trained_this_round = false
		city.built_this_round = false
	season_changed.emit(season())
