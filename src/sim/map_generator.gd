## Builds a seeded, deterministic HexMap from setup data.
##
## Passes, in order:
##   1. Ocean: the lowest ocean_fraction of ALL tiles by elevation, with elevation
##      pushed down near the map edges so seas mostly ring the land.
##   2. Coast: every ocean tile touching land becomes coast, so land never borders
##      ocean directly.
##   3. Land terrain by noise *rank* (lakes, mountains, hills, swamp, forest,
##      plains, grassland), as shares of the land tiles, so every map has the mix
##      set in setup.json. Lakes touching salt water join the coast instead.
##      No lake is a single tile (Arlo, Dec 15): a lone lake becomes the land
##      most common around it.
##   4. Rivers: every lake gets a river flowing downhill to the sea, then
##      river_sources extra rivers (scaled by map size) start in hills or mountains and run to the
##      nearest water. Each river ends in salt water or an earlier river, so the
##      water network is connected.
##   5. Savage lairs.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")
const HexMap = preload("res://src/sim/hex_map.gd")
const Tile = preload("res://src/sim/tile.gd")

const SALT := ["ocean", "coast"]


## `overrides` replaces top-level setup.json keys, e.g. {"map_type": "islands"} or a
## small map size for tests.
static func generate(data, map_seed: int, overrides: Dictionary = {}) -> HexMap:
	var setup: Dictionary = data.setup.duplicate(true)
	for k in overrides:
		setup[k] = overrides[k]
	# Map type preset, then any explicit "generation" overrides (tests use these).
	var gen: Dictionary = data.generation_params(str(setup.get("map_type", "")))
	var gen_overrides: Dictionary = setup.get("generation", {})
	for k in gen_overrides:
		gen[k] = gen_overrides[k]
	var width := int(setup.get("map_width", 40))
	var height := int(setup.get("map_height", 28))
	var freq := float(gen.get("noise_frequency", 0.08))
	var map := HexMap.new(width, height, map_seed)

	var elev_noise := _make_noise(map_seed, freq)
	var moist_noise := _make_noise(map_seed + 7919, freq * 1.3)
	var coords: Array[Vector2i] = []
	var raw_elev := {}
	var moist := {}
	var edge_dist := {}
	for row in height:
		for col in width:
			var c := Hex.offset_to_axial(col, row)
			# Sample noise in roughly-Euclidean space so features aren't skewed.
			var x: float = col + 0.5 * (row & 1)
			var y: float = row * 0.866
			coords.append(c)
			raw_elev[c] = elev_noise.get_noise_2d(x, y)
			moist[c] = moist_noise.get_noise_2d(x, y)
			edge_dist[c] = mini(mini(col, width - 1 - col), mini(row, height - 1 - row))

	var n := coords.size()
	var assigned := {}
	var elev := {}
	if str(gen.get("script", "")) == "continents":
		_continents(coords, edge_dist, moist, gen, map_seed, width, height, assigned, elev)
	else:
		_noise_terrain(coords, raw_elev, moist, edge_dist, gen, assigned, elev, map_seed)
	var inlets := _shape_inlets(coords, assigned, elev)
	_shape_lakes(coords, assigned, elev)
	_drop_single_lakes(coords, assigned, elev)
	var elev_rank := _ranks(coords, elev)

	# 4. Rivers.
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	# river_sources is set for a map of river_reference_tiles tiles; bigger maps get more.
	var ref_tiles := maxf(1.0, float(gen.get("river_reference_tiles", n)))
	var sources := roundi(float(gen.get("river_sources", 4)) * float(n) / ref_tiles)
	_carve_rivers(coords, assigned, elev_rank, sources, rng, inlets)

	for c in coords:
		map.add_tile(Tile.new(c, str(assigned[c])))

	# 5. Lairs (own RNG stream so river changes don't reshuffle them).
	_place_lairs(map, coords, setup, map_seed)
	return map


## The noise map types: sea is the lowest ocean_fraction of all tiles by noise
## elevation (pushed down near the edges), then land terrain by noise rank.
## Fills `assigned` (coord -> terrain) and `elev` (coord -> elevation used by the rivers).
static func _noise_terrain(coords: Array[Vector2i], raw_elev: Dictionary, moist: Dictionary,
		edge_dist: Dictionary, gen: Dictionary, assigned: Dictionary, elev: Dictionary,
		map_seed: int = 0) -> void:
	var n := coords.size()
	# Elevation as a rank in [0, 1], lowered near the edges so oceans ring the land.
	var noise_rank := _ranks(coords, raw_elev)
	var edge_width := maxf(1.0, float(gen.get("edge_ocean_width", 5)))
	var edge_strength := float(gen.get("edge_ocean_strength", 0.7))
	for c in coords:
		var near_edge := maxf(0.0, 1.0 - float(edge_dist[c]) / edge_width)
		elev[c] = float(noise_rank[c]) - edge_strength * near_edge * near_edge
	var elev_rank := _ranks(coords, elev)

	# 1-2. Ocean, then coast wherever ocean meets land.
	var by_elev := _sorted_by(coords, elev)
	var ocean_n := int(n * float(gen.get("ocean_fraction", 0.22)))
	for i in ocean_n:
		assigned[by_elev[i]] = "ocean"
	for i in ocean_n:
		var c: Vector2i = by_elev[i]
		for nb in Hex.neighbors(c):
			if edge_dist.has(nb) and not assigned.has(nb):
				assigned[c] = "coast"
				break

	# 3. Land terrain, as shares of the land tiles.
	var land := _unassigned(coords, assigned)
	var land_n := land.size()
	var land_by_elev := _sorted_by(land, elev)
	var lake_n := int(land_n * float(gen.get("lake_fraction", 0.04)))
	var mountain_n := int(land_n * float(gen.get("mountain_fraction", 0.08)))
	var hills_n := int(land_n * float(gen.get("hills_fraction", 0.14)))
	# Lakes are basins inland (Arlo, Dec 16: closer to real-world topography),
	# not the low strips along the shore.
	var inland := _distance_to(coords, _matching(coords, assigned, SALT))
	var lake_spots := _inland_lake_spots(land, inland, elev_rank, lake_n, gen, map_seed)
	for c in lake_spots:
		assigned[c] = "lake"
	for i in mini(mountain_n, land_n):
		var m: Vector2i = land_by_elev[land_n - 1 - i]
		if not assigned.has(m):
			assigned[m] = "mountains"
	for i in clampi(hills_n, 0, maxi(0, land_n - mountain_n)):
		var h: Vector2i = land_by_elev[land_n - 1 - mountain_n - i]
		if not assigned.has(h):
			assigned[h] = "hills"
	# Lakes that ended up touching a converted lake-coast join the coast too,
	# repeated until none do (a chain of lake tiles can run back up the scan
	# order; the 156 x 107 map showed this).
	var spread := true
	while spread:
		spread = false
		for c in coords:
			if assigned.get(c, "") == "lake" and _touches(c, assigned, SALT):
				assigned[c] = "coast"
				spread = true

	# Swamps: wet and low.
	var rest := _unassigned(coords, assigned)
	var moist_rank := _ranks(coords, moist)
	var wetness := {}
	for c in rest:
		wetness[c] = float(moist_rank[c]) - 0.5 * float(elev_rank[c])
	var by_wet := _sorted_by(rest, wetness)
	by_wet.reverse()
	var swamp_n := mini(int(land_n * float(gen.get("swamp_fraction", 0.08))), by_wet.size())
	for i in swamp_n:
		assigned[by_wet[i]] = "swamp"

	# Forest on the wettest of what's left; plains on the driest; grassland between.
	rest = _unassigned(coords, assigned)
	var by_moist := _sorted_by(rest, moist)
	by_moist.reverse()
	var forest_n := mini(int(land_n * float(gen.get("forest_fraction", 0.26))), by_moist.size())
	var plains_n := int((by_moist.size() - forest_n) * float(gen.get("plains_fraction_of_rest", 0.4)))
	for i in by_moist.size():
		var c: Vector2i = by_moist[i]
		if i < forest_n:
			assigned[c] = "forest"
		elif i >= by_moist.size() - plains_n:
			assigned[c] = "plains"
		else:
			assigned[c] = "grassland"

## The continents script (map_types.json "script": "continents"): 3 to 5 big
## land masses, kept apart by straits at least continent_gap tiles wide, in one
## ocean that reaches every map edge, plus small islands out at sea. Salt water
## shut in by land becomes lakes, and more lakes sit well inland. Deserts of
## dunes lie on the west coasts (the dry side of the prevailing winds), inside
## the desert_band of latitudes. Fills `assigned` and `elev` like _noise_terrain.
static func _continents(coords: Array[Vector2i], edge_dist: Dictionary, moist: Dictionary,
		gen: Dictionary, map_seed: int, width: int, height: int,
		assigned: Dictionary, elev: Dictionary) -> void:
	var n := coords.size()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([map_seed, "continents"])
	var w_e := float(width)
	var h_e := float(height) * 0.866
	var land_share := 1.0 - float(gen.get("ocean_fraction", 0.5))

	# Continent centres, spread apart inside the map.
	var k := rng.randi_range(int(gen.get("continents_min", 3)), int(gen.get("continents_max", 5)))
	var centres: Array[Vector2] = []
	var min_d := sqrt(w_e * h_e / float(k)) * 0.8
	var mx := float(gen.get("continent_margin", 0.16))
	while centres.size() < k:
		centres.clear()
		var tries := 0
		while centres.size() < k and tries < 600:
			tries += 1
			var p := Vector2(rng.randf_range(mx, 1.0 - mx) * w_e, rng.randf_range(mx, 1.0 - mx) * h_e)
			var ok := true
			for q in centres:
				if q.distance_to(p) < min_d:
					ok = false
					break
			if ok:
				centres.append(p)
		min_d *= 0.9
	# Each continent an ellipse of its own size, shape and heading.
	var base_r := sqrt(w_e * h_e * land_share / (float(k) * PI))
	var shapes: Array = []  # [centre, half-width, half-height, cos, sin, radius]
	for ctr in centres:
		var r := base_r * sqrt(rng.randf_range(0.75, 1.3)) * 1.2
		var aspect := rng.randf_range(0.6, 1.6)
		var ang := rng.randf_range(0.0, PI)
		shapes.append([ctr, r * sqrt(aspect), r / sqrt(aspect), cos(ang), sin(ang), r])

	var coast_noise := _make_noise(hash([map_seed, "coastline"]), float(gen.get("coast_noise_frequency", 0.045)))
	var strength := float(gen.get("coast_noise_strength", 0.5))
	var gap := float(gen.get("continent_gap", 8))
	var edge_width := maxf(1.0, float(gen.get("edge_ocean_width", 6)))
	var edge_strength := float(gen.get("edge_ocean_strength", 0.9))
	var pos := {}
	var score := {}
	var owner := {}
	for c in coords:
		var off := Hex.axial_to_offset(c)
		var p := Vector2(off.x + 0.5 * (off.y & 1), off.y * 0.866)
		pos[c] = p
		var d1 := INF
		var d2 := INF
		var i1 := 0
		for i in shapes.size():
			var sh: Array = shapes[i]
			var v: Vector2 = p - (sh[0] as Vector2)
			var u := v.x * float(sh[3]) + v.y * float(sh[4])
			var w := -v.x * float(sh[4]) + v.y * float(sh[3])
			var d := sqrt(pow(u / float(sh[1]), 2.0) + pow(w / float(sh[2]), 2.0))
			if d < d1:
				d2 = d1
				d1 = d
				i1 = i
			elif d < d2:
				d2 = d
		owner[c] = i1
		var near_edge := maxf(0.0, 1.0 - float(edge_dist[c]) / edge_width)
		var sc := 1.0 - d1 + strength * coast_noise.get_noise_2d(p.x, p.y) - edge_strength * near_edge * near_edge
		# A strait between two continents: roughly within gap/2 tiles of the line between them.
		if shapes.size() > 1 and (d2 - d1) * float(shapes[i1][5]) < gap:
			sc = -10.0
		score[c] = sc
	var by_score := _sorted_by(coords, score)
	by_score.reverse()
	var land := {}
	var land_n := int(n * land_share * (1.0 - float(gen.get("island_share", 0.06))))
	for i in mini(land_n, n):
		var c: Vector2i = by_score[i]
		if float(score[c]) <= -10.0:
			break
		land[c] = true

	# Islands out at sea, well clear of the continents and each other.
	var sea_dist := _distance_to(coords, land)
	var spots: Array[Vector2i] = []
	var min_gap := int(gen.get("island_min_gap", 4))
	for c in coords:
		if int(sea_dist[c]) >= min_gap + 3 and int(edge_dist[c]) >= 3:
			spots.append(c)
	_shuffle(spots, rng)
	var want := roundi(float(n) * float(gen.get("islands_per_1000_tiles", 0.6)) / 1000.0)
	var island_r: Array = gen.get("island_radius", [1, 3])
	var islands: Array[Vector2i] = []
	for c in spots:
		if islands.size() >= want:
			break
		var r := rng.randi_range(int(island_r[0]), int(island_r[1]))
		if int(sea_dist[c]) < min_gap + r + 1:
			continue
		var clear := true
		for o in islands:
			if Hex.distance(c, o) < 2 * int(island_r[1]) + min_gap + 2:
				clear = false
				break
		if not clear:
			continue
		islands.append(c)
		for t in Hex.within(c, r):
			if not edge_dist.has(t) or int(edge_dist[t]) < 2:
				continue
			var p: Vector2 = pos[t]
			# Ragged edges: the outer ring is land only where the noise is high.
			if Hex.distance(c, t) == r and r > 0 and coast_noise.get_noise_2d(p.x * 3.0, p.y * 3.0) < 0.0:
				continue
			land[t] = true

	# One ocean: salt water that can't reach the map edge is shut in, so it's a lake.
	var sea := {}
	var queue: Array[Vector2i] = []
	for c in coords:
		if not land.has(c) and int(edge_dist[c]) == 0:
			sea[c] = true
			queue.append(c)
	var qi := 0
	while qi < queue.size():
		for nb in Hex.neighbors(queue[qi]):
			if edge_dist.has(nb) and not land.has(nb) and not sea.has(nb):
				sea[nb] = true
				queue.append(nb)
		qi += 1
	for c in coords:
		if land.has(c):
			continue
		if sea.has(c):
			assigned[c] = "ocean"
		else:
			assigned[c] = "lake"
	# Coast wherever the ocean meets land (land never touches ocean).
	for c in coords:
		if assigned.get(c, "") != "ocean":
			continue
		for nb in Hex.neighbors(c):
			if land.has(nb):
				assigned[c] = "coast"
				break

	# Height: noise, rising inland, so mountains and hills sit in the interiors.
	var inland := _distance_to(coords, _matching(coords, assigned, SALT))
	var height_noise := _make_noise(hash([map_seed, "height"]), float(gen.get("noise_frequency", 0.06)))
	var raw := {}
	for c in coords:
		var p: Vector2 = pos[c]
		raw[c] = height_noise.get_noise_2d(p.x, p.y)
	var noise_rank := _ranks(coords, raw)
	var inland_ref := maxf(1.0, float(gen.get("inland_reference", 12)))
	for c in coords:
		if assigned.has(c):
			elev[c] = -1.0 + 0.01 * float(inland[c]) if assigned[c] != "lake" else -0.5
		else:
			elev[c] = 0.6 * float(noise_rank[c]) + 0.4 * minf(1.0, float(inland[c]) / inland_ref)

	var land_list := _unassigned(coords, assigned)
	var land_count := land_list.size()
	# Lakes inside the big land, at least lake_min_inland tiles from the sea.
	var lake_n := int(land_count * float(gen.get("lake_fraction", 0.035)))
	for c in _inland_lake_spots(land_list, inland, elev, lake_n, gen, map_seed):
		assigned[c] = "lake"

	land_list = _unassigned(coords, assigned)
	var by_elev := _sorted_by(land_list, elev)
	var mountain_n := mini(int(land_count * float(gen.get("mountain_fraction", 0.08))), by_elev.size())
	var hills_n := clampi(int(land_count * float(gen.get("hills_fraction", 0.14))), 0, by_elev.size() - mountain_n)
	for i in mountain_n:
		assigned[by_elev[by_elev.size() - 1 - i]] = "mountains"
	for i in hills_n:
		assigned[by_elev[by_elev.size() - 1 - mountain_n - i]] = "hills"

	# Deserts on the west coasts, inside the desert band of latitudes.
	var rest := _unassigned(coords, assigned)
	var moist_rank := _ranks(coords, moist)
	var reach := maxi(1, int(gen.get("desert_reach", 10)))
	var band: Array = gen.get("desert_band", [0.2, 0.8])
	var desert_score := {}
	var desert_spots: Array[Vector2i] = []
	for c in rest:
		var wd := west_coast_distance(c, assigned, edge_dist, reach + 1)
		if wd > reach or coast_distance(c, assigned, edge_dist, wd + 1, 0) <= wd:
			continue  # too far from the west coast, or nearer the east one
		var lat := float(c.y) / maxf(1.0, float(height - 1))
		if lat < float(band[0]) or lat > float(band[1]):
			continue
		var mid := 1.0 - absf(lat - 0.5 * (float(band[0]) + float(band[1]))) / maxf(0.01, 0.5 * (float(band[1]) - float(band[0])))
		desert_score[c] = (1.0 - float(moist_rank[c])) + 0.8 * (1.0 - float(wd) / float(reach)) + 0.4 * mid
		desert_spots.append(c)
	var by_dry := _sorted_by(desert_spots, desert_score)
	by_dry.reverse()
	var desert_n := mini(int(land_count * float(gen.get("desert_fraction", 0.07))), by_dry.size())
	for i in desert_n:
		assigned[by_dry[i]] = "desert"

	# Swamps: wet and low. Then forest, plains and grassland by moisture.
	rest = _unassigned(coords, assigned)
	var elev_rank := _ranks(coords, elev)
	var wetness := {}
	for c in rest:
		wetness[c] = float(moist_rank[c]) - 0.5 * float(elev_rank[c])
	var by_wet := _sorted_by(rest, wetness)
	by_wet.reverse()
	var swamp_n := mini(int(land_count * float(gen.get("swamp_fraction", 0.08))), by_wet.size())
	for i in swamp_n:
		assigned[by_wet[i]] = "swamp"
	_fill_open_land(coords, assigned, moist, land_count, gen)


## Forest on the wettest open land, plains on the driest, grassland between.
static func _fill_open_land(coords: Array[Vector2i], assigned: Dictionary, moist: Dictionary,
		land_n: int, gen: Dictionary) -> void:
	var rest := _unassigned(coords, assigned)
	var by_moist := _sorted_by(rest, moist)
	by_moist.reverse()
	var forest_n := mini(int(land_n * float(gen.get("forest_fraction", 0.26))), by_moist.size())
	var plains_n := int((by_moist.size() - forest_n) * float(gen.get("plains_fraction_of_rest", 0.4)))
	for i in by_moist.size():
		var c: Vector2i = by_moist[i]
		if i < forest_n:
			assigned[c] = "forest"
		elif i >= by_moist.size() - plains_n:
			assigned[c] = "plains"
		else:
			assigned[c] = "grassland"


## Tiles walked due west from `c` before reaching salt water; `cap` when there
## is none that close (or the map edge comes first).
static func west_coast_distance(c: Vector2i, assigned: Dictionary, on_map: Dictionary, cap: int) -> int:
	return coast_distance(c, assigned, on_map, cap, 3)


## Like west_coast_distance, walking in Hex.DIRECTIONS[dir] (0 = east, 3 = west).
static func coast_distance(c: Vector2i, assigned: Dictionary, on_map: Dictionary, cap: int, dir: int) -> int:
	var at := c
	for i in range(1, cap + 1):
		at = at + Hex.DIRECTIONS[dir]
		if not on_map.has(at):
			return cap
		if SALT.has(assigned.get(at, "")):
			return i
	return cap


## Steps from each tile to the nearest tile in `targets` (a set); tiles with no
## target anywhere get a large number.
static func _distance_to(coords: Array[Vector2i], targets: Dictionary) -> Dictionary:
	var dist := {}
	var queue: Array[Vector2i] = []
	for c in coords:
		if targets.has(c):
			dist[c] = 0
			queue.append(c)
	var on_map := {}
	for c in coords:
		on_map[c] = true
	var i := 0
	while i < queue.size():
		var c := queue[i]
		for nb in Hex.neighbors(c):
			if on_map.has(nb) and not dist.has(nb):
				dist[nb] = int(dist[c]) + 1
				queue.append(nb)
		i += 1
	for c in coords:
		if not dist.has(c):
			dist[c] = 1 << 20
	return dist


## The set of tiles whose assigned terrain is in `terrains`.
static func _matching(coords: Array[Vector2i], assigned: Dictionary, terrains: Array) -> Dictionary:
	var out := {}
	for c in coords:
		if terrains.has(assigned.get(c, "")):
			out[c] = true
	return out


## Lakes drain to the sea first, then extra rivers run from highland sources.
static func _carve_rivers(coords: Array[Vector2i], assigned: Dictionary, elev_rank: Dictionary,
		extra_sources: int, rng: RandomNumberGenerator, inlets: Array[Vector2i] = []) -> void:
	var has_salt := false
	for c in coords:
		if SALT.has(assigned[c]):
			has_salt = true
			break
	if not has_salt:
		return

	# One river per lake (connected group of lake tiles), towards salt water or an earlier river.
	var seen := {}
	for c in coords:
		if assigned[c] != "lake" or seen.has(c):
			continue
		var group := _flood(c, assigned, "lake")
		for g in group:
			seen[g] = true
		_carve_path(group, assigned, elev_rank, ["ocean", "coast", "river"])

	# A river down each old sea inlet (_shape_inlets), from its far end to the sea.
	for c in inlets:
		if assigned[c] == "river" or SALT.has(assigned[c]) or assigned[c] == "lake":
			continue
		var start: Array[Vector2i] = [c]
		_carve_path(start, assigned, elev_rank, ["ocean", "coast", "lake", "river"], true)

	# Extra rivers from hills/mountains not already beside water, to the nearest water.
	var sources: Array[Vector2i] = []
	for c in coords:
		var t: String = assigned[c]
		if (t == "hills" or t == "mountains") and not _touches(c, assigned, ["ocean", "coast", "lake", "river"]):
			sources.append(c)
	_shuffle(sources, rng)
	var made := 0
	for c in sources:
		if made >= extra_sources:
			break
		if assigned[c] == "river" or _touches(c, assigned, ["river"]):
			continue  # an earlier river already passes here
		var start: Array[Vector2i] = [c]
		if _carve_path(start, assigned, elev_rank, ["ocean", "coast", "lake", "river"], true):
			made += 1


## Cheapest downhill-preferring path from `starts` to any tile whose terrain is in
## `goals`; its land tiles become river. With `include_start`, the start tiles
## become river too. Returns false when no goal is reachable.
static func _carve_path(starts: Array[Vector2i], assigned: Dictionary, elev_rank: Dictionary,
		goals: Array, include_start: bool = false) -> bool:
	var start_set := {}
	for s in starts:
		start_set[s] = true
	var dist := {}
	var prev := {}
	var heap: Array = []
	for s in starts:
		dist[s] = 0.0
		_heap_push(heap, [0.0, s.y, s.x, s])
	var goal: Variant = null
	while not heap.is_empty():
		var item: Array = _heap_pop(heap)
		var cost: float = item[0]
		var c: Vector2i = item[3]
		if cost > float(dist.get(c, INF)):
			continue
		if not start_set.has(c) and goals.has(assigned[c]):
			goal = c
			break
		for nb in Hex.neighbors(c):
			if not assigned.has(nb) or start_set.has(nb):
				continue
			var t: String = assigned[nb]
			if not goals.has(t) and (t == "ocean" or t == "coast" or t == "lake"):
				continue  # never cut through water that isn't a goal
			var step := 1.0 + 4.0 * float(elev_rank[nb])
			if t == "mountains":
				step += 6.0
			var nd := cost + step
			if nd < float(dist.get(nb, INF)):
				dist[nb] = nd
				prev[nb] = c
				_heap_push(heap, [nd, nb.y, nb.x, nb])
	if goal == null:
		return false
	var walk: Vector2i = goal
	while prev.has(walk):
		walk = prev[walk]
		if start_set.has(walk):
			if include_start:
				assigned[walk] = "river"
			break
		assigned[walk] = "river"
	return true


static func _place_lairs(map: HexMap, coords: Array[Vector2i], setup: Dictionary, map_seed: int) -> void:
	var eligible: Array = setup.get("savage_spawn_terrains", [])
	var candidates: Array[Vector2i] = []
	for c in coords:
		if eligible.has(map.get_tile(c).terrain):
			candidates.append(c)

	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	_shuffle(candidates, rng)

	var want := int(setup.get("savage_spawn_tiles", 8))
	var min_dist := int(setup.get("savage_spawn_min_distance", 5))
	var placed: Array[Vector2i] = []
	for c in candidates:
		if placed.size() >= want:
			break
		var far_enough := true
		for p in placed:
			if Hex.distance(c, p) < min_dist:
				far_enough = false
				break
		if far_enough:
			placed.append(c)
	# Small or crowded maps: fill the rest ignoring spacing.
	for c in candidates:
		if placed.size() >= want:
			break
		if not placed.has(c):
			placed.append(c)
	for c in placed:
		map.get_tile(c).savage_spawn = true


## Deterministic Fisher-Yates shuffle.
static func _shuffle(list: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := list[i]
		list[i] = list[j]
		list[j] = tmp


## True when any on-map neighbour of `c` has a terrain in `terrains`.
static func _touches(c: Vector2i, assigned: Dictionary, terrains: Array) -> bool:
	for nb in Hex.neighbors(c):
		if terrains.has(assigned.get(nb, "")):
			return true
	return false


## Narrow sea inlets become river valleys (Arlo, Dec 16: thin necks of water
## "should be river tiles", "closer to real world topography"). Sea water keeps
## every tile within one step of a tile ringed by sea (off the map counts as
## sea); the rest (one- and two-wide arms winding into the land) becomes low
## flat land, and the ocean beside it becomes coast. Returns, for each arm of
## two or more tiles, its tile farthest from the sea, where _carve_rivers
## starts a river that runs back down the old arm.
static func _shape_inlets(coords: Array[Vector2i], assigned: Dictionary, elev: Dictionary) -> Array[Vector2i]:
	var keep := {}
	for c in coords:
		if not SALT.has(assigned.get(c, "")):
			continue
		var ringed := true
		for nb in Hex.neighbors(c):
			if assigned.has(nb) and not SALT.has(assigned[nb]):
				ringed = false
				break
		if ringed:
			keep[c] = true
			for nb in Hex.neighbors(c):
				keep[nb] = true
	var arm := {}
	for c in coords:
		if SALT.has(assigned.get(c, "")) and not keep.has(c):
			arm[c] = true
	var out: Array[Vector2i] = []
	if arm.is_empty():
		return out
	for c in arm:
		_make_lowland(c, assigned)
	for c in coords:
		if assigned.get(c, "") == "ocean":
			for nb in Hex.neighbors(c):
				if assigned.has(nb) and not SALT.has(assigned[nb]):
					assigned[c] = "coast"
					break
	# One river start per arm: the tile farthest from the sea that is left.
	var to_sea := _distance_to(coords, _matching(coords, assigned, SALT))
	var seen := {}
	for c in arm:
		if seen.has(c):
			continue
		var group: Array[Vector2i] = [c]
		seen[c] = true
		var i := 0
		while i < group.size():
			for nb in Hex.neighbors(group[i]):
				if arm.has(nb) and not seen.has(nb):
					seen[nb] = true
					group.append(nb)
			i += 1
		if group.size() < 2:
			continue
		var far: Vector2i = group[0]
		for g in group:
			if int(to_sea.get(g, 0)) > int(to_sea.get(far, 0)):
				far = g
		out.append(far)
	return out


## The `lake_n` land tiles where lakes go: at least lake_min_inland tiles from
## the sea, where the lake noise is high and the land is low (`low`: 0 low .. 1
## high), so lakes gather in round basins in the lowlands. Noise blobs are
## lake_noise_frequency wide; _shape_lakes later trims what isn't a basin.
static func _inland_lake_spots(land: Array[Vector2i], inland: Dictionary, low: Dictionary,
		lake_n: int, gen: Dictionary, map_seed: int) -> Array[Vector2i]:
	var lake_noise := _make_noise(hash([map_seed, "lakes"]), float(gen.get("lake_noise_frequency", 0.06)))
	var score := {}
	var spots: Array[Vector2i] = []
	for c in land:
		if int(inland.get(c, 0)) >= int(gen.get("lake_min_inland", 3)):
			var off := Hex.axial_to_offset(c)
			var p := Vector2(off.x + 0.5 * (off.y & 1), off.y * 0.866)
			score[c] = lake_noise.get_noise_2d(p.x, p.y) - 0.3 * float(low.get(c, 0.0))
			spots.append(c)
	var ranked := _sorted_by(spots, score)
	ranked.reverse()
	var out: Array[Vector2i] = []
	for i in mini(lake_n, ranked.size()):
		out.append(ranked[i])
	return out


## Lakes are round basins, at least two tiles wide (Arlo, Dec 16: "Lakes should
## have a minimum width of 2", then: the thin necks "should be river tiles ...
## closer to real world topography"). A lake keeps every tile within one step of
## a tile ringed by lake on all sides (a wide basin); a small lake with no such
## tile stays only if it is a compact pond (fits around one tile and is two
## wide). Every other lake tile (long strips, necks, narrow arms) becomes low
## land along the old channel, so the lake's river (_carve_rivers) runs down it
## to the sea, the way a river drains a real lake.
static func _shape_lakes(coords: Array[Vector2i], assigned: Dictionary, elev: Dictionary) -> void:
	var keep := {}
	for c in coords:
		if assigned.get(c, "") != "lake":
			continue
		var ringed := true
		for nb in Hex.neighbors(c):
			if assigned.get(nb, "") != "lake":
				ringed = false
				break
		if ringed:
			keep[c] = true
			for nb in Hex.neighbors(c):
				keep[nb] = true
	# Small compact ponds with no ringed tile.
	var seen := {}
	for c in coords:
		if assigned.get(c, "") != "lake" or seen.has(c):
			continue
		var body := _flood(c, assigned, "lake")
		var has_core := false
		for g in body:
			seen[g] = true
			if keep.has(g):
				has_core = true
		if has_core or not _is_pond(body, assigned):
			continue
		for g in body:
			keep[g] = true
	var channel: Array[Vector2i] = []
	for c in coords:
		if assigned.get(c, "") == "lake" and not keep.has(c):
			channel.append(c)
	for c in channel:
		var low := float(elev.get(c, 0.0))
		_make_lowland(c, assigned)
		elev[c] = low
	# Where two basins only touch at a corner, the pinch becomes land too.
	for _pass in 6:
		var changed := false
		for c in coords:
			if assigned.get(c, "") == "lake" and _lake_is_thin(c, assigned):
				var low := float(elev.get(c, 0.0))
				_make_lowland(c, assigned)
				elev[c] = low
				changed = true
		if not changed:
			break


## A pond: 3 to 7 lake tiles that all sit around one tile, with none thin.
static func _is_pond(body: Array[Vector2i], assigned: Dictionary) -> bool:
	if body.size() < 3 or body.size() > 7:
		return false
	for g in body:
		if _lake_is_thin(g, assigned):
			return false
	for centre in body + Hex.neighbors(body[0]):
		var fits := true
		for g in body:
			if Hex.distance(centre, g) > 1:
				fits = false
				break
		if fits:
			return true
	return false


## Turns lake tile `c` into the flat land most common around it (grassland when
## there is none): the floor of an old channel, ready for a river.
static func _make_lowland(c: Vector2i, assigned: Dictionary) -> void:
	var count := {}
	var best := ""
	for nb in Hex.neighbors(c):
		var t: String = assigned.get(nb, "")
		if not ["grassland", "plains", "forest", "swamp", "desert"].has(t):
			continue
		count[t] = int(count.get(t, 0)) + 1
		if best == "" or int(count[t]) > int(count[best]):
			best = t
	assigned[c] = best if best != "" else "grassland"


## True when `c` (a lake) is in no triangle of lake tiles or pinches its lake into a neck.
static func _lake_is_thin(c: Vector2i, assigned: Dictionary) -> bool:
	var ring := Hex.neighbors(c)
	var wet: Array[bool] = []
	for nb in ring:
		wet.append(assigned.get(nb, "") == "lake")
	if not wet.has(true):
		return false  # a lone lake: _drop_single_lakes handles it
	var triangle := false
	var runs := 0
	for d in 6:
		if wet[d] and wet[(d + 1) % 6]:
			triangle = true
		if wet[d] and not wet[(d + 5) % 6]:
			runs += 1
	return not triangle or runs > 1


## Turns `c` into the land terrain most common around it (ties: the first side's),
## at the height of the land around it.
static func _make_land(c: Vector2i, assigned: Dictionary, elev: Dictionary) -> void:
	var count := {}
	var best := ""
	var height := 0.0
	var land := 0
	for nb in Hex.neighbors(c):
		var t: String = assigned.get(nb, "")
		if t == "" or t == "ocean" or t == "coast" or t == "lake" or t == "river":
			continue
		count[t] = int(count.get(t, 0)) + 1
		if best == "" or int(count[t]) > int(count[best]):
			best = t
		height += float(elev.get(nb, 0.0))
		land += 1
	assigned[c] = best if best != "" else "grassland"
	if land > 0:
		elev[c] = height / float(land)


## A lake with no other lake beside it (Arlo, Dec 15: "let's not allow single
## lake tiles") becomes the land terrain most common around it (ties: the first
## side's), at the height of the land around it.
static func _drop_single_lakes(coords: Array[Vector2i], assigned: Dictionary, elev: Dictionary) -> void:
	for c in coords:
		if assigned.get(c, "") == "lake" and not _touches(c, assigned, ["lake"]):
			_make_land(c, assigned, elev)


## All tiles of `terrain` connected to `start`.
static func _flood(start: Vector2i, assigned: Dictionary, terrain: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = [start]
	var seen := {start: true}
	var i := 0
	while i < out.size():
		for nb in Hex.neighbors(out[i]):
			if not seen.has(nb) and assigned.get(nb, "") == terrain:
				seen[nb] = true
				out.append(nb)
		i += 1
	return out


## Min-heap on [cost, y, x, coord]; ties broken by coordinate for determinism.
static func _less(a: Array, b: Array) -> bool:
	if a[0] != b[0]:
		return a[0] < b[0]
	if a[1] != b[1]:
		return a[1] < b[1]
	return a[2] < b[2]


static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		@warning_ignore("integer_division")
		var parent := (i - 1) / 2
		if not _less(heap[i], heap[parent]):
			break
		var tmp: Array = heap[i]
		heap[i] = heap[parent]
		heap[parent] = tmp
		i = parent


static func _heap_pop(heap: Array) -> Array:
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
		if l < heap.size() and _less(heap[l], heap[smallest]):
			smallest = l
		if r < heap.size() and _less(heap[r], heap[smallest]):
			smallest = r
		if smallest == i:
			break
		var tmp: Array = heap[i]
		heap[i] = heap[smallest]
		heap[smallest] = tmp
		i = smallest
	return top


static func _make_noise(noise_seed: int, freq: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	return noise


static func _unassigned(coords: Array[Vector2i], assigned: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in coords:
		if not assigned.has(c):
			out.append(c)
	return out


## Ascending by value; ties broken by coordinate so results never depend on sort stability.
static func _sorted_by(list: Array[Vector2i], values: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	out.assign(list)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var va: float = values[a]
		var vb: float = values[b]
		if va != vb:
			return va < vb
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out


## Map each coord to its rank in [0, 1] by value.
static func _ranks(list: Array[Vector2i], values: Dictionary) -> Dictionary:
	var sorted := _sorted_by(list, values)
	var out := {}
	var denom := maxf(1.0, float(sorted.size() - 1))
	for i in sorted.size():
		out[sorted[i]] = float(i) / denom
	return out
