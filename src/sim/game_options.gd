## New game choices (main menu > New game, Arlo Dec 17): the map type, size and
## seed, how many rival kingdoms and city states, and how often savages come.
## Choices are a Dictionary like data/new_game.json "defaults". `apply` turns
## them into a per-game copy of the game data (only the tables it changes are
## copied), so the map generator, GameSetup, Rivals, CityStates and Savages read
## them as usual. Pure, so tests and AI-vs-AI runs can use it.
extends RefCounted

const MapGenerator = preload("res://src/sim/map_generator.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")

const KEYS := ["map_type", "map_size", "seed", "rivals", "city_states", "savages"]


## The screen's starting choices, made valid for this data.
static func defaults(data) -> Dictionary:
	return normalized(data, (data.new_game.get("defaults", {}) as Dictionary).duplicate(true))


## `opts` with every key present and in range (unknown ids fall back to the defaults).
static func normalized(data, opts: Dictionary) -> Dictionary:
	var d: Dictionary = data.new_game.get("defaults", {})
	var out := {}
	var types: PackedStringArray = data.map_type_ids()
	var mt := str(opts.get("map_type", d.get("map_type", "")))
	if not types.has(mt):
		mt = str(d.get("map_type", types[0] if not types.is_empty() else ""))
	out["map_type"] = mt
	var size := str(opts.get("map_size", d.get("map_size", "")))
	if not size_ids(data).has(size):
		size = str(d.get("map_size", ""))
	out["map_size"] = size
	out["seed"] = maxi(0, int(opts.get("seed", 0)))
	var rv := rival_range(data)
	out["rivals"] = clampi(int(opts.get("rivals", d.get("rivals", rv.y))), rv.x, rv.y)
	var cs := city_state_range(data)
	out["city_states"] = clampi(int(opts.get("city_states", d.get("city_states", 6))), cs.x, cs.y)
	var sv := str(opts.get("savages", d.get("savages", "normal")))
	if not savage_ids(data).has(sv):
		sv = str(d.get("savages", "normal"))
	out["savages"] = sv
	return out


static func size_ids(data) -> PackedStringArray:
	return PackedStringArray(data.new_game.get("map_size_order", []))


static func size_def(data, id: String) -> Dictionary:
	return (data.new_game.get("map_sizes", {}) as Dictionary).get(id, {})


static func size_name(data, id: String) -> String:
	var sz := size_def(data, id)
	return str(sz.get("name", id.capitalize()))


static func savage_ids(data) -> PackedStringArray:
	return PackedStringArray(data.new_game.get("savage_order", []))


static func savage_def(data, id: String) -> Dictionary:
	return (data.new_game.get("savages", {}) as Dictionary).get(id, {})


static func savage_name(data, id: String) -> String:
	return str(savage_def(data, id).get("name", id.capitalize()))


## Min and max rival kingdoms (x, y). The max is also capped by the races in
## rivals.json: one kingdom per race until step 15 adds more.
static func rival_range(data) -> Vector2i:
	var r: Dictionary = data.new_game.get("rivals", {})
	var races: int = (data.rivals.get("races", []) as Array).size()
	var hi := mini(int(r.get("max", 3)), races if races > 0 else 0)
	return Vector2i(mini(int(r.get("min", 0)), hi), hi)


static func city_state_range(data) -> Vector2i:
	var r: Dictionary = data.new_game.get("city_states", {})
	return Vector2i(int(r.get("min", 0)), int(r.get("max", 12)))


## Map width and height for a size id (falls back to setup.json).
static func map_dims(data, size_id: String) -> Vector2i:
	var sz := size_def(data, size_id)
	return Vector2i(int(sz.get("width", data.setup.get("map_width", 40))), int(sz.get("height", data.setup.get("map_height", 28))))


## A short line for the menus: "Continents · Large · 3 rivals · 6 city states · Normal savages".
static func summary(data, opts: Dictionary) -> String:
	var o := normalized(data, opts)
	var rv := int(o["rivals"])
	var cs := int(o["city_states"])
	return "%s · %s · %s · %s · %s" % [data.map_type_name(str(o["map_type"])), size_name(data, str(o["map_size"])),
		"no rivals" if rv == 0 else ("%d rival%s" % [rv, "" if rv == 1 else "s"]),
		"no city states" if cs == 0 else ("%d city state%s" % [cs, "" if cs == 1 else "s"]),
		"no savages" if float(savage_def(data, str(o["savages"])).get("lairs", 1.0)) <= 0.0 else "%s savages" % savage_name(data, str(o["savages"])).to_lower()]


## A copy of `data` for one game with the choices applied. `data` itself is
## left as it was (the tables changed here are deep-copied first).
static func apply(data, opts: Dictionary):
	var o := normalized(data, opts)
	var g = data.clone()
	g.setup = data.setup.duplicate(true)
	g.rivals = data.rivals.duplicate(true)
	g.city_states = data.city_states.duplicate(true)
	g.savages = data.savages.duplicate(true)

	var base_w := float(data.setup.get("map_width", 40))
	var base_h := float(data.setup.get("map_height", 28))
	var dims := map_dims(data, str(o["map_size"]))
	g.setup["map_width"] = dims.x
	g.setup["map_height"] = dims.y
	g.setup["map_type"] = str(o["map_type"])
	g.setup["seed"] = int(o["seed"])
	var area := (float(dims.x) * float(dims.y)) / maxf(base_w * base_h, 1.0)
	var reach := sqrt(area)

	# Savages: lair tiles scale with the map's area and the chosen level.
	var sv := savage_def(data, str(o["savages"]))
	var lairs := roundi(float(data.setup.get("savage_spawn_tiles", 0)) * area * float(sv.get("lairs", 1.0)))
	g.setup["savage_spawn_tiles"] = lairs
	var every := float(sv.get("spawn_every", 1.0))
	for k in ["spawn_every", "winter_spawn_every"]:
		if g.savages.has(k):
			g.savages[k] = maxi(1, roundi(float(g.savages[k]) * every))
	if g.savages.has("max_bands"):
		g.savages["max_bands"] = maxi(0, roundi(float(g.savages["max_bands"]) * float(sv.get("max_bands", 1.0)) * (area if lairs > 0 else 1.0)))
	if lairs <= 0:
		g.savages["max_bands"] = 0
	g.savages["first_spawn_round"] = maxi(1, int(g.savages.get("first_spawn_round", 4)) + int(sv.get("first_spawn_round", 0)))

	# Rivals and city states: how many, spaced to suit the map's size.
	var rs: Dictionary = g.rivals.get("setup", {})
	rs["count"] = int(o["rivals"])
	for k in ["min_player_distance", "ideal_distance", "min_spacing"]:
		if rs.has(k) and reach != 1.0:
			rs[k] = maxi(6, roundi(float(rs[k]) * reach))
	g.rivals["setup"] = rs
	var cs: Dictionary = g.city_states.get("setup", {})
	cs["count"] = int(o["city_states"])
	for k in ["min_player_distance", "min_spacing"]:
		if cs.has(k) and reach != 1.0:
			cs[k] = maxi(5, roundi(float(cs[k]) * reach))
	g.city_states["setup"] = cs
	return g


## The map for these choices and seed (seed 0 is not allowed here: pick one first).
static func generate_map(game_data, map_seed: int):
	return MapGenerator.generate(game_data, map_seed, {"map_type": str(game_data.setup.get("map_type", ""))})


## Start a game: per-game data, map (or `map` if one was already made for the
## same choices, e.g. the setup screen's preview) and GameSetup. The state
## remembers the choices in `game_options` (with the seed actually used).
static func start(data, opts: Dictionary, map = null):
	var o := normalized(data, opts)
	if int(o["seed"]) == 0:
		o["seed"] = randi_range(1, 2147483647)
	var g = apply(data, o)
	if map == null:
		map = generate_map(g, int(o["seed"]))
	var state = GameSetup.start(g, map)
	state.game_options = o
	return state
