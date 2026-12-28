## Whole-game simulation state and the round loop (design doc section 2).
## No nodes, no UI: the view listens to signals, and tests or AI-vs-AI runs
## can drive it headless.
extends RefCounted

signal season_changed(season_id: String)
## A tile's terrain changed (engineers cleared a forest); the view rebuilds it.
signal terrain_changed(coord: Vector2i)

const GameData = preload("res://src/sim/game_data.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Hex = preload("res://src/sim/hex.gd")
const Faction = preload("res://src/sim/faction.gd")
const City = preload("res://src/sim/city.gd")
const Economy = preload("res://src/sim/economy.gd")
const Unit = preload("res://src/sim/unit.gd")
const Troop = preload("res://src/sim/troop.gd")
const General = preload("res://src/sim/general.gd")
const Camp = preload("res://src/sim/camp.gd")
const Supply = preload("res://src/sim/supply.gd")
const Battle = preload("res://src/sim/battle.gd")
const Savages = preload("res://src/sim/savages.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Rivals = preload("res://src/sim/rivals.gd")
const Market = preload("res://src/sim/market.gd")
const Trade = preload("res://src/sim/trade.gd")
const Tech = preload("res://src/sim/tech.gd")
const Merchants = preload("res://src/sim/merchants.gd")

## "No tile" for functions that return a coordinate.
const NO_TILE := Vector2i(-99999, -99999)

var data: GameData
var map: HexMap
## The New game choices this game was started with (GameOptions.normalized,
## with the seed used); empty for games started straight from GameSetup.
var game_options: Dictionary = {}
## 1-based. Every round is one month; a season is data.rounds_per_season
## months, so a year is 12 rounds.
var round_number: int = 1
var factions: Array[Faction] = []
## Seeded from the map, so the same seed replays the same rebellions.
var rng := RandomNumberGenerator.new()
var cities: Array[City] = []
var units: Array[Unit] = []
var _next_unit_id: int = 0
var _next_troop_id: int = 0
## Every general in the game (General), waiting in a city or leading an army.
var generals: Array = []
var _next_general_id: int = 0
## Military camps on the map (Camp).
var camps: Array = []
var _next_camp_id: int = 0
## The bounty purse (build step 10, src/sim/bounties.gd): open bounties.
var bounties: Array = []
var _next_bounty_id: int = 0
## The world market (src/sim/market.gd): good -> current price in gold per
## unit; a good at its base price has no entry.
var market_prices: Dictionary = {}
## Moving food and manpower between your cities (src/sim/trade.gd):
## caravans on the road, each {"from", "to", "owner_id", "good", "amount",
## "turns_left", "route_id"}, and standing routes, each {"id", "from", "to",
## "owner_id", "good", "amount", "status"}.
var caravans: Array = []
var trade_routes: Array = []
var next_route_id := 0
## Merchant routes (build step 13, src/sim/merchants.gd): trade carts and
## ships tie a home city to another city for gold each turn.
var merchant_routes: Array = []
var next_merchant_route_id := 0
## How many mercenaries.json company names have been handed out.
var merc_names_used: int = 0
## What finished in the last end_round, for the HUD: dictionaries
## {"kind": "trained", "unit_id", "city_id"} (a civilian on the map) and
## {"kind": "trained", "troop_id", "type_id", "city_id"} (a combat unit in the reserve) and
## {"kind": "built", "improvement", "coord", "city_id"} and
## {"kind": "cleared", "coord", "terrain", "gain"} when engineers clear a forest and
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


## Month of the year as the player sees it: 1 is the first month of spring,
## counting up to 12 (Arlo, Dec 14). Follows the calendar, so an early or late
## winter changes the season shown, not the month number.
func month_of_year() -> int:
	return month() + 1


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
	city.focus = str(data.economy.get("citizens", {}).get("default_focus", "balanced"))
	cities.append(city)
	var centre := map.get_tile(at)
	centre.owner_id = owner_id
	centre.city_id = city.id
	_claim_within(city, city.border_radius)
	centre.improvement = "city"
	sync_citizens(city)
	return city


# --- Borders (control range): grow a tile at a time with population at high morale, or bought with gold ---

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


## Free tiles the border could take next: unowned land next to one of this
## city's tiles, within border_max_radius of its centre.
func border_candidates(city: City) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var seen := {}
	var max_r := border_max_radius()
	for c in Hex.within(city.coord, max_r):
		var tile := map.get_tile(c)
		if tile == null or tile.owner_id >= 0 or seen.has(c):
			continue
		for d in Hex.DIRECTIONS:
			var n := map.get_tile(c + d)
			if n != null and n.city_id == city.id:
				seen[c] = true
				out.append(c)
				break
	return out


## The tile the border takes next: the nearest to the city first, then the one
## the city's focus likes best, ties to the lower coordinate (replays exactly).
## A tile that yields a resource the city has no source of yet (borders.diversity,
## Arlo Dec 17) counts as `reach` tiles nearer. NO_TILE when there is none.
func next_border_tile(city: City) -> Vector2i:
	var missing := missing_resources(city)
	var reach := int(data.economy.get("borders", {}).get("diversity", {}).get("reach", 1))
	var best := NO_TILE
	var best_d := 0
	var best_f := 0
	var best_s := 0.0
	for c in border_candidates(city):
		var fills := _fills_missing(c, missing)
		var d := Hex.distance(c, city.coord) - (reach if fills > 0 else 0)
		var sc := tile_score(city, c)
		var better := best == NO_TILE or d < best_d
		if not better and d == best_d:
			if fills != best_f:
				better = fills > best_f
			elif not is_equal_approx(sc, best_s):
				better = sc > best_s
			else:
				better = c.y < best.y or (c.y == best.y and c.x < best.x)
		if better:
			best = c
			best_d = d
			best_f = fills
			best_s = sc
	return best


## The resources in borders.diversity that none of the city's tiles yields
## (season-neutral), in list order.
func missing_resources(city: City) -> Array:
	var wanted: Array = data.economy.get("borders", {}).get("diversity", {}).get("resources", [])
	var have := {}
	for c in Hex.within(city.coord, border_max_radius()):
		var tile := map.get_tile(c)
		if tile == null or tile.city_id != city.id:
			continue
		var st: Dictionary = tile.neutral_stats(data)
		for k in wanted:
			if float(st.get(k, 0.0)) > 0.0:
				have[k] = true
	return wanted.filter(func(k) -> bool: return not have.has(k))


## How strongly tile `c` fills the missing list: earlier resources count more
## (wood before stone), 0 when it fills none.
func _fills_missing(c: Vector2i, missing: Array) -> int:
	if missing.is_empty():
		return 0
	var st: Dictionary = map.get_tile(c).neutral_stats(data)
	var wanted: Array = data.economy.get("borders", {}).get("diversity", {}).get("resources", [])
	var score := 0
	for k in missing:
		if float(st.get(k, 0.0)) > 0.0:
			score += wanted.size() - wanted.find(k)
	return score


## Arlo, Dec 17: "cheat the starting positions a little to have a source of
## wood and stone near the start". For each resource in economy.json
## start_resources.make with no tile yielding it within radius of `site`, turn
## the nearest open tile (start_resources.from, not the site, not a lair) into
## the listed terrain. Returns the tiles changed. Ties go to the lower coordinate.
func ensure_start_resources(site: Vector2i) -> Array[Vector2i]:
	var cfg: Dictionary = data.economy.get("start_resources", {})
	var radius := int(cfg.get("radius", 2))
	var make: Dictionary = cfg.get("make", {})
	var from: Array = cfg.get("from", ["grassland", "plains"])
	var changed: Array[Vector2i] = []
	var keys: Array = make.keys()
	keys.sort()
	keys.reverse() # wood before stone, so wood gets the nearest spot
	for k in keys:
		var found := false
		for c in Hex.within(site, radius):
			var t := map.get_tile(c)
			if t != null and float(t.neutral_stats(data).get(k, 0.0)) > 0.0:
				found = true
				break
		if found:
			continue
		var best: Variant = null
		var best_d := 1 << 30
		for c in Hex.within(site, radius):
			var t := map.get_tile(c)
			if t == null or c == site or t.savage_spawn or not from.has(t.terrain) or changed.has(c):
				continue
			var d := Hex.distance(c, site)
			if d < best_d or (d == best_d and (c.y < best.y or (c.y == best.y and c.x < best.x))):
				best = c
				best_d = d
		if best != null:
			map.get_tile(best).terrain = str(make[k])
			changed.append(best)
	return changed


## How many free tiles the border could still take (0 = it can't grow).
func free_border_tiles(city: City) -> int:
	return border_candidates(city).size()


func border_max_radius() -> int:
	return int(data.border_value("max_radius", 5.0))


## True while the city's morale is high enough for growth to push its border out.
func border_morale_ok(city: City) -> bool:
	return city.morale >= data.border_value("high_morale", 120.0)


## Push the border out by one tile (Arlo, Dec 14: one hex at a time, not a
## whole ring). Returns 1, or -1 when there is no free tile within reach.
func grow_border(city: City) -> int:
	var c := next_border_tile(city)
	if c == NO_TILE:
		return -1
	var tile := map.get_tile(c)
	tile.owner_id = city.owner_id
	tile.city_id = city.id
	city.border_tiles_added += 1
	city.border_radius = maxi(city.border_radius, Hex.distance(c, city.coord))
	sync_citizens(city)
	last_round_events.append({"kind": "border", "city_id": city.id, "coord": c, "radius": city.border_radius, "claimed": 1})
	return 1


## Gold for the next tile: base + per_hex x tiles added since founding.
func border_buy_cost(city: City) -> float:
	return data.border_value("buy_gold_base", 15.0) + data.border_value("buy_gold_per_hex", 3.0) * city.border_tiles_added


## "" when the city can buy its next tile of border now, otherwise why not.
func can_buy_border(city: City) -> String:
	if free_border_tiles(city) == 0:
		if city.border_radius >= border_max_radius():
			return "Border is at its widest (%d tiles)" % border_max_radius()
		return "No free land next to the border"
	return _missing_cost(city, {"gold": border_buy_cost(city)})


## Pay gold and push the border out one tile. Returns false if it can't.
func buy_border(city: City) -> bool:
	if can_buy_border(city) != "":
		return false
	_pay(city, {"gold": border_buy_cost(city)})
	grow_border(city)
	return true


## End of round: people grown while morale was high count toward the next tile.
## Growth at lower morale, and people lost, don't move the border either way.
func _advance_border(city: City, report: Dictionary) -> void:
	var grown := float(report["population_after"]) - float(report["population_before"])
	if grown <= 0.0 or float(report["morale_before"]) < data.border_value("high_morale", 120.0):
		return
	var per_hex := data.border_value("population_per_hex", 1.0)
	city.border_progress += grown
	while city.border_progress >= per_hex:
		if grow_border(city) < 0:
			city.border_progress = minf(city.border_progress, per_hex)
			return
		city.border_progress -= per_hex


# --- Citizens: one worked tile per whole person (Arlo, Dec 11) ---

## How many citizens the city has to put on tiles (the centre needs none).
func citizen_slots(city: City) -> int:
	return Economy.citizen_slots(city)


## Citizens not working a tile (none are idle while workable tiles are free).
func free_citizens(city: City) -> int:
	return maxi(0, citizen_slots(city) - city.worked.size())


func is_workable(city: City, c: Vector2i) -> bool:
	return Economy.is_workable(data, map, city, c)


## Claimed tiles a citizen could work, worked or not, best first for the city's focus.
func workable_tiles(city: City) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in map.tiles:
		if is_workable(city, c):
			out.append(c)
	_sort_by_score(city, out)
	return out


## Focus ids in economy.json order.
func focus_ids() -> PackedStringArray:
	return PackedStringArray(data.economy.get("citizens", {}).get("focus", {}).keys())


func focus_name(focus_id: String) -> String:
	var f: Dictionary = data.economy.get("citizens", {}).get("focus", {}).get(focus_id, {})
	return str(f.get("name", focus_id.capitalize()))


## How much the city's focus likes tile `c`: season-neutral yields x focus weights.
func tile_score(city: City, c: Vector2i) -> float:
	var weights: Dictionary = data.economy.get("citizens", {}).get("focus", {}).get(city.focus, {})
	var s: Dictionary = map.get_tile(c).neutral_stats(data)
	var score := 0.0
	for k in Economy.YIELD_KEYS:
		score += float(weights.get(k, 1.0)) * float(s[k])
	return score


## Best first; ties go to the lower coordinate so games replay exactly.
func _sort_by_score(city: City, coords: Array[Vector2i]) -> void:
	var scores := {}
	for c in coords:
		scores[c] = tile_score(city, c)
	coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if not is_equal_approx(float(scores[a]), float(scores[b])):
			return float(scores[a]) > float(scores[b])
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)


## Keep the worked list valid: drop tiles the city can no longer work, send the
## people from the worst tiles home when the city has shrunk, and put free
## citizens on the best free tiles for the city's focus. Player choices stay.
func sync_citizens(city: City) -> void:
	var keep: Array[Vector2i] = []
	for c in city.worked:
		if is_workable(city, c) and not keep.has(c):
			keep.append(c)
	var slots := citizen_slots(city)
	if keep.size() > slots:
		var ranked := keep.duplicate()
		_sort_by_score(city, ranked)
		var drop := ranked.slice(slots)
		keep = keep.filter(func(c: Vector2i) -> bool: return not drop.has(c))
	city.worked = keep
	if city.worked.size() < slots:
		for c in workable_tiles(city):
			if city.worked.size() >= slots:
				break
			if not city.worked.has(c):
				city.worked.append(c)


## "" when a citizen can be put on tile `c`, otherwise why not.
func can_work_tile(city: City, c: Vector2i) -> String:
	if c == city.coord:
		return "The city centre is always worked"
	var tile := map.get_tile(c)
	if tile == null or tile.city_id != city.id:
		return "Not %s's land" % city.city_name
	if not is_workable(city, c):
		return "Districts need no workers"
	if city.worked.has(c):
		return "Already worked"
	if citizen_slots(city) == 0:
		return "No citizens"
	return ""


## Put a citizen on tile `c`. With nobody free, the citizen on the worst worked
## tile (for the city's focus) moves over. Returns the tile they left, the
## tile itself when a free citizen took it, or null when it can't be worked.
func work_tile(city: City, c: Vector2i) -> Variant:
	if can_work_tile(city, c) != "":
		return null
	if free_citizens(city) > 0:
		city.worked.append(c)
		return c
	var ranked := city.worked.duplicate()
	_sort_by_score(city, ranked)
	var moved_from: Vector2i = ranked[ranked.size() - 1]
	city.worked.erase(moved_from)
	city.worked.append(c)
	return moved_from


## Take the citizen off tile `c`; they stay idle until given a tile or the
## round ends (idle citizens go to the best free tile at the end of the round).
func stop_working(city: City, c: Vector2i) -> bool:
	if not city.worked.has(c):
		return false
	city.worked.erase(c)
	return true


## Change the city's focus; new citizens follow it. `reassign` also moves
## everybody to the best tiles for it.
func set_city_focus(city: City, focus_id: String, reassign: bool = false) -> bool:
	if not data.economy.get("citizens", {}).get("focus", {}).has(focus_id):
		return false
	city.focus = focus_id
	if reassign:
		reassign_citizens(city)
	return true


## Everybody back on the best tiles for the city's focus.
func reassign_citizens(city: City) -> void:
	city.worked.clear()
	sync_citizens(city)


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
	return Economy.project(data, map, city, season(), tech_mods(city.owner_id))


## Production the city puts into training and building each round.
func production_rate(city: City) -> float:
	return float(Economy.production_rate(data, map, city, null, tech_mods(city.owner_id))["rate"])


## The city's production rate and how it is made up (Economy.production_rate):
## {base, from_population, from_districts, multiplier, rate}.
func production_breakdown(city: City) -> Dictionary:
	return Economy.production_rate(data, map, city, null, tech_mods(city.owner_id))


# --- Tech (build step 13, src/sim/tech.gd and data/techs.json) ---

## A side's summed tech "mod" effects ({} for none / no such side).
func tech_mods(owner_id: int) -> Dictionary:
	var f := get_faction(owner_id)
	return f.tech_mods if f != null else {}


func tech_mod(owner_id: int, key: String) -> float:
	return float(tech_mods(owner_id).get(key, 0.0))


func has_tech(owner_id: int, tech_id: String) -> bool:
	return Tech.has(get_faction(owner_id), tech_id)


## Highest tier `owner_id` may train of a combat unit type (tech raises it).
func best_tier(owner_id: int, type_id: String) -> int:
	var f := get_faction(owner_id)
	var t := data.unlocked_tier()
	if f != null:
		t = maxi(t, int(f.unit_tiers.get(type_id, 1)))
	return mini(t, data.max_tier())


## "" when the side knows the tech a unit type needs, otherwise why not.
func unit_tech_missing(owner_id: int, type_id: String) -> String:
	var req := Tech.unit_requires(self, type_id)
	if req != "" and not has_tech(owner_id, req):
		return "Needs %s research" % Tech.tech_name(self, req)
	return ""


## Rounds to finish `work` more production at the city's current rate.
func rounds_for(city: City, work: float) -> int:
	var rate := production_rate(city) if city != null else 1.0
	if work <= 0.0:
		return 0
	return maxi(1, ceili(work / maxf(rate, 0.001) - 0.0001))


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
	if u.type_id == "army" or u.type_id == "detachment" or u.type_id == "fleet":
		return army_moves(u)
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


## Can a unit of this type enter `c` (ignoring other pieces)? Boats sail the
## open water in their `sails` list and never into a city; everyone else walks
## where is_walkable allows. type_id "" means a walker.
func can_enter(type_id: String, c: Vector2i) -> bool:
	if type_id != "" and data.is_naval_unit(type_id):
		var tile := map.get_tile(c)
		if tile == null or city_at(c) != null:
			return false
		return data.unit_sails(type_id).has(tile.terrain)
	return is_walkable(c)


## Season-adjusted cost of stepping into `c`.
func move_cost(c: Vector2i) -> float:
	return float(map.get_tile(c).stats(data, season())["move_cost"])


## Tiles the unit can reach this round -> movement points left on arrival.
## A step is allowed while the unit has any points left; it costs the tile's
## season-adjusted move cost, and the unit ends on zero if that is more than it has.
## Tiles with another unit on them are blocked (one unit per tile for now).
func reachable(u: Unit) -> Dictionary:
	if u.job != "" or u.type_id == "detachment":
		return {}
	# Who stands where, and the other sides' cities and camps, looked up once
	# (step 12: with rivals on the map, scanning the lists per tile was slow).
	var occupied := {}
	for other in units:
		occupied[other.coord] = true
	var walled := {}
	if u.owner_id >= 0:
		for city in cities:
			if city.owner_id != u.owner_id:
				walled[city.coord] = true
		for camp in camps:
			if camp.owner_id != u.owner_id:
				walled[camp.coord] = true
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
			if (occupied.has(n) and n != u.coord) or walled.has(n) or not can_enter(u.type_id, n):
				continue
			var after := maxf(0.0, left - move_cost(n))
			if not best.has(n) or after > float(best[n]):
				best[n] = after
				if not open.has(n):
					open.append(n)
	best.erase(u.coord)
	return best


## Another faction's city or camp: no one else may walk into it. Armies take
## cities and raid camps by attacking them (build step 7, `attack`).
func blocks(owner_id: int, c: Vector2i) -> bool:
	if owner_id < 0:
		return false
	var city := city_at(c)
	if city != null and city.owner_id != owner_id:
		return true
	var camp := camp_at(c)
	return camp != null and camp.owner_id != owner_id


func move_unit(u: Unit, dest: Vector2i) -> bool:
	var options := reachable(u)
	if not options.has(dest):
		return false
	u.marching = false
	u.laying_road = false
	u.holding = false
	u.coord = dest
	u.moves_left = float(options[dest])
	return true


## `owner_id`'s pieces still waiting for orders this round, for the next-turn
## button's prompt: on the map with moves left, no job, no march or road order,
## not held and not skipped this round. Detachments take no orders. Sorted by id.
func idle_units(owner_id: int) -> Array:
	return units.filter(func(u) -> bool:
		return u.owner_id == owner_id and u.job == "" and u.moves_left > 0.0 and u.type_id != "detachment" \
			and not u.marching and not u.laying_road and not u.holding and u.skipped_round != round_number)


## Leave a piece out of the idle-unit prompt for this round only.
func skip_unit(u: Unit) -> void:
	u.skipped_round = round_number


## Hold a piece where it is (out of the idle-unit prompt) until it gets an order;
## `on` false wakes it.
func hold_unit(u: Unit, on: bool = true) -> void:
	u.holding = on


# --- Training (doc section 6: one unit at a time per city, over several rounds) ---

## Training cost of a unit type at `tier`: train_cost x (1 + cost_growth_per_tier)^(tier - 1).
func train_cost(type_id: String, tier: int = 1) -> Dictionary:
	var base: Dictionary = data.unit_type(type_id).get("train_cost", {})
	var mult := pow(1.0 + data.combat_value("cost_growth_per_tier", 0.5), maxi(0, tier - 1))
	var out := {}
	for k in base:
		out[k] = float(base[k]) * mult
	return out


## "" when the city can start training this unit type now, otherwise the reason it can't.
## `tier` matters for combat units only.
func can_train(city: City, type_id: String, tier: int = 1) -> String:
	var t: Dictionary = data.unit_type(type_id)
	if t.is_empty():
		return "Unknown unit"
	if data.is_combat_unit(type_id):
		if tier < 1 or tier > data.max_tier():
			return "No tier %d" % tier
		if tier > best_tier(city.owner_id, type_id):
			return "Tier %d needs military research" % tier
	elif tier != 1:
		return "%s have no tiers" % data.unit_name(type_id)
	var tech_why := unit_tech_missing(city.owner_id, type_id)
	if tech_why != "":
		return tech_why
	if city.training != "":
		var left := training_rounds_left(city)
		return "Already training %s (%d turn%s left)" % [data.unit_name(city.training), left, "" if left == 1 else "s"]
	if data.is_naval_unit(type_id) and not _has_water_near(city.coord, type_id, 2):
		return "Needs open water within 2 tiles of %s" % city.city_name
	var pop_cost := float(t.get("train_population", 0.0))
	var keep := float(t.get("min_city_population_after_training", 1.0))
	if city.population - pop_cost < keep:
		return "Needs population %.0f (has %.1f)" % [pop_cost + keep, city.population]
	return _missing_cost(city, train_cost(type_id, tier))


## Start training: the cost and the people leave the city now, the unit
## appears when train_rounds have passed. Returns false if it can't start.
func start_training(city: City, type_id: String, tier: int = 1) -> bool:
	if can_train(city, type_id, tier) != "":
		return false
	var t: Dictionary = data.unit_type(type_id)
	_pay(city, train_cost(type_id, tier))
	city.population -= float(t.get("train_population", 0.0))
	city.training = type_id
	city.training_tier = tier
	city.training_progress = 0.0
	sync_citizens(city)
	return true


## Production a unit type needs (higher tiers need more, like their cost).
## Boats need less in a city with a shipyard (merge rule "naval_train_work").
func train_work(type_id: String, tier: int = 1, city: City = null) -> float:
	var mult := pow(1.0 + data.combat_value("cost_growth_per_tier", 0.5), maxi(0, tier - 1))
	if city != null and data.is_naval_unit(type_id):
		var yard := city_merged_building(city, "shipyard")
		if yard != "":
			mult *= float(data.merged_rule(yard).get("naval_train_work", 1.0))
	return maxf(1.0, float(data.unit_type(type_id).get("train_work", 1.0)) * mult)


## Rounds a unit type would take to train in `city` at its current production.
func train_rounds(type_id: String, city: City, tier: int = 1) -> int:
	return rounds_for(city, train_work(type_id, tier, city))


## Rounds until the city's current training finishes (0 when idle).
func training_rounds_left(city: City) -> int:
	if city.training == "":
		return 0
	return rounds_for(city, train_work(city.training, city.training_tier, city) - city.training_progress)


# --- Combat units (build step 5): stats and the city reserve ---

## Full health of a combat unit at a tier: base_health x tier multiplier.
func troop_max_health(type_id: String, tier: int, rank: int = 1) -> float:
	return data.combat_value("base_health", 100.0) * data.tier_multiplier(tier) * rank_multiplier(rank) * float(data.unit_type(type_id).get("health_scale", 1.0))


## Damage of a combat unit at a tier: base_damage x tier multiplier (before the
## step 7 battle multipliers: type, morale, stamina, general, season, luck).
## A unit type's attack (role "attacker") or defense ("defender") multiplier
## (units.json attack / defense, Arlo Dec 17), times the faction's own
## combat_mods for it ({"infantry:attack": 1.1}, left for tech to fill).
func stance_mult(owner_id: int, type_id: String, role: String) -> float:
	var key := "attack" if role == "attacker" else "defense"
	var m := float(data.unit_type(type_id).get(key, 1.0))
	var f := get_faction(owner_id)
	if f != null and not f.combat_mods.is_empty():
		m *= float(f.combat_mods.get("%s:%s" % [type_id, key], 1.0)) * float(f.combat_mods.get(key, 1.0))
	return m


## A unit's hit before morale and the rest, attacking or defending.
func troop_hit(owner_id: int, type_id: String, tier: int, role: String, rank: int = 1) -> float:
	return troop_damage(type_id, tier, rank) * stance_mult(owner_id, type_id, role)


func troop_damage(type_id: String, tier: int, rank: int = 1) -> float:
	return data.combat_value("base_damage", 10.0) * data.tier_multiplier(tier) * rank_multiplier(rank) * float(data.unit_type(type_id).get("damage_scale", 1.0))


## A new combat unit at full health (not placed anywhere yet), at `rank`.
func make_troop(owner_id: int, type_id: String, tier: int = 1, rank: int = 1) -> Troop:
	var t := Troop.new(_next_troop_id, type_id, owner_id, tier)
	_next_troop_id += 1
	t.rank = clampi(rank, 1, max_rank())
	t.xp = rank_xp_total(t.rank)
	t.health = troop_max_health(type_id, tier, t.rank)
	return t


## A troop's full health at its tier and rank.
func troop_full_health(t: Troop) -> float:
	return troop_max_health(t.type_id, t.tier, t.rank)


## "Infantry (tier 1)" for lists; "Infantry (tier 1, rank 4)" once it has risen.
func troop_label(t: Troop) -> String:
	if t.rank > 1:
		return "%s (tier %d, rank %d)" % [data.unit_name(t.type_id), t.tier, t.rank]
	return "%s (tier %d)" % [data.unit_name(t.type_id), t.tier]


## Find a troop in a city's reserve by id, or null.
func reserve_troop(city: City, troop_id: int) -> Troop:
	for t in city.reserve:
		if t.id == troop_id:
			return t
	return null


# --- Generals and armies (build step 5, piece 2; design doc section 11) ---

func general_value(key: String, default: Variant = null) -> Variant:
	return data.generals.get(key, default)


func get_general(id: int) -> General:
	for g in generals:
		if g.id == id:
			return g
	return null


## Generals waiting in a city (not leading an army). Lieutenants wait with
## their chain's head and are not listed (general_chain finds them).
func generals_in(city: City) -> Array:
	return generals.filter(func(g) -> bool: return g.city_id == city.id and g.army_id < 0 and g.superior_id < 0)


func faction_generals(owner_id: int) -> Array:
	return generals.filter(func(g) -> bool: return g.owner_id == owner_id)


## Give a new faction its starting generals (in `capital`) and its hiring pool,
## named in order from the race's general_names.
func setup_generals(faction: Faction, capital: City) -> void:
	var start := int(general_value("start_generals", 1))
	var pool := int(general_value("pool_size", 3))
	for i in start + pool:
		var n := next_general_name(faction)
		if i < start:
			_add_general(faction.id, n, capital)
		else:
			faction.general_pool.append(n)


## The next unused name from the faction's race list ("General N" after it runs out).
func next_general_name(faction: Faction) -> String:
	var names: Array = data.race(faction.race_id).get("general_names", [])
	var i := faction.general_names_used
	faction.general_names_used += 1
	return str(names[i]) if i < names.size() else "General %d" % (i + 1)


func _add_general(owner_id: int, display_name: String, city: City) -> General:
	var g := General.new(_next_general_id, display_name, owner_id)
	_next_general_id += 1
	g.city_id = city.id if city != null else -1
	g.bonus_id = pick_bonus(display_name)
	generals.append(g)
	return g


## Why a hired mercenary company refuses to swap units with your own.
const MERC_RULE := "Mercenaries keep to their own company"


# --- General bonuses and lieutenants (build step 8; design doc section 11) ---

## The bonus type ids in generals.json bonus_types, sorted.
func bonus_ids() -> Array:
	var ids: Array = []
	for k in general_value("bonus_types", {}).keys():
		if not str(k).begins_with("_"):
			ids.append(str(k))
	ids.sort()
	return ids


func bonus_info(bonus_id: String) -> Dictionary:
	var types: Dictionary = general_value("bonus_types", {})
	return types.get(bonus_id, {})


## A general's bonus type, picked from their name (the same name always gets
## the same bonus, and no dice are used).
func pick_bonus(display_name: String) -> String:
	var ids := bonus_ids()
	if ids.is_empty():
		return ""
	var h := 7
	for b in display_name.to_utf8_buffer():
		h = (h * 31 + int(b)) % 1000003
	return ids[h % ids.size()]


## The size of the general's own bonus: per_level x level (0.2 = +20%).
func general_bonus(g: General) -> float:
	return float(bonus_info(g.bonus_id).get("per_level", 0.0)) * g.level


func lieutenant_level() -> int:
	return int(general_value("lieutenant_level", 5))


## The general and their lieutenants down the chain: [g, g's lieutenant, theirs, ...].
func general_chain(g: General) -> Array:
	var out: Array = []
	var at := g
	while at != null and not out.has(at):
		out.append(at)
		at = get_general(at.lieutenant_id) if at.lieutenant_id >= 0 else null
	return out


## The general at the top of g's chain.
func chain_head(g: General) -> General:
	var at := g
	var seen := 0
	while at.superior_id >= 0 and seen < 64:
		var up := get_general(at.superior_id)
		if up == null:
			break
		at = up
		seen += 1
	return at


## The chain member who has room for a lieutenant (at lieutenant_level or
## higher with none yet), or null. Only the last in a chain can have room.
func open_lieutenant_place(g: General) -> General:
	var last: General = general_chain(g).back()
	if last.lieutenant_id < 0 and last.level >= lieutenant_level():
		return last
	return null


## Where g's whole chain is: waiting in city_id, or leading army_id.
func _place_chain(g: General, city_id: int, army_id: int) -> void:
	for m in general_chain(g):
		m.city_id = city_id
		m.army_id = army_id


## Put `lt` (and their own chain) under `boss` as boss's lieutenant.
func _attach_lieutenant(boss: General, lt: General) -> void:
	boss.lieutenant_id = lt.id
	lt.superior_id = boss.id
	_place_chain(lt, boss.city_id, boss.army_id)


## The summed bonus of each type over the army's chain: {"cavalry": 0.2, ...}.
func chain_bonuses(u: Unit) -> Dictionary:
	var out := {}
	var g := army_general(u) if u != null and u.type_id == "army" else null
	if g == null:
		return out
	for m in general_chain(g):
		if m.bonus_id != "":
			out[m.bonus_id] = float(out.get(m.bonus_id, 0.0)) + general_bonus(m)
	return out


## The general multiplier one of the army's units hits with: commander_multiplier
## x (1 + every matching bonus in the chain). role is "attacker" or "defender";
## target_kind is what the attacker struck ("city", "camp", "army", ...).
func general_mult(u: Unit, troop_type: String, role: String, target_kind: String) -> float:
	var base := float(battle_value("commander_multiplier", 1.0))
	var add := 0.0
	var bonuses := chain_bonuses(u)
	for id in bonuses:
		match str(bonus_info(id).get("applies", "")):
			"unit":
				if id == troop_type:
					add += float(bonuses[id])
			"assault":
				if role == "attacker" and (target_kind == "city" or target_kind == "camp"):
					add += float(bonuses[id])
			"defence":
				if role == "defender":
					add += float(bonuses[id])
	return base * (1.0 + add)


## How much the chain's morale bonuses soften battle morale losses and raise gains.
func morale_bonus(u: Unit) -> float:
	var add := 0.0
	var bonuses := chain_bonuses(u)
	for id in bonuses:
		if str(bonus_info(id).get("applies", "")) == "morale":
			add += float(bonuses[id])
	return add


## Add XP (already season-adjusted) to a general: level-ups are reported, and
## reaching lieutenant_level the first time brings a new lieutenant.
func gain_general_xp(g: General, amount: float) -> void:
	g.xp += amount
	while g.level < general_max_level() and g.xp >= general_next_xp(g):
		g.level += 1
		last_round_events.append({"kind": "general_level", "general_id": g.id, "level": g.level})
	_maybe_earn_lieutenant(g)


func _maybe_earn_lieutenant(g: General) -> void:
	if g.earned_lieutenant or g.lieutenant_id >= 0 or g.level < lieutenant_level():
		return
	g.earned_lieutenant = true
	var f := get_faction(g.owner_id)
	var n := next_general_name(f) if f != null else "Lieutenant %d" % (_next_general_id + 1)
	var lt := _add_general(g.owner_id, n, null)
	_attach_lieutenant(g, lt)
	last_round_events.append({"kind": "lieutenant", "general_id": g.id, "lieutenant_id": lt.id})


## The season's XP multiplier (seasons.json xp_gain: x2 in winter).
func xp_multiplier() -> float:
	return data.season_value(season(), "xp_gain", 1.0)


## Debug: raise a general to their next level now.
func debug_level_up(g: General) -> void:
	if g == null or g.level >= general_max_level():
		return
	gain_general_xp(g, maxf(0.0, general_next_xp(g) - g.xp))


## Splitting (Arlo, Dec 12): the army's general's lieutenant leads some of its
## units off as a smaller army on a free tile next to it.
func split_tile(u: Unit) -> Variant:
	for c in Hex.ring(u.coord, 1):
		if map.get_tile(c) != null and is_walkable(c) and unit_at(c) == null and not blocks(u.owner_id, c):
			return c
	return null


func can_split_army(u: Unit, troop_ids: Array) -> String:
	if u == null or u.type_id != "army":
		return "Only an army can split"
	if u.merc_kind != "":
		return "%s: they can't split" % MERC_RULE
	var g := army_general(u)
	var lt := get_general(g.lieutenant_id) if g != null and g.lieutenant_id >= 0 else null
	if lt == null:
		if g != null and g.level < lieutenant_level():
			return "%s gains a lieutenant at level %d" % [g.general_name, lieutenant_level()]
		return "%s has no lieutenant to lead them" % (g.general_name if g != null else "The general")
	if u.job != "":
		return "Busy"
	if troop_ids.is_empty():
		return "Pick at least one unit"
	if troop_ids.size() >= u.troops.size():
		return "Leave at least one unit with %s" % g.general_name
	if troop_ids.size() > army_cap(lt):
		return "%s can lead %d unit%s at level %d" % [lt.general_name, army_cap(lt), "" if army_cap(lt) == 1 else "s", lt.level]
	for id in troop_ids:
		if _army_troop(u, int(id)) == null:
			return "That unit isn't in this army"
	if split_tile(u) == null:
		return "No free tile next to the army"
	return ""


func _army_troop(u: Unit, troop_id: int) -> Troop:
	for t in u.troops:
		if t.id == troop_id:
			return t
	return null


## The units the lieutenant takes by default: about half the army, from the
## end of its list, no more than the lieutenant's cap.
func default_split_troops(u: Unit) -> Array:
	var g := army_general(u)
	var lt := get_general(g.lieutenant_id) if g != null and g.lieutenant_id >= 0 else null
	if lt == null or u.troops.size() < 2:
		return []
	@warning_ignore("integer_division")
	var n := mini(maxi(1, u.troops.size() / 2), army_cap(lt))
	var ids: Array = []
	for i in range(u.troops.size() - n, u.troops.size()):
		ids.append(u.troops[i].id)
	return ids


## The lieutenant (with their own lieutenants) leads troop_ids off as a new
## army; returns it. The rest of the chain's bonus leaves with them.
func split_army(u: Unit, troop_ids: Array) -> Unit:
	if can_split_army(u, troop_ids) != "":
		return null
	var g := army_general(u)
	var lt := get_general(g.lieutenant_id)
	var a := Unit.new(_next_unit_id, "army", u.owner_id, split_tile(u))
	_next_unit_id += 1
	for id in troop_ids:
		var t := _army_troop(u, int(id))
		u.troops.erase(t)
		a.troops.append(t)
	a.morale = u.morale
	a.supply = u.supply
	a.moves_left = minf(u.moves_left, army_moves(a))
	u.moves_left = minf(u.moves_left, army_moves(u))
	g.lieutenant_id = -1
	lt.superior_id = -1
	a.general_id = lt.id
	_place_chain(lt, -1, a.id)
	units.append(a)
	return a


## Your armies next to `u` that it could join.
func join_targets(u: Unit) -> Array:
	var out: Array = []
	if u == null or u.type_id != "army":
		return out
	for c in Hex.ring(u.coord, 1):
		var other := unit_at(c)
		if other != null and other != u and other.type_id == "army" and other.owner_id == u.owner_id and other.merc_kind == "" and u.merc_kind == "":
			out.append(other)
	return out


func can_join_army(u: Unit, into: Unit) -> String:
	if u == null or into == null or u.type_id != "army" or into.type_id != "army" or u.owner_id != into.owner_id or u == into:
		return "Pick another of your armies"
	if u.merc_kind != "" or into.merc_kind != "":
		return MERC_RULE
	if Hex.distance(u.coord, into.coord) != 1:
		return "The armies must stand next to each other"
	if u.job != "" or into.job != "":
		return "Busy"
	if u.moves_left <= 0.0:
		return "No moves left this turn"
	var g := army_general(into)
	if g == null:
		return "That army has no general"
	if into.troops.size() + u.troops.size() > army_cap(g):
		return "%s can lead %d units at level %d (%d there, %d joining)" % [g.general_name, army_cap(g), g.level, into.troops.size(), u.troops.size()]
	return ""


## What happens to u's general when u joins `into`: they become a lieutenant
## if the chain has room, otherwise they go home. One short sentence.
func join_outcome(u: Unit, into: Unit) -> String:
	var ug := army_general(u)
	var g := army_general(into)
	if ug == null or g == null:
		return ""
	var place := open_lieutenant_place(g)
	if place != null:
		return "%s becomes %s's lieutenant" % [ug.general_name, place.general_name]
	var home := _nearest_city(u.owner_id, u.coord)
	return "%s goes home to %s (no room for another lieutenant)" % [ug.general_name, home.city_name] if home != null \
		else "%s has nowhere to go (no room for another lieutenant)" % ug.general_name


func _nearest_city(owner_id: int, at: Vector2i) -> City:
	var home: City = null
	for city in cities:
		if city.owner_id == owner_id and (home == null or Hex.distance(city.coord, at) < Hex.distance(home.coord, at)):
			home = city
	return home


## Army u joins `into`: its units march in, morale evens out by unit count,
## and its general (with their lieutenants) fills the chain's open place or
## goes home.
func join_army(u: Unit, into: Unit) -> bool:
	if can_join_army(u, into) != "":
		return false
	var ug := army_general(u)
	var g := army_general(into)
	var total := into.troops.size() + u.troops.size()
	if total > 0:
		into.morale = (into.morale * into.troops.size() + u.morale * u.troops.size()) / total
	into.troops.append_array(u.troops)
	u.troops.clear()
	into.moves_left = minf(into.moves_left, army_moves(into))
	if ug != null:
		var place := open_lieutenant_place(g)
		if place != null:
			_attach_lieutenant(place, ug)
		else:
			var home := _nearest_city(u.owner_id, u.coord)
			_place_chain(ug, home.id if home != null else -1, -1)
	remove_unit(u)
	return true


## Generals waiting in the army's city who could fill its chain's open place.
func can_appoint_lieutenant(u: Unit, general_id: int) -> String:
	if u != null and u.merc_kind != "":
		return MERC_RULE
	var city := army_city(u)
	if city == null:
		return "The army must be in or next to one of your cities"
	var g := army_general(u)
	var cand := get_general(general_id)
	if g == null or cand == null or not generals_in(city).has(cand):
		return "That general isn't waiting in %s" % city.city_name
	var place := open_lieutenant_place(g)
	if place == null:
		var last: General = general_chain(g).back()
		if last.lieutenant_id < 0:
			return "%s has room for a lieutenant at level %d" % [last.general_name, lieutenant_level()]
		return "No room for another lieutenant"
	return ""


func appoint_lieutenant(u: Unit, general_id: int) -> bool:
	if can_appoint_lieutenant(u, general_id) != "":
		return false
	_attach_lieutenant(open_lieutenant_place(army_general(u)), get_general(general_id))
	return true


# --- Unit veterancy (build step 8; design doc section 10) ---

func veterancy() -> Dictionary:
	return data.combat.get("veterancy", {})


## Ranks (Arlo, Dec 19: "Each unit should rank 1-12 so a tier 1 unit at rank 8
## should be an equal to a tier 2"): XP raises a unit's rank, and each rank
## multiplies its health and damage by (1 + rank_growth).
func max_rank() -> int:
	return maxi(1, int(veterancy().get("max_rank", 12)))


## (1 + rank_growth)^(rank - 1): 1 at rank 1, about 1.5 at rank 8.
func rank_multiplier(rank: int) -> float:
	return pow(1.0 + float(veterancy().get("rank_growth", 0.06)), clampi(rank, 1, max_rank()) - 1)


## Total XP a unit needs to be `rank` (0 for rank 1).
func rank_xp_total(rank: int) -> float:
	var need: Array = veterancy().get("rank_xp", [])
	var i := clampi(rank, 1, max_rank()) - 2
	return float(need[i]) if i >= 0 and i < need.size() else 0.0


## XP a unit needs for its next rank, or -1 at the top.
func troop_next_xp(t: Troop) -> float:
	if t.rank >= max_rank():
		return -1.0
	return rank_xp_total(t.rank + 1)


## Add XP (already season-adjusted); the unit rises as many ranks as it has
## earned, keeping its share of health. True when it rose.
func gain_troop_xp(t: Troop, amount: float, cap_rank: int = -1) -> bool:
	var top := max_rank() if cap_rank < 1 else mini(cap_rank, max_rank())
	if cap_rank >= 1:
		# Drill (training grounds) stops at its cap: XP past it waits for battle.
		amount = minf(amount, maxf(0.0, rank_xp_total(top) - t.xp))
	t.xp += amount
	var rose := false
	while t.rank < top and troop_next_xp(t) >= 0.0 and t.xp >= troop_next_xp(t) - 0.0001:
		var share := t.health / troop_full_health(t)
		t.rank += 1
		t.health = share * troop_full_health(t)
		rose = true
	return rose


## The rank units trained in `city` start at: its best training grounds'
## start_rank (a War college's when merged), plus the side's start_rank techs.
func start_rank(city: City) -> int:
	return clampi(int(city_drill(city).get("start_rank", 1)) + int(tech_mod(city.owner_id, "start_rank")), 1, max_rank())


## The best drill of a city's training grounds ({} when it has none):
## {start_rank, xp, max_rank}.
func city_drill(city: City) -> Dictionary:
	var best := {}
	for c in Economy.owned_tiles(map, city):
		var tile = map.tiles[c]
		if tile.city_id != city.id or tile.improvement == "" or tile.improvement == "city":
			continue
		var drill: Dictionary = data.improvement(tile.improvement).get("drill", {})
		if drill.is_empty():
			continue
		if tile.merged != "":
			drill = data.merged_rule(tile.merged).get("drill", drill)
		if best.is_empty() or int(drill.get("max_rank", 1)) > int(best.get("max_rank", 1)):
			best = drill
	return best


## End of round: every unit in the reserve of a city with training grounds
## drills (gains its xp, up to its max_rank). Returns how many rose a rank.
func _advance_drill() -> int:
	var rose := 0
	for city in cities:
		if city.reserve.is_empty():
			continue
		var drill := city_drill(city)
		if drill.is_empty():
			continue
		for t in city.reserve:
			if gain_troop_xp(t, float(drill.get("xp", 0.0)) * (1.0 + tech_mod(city.owner_id, "xp")), int(drill.get("max_rank", 1))):
				rose += 1
				last_round_events.append({"kind": "drilled", "city_id": city.id, "troop_id": t.id, "rank": t.rank})
	return rose


func general_max_level() -> int:
	return maxi(1, (general_value("level_xp", [0]) as Array).size())


## XP needed for the general's next level, or -1 at max level.
func general_next_xp(g: General) -> float:
	var lx: Array = general_value("level_xp", [0])
	return float(lx[g.level]) if g.level < lx.size() else -1.0


## How many units the general's army may hold: 2 at level 1, +1 a level, 6 at most.
func army_cap(g: General) -> int:
	var size: Dictionary = general_value("army_size", {})
	var cap := int(size.get("at_level_1", 2)) + int(size.get("per_level", 1)) * (g.level - 1)
	return mini(cap, int(size.get("max", 6)))


func hire_cost() -> Dictionary:
	return general_value("hire_cost", {"gold": 60})


func can_hire_general(city: City) -> String:
	var f := get_faction(city.owner_id)
	if f == null or f.general_pool.is_empty():
		return "No generals left to hire (more join the pool each spring)"
	return _missing_cost(city, hire_cost())


## Hire the next general from the pool; they wait in `city`.
func hire_general(city: City) -> General:
	if can_hire_general(city) != "":
		return null
	_pay(city, hire_cost())
	var f := get_faction(city.owner_id)
	var n: String = f.general_pool.pop_front()
	return _add_general(city.owner_id, n, city)


## Armies move at their slowest unit's speed.
func army_moves(u: Unit) -> float:
	if u.troops.is_empty():
		return 0.0
	var best := INF
	for t in u.troops:
		best = minf(best, float(data.unit_type(t.type_id).get("moves", 1.0)))
	return best


## The faction's city an army can swap units with: the one it stands on, or one next to it.
func army_city(u: Unit) -> City:
	var best: City = null
	for city in cities:
		if city.owner_id != u.owner_id:
			continue
		var d := Hex.distance(city.coord, u.coord)
		if d <= 1 and (best == null or d < Hex.distance(best.coord, u.coord)):
			best = city
	return best


## Display name of a map piece: "Aldric Vane's army", or the unit type's name.
func unit_label(u: Unit) -> String:
	if u.merc_name != "":
		return u.merc_name
	if u.band_kind != "":
		return Savages.band_name(self, u)
	if u.type_id == "army":
		var g := army_general(u)
		return ("%s's army" % g.general_name) if g != null else "Army"
	if u.type_id == "fleet":
		var home := get_city(u.home_city_id)
		return ("%s fleet" % home.city_name) if home != null else str(data.fleet.get("name", "War fleet"))
	if u.type_id == "transport" and u.general_id >= 0:
		var g := army_general(u)
		return "Transport with %s" % (("%s's army" % g.general_name) if g != null else "an army")
	if u.type_id == "detachment":
		var target := get_unit(u.target_id)
		if target != null:
			return "Reinforcements for %s" % unit_label(target)
		var camp := get_camp(u.target_camp_id)
		if camp != null and camp.owner_id == u.owner_id:
			return "Reinforcements for %s" % camp.camp_name
		var home := get_city(u.home_city_id)
		return ("Reinforcements going home to %s" % home.city_name) if home != null else "Reinforcements"
	return data.unit_name(u.type_id)


func army_general(u: Unit) -> General:
	return get_general(u.general_id)


func army_room(u: Unit) -> int:
	var g := army_general(u)
	return (army_cap(g) if g != null else 0) - u.troops.size()


## Where a new army from `city` would stand: the city tile, or a free tile next to it.
func army_spawn_tile(city: City) -> Variant:
	if unit_at(city.coord) == null:
		return city.coord
	for c in Hex.ring(city.coord, 1):
		if map.get_tile(c) != null and is_walkable(c) and unit_at(c) == null:
			return c
	return null


func can_form_army(city: City, general_id: int, troop_ids: Array) -> String:
	var g := get_general(general_id)
	if g == null or g.city_id != city.id or g.army_id >= 0:
		return "That general isn't waiting in %s" % city.city_name
	if troop_ids.is_empty():
		return "The reserve is empty: train units in the Military tab first"
	if troop_ids.size() > army_cap(g):
		return "%s can lead %d units at level %d" % [g.general_name, army_cap(g), g.level]
	for id in troop_ids:
		if reserve_troop(city, int(id)) == null:
			return "That unit isn't in %s's reserve" % city.city_name
	if army_spawn_tile(city) == null:
		return "No free tile in or next to %s for the army" % city.city_name
	return ""


## The general leads the chosen reserve units out as an army.
func form_army(city: City, general_id: int, troop_ids: Array) -> Unit:
	if can_form_army(city, general_id, troop_ids) != "":
		return null
	var g := get_general(general_id)
	var u := Unit.new(_next_unit_id, "army", city.owner_id, army_spawn_tile(city))
	_next_unit_id += 1
	u.general_id = g.id
	for id in troop_ids:
		var t := reserve_troop(city, int(id))
		city.reserve.erase(t)
		u.troops.append(t)
	u.moves_left = army_moves(u)
	units.append(u)
	_place_chain(g, -1, u.id)
	return u


## The reserve units of `city` that fill an army for this general, in reserve order.
func default_army_troops(city: City, g: General) -> Array:
	var ids: Array = []
	for t in city.reserve:
		if ids.size() >= army_cap(g):
			break
		ids.append(t.id)
	return ids


func can_add_to_army(u: Unit, troop_id: int) -> String:
	if u != null and u.merc_kind != "":
		return MERC_RULE
	var city := army_city(u)
	if city == null:
		return "The army must be in or next to one of your cities"
	if reserve_troop(city, troop_id) == null:
		return "That unit isn't in %s's reserve" % city.city_name
	if army_room(u) <= 0:
		var g := army_general(u)
		return "%s can lead %d units at level %d" % [g.general_name, army_cap(g), g.level]
	return ""


## Take a unit from the nearby city's reserve into the army. The army keeps the
## moves it has left, cut to the new unit's speed if that is slower.
func add_to_army(u: Unit, troop_id: int) -> bool:
	if can_add_to_army(u, troop_id) != "":
		return false
	var city := army_city(u)
	var t := reserve_troop(city, troop_id)
	city.reserve.erase(t)
	u.troops.append(t)
	u.moves_left = minf(u.moves_left, army_moves(u))
	return true


func can_return_to_reserve(u: Unit, troop_id: int) -> String:
	if u != null and u.merc_kind != "":
		return MERC_RULE
	if army_city(u) == null:
		return "The army must be in or next to one of your cities"
	if u.troops.size() <= 1:
		return "An army needs at least one unit: disband it instead"
	for t in u.troops:
		if t.id == troop_id:
			return ""
	return "That unit isn't in this army"


## Send one of the army's units back to the nearby city's reserve.
func return_to_reserve(u: Unit, troop_id: int) -> bool:
	if can_return_to_reserve(u, troop_id) != "":
		return false
	for t in u.troops:
		if t.id == troop_id:
			u.troops.erase(t)
			army_city(u).reserve.append(t)
			return true
	return false


func can_disband_army(u: Unit) -> String:
	if u != null and u.merc_kind != "":
		return "Mercenaries aren't yours to disband: dismiss them instead"
	if army_city(u) == null:
		return "The army must be in or next to one of your cities"
	return ""


## All the army's units go back to the nearby city's reserve and the general waits there.
func disband_army(u: Unit) -> bool:
	if can_disband_army(u) != "":
		return false
	var city := army_city(u)
	city.reserve.append_array(u.troops)
	u.troops.clear()
	var g := army_general(u)
	if g != null:
		_place_chain(g, city.id, -1)
	remove_unit(u)
	return true


# --- Pathfinding ---

## Cheapest walkable route from `from` to `to` (both included), using
## season-adjusted move costs. Tiles with other pieces on them are blocked,
## except the goal itself and tiles in `allow`. Empty when there is no route.
## `type_id` picks who travels: boats keep to water (can_enter); "" walks.
func find_path(from: Vector2i, to: Vector2i, allow: Array = [], owner_id: int = -1, type_id: String = "") -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if map.get_tile(to) == null or not can_enter(type_id, to) or blocks(owner_id, to):
		return out
	if from == to:
		out.append(from)
		return out
	# A* with a binary heap. Ties go to the tile that joined the open list first
	# (same picks as the old linear scan, so routes didn't change); tile checks
	# are cached per call. Fast enough for hover previews on the 156 x 107 map.
	var occupied := {}
	for u in units:
		occupied[u.coord] = true
	var step_cost := {}  # coord -> move cost, or -1.0 when it can't be entered
	var cost := {from: 0.0}
	var came := {}
	var in_open := {from: 0}  # coord -> order it joined the open list
	var joined := 1
	var heap: Array = [[float(Hex.distance(from, to)), 0, from]]
	while not heap.is_empty():
		var item: Array = _path_heap_pop(heap)
		var c: Vector2i = item[2]
		if not in_open.has(c) or int(in_open[c]) != int(item[1]) or float(item[0]) != float(cost[c]) + float(Hex.distance(c, to)):
			continue  # stale entry
		in_open.erase(c)
		if c == to:
			break
		for n in map.neighbors_of(c):
			var sc: float
			if step_cost.has(n):
				sc = step_cost[n]
			else:
				sc = move_cost(n) if can_enter(type_id, n) and not blocks(owner_id, n) else -1.0
				step_cost[n] = sc
			if sc < 0.0:
				continue
			if n != to and occupied.has(n) and not allow.has(n):
				continue
			var g := float(cost[c]) + sc
			if not cost.has(n) or g < float(cost[n]):
				cost[n] = g
				came[n] = c
				if not in_open.has(n):
					in_open[n] = joined
					joined += 1
				_path_heap_push(heap, [g + float(Hex.distance(n, to)), int(in_open[n]), n])
	if not came.has(to):
		return out
	var c2: Vector2i = to
	while c2 != from:
		out.push_front(c2)
		c2 = came[c2]
	out.push_front(from)
	return out


static func _path_less(a: Array, b: Array) -> bool:
	if float(a[0]) != float(b[0]):
		return float(a[0]) < float(b[0])
	return int(a[1]) < int(b[1])


static func _path_heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		@warning_ignore("integer_division")
		var parent := (i - 1) / 2
		if not _path_less(heap[i], heap[parent]):
			break
		var tmp: Array = heap[i]
		heap[i] = heap[parent]
		heap[parent] = tmp
		i = parent


static func _path_heap_pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last: Array = heap.pop_back()
	if heap.is_empty():
		return top
	heap[0] = last
	var i := 0
	while true:
		var l := 2 * i + 1
		var r := l + 1
		var smallest := i
		if l < heap.size() and _path_less(heap[l], heap[smallest]):
			smallest = l
		if r < heap.size() and _path_less(heap[r], heap[smallest]):
			smallest = r
		if smallest == i:
			break
		var tmp: Array = heap[i]
		heap[i] = heap[smallest]
		heap[smallest] = tmp
		i = smallest
	return top


## Rounds a piece with `moves` points a round needs to walk `path` (step rule
## as in reachable: a step is allowed while any points are left).
func path_rounds(path: Array, moves: float) -> int:
	if path.size() <= 1 or moves <= 0.0:
		return 0
	var rounds := 1
	var left := moves
	for i in range(1, path.size()):
		if left <= 0.0:
			rounds += 1
			left = moves
		left -= move_cost(path[i])
	return rounds


# --- March orders (build step 5, piece 5) ---

## The route a piece would march to `dest`, start included; empty when it
## can't get there (blocked, enemy city or camp, or another piece on `dest`).
func march_path(u: Unit, dest: Vector2i) -> Array[Vector2i]:
	var none: Array[Vector2i] = []
	if dest == u.coord or (unit_at(dest) != null) or u.type_id == "detachment" or u.job != "":
		return none
	return find_path(u.coord, dest, [], u.owner_id, u.type_id)


## For each tile of `path`, the round the piece gets there: 1 is this round
## (with the moves it has left), 2 the next, and so on. Index 0 (the start) is 0.
func march_schedule(u: Unit, path: Array) -> Array[int]:
	var out: Array[int] = []
	if path.is_empty():
		return out
	out.append(0)
	var full := unit_max_moves(u)
	var left := u.moves_left
	var round_n := 1
	for i in range(1, path.size()):
		if left <= 0.0:
			round_n += 1
			left = full
		left -= move_cost(path[i])
		out.append(round_n)
	return out


func can_march(u: Unit, dest: Vector2i) -> String:
	if u.type_id == "detachment":
		return "Reinforcements march on their own"
	if u.job != "":
		return "Busy: %s" % job_label(u)
	if blocks(u.owner_id, dest):
		return "Can't march into another faction's city or camp: right-click it when next to it to attack"
	if unit_at(dest) != null:
		return "Another piece stands there"
	if march_path(u, dest).is_empty():
		return "No way through"
	return ""


## Give a march order: the piece sets off now with the moves it has left and
## carries on at the start of each round until it arrives.
func order_march(u: Unit, dest: Vector2i) -> bool:
	if can_march(u, dest) != "":
		return false
	u.marching = true
	u.laying_road = false
	u.holding = false
	u.march_to = dest
	_step_march(u)
	return true


func cancel_march(u: Unit) -> void:
	u.marching = false
	u.attack_moving = false


# --- Attack move (Arlo, Dec 17) ---

## "" when the army can be ordered to march on `target` and attack it when it
## gets there, otherwise why not. A target in reach this turn is a plain
## attack instead.
func can_attack_move(u: Unit, target: Vector2i) -> String:
	if u == null or u.type_id != "army":
		return "Only an army led by a general can attack"
	if u.troops.is_empty():
		return "The army has no units"
	if not is_enemy_target(u.owner_id, target):
		return "Nothing of the enemy's there"
	if u.job != "":
		return "Busy"
	if _approach_tile(u, target) == null:
		return "No way to get next to it"
	return ""


## The free tile next to `target` the army can reach soonest, or null.
func _approach_tile(u: Unit, target: Vector2i) -> Variant:
	if Hex.distance(u.coord, target) == 1:
		return u.coord
	var best: Variant = null
	var best_len := 1 << 30
	for c in Hex.ring(target, 1):
		if not is_walkable(c) or blocks(u.owner_id, c) or (unit_at(c) != null and c != u.coord):
			continue
		var path := find_path(u.coord, c, [], u.owner_id, u.type_id)
		if path.is_empty():
			continue
		var cost := 0.0
		for i in range(1, path.size()):
			cost += move_cost(path[i])
		var n := roundi(cost * 100.0)
		if n < best_len or (n == best_len and (c.y < best.y or (c.y == best.y and c.x < best.x))):
			best = c
			best_len = n
	return best


## March on `target` and attack it on getting there (this turn if the moves
## allow, otherwise at the start of the turn it arrives). False when it can't.
func order_attack_move(u: Unit, target: Vector2i) -> bool:
	if can_attack_move(u, target) != "":
		return false
	var piece := unit_at(target)
	u.attack_moving = true
	u.attack_to = target
	u.attack_unit_id = piece.id if piece != null and piece.owner_id != u.owner_id and city_at(target) == null and camp_at(target) == null else -1
	u.laying_road = false
	u.holding = false
	_step_attack_move(u)
	return true


## One step of an attack move: follow the target if it moved, attack it when
## in reach, otherwise march on toward it.
func _step_attack_move(u: Unit) -> void:
	if u.attack_unit_id >= 0:
		var piece := get_unit(u.attack_unit_id)
		if piece == null or piece.owner_id == u.owner_id:
			u.attack_moving = false
			u.marching = false
			last_round_events.append({"kind": "attack_move_gone", "unit_id": u.id})
			return
		u.attack_to = piece.coord
	if not is_enemy_target(u.owner_id, u.attack_to):
		u.attack_moving = false
		u.marching = false
		last_round_events.append({"kind": "attack_move_gone", "unit_id": u.id})
		return
	if can_attack(u, u.attack_to) == "":
		_attack_move_strike(u)
		return
	var step: Variant = _approach_tile(u, u.attack_to)
	if step == null:
		u.attack_moving = false
		u.marching = false
		last_round_events.append({"kind": "march_blocked", "unit_id": u.id})
		return
	if step != u.coord:
		u.marching = true
		u.march_to = step
		_step_march(u)
	if u.attack_moving and get_unit(u.id) != null and can_attack(u, u.attack_to) == "":
		_attack_move_strike(u)


func _attack_move_strike(u: Unit) -> void:
	var target := u.attack_to
	u.attack_moving = false
	u.marching = false
	var report := attack(u, target)
	if not report.is_empty():
		last_round_events.append({"kind": "attack_move_battle", "unit_id": u.id, "owner_id": u.owner_id, "report": report})


## Rounds to wait for a piece to reach the end of `path`: marching pieces
## move at the start of each round, so a tile scheduled for round k is reached
## after k - 1 round ends (at least 1 for a tile reached later this round).
func rounds_to_reach(sched: Array) -> int:
	if sched.is_empty():
		return 0
	return maxi(1, int(sched[-1]) - 1)


## Rounds a marching piece still needs to arrive.
func march_rounds_left(u: Unit) -> int:
	if not u.marching:
		return 0
	return rounds_to_reach(march_schedule(u, march_path(u, u.march_to)))


func _step_march(u: Unit) -> void:
	var path := march_path(u, u.march_to)
	if path.is_empty():
		if u.coord != u.march_to:
			last_round_events.append({"kind": "march_blocked", "unit_id": u.id})
		u.marching = false
		return
	var i := 1
	while i < path.size() and u.moves_left > 0.0:
		u.moves_left = maxf(0.0, u.moves_left - move_cost(path[i]))
		u.coord = path[i]
		i += 1
	if u.coord == u.march_to:
		u.marching = false
		last_round_events.append({"kind": "march_done", "unit_id": u.id})


# --- Navy (build step 13, Arlo Dec 19: melee ships, ranged ships, transports) ---
# War fleets are map pieces (type_id "fleet") holding warships as troops; a
# city puts each new warship to sea as its own fleet, and fleets side by side
# join up to units.json fleet.max_ships. A transport carries one army: the army
# boards from the shore next to it (its general and units go aboard, the army
# leaves the map) and lands on a free land tile next to the transport.

func fleet_room(u: Unit) -> int:
	return data.fleet_max_ships() - u.troops.size()


## Your fleets on or next to `u` it could join.
func fleet_join_targets(u: Unit) -> Array:
	return units.filter(func(o) -> bool:
		return o != u and o.type_id == "fleet" and o.owner_id == u.owner_id and Hex.distance(o.coord, u.coord) <= 1)


func can_join_fleet(u: Unit, into: Unit) -> String:
	if u == null or into == null or u.type_id != "fleet" or into.type_id != "fleet" or u == into:
		return "Only war fleets join up"
	if u.owner_id != into.owner_id:
		return "Not your fleet"
	if Hex.distance(u.coord, into.coord) > 1:
		return "Sail next to it first"
	if u.moves_left <= 0.0:
		return "No moves left this turn"
	if fleet_room(into) < u.troops.size():
		return "%s has room for %d more ship%s" % [unit_label(into), fleet_room(into), "" if fleet_room(into) == 1 else "s"]
	return ""


## Move every ship of `u` into `into`; `u` leaves the map.
func join_fleet(u: Unit, into: Unit) -> bool:
	if can_join_fleet(u, into) != "":
		return false
	into.troops.append_array(u.troops)
	into.moves_left = minf(into.moves_left, u.moves_left)
	into.morale = (into.morale + u.morale) * 0.5
	u.troops = []
	remove_unit(u)
	return true


## Can this piece carry an army (units.json carries_army)?
func is_transport(u: Unit) -> bool:
	return u != null and bool(data.unit_type(u.type_id).get("carries_army", false))


func carries_army(u: Unit) -> bool:
	return is_transport(u) and u.general_id >= 0


## Your empty transports next to `army` it could board.
func board_targets(army: Unit) -> Array:
	return units.filter(func(o) -> bool:
		return is_transport(o) and o.owner_id == army.owner_id and not carries_army(o) and Hex.distance(o.coord, army.coord) == 1)


func can_board(army: Unit, transport: Unit) -> String:
	if army == null or army.type_id != "army":
		return "Only an army can go aboard"
	if army.merc_kind != "":
		return MERC_RULE
	if not is_transport(transport) or transport.owner_id != army.owner_id:
		return "Needs one of your transports"
	if carries_army(transport):
		return "The transport already carries an army"
	if Hex.distance(army.coord, transport.coord) != 1:
		return "Move the army next to the transport first"
	if army.job != "" or army.laying_road:
		return "Busy"
	if army.moves_left <= 0.0:
		return "No moves left this turn"
	return ""


## The army goes aboard: its general (with lieutenants), units and morale move
## into the transport and the army leaves the map. Reinforcements on their way
## to it turn for home.
func board(army: Unit, transport: Unit) -> bool:
	if can_board(army, transport) != "":
		return false
	var g := army_general(army)
	transport.general_id = army.general_id
	transport.troops = army.troops
	transport.morale = army.morale
	if g != null:
		_place_chain(g, -1, transport.id)
	army.troops = []
	army.marching = false
	remove_unit(army)
	for d in units:
		if d.type_id == "detachment" and d.target_id == army.id:
			d.target_id = -1
	return true


## Free land tiles next to the transport where its army could land.
func landing_tiles(transport: Unit) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in Hex.ring(transport.coord, 1):
		if map.get_tile(c) != null and is_walkable(c) and unit_at(c) == null and not blocks(transport.owner_id, c):
			out.append(c)
	return out


func can_land(transport: Unit, at: Vector2i) -> String:
	if not carries_army(transport):
		return "No army aboard"
	if transport.job != "":
		return "Busy"
	if not landing_tiles(transport).has(at):
		return "Land next to the transport, on free open ground"
	return ""


## The army steps ashore at `at` (moves spent for the turn). Returns it, or null.
func land_army(transport: Unit, at: Vector2i) -> Unit:
	if can_land(transport, at) != "":
		return null
	var army := spawn_unit(transport.owner_id, "army", at)
	army.general_id = transport.general_id
	army.troops = transport.troops
	army.morale = transport.morale
	army.moves_left = 0.0
	var g := army_general(army)
	if g != null:
		_place_chain(g, -1, army.id)
	transport.troops = []
	transport.general_id = -1
	return army


## A beaten piece leaves the map. A transport sinks with its army: the units
## are lost and the general goes home (as when an army is destroyed).
func _sink(piece: Unit, report: Dictionary = {}) -> void:
	if carries_army(piece):
		report["sunk_units"] = piece.troops.size()
		piece.troops = []
		_break_up_army(piece)
		return
	remove_unit(piece)


# --- Supply network and roads (build step 6, src/sim/supply.gd) ---

func supply_network(owner_id: int) -> Dictionary:
	return Supply.network(self, owner_id)


## Tiles the faction supplies: coord -> true (a city or connected camp reaches
## it) or false (only a cut-off camp's store does).
func supply_zone(owner_id: int, net: Variant = null) -> Dictionary:
	return Supply.zone(self, owner_id, net if net != null else Supply.network(self, owner_id))


## True when one of the faction's cities or connected camps supplies `c`.
func in_supply(owner_id: int, c: Vector2i, net: Variant = null) -> bool:
	var n: Dictionary = net if net != null else Supply.network(self, owner_id)
	var src := Supply.source_at(self, owner_id, c, n)
	return str(src["kind"]) == "city" or str(src["kind"]) == "camp"


## Where an army standing on `c` would eat from this turn (Supply.source_at).
func supply_source(owner_id: int, c: Vector2i, net: Variant = null) -> Dictionary:
	return Supply.source_at(self, owner_id, c, net if net != null else Supply.network(self, owner_id))


func has_road(c: Vector2i) -> bool:
	var tile := map.get_tile(c)
	return tile != null and tile.road_owner >= 0


## A road tile's cost for `owner_id` (tech road_cost mods; -1 = the base cost).
func road_cost(owner_id: int = -1) -> Dictionary:
	var base: Dictionary = data.supply.get("road", {}).get("cost", {})
	var m := tech_mod(owner_id, "road_cost") if owner_id >= 0 else 0.0
	if m == 0.0:
		return base
	var out := {}
	for k in base:
		out[k] = maxf(0.0, float(base[k]) * (1.0 + m))
	return out


func road_rounds() -> int:
	return maxi(1, int(data.supply.get("road", {}).get("rounds", 1)))


## True when `c` still needs a road of `owner_id`'s (their cities and camps count as road).
func needs_road(owner_id: int, c: Vector2i) -> bool:
	return not Supply.carries_supply(self, owner_id, c)


## "" when this unit can lay a road where it stands, otherwise why not.
func can_build_road(u: Unit) -> String:
	if not bool(data.unit_type(u.type_id).get("builds_roads", false)):
		return "%s cannot lay roads" % unit_label(u)
	if u.job != "":
		return "Already %s" % job_label(u)
	if not needs_road(u.owner_id, u.coord):
		return "Cities and camps carry supply already" if city_at(u.coord) != null or camp_at(u.coord) != null else "There is already a road here"
	if not is_walkable(u.coord):
		return "Roads need open ground"
	var tile := map.get_tile(u.coord)
	if tile.owner_id >= 0 and tile.owner_id != u.owner_id:
		return "This land belongs to someone else"
	return _treasury_missing(u.owner_id, road_cost(u.owner_id))


## Lay a road on the unit's tile: pays now, done after road_rounds.
func start_road(u: Unit) -> bool:
	if can_build_road(u) != "":
		return false
	_pay_treasury(u.owner_id, road_cost(u.owner_id))
	u.job = "road"
	u.job_city_id = -1
	u.job_progress = 0.0
	u.job_work = float(road_rounds())
	u.moves_left = 0.0
	return true


## The route a road order to `dest` would follow (the unit's tile first).
func road_path(u: Unit, dest: Vector2i) -> Array[Vector2i]:
	return find_path(u.coord, dest, [], u.owner_id)


## Tiles on the route that still need a road.
func road_tiles_needed(u: Unit, path: Array) -> int:
	var n := 0
	for c in path:
		if needs_road(u.owner_id, c):
			n += 1
	return n


func can_lay_road_to(u: Unit, dest: Vector2i) -> String:
	if not bool(data.unit_type(u.type_id).get("builds_roads", false)):
		return "%s cannot lay roads" % unit_label(u)
	if u.job != "" and u.job != "road":
		return "Already %s" % job_label(u)
	if dest == u.coord:
		return "Pick another tile"
	var path := road_path(u, dest)
	if path.is_empty():
		return "No way to lay a road there"
	for c in path:
		var tile := map.get_tile(c)
		if tile.owner_id >= 0 and tile.owner_id != u.owner_id:
			return "The road would cross someone else's land"
	var need := road_tiles_needed(u, path)
	var cost := {}
	var each := road_cost(u.owner_id)
	for k in each:
		cost[k] = float(each[k]) * need
	var short := _treasury_missing(u.owner_id, cost)
	return "" if short == "" else short + " for %d tiles of road" % need


## Order the unit to lay road tile by tile to `dest`: each turn it lays the
## tile it stands on (paying for it then), then steps on along the route.
func order_road(u: Unit, dest: Vector2i) -> bool:
	if can_lay_road_to(u, dest) != "":
		return false
	u.marching = false
	u.laying_road = true
	u.road_to = dest
	if u.job == "":
		_step_road(u)
	return true


func cancel_road(u: Unit) -> void:
	u.laying_road = false


## One road-order step: lay the current tile if it needs it, else walk on.
func _step_road(u: Unit) -> void:
	while u.laying_road:
		if needs_road(u.owner_id, u.coord):
			if can_build_road(u) == "":
				start_road(u)
			else:
				u.laying_road = false
				last_round_events.append({"kind": "road_stalled", "unit_id": u.id, "why": can_build_road(u)})
			return
		if u.coord == u.road_to:
			u.laying_road = false
			last_round_events.append({"kind": "road_done", "unit_id": u.id})
			return
		if u.moves_left <= 0.0:
			return
		var path := road_path(u, u.road_to)
		if path.size() < 2 or (unit_at(path[1]) != null and unit_at(path[1]) != u):
			u.laying_road = false
			last_round_events.append({"kind": "road_blocked", "unit_id": u.id})
			return
		u.moves_left = maxf(0.0, u.moves_left - move_cost(path[1]))
		u.coord = path[1]


## An army whose last unit starved: it breaks up and its general goes to the
## nearest city of theirs (Supply._starve).
func starve_out_army(u: Unit) -> void:
	var g := army_general(u)
	var home := _break_up_army(u)
	last_round_events.append({"kind": "army_lost", "unit_id": u.id, "owner_id": u.owner_id,
		"general_id": g.id if g != null else -1, "city_id": home.id if home != null else -1})


## Take an army off the map; its general goes to the nearest city of theirs
## (returned; null when they have none, and the general waits nowhere).
func _break_up_army(u: Unit) -> City:
	var g := army_general(u)
	var home: City = null
	for city in cities:
		if city.owner_id == u.owner_id and (home == null or Hex.distance(city.coord, u.coord) < Hex.distance(home.coord, u.coord)):
			home = city
	if u.merc_kind != "":
		home = null  # a mercenary captain has no city to go home to
	if g != null:
		if u.merc_kind != "" or (home == null and is_savage(u.owner_id)):
			for m in general_chain(g):
				generals.erase(m)
		else:
			_place_chain(g, home.id if home != null else -1, -1)
	remove_unit(u)
	return home


# --- Reinforcements (build step 5, piece 3) ---

func can_send_reinforcements(city: City, army: Unit, troop_ids: Array) -> String:
	if army == null or army.type_id != "army" or army.owner_id != city.owner_id:
		return "Pick one of your armies"
	if army.merc_kind != "":
		return MERC_RULE
	if troop_ids.is_empty():
		return "The reserve is empty: train units in the Military tab first"
	if army_room(army) <= 0:
		var g := army_general(army)
		return "%s's army is full (%d units at level %d)" % [g.general_name, army_cap(g), g.level]
	if army_room(army) - army_incoming(army) <= 0:
		return "Enough reinforcements are already on the way to fill %s" % unit_label(army)
	for id in troop_ids:
		if reserve_troop(city, int(id)) == null:
			return "That unit isn't in %s's reserve" % city.city_name
	if Hex.distance(city.coord, army.coord) > 1 and army_spawn_tile(city) == null:
		return "No free tile in or next to %s for the reinforcements" % city.city_name
	if Hex.distance(city.coord, army.coord) > 1 and find_path(city.coord, army.coord, [city.coord]).is_empty():
		return "No road from %s to that army" % city.city_name
	return ""


## Units already marching to `army` as reinforcements.
func army_incoming(army: Unit) -> int:
	var n := 0
	for d in units:
		if d.type_id == "detachment" and d.target_id == army.id:
			n += d.troops.size()
	return n


## Reserve units of `city` that fill the army's free places (less any already
## on the way), in reserve order.
func default_reinforcements(city: City, army: Unit) -> Array:
	var ids: Array = []
	for t in city.reserve:
		if ids.size() >= army_room(army) - army_incoming(army):
			break
		ids.append(t.id)
	return ids


## Send reserve units to an army. Next to the city they join at once;
## otherwise they set out as a detachment (no general, can't fight) that marches
## on its own at the end of each round and joins on reaching the army.
func send_reinforcements(city: City, army: Unit, troop_ids: Array) -> Unit:
	if can_send_reinforcements(city, army, troop_ids) != "":
		return null
	var picked: Array = []
	for id in troop_ids:
		var t := reserve_troop(city, int(id))
		city.reserve.erase(t)
		picked.append(t)
	if Hex.distance(city.coord, army.coord) <= 1:
		for t in picked:
			army.troops.append(t)
		army.moves_left = minf(army.moves_left, army_moves(army))
		return army
	var d := Unit.new(_next_unit_id, "detachment", city.owner_id, army_spawn_tile(city))
	_next_unit_id += 1
	d.troops = picked
	d.target_id = army.id
	d.home_city_id = city.id
	d.moves_left = army_moves(d)
	units.append(d)
	return d


## Where a detachment is heading now: its army's tile, or its home city.
func detachment_goal(d: Unit) -> Variant:
	var army := get_unit(d.target_id)
	if army != null:
		return army.coord
	var camp := get_camp(d.target_camp_id)
	if camp != null and camp.owner_id == d.owner_id:
		return camp.coord
	var home := get_city(d.home_city_id)
	if home == null:
		for city in cities:
			if city.owner_id == d.owner_id:
				home = city
				d.home_city_id = city.id
				break
	return home.coord if home != null else null


## The detachment's planned route, from its tile to its goal.
func detachment_path(d: Unit) -> Array[Vector2i]:
	var goal: Variant = detachment_goal(d)
	if goal == null:
		var none: Array[Vector2i] = []
		return none
	return find_path(d.coord, goal, [], d.owner_id)


## Rounds until the detachment stands next to its goal (1: it arrives at the end of this round).
func detachment_rounds_left(d: Unit) -> int:
	var path := detachment_path(d)
	if path.size() <= 2:
		return 1
	return maxi(1, path_rounds(path.slice(0, path.size() - 1), unit_max_moves(d)))


## Turn a detachment back to its home city.
func recall_detachment(d: Unit) -> void:
	d.target_id = -1
	d.target_camp_id = -1


## End of round: detachments march along their route and join their army
## when they stand next to it (as many as it has room for), or go back into
## the home city's reserve when their army is gone.
func _advance_detachments() -> void:
	for d in units.duplicate():
		if d.type_id != "detachment":
			continue
		var path := detachment_path(d)
		var i := 1
		while i < path.size() - 1 and d.moves_left > 0.0:
			if unit_at(path[i]) != null:
				break
			d.moves_left = maxf(0.0, d.moves_left - move_cost(path[i]))
			d.coord = path[i]
			i += 1
		var army := get_unit(d.target_id)
		if army != null:
			if Hex.distance(d.coord, army.coord) <= 1:
				var joined := 0
				while not d.troops.is_empty() and army_room(army) > 0:
					army.troops.append(d.troops.pop_front())
					joined += 1
				if joined > 0:
					army.moves_left = minf(army.moves_left, army_moves(army))
					last_round_events.append({"kind": "reinforced", "army_id": army.id, "count": joined, "waiting": d.troops.size()})
				if d.troops.is_empty():
					remove_unit(d)
			continue
		var camp := get_camp(d.target_camp_id)
		if camp != null and camp.owner_id == d.owner_id:
			if Hex.distance(d.coord, camp.coord) <= 1:
				var stationed := 0
				while not d.troops.is_empty() and garrison_room(camp) > 0:
					camp.garrison.append(d.troops.pop_front())
					stationed += 1
				if stationed > 0:
					last_round_events.append({"kind": "garrisoned", "camp_id": camp.id, "count": stationed, "waiting": d.troops.size()})
				if d.troops.is_empty():
					remove_unit(d)
			continue
		var home := get_city(d.home_city_id)
		if home != null and Hex.distance(d.coord, home.coord) <= 1:
			home.reserve.append_array(d.troops)
			last_round_events.append({"kind": "detachment_home", "city_id": home.id, "count": d.troops.size()})
			d.troops.clear()
			remove_unit(d)


# --- Combat engineers and military camps (build step 5, piece 4) ---

func get_camp(id: int) -> Camp:
	if id < 0:
		return null
	for c in camps:
		if c.id == id:
			return c
	return null


func camp_at(c: Vector2i) -> Camp:
	for camp in camps:
		if camp.coord == c:
			return camp
	return null


## The owner's camp on `at` or next to it (on the tile first), or null.
func camp_near(owner_id: int, at: Vector2i) -> Camp:
	var best: Camp = null
	for camp in camps:
		if camp.owner_id != owner_id:
			continue
		var d := Hex.distance(camp.coord, at)
		if d <= 1 and (best == null or d < Hex.distance(best.coord, at)):
			best = camp
	return best


func camp_value(key: String, default: Variant = null) -> Variant:
	return data.camps.get(key, default)


func garrison_cap(_camp: Camp) -> int:
	return int(camp_value("garrison_cap", 6))


func garrison_room(camp: Camp) -> int:
	return garrison_cap(camp) - camp.garrison.size()


## Treasury cost check for work paid by the faction (camps, repairs).
func _treasury_missing(owner_id: int, cost: Dictionary) -> String:
	var faction := get_faction(owner_id)
	var short: PackedStringArray = []
	for k in cost:
		var have := float(faction.treasury.get(k, 0.0)) if faction != null else 0.0
		if have < float(cost[k]):
			short.append("%s %d/%d" % [str(k).capitalize(), floori(have), ceili(float(cost[k]))])
	return "" if short.is_empty() else "Not enough: " + ", ".join(short)


func _pay_treasury(owner_id: int, cost: Dictionary) -> void:
	var faction := get_faction(owner_id)
	if faction == null:
		return
	for k in cost:
		faction.treasury[k] = float(faction.treasury.get(k, 0.0)) - float(cost[k])


## "" when this unit can start a camp where it stands, otherwise why not.
func can_build_camp(u: Unit) -> String:
	if not bool(data.unit_type(u.type_id).get("builds_camps", false)):
		return "%s cannot build camps" % unit_label(u)
	if u.job != "":
		return "Already %s" % job_label(u)
	var tile := map.get_tile(u.coord)
	if tile == null or not is_walkable(u.coord):
		return "Camps need open ground"
	if tile.owner_id >= 0 and tile.owner_id != u.owner_id:
		return "This land belongs to someone else"
	if city_at(u.coord) != null:
		return "Not on a city"
	if bool(data.supply.get("camps_need_supply", true)) and not in_supply(u.owner_id, u.coord):
		return "Camps must go inside your supply zone (near a city or a connected camp)"
	var gap := int(camp_value("min_distance", 3))
	for camp in camps:
		if Hex.distance(camp.coord, u.coord) < gap:
			return "Too close to %s (camps need %d tiles between them)" % [camp.camp_name, gap]
	for other in units:
		if other != u and other.job == "camp" and Hex.distance(other.coord, u.coord) < gap:
			return "Another camp is going up nearby"
	return _treasury_missing(u.owner_id, camp_value("cost", {}))


## Start a camp: pays now from the treasury, the camp stands after build_rounds.
func start_camp(u: Unit) -> bool:
	if can_build_camp(u) != "":
		return false
	_pay_treasury(u.owner_id, camp_value("cost", {}))
	u.job = "camp"
	u.job_city_id = -1
	u.job_progress = 0.0
	u.job_work = maxf(1.0, float(camp_value("build_rounds", 4)))
	u.moves_left = 0.0
	return true


## "Ashford camp", "Ashford camp 2": named after the owner's nearest city.
func next_camp_name(owner_id: int, at: Vector2i) -> String:
	var near: City = null
	for city in cities:
		if city.owner_id == owner_id and (near == null or Hex.distance(city.coord, at) < Hex.distance(near.coord, at)):
			near = city
	var base := ("%s camp" % near.city_name) if near != null else "Camp"
	var n := 1
	var taken := camps.map(func(c) -> String: return c.camp_name)
	var pick := base
	while taken.has(pick):
		n += 1
		pick = "%s %d" % [base, n]
	return pick


func _finish_camp(u: Unit) -> void:
	if camp_at(u.coord) != null:
		return
	var camp := Camp.new(_next_camp_id, next_camp_name(u.owner_id, u.coord), u.owner_id, u.coord, float(camp_value("max_health", 200)))
	_next_camp_id += 1
	camps.append(camp)
	last_round_events.append({"kind": "camp_built", "camp_id": camp.id, "coord": camp.coord})


## "" when this unit can repair a damaged camp on or next to its tile, otherwise why not.
func can_repair_camp(u: Unit) -> String:
	if not bool(data.unit_type(u.type_id).get("builds_camps", false)):
		return "%s cannot repair camps" % unit_label(u)
	if u.job != "":
		return "Already %s" % job_label(u)
	var camp := camp_near(u.owner_id, u.coord)
	if camp == null:
		return "Stand on or next to one of your camps"
	if camp.health >= camp.max_health:
		return "%s is not damaged" % camp.camp_name
	return _treasury_missing(u.owner_id, camp_value("repair_cost", {}))


## Start repairs: each round costs repair_cost and restores repair_per_round health.
func start_repair(u: Unit) -> bool:
	if can_repair_camp(u) != "":
		return false
	u.job = "repair"
	u.job_city_id = -1
	u.job_progress = 0.0
	u.job_work = 0.0
	u.moves_left = 0.0
	return true


func _advance_repair(u: Unit) -> void:
	var camp := camp_near(u.owner_id, u.coord)
	var cost: Dictionary = camp_value("repair_cost", {})
	if camp == null or camp.health >= camp.max_health:
		stop_building(u)
		return
	if _treasury_missing(u.owner_id, cost) != "":
		last_round_events.append({"kind": "repair_stalled", "camp_id": camp.id})
		return
	_pay_treasury(u.owner_id, cost)
	camp.health = minf(camp.max_health, camp.health + float(camp_value("repair_per_round", 50)))
	if camp.health >= camp.max_health:
		last_round_events.append({"kind": "camp_repaired", "camp_id": camp.id})
		stop_building(u)


## Damage a camp (fighting comes in step 7; the debug button uses this).
func damage_camp(camp: Camp, amount: float) -> void:
	camp.health = maxf(1.0, camp.health - amount)


func can_station(army: Unit, troop_id: int) -> String:
	if army.merc_kind != "":
		return MERC_RULE
	var camp := camp_near(army.owner_id, army.coord)
	if camp == null:
		return "The army must be on or next to one of your camps"
	if army.troops.size() <= 1:
		return "An army needs at least one unit"
	if garrison_room(camp) <= 0:
		return "%s is full (%d units)" % [camp.camp_name, garrison_cap(camp)]
	for t in army.troops:
		if t.id == troop_id:
			return ""
	return "That unit isn't in this army"


## Leave one of the army's units at the nearby camp as part of its garrison.
func station_troop(army: Unit, troop_id: int) -> bool:
	if can_station(army, troop_id) != "":
		return false
	var camp := camp_near(army.owner_id, army.coord)
	for t in army.troops:
		if t.id == troop_id:
			army.troops.erase(t)
			camp.garrison.append(t)
			return true
	return false


func can_take_from_garrison(army: Unit, troop_id: int) -> String:
	if army.merc_kind != "":
		return MERC_RULE
	var camp := camp_near(army.owner_id, army.coord)
	if camp == null:
		return "The army must be on or next to one of your camps"
	if army_room(army) <= 0:
		var g := army_general(army)
		return "%s can lead %d units at level %d" % [g.general_name, army_cap(g), g.level]
	for t in camp.garrison:
		if t.id == troop_id:
			return ""
	return "That unit isn't in the garrison"


## Take a unit from the nearby camp's garrison into the army.
func take_from_garrison(army: Unit, troop_id: int) -> bool:
	if can_take_from_garrison(army, troop_id) != "":
		return false
	var camp := camp_near(army.owner_id, army.coord)
	for t in camp.garrison:
		if t.id == troop_id:
			camp.garrison.erase(t)
			army.troops.append(t)
			army.moves_left = minf(army.moves_left, army_moves(army))
			return true
	return false


## Units already marching to a camp's garrison.
func camp_incoming(camp: Camp) -> int:
	var n := 0
	for d in units:
		if d.type_id == "detachment" and d.target_camp_id == camp.id and d.target_id < 0:
			n += d.troops.size()
	return n


func default_garrison(city: City, camp: Camp) -> Array:
	var ids: Array = []
	for t in city.reserve:
		if ids.size() >= garrison_room(camp) - camp_incoming(camp):
			break
		ids.append(t.id)
	return ids


func can_send_to_camp(city: City, camp: Camp, troop_ids: Array) -> String:
	if camp == null or camp.owner_id != city.owner_id:
		return "Pick one of your camps"
	if troop_ids.is_empty():
		return "The reserve is empty: train units in the Military tab first" if city.reserve.is_empty() else "%s is full or enough units are on the way" % camp.camp_name
	if garrison_room(camp) - camp_incoming(camp) <= 0:
		return "%s is full or enough units are on the way" % camp.camp_name
	for id in troop_ids:
		if reserve_troop(city, int(id)) == null:
			return "That unit isn't in %s's reserve" % city.city_name
	if army_spawn_tile(city) == null:
		return "No free tile in or next to %s for the reinforcements" % city.city_name
	if find_path(city.coord, camp.coord, [city.coord, camp.coord]).is_empty():
		return "No road from %s to %s" % [city.city_name, camp.camp_name]
	return ""


## Send reserve units to a camp's garrison: they march as reinforcements and
## are stationed when they reach it.
func send_to_camp(city: City, camp: Camp, troop_ids: Array) -> Unit:
	if can_send_to_camp(city, camp, troop_ids) != "":
		return null
	var d := Unit.new(_next_unit_id, "detachment", city.owner_id, army_spawn_tile(city))
	_next_unit_id += 1
	for id in troop_ids:
		var t := reserve_troop(city, int(id))
		city.reserve.erase(t)
		d.troops.append(t)
	d.target_camp_id = camp.id
	d.home_city_id = city.id
	d.moves_left = army_moves(d)
	units.append(d)
	return d


## End of round: every general gains a little XP (x the season's xp_gain) and
## levels up at the thresholds; each faction's hiring pool grows in spring.
func _advance_generals() -> void:
	var gain := float(general_value("xp_per_round", 1.0)) * xp_multiplier()
	for g in generals.duplicate():
		gain_general_xp(g, gain)
	var grow := int(data.season_value(season(), "commander_pool_growth", 0.0))
	if grow <= 0:
		return
	var cap := int(general_value("pool_max", 6))
	for f in factions:
		if f.forages:
			continue
		for _i in grow:
			if f.general_pool.size() >= cap:
				break
			f.general_pool.append(next_general_name(f))
			last_round_events.append({"kind": "general_pool", "owner_id": f.id, "name": f.general_pool.back()})


## The city tile if it is free, otherwise the nearest free tile a unit of
## `type_id` can stand on (boats: open water), out to `max_radius`.
func free_tile_near(at: Vector2i, type_id: String = "", max_radius: int = 3) -> Variant:
	for radius in range(0, max_radius + 1):
		var ring: Array[Vector2i] = [at]
		if radius > 0:
			ring = Hex.ring(at, radius)
		for c in ring:
			if map.get_tile(c) != null and can_enter(type_id, c) and unit_at(c) == null:
				return c
	return null


## Is there water a boat of `type_id` could sail within `radius` of `at`
## (taken or not)?
func _has_water_near(at: Vector2i, type_id: String, radius: int) -> bool:
	for c in Hex.within(at, radius):
		if map.get_tile(c) != null and can_enter(type_id, c):
			return true
	return false


## End of round: training gains the city's production rate (`rates`: city id
## -> rate at the start of resolution); finished units appear.
func _advance_training(rates: Dictionary) -> Array[Unit]:
	var done: Array[Unit] = []
	for city in cities:
		if city.training == "":
			continue
		var work := train_work(city.training, city.training_tier, city)
		if city.training_progress < work:
			city.training_progress = minf(work, city.training_progress + float(rates.get(city.id, 0.0)))
		if city.training_progress < work - 0.0001:
			continue
		if data.is_warship(city.training):
			# Warships (step 13) put to sea as a war fleet of their own.
			var sea = free_tile_near(city.coord, "fleet")
			if sea == null:
				continue  # Waits until a tile of water frees up.
			var ship := make_troop(city.owner_id, city.training, city.training_tier, start_rank(city))
			var fleet := spawn_unit(city.owner_id, "fleet", sea)
			fleet.troops = [ship]
			fleet.home_city_id = city.id
			fleet.moves_left = unit_max_moves(fleet)
			done.append(fleet)
			last_round_events.append({"kind": "trained", "unit_id": fleet.id, "troop_id": ship.id, "type_id": ship.type_id, "city_id": city.id})
			city.training = ""
			city.training_tier = 1
			city.training_progress = 0.0
			continue
		if data.is_combat_unit(city.training):
			# Combat units wait in the city's reserve, not on the map.
			var troop := make_troop(city.owner_id, city.training, city.training_tier, start_rank(city))
			city.reserve.append(troop)
			last_round_events.append({"kind": "trained", "troop_id": troop.id, "type_id": troop.type_id, "city_id": city.id})
			city.training = ""
			city.training_tier = 1
			city.training_progress = 0.0
			continue
		var spot = free_tile_near(city.coord, city.training)
		if spot == null:
			continue  # Waits until a tile frees up.
		var fresh := spawn_unit(city.owner_id, city.training, spot)
		fresh.home_city_id = city.id
		done.append(fresh)
		last_round_events.append({"kind": "trained", "unit_id": fresh.id, "city_id": city.id})
		city.training = ""
		city.training_tier = 1
		city.training_progress = 0.0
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
	sync_citizens(city)
	remove_unit(u)
	# Arlo, Dec 17: each settlement starts with one infantry (economy.json settlement.garrison).
	var garrison: Dictionary = data.economy.get("settlement", {}).get("garrison", {})
	var kinds: Array = garrison.keys()
	kinds.sort()
	for type_id in kinds:
		for _n in int(garrison[type_id]):
			city.reserve.append(make_troop(city.owner_id, str(type_id)))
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
	var req := Tech.improvement_requires(self, improvement_id)
	if req != "" and not has_tech(city.owner_id, req):
		return "Needs %s research" % Tech.tech_name(self, req)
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
	if bool(imp.get("needs_shore", false)):
		var shore := false
		for n in map.neighbors_of(at):
			if data.terrain_water(map.get_tile(n).terrain) == "":
				shore = true
				break
		if not shore:
			return "%s must touch the shore" % imp.get("name", improvement_id)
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


## Production an improvement needs.
func build_work(improvement_id: String) -> float:
	return maxf(1.0, float(data.improvement(improvement_id).get("build_work", 1.0)))


## Rounds an improvement would take for `city` at its current production.
func build_rounds(improvement_id: String, city: City) -> int:
	return rounds_for(city, build_work(improvement_id))


## Rounds until the unit's job is done: improvements at their city's current
## production, clearing at one a round. 0 when idle.
func job_rounds_left(u: Unit) -> int:
	if u.job == "":
		return 0
	var left := u.job_work - u.job_progress
	if u.job == "clear" or u.job == "camp" or u.job == "road":
		return maxi(1, ceili(left - 0.0001))
	if u.job == "repair":
		var camp := camp_near(u.owner_id, u.coord)
		if camp == null:
			return 1
		return maxi(1, ceili((camp.max_health - camp.health) / maxf(1.0, float(data.camps.get("repair_per_round", 50))) - 0.0001))
	return rounds_for(get_city(u.job_city_id), left)


## What the unit is doing, for the HUD: "building a farm", "clearing the forest".
func job_label(u: Unit) -> String:
	if u.job == "clear":
		return "clearing the %s" % data.terrain_name(map.get_tile(u.coord).terrain).to_lower()
	if u.job == "camp":
		return "building a camp"
	if u.job == "repair":
		return "repairing the camp"
	if u.job == "road":
		return "laying a road"
	return "building a %s" % data.improvement_name(u.job).to_lower()


## "" when this unit can start building the improvement where it stands,
## otherwise the reason it can't.
func can_build(u: Unit, improvement_id: String) -> String:
	if not data.unit_builds(u.type_id, improvement_id):
		if data.is_water_improvement(improvement_id) and bool(data.unit_type(u.type_id).get("builds", false)):
			return "%s is built by worker boats" % data.improvement_name(improvement_id)
		if bool(data.unit_type(u.type_id).get("builds_water", false)):
			return "Worker boats build only on water"
		return "%s cannot build" % data.unit_name(u.type_id)
	if u.job != "":
		return "Already %s" % job_label(u)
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
	u.job_progress = 0.0
	u.job_work = build_work(improvement_id)
	u.moves_left = 0.0
	return true


# --- Clearing terrain (engineers clear forests into plains, Arlo Dec 11) ---

## The clearing rule for the terrain under `at` (improvements.json "clearing"), or {}.
func clearing_for(at: Vector2i) -> Dictionary:
	var tile := map.get_tile(at)
	if tile == null:
		return {}
	var all: Dictionary = data.improvement_doc.get("clearing", {})
	return all.get(tile.terrain, {})


## "" when this unit can clear the terrain it stands on, otherwise why not.
func can_clear(u: Unit) -> String:
	if not bool(data.unit_type(u.type_id).get("builds", false)):
		return "%s cannot clear land" % data.unit_name(u.type_id)
	if u.job != "":
		return "Already %s" % job_label(u)
	var tile := map.get_tile(u.coord)
	var rule := clearing_for(u.coord)
	if rule.is_empty():
		return "Nothing to clear on %s" % data.terrain_name(tile.terrain).to_lower()
	if tile.improvement != "":
		return "Not on a developed tile"
	if tile.owner_id >= 0 and tile.owner_id != u.owner_id:
		return "This land belongs to someone else"
	var faction := get_faction(u.owner_id)
	var short: PackedStringArray = []
	var cost: Dictionary = rule.get("cost", {})
	for k in cost:
		var have := float(faction.treasury.get(k, 0.0)) if faction != null else 0.0
		if have < float(cost[k]):
			short.append("%s %d/%d" % [str(k).capitalize(), floori(have), ceili(float(cost[k]))])
	if not short.is_empty():
		return "Not enough: " + ", ".join(short)
	return ""


## Start clearing: pays now (treasury), the tile changes after `rounds` rounds.
func start_clearing(u: Unit) -> bool:
	if can_clear(u) != "":
		return false
	var rule := clearing_for(u.coord)
	var faction := get_faction(u.owner_id)
	var cost: Dictionary = rule.get("cost", {})
	for k in cost:
		faction.treasury[k] = float(faction.treasury.get(k, 0.0)) - float(cost[k])
	u.job = "clear"
	u.job_city_id = -1
	u.job_progress = 0.0
	u.job_work = maxf(1.0, float(rule.get("rounds", 1)) + tech_mod(u.owner_id, "clear_rounds"))
	u.moves_left = 0.0
	return true


## Finish clearing: the terrain changes and the gain goes to the treasury.
func _finish_clearing(u: Unit) -> void:
	var tile := map.get_tile(u.coord)
	var rule := clearing_for(u.coord)
	if rule.is_empty() or tile.improvement != "":
		return
	var faction := get_faction(u.owner_id)
	var gain: Dictionary = rule.get("gain", {})
	if faction != null:
		for k in gain:
			faction.treasury[k] = float(faction.treasury.get(k, 0.0)) + float(gain[k])
	tile.terrain = str(rule.get("becomes", tile.terrain))
	last_round_events.append({"kind": "cleared", "coord": u.coord, "terrain": tile.terrain, "gain": gain.duplicate()})
	terrain_changed.emit(u.coord)


## Stop work: the engineer is free again; the work and its cost are lost.
func stop_building(u: Unit) -> void:
	u.job = ""
	u.job_city_id = -1
	u.job_progress = 0.0
	u.job_work = 0.0


## Put a finished improvement on the map and claim the tile for the city.
## No checks or costs: start_building does those.
func place_improvement(city: City, improvement_id: String, at: Vector2i) -> void:
	var tile := map.get_tile(at)
	tile.improvement = improvement_id
	tile.owner_id = city.owner_id
	tile.city_id = city.id
	_try_merge(at)
	sync_citizens(city)


# --- Merged districts (Arlo Dec 15): three matching tiles become one building ---

static func _coord_less(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y or (a.y == b.y and a.x < b.x)


## Every three-tile group `at` could merge into for its improvement: three
## tiles that all touch (shape "triangle") or three in a straight line ("line").
func merge_shapes(at: Vector2i) -> Array:
	var out: Array = []
	var tile := map.get_tile(at)
	if tile == null:
		return out
	var rule := data.merge_rule(tile.improvement)
	if rule.is_empty():
		return out
	if str(rule.get("shape", "")) == "line":
		for i in 3:
			var d: Vector2i = Hex.DIRECTIONS[i]
			out.append([at - d * 2, at - d, at])
			out.append([at - d, at, at + d])
			out.append([at, at + d, at + d * 2])
	else:
		for i in 6:
			out.append([at, Hex.neighbor(at, i), Hex.neighbor(at, i + 1)])
	return out


## Can these three tiles merge? Same improvement, same city, none merged yet,
## and level with each other (land within 0.25 of a height, water the same kind).
func _can_merge(group: Array) -> bool:
	var first := map.get_tile(group[0])
	if first == null or first.improvement == "" or first.city_id < 0:
		return false
	for c in group:
		var t := map.get_tile(c)
		if t == null or t.improvement != first.improvement or t.city_id != first.city_id or t.merged != "":
			return false
		if data.terrain_water(first.terrain) != "":
			if t.terrain != first.terrain:
				return false
		elif absf(data.terrain_elevation(t.terrain) - data.terrain_elevation(first.terrain)) > 0.25:
			return false
	return true


## Merge the new improvement at `at` with two matching neighbours when it can.
## Several groups: the one whose sorted coordinates come first. Returns the
## merged building's id or "".
func _try_merge(at: Vector2i) -> String:
	var best: Array = []
	for group in merge_shapes(at):
		if not _can_merge(group):
			continue
		var sorted_group: Array = group.duplicate()
		sorted_group.sort_custom(_coord_less)
		if best.is_empty() or _group_less(sorted_group, best):
			best = sorted_group
	if best.is_empty():
		return ""
	var tile := map.get_tile(at)
	var becomes := str(data.merge_rule(tile.improvement).get("becomes", ""))
	for c in best:
		var t := map.get_tile(c)
		t.merged = becomes
		t.merge_key = best[0]
	last_round_events.append({"kind": "merged", "merged": becomes, "improvement": tile.improvement, "coord": best[0], "city_id": tile.city_id})
	return becomes


static func _group_less(a: Array, b: Array) -> bool:
	for i in a.size():
		if a[i] != b[i]:
			return _coord_less(a[i], b[i])
	return false


## The tiles of the merged building `c` is part of, lowest first; just [c]
## when it is not merged.
func merge_members(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var tile := map.get_tile(c)
	if tile == null or tile.merged == "":
		out.append(c)
		return out
	for n in Hex.within(tile.merge_key, 2):
		var t := map.get_tile(n)
		if t != null and t.merged == tile.merged and t.merge_key == tile.merge_key:
			out.append(n)
	out.sort_custom(_coord_less)
	return out


## The merged building of this kind in the city ("" when it has none).
func city_merged_building(city: City, merged_id: String) -> String:
	for c in map.tiles:
		var t = map.tiles[c]
		if t.city_id == city.id and t.merged == merged_id:
			return merged_id
	return ""


## End of round: improvements gain their city's production rate (`rates`),
## clearing gains one round; finished work appears.
func _advance_building(rates: Dictionary) -> Array[Vector2i]:
	var done: Array[Vector2i] = []
	for u in units:
		if u.job == "":
			continue
		if u.job == "repair":
			_advance_repair(u)
			continue
		var step := 1.0 if (u.job == "clear" or u.job == "camp" or u.job == "road") else float(rates.get(u.job_city_id, 0.0)) * (1.0 + tech_mod(u.owner_id, "build_speed"))
		u.job_progress = minf(u.job_work, u.job_progress + step)
		if u.job_progress < u.job_work - 0.0001:
			continue
		if u.job == "camp":
			_finish_camp(u)
			stop_building(u)
			continue
		if u.job == "road":
			map.get_tile(u.coord).road_owner = u.owner_id
			stop_building(u)
			continue
		if u.job == "clear":
			_finish_clearing(u)
			stop_building(u)
			continue
		var city := get_city(u.job_city_id)
		if city != null and map.get_tile(u.coord).improvement == "":
			place_improvement(city, u.job, u.coord)
			done.append(u.coord)
			last_round_events.append({"kind": "built", "improvement": u.job, "coord": u.coord, "city_id": city.id})
		stop_building(u)
	return done


## "" when city food and manpower + faction treasury cover `cost`, else what is missing.
func _missing_cost(city: City, cost: Dictionary) -> String:
	var faction := get_faction(city.owner_id)
	var short: PackedStringArray = []
	for k in cost:
		var need := float(cost[k])
		var have := 0.0
		if k == "food":
			have = city.food
		elif k == "manpower":
			have = city.manpower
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
		elif k == "manpower":
			city.manpower -= float(cost[k])
		elif faction != null:
			faction.treasury[k] = float(faction.treasury.get(k, 0.0)) - float(cost[k])


# --- Battles (build step 7, src/sim/battle.gd; numbers in data/battle.json) ---

## The latest battles fought, newest last (results from `attack`), for the HUD.
var battle_log: Array = []


func battle_value(key: String, default: Variant = null) -> Variant:
	return data.battle.get(key, default)


## Is there something of another faction's on `c` that an army could attack?
func is_enemy_target(owner_id: int, c: Vector2i) -> bool:
	var u := unit_at(c)
	if u != null and u.owner_id != owner_id:
		return true
	var city := city_at(c)
	if city != null and city.owner_id != owner_id:
		return true
	var camp := camp_at(c)
	return camp != null and camp.owner_id != owner_id


## The tile an army would strike `target` from: where it stands if that is
## next to the target, otherwise the reachable tile next to it with the most
## moves left (it must still have moves there). null when out of reach.
func attack_from(u: Unit, target: Vector2i, reach: Variant = null) -> Variant:
	if Hex.distance(u.coord, target) == 1 and u.moves_left > 0.0:
		return u.coord
	if reach == null:
		reach = reachable(u)
	var best: Variant = null
	var best_left := 0.0
	for c in Hex.ring(target, 1):
		if reach.has(c) and float(reach[c]) > 0.0:
			if best == null or float(reach[c]) > best_left or (float(reach[c]) == best_left and (c.y < best.y or (c.y == best.y and c.x < best.x))):
				best = c
				best_left = float(reach[c])
	return best


## Open water a war fleet could sail (not a city).
func is_sea_tile(c: Vector2i) -> bool:
	var tile := map.get_tile(c)
	return tile != null and city_at(c) == null and data.unit_sails("fleet").has(tile.terrain)


## Step 13: fleets fight only at sea, and armies can't strike ships at sea.
func _strike_why(u: Unit, target: Vector2i) -> String:
	if u.type_id == "fleet":
		return "" if is_sea_tile(target) else "Ships fight at sea only"
	var other := unit_at(target)
	if other != null and other.type_id == "fleet" and other.owner_id != u.owner_id:
		return "Ships at sea are out of an army's reach"
	return ""


func can_attack(u: Unit, target: Vector2i) -> String:
	if u == null or (u.type_id != "army" and u.type_id != "fleet"):
		return "Only an army led by a general, or a war fleet, can attack"
	if u.troops.is_empty():
		return "The army has no units" if u.type_id == "army" else "The fleet has no ships"
	if not is_enemy_target(u.owner_id, target):
		return "Nothing of the enemy's there"
	var strike := _strike_why(u, target)
	if strike != "":
		return strike
	if u.job != "":
		return "Busy"
	if u.moves_left <= 0.0:
		return "No moves left this turn"
	if u.attacks_made > 0 and u.morale - attack_morale_cost(u) < float(_repeat().get("min_morale", 30)):
		return "Too worn to attack again this turn: it would cost %d morale and the army has %d" % [roundi(attack_morale_cost(u)), roundi(u.morale)]
	if attack_from(u, target) == null:
		return "Too far: get next to it first (it needs moves left when it gets there)"
	return ""


## Enemy tiles the army can attack this turn (for the red rings on the map).
func attack_targets(u: Unit) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if u == null or (u.type_id != "army" and u.type_id != "fleet") or u.moves_left <= 0.0 or u.troops.is_empty():
		return out
	var seen := {}
	var reach := reachable(u)
	var spots: Array = [u.coord] + reach.keys()
	# Enemy pieces, cities and camps looked up once (see reachable).
	var enemy := {}
	for other in units:
		if other.owner_id != u.owner_id:
			enemy[other.coord] = true
	for city in cities:
		if city.owner_id != u.owner_id:
			enemy[city.coord] = true
	for camp in camps:
		if camp.owner_id != u.owner_id:
			enemy[camp.coord] = true
	for s in spots:
		for c in Hex.ring(s, 1):
			if seen.has(c):
				continue
			seen[c] = true
			if enemy.has(c) and _strike_why(u, c) == "" and attack_from(u, c, reach) != null:
				out.append(c)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	return out


## What attacking `target` would look like (Battle.engagement), seen from the
## tile the army would strike from. {} when it can't attack.
func battle_engagement(u: Unit, target: Vector2i) -> Dictionary:
	if can_attack(u, target) != "":
		return {}
	var eng: Dictionary = Battle.engagement(self, u, target)
	if not eng.is_empty():
		eng["from"] = attack_from(u, target)
	return eng


## The battle preview for the army attacking `target` (Battle.preview), or {}.
func battle_preview(u: Unit, target: Vector2i) -> Dictionary:
	var eng := battle_engagement(u, target)
	if eng.is_empty():
		return {}
	var p: Dictionary = Battle.preview(self, eng)
	p["kind"] = eng["kind"]
	p["from"] = eng["from"]
	return p


func _repeat() -> Dictionary:
	return data.battle.get("repeat_attacks", {})


## Morale the army's next attack this turn costs: none for the first, then
## morale_cost, then morale_step more for each one after (battle.json
## repeat_attacks; Arlo, Dec 17).
func attack_morale_cost(u: Unit) -> float:
	if u == null or u.attacks_made <= 0:
		return 0.0
	var r := _repeat()
	return float(r.get("morale_cost", 10)) + float(r.get("morale_step", 10)) * float(u.attacks_made - 1)


## Attack: the army steps next to the target if it has to, the battle is
## fought (one run with the game's seeded dice) and its outcome applied.
## Returns the report (also kept in battle_log), or {} when it can't attack.
func attack(u: Unit, target: Vector2i) -> Dictionary:
	var why := can_attack(u, target)
	if why != "":
		return {}
	var from: Vector2i = attack_from(u, target)
	if from != u.coord:
		move_unit(u, from)
	u.marching = false
	u.attack_moving = false
	u.laying_road = false
	u.holding = false
	var tired := attack_morale_cost(u)
	if tired > 0.0:
		u.morale = maxf(0.0, u.morale - tired)  # paid before the fight, so a worn army fights worse
	u.attacks_made += 1
	var move_cost := float(_repeat().get("move_cost", 1.0))
	var eng: Dictionary = Battle.engagement(self, u, target)
	var report := {"kind": eng["kind"], "target": target, "attacker_id": u.id, "attacker_owner": u.owner_id,
		"defender_owner": int(eng["defender_owner"]), "round": round_number, "attacker_name": unit_label(u),
		"attack_number": u.attacks_made, "morale_spent": tired, "from": u.coord}
	report["defender_name"] = _target_name(eng)
	if eng["kind"] == "piece":
		var piece: Unit = eng["unit"]
		report["winner"] = "attacker"
		report["taken"] = unit_label(piece)
		_sink(piece, report)
		u.moves_left = maxf(0.0, u.moves_left - move_cost)
		CityStates.on_battle(self, report)
		Rivals.on_battle(self, report)
		battle_log.append(report)
		return report
	var r: Dictionary = Battle.simulate(self, eng, rng)
	report["winner"] = r["winner"]
	report["exchanges"] = r["exchanges"]
	report["attacker_dealt"] = r["attacker_dealt"]
	report["defender_dealt"] = r["defender_dealt"]
	report["attacker_rows"] = _battle_rows(eng["attacker"]["fighters"], r["attacker_health"])
	report["defender_rows"] = _battle_rows(eng["defender"]["fighters"], r["defender_health"])
	report["attacker_lost"] = _apply_health(eng["attacker"]["fighters"], r["attacker_health"])
	report["defender_lost"] = _apply_health(eng["defender"]["fighters"], r["defender_health"])
	# Build step 10: bounties pay per kill, both ways (src/sim/bounties.gd).
	var defender_owner := int(eng["defender_owner"])
	var att_gens := chain_ids(u)
	var def_gens := chain_ids(eng["unit"])
	var city_id: int = eng["city"].id if eng["city"] != null else -1
	report["bounty_won"] = Bounties.on_kills(self, u.owner_id, _dead_troops(eng["defender"]["fighters"]), defender_owner, def_gens, city_id)
	report["bounty_lost"] = Bounties.on_kills(self, defender_owner, _dead_troops(eng["attacker"]["fighters"]), u.owner_id, att_gens)
	_bury(u, eng)
	var won: bool = r["winner"] == "attacker"
	u.moves_left = maxf(0.0, u.moves_left - move_cost) if won else 0.0
	var defender: Unit = eng["unit"]
	report["attacker_morale"] = [u.morale + tired, u.morale]
	if defender != null:
		report["defender_morale"] = [defender.morale, defender.morale]
	_battle_morale(u, won, (report["attacker_lost"] as Array).size())
	report["attacker_morale"][1] = u.morale
	if defender != null:
		_battle_morale(defender, not won, (report["defender_lost"] as Array).size())
		report["defender_morale"][1] = defender.morale
	_battle_xp(u, eng, won, report)
	var camp: Camp = eng["camp"]
	if camp != null and r["walls"] >= 0.0:
		camp.health = float(r["walls"])
		report["wall_damage"] = r["wall_damage"]
	if u.troops.is_empty():
		report["attacker_fate"] = "lost"
		report["bounty_lost"] = float(report["bounty_lost"]) + Bounties.on_army_destroyed(self, defender_owner, att_gens)
		_army_destroyed(u)
	if won:
		_after_win(u, eng, report)
	elif defender != null:
		report["defender_fate"] = "held"
	CityStates.on_battle(self, report)
	Rivals.on_battle(self, report)
	battle_log.append(report)
	if battle_log.size() > 20:
		battle_log.pop_front()
	return report


## Battle XP (generals.json battle_xp, units.json combat.veterancy), x the
## season's xp_gain: every general and lieutenant of both armies gains `fight`,
## the winners `win` on top, and so does every unit that lived through it.
func _battle_xp(attacker: Unit, eng: Dictionary, won: bool, report: Dictionary) -> void:
	var mult := xp_multiplier()
	var gxp: Dictionary = general_value("battle_xp", {})
	var uxp: Dictionary = veterancy()
	var sides := [[attacker, won, eng["attacker"]["fighters"]], [eng["unit"], not won, eng["defender"]["fighters"]]]
	var risen := 0
	for side in sides:
		var army: Unit = side[0]
		var side_won: bool = side[1]
		if army != null and army.type_id == "army":
			var g := army_general(army)
			if g != null:
				for m in general_chain(g):
					gain_general_xp(m, (float(gxp.get("fight", 0.0)) + (float(gxp.get("win", 0.0)) if side_won else 0.0)) * mult)
		for f in side[2]:
			var t: Troop = f["troop"]
			if t.health > 0.0001 and gain_troop_xp(t, (float(uxp.get("fight", 0.0)) + (float(uxp.get("win", 0.0)) if side_won else 0.0)) * mult * (1.0 + tech_mod(t.owner_id, "xp"))):
				risen += 1
	if risen > 0:
		report["units_risen"] = risen


func _target_name(eng: Dictionary) -> String:
	match str(eng["kind"]):
		"city":
			return eng["city"].city_name
		"camp":
			return eng["camp"].camp_name
	return unit_label(eng["unit"])


## One row per fighter for the battle screen: type, tier, health before and
## after, and full health.
func _battle_rows(fighters: Array, health: Array) -> Array:
	var rows: Array = []
	for i in fighters.size():
		var t: Troop = fighters[i]["troop"]
		rows.append({"type": t.type_id, "tier": t.tier, "rank": t.rank, "before": t.health, "after": float(health[i]),
			"max": troop_full_health(t)})
	return rows


## Write the battle's end health back to the units; returns the type ids of
## the dead ("infantry", ...).
func _apply_health(fighters: Array, health: Array) -> Array:
	var dead: Array = []
	for i in fighters.size():
		var t: Troop = fighters[i]["troop"]
		t.health = float(health[i])
		if t.health <= 0.0001:
			dead.append(t.type_id)
	return dead


## Take the dead out of every army, reserve and garrison in the fight.
func _bury(attacker: Unit, eng: Dictionary) -> void:
	var alive := func(t) -> bool: return t.health > 0.0001
	attacker.troops = attacker.troops.filter(alive)
	if eng["unit"] != null:
		eng["unit"].troops = eng["unit"].troops.filter(alive)
	if eng["city"] != null:
		eng["city"].reserve = eng["city"].reserve.filter(alive)
	if eng["camp"] != null:
		eng["camp"].garrison = eng["camp"].garrison.filter(alive)


func _battle_morale(u: Unit, won: bool, dead: int) -> void:
	var m: Dictionary = battle_value("morale", {})
	var change := float(m.get("win", 10.0)) if won else -float(m.get("loss", 15.0))
	change -= float(m.get("per_casualty", 5.0)) * dead
	var mb := morale_bonus(u)
	change *= (1.0 + mb) if change > 0.0 else maxf(0.1, 1.0 - mb)
	u.morale = clampf(u.morale + change, float(m.get("min", 0.0)), float(m.get("max", 200.0)))


## The attacker won: the beaten army falls back or is lost, a city is taken,
## a camp is raided.
func _after_win(u: Unit, eng: Dictionary, report: Dictionary) -> void:
	var defender: Unit = eng["unit"]
	var def_gens := chain_ids(defender)
	if defender != null:
		if defender.troops.is_empty():
			report["defender_fate"] = "lost"
			report["bounty_won"] = float(report.get("bounty_won", 0.0)) + Bounties.on_army_destroyed(self, u.owner_id, def_gens)
			_army_destroyed(defender)
		else:
			var back: Variant = retreat_tile(defender, u.coord)
			if back == null:
				report["defender_fate"] = "surrounded"
				report["defender_lost"].append_array(defender.troops.map(func(t) -> String: return t.type_id))
				report["bounty_won"] = float(report.get("bounty_won", 0.0)) + Bounties.on_kills(self, u.owner_id, defender.troops.duplicate(), defender.owner_id, def_gens)
				defender.troops.clear()
				report["bounty_won"] = float(report["bounty_won"]) + Bounties.on_army_destroyed(self, u.owner_id, def_gens)
				_army_destroyed(defender)
			else:
				report["defender_fate"] = "fell back"
				defender.coord = back
				defender.marching = false
	var other := unit_at(eng["target"])
	if other != null and other.owner_id != u.owner_id and other.type_id != "army" and other.type_id != "detachment" and other.type_id != "fleet":
		report["taken"] = unit_label(other)
		_sink(other, report)
	var city: City = eng["city"]
	if city != null:
		report["bounty_won"] = float(report.get("bounty_won", 0.0)) + Bounties.on_city_fall(self, u.owner_id, city)
		CityStates.on_city_fall(self, u.owner_id, city)
		Rivals.on_city_fall(self, u.owner_id, city)
	if city != null and (is_savage(u.owner_id) or Mercenaries.is_free(self, u)):
		Savages.plunder(self, u, city, report)
		city = null
	if city != null:
		report["taken_from_reserve"] = city.reserve.size()
		capture_city(city, u.owner_id)
		if unit_at(city.coord) == null:
			u.coord = city.coord
		report["captured"] = true
	var camp: Camp = eng["camp"]
	if camp != null:
		report["taken_from_garrison"] = camp.garrison.size()
		camp.garrison.clear()
		var stolen := camp.food * float(battle_value("raid_share", 0.2))
		camp.food -= stolen
		report["food_taken"] = stolen
		var hit := camp.max_health * float(battle_value("raid_damage", 0.25))
		camp.health = maxf(0.0, camp.health - hit)
		report["wall_damage"] = float(report.get("wall_damage", 0.0)) + hit
		if camp.health <= 0.0001:
			report["camp_destroyed"] = true
			if camp.lair_kind != "":
				Savages.clear_lair(self, camp, u.owner_id, report)
				CityStates.on_lair_cleared(self, u.owner_id, camp.coord)
			destroy_camp(camp)


## Ids of the general and lieutenants leading `u` ([] for none).
func chain_ids(u: Unit) -> Array:
	if u == null:
		return []
	var g := army_general(u)
	return general_chain(g).map(func(m) -> int: return m.id) if g != null else []


## The units that died in a fight (Troop), from Battle fighters after _apply_health.
func _dead_troops(fighters: Array) -> Array:
	var out: Array = []
	for f in fighters:
		if f["troop"].health <= 0.0001:
			out.append(f["troop"])
	return out


## Where a beaten army falls back: a free, walkable tile next to it, not next
## to `enemy_at` if possible, and nearest one of its own cities. null if boxed in.
func retreat_tile(u: Unit, enemy_at: Vector2i) -> Variant:
	var home: City = null
	for city in cities:
		if city.owner_id == u.owner_id and (home == null or Hex.distance(city.coord, u.coord) < Hex.distance(home.coord, u.coord)):
			home = city
	var best: Variant = null
	var best_score := INF
	for c in Hex.ring(u.coord, 1):
		var ok := can_enter("fleet", c) if u.type_id == "fleet" else is_walkable(c)
		if map.get_tile(c) == null or not ok or unit_at(c) != null or blocks(u.owner_id, c) or c == enemy_at:
			continue
		var score := 0.0
		if Hex.distance(c, enemy_at) <= 1:
			score += 1000.0
		score -= float(Hex.distance(c, enemy_at)) * 10.0
		if home != null:
			score += float(Hex.distance(c, home.coord))
		if score < best_score:
			best_score = score
			best = c
	return best


## An army or detachment with no units left (or cut off with nowhere to go):
## it leaves the map and its general goes home (step 8 brings ransom,
## execution and interrogation of captured generals).
func _army_destroyed(u: Unit) -> void:
	if u.type_id == "army":
		_break_up_army(u)
	else:
		remove_unit(u)


## A city changes hands: its land goes with it, its reserve is taken, training
## stops, generals waiting there flee to their side's nearest other city (or
## are lost), reinforcements based there pick another home, and morale drops.
func capture_city(city: City, new_owner: int) -> void:
	var old := city.owner_id
	city.owner_id = new_owner
	city.reserve.clear()
	city.training = ""
	city.training_progress = 0.0
	city.morale = maxf(0.0, city.morale - float(battle_value("city_capture_morale", 30.0)))
	for c in map.tiles:
		var tile = map.tiles[c]
		if tile.city_id == city.id:
			tile.owner_id = new_owner
	for g in generals.duplicate():
		if g.city_id != city.id or g.army_id >= 0 or g.superior_id >= 0:
			continue
		var refuge: City = null
		for other in cities:
			if other.owner_id == old and (refuge == null or Hex.distance(other.coord, city.coord) < Hex.distance(refuge.coord, city.coord)):
				refuge = other
		if refuge != null:
			_place_chain(g, refuge.id, -1)
		else:
			for m in general_chain(g):
				generals.erase(m)
	for d in units:
		if d.type_id == "detachment" and d.home_city_id == city.id and d.owner_id != new_owner:
			d.home_city_id = -1


## A camp knocked down to nothing: its garrison is gone and it leaves the map.
func destroy_camp(camp: Camp) -> void:
	camps.erase(camp)
	for d in units:
		if d.type_id == "detachment" and d.target_camp_id == camp.id:
			d.target_camp_id = -1


## Pillage (doc section 9): an army on another faction's road tears it up.
func can_pillage(u: Unit) -> String:
	if u == null or u.type_id != "army":
		return "Only armies pillage"
	var tile := map.get_tile(u.coord)
	if tile == null or tile.road_owner < 0 or tile.road_owner == u.owner_id:
		return "No enemy road here"
	if u.moves_left <= 0.0:
		return "No moves left this turn"
	return ""


func pillage_road(u: Unit) -> bool:
	if can_pillage(u) != "":
		return false
	map.get_tile(u.coord).road_owner = -1
	u.moves_left = 0.0
	u.marching = false
	CityStates.on_pillage(self, u.owner_id, u.coord)
	return true


# --- Savages (build step 9; rules in src/sim/savages.gd, numbers in data/savages.json) ---

## The Savages faction, made on first use: it forages (no supply) and never
## takes a player's turn; its bands act in Savages.take_turn.
func savage_faction() -> Faction:
	for f in factions:
		if f.is_savage:
			return f
	var s: Dictionary = data.savages
	var f := add_faction(str(s.get("faction_name", "Savages")), str(s.get("race", "humans")), str(s.get("color", "#8a2a22")), false)
	f.forages = true
	f.is_savage = true
	return f


## The Mercenaries faction (build step 10), made on first use: it forages,
## never takes a player's turn, and its free companies act in
## Mercenaries.take_turn.
func mercenary_faction() -> Faction:
	for f in factions:
		if f.is_mercenary:
			return f
	var m: Dictionary = data.mercenaries
	var f := add_faction(str(m.get("faction_name", "Mercenaries")), str(m.get("race", "humans")), str(m.get("color", "#b08a4a")), false)
	f.forages = true
	f.is_mercenary = true
	return f


## A rebel band's savage rounds are over: it becomes a free company (false
## when mercenaries are switched off in data/mercenaries.json).
func rebels_turn_mercenary(u: Unit) -> bool:
	return Mercenaries.turn_rebels(self, u)


func is_mercenary(owner_id: int) -> bool:
	var f := get_faction(owner_id)
	return f != null and f.is_mercenary


## A city state (build step 11): a neutral town with its own mini-AI.
func is_rival(owner_id: int) -> bool:
	var f := get_faction(owner_id)
	return f != null and f.is_rival


func is_city_state(owner_id: int) -> bool:
	var f := get_faction(owner_id)
	return f != null and f.is_city_state


func is_savage(owner_id: int) -> bool:
	var f := get_faction(owner_id)
	return f != null and f.is_savage


## A savage lair on `c` (a camp of the Savages faction), or null.
func lair_at(c: Vector2i) -> Camp:
	var camp := camp_at(c)
	return camp if camp != null and camp.lair_kind != "" else null


# --- Debug enemies (until rival AI, step 12) ---

## A "Raiders (debug)" faction to fight: it has no cities to feed it, so it
## lives off the land (Faction.forages) and never takes a turn.
func debug_raiders() -> Faction:
	for f in factions:
		if f.faction_name == "Raiders (debug)":
			return f
	var f := add_faction("Raiders (debug)", "humans", "#b8322e", false)
	f.forages = true
	return f


## A free walkable tile about `distance` from `near`, or null.
func _debug_spot(near: Vector2i, distance: int) -> Variant:
	for radius in range(distance, distance + 4):
		for c in Hex.ring(near, radius):
			if map.get_tile(c) != null and is_walkable(c) and unit_at(c) == null and city_at(c) == null and camp_at(c) == null:
				return c
	return null


## A raider army of `count` tier 1 units (mixed types) two tiles from `near`.
func debug_spawn_enemy_army(near: Vector2i, count: int = 3) -> Unit:
	var f := debug_raiders()
	var at: Variant = _debug_spot(near, 2)
	if at == null:
		return null
	var g := _add_general(f.id, "Raider chief %d" % (_next_general_id + 1), null)
	var u := Unit.new(_next_unit_id, "army", f.id, at)
	_next_unit_id += 1
	u.general_id = g.id
	g.army_id = u.id
	var types := data.land_combat_unit_ids()
	types.sort()
	for i in count:
		u.troops.append(make_troop(f.id, types[rng.randi_range(0, types.size() - 1)]))
	u.moves_left = unit_max_moves(u)
	units.append(u)
	return u


## A raider camp with a small garrison, food in store and a stretch of road.
func debug_spawn_enemy_camp(near: Vector2i) -> Camp:
	var f := debug_raiders()
	var at: Variant = _debug_spot(near, 3)
	if at == null:
		return null
	var camp := Camp.new(_next_camp_id, "Raider camp", f.id, at, float(camp_value("max_health", 200.0)))
	_next_camp_id += 1
	camp.food = float(data.supply.get("camp_storage", 12.0))
	camp.garrison.append(make_troop(f.id, "infantry"))
	camp.garrison.append(make_troop(f.id, "ranged"))
	camps.append(camp)
	# A road running from the camp back toward `near`, to try pillaging on.
	var path := find_path(at, near, [], f.id)
	for i in range(1, mini(3, path.size() - 1)):
		var tile := map.get_tile(path[i])
		if tile.road_owner < 0:
			tile.road_owner = f.id
	return camp


## A raider town on free land a few tiles from `near`, with two units in reserve.
func debug_spawn_enemy_town(near: Vector2i) -> City:
	var f := debug_raiders()
	for radius in range(4, 10):
		for c in Hex.ring(near, radius):
			var tile := map.get_tile(c)
			if tile == null or tile.owner_id >= 0 or not is_walkable(c) or unit_at(c) != null or camp_at(c) != null or data.terrain_water(tile.terrain) != "":
				continue
			var town := found_city(f.id, c, "Raider town")
			town.population = 3.0
			town.reserve.append(make_troop(f.id, "infantry"))
			town.reserve.append(make_troop(f.id, "infantry"))
			sync_citizens(town)
			return town
	return null


## Round flow: end-of-round resolution, then the next round starts (with a
## season flip when the month moves into a new season).
## Faction turns (in Leader-stat order) slot in between from build step 5 onwards.
func end_round() -> void:
	for step in end_round_steps():
		step.call()


## The end of a round as steps run in order (end_round runs them all at once).
## main.gd runs one a frame, so the screen keeps drawing (the next-turn
## skull's eyes burn) while the computer's sides play. Same results either way.
func end_round_steps() -> Array[Callable]:
	var out: Array[Callable] = []
	for entry in end_round_plan():
		out.append(entry["step"])
	return out


## The sides in the order they move each turn (HUD tweaks Dec 24, Arlo: "The
## turns for the other players ... should be one at a time in sequence. With
## savages ending each turn"): you, each rival kingdom in id order, the city
## states, the free mercenary companies, then the savages. Each entry:
## {"key", "name", "color" (html), "kind": player / rival / city_states /
## mercenaries / savages, "faction_id" (you and rivals)}. Only sides in play.
func turn_order() -> Array:
	var out: Array = []
	var me := get_faction(0)
	out.append({"key": "you", "name": me.faction_name if me != null else "You", "color": me.color_html if me != null else "#e8c15a",
		"kind": "player", "faction_id": 0})
	if Rivals.enabled(self):
		for f in Rivals.alive(self):
			out.append({"key": "rival:%d" % f.id, "name": f.faction_name, "color": f.color_html, "kind": "rival", "faction_id": f.id})
	if CityStates.enabled(self) and not CityStates.all(self).is_empty():
		out.append({"key": "city_states", "name": "City states", "color": "#8fb3c4", "kind": "city_states"})
	if Mercenaries.enabled(self):
		out.append({"key": "mercenaries", "name": str(data.mercenaries.get("faction_name", "Mercenaries")),
			"color": str(data.mercenaries.get("color", "#b08a4a")), "kind": "mercenaries"})
	if Savages.enabled(self):
		out.append({"key": "savages", "name": str(data.savages.get("faction_name", "Savages")),
			"color": str(data.savages.get("color", "#8a2a22")), "kind": "savages"})
	return out


## The end of the turn as steps, one side at a time in turn_order (main.gd
## runs one a frame, lights the side on the turn order bar and shows any
## battle of yours as it happens): [{"key", "step": Callable}]. Keys match
## turn_order; "" is housekeeping, "you" is your marching armies at the start
## of the next turn.
func end_round_plan() -> Array:
	var plan: Array = [{"key": "", "step": func() -> void: last_round_events.clear()}]
	for side in turn_order():
		match str(side["kind"]):
			"rival":
				var fid := int(side["faction_id"])
				# Build step 12: rival kingdoms (src/sim/rivals.gd).
				plan.append({"key": side["key"], "step": func() -> void: Rivals.turn_for(self, get_faction(fid))})
			"city_states":
				# Build step 11 (src/sim/city_states.gd).
				plan.append({"key": side["key"], "step": func() -> void: CityStates.take_turn(self)})
			"mercenaries":
				# Build step 10: free companies hunt bounties (src/sim/mercenaries.gd).
				plan.append({"key": side["key"], "step": func() -> void: Mercenaries.take_turn(self)})
			"savages":
				# Build step 9: savage bands end each turn (src/sim/savages.gd).
				plan.append({"key": side["key"], "step": func() -> void: Savages.take_turn(self)})
	plan.append({"key": "", "step": _resolve_end_of_round})
	plan.append({"key": "you", "step": func() -> void:
		round_number += 1
		_begin_round()})
	return plan


func _resolve_end_of_round() -> void:
	# Food production and consumption use the season of the round just played.
	# Stamina, morale and rebellion rolls resolve here too (doc section 8).
	# Production rates are taken before anything changes, so this round's
	# pace and morale set this round's building speed.
	var rates := {}
	for city in cities:
		rates[city.id] = production_rate(city)
	for city in cities:
		var report := project_city(city)
		var rebelled := rng.randf() < float(report["rebellion_chance"])
		Economy.apply(data, report, city, get_faction(city.owner_id), rebelled)
		_advance_border(city, report)
		sync_citizens(city)
	_advance_building(rates)
	_advance_training(rates)
	_advance_detachments()
	_advance_generals()
	_advance_drill()
	# Build step 13: research (src/sim/tech.gd) and merchant routes (src/sim/merchants.gd).
	Tech.end_round(self)
	Merchants.end_round(self)
	# Hired companies count down their contracts and take their pay.
	Mercenaries.pay_upkeep(self)
	# Build step 6: supply connectivity, feeding and starvation (src/sim/supply.gd).
	Supply.resolve(self)
	if Savages.enabled(self):
		Savages.spawn_rebels(self)
		Savages.spawn_from_lairs(self)
	Mercenaries.muster(self)
	Bounties.tidy(self)
	Trade.end_round(self)
	Market.end_round(self)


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
		u.attacks_made = 0
	for u in units.duplicate():
		if get_unit(u.id) == null:
			continue  # lost in an attack move earlier in this loop
		if u.attack_moving:
			_step_attack_move(u)
		elif u.marching:
			_step_march(u)
	for u in units:
		if u.laying_road and u.job == "":
			_step_road(u)
	if changed:
		season_changed.emit(now)
