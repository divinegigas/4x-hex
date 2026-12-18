## Starts a new game on a generated map: creates the player faction and founds
## its first city on a good site. Pure, so tests and AI-vs-AI runs can use it.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const GameState = preload("res://src/sim/game_state.gd")
const Savages = preload("res://src/sim/savages.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Rivals = preload("res://src/sim/rivals.gd")
const Deposits = preload("res://src/sim/deposits.gd")


static func start(data, map) -> GameState:
	var state := GameState.new(data, map)
	var race_id := str(data.setup.get("player_race", "humans"))
	var race: Dictionary = data.race(race_id)
	var faction := state.add_faction(str(race.get("name", race_id)), race_id, str(race.get("color", "#ffffff")), true)
	var start_res: Dictionary = race.get("starting_resources", {})
	for k in faction.treasury:
		faction.treasury[k] = float(start_res.get(k, 0.0))

	@warning_ignore("integer_division")
	var map_centre := Hex.offset_to_axial(int(map.width) / 2, int(map.height) / 2)
	var site: Variant = find_city_site(data, map, map_centre)
	if site == null:
		push_warning("No valid city site on this map")
		return state
	var names: Array = race.get("city_names", ["City"])
	state.ensure_start_resources(site)
	var city := state.found_city(faction.id, site, str(names[0]))
	city.population = float(race.get("starting_population", 5.0))
	city.food = float(start_res.get("food", 0.0))
	city.manpower = float(start_res.get("manpower", 0.0))
	state.sync_citizens(city)
	place_starting_units(state, faction.id, city.coord, race.get("starting_units", {}))
	state.setup_generals(faction, city)
	# Dec 18: gold deposits away from the capital, each with a lair spawn near it.
	Deposits.place(state, Savages.enabled(state) and int(data.setup.get("savage_spawn_tiles", 1)) > 0)
	# Build step 9: a savage lair on every spawn tile.
	Savages.place_lairs(state)
	# Build step 12: rival kingdoms, far from the player, each other and the lairs.
	Rivals.place_rivals(state)
	# Build step 11: city states, far from the player and the lairs.
	CityStates.place_city_states(state)
	# Build step 10: mercenary war camps, far from cities and lairs.
	Mercenaries.place_war_camps(state)
	return state


## Starting units go on the capital, then on the nearest free walkable tiles.
static func place_starting_units(state: GameState, owner_id: int, capital: Vector2i, counts: Dictionary) -> void:
	var spots: Array[Vector2i] = []
	for radius in range(0, 4):
		for c in Hex.ring(capital, radius):
			if state.map.has_tile(c) and state.is_walkable(c):
				spots.append(c)
	var type_ids: Array = counts.keys()
	type_ids.sort()
	for type_id in type_ids:
		for _i in int(counts[type_id]):
			for c in spots:
				if state.unit_at(c) == null:
					state.spawn_unit(owner_id, str(type_id), c)
					break


## The site-terrain tile nearest `near` that keeps clear of savage lairs and
## of dry land: no more than economy.json city_site_max_desert desert tiles
## within city_claim_radius (Dec 14, so a capital doesn't start in the dunes).
## Falls back to allowing the desert, then to ignoring lairs, then returns null
## if no site terrain exists.
static func find_city_site(data, map, near: Vector2i) -> Variant:
	var site_terrains: Array = data.economy.get("city_site_terrains", [])
	var min_lair := int(data.econ("city_min_lair_distance", 4))
	var max_desert := int(data.econ("city_site_max_desert", 3))
	var reach := int(data.econ("city_claim_radius", 2))
	var lairs: Array[Vector2i] = map.lair_coords()
	for pass_rules in [[true, true], [true, false], [false, false]]:
		var respect_lairs: bool = pass_rules[0]
		var avoid_desert: bool = pass_rules[1]
		var best: Variant = null
		var best_dist := 1 << 30
		for c in map.tiles:
			var tile = map.tiles[c]
			if not site_terrains.has(tile.terrain) or tile.savage_spawn:
				continue
			var d := Hex.distance(c, near)
			if d >= best_dist:
				continue
			if respect_lairs:
				var too_close := false
				for l in lairs:
					if Hex.distance(c, l) < min_lair:
						too_close = true
						break
				if too_close:
					continue
			if avoid_desert:
				var dry := 0
				for n in Hex.within(c, reach):
					var t = map.get_tile(n)
					if t != null and t.terrain == "desert":
						dry += 1
				if dry > max_desert:
					continue
			best_dist = d
			best = c
		if best != null:
			return best
	return null
