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
## 1-based. Every round is one month; a season is data.rounds_per_season
## months, so a year is 12 rounds.
var round_number: int = 1
var factions: Array[Faction] = []
## Seeded from the map, so the same seed replays the same rebellions.
var rng := RandomNumberGenerator.new()
var cities: Array[City] = []
var units: Array[Unit] = []
var _next_unit_id: int = 0
## What finished in the last end_round, for the HUD: dictionaries
## {"kind": "trained", "unit_id", "city_id"} and
## {"kind": "built", "improvement", "coord", "city_id"} and
## {"kind": "border", "city_id", "radius", "claimed"} when a border grows.
## Also {"kind": "season", "season", "shift"} when the season changes or a
## shifted winter starts early or lingers ("shift" is "", "early" or "late").
var last_round_events: Array = []
## Year -> {"early": bool, "late": bool}; rolled from the map seed, so the
## same map always has the same long winters.
var _winter_rolls: Dictionary = {}


func _init(game_data: GameData, hex_map: HexMap) -> void:
	data = game_data
	map = hex_map
	rng.seed = hex_map.map_seed * 31 + 7


func rounds_per_year() -> int:
	return data.rounds_per_year()


## 0-based month of the year (0 is the first month of spring).
func month() -> int:
	return (round_number - 1) % rounds_per_year()


## Season of the current round, after any early or late winter.
func season() -> String:
	return season_at(round_number)


func year() -> int:
	@warning_ignore("integer_division")
	return (round_number - 1) / rounds_per_year() + 1


## Season of round `r` by the calendar alone, ignoring winter shifts.
func calendar_season_at(r: int) -> String:
	@warning_ignore("integer_division")
	var idx := ((r - 1) % rounds_per_year()) / data.rounds_per_season
	return data.season_order[idx]


## Season of round `r`, including an early or lingering winter.
func season_at(r: int) -> String:
	var shift := season_shift_at(r)
	if shift != "":
		return str(data.winter_shift["season"])
	return calendar_season_at(r)


## "early" when round `r` is the month before winter and winter came early
## that year, "late" when it is the month after winter and winter stayed on,
## otherwise "".
func season_shift_at(r: int) -> String:
	if data.winter_shift.is_empty() or r < 1:
		return ""
	var w_idx := data.season_order.find(str(data.winter_shift["season"]))
	if w_idx < 0:
		return ""
	var per_year := rounds_per_year()
	@warning_ignore("integer_division")
	var y0 := (r - 1) / per_year + 1
	for y in [y0 - 1, y0, y0 + 1]:
		if y < 1:
			continue
		var first: int = (y - 1) * per_year + w_idx * data.rounds_per_season + 1
		var last: int = first + data.rounds_per_season - 1
		var roll := winter_roll(y)
		if r == first - 1 and roll["early"]:
			return "early"
		if r == last + 1 and roll["late"]:
			return "late"
	return ""


## Whether year `y`'s winter starts early and whether it stays late.
## Each year rolls its own generator, so the answer never depends on what
## else happened in the game.
func winter_roll(y: int) -> Dictionary:
	if not _winter_rolls.has(y):
		var r := RandomNumberGenerator.new()
		r.seed = hash([map.map_seed, y, "winter_shift"])
		var early := r.randf() < float(data.winter_shift.get("early_chance", 0.0))
		var late := r.randf() < float(data.winter_shift.get("late_chance", 0.0))
		_winter_rolls[y] = {"early": early, "late": late}
	return _winter_rolls[y]


## Rounds the current season has lasted so far, counting this one (1-based).
func month_of_season() -> int:
	var s := season()
	var n := 1
	while round_number - n >= 1 and season_at(round_number - n) == s:
		n += 1
	return n


func add_faction(display_name: String, race_id: String, color_html: String, is_player: bool) -> Faction:
	var f := Faction.new(factions.size(), display_name, race_id, color_html, is_player)
	factions.append(f)
	return f


func get_faction(id: int) -> Faction:
	if id < 0 or id >= factions.size():
		return null
	return factions[id]


## Found a city at `at` and claim unowned tiles within city_claim_radius
## (the city's starting control range).
func found_city(owner_id: int, at: Vector2i, display_name: String) -> City:
	var city := City.new(cities.size(), display_name, owner_id, at)
	city.stamina = data.condition_value("stamina", "start", 100.0)
	city.morale = data.condition_value("morale", "start", 100.0)
	city.border_radius = int(data.econ("city_claim_radius", 1))
	cities.append(city)
	var centre := map.get_tile(at)
	centre.owner_id = owner_id
	centre.city_id = city.id
	_claim_within(city, city.border_radius)
	centre.improvement = "city"
	return city


# --- Borders (control range): grow with population at high morale, or bought with gold ---

## Claim every unowned tile within `radius` of the city. Tiles another city or
## faction already owns are never taken. Returns how many tiles were claimed.
func _claim_within(city: City, radius: int) -> int:
	var claimed := 0
	for c in Hex.within(city.coord, radius):
		var tile := map.get_tile(c)
		if tile == null or tile.owner_id >= 0:
			continue
		tile.owner_id = city.owner_id
		tile.city_id = city.id
		claimed += 1
	return claimed


## Unowned tiles the city's next ring of border would claim.
func free_tiles_in_next_ring(city: City) -> int:
	var count := 0
	for c in Hex.within(city.coord, city.border_radius + 1):
		var tile := map.get_tile(c)
		if tile != null and tile.owner_id < 0:
			count += 1
	return count


func border_max_radius() -> int:
	return int(data.border_value("max_radius", 5.0))


## True while the city's morale is high enough for growth to push its border out.
func border_morale_ok(city: City) -> bool:
	return city.morale >= data.border_value("high_morale", 120.0)


## Push the border out one ring and claim what is free there. Returns the
## number of tiles claimed, or -1 when the border is already at its maximum.
func grow_border(city: City) -> int:
	if city.border_radius >= border_max_radius():
		return -1
	city.border_radius += 1
	var claimed := _claim_within(city, city.border_radius)
	last_round_events.append({"kind": "border", "city_id": city.id, "radius": city.border_radius, "claimed": claimed})
	return claimed


## Gold for the next ring: base + per_ring x rings added since founding.
func border_buy_cost(city: City) -> float:
	var added := maxi(0, city.border_radius - int(data.econ("city_claim_radius", 1)))
	return data.border_value("buy_gold_base", 40.0) + data.border_value("buy_gold_per_ring", 20.0) * added


## "" when the city can buy its next ring of border now, otherwise why not.
func can_buy_border(city: City) -> String:
	if city.border_radius >= border_max_radius():
		return "Border is at its widest (%d tiles)" % border_max_radius()
	if free_tiles_in_next_ring(city) == 0:
		return "No free land in the next ring"
	return _missing_cost(city, {"gold": border_buy_cost(city)})


## Pay gold and push the border out one ring. Returns false if it can't.
func buy_border(city: City) -> bool:
	if can_buy_border(city) != "":
		return false
	_pay(city, {"gold": border_buy_cost(city)})
	grow_border(city)
	return true


## End of round: people grown while morale was high count toward the next ring.
## Growth at lower morale, and people lost, don't move the border either way.
func _advance_border(city: City, report: Dictionary) -> void:
	var grown := float(report["population_after"]) - float(report["population_before"])
	if grown <= 0.0 or float(report["morale_before"]) < data.border_value("high_morale", 120.0):
		return
	var per_ring := data.border_value("population_per_ring", 2.0)
	if city.border_radius >= border_max_radius():
		city.border_progress = minf(city.border_progress + grown, per_ring)
		return
	city.border_progress += grown
	while city.border_progress >= per_ring and city.border_radius < border_max_radius():
		city.border_progress -= per_ring
		grow_border(city)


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


# --- Units and movement (build step 4: Settlers and Engineers; step 5 adds the rest) ---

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
	if u.job != "":
		return {}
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


# --- Training (doc section 6: one unit at a time per city, over several rounds) ---

## "" when the city can start training this unit type now, otherwise the reason it can't.
func can_train(city: City, type_id: String) -> String:
	var t: Dictionary = data.unit_type(type_id)
	if t.is_empty():
		return "Unknown unit"
	if city.training != "":
		return "Already training %s (%d round%s left)" % [data.unit_name(city.training), city.training_rounds_left, "" if city.training_rounds_left == 1 else "s"]
	var pop_cost := float(t.get("train_population", 0.0))
	var keep := float(t.get("min_city_population_after_training", 1.0))
	if city.population - pop_cost < keep:
		return "Needs population %.0f (has %.1f)" % [pop_cost + keep, city.population]
	return _missing_cost(city, t.get("train_cost", {}))


## Start training: the cost and the people leave the city now, the unit
## appears when train_rounds have passed. Returns false if it can't start.
func start_training(city: City, type_id: String) -> bool:
	if can_train(city, type_id) != "":
		return false
	var t: Dictionary = data.unit_type(type_id)
	_pay(city, t.get("train_cost", {}))
	city.population -= float(t.get("train_population", 0.0))
	city.training = type_id
	city.training_rounds_left = maxi(1, int(t.get("train_rounds", 1)))
	return true


## Rounds a unit type takes to train.
func train_rounds(type_id: String) -> int:
	return maxi(1, int(data.unit_type(type_id).get("train_rounds", 1)))


## The city tile if it is free, otherwise the nearest free walkable tile.
func free_tile_near(at: Vector2i) -> Variant:
	for radius in range(0, 4):
		var ring: Array[Vector2i] = [at]
		if radius > 0:
			ring = Hex.ring(at, radius)
		for c in ring:
			if map.get_tile(c) != null and is_walkable(c) and unit_at(c) == null:
				return c
	return null


## End of round: training counts down, finished units appear.
func _advance_training() -> Array[Unit]:
	var done: Array[Unit] = []
	for city in cities:
		if city.training == "":
			continue
		city.training_rounds_left = maxi(0, city.training_rounds_left - 1)
		if city.training_rounds_left > 0:
			continue
		var spot = free_tile_near(city.coord)
		if spot == null:
			continue  # Waits until a tile frees up.
		var fresh := spawn_unit(city.owner_id, city.training, spot)
		done.append(fresh)
		last_round_events.append({"kind": "trained", "unit_id": fresh.id, "city_id": city.id})
		city.training = ""
	return done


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


# --- City expansion (doc section 6: engineers build over several rounds) ---

## "" when the improvement can go on tile `at` for this city, otherwise the reason it can't.
func can_place_improvement(city: City, improvement_id: String, at: Vector2i) -> String:
	var imp: Dictionary = data.improvement(improvement_id)
	if imp.is_empty():
		return "Unknown improvement"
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


## The faction's city that this tile would belong to, or null. The tile's own
## city comes first, then the nearest city it adjoins the development of.
func improvement_city(owner_id: int, improvement_id: String, at: Vector2i) -> City:
	var best: City = null
	for city in cities:
		if city.owner_id != owner_id or can_place_improvement(city, improvement_id, at) != "":
			continue
		var tile := map.get_tile(at)
		if tile.city_id == city.id:
			return city
		if best == null or Hex.distance(city.coord, at) < Hex.distance(best.coord, at):
			best = city
	return best


## Rounds an improvement takes to build.
func build_rounds(improvement_id: String) -> int:
	return maxi(1, int(data.improvement(improvement_id).get("build_rounds", 1)))


## "" when this unit can start building the improvement where it stands,
## otherwise the reason it can't.
func can_build(u: Unit, improvement_id: String) -> String:
	if not bool(data.unit_type(u.type_id).get("builds", false)):
		return "%s cannot build" % data.unit_name(u.type_id)
	if u.job != "":
		return "Already building a %s" % data.improvement_name(u.job).to_lower()
	var city := improvement_city(u.owner_id, improvement_id, u.coord)
	if city == null:
		var reason := "No city of yours can use this tile"
		var nearest: City = null
		for c in cities:
			if c.owner_id == u.owner_id and (nearest == null or Hex.distance(c.coord, u.coord) < Hex.distance(nearest.coord, u.coord)):
				nearest = c
		if nearest != null:
			reason = can_place_improvement(nearest, improvement_id, u.coord)
		return reason
	return _missing_cost(city, data.improvement(improvement_id).get("cost", {}))


## Start building: pays now, finishes after build_rounds. The engineer is
## busy and can't move until then.
func start_building(u: Unit, improvement_id: String) -> bool:
	if can_build(u, improvement_id) != "":
		return false
	var city := improvement_city(u.owner_id, improvement_id, u.coord)
	_pay(city, data.improvement(improvement_id).get("cost", {}))
	u.job = improvement_id
	u.job_city_id = city.id
	u.job_rounds_left = build_rounds(improvement_id)
	u.moves_left = 0.0
	return true


## Stop work: the engineer is free again; the work and its cost are lost.
func stop_building(u: Unit) -> void:
	u.job = ""
	u.job_city_id = -1
	u.job_rounds_left = 0


## Put a finished improvement on the map and claim the tile for the city.
## No checks or costs: start_building does those.
func place_improvement(city: City, improvement_id: String, at: Vector2i) -> void:
	var tile := map.get_tile(at)
	tile.improvement = improvement_id
	tile.owner_id = city.owner_id
	tile.city_id = city.id


## End of round: work counts down, finished improvements appear.
func _advance_building() -> Array[Vector2i]:
	var done: Array[Vector2i] = []
	for u in units:
		if u.job == "":
			continue
		u.job_rounds_left = maxi(0, u.job_rounds_left - 1)
		if u.job_rounds_left > 0:
			continue
		var city := get_city(u.job_city_id)
		if city != null and map.get_tile(u.coord).improvement == "":
			place_improvement(city, u.job, u.coord)
			done.append(u.coord)
			last_round_events.append({"kind": "built", "improvement": u.job, "coord": u.coord, "city_id": city.id})
		stop_building(u)
	return done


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


## Round flow: end-of-round resolution, then the next round starts (with a
## season flip when the month moves into a new season).
## Faction turns (in Leader-stat order) slot in between from build step 5 onwards.
func end_round() -> void:
	_resolve_end_of_round()
	round_number += 1
	_begin_round()


func _resolve_end_of_round() -> void:
	last_round_events.clear()
	# Food production and consumption use the season of the round just played.
	# Stamina, morale and rebellion rolls resolve here too (doc section 8).
	for city in cities:
		var report := project_city(city)
		var rebelled := rng.randf() < float(report["rebellion_chance"])
		Economy.apply(data, report, city, get_faction(city.owner_id), rebelled)
		_advance_border(city, report)
	_advance_building()
	_advance_training()
	# Build steps 5-6: army condition, supply connectivity, army starvation.


func _begin_round() -> void:
	var now := season()
	var changed := round_number > 1 and season_at(round_number - 1) != now
	var shift := season_shift_at(round_number)
	if changed:
		map.on_season_flip()
	if changed or shift != "":
		last_round_events.append({"kind": "season", "season": now, "shift": shift})
	for u in units:
		u.moves_left = 0.0 if u.job != "" else unit_max_moves(u)
	if changed:
		season_changed.emit(now)
