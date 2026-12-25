## Draws the hex map in 2.5D isometric for the current season and handles tile selection.
## Tiles are raised blocks (terrain elevation) drawn back to front. Each tile's
## top is a sprite baked from the KayKit Medieval Hexagon Pack (CC0, Kay Lousberg;
## assets/tiles, see tools/bake_tiles.gd), as are cities and improvements;
## `TileArt` picks which. Tints, fog and the vignette give the dark fantasy look;
## all view settings come from data/view.json.
##
## Speed (the map is 90 x 62): the terrain is split into bands of rows, each its
## own child node holding one mesh (tops, walls, outlines and border lines in
## draw order) plus its glyphs. A band is rebuilt only when something on it
## changes (`refresh`), and bands off screen are skipped by the engine. Things
## that change often (units, highlights, hover, selection) are drawn by a
## separate overlay node on top. Territory borders and the drifting fog are
## their own nodes between the land and the overlay, so borders always read.
extends Node2D

signal tile_selected(coord: Vector2i)

const HexLayout = preload("res://src/view/hex_layout.gd")
const IsoMapGeometry = preload("res://src/view/iso_map_geometry.gd")
const TileArt = preload("res://src/view/tile_art.gd")
const Tile = preload("res://src/sim/tile.gd")
const GameState = preload("res://src/sim/game_state.gd")
const Savages = preload("res://src/sim/savages.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")

const VIEW_CONFIG_PATH := "res://data/view.json"
const OUTLINE_COLOR := Color(0, 0, 0, 0.35)
const SELECT_COLOR := Color("#e8c15a")
const LAIR_COLOR := Color("#5b0f12")
const LAIR_RIM_COLOR := Color("#c23b2e")
const RAVAGED_COLOR := Color("#2a1208")
const STONE_COLOR := Color("#3a3640")
const ROOF_COLOR := Color("#1a1719")
const TIMBER_COLOR := Color("#6b4a2a")
const LANTERN_COLOR := Color("#f2a83b")
const WAGON_COVER := Color("#e8dcc2")
const WAGON_WOOD := Color("#5a3b22")
const BORDER_SHADOW := Color(0.02, 0.03, 0.08, 0.85)
## Rows of tiles per terrain band. 2 since Dec 24 (was 6): a change rebuilds
## its band and the two beside it, about 15 ms a band on the full-size map.
const BAND_ROWS := 2
## Hex direction index (Hex.DIRECTIONS) -> index of the top-face edge facing it
## (edge i runs from corner i to corner i + 1; see HexLayout.corners).
const DIR_TO_EDGE := [0, 5, 4, 3, 2, 1]
const Hex = preload("res://src/sim/hex.gd")
const Supply = preload("res://src/sim/supply.gd")
const UiStyle = preload("res://src/ui/ui_style.gd")

var layout: HexLayout
var geometry: IsoMapGeometry
var state: GameState
var selected: Vector2i
var has_selection := false
## Groups of tiles outlined in a highlight colour (unit reach, build sites):
## an Array of [Array[Vector2i], Color].
var _highlight_groups: Array = []
## Route preview for march orders: tiles in order and, per tile, the round
## the piece gets there (1 = this round). Empty when none is shown.
var _route: Array = []
## The red attack arrow (Arlo, Dec 17): tiles from the army to its target.
var _attack_arrow: Array = []
var _arrow_t: float = 0.0
var _route_rounds: Array = []
## The citizens tab: for each tile the city can work, [coord, yields, worked].
## Each tile shows what it makes as icons (one per whole unit) and a dark
## circle in its lower left, filled by a golden figure when someone works it.
var _citizen_view: Array = []
## Merge effects playing (Arlo, Dec 16: the three tiles dissolve to gold and
## one larger building takes their place): {"members", "merged", "t", "swapped"}.
var _merge_fx: Array = []
## Tiles of a merge still showing their old buildings until the effect swaps them.
var _merge_hold := {}
## The tile under the mouse pointer (PC), outlined thinly.
var hovered: Vector2i
var has_hover := false
var _shade_left := 0.25
var _shade_right := 0.45
var _city_font: Font = null
var _bands: Array[TerrainBand] = []
var _overlay: Overlay
var _borders: BorderLayer
var _fog: FogLayer
var _flip: FlipLayer
var _flip_time := 0.0
var _flip_bands: Array[int] = []
var art: TileArt
var atlas: Texture2D
var _atlas_size := Vector2.ONE
var _cfg := {}
var _world_tint := Color.WHITE
var _building_tint := Color.WHITE
var _wall_color := Color("#1d1820")
var _wall_mix := 0.65
var _grid_alpha := 0.1
var _ravaged_darken := 0.45
## Water terrains that take shore tiles (view.json tile_art.shore_terrains).
var _shore_terrains: Array = ["coast"]
## coord -> owner id of the city there (rebuilt on refresh).
var _city_owner := {}
## coord -> the city model tier drawn there (1 = smallest; view.json city_tiers).
var _city_tier := {}
var _tiers_known := false
var _ripple: RippleLayer
var _rise: RiseLayer
## Tiles whose finished improvement is rising out of the map: the band draws
## an empty socket there and the builder on it is hidden until it lands.
var _rise_hold := {}
## Finished improvements waiting for a season change to end: [coord, delay].
var _rise_queue: Array = []
## Set while building the rising tile's own meshes, so they show the tile.
var _rise_meshing := false
## River waterfalls (Arlo, Dec 15; view.json river_falls). coord -> the height a
## river tile is drawn at; upper tile -> [[side, drop in pixels], ...] for each
## waterfall down its wall; lower tile -> [side, ...] where a fall lands (foam).
var _river_level := {}
var _falls := {}
var _foam := {}
## tile -> [[side, outward], ...]: white water on the tile's top at that side,
## running out over the edge (outward) or in from it, where a fall is hidden.
var _rapids := {}
## A river's first tile -> the side its spring waterfall comes down (its river
## piece opens toward that side, so the fall lands in the water).
var _spring_side := {}
## Inland lakes (Dec 15, Arlo: lakes above the sea, rivers only run downhill):
## lake tile -> the height its whole lake is drawn at, lakes.below_land under
## the lowest land around it.
var _lake_level := {}
var _terrain_mat: ShaderMaterial = null
## Ripples waiting for the season change to finish (coords).
var _ripple_queue: Array[Vector2i] = []
## Camp tiles -> owner (roads run into camps as they do into cities).
var _camp_owner := {}
## Whose supply zone, lines and cut-off camps the overlay shows (-1: none).
## main.gd sets it while an army or engineer is selected, or with the
## Logistics view (L). Settings: view.json supply_view.
var supply_owner := -1
var _supply_mesh: ArrayMesh = null
var _supply_cut: Array = []  # camp coords with no supply line
## Season sweep (season change): while it runs, bands not yet flipped keep
## drawing the old season. `_wave_order` lists band indices in flip order
## (visible bands top to bottom first, then the rest); `_wave_done` is how many
## have flipped. `_drawn_season` is the season the map shows when no sweep runs.
var _drawn_season := ""
var _wave_old := ""
var _wave_order: Array[int] = []
var _wave_flipped := {}
var _wave_done := 0
var _wave_t := 0.0
var _wave_delay := 0.0
var _wave_time := 0.0
## When true, a season change waits for `start_season_sweep` instead of flipping
## every tile at once (main.gd sets it while the season transition is on).
var animate_seasons := false
var _last_zoom := -1.0


## One band of rows: a cached mesh of its tiles plus their glyphs.
class TerrainBand extends Node2D:
	var view
	var coords: Array[Vector2i] = []
	var mesh: ArrayMesh
	var signature := 0
	## The season `signature` was taken in (a season change re-checks the band).
	var sig_season := ""
	## Each tile's vertices in `mesh`: coord -> Vector2i(first, end). The card
	## flip slices a tile's old-season look out of the band with these.
	var ranges := {}

	func _draw() -> void:
		if mesh != null:
			draw_mesh(mesh, view.atlas)
		view._draw_glyphs(self, coords)


## Territory lines for the whole map, above the land and fog.
class BorderLayer extends Node2D:
	var mesh: ArrayMesh

	func _draw() -> void:
		if mesh != null:
			draw_mesh(mesh, null)


## Drifting mist over the land (a noise shader on one big rectangle).
class FogLayer extends Node2D:
	var rect := Rect2()

	func _draw() -> void:
		draw_rect(rect, Color.WHITE)


## Season change, card flip (Dec 13, Arlo: "Can the tiles litterly flip"): the
## tiles on screen, each drawn on its own, turning over like a card around its
## vertical axis in a ripple. The old season shows until a tile is edge-on, then
## the new one on its back. The bands under it are hidden while it runs.
class FlipLayer extends Node2D:
	var view
	## Each entry is a card: [coords (Array[Vector2i]), pivot, start delay,
	## old mesh, new mesh]. A card is one tile, or a small square of tiles when
	## very many are on screen (view.json season_transition flip_max_cards).
	var tiles: Array = []
	var t := 0.0
	var tile_time := 0.45
	var lift := 8.0

	func phase_of(entry: Array) -> float:
		return clampf((t - float(entry[2])) / tile_time, 0.0, 1.0)

	func _draw() -> void:
		for e in tiles:
			var ph := phase_of(e)
			var mesh: ArrayMesh = e[3] if ph < 0.5 else e[4]
			if mesh != null:
				if ph <= 0.0 or ph >= 1.0:
					draw_mesh(mesh, view.atlas)
				else:
					var ang := ph * PI
					var s := cos(ang)
					var sx := maxf(absf(s), 0.03)
					var c: Vector2 = e[1]
					var up := sin(ang) * lift
					# Scale x about the card's centre and raise it a little mid-flip.
					var xf := Transform2D(Vector2(sx, 0.0), Vector2(0.0, 1.0), Vector2(c.x - sx * c.x, -up))
					var shade := lerpf(0.55, 1.0, absf(s))
					draw_mesh(mesh, view.atlas, xf, Color(shade, shade, shade))
			if ph <= 0.0 or ph >= 1.0:
				view._draw_glyphs(self, e[0])


## The ripple through the tiles around a city when it is founded or grows into
## a bigger model (Arlo, Dec 14): copies of the tiles near the city rise and
## settle in a wave running outward. Settings: view.json city_ripple.
class RippleLayer extends Node2D:
	var view
	## Each ripple: {"t": seconds, "tiles": [[coord, centre, ring, mesh], ...]}
	## with the tiles back to front.
	var ripples: Array = []
	var amplitude := 5.0
	var speed := 6.0
	var tile_time := 0.45
	var radius := 3
	var brighten := 0.12

	func busy() -> bool:
		return not ripples.is_empty()

	func duration() -> float:
		return float(radius) / maxf(speed, 0.01) + tile_time

	func step(delta: float) -> void:
		for r in ripples:
			r["t"] = float(r["t"]) + delta
		ripples = ripples.filter(func(r) -> bool: return float(r["t"]) < duration())
		visible = not ripples.is_empty()
		queue_redraw()

	func _draw() -> void:
		for r in ripples:
			var t := float(r["t"])
			for e in r["tiles"]:
				var ring := int(e[2])
				var ph := (t - float(ring) / maxf(speed, 0.01)) / tile_time
				if ph <= 0.0 or ph >= 1.0 or e[3] == null:
					continue
				# Smaller lift farther out, so the wave dies away at the edge.
				var falloff := 1.0 - float(ring) / float(radius + 1)
				var up := sin(ph * PI) * amplitude * falloff
				var shade := 1.0 + brighten * sin(ph * PI) * falloff
				draw_mesh(e[3], view.atlas, Transform2D(0.0, Vector2(0.0, -up)), Color(shade, shade, shade))


## A finished improvement rising out of the map (Arlo, Dec 17: "the builder
## should temporary disappear, and a animation should play where the tile
## raises off the map and is replaced by the new improvement"). The tile lifts
## out of a dark socket, turns into its new look at the top with a burst of
## light, then drops back into place with a puff of dust. Settings: view.json
## improvement_rise. The burst and dust are drawn on the overlay.
class RiseLayer extends Node2D:
	var view
	## Each: {"c": coord, "t": seconds (negative while waiting its turn),
	## "center": Vector2, "old": ArrayMesh, "new": ArrayMesh}
	var rises: Array = []
	var lift_time := 0.5
	var hang := 0.3
	var drop_time := 0.45
	var height := 28.0
	var grow := 0.06

	func busy() -> bool:
		return not rises.is_empty()

	func duration() -> float:
		return lift_time + hang + drop_time

	## The moment the old look turns into the new one.
	func swap_time() -> float:
		return lift_time + hang * 0.5

	## How high the tile is at time `t`, 0..1 of `height`.
	func rise_of(t: float) -> float:
		if t <= 0.0:
			return 0.0
		if t < lift_time:
			var k := t / lift_time
			return 1.0 - (1.0 - k) * (1.0 - k)  # quick out of the socket, slowing at the top
		if t < lift_time + hang:
			return 1.0 + 0.04 * sin((t - lift_time) / hang * PI)
		var f := clampf((t - lift_time - hang) / drop_time, 0.0, 1.0)
		return 1.0 - f * f  # falls back faster and faster

	func _draw() -> void:
		for r in rises:
			var t := float(r["t"])
			if t <= 0.0:
				continue
			var mesh: ArrayMesh = r["old"] if t < swap_time() else r["new"]
			if mesh == null:
				continue
			var k := rise_of(t)
			var c: Vector2 = r["center"]
			var s := 1.0 + grow * k
			var up := height * k
			var xf := Transform2D(Vector2(s, 0.0), Vector2(0.0, s), Vector2(c.x - s * c.x, c.y - s * c.y - up))
			var glow := 1.0 + 0.6 * maxf(0.0, 1.0 - absf(t - swap_time()) / 0.18)
			draw_mesh(mesh, view.atlas, xf, Color(glow, glow, glow * 0.9))


## Everything above the terrain.
class Overlay extends Node2D:
	var view

	func _draw() -> void:
		view._draw_overlay(self)


func _init() -> void:
	var cfg := load_view_config()
	layout = HexLayout.new(float(cfg.get("hex_size", 48.0)), float(cfg.get("iso_y_scale", 0.6)))
	geometry = IsoMapGeometry.new(layout, float(cfg.get("height_unit", 10.0)), float(cfg.get("base_thickness", 6.0)))
	_shade_left = float(cfg.get("wall_shade_left", 0.25))
	_shade_right = float(cfg.get("wall_shade_right", 0.45))
	_cfg = cfg
	_world_tint = _cfg_color("world_tint", Color.WHITE)
	_building_tint = _cfg_color("building_tint", Color.WHITE)
	_wall_color = _cfg_color("wall_color", _wall_color)
	_wall_mix = float(cfg.get("wall_mix", _wall_mix))
	_grid_alpha = float(cfg.get("grid_alpha", _grid_alpha))
	_ravaged_darken = float(cfg.get("ravaged_darken", _ravaged_darken))
	_flip_max_step = float(cfg.get("season_transition", {}).get("flip_max_step", _flip_max_step))
	_shore_terrains = cfg.get("tile_art", {}).get("shore_terrains", _shore_terrains)
	art = TileArt.new(cfg)
	for err in art.errors:
		push_error(err)
	atlas = load(TileArt.ATLAS_PNG) as Texture2D
	if atlas == null:
		push_error("Missing tile atlas %s (run tools/bake_tiles.gd)" % TileArt.ATLAS_PNG)
	else:
		_atlas_size = Vector2(atlas.get_size())


func _cfg_color(key: String, fallback: Color) -> Color:
	var v := str(_cfg.get(key, ""))
	return Color.html(v) if Color.html_is_valid(v) else fallback


func _cfg_color_in(group: String, key: String, fallback: Color) -> Color:
	var d: Dictionary = _cfg.get(group, {})
	var v := str(d.get(key, ""))
	return Color.html(v) if Color.html_is_valid(v) else fallback


static func load_view_config() -> Dictionary:
	if not FileAccess.file_exists(VIEW_CONFIG_PATH):
		push_warning("Missing %s, using default view settings" % VIEW_CONFIG_PATH)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(VIEW_CONFIG_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("Could not parse %s, using default view settings" % VIEW_CONFIG_PATH)
		return {}
	return parsed


func bind(game_state: GameState) -> void:
	state = game_state
	state.season_changed.connect(_on_season_changed)
	state.terrain_changed.connect(_on_terrain_changed)
	has_selection = false
	_drawn_season = state.season()
	_wave_old = ""
	_wave_order.clear()
	_wave_flipped.clear()
	_flip_time = 0.0
	_plan_rivers()
	geometry.build(state.map.tiles.keys(), draw_elevation)
	for b in _bands:
		remove_child(b)
		b.queue_free()
	_bands.clear()
	_band_of.clear()
	_borders_built_for = []
	_merges_built_for = -1
	for n in [_overlay, _borders, _fog, _flip, _ripple, _rise]:
		if n != null:
			remove_child(n)
			n.queue_free()
	_clear_flip_prep()
	var by_band := {}
	for c in geometry.order:
		@warning_ignore("integer_division")
		var key: int = c.y / BAND_ROWS if c.y >= 0 else -1
		if not by_band.has(key):
			by_band[key] = []
		by_band[key].append(c)
	var keys := by_band.keys()
	keys.sort()
	for key in keys:
		var band := TerrainBand.new()
		band.view = self
		band.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		band.material = _terrain_material()
		for c in by_band[key]:
			band.coords.append(c)
		add_child(band)
		_bands.append(band)
	_flip = FlipLayer.new()
	_flip.view = self
	_flip.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_flip.material = _terrain_material()
	_flip.visible = false
	add_child(_flip)
	_flip_bands.clear()
	_ripple = RippleLayer.new()
	_ripple.view = self
	_ripple.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_ripple.material = _terrain_material()
	_ripple.visible = false
	var rc: Dictionary = _cfg.get("city_ripple", {})
	_ripple.radius = int(rc.get("radius", 3))
	_ripple.amplitude = layout.size * float(rc.get("amplitude", 0.12))
	_ripple.speed = float(rc.get("speed", 6.0))
	_ripple.tile_time = float(rc.get("tile_time", 0.45))
	_ripple.brighten = float(rc.get("brighten", 0.12))
	add_child(_ripple)
	_rise = RiseLayer.new()
	_rise.view = self
	_rise.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_rise.material = _terrain_material()
	_rise.visible = false
	var ic: Dictionary = _cfg.get("improvement_rise", {})
	_rise.lift_time = float(ic.get("lift_time", 0.5))
	_rise.hang = float(ic.get("hang", 0.3))
	_rise.drop_time = float(ic.get("drop_time", 0.45))
	_rise.height = layout.size * float(ic.get("height", 0.55))
	_rise.grow = float(ic.get("grow", 0.06))
	add_child(_rise)
	_rise_hold.clear()
	_rise_queue.clear()
	_city_tier.clear()
	_tiers_known = false
	_ripple_queue.clear()
	_fog = _make_fog()
	add_child(_fog)
	_borders = BorderLayer.new()
	add_child(_borders)
	_overlay = Overlay.new()
	_overlay.view = self
	_overlay.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(_overlay)
	refresh()


func _make_fog() -> FogLayer:
	var fog := FogLayer.new()
	var f: Dictionary = _cfg.get("fog", {})
	var b := geometry.bounds().grow(layout.size * 4.0)
	fog.rect = b
	if float(f.get("density", 0.0)) <= 0.0:
		fog.visible = false
		return fog
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 4
	var img := noise.get_seamless_image(256, 256)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://src/view/fog.gdshader")
	mat.set_shader_parameter("noise_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("fog_color", _cfg_color_in("fog", "color", Color(0.55, 0.53, 0.66)))
	mat.set_shader_parameter("density", float(f.get("density", 0.3)))
	mat.set_shader_parameter("noise_scale", float(f.get("scale", 0.0012)))
	var sp: Array = f.get("speed", [0.006, 0.003])
	mat.set_shader_parameter("speed", Vector2(float(sp[0]), float(sp[1])))
	mat.set_shader_parameter("low", float(f.get("low", 0.45)))
	mat.set_shader_parameter("high", float(f.get("high", 0.85)))
	fog.material = mat
	return fog


## Rebuild the terrain bands whose tiles changed (owner, improvement, terrain,
## ravage, season) and redraw the overlay. A changed band also rebuilds the
## bands next to it, whose border lines may face the changed tiles.
func refresh() -> void:
	if state == null:
		return
	_city_owner.clear()
	var grew: Array[Vector2i] = []
	for city in state.cities:
		_city_owner[city.coord] = city.owner_id
		var tier := city_tier(city.population)
		if _tiers_known and tier > int(_city_tier.get(city.coord, 0)):
			grew.append(city.coord)
		_city_tier[city.coord] = tier
	_tiers_known = true
	_camp_owner.clear()
	for camp in state.camps:
		_camp_owner[camp.coord] = camp.owner_id
	_supply_mesh = null
	# Only bands that may have changed are checked (Tile.look_changed, cities,
	# camps, rising and merging tiles, a new season): the old full pass built a
	# signature string for every tile on the map, about 90 ms each refresh.
	var check := {}
	if _band_of.is_empty():
		for i in _bands.size():
			for c in _bands[i].coords:
				_band_of[c] = i
		for i in _bands.size():
			check[i] = true
	else:
		var marks: Array = Tile.look_changed.keys()
		marks.append_array(_changed_keys(_last_city_owner, _city_owner))
		marks.append_array(_changed_keys(_last_city_tier, _city_tier))
		marks.append_array(_changed_keys(_last_camp_owner, _camp_owner))
		var holds := _merge_hold.duplicate()
		holds.merge(_rise_hold)
		marks.append_array(_changed_keys(_last_holds, holds))
		for c in marks:
			if _band_of.has(c):
				check[_band_of[c]] = true
		for i in _bands.size():
			if _bands[i].mesh == null or _bands[i].sig_season != band_season(i):
				check[i] = true
	Tile.look_changed.clear()
	_last_city_owner = _city_owner.duplicate()
	_last_city_tier = _city_tier.duplicate()
	_last_camp_owner = _camp_owner.duplicate()
	_last_holds = _merge_hold.duplicate()
	_last_holds.merge(_rise_hold)
	var dirty := {}
	for i in check:
		var band := _bands[i]
		var season := band_season(i)
		var sig := _band_signature(band, season)
		if sig != band.signature or band.mesh == null:
			band.signature = sig
			band.sig_season = season
			for j in [i - 1, i, i + 1]:
				if j >= 0 and j < _bands.size():
					dirty[j] = true
		band.sig_season = season
	for i in dirty:
		_rebuild_band(_bands[i], band_season(i))
		_flip_prepared.erase(i)  # its new-season look is out of date too
	if not dirty.is_empty():
		# Border lines follow owners (tiles, cities, camps); the merged list follows merges.
		var owners := [Tile.owner_version, _last_city_owner.hash(), _last_camp_owner.hash()]
		if owners != _borders_built_for or _borders.mesh == null:
			_borders_built_for = owners
			_borders.mesh = _build_border_mesh()
			_borders.queue_redraw()
		if Tile.merge_version != _merges_built_for:
			_merges_built_for = Tile.merge_version
			_collect_merged_groups()
	_overlay.queue_redraw()
	for c in grew:
		ripple(c)


## Coord -> band index, built on the first refresh after bind; and what the
## last refresh saw, to find what changed since.
var _band_of := {}
var _borders_built_for: Array = []
var _merges_built_for := -1
var _last_city_owner := {}
var _last_city_tier := {}
var _last_camp_owner := {}
var _last_holds := {}


## Keys whose value differs between two dictionaries (added, removed or changed).
static func _changed_keys(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for k in after:
		if not before.has(k) or before[k] != after[k]:
			out.append(k)
	for k in before:
		if not after.has(k):
			out.append(k)
	return out


## The season band `i` is drawn in: the old one until the sweep reaches it.
func band_season(i: int) -> String:
	if _wave_old != "" and not _wave_flipped.has(i):
		return _wave_old
	return state.season()


## Flip the tiles to the new season in a sweep: bands on screen top to bottom
## over `seconds` (after `delay`), then the rest. Called by main.gd from the
## season transition; does nothing if no change is waiting.
func start_season_sweep(delay: float, seconds: float) -> void:
	if _wave_old == "":
		return
	if _wave_old == state.season():
		_wave_old = ""
		return
	if _start_card_flip(delay, seconds):
		return
	var view_rect := get_viewport().get_canvas_transform().affine_inverse() * get_viewport_rect()
	var on_screen: Array = []
	var off_screen: Array[int] = []
	for i in _bands.size():
		var top := INF
		var bottom := -INF
		for c in _bands[i].coords:
			var y: float = geometry.centers[c].y
			top = minf(top, y)
			bottom = maxf(bottom, y)
		if bottom + layout.size >= view_rect.position.y and top - layout.size <= view_rect.end.y:
			on_screen.append([top, i])
		else:
			off_screen.append(i)
	on_screen.sort()
	_wave_order.clear()
	for e in on_screen:
		_wave_order.append(int(e[1]))
	_wave_order.append_array(off_screen)
	_wave_flipped.clear()
	_wave_done = 0
	_wave_t = 0.0
	_wave_delay = delay
	_wave_time = maxf(seconds, 0.01)
	_wave_visible = on_screen.size()


## The card flip (Dec 13; made lighter Dec 18): every tile on screen (plus a
## margin) turns over like a card in a sweep from the left edge of the screen to
## the right (view.json season_transition flip_direction; "ripple" turns them
## from the middle out instead), starting after `delay`, over `seconds`.
##
## Dec 18, Arlo: the flip had stopped showing. It used to give up when more than
## 1,600 tiles were on screen (about zoom 0.45, easy to pass on the bigger maps)
## and built two meshes for every tile at once. Now: the old look of each tile is
## sliced out of the band meshes already on screen; the new season is built one
## band per frame from the moment the season changes (during the end-turn burn
## and the blur), and those bands then simply become the map, so nothing is
## built twice; with many tiles on screen, neighbouring tiles turn together as
## one small square card (flip_max_cards), so the draw count stays flat at any
## zoom; and a slow frame no longer skips the animation (the flip clock moves at
## most flip_max_step seconds a frame). Returns false, and the plain band sweep
## runs instead, only when there is no flip layer.
func _start_card_flip(delay: float, seconds: float) -> bool:
	if _flip == null:
		return false
	var visible_bands := _bands_on_screen()
	if visible_bands.is_empty():
		return false
	_flip_wanted = [delay, seconds, visible_bands]
	_flip_old_season = _wave_old
	for i in visible_bands:
		if not _flip_queue.has(i) and not _flip_prepared.has(i):
			_flip_queue.append(i)
	# Bands still waiting go first, the ones on screen in screen order.
	_flip_queue.sort_custom(func(x: int, y: int) -> bool: return (x in visible_bands) and not (y in visible_bands) or ((x in visible_bands) == (y in visible_bands) and x < y))
	_try_begin_card_flip()
	return true


## Band indices with a tile in the flipped area (the screen plus a margin).
func _bands_on_screen() -> Array[int]:
	var out: Array[int] = []
	var area := _flip_area()
	for i in _bands.size():
		for c in _bands[i].coords:
			if area.has_point(geometry.centers[c]):
				out.append(i)
				break
	return out


func _flip_area() -> Rect2:
	var view_rect := get_viewport().get_canvas_transform().affine_inverse() * get_viewport_rect()
	return view_rect.grow(layout.size * 3.0)


## Build the new season's look for one waiting band (called once a frame while
## a season change waits or the flip is about to start).
func _prepare_flip_band() -> void:
	if _flip_queue.is_empty() or _flip_target == "":
		return
	var i: int = _flip_queue.pop_front()
	if i >= _bands.size():
		return
	var ranges := {}
	var mesh := _build_band_mesh(_bands[i].coords, _flip_target, ranges)
	_flip_prepared[i] = [mesh, ranges, _band_signature(_bands[i], _flip_target)]


## Start turning the tiles once every band on screen has its new look.
func _try_begin_card_flip() -> void:
	if _flip_wanted.is_empty():
		return
	var bands: Array[int] = _flip_wanted[2]
	for i in bands:
		if not _flip_prepared.has(i):
			return
	var delay := float(_flip_wanted[0])
	var seconds := float(_flip_wanted[1])
	_flip_wanted = []
	_flip_queue.clear()  # bands that scrolled off screen meanwhile: built later
	var tr: Dictionary = _cfg.get("season_transition", {})
	var area := _flip_area()
	var view_rect := get_viewport().get_canvas_transform().affine_inverse() * get_viewport_rect()
	# Tiles on screen, back to front, and how big a card is (1 tile, or k by k).
	var picked: Array[Vector2i] = []
	for i in bands:
		for c in _bands[i].coords:
			if area.has_point(geometry.centers[c]):
				picked.append(c)
	var max_cards := maxi(int(tr.get("flip_max_cards", 900)), 1)
	var k := maxi(int(ceil(sqrt(float(picked.size()) / float(max_cards)))), 1)
	var card_of := {}
	var cards: Array = []  # [coords]
	for c in picked:
		@warning_ignore("integer_division")
		var col: int = c.x + (c.y - (c.y & 1)) / 2
		var key := Vector2i(floori(float(col) / k), floori(float(c.y) / k))
		if not card_of.has(key):
			card_of[key] = cards.size()
			var list: Array[Vector2i] = []
			cards.append(list)
		cards[int(card_of[key])].append(c)
	# Old look: slices of the band meshes on screen; new look: the prepared bands.
	var old_src := {}
	var new_src := {}
	for i in bands:
		var band := _bands[i]
		if band.mesh != null and not band.ranges.is_empty():
			old_src[i] = [band.mesh.surface_get_arrays(0), band.ranges]
		var prep: Array = _flip_prepared[i]
		if prep[0] != null:
			new_src[i] = [(prep[0] as ArrayMesh).surface_get_arrays(0), prep[1]]
	var band_of := {}
	for i in bands:
		for c in _bands[i].coords:
			band_of[c] = i
	var new_season := state.season()
	var mid := view_rect.get_center()
	var reach := maxf(view_rect.size.length() * 0.5, 1.0)
	var sweep_left := area.position.x
	var sweep_width := maxf(area.size.x, 1.0)
	var left_to_right := str(tr.get("flip_direction", "left_to_right")) == "left_to_right"
	var tile_time := clampf(float(tr.get("flip_tile_time", 0.45)), 0.05, seconds)
	var spread := maxf(seconds - tile_time, 0.0)
	_flip.tiles.clear()
	for card in cards:
		var pivot := Vector2.ZERO
		for c in card:
			pivot += geometry.centers[c]
		pivot /= float(card.size())
		var d := flip_delay_fraction(pivot, sweep_left, sweep_width) if left_to_right else clampf(pivot.distance_to(mid) / reach, 0.0, 1.0)
		var old_mesh := _slice_mesh(card, band_of, old_src)
		if old_mesh == null:
			old_mesh = _build_band_mesh(card, _flip_old_season)
		var new_mesh := _slice_mesh(card, band_of, new_src)
		if new_mesh == null:
			new_mesh = _build_band_mesh(card, new_season)
		_flip.tiles.append([card, pivot, d * spread, old_mesh, new_mesh])
	_flip_bands = bands
	for i in bands:
		_bands[i].visible = false
	var off_screen: Array[int] = []
	for i in _bands.size():
		if not (i in bands):
			off_screen.append(i)
	_wave_order.clear()
	_wave_order.append_array(bands)
	_wave_order.append_array(off_screen)
	_wave_flipped.clear()
	_wave_done = 0
	_wave_visible = bands.size()
	_flip.t = -maxf(delay, 0.0)
	_flip.tile_time = tile_time
	_flip.lift = layout.size * float(tr.get("flip_lift", 0.18)) * sqrt(float(k))
	_flip_time = spread + tile_time
	_flip.visible = true
	_flip.queue_redraw()


## One mesh of the tiles `card` cut out of the band arrays in `src`
## (band index -> [mesh arrays, ranges]); null if any tile is missing.
func _slice_mesh(card: Array[Vector2i], band_of: Dictionary, src: Dictionary) -> ArrayMesh:
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	for c in card:
		var i: int = band_of.get(c, -1)
		if not src.has(i):
			return null
		var arrays: Array = src[i][0]
		var ranges: Dictionary = src[i][1]
		if not ranges.has(c):
			continue  # nothing drawn on this tile
		var r: Vector2i = ranges[c]
		verts.append_array((arrays[Mesh.ARRAY_VERTEX] as PackedVector2Array).slice(r.x, r.y))
		uvs.append_array((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array).slice(r.x, r.y))
		cols.append_array((arrays[Mesh.ARRAY_COLOR] as PackedColorArray).slice(r.x, r.y))
	if verts.is_empty():
		return null
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_TEX_UV] = uvs
	out[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return mesh


## After the tiles have turned: put one band in the new season (the prepared
## look when it is still current, else built now). Once the bands on screen
## are done the flip layer gives way to them.
func _card_flip_step() -> void:
	if _wave_done < _wave_order.size():
		var i := _wave_order[_wave_done]
		var band := _bands[i]
		_wave_flipped[i] = true
		var prep: Array = _flip_prepared.get(i, [])
		if not prep.is_empty() and int(prep[2]) == _band_signature(band, state.season()):
			band.mesh = prep[0]
			band.ranges = prep[1]
			band.signature = int(prep[2])
			band.sig_season = state.season()
			band.queue_redraw()
		else:
			_rebuild_band(band, state.season())
		_flip_prepared.erase(i)
		_wave_done += 1
	if _wave_done >= _wave_visible:
		_end_card_flip()
	if _wave_done >= _wave_order.size():
		_wave_old = ""
		_wave_order.clear()
		_wave_flipped.clear()
		_drawn_season = state.season()
		_flip_time = 0.0
		_clear_flip_prep()


## Build band `band`'s mesh for `season`, with its tile ranges and signature.
func _rebuild_band(band: TerrainBand, season: String) -> void:
	var ranges := {}
	band.mesh = _build_band_mesh(band.coords, season, ranges)
	band.ranges = ranges
	band.signature = _band_signature(band, season)
	band.sig_season = season
	band.queue_redraw()


func _clear_flip_prep() -> void:
	_flip_queue.clear()
	_flip_prepared.clear()
	_flip_wanted = []
	_flip_target = ""


## How far through the card flip a tile at `center` starts turning (0 = first,
## at the left edge of the flipped area; 1 = last, at its right edge).
static func flip_delay_fraction(center: Vector2, left: float, width: float) -> float:
	return clampf((center.x - left) / maxf(width, 1.0), 0.0, 1.0)


## True while tiles are turning over (or about to: the new season is still
## being made ready for the tiles on screen).
func is_card_flipping() -> bool:
	return _flip != null and (_flip.visible or not _flip_wanted.is_empty())


func _end_card_flip() -> void:
	if _flip == null:
		return
	_flip.visible = false
	_flip.tiles.clear()
	for i in _flip_bands:
		if i < _bands.size():
			_bands[i].visible = true
	_flip_bands.clear()


## Flip any season change that is still waiting, at once (new map, sweep off).
func finish_season_sweep() -> void:
	_end_card_flip()
	_clear_flip_prep()
	_flip_time = 0.0
	if _wave_old == "":
		return
	_wave_old = ""
	_wave_order.clear()
	_wave_flipped.clear()
	_drawn_season = state.season()
	refresh()


var _wave_visible := 0
## Card flip set-up (Dec 18): the season the tiles turn to, band indices still
## to build in it, the built ones (index -> [mesh, ranges, signature]), and
## [delay, seconds, bands on screen] while the flip waits for them.
var _flip_target := ""
var _flip_old_season := ""
var _flip_queue: Array[int] = []
var _flip_prepared := {}
var _flip_wanted: Array = []
var _flip_max_step := 1.0 / 30.0


func _process(delta: float) -> void:
	_step_ripple(delta)
	_step_merge_fx(delta)
	_step_rise(delta)
	if not _attack_arrow.is_empty() and _overlay != null:
		_arrow_t += delta
		_overlay.queue_redraw()
	var z := get_viewport().get_canvas_transform().get_scale().x
	if absf(z - _last_zoom) > 0.002:
		_last_zoom = z
		if _overlay != null:
			_overlay.queue_redraw()  # name plates keep their size on screen
	if _flip_target != "" and not _flip_queue.is_empty():
		# One band of the new season a frame, from the moment the season changes.
		_prepare_flip_band()
		if not _flip_wanted.is_empty():
			_try_begin_card_flip()
		return
	if not _flip_wanted.is_empty():
		_try_begin_card_flip()
		return
	if _flip != null and _flip.visible:
		_flip.t += minf(delta, _flip_max_step)
		if _flip.t >= _flip_time:
			_card_flip_step()
		elif _flip.t >= 0.0:
			_flip.queue_redraw()
		return
	if _wave_old != "" and _wave_done < _wave_order.size() and _wave_done >= _wave_visible and _flip_time > 0.0:
		_card_flip_step()  # bands off screen, one a frame, after a card flip
		return
	if _wave_old == "" or _wave_order.is_empty():
		return
	_wave_t += delta
	var p := clampf((_wave_t - _wave_delay) / _wave_time, 0.0, 1.0)
	# Bands on screen flip one after another across the sweep; the rest at its end.
	var target := int(floor(p * float(_wave_visible))) if p < 1.0 else _wave_order.size()
	if target <= _wave_done:
		return
	while _wave_done < target:
		_wave_flipped[_wave_order[_wave_done]] = true
		_wave_done += 1
	if _wave_done >= _wave_order.size():
		_wave_old = ""
		_wave_order.clear()
		_wave_flipped.clear()
		_drawn_season = state.season()
	refresh()


func _band_signature(band: TerrainBand, season: String) -> int:
	var parts := PackedStringArray([season])
	for c in band.coords:
		var t = state.map.tiles[c]
		parts.append("%s%d%s%s%d%d%d%d%d" % [t.terrain, t.owner_id, t.improvement, t.merged, int(t.ravaged_seasons > 0), int(_city_owner.get(c, -1)) * 8 + int(_city_tier.get(c, 0)), t.road_owner, int(_camp_owner.get(c, -1)), int(_merge_hold.has(c)) + 2 * int(_rise_hold.has(c))])
	return "".join(parts).hash()


## Centre of a tile's raised top face in world space.
func world_pos_of(c: Vector2i) -> Vector2:
	return to_global(geometry.centers.get(c, Vector2.ZERO))


## World-space rectangle covering the whole map.
func world_rect() -> Rect2:
	return geometry.bounds()


## Select the tile drawn under a world position. Returns true if a tile was hit.
func select_at_world(world_pos: Vector2) -> bool:
	if state == null:
		return false
	var hit: Variant = geometry.pick(to_local(world_pos))
	if hit == null:
		return false
	selected = hit
	has_selection = true
	_redraw_overlay()
	tile_selected.emit(selected)
	return true


## Select a tile without emitting tile_selected (the caller already handled it).
func set_selected(c: Vector2i) -> void:
	selected = c
	has_selection = true
	_redraw_overlay()


## The tile drawn under a world position, or null.
func tile_at_world(world_pos: Vector2) -> Variant:
	if state == null:
		return null
	return geometry.pick(to_local(world_pos))


func clear_selection() -> void:
	has_selection = false
	_redraw_overlay()


## Replace all highlights with one group.
func set_highlights(coords: Array, color: Color) -> void:
	_highlight_groups.clear()
	add_highlights(coords, color)
	_redraw_overlay()


## Add a group of highlighted tiles on top of the existing ones.
func add_highlights(coords: Array, color: Color) -> void:
	if coords.is_empty():
		return
	_highlight_groups.append([coords.duplicate(), color])
	_redraw_overlay()


func clear_highlights() -> void:
	_citizen_view.clear()
	if _highlight_groups.is_empty():
		_redraw_overlay()
		return
	_highlight_groups.clear()
	_redraw_overlay()


## Show a march route: `path` (start first) with `rounds` from GameState.march_schedule.
func set_route(path: Array, rounds: Array) -> void:
	_route = path.duplicate()
	_route_rounds = rounds.duplicate()
	_redraw_overlay()


## Show the red attack arrow along `points` (the army's tile first, the
## target last); the arrowhead lands on the target.
func set_attack_arrow(points: Array) -> void:
	var pts: Array = []
	for c in points:
		if pts.is_empty() or pts[-1] != c:
			pts.append(c)
	_attack_arrow = pts if pts.size() > 1 else []
	_arrow_t = 0.0
	_redraw_overlay()


func clear_attack_arrow() -> void:
	if _attack_arrow.is_empty():
		return
	_attack_arrow.clear()
	_redraw_overlay()


func attack_arrow() -> Array:
	return _attack_arrow.duplicate()


func clear_route() -> void:
	if _route.is_empty():
		return
	_route.clear()
	_route_rounds.clear()
	_redraw_overlay()


## Show the citizens tab on the map (cleared by clear_highlights): `entries`
## holds [coord, yields {resource: amount}, worked] for each tile.
func set_citizen_view(entries: Array) -> void:
	_citizen_view = entries.duplicate()
	_redraw_overlay()


## How many icons each resource gets on a tile in the citizens view: one per
## whole unit (at least one when it makes any), in food, wood, stone, gold
## order, never more than `cap` in all.
static func citizen_icons(yields: Dictionary, cap: int) -> Array[String]:
	var out: Array[String] = []
	for k in ["food", "wood", "stone", "gold"]:
		var v := float(yields.get(k, 0.0))
		if v <= 0.0:
			continue
		for i in maxi(1, roundi(v)):
			if out.size() >= cap:
				return out
			out.append(k)
	return out


func set_hover(c: Variant) -> void:
	if c == null:
		if has_hover:
			has_hover = false
			_redraw_overlay()
		return
	if has_hover and hovered == c:
		return
	hovered = c
	has_hover = true
	_redraw_overlay()


func _redraw_overlay() -> void:
	if _overlay != null:
		_overlay.queue_redraw()


func _on_season_changed(_season_id: String) -> void:
	if hold_season_change():
		return
	_drawn_season = state.season()
	refresh()


## With `animate_seasons` on, keep drawing the old season until
## `start_season_sweep` (main.gd calls this first, since its signal handler runs
## before this node's). Returns true when the change is being held.
func hold_season_change() -> bool:
	if not animate_seasons or _drawn_season == "":
		return false
	if _wave_old == "":
		_wave_old = _drawn_season
	# Start building the new season's look for the bands on screen now, one a
	# frame, so the tiles can turn as soon as the title card is up.
	if _flip != null and _flip_target != state.season():
		_clear_flip_prep()
		_flip_target = state.season()
		_flip_queue = _bands_on_screen()
	return true

# --- City tiers and the ripple ---

## The model tier for a city of `population`: 1 + how many of view.json
## city_tiers.population thresholds (after the first) it has reached.
func city_tier(population: float) -> int:
	var steps: Array = _cfg.get("city_tiers", {}).get("population", [0, 8, 15, 25])
	var tier := 1
	for i in range(1, steps.size()):
		if population >= float(steps[i]):
			tier = i + 1
	return tier


## The building kind drawn for a city of `tier` (city_1 .. city_4), or the old
## single "city" sprite when the atlas has no tier models.
func city_sprite_kind(tier: int) -> String:
	var names: Array = _cfg.get("city_tiers", {}).get("sprites", ["city_1", "city_2", "city_3", "city_4"])
	if names.is_empty():
		return "city"
	var name := str(names[clampi(tier - 1, 0, names.size() - 1)])
	return name if art.building_sprite(name, Color.WHITE) != "" else "city"


## Start a ripple through the tiles around `c` (view.json city_ripple). Waits
## while the season change is on screen. Off with city_ripple.enabled false.
func ripple(c: Vector2i) -> void:
	if _ripple == null or not bool(_cfg.get("city_ripple", {}).get("enabled", true)):
		return
	if not geometry.centers.has(c):
		return
	_ripple_queue.append(c)


func _step_ripple(delta: float) -> void:
	if _ripple == null:
		return
	var season_busy := _wave_old != "" or (_flip != null and _flip.visible)
	if not season_busy:
		for c in _ripple_queue:
			_start_ripple(c)
		_ripple_queue.clear()
	if _ripple.busy():
		_ripple.step(delta)


func _start_ripple(c: Vector2i) -> void:
	var near := {}
	for n in Hex.within(c, _ripple.radius):
		if geometry.centers.has(n):
			near[n] = true
	var tiles: Array = []
	for n in geometry.order:
		if near.has(n):
			var one: Array[Vector2i] = [n]
			tiles.append([n, geometry.centers[n], Hex.distance(n, c), _build_band_mesh(one, state.season())])
	_ripple.ripples.append({"t": 0.0, "tiles": tiles})
	_ripple.visible = true


## True while a city ripple is running or waiting (tests and tools).
func ripple_active() -> bool:
	return _ripple != null and (_ripple.busy() or not _ripple_queue.is_empty())


func _on_terrain_changed(c: Vector2i) -> void:
	geometry.rebuild_tile(c, draw_elevation(c))
	refresh()


## River mouths: a river tile next to the sea or a lake is drawn as a shore
## tile at that water's height, with the river coming in through a channel cut
## in the beach (an estuary tile, tools/make_shores.py). The channel's banks
## sit `river_mouth.bank_height` above the water, so the river tile behind is
## drawn at that height and joins it without a step (Dec 15; before, the river
## tile stepped down halfway to a beach that met it with open water). Returns
## the shore terrain the mouth opens into, or "".
func river_mouth(c: Vector2i) -> String:
	var tile = state.map.get_tile(c)
	if tile == null or tile.terrain != "river":
		return ""
	var best := ""
	for d in 6:
		var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
		if n != null and _shore_terrains.has(n.terrain):
			if best == "" or state.data.terrain_elevation(n.terrain) < state.data.terrain_elevation(best):
				best = n.terrain
	return best


## A river mouth's sides: {"water": mask of sides that are water (the map edge,
## water terrains and other mouths), "river": the side its river comes in from
## (a river tile that is not a mouth itself; -1 if none), "rivers": all such
## sides}. Extra river sides (a fork right at the mouth) are drawn as land.
func mouth_sides(c: Vector2i) -> Dictionary:
	var water := 0
	var rivers: Array[int] = []
	for d in 6:
		var nc: Vector2i = c + Hex.DIRECTIONS[d]
		var n = state.map.get_tile(nc)
		if n == null:
			water |= 1 << d
		elif n.terrain == "river":
			if river_mouth(nc) != "":
				water |= 1 << d
			else:
				rivers.append(d)
		elif state.data.terrain_water(n.terrain) != "":
			water |= 1 << d
	var river := -1
	if not rivers.is_empty():
		# Prefer the river side facing most directly away from the water.
		var best := -1.0
		for d in rivers:
			var score := 0.0
			for w in 6:
				if water & (1 << w):
					score += float(mini(absi(d - w), 6 - absi(d - w)))
			if score > best:
				best = score
				river = d
	return {"water": water, "river": river, "rivers": rivers}


## The height a tile is drawn at (terrain elevation; a river mouth at its
## water, and the river tile feeding a mouth at the estuary's bank height).
func draw_elevation(c: Vector2i) -> float:
	var tile = state.map.get_tile(c)
	if tile.terrain != "river":
		if _lake_level.has(c):
			return float(_lake_level[c])
		return state.data.terrain_elevation(tile.terrain)
	if _river_level.has(c):
		return float(_river_level[c])
	return _river_base_elevation(c)


## A river tile's height before the waterfall steps: a mouth at its water, the
## tile feeding a mouth at the estuary's bank height, any other at the river's.
func _river_base_elevation(c: Vector2i) -> float:
	var tile = state.map.get_tile(c)
	var e := state.data.terrain_elevation(tile.terrain)
	var mouth := river_mouth(c)
	if mouth != "":
		return mouth_water_level(c)
	var falls: Dictionary = _cfg.get("river_falls", {})
	var flat := float(falls.get("flat_level", e))
	var feeds := false
	var high := -INF
	var drops := false
	for d in 6:
		var nc: Vector2i = c + Hex.DIRECTIONS[d]
		var m := river_mouth(nc)
		if m != "":
			feeds = true
			var drop := float(falls.get("lake_mouth_drop" if m == "lake" else "mouth_drop", 0.0))
			drops = drops or drop > 0.0 or m == "lake"
			high = maxf(high, mouth_water_level(nc) + mouth_bank(nc) + drop)
	if feeds:
		return maxf(high, flat) if drops else high
	return flat


## The water level a river mouth sits at: its lake's level, or the sea's.
func mouth_water_level(c: Vector2i) -> float:
	var mouth := river_mouth(c)
	if mouth == "lake":
		var low := INF
		for d in 6:
			var nc: Vector2i = c + Hex.DIRECTIONS[d]
			if _lake_level.has(nc):
				low = minf(low, float(_lake_level[nc]))
		if low < INF:
			return low
	return state.data.terrain_elevation(mouth)


## How far a river mouth's channel banks sit above its water (lower on lakes,
## whose beaches are low).
func mouth_bank(c: Vector2i) -> float:
	var rm: Dictionary = _cfg.get("river_mouth", {})
	if river_mouth(c) == "lake" and not _lake_level.is_empty():
		return float(rm.get("lake_bank_height", rm.get("bank_height", 0.45)))
	return float(rm.get("bank_height", 0.45))


## Each inland lake is drawn at one height: lakes.below_land under the lowest
## land beside any of its tiles, and never below its terrain height, so a lake
## up in the hills sits high and its water runs down to the sea.
func _plan_lakes() -> void:
	_lake_level.clear()
	var lakes: Dictionary = _cfg.get("lakes", {})
	if lakes.is_empty() or state == null:
		return
	var below := float(lakes.get("below_land", 0.45))
	var base := state.data.terrain_elevation("lake")
	var seen := {}
	var coords: Array = state.map.tiles.keys()
	coords.sort()
	for start in coords:
		if seen.has(start) or state.map.get_tile(start).terrain != "lake":
			continue
		var body: Array[Vector2i] = [start]
		seen[start] = true
		var i := 0
		var low := INF
		while i < body.size():
			var c: Vector2i = body[i]
			i += 1
			for d in 6:
				var nc: Vector2i = c + Hex.DIRECTIONS[d]
				var n = state.map.get_tile(nc)
				if n == null:
					continue
				if n.terrain == "lake":
					if not seen.has(nc):
						seen[nc] = true
						body.append(nc)
				elif n.terrain != "river" and state.data.terrain_water(n.terrain) == "":
					low = minf(low, state.data.terrain_elevation(n.terrain))
		var level := base if low == INF else maxf(base, low - below)
		for c in body:
			_lake_level[c] = level


## True for the river tile right behind a river mouth (drawn at bank height).
func _feeds_mouth(c: Vector2i) -> bool:
	for d in 6:
		if river_mouth(c + Hex.DIRECTIONS[d]) != "":
			return true
	return false


## The height the highland around a river tile lifts it to (view.json
## river_falls): mountain_level with enough mountains beside it, hill_level
## with enough hills and mountains, else the river's own height.
func _river_local_level(c: Vector2i) -> float:
	var cfg: Dictionary = _cfg.get("river_falls", {})
	var need := int(cfg.get("highland_neighbours", 2))
	var mountains := 0
	var highland := 0
	for d in 6:
		var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
		if n == null:
			continue
		if n.terrain == "mountains":
			mountains += 1
			highland += 1
		elif n.terrain == "hills":
			highland += 1
	var base := float(cfg.get("flat_level", _river_base_elevation(c)))
	if mountains >= need:
		return maxf(base, float(cfg.get("mountain_level", 2.2)))
	if highland >= need:
		return maxf(base, float(cfg.get("hill_level", 1.1)))
	return base


## Works out each river tile's height and where its waterfalls go (Arlo,
## Dec 15: "small waterfalls when rivers change elevation or start from
## mountains"). Walking upstream from the river mouths a river never drops, so
## it climbs into the highland and steps down as it leaves it. A drop toward
## the viewer (the tile below is down-left or down-right) gets a waterfall
## down the upper tile's wall; a drop sideways shows only foam. A river's first
## tile with a hill or mountain behind it gets a waterfall down that slope.
func _plan_rivers() -> void:
	_river_level.clear()
	_falls.clear()
	_foam.clear()
	_rapids.clear()
	_spring_side.clear()
	if state == null:
		return
	_plan_lakes()
	var cfg: Dictionary = _cfg.get("river_falls", {})
	if cfg.is_empty():
		return
	var rivers: Array[Vector2i] = []
	for c in state.map.tiles.keys():
		if state.map.get_tile(c).terrain == "river":
			rivers.append(c)
	rivers.sort()
	# Walk upstream from the sea first: a river never drops going upstream,
	# so it steps down out of the highland. A lake's river mouth reached this
	# way is its outlet: the river runs from the lake down to the sea, so
	# nothing between them may sit above the lake's banks.
	var queue: Array[Vector2i] = []
	var parent := {}
	var outlets: Array[Vector2i] = []
	for c in rivers:
		var m := river_mouth(c)
		if m != "" and m != "lake":
			_river_level[c] = _river_base_elevation(c)
			queue.append(c)
	var head := 0
	var next_seed := 0
	var seeded_lakes := false
	while true:
		while head < queue.size():
			var c: Vector2i = queue[head]
			head += 1
			for d in 6:
				var nc: Vector2i = c + Hex.DIRECTIONS[d]
				if _river_level.has(nc):
					continue
				var n = state.map.get_tile(nc)
				if n == null or n.terrain != "river":
					continue
				parent[nc] = c
				if river_mouth(nc) != "":
					_river_level[nc] = _river_base_elevation(nc)
					if not seeded_lakes:
						outlets.append(nc)
				elif _feeds_mouth(nc):
					_river_level[nc] = _river_base_elevation(nc)
				else:
					_river_level[nc] = maxf(float(_river_level[c]), _river_local_level(nc))
				queue.append(nc)
		# Then rivers running into lakes, from their mouths.
		if not seeded_lakes:
			seeded_lakes = true
			for c in rivers:
				if not _river_level.has(c) and river_mouth(c) == "lake":
					_river_level[c] = _river_base_elevation(c)
					queue.append(c)
			continue
		# A river with no mouth (rare): start from its first tile.
		while next_seed < rivers.size() and _river_level.has(rivers[next_seed]):
			next_seed += 1
		if next_seed >= rivers.size():
			break
		_river_level[rivers[next_seed]] = _river_local_level(rivers[next_seed])
		queue.append(rivers[next_seed])
	# Below a lake's outlet the river stays at or under the lake's banks.
	for m in outlets:
		var cap := float(_river_level[m]) + mouth_bank(m)
		var t: Vector2i = parent.get(m, m)
		while t != m and river_mouth(t) == "":
			_river_level[t] = minf(float(_river_level[t]), cap)
			if not parent.has(t):
				break
			t = parent[t]
	var min_drop := float(cfg.get("min_drop", 0.4)) - 0.001
	for c in rivers:
		var level := float(_river_level[c])
		var c_mouth := river_mouth(c) != ""
		var c_side := int(mouth_sides(c)["river"]) if c_mouth else -1
		var river_sides := 0
		for d in 6:
			var nc: Vector2i = c + Hex.DIRECTIONS[d]
			var n = state.map.get_tile(nc)
			if n == null or n.terrain != "river":
				continue
			river_sides += 1
			# A river mouth meets the river only through the side its channel
			# comes in by, at the channel's banks.
			var top := level
			var lift := 0.0
			if c_mouth:
				if c_side != d or river_mouth(nc) != "":
					continue
				lift = mouth_bank(c)
				top += lift
			var below := float(_river_level[nc])
			if river_mouth(nc) != "":
				if c_mouth or int(mouth_sides(nc)["river"]) != (d + 3) % 6:
					continue
				below += mouth_bank(nc)
			var drop := top - below
			if drop < min_drop:
				continue
			if d == 4 or d == 5:
				_add_fall(c, d, drop, lift)
			elif d == 1 or d == 2:
				# Falling away from the viewer: the tile hides the fall, so the
				# water quickens toward the edge on the upper tile.
				_add_rapids(c, d, true)
			else:
				# Sideways: it pours over the edge onto the lower tile.
				_add_rapids(nc, (d + 3) % 6, false)
				_add_foam(nc, (d + 3) % 6)
		if c_mouth:
			continue
		# A spring: the river's first tile, with a hill or mountain behind it.
		if river_sides <= 1 and not _feeds_mouth(c):
			var best := -1
			var best_drop := 0.0
			for d in [1, 2]:
				var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
				if n == null or (n.terrain != "hills" and n.terrain != "mountains"):
					continue
				var drop := state.data.terrain_elevation(n.terrain) - level
				if drop >= min_drop and drop > best_drop:
					best = d
					best_drop = drop
			if best >= 0:
				_add_fall(c + Hex.DIRECTIONS[best], (best + 3) % 6, best_drop)
				_spring_side[c] = best


func _add_fall(upper: Vector2i, side: int, drop: float, lift: float = 0.0) -> void:
	if not _falls.has(upper):
		_falls[upper] = []
	# lift: how far above the tile's top the fall starts (a river mouth's banks).
	_falls[upper].append([side, drop * geometry.height_unit, lift * geometry.height_unit])
	_add_foam(upper + Hex.DIRECTIONS[side], (side + 3) % 6)


func _add_rapids(c: Vector2i, side: int, outward: bool) -> void:
	if not _rapids.has(c):
		_rapids[c] = []
	_rapids[c].append([side, outward])


func _add_foam(lower: Vector2i, side: int) -> void:
	if not _foam.has(lower):
		_foam[lower] = []
	if not _foam[lower].has(side):
		_foam[lower].append(side)


## The waterfalls down tile `c`'s walls: [[side, drop in pixels], ...] (tests).
func river_falls_at(c: Vector2i) -> Array:
	return _falls.get(c, [])


## White water on tile `c`'s top where a fall is hidden: [[side, outward], ...] (tests).
func river_rapids_at(c: Vector2i) -> Array:
	return _rapids.get(c, [])


## The sides of tile `c` where a waterfall lands (tests).
func river_foam_at(c: Vector2i) -> Array:
	return _foam.get(c, [])


## The terrain bands' material: the atlas, with moving water on waterfalls.
func _terrain_material() -> ShaderMaterial:
	if _terrain_mat == null:
		_terrain_mat = ShaderMaterial.new()
		_terrain_mat.shader = preload("res://src/view/terrain.gdshader")
		_terrain_mat.set_shader_parameter("fall_speed", float(_cfg.get("river_falls", {}).get("speed", 1.4)))
		_terrain_mat.set_shader_parameter("mist_speed", float(_cfg.get("river_falls", {}).get("mist_speed", 0.25)))
		_terrain_mat.set_shader_parameter("bubble_speed", float(_cfg.get("swamp_fx", {}).get("bubble_speed", 0.35)))
	return _terrain_mat


## Waterfalls down tile `c`'s walls, and foam where falls land on it.
func _add_river_falls(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, tint: Color, winter: bool) -> void:
	var cfg: Dictionary = _cfg.get("river_falls", {})
	var top: PackedVector2Array = geometry.tops[c]
	var half := float(cfg.get("width", 0.72)) * 0.5
	var color := tint * Color(str(cfg.get("frozen_color" if winter else "color", "#c6dfec")))
	var v0 := 50.0 if winter else 2.0
	for f in _falls.get(c, []):
		var side := int(f[0])
		var drop := float(f[1])
		var up := Vector2(0, -float(f[2])) if f.size() > 2 else Vector2.ZERO
		# Side 5 (down-right) is the wall between corners 1 and 2, side 4
		# (down-left) the wall between corners 2 and 3.
		var a: Vector2 = top[1] if side == 5 else top[2]
		var b: Vector2 = top[2] if side == 5 else top[3]
		var p0 := a.lerp(b, 0.5 - half) + up
		var p1 := a.lerp(b, 0.5 + half) + up
		var down := Vector2(0, drop + 1.0)
		var vs := v0 + drop / 8.0
		var p := [p0, p1, p1 + down, p0 + down]
		var u := [Vector2(2, v0), Vector2(3, v0), Vector2(3, vs), Vector2(2, vs)]
		for i in [0, 1, 2, 0, 2, 3]:
			verts.append(p[i])
			uvs.append(u[i])
			cols.append(color)
	var center: Vector2 = geometry.centers[c]
	for rp in _rapids.get(c, []):
		# A strip of the top face along the side, from 30% in to the edge.
		var k := int(rp[0])
		var first: int = [0, 5, 4, 3, 2, 1][k]
		var e0: Vector2 = top[first]
		var e1: Vector2 = top[(first + 1) % 6]
		var p0 := e0.lerp(e1, 0.5 - half)
		var p1 := e0.lerp(e1, 0.5 + half)
		var q0 := p0.lerp(center, 0.3)
		var q1 := p1.lerp(center, 0.3)
		var length := ((p0 + p1) * 0.5).distance_to((q0 + q1) * 0.5) / 8.0
		var vin := v0
		var vout := v0 + length
		if not bool(rp[1]):
			vin = v0 + length
			vout = v0
		var p := [q0, q1, p1, p0]
		var u := [Vector2(2, vin), Vector2(3, vin), Vector2(3, vout), Vector2(2, vout)]
		var faint := color * Color(1, 1, 1, 0.75)
		for i in [0, 1, 2, 0, 2, 3]:
			verts.append(p[i])
			uvs.append(u[i])
			cols.append(faint)
	if winter:
		return
	var foam := tint * Color(str(cfg.get("foam_color", "#eef6fa")))
	var r := layout.size * float(cfg.get("foam_radius", 0.2))
	for side in _foam.get(c, []):
		# The middle of side `side`, pulled a little toward the tile centre.
		var k := int(side)
		var mid := _side_mid(top, k).lerp(center, 0.18)
		for i in 12:
			var a0 := TAU * float(i) / 12.0
			var a1 := TAU * float(i + 1) / 12.0
			var q := [mid, mid + Vector2(cos(a0), sin(a0) * layout.y_scale) * r, mid + Vector2(cos(a1), sin(a1) * layout.y_scale) * r]
			var w := [Vector2(6, 6), Vector2(6 + cos(a0), 6 + sin(a0)), Vector2(6 + cos(a1), 6 + sin(a1))]
			for j in 3:
				verts.append(q[j])
				uvs.append(w[j])
				cols.append(foam)
	# Mist (Arlo, Dec 15: hide the sharp edges): a soft drifting cloud over
	# where each fall lands, rising up its foot, and over the edge where a
	# river drops out of sight behind its tile.
	var mist := tint * Color(str(cfg.get("mist_color", "#dde8ef")))
	mist.a *= float(cfg.get("mist_alpha", 0.5))
	if mist.a <= 0.0:
		return
	var mw := layout.size * float(cfg.get("mist_width", 0.42))
	var mh := layout.size * float(cfg.get("mist_height", 0.5)) * layout.y_scale
	for side in _foam.get(c, []):
		var mid := _side_mid(top, int(side)).lerp(center, 0.12)
		_add_mist(verts, uvs, cols, mid - Vector2(0, mh * 0.7), mw, mh, mist)
	for rp in _rapids.get(c, []):
		if bool(rp[1]):
			var edge := _side_mid(top, int(rp[0]))
			_add_mist(verts, uvs, cols, edge - Vector2(0, mh * 0.3), mw * 0.85, mh * 0.8, mist)


## One mist cloud: a quad around `at` (half sizes w, h) whose UVs run 9-11
## each way; terrain.gdshader turns it into soft, drifting haze.
func _add_mist(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, at: Vector2, w: float, h: float, color: Color) -> void:
	var p := [at + Vector2(-w, -h), at + Vector2(w, -h), at + Vector2(w, h), at + Vector2(-w, h)]
	# The low corner of the UVs carries a per-cloud offset so clouds differ.
	var o := floorf(fmod(absf(at.x * 0.137 + at.y * 0.291), 40.0))
	var u := [Vector2(9, 9 + o * 2.0), Vector2(11, 9 + o * 2.0), Vector2(11, 11 + o * 2.0), Vector2(9, 11 + o * 2.0)]
	for i in [0, 1, 2, 0, 2, 3]:
		verts.append(p[i])
		uvs.append(u[i])
		cols.append(color)


## Swamp gas (Arlo, Dec 17): bubbles swelling and bursting on each pool of a
## swamp tile (none in winter, when the pools freeze). Pools per swamp sprite
## and the look are in view.json swamp_fx; terrain.gdshader animates them.
func _add_swamp_bubbles(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, sprite: String, center: Vector2, tint: Color) -> void:
	var cfg: Dictionary = _cfg.get("swamp_fx", {})
	var color := tint * _cfg_color_in("swamp_fx", "bubble_color", Color("#b48ad8"))
	color.a = float(cfg.get("bubble_alpha", 0.8))
	if color.a <= 0.0:
		return
	var pools: Array = (cfg.get("pools", {}) as Dictionary).get(sprite.get_slice("@", 0), [])
	var s := layout.size
	var n := 0
	for pool in pools:
		var at := center + Vector2(float(pool[0]), float(pool[1]) * layout.y_scale) * s
		var r := float(pool[2]) * s
		var o := float(posmod(c.x * 7 + c.y * 13 + n * 5, 40))
		var p := [at + Vector2(-r, -r * layout.y_scale), at + Vector2(r, -r * layout.y_scale), at + Vector2(r, r * layout.y_scale), at + Vector2(-r, r * layout.y_scale)]
		var u := [Vector2(13, 13 + o * 2.0), Vector2(15, 13 + o * 2.0), Vector2(15, 15 + o * 2.0), Vector2(13, 15 + o * 2.0)]
		for i in [0, 1, 2, 0, 2, 3]:
			verts.append(p[i])
			uvs.append(u[i])
			cols.append(color)
		n += 1


## Swamp fog (Arlo, Dec 17): a low purple haze over each swamp tile, wide
## enough that neighbouring tiles' haze runs together. Uses the mist cloud.
func _add_swamp_fog(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, center: Vector2, tint: Color, winter: bool) -> void:
	var cfg: Dictionary = _cfg.get("swamp_fx", {})
	var color := tint * _cfg_color_in("swamp_fx", "fog_color", Color("#8a5cc4"))
	color.a = float(cfg.get("fog_alpha", 0.4)) * (float(cfg.get("winter_fog", 0.5)) if winter else 1.0)
	if color.a <= 0.0:
		return
	var w := layout.size * float(cfg.get("fog_width", 1.0))
	var h := layout.size * float(cfg.get("fog_height", 0.6)) * layout.y_scale
	var lift := layout.size * float(cfg.get("fog_rise", 0.1))
	_add_mist(verts, uvs, cols, center - Vector2(0, lift), w, h, color)


## The middle of a tile's side facing Hex.DIRECTIONS[d] on its top face.
static func _side_mid(top: PackedVector2Array, d: int) -> Vector2:
	# Corners: 0 upper-right, 1 lower-right, 2 bottom, 3 lower-left, 4 upper-left,
	# 5 top. Direction 0 (east) is the side 0-1, then clockwise on screen:
	# 5 (down-right) 1-2, 4 (down-left) 2-3, 3 (west) 3-4, 2 (up-left) 4-5,
	# 1 (up-right) 5-0.
	var first: int = [0, 5, 4, 3, 2, 1][d]
	return (top[first] + top[(first + 1) % 6]) * 0.5


# --- Terrain mesh ---

## `ranges`, when given, gets each tile's vertices: coord -> Vector2i(first, end).
func _build_band_mesh(coords: Array[Vector2i], season: String, ranges = null) -> ArrayMesh:
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var winter := season == "winter"
	var season_tint := _cfg_color_in("season_tint", season, Color.WHITE)
	var tint_group := "terrain_tint_winter" if winter and _cfg.has("terrain_tint_winter") else "terrain_tint"
	var white_uv := (art.white.position + art.white.size * 0.5) / _atlas_size
	var grid := Color(0, 0, 0, _grid_alpha)
	var first := 0
	for c in coords:
		first = verts.size()
		var tile = state.map.get_tile(c)
		var tint := _world_tint * season_tint * _cfg_color_in(tint_group, tile.terrain, Color.WHITE)
		if tile.is_ravaged():
			tint = tint.darkened(_ravaged_darken)
		var wall := state.data.terrain_color(tile.terrain, season).darkened(0.35).lerp(_wall_color, _wall_mix)
		var w: Array = geometry.walls[c]
		if _rise_hold.has(c) and not _rise_meshing:
			_add_rise_socket(verts, uvs, cols, c, wall, white_uv)
			if ranges != null and verts.size() > first:
				ranges[c] = Vector2i(first, verts.size())
			continue
		_add_poly_uv(verts, uvs, cols, w[0], wall.darkened(_shade_left), white_uv)
		_add_poly_uv(verts, uvs, cols, w[1], wall.darkened(_shade_right), white_uv)
		var center: Vector2 = geometry.centers[c]
		var strong := 0
		var weak := 0
		if tile.terrain == "river":
			for d in 6:
				var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
				if n == null:
					continue
				if n.terrain == "river":
					strong |= 1 << d
				elif state.data.terrain_water(n.terrain) != "":
					weak |= 1 << d
			if _spring_side.has(c):
				weak |= 1 << int(_spring_side[c])
		var coast := -1
		var terrain: String = tile.terrain
		var mouth := river_mouth(c)
		var estuary := ""
		if mouth != "":
			terrain = mouth
			strong = 0
			weak = 0
			var sides := mouth_sides(c)
			if int(sides["river"]) >= 0:
				estuary = art.estuary_sprite(int(sides["water"]), int(sides["river"]), winter, mouth == "lake")
		if estuary == "" and _shore_terrains.has(terrain):
			# Shore tiles: the one whose land sides match the land around it.
			coast = 0
			for d in 6:
				var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
				if n == null or state.data.terrain_water(n.terrain) != "":
					coast |= 1 << d
		var ground := estuary if estuary != "" else art.terrain_sprite(terrain, c, winter, tile.improvement, strong, weak, coast)
		if art.is_shore(ground):
			# Shore tiles hold land and water, with the water's shade baked in,
			# so they take the "shore" tint instead of the water terrain's.
			tint = _world_tint * season_tint * _cfg_color_in(tint_group, "shore", Color.WHITE)
			if tile.is_ravaged():
				tint = tint.darkened(_ravaged_darken)
		_add_sprite(verts, uvs, cols, ground, center, tint)
		if terrain == "swamp" and not winter:
			_add_swamp_bubbles(verts, uvs, cols, c, ground, center, _world_tint * season_tint)
		if _falls.has(c) or _foam.has(c) or _rapids.has(c):
			_add_river_falls(verts, uvs, cols, c, _world_tint * season_tint, winter)
		var top: PackedVector2Array = geometry.tops[c]
		var joined := 0  # edges shared with the other tiles of its merged building
		if tile.merged != "" and not _merge_hold.has(c):
			for d in 6:
				if _same_merge(tile, state.map.get_tile(c + Hex.DIRECTIONS[d])):
					joined |= 1 << int(DIR_TO_EDGE[d])
			_add_merge_ground(verts, uvs, cols, c, tile, joined, season_tint, white_uv)
		if _grid_alpha > 0.0:
			for i in 6:
				if joined & (1 << i) == 0:
					_add_line_uv(verts, uvs, cols, top[i], top[(i + 1) % 6], 1.0, grid, white_uv)
		_add_road(verts, uvs, cols, c, tile, white_uv, winter)
		if tile.savage_spawn:
			var lair := art.lair_sprite(c)
			if lair != "":
				_add_poly_uv(verts, uvs, cols, _lair_pit(center), LAIR_COLOR.darkened(0.3) * Color(1, 1, 1, 0.85), white_uv)
				_add_sprite(verts, uvs, cols, lair, center, _building_tint * season_tint)
		var kind := ""
		var owner: int = tile.owner_id
		if _city_owner.has(c):
			kind = city_sprite_kind(int(_city_tier.get(c, 1)))
			owner = int(_city_owner[c])
		elif tile.improvement != "":
			kind = tile.improvement
		var building := ""
		if kind != "" and tile.merged != "" and not _city_owner.has(c) and not _merge_hold.has(c):
			# Three merged tiles: one big building, drawn on the front-most tile.
			var members: Array = state.merge_members(c)
			building = art.merged_sprite(tile.merged, members, _faction_color(owner))
			if building != "" and c != art.merge_anchor(members):
				kind = ""
		if kind != "":
			if building == "":
				building = art.building_sprite(kind, _faction_color(owner))
			if building != "":
				var off: Array = _cfg.get("building_offset", {}).get(tile.terrain, [0, 0])
				var btint := _building_tint * season_tint
				if tile.is_ravaged():
					btint = btint.darkened(_ravaged_darken)
				_add_sprite(verts, uvs, cols, building, center + Vector2(float(off[0]), float(off[1])), btint)
		if terrain == "swamp":
			_add_swamp_fog(verts, uvs, cols, c, center, _world_tint * season_tint, winter)
		if ranges != null and verts.size() > first:
			ranges[c] = Vector2i(first, verts.size())
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## A road (build step 6) on the ground: a dirt strip from the tile centre to
## the middle of each side that meets another road, city or camp. Cities and
## camps draw the half that leads out to an adjoining road, so the two halves
## meet on the shared edge. Settings: view.json road.
func _add_road(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, tile, white_uv: Vector2, winter: bool) -> void:
	var is_road: bool = tile.road_owner >= 0
	var is_hub := _city_owner.has(c) or _camp_owner.has(c)
	if not is_road and not is_hub:
		return
	var cfg: Dictionary = _cfg.get("road", {})
	var center: Vector2 = geometry.centers[c]
	var top: PackedVector2Array = geometry.tops[c]
	var dirs: Array[int] = []
	for d in 6:
		var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
		if n == null:
			continue
		var nc: Vector2i = c + Hex.DIRECTIONS[d]
		if n.road_owner >= 0 or (is_road and (_city_owner.has(nc) or _camp_owner.has(nc))):
			dirs.append(d)
	if dirs.is_empty() and not is_road:
		return
	var w := layout.size * float(cfg.get("width", 0.16))
	var edge := Color(str(cfg.get("edge_color", "#2a2016")))
	var fill := Color(str(cfg.get("winter_color" if winter else "color", "#8a6c48")))
	for pass_i in 2:
		var width := w * (1.45 if pass_i == 0 else 1.0)
		var col := edge if pass_i == 0 else fill
		for d in dirs:
			var e: int = DIR_TO_EDGE[d]
			var mid := (top[e] + top[(e + 1) % 6]) * 0.5
			_add_line_uv(verts, uvs, cols, center, mid, width, col, white_uv)
		if is_road:
			var hub := PackedVector2Array()
			for k in 8:
				hub.append(center + Vector2.from_angle(TAU * k / 8.0) * Vector2(width * 0.62, width * 0.62 * layout.y_scale))
			_add_poly_uv(verts, uvs, cols, hub, col, white_uv)


## The supply view (build step 6) for `supply_owner`: a faint wash over every
## supplied tile (green where a city or connected camp reaches, amber where
## only a cut-off camp's store does), a line around the zone's edge, and the
## supply lines from each camp back along the roads. Built once per refresh.
func _build_supply_mesh() -> ArrayMesh:
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	var cfg: Dictionary = _cfg.get("supply_view", {})
	var ok_fill := Color(str(cfg.get("fill", "#7fd09a22")))
	var store_fill := Color(str(cfg.get("store_fill", "#e0a84028")))
	var ok_edge := Color(str(cfg.get("edge", "#8fe0aa")))
	var store_edge := Color(str(cfg.get("store_edge", "#e8b050")))
	var line_col := Color(str(cfg.get("line", "#f0e0a0")))
	var edge_w := float(cfg.get("edge_width", 2.5))
	var net := Supply.network(state, supply_owner)
	var zone := Supply.zone(state, supply_owner, net)
	_supply_cut.clear()
	for camp in state.camps:
		if camp.owner_id == supply_owner and net["cut"].has(camp.id):
			_supply_cut.append(camp.coord)
	for c in zone:
		if not geometry.tops.has(c):
			continue
		var connected: bool = zone[c]
		_add_poly(verts, cols, geometry.tops[c], ok_fill if connected else store_fill)
	for c in zone:
		if not geometry.tops.has(c):
			continue
		var connected: bool = zone[c]
		var top: PackedVector2Array = geometry.tops[c]
		var center: Vector2 = geometry.centers[c]
		for d in 6:
			var n: Vector2i = c + Hex.DIRECTIONS[d]
			if zone.has(n) and (zone[n] == connected or connected == false):
				continue
			var e: int = DIR_TO_EDGE[d]
			var a: Vector2 = center + (top[e] - center) * 0.94
			var b: Vector2 = center + (top[(e + 1) % 6] - center) * 0.94
			_add_line(verts, cols, a, b, edge_w + 2.0, Color(0, 0, 0, 0.45))
			_add_line(verts, cols, a, b, edge_w, ok_edge if connected else store_edge)
	# Supply lines: dashes along the road from each camp back to its source.
	var dash := float(cfg.get("dash", 9.0))
	for line in net["lines"]:
		var pts: Array = []
		for c in line:
			if geometry.centers.has(c):
				pts.append(geometry.centers[c])
		var on := true
		var left := dash
		for i in range(pts.size() - 1):
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[i + 1]
			var seg := a.distance_to(b)
			var t := 0.0
			while t < seg:
				var step := minf(left, seg - t)
				if on:
					_add_line(verts, cols, a.lerp(b, t / seg), a.lerp(b, (t + step) / seg), 3.0, line_col)
				t += step
				left -= step
				if left <= 0.0:
					on = not on
					left = dash
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Show `owner_id`'s supply zone on the map, or hide it with -1.
func set_supply_view(owner_id: int) -> void:
	if owner_id == supply_owner:
		return
	supply_owner = owner_id
	_supply_mesh = null
	_overlay.queue_redraw()


## A cut-off camp: a red ring with a cross by the tent.
func _draw_cut_mark(canvas: CanvasItem, c: Vector2i) -> void:
	var camp = state.camp_at(c)
	if camp == null:
		return
	var at := _camp_at(camp) + Vector2(layout.size * 0.42, -layout.size * 0.62)
	var r := 8.0
	canvas.draw_circle(at, r, Color(0.06, 0.05, 0.08, 0.92))
	canvas.draw_arc(at, r, 0.0, TAU, 20, Color("#d8453a"), 2.0)
	canvas.draw_line(at + Vector2(-4, -4), at + Vector2(4, 4), Color("#d8453a"), 2.0)
	canvas.draw_line(at + Vector2(-4, 4), at + Vector2(4, -4), Color("#d8453a"), 2.0)


## One baked sprite as a textured quad, its tile-centre origin at `at`.
func _add_sprite(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, sprite_name: String, at: Vector2, tint: Color) -> void:
	if not art.sprites.has(sprite_name):
		return
	var sp: Dictionary = art.sprites[sprite_name]
	var rect: Rect2 = sp["rect"]
	var origin: Vector2 = sp["origin"]
	var ss: float = sp.get("supersample", art.supersample)
	var pos := at - origin / ss
	var size := rect.size / ss
	var p := [pos, pos + Vector2(size.x, 0), pos + size, pos + Vector2(0, size.y)]
	var u := [rect.position / _atlas_size, (rect.position + Vector2(rect.size.x, 0)) / _atlas_size,
		rect.end / _atlas_size, (rect.position + Vector2(0, rect.size.y)) / _atlas_size]
	for i in [0, 1, 2, 0, 2, 3]:
		verts.append(p[i])
		uvs.append(u[i])
		cols.append(tint)


static func _add_poly_uv(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, poly: PackedVector2Array, color: Color, uv: Vector2) -> void:
	var start := verts.size()
	_add_poly(verts, cols, poly, color)
	for i in verts.size() - start:
		uvs.append(uv)


static func _add_line_uv(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, a: Vector2, b: Vector2, width: float, color: Color, uv: Vector2) -> void:
	var start := verts.size()
	_add_line(verts, cols, a, b, width, color)
	for i in verts.size() - start:
		uvs.append(uv)


## Territory: a bold line along each edge that faces land of another owner (or
## the map edge), with a dark shadow under it so it reads on any terrain.
## One mesh for the whole map, drawn above the land.
func _build_border_mesh() -> ArrayMesh:
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	var width := float(_cfg.get("border_width", 4.0))
	var shadow := float(_cfg.get("border_shadow_width", 8.0))
	for c in geometry.order:
		var tile = state.map.get_tile(c)
		if tile.owner_id < 0:
			continue
		var color := _border_color(tile.owner_id)
		var top: PackedVector2Array = geometry.tops[c]
		var center: Vector2 = geometry.centers[c]
		for d in 6:
			var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
			if n != null and n.owner_id == tile.owner_id:
				continue
			var e: int = DIR_TO_EDGE[d]
			var a: Vector2 = center + (top[e] - center) * 0.9
			var b: Vector2 = center + (top[(e + 1) % 6] - center) * 0.9
			_add_line(verts, cols, a, b, shadow, BORDER_SHADOW)
			_add_line(verts, cols, a, b, width, color)
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## A convex polygon as a triangle fan.
static func _add_poly(verts: PackedVector2Array, cols: PackedColorArray, poly: PackedVector2Array, color: Color) -> void:
	for i in range(1, poly.size() - 1):
		verts.append(poly[0])
		verts.append(poly[i])
		verts.append(poly[i + 1])
		cols.append(color)
		cols.append(color)
		cols.append(color)


## A straight line of `width` as two triangles (square-ish ends overlap at corners).
static func _add_line(verts: PackedVector2Array, cols: PackedColorArray, a: Vector2, b: Vector2, width: float, color: Color) -> void:
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x) * width * 0.5
	var a2 := a - dir * width * 0.25
	var b2 := b + dir * width * 0.25
	for p in [a2 + n, b2 + n, b2 - n, a2 + n, b2 - n, a2 - n]:
		verts.append(p)
		cols.append(color)


## Glyphs on a band's tiles (lairs, ravage marks), drawn by the band.
func _draw_glyphs(canvas: CanvasItem, coords: Array[Vector2i]) -> void:
	for c in coords:
		var tile = state.map.get_tile(c)
		var center: Vector2 = geometry.centers[c]
		if tile.is_ravaged():
			var sx := layout.size * 0.45
			var sy := sx * layout.y_scale
			canvas.draw_line(center + Vector2(-sx, -sy), center + Vector2(sx, sy), RAVAGED_COLOR, 3.0)
			canvas.draw_line(center + Vector2(-sx, sy), center + Vector2(sx, -sy), RAVAGED_COLOR, 3.0)
		if tile.savage_spawn and art.lair_sprite(c) == "":
			_draw_lair(canvas, center)
		if tile.deposit != "":
			_draw_deposit(canvas, center, tile.deposit)


## A deposit's mark (Dec 18): a little heap of nuggets on the front of the tile,
## look in view.json deposits.<kind>. Drawn, not baked, so the atlas stays the same.
func _draw_deposit(canvas: CanvasItem, center: Vector2, kind: String) -> void:
	var cfg: Dictionary = _cfg.get("deposits", {}).get(kind, {})
	var col := Color(str(cfg.get("color", "#e8b84a")))
	var dark := Color(str(cfg.get("shade", "#7a5418")))
	var shine := Color(str(cfg.get("shine", "#fff0b0")))
	var off: Array = cfg.get("offset", [0.18, 0.32])
	var base := center + Vector2(float(off[0]), float(off[1]) * layout.y_scale) * layout.size
	var r := float(cfg.get("size", 0.11)) * layout.size
	var spots: Array = cfg.get("nuggets", [[-0.9, 0.2, 0.8], [0.8, 0.3, 0.75], [0.0, -0.35, 1.0], [-0.2, 0.55, 0.6]])
	for n in spots:
		var p := base + Vector2(float(n[0]), float(n[1]) * layout.y_scale) * r
		var s := float(n[2]) * r
		var poly := PackedVector2Array([p + Vector2(-s, 0.1 * s), p + Vector2(-0.4 * s, -0.75 * s), p + Vector2(0.55 * s, -0.6 * s),
			p + Vector2(s, 0.05 * s), p + Vector2(0.35 * s, 0.6 * s), p + Vector2(-0.6 * s, 0.55 * s)])
		canvas.draw_colored_polygon(poly, dark)
		var inner := PackedVector2Array()
		for q in poly:
			inner.append(p + (q - p) * 0.78 + Vector2(0, -0.08 * s))
		canvas.draw_colored_polygon(inner, col)
		canvas.draw_circle(p + Vector2(-0.25 * s, -0.35 * s), 0.18 * s, shine)


func _draw_overlay(canvas: CanvasItem) -> void:
	if state == null:
		return
	var inset := 0.78
	for group in _highlight_groups:
		for c in group[0]:
			if not geometry.tops.has(c):
				continue
			var hc: Vector2 = geometry.centers[c]
			var ring := PackedVector2Array()
			for p in geometry.tops[c]:
				ring.append(hc + (p - hc) * inset)
			ring.append(ring[0])
			canvas.draw_polyline(ring, group[1], 3.0)
		inset -= 0.14  # A later group sits inside an earlier one on shared tiles.

	if supply_owner >= 0:
		if _supply_mesh == null:
			_supply_mesh = _build_supply_mesh()
		if _supply_mesh != null:
			canvas.draw_mesh(_supply_mesh, null)

	for e in _citizen_view:
		if geometry.centers.has(e[0]):
			_draw_citizen_tile(canvas, geometry.centers[e[0]], e[1], bool(e[2]))

	for camp in state.camps:
		if geometry.centers.has(camp.coord) and camp.lair_kind == "":  # lairs draw their own skeleton camp
			_draw_camp(canvas, camp)

	for city in state.cities:
		if not city.reserve.is_empty() and geometry.centers.has(city.coord):
			_draw_reserve(canvas, city)

	var badges: Array = []
	for u in state.units:
		if _rise_hold.has(u.coord) and bool(state.data.unit_type(u.type_id).get("builds", false)):
			continue  # the builder steps away while the finished tile rises
		var at: Vector2 = geometry.centers[u.coord]
		var role := TileArt.unit_role(u.type_id, state.data.unit_type(u.type_id))
		var role_col := _role_color(role)
		if u.job != "":
			_draw_scaffold(canvas, at, state.job_rounds_left(u))
		if state.city_at(u.coord) != null or state.camp_at(u.coord) != null:
			at += Vector2(layout.size * 0.32, layout.size * 0.18)  # beside the keep or tent, not inside it
		var banner := _faction_color(u.owner_id)
		var sprite := art.unit_sprite(u.type_id, u.job != "")
		var figure := Savages.band_figure(state, u)
		if figure == "":
			figure = Mercenaries.company_figure(state, u)
		if figure != "" and art.unit_sprite(figure) != "":
			sprite = art.unit_sprite(figure)  # savage bands and mercenary companies get their own figure
		badges.append([u, at, role])
		if u.type_id == "fleet" and not u.troops.is_empty() and art.unit_sprite(u.troops[0].type_id) != "":
			sprite = art.unit_sprite(u.troops[0].type_id)  # a war fleet shows its first ship
		if u.type_id == "detachment" and not u.troops.is_empty():
			# Reinforcements on the march: a smaller figure of their first unit.
			sprite = art.unit_sprite(u.troops[0].type_id)
			if sprite != "" and atlas != null:
				_draw_unit_sprite(canvas, sprite, at, banner, true, float(_cfg.get("detachment_marker", {}).get("scale", 0.8)), role_col)
				continue
		if sprite != "" and atlas != null:
			_draw_unit_sprite(canvas, sprite, at, banner, u.moves_left > 0.0, 1.0, role_col)
		elif bool(state.data.unit_type(u.type_id).get("builds", false)):
			_draw_engineers(canvas, at, banner, u.moves_left > 0.0)
		else:
			_draw_settlers(canvas, at, banner, u.moves_left > 0.0)

	for city in state.cities:
		if not city.reserve.is_empty() and geometry.centers.has(city.coord):
			_reserve_tag(canvas, city)
	var zoom := _zoom(canvas)
	for b in badges:
		_draw_unit_badge(canvas, b[0], b[1], b[2], zoom)
	for camp in state.camps:
		if geometry.centers.has(camp.coord):
			_camp_tags(canvas, camp)
	if supply_owner >= 0:
		for c in _supply_cut:
			_draw_cut_mark(canvas, c)
	_draw_merged_labels(canvas, zoom)
	_draw_merge_fx(canvas)
	_draw_rise_fx(canvas)
	for city in state.cities:
		if geometry.centers.has(city.coord):
			_draw_city_banner(canvas, city, zoom)
	if _route.size() > 1:
		_draw_route(canvas)
	if _attack_arrow.size() > 1:
		_draw_attack_arrow(canvas)

	if has_hover and geometry.tops.has(hovered) and not (has_selection and hovered == selected):
		var hv: PackedVector2Array = geometry.tops[hovered]
		var hline := hv.duplicate()
		hline.append(hv[0])
		canvas.draw_polyline(hline, Color(1, 1, 1, 0.55), 2.0)

	# Drawn last so the selection stays visible even behind tall terrain.
	if has_selection and geometry.tops.has(selected):
		var sel: PackedVector2Array = geometry.tops[selected]
		var outline := sel.duplicate()
		outline.append(sel[0])
		canvas.draw_polyline(outline, SELECT_COLOR, 4.0)


func _faction_color(faction_id: int) -> Color:
	var f = state.get_faction(faction_id)
	if f == null:
		return Color.WHITE
	return Color.html(f.color_html)


func _border_color(faction_id: int) -> Color:
	var f = state.get_faction(faction_id)
	if f == null:
		return Color.WHITE
	if f.border_html != "":
		return Color.html(f.border_html)
	return Color.html(state.data.race_border_color(f.race_id))


## One tile on the citizens tab: its yield icons in rows over the middle, and
## the worker circle in the lower left (a golden figure when worked).
## Settings: view.json citizen_view.
func _draw_citizen_tile(canvas: CanvasItem, center: Vector2, yields: Dictionary, worked: bool) -> void:
	var cfg: Dictionary = _cfg.get("citizen_view", {})
	var s := layout.size
	var icons := citizen_icons(yields, int(cfg.get("max_icons", 8)))
	var per_row := int(cfg.get("per_row", 4))
	var size := s * float(cfg.get("icon_size", 0.26))
	var gap := size * 0.92
	var rows := ceili(float(icons.size()) / float(per_row))
	var top := center + Vector2(0, -s * float(cfg.get("icon_rise", 0.12)) - (rows - 1) * gap * 0.5)
	for i in icons.size():
		var row := i / per_row
		var in_row := mini(per_row, icons.size() - row * per_row)
		var col := i % per_row
		var at := top + Vector2((col - (in_row - 1) * 0.5) * gap, row * gap)
		var tex := UiStyle.icon(icons[i])
		var rect := Rect2(at - Vector2(size, size) * 0.5, Vector2(size, size))
		canvas.draw_circle(at, size * 0.62, Color(0, 0, 0, float(cfg.get("icon_shadow", 0.55))))
		if tex != null:
			canvas.draw_texture_rect(tex, rect, false, UiStyle.color_of(icons[i]))
	var off: Array = cfg.get("circle_offset", [-0.46, 0.3])
	var base := center + Vector2(float(off[0]), float(off[1])) * s
	var r := s * float(cfg.get("circle_radius", 0.16))
	canvas.draw_set_transform(base, 0.0, Vector2(1.0, layout.y_scale))
	canvas.draw_circle(Vector2.ZERO, r, Color(0, 0, 0, float(cfg.get("circle_alpha", 0.7))))
	canvas.draw_arc(Vector2.ZERO, r, 0.0, TAU, 20, Color(0.75, 0.68, 0.5, 0.6), 1.5)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if worked:
		var gold := _cfg_color_in("citizen_view", "worker_color", Color("#f0c75a"))
		var feet := base + Vector2(0, r * 0.55 * layout.y_scale)
		canvas.draw_colored_polygon(PackedVector2Array([
			feet + Vector2(-r * 0.62, 0), feet + Vector2(-r * 0.42, -r * 0.7),
			feet + Vector2(r * 0.42, -r * 0.7), feet + Vector2(r * 0.62, 0),
		]), gold)
		canvas.draw_circle(feet + Vector2(0, -r * 1.05), r * 0.33, gold)


## A unit's KayKit figure (baked by tools/bake_tiles.gd) standing in a ring
## of its owner's colour, so whose unit it is reads at any zoom. Spent units
## (no movement left this round) are dimmed. Settings: view.json unit_ring.
func _draw_unit_sprite(canvas: CanvasItem, sprite: String, at: Vector2, banner: Color, can_move: bool, scale: float = 1.0, role_color: Color = Color.TRANSPARENT) -> void:
	var ring: Dictionary = _cfg.get("unit_ring", {})
	var r := layout.size * float(ring.get("radius", 0.3)) * scale
	var spent := _cfg_color_in("unit_ring", "spent_tint", Color(0.6, 0.6, 0.6))
	var tint := Color.WHITE if can_move else spent
	canvas.draw_set_transform(at, 0.0, Vector2(1.0, layout.y_scale))
	canvas.draw_circle(Vector2.ZERO, r, Color(0, 0, 0, float(ring.get("shadow_alpha", 0.45))))
	if role_color.a > 0.0:
		# What the piece is for, at a glance at any zoom: the disc takes the role colour.
		var fill := role_color * tint
		fill.a = float(_cfg.get("unit_badge", {}).get("fill_alpha", 0.5))
		canvas.draw_circle(Vector2.ZERO, r * 0.86, fill)
	canvas.draw_arc(Vector2.ZERO, r, 0.0, TAU, 28, banner * tint, float(ring.get("width", 3.0)))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var sp: Dictionary = art.sprites[sprite]
	var rect: Rect2 = sp["rect"]
	var origin: Vector2 = sp["origin"]
	var ss: float = sp.get("supersample", art.supersample)
	var pos := at - origin * scale / ss
	var figure := _cfg_color_in("unit_ring", "tint", Color.WHITE)
	canvas.draw_texture_rect_region(atlas, Rect2(pos, rect.size * scale / ss), rect, figure * tint)


## The march preview: a gold line through the route, a dot on each tile and,
## where a round's movement ends, how many rounds it takes to get there.
func _draw_route(canvas: CanvasItem) -> void:
	var col := _cfg_color_in("route", "color", Color("#e8c46a"))
	var pts := PackedVector2Array()
	for c in _route:
		if geometry.centers.has(c):
			pts.append(geometry.centers[c])
	if pts.size() < 2:
		return
	canvas.draw_polyline(pts, Color(0, 0, 0, 0.5), 6.0, true)
	canvas.draw_polyline(pts, col, 3.0, true)
	for i in range(1, _route.size()):
		var at: Vector2 = geometry.centers[_route[i]]
		var last := i == _route.size() - 1
		var ends_round := last or int(_route_rounds[i + 1]) != int(_route_rounds[i])
		if not ends_round:
			canvas.draw_circle(at, 3.0, col)
			continue
		canvas.draw_circle(at, 7.0, Color(0.06, 0.05, 0.08, 0.9))
		canvas.draw_arc(at, 7.0, 0.0, TAU, 20, col, 2.0)
		var wait := int(_route_rounds[i]) - 1
		if wait >= 1:
			_draw_count(canvas, at + Vector2(6, -6), str(wait), col)


## The red attack arrow: a thick line from the army through any approach tile,
## ending in a head that stops short of the target's centre, with a slow pulse
## so it reads as an order still waiting for the yes.
func _draw_attack_arrow(canvas: CanvasItem) -> void:
	var cfg: Dictionary = _cfg.get("attack_arrow", {})
	var col := _cfg_color_in("attack_arrow", "color", Color("#d8312a"))
	var width := float(cfg.get("width", 7.0))
	var pts := PackedVector2Array()
	for c in _attack_arrow:
		if not geometry.centers.has(c):
			return
		pts.append(geometry.centers[c])
	var tip := pts[-1]
	var prev := pts[-2]
	var dir := (tip - prev).normalized()
	var head := layout.size * float(cfg.get("head", 0.42))
	var end := tip - dir * layout.size * float(cfg.get("stop_short", 0.28))
	pts[-1] = end - dir * head * 0.6
	var pulse := 0.75 + 0.25 * sin(_arrow_t * TAU * float(cfg.get("pulse_hz", 1.2)))
	var lit := Color(col.r, col.g, col.b, col.a * pulse)
	canvas.draw_polyline(pts, Color(0, 0, 0, 0.55), width + 4.0, true)
	canvas.draw_polyline(pts, lit, width, true)
	var side := Vector2(-dir.y, dir.x)
	var tri := PackedVector2Array([end, end - dir * head + side * head * 0.6, end - dir * head - side * head * 0.6])
	var shadow := PackedVector2Array([tri[0] + dir * 2.0, tri[1] - dir * 1.5 + side * 2.0, tri[2] - dir * 1.5 - side * 2.0])
	canvas.draw_colored_polygon(shadow, Color(0, 0, 0, 0.55))
	canvas.draw_colored_polygon(tri, lit)
	if geometry.tops.has(_attack_arrow[-1]):
		var ring: PackedVector2Array = geometry.tops[_attack_arrow[-1]].duplicate()
		ring.append(ring[0])
		canvas.draw_polyline(ring, Color(col.r, col.g, col.b, 0.5 + 0.4 * pulse), 2.5)


## A military camp (build step 5): the tent figure behind anything standing
## on the tile, ringed in the owner's colour.
func _camp_at(camp) -> Vector2:
	var cfg: Dictionary = _cfg.get("camp_marker", {})
	var off: Array = cfg.get("offset", [-0.12, -0.12])
	return geometry.centers[camp.coord] + Vector2(float(off[0]), float(off[1])) * layout.size


func _draw_camp(canvas: CanvasItem, camp) -> void:
	var sprite := art.camp_sprite()
	var scale := float(_cfg.get("camp_marker", {}).get("scale", 1.0))
	if sprite != "" and atlas != null:
		_draw_unit_sprite(canvas, sprite, _camp_at(camp), _faction_color(camp.owner_id), true, scale)
	else:
		var at := _camp_at(camp)
		var tri := PackedVector2Array([at + Vector2(-layout.size * 0.3, 0), at + Vector2(layout.size * 0.3, 0), at + Vector2(0, -layout.size * 0.4)])
		canvas.draw_colored_polygon(tri, Color(0.55, 0.42, 0.3))


## The garrison count and, when damaged, a health bar under the tent.
func _camp_tags(canvas: CanvasItem, camp) -> void:
	var at := _camp_at(camp)
	if not camp.garrison.is_empty():
		_draw_count(canvas, at + Vector2(-layout.size * 0.62, -layout.size * 0.3), str(camp.garrison.size()), _faction_color(camp.owner_id))
	if camp.health < camp.max_health:
		var w := layout.size * 0.7
		var bar := Rect2(at + Vector2(-w * 0.5, -layout.size * 0.78), Vector2(w, 5))
		canvas.draw_rect(bar, Color(0.06, 0.05, 0.08, 0.9))
		var frac := clampf(camp.health / camp.max_health, 0.0, 1.0)
		canvas.draw_rect(Rect2(bar.position, Vector2(w * frac, 5)), Color(0.85, 0.3, 0.25) if frac < 0.5 else Color(0.9, 0.75, 0.3))


## A city's reserve (build step 5): a small figure of its first combat unit on
## the left of the keep. The number waiting is drawn later (_reserve_tag) so
## figures in front don't hide it.
func _draw_reserve(canvas: CanvasItem, city) -> void:
	var at: Vector2 = geometry.centers[city.coord] + Vector2(-layout.size * 0.36, layout.size * 0.2)
	var banner := _faction_color(city.owner_id)
	var sprite := art.unit_sprite(city.reserve[0].type_id)
	var cfg: Dictionary = _cfg.get("reserve_marker", {})
	var scale := float(cfg.get("scale", 0.7))
	if sprite != "" and atlas != null:
		_draw_unit_sprite(canvas, sprite, at, banner, true, scale)


func _reserve_tag(canvas: CanvasItem, city) -> void:
	var at: Vector2 = geometry.centers[city.coord] + Vector2(-layout.size * 0.62, -layout.size * 0.32)
	_draw_count(canvas, at, str(city.reserve.size()), _faction_color(city.owner_id))


## How many units an army (or a detachment) holds, on a tag above its figure's right shoulder.
func _army_tag(canvas: CanvasItem, u) -> void:
	var at: Vector2 = geometry.centers[u.coord]
	if state.city_at(u.coord) != null or state.camp_at(u.coord) != null:
		at += Vector2(layout.size * 0.32, layout.size * 0.18)
	at += Vector2(layout.size * 0.22, -layout.size * 0.55)
	_draw_count(canvas, at, str(u.troops.size()), _faction_color(u.owner_id))


func _role_color(role: String) -> Color:
	var r: Dictionary = _cfg.get("unit_roles", {}).get(role, {})
	return Color.html(str(r.get("color", "#b8b0a0")))


## The camera zoom the overlay is drawn at (1 = base size).
func _zoom(canvas: CanvasItem) -> float:
	var vp := canvas.get_viewport()
	return vp.get_canvas_transform().get_scale().x if vp != null else 1.0


## What a piece's name plate says: its name, or for an army its general and
## units (held / most it can lead), for reinforcements how many are on the way.
func unit_badge_text(u) -> String:
	if u.type_id == "army" and u.merc_kind != "":
		return "%s  %d" % [u.merc_name, u.troops.size()]
	if u.type_id == "army":
		var g = state.army_general(u)
		if g != null:
			return "%s  %d/%d" % [g.general_name, u.troops.size(), state.army_cap(g)]
		return "Army  %d" % u.troops.size()
	if u.type_id == "detachment":
		return "Reinforcing  %d" % u.troops.size()
	if u.type_id == "fleet":
		return "Fleet  %d/%d" % [u.troops.size(), state.data.fleet_max_ships()]
	if state.carries_army(u):
		var g = state.army_general(u)
		return "%s aboard  %d" % [g.general_name if g != null else "Army", u.troops.size()]
	return state.data.unit_name(u.type_id)


## The name plate under a piece: a role-coloured chip with the role's icon, then
## the name on a dark plate edged in the role colour. Kept a steady size on
## screen as you zoom out (up to unit_badge.max_scale), then icon only, then
## hidden. Settings: view.json unit_badge and unit_roles.
func _draw_unit_badge(canvas: CanvasItem, u, at: Vector2, role: String, zoom: float) -> void:
	var cfg: Dictionary = _cfg.get("unit_badge", {})
	if zoom < float(cfg.get("hide_below_zoom", 0.32)):
		return
	var k := clampf(1.0 / maxf(zoom, 0.01), 1.0, float(cfg.get("max_scale", 1.9)))
	var col := _role_color(role)
	var icon := str(_cfg.get("unit_roles", {}).get(role, {}).get("icon", "dot"))
	var font := ThemeDB.fallback_font
	var fs := int(round(float(cfg.get("font_px", 12)) * k))
	var h := fs * 1.45
	var r := layout.size * float(_cfg.get("unit_ring", {}).get("radius", 0.3))
	var top := at + Vector2(0, r * layout.y_scale + 3.0 * k)
	var text := "" if zoom < float(cfg.get("icon_only_below_zoom", 0.55)) else unit_badge_text(u)
	var tw := 0.0 if text == "" else font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + fs * 0.6
	var w := h + tw
	var box := Rect2(top + Vector2(-w * 0.5, 0), Vector2(w, h))
	canvas.draw_rect(box.grow(1.0), Color(0, 0, 0, 0.5))
	canvas.draw_rect(box, Color(0.06, 0.05, 0.08, 0.88))
	var chip := Rect2(box.position, Vector2(h, h))
	canvas.draw_rect(chip, col)
	draw_role_icon(canvas, chip.get_center(), h * 0.36, icon, Color(0.07, 0.05, 0.06))
	canvas.draw_rect(box, col, false, maxf(1.0, k))
	if text != "":
		var spent: bool = u.moves_left <= 0.0 and u.type_id != "detachment"
		var tc := Color(0.95, 0.92, 0.85) if not spent else Color(0.7, 0.68, 0.64)
		canvas.draw_string(font, Vector2(chip.end.x + fs * 0.3, box.position.y + h * 0.5 + fs * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tc)


## A small role icon drawn with lines (no art needed): sword, hammer, house or dot.
static func draw_role_icon(canvas: CanvasItem, c: Vector2, s: float, icon: String, color: Color) -> void:
	var w := maxf(1.2, s * 0.28)
	match icon:
		"sword":
			canvas.draw_line(c + Vector2(-s, s), c + Vector2(s * 0.9, -s * 0.9), color, w)
			canvas.draw_line(c + Vector2(-s * 0.75, s * 0.15), c + Vector2(-s * 0.15, s * 0.75), color, w)
		"hammer":
			canvas.draw_line(c + Vector2(-s * 0.8, s), c + Vector2(s * 0.3, -s * 0.1), color, w)
			canvas.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-s * 0.1, -s * 0.9), c + Vector2(s * 0.5, -s * 1.0 + s * 0.1),
				c + Vector2(s * 1.0, -s * 0.2), c + Vector2(s * 0.4, s * 0.3)]), color)
		"house":
			canvas.draw_colored_polygon(PackedVector2Array([c + Vector2(-s, -s * 0.05), c + Vector2(0, -s), c + Vector2(s, -s * 0.05)]), color)
			canvas.draw_rect(Rect2(c + Vector2(-s * 0.65, -s * 0.05), Vector2(s * 1.3, s * 0.95)), color)
		_:
			canvas.draw_circle(c, s * 0.5, color)


## The banner over a city keep: the city's name in the gothic title font on a
## dark cloth edged and tailed in the owner's colour, with the population on a
## disc at its left. Kept a steady size on screen as you zoom out (up to
## city_banner.max_scale), hidden when zoomed far out. Settings: view.json city_banner.
func _draw_city_banner(canvas: CanvasItem, city, zoom: float) -> void:
	var cfg: Dictionary = _cfg.get("city_banner", {})
	if zoom < float(cfg.get("hide_below_zoom", 0.2)):
		return
	var k := clampf(1.0 / maxf(zoom, 0.01), 1.0, float(cfg.get("max_scale", 1.8)))
	var font := _banner_font()
	var fs := int(round(float(cfg.get("font_px", 15)) * k))
	var text: String = city.city_name
	var pop := str(int(floor(city.population)))
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var h := fs * 1.5
	var disc := h * 0.62
	var w := tw + fs * 1.0 + disc * 1.4
	var col := _faction_color(city.owner_id)
	var anchor: Vector2 = geometry.centers[city.coord] - Vector2(0, layout.size * float(cfg.get("lift", 1.05)))
	var box := Rect2(anchor + Vector2(-w * 0.5, -h), Vector2(w, h))
	# Swallow tails hanging under the cloth, then the cloth, then its trim.
	var tail := h * 0.45
	for side in [-1.0, 1.0]:
		var x0: float = box.get_center().x + side * w * 0.28
		var half := w * 0.11
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(x0 - half, box.end.y), Vector2(x0 + half, box.end.y),
			Vector2(x0 + half, box.end.y + tail), Vector2(x0, box.end.y + tail * 0.6),
			Vector2(x0 - half, box.end.y + tail)]), col.darkened(0.25))
	canvas.draw_rect(box.grow(1.5 * k), Color(0, 0, 0, 0.55))
	canvas.draw_rect(box, Color(0.07, 0.05, 0.07, 0.92))
	canvas.draw_rect(Rect2(box.position, Vector2(w, maxf(2.0, h * 0.12))), col)
	canvas.draw_rect(box, col, false, maxf(1.0, k * 1.2))
	var dc := box.position + Vector2(disc * 0.75 + 2.0 * k, h * 0.55)
	canvas.draw_circle(dc, disc * 0.5, col)
	canvas.draw_arc(dc, disc * 0.5, 0.0, TAU, 20, Color(0, 0, 0, 0.6), maxf(1.0, k))
	var pfs := int(round(fs * 0.78))
	var pw := ThemeDB.fallback_font.get_string_size(pop, HORIZONTAL_ALIGNMENT_LEFT, -1, pfs).x
	canvas.draw_string(ThemeDB.fallback_font, dc + Vector2(-pw * 0.5, pfs * 0.36), pop, HORIZONTAL_ALIGNMENT_LEFT, -1, pfs, Color(0.06, 0.05, 0.06))
	var tc := _cfg_color_in("city_banner", "text_color", Color(0.95, 0.9, 0.75))
	var tx := dc.x + disc * 0.5 + fs * 0.45
	canvas.draw_string(font, Vector2(tx, box.position.y + h * 0.5 + fs * 0.4), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tc)


## The gothic title font (season_transition.title_font) for city banners.
func _banner_font() -> Font:
	if _city_font == null:
		var path := str(_cfg.get("season_transition", {}).get("title_font", ""))
		if path != "" and ResourceLoader.exists(path):
			_city_font = load(path) as Font
		if _city_font == null:
			_city_font = ThemeDB.fallback_font
	return _city_font


## A small number on a dark tag, for unit counts beside figures.
func _draw_count(canvas: CanvasItem, at: Vector2, text: String, accent: Color) -> void:
	var font := ThemeDB.fallback_font
	var size := int(maxf(10.0, layout.size * 0.3))
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var box := Rect2(at - Vector2(3, size * 0.85), Vector2(w + 6, size * 1.05))
	canvas.draw_rect(box, Color(0.06, 0.05, 0.08, 0.85))
	canvas.draw_rect(box, accent, false, 1.5)
	canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0.95, 0.92, 0.85))


## The dark ground under a lair's skeletons: a flat ellipse as a polygon.
func _lair_pit(center: Vector2) -> PackedVector2Array:
	var r := layout.size * 0.42
	var pts := PackedVector2Array()
	for i in 16:
		var a := TAU * float(i) / 16.0
		pts.append(center + Vector2(cos(a) * r, sin(a) * r * layout.y_scale))
	return pts


## Fallback when the atlas has no lair art: a dark pit lying flat on the tile.
func _draw_lair(canvas: CanvasItem, center: Vector2) -> void:
	var r := layout.size * 0.26
	canvas.draw_set_transform(center, 0.0, Vector2(1.0, layout.y_scale))
	canvas.draw_circle(Vector2.ZERO, r, LAIR_COLOR)
	canvas.draw_arc(Vector2.ZERO, r, 0.0, TAU, 24, LAIR_RIM_COLOR, 2.5)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Placeholder settlers: a covered wagon with a pennant in the owner's colour.
## Dimmed once it has no movement left this round.
func _draw_settlers(canvas: CanvasItem, center: Vector2, banner: Color, can_move: bool) -> void:
	var s := layout.size
	var tint := Color.WHITE if can_move else Color(0.6, 0.6, 0.6)
	var base := center + Vector2(0, s * 0.05)
	canvas.draw_rect(Rect2(base.x - s * 0.3, base.y - s * 0.14, s * 0.6, s * 0.14), WAGON_WOOD * tint)
	canvas.draw_colored_polygon(PackedVector2Array([
		base + Vector2(-s * 0.28, -s * 0.14), base + Vector2(-s * 0.22, -s * 0.4),
		base + Vector2(s * 0.22, -s * 0.4), base + Vector2(s * 0.28, -s * 0.14),
	]), WAGON_COVER * tint)
	for side in [-1.0, 1.0]:
		var wc: Vector2 = base + Vector2(side * s * 0.18, s * 0.02)
		canvas.draw_circle(wc, s * 0.09, ROOF_COLOR)
		canvas.draw_circle(wc, s * 0.04, WAGON_WOOD)
	var pole := base + Vector2(s * 0.22, -s * 0.4)
	canvas.draw_line(pole, pole + Vector2(0, -s * 0.28), ROOF_COLOR, 2.0)
	canvas.draw_colored_polygon(PackedVector2Array([
		pole + Vector2(0, -s * 0.28), pole + Vector2(s * 0.22, -s * 0.22), pole + Vector2(0, -s * 0.16),
	]), banner)


## Placeholder engineers: a pick and a shovel crossed over a toolbox, with a
## pennant in the owner's colour. Dimmed once it has no movement left this round.
func _draw_engineers(canvas: CanvasItem, center: Vector2, banner: Color, can_move: bool) -> void:
	var s := layout.size
	var tint := Color.WHITE if can_move else Color(0.6, 0.6, 0.6)
	var base := center + Vector2(0, s * 0.05)
	canvas.draw_rect(Rect2(base.x - s * 0.22, base.y - s * 0.16, s * 0.44, s * 0.16), WAGON_WOOD * tint)
	canvas.draw_rect(Rect2(base.x - s * 0.22, base.y - s * 0.16, s * 0.44, s * 0.04), TIMBER_COLOR.lightened(0.2) * tint)
	canvas.draw_line(base + Vector2(-s * 0.24, -s * 0.5), base + Vector2(s * 0.12, -s * 0.12), WAGON_COVER * tint, 3.0)
	canvas.draw_line(base + Vector2(s * 0.24, -s * 0.5), base + Vector2(-s * 0.12, -s * 0.12), WAGON_COVER * tint, 3.0)
	canvas.draw_line(base + Vector2(-s * 0.34, -s * 0.44), base + Vector2(-s * 0.14, -s * 0.56), STONE_COLOR.lightened(0.5) * tint, 4.0)
	canvas.draw_colored_polygon(PackedVector2Array([
		base + Vector2(s * 0.2, -s * 0.48), base + Vector2(s * 0.3, -s * 0.56), base + Vector2(s * 0.32, -s * 0.46),
	]), STONE_COLOR.lightened(0.5) * tint)
	var pole := base + Vector2(-s * 0.22, -s * 0.16)
	canvas.draw_line(pole, pole + Vector2(0, -s * 0.5), ROOF_COLOR, 2.0)
	canvas.draw_colored_polygon(PackedVector2Array([
		pole + Vector2(0, -s * 0.5), pole + Vector2(-s * 0.2, -s * 0.44), pole + Vector2(0, -s * 0.38),
	]), banner)


## Work in progress: a timber frame on the tile and the rounds left.
func _draw_scaffold(canvas: CanvasItem, center: Vector2, rounds_left: int) -> void:
	var s := layout.size
	for x in [-0.42, 0.42]:
		canvas.draw_line(center + Vector2(s * x, s * 0.1), center + Vector2(s * x, -s * 0.55), TIMBER_COLOR, 3.0)
	canvas.draw_line(center + Vector2(-s * 0.46, -s * 0.5), center + Vector2(s * 0.46, -s * 0.5), TIMBER_COLOR, 3.0)
	canvas.draw_line(center + Vector2(-s * 0.42, s * 0.05), center + Vector2(s * 0.42, -s * 0.5), TIMBER_COLOR.darkened(0.3), 2.0)
	var font := ThemeDB.fallback_font
	var label := str(rounds_left)
	var fs := int(s * 0.42)
	var pos := center + Vector2(s * 0.5, -s * 0.5)
	canvas.draw_circle(pos + Vector2(fs * 0.3, -fs * 0.35), fs * 0.62, Color(0.07, 0.06, 0.08, 0.9))
	canvas.draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, LANTERN_COLOR)


## A screen-space layer that darkens the screen edges (data/view.json
## "vignette"). Sits above the map and below the HUD; ignores the mouse.
func make_vignette_layer() -> CanvasLayer:
	var layer := CanvasLayer.new()
	layer.layer = 1
	var v: Dictionary = _cfg.get("vignette", {})
	var strength := float(v.get("strength", 0.0))
	if strength <= 0.0:
		layer.visible = false
		return layer
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://src/view/vignette.gdshader")
	mat.set_shader_parameter("tint", _cfg_color_in("vignette", "color", Color.BLACK))
	mat.set_shader_parameter("strength", strength)
	mat.set_shader_parameter("inner", float(v.get("inner", 0.45)))
	mat.set_shader_parameter("outer", float(v.get("outer", 0.95)))
	rect.material = mat
	layer.add_child(rect)
	return layer


## The colour behind the map (data/view.json "background_color").
func background_color() -> Color:
	return _cfg_color("background_color", Color(0.03, 0.03, 0.05))


# --- Merged buildings (Arlo, Dec 16): one larger tile, a name, and a gold merge ---

## True when `b` is another tile of the same merged building as `a`.
static func _same_merge(a, b) -> bool:
	return a != null and b != null and a.merged != "" and b.merged == a.merged and b.merge_key == a.merge_key


## The shared ground under a merged building: its kind's colour over all three
## tiles (view.json merged_ground) and a rim around the outside of the three,
## so they read as one larger tile. `joined` marks the edges inside the group.
func _add_merge_ground(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, tile, joined: int, season_tint: Color, white_uv: Vector2) -> void:
	var cfg: Dictionary = _cfg.get("merged_ground", {})
	var colors: Dictionary = cfg.get("colors", {})
	var ground := Color(str(colors.get(tile.merged, colors.get("default", "#6a5a44"))))
	ground.a = float(cfg.get("alpha", 0.45))
	var top: PackedVector2Array = geometry.tops[c]
	_add_poly_uv(verts, uvs, cols, top, ground * season_tint, white_uv)
	var rim := Color(str(cfg.get("rim", "#d9b45a")))
	rim.a = float(cfg.get("rim_alpha", 0.8))
	var width := float(cfg.get("rim_width", 2.5))
	var center: Vector2 = geometry.centers[c]
	var inset := float(cfg.get("rim_inset", 0.95))
	for e in 6:
		if joined & (1 << e) != 0:
			continue
		var a: Vector2 = center + (top[e] - center) * inset
		var b: Vector2 = center + (top[(e + 1) % 6] - center) * inset
		_add_line_uv(verts, uvs, cols, a, b, width + 2.0, Color(0, 0, 0, rim.a * 0.45), white_uv)
		_add_line_uv(verts, uvs, cols, a, b, width, rim, white_uv)


## Play the merge on the building that now covers `c`: the three tiles and their
## old buildings dissolve to gold, then the larger building shows through as the
## gold fades. Called by main.gd for each "merged" round event.
func play_merge(c: Vector2i) -> void:
	if state == null or not bool(_cfg.get("merge_fx", {}).get("enabled", true)):
		return
	var members: Array = state.merge_members(c)
	if members.size() != 3:
		return
	var tile = state.map.get_tile(c)
	var wait := 0.0
	for m in members:
		_merge_hold[m] = true
		wait = maxf(wait, rise_left(m))  # a tile rising first lands, then the merge plays
	_merge_fx.append({"members": members, "merged": tile.merged, "t": -wait, "swapped": false})
	refresh()


func merge_fx_busy() -> bool:
	return not _merge_fx.is_empty()


func _step_merge_fx(delta: float) -> void:
	if _merge_fx.is_empty():
		return
	var cfg: Dictionary = _cfg.get("merge_fx", {})
	var dissolve := float(cfg.get("dissolve", 0.8))
	var reveal := float(cfg.get("reveal", 1.0))
	var swap := false
	for fx in _merge_fx:
		fx["t"] = float(fx["t"]) + delta
		if not fx["swapped"] and float(fx["t"]) >= dissolve:
			fx["swapped"] = true
			for m in fx["members"]:
				_merge_hold.erase(m)
			swap = true
	_merge_fx = _merge_fx.filter(func(fx) -> bool: return float(fx["t"]) < dissolve + reveal)
	if swap:
		refresh()
	elif _overlay != null:
		_overlay.queue_redraw()


## One atlas sprite drawn on the overlay with a colour (the gold of the merge).
func _draw_atlas_sprite(canvas: CanvasItem, sprite_name: String, at: Vector2, color: Color) -> void:
	if atlas == null or not art.sprites.has(sprite_name):
		return
	var sp: Dictionary = art.sprites[sprite_name]
	var rect: Rect2 = sp["rect"]
	var origin: Vector2 = sp["origin"]
	var ss: float = sp.get("supersample", art.supersample)
	canvas.draw_texture_rect_region(atlas, Rect2(at - origin / ss, rect.size / ss), rect, color)


func _building_at(c: Vector2i) -> Vector2:
	var tile = state.map.get_tile(c)
	var off: Array = _cfg.get("building_offset", {}).get(tile.terrain, [0, 0])
	return geometry.centers[c] + Vector2(float(off[0]), float(off[1]))


func _draw_merge_fx(canvas: CanvasItem) -> void:
	if _merge_fx.is_empty():
		return
	var cfg: Dictionary = _cfg.get("merge_fx", {})
	var dissolve := float(cfg.get("dissolve", 0.8))
	var reveal := float(cfg.get("reveal", 1.0))
	var gold := Color(str(cfg.get("color", "#f5c85c")))
	var glow := Color(str(cfg.get("glow", "#fff1b8")))
	for fx in _merge_fx:
		var t := float(fx["t"])
		var members: Array = fx["members"]
		if t < 0.0 or not geometry.tops.has(members[0]):
			continue
		var owner: int = state.map.get_tile(members[0]).owner_id
		var heat := 0.0  # how gold everything is, 0..1
		if t < dissolve:
			heat = smoothstep(0.0, 1.0, t / dissolve)
		else:
			heat = 1.0 - smoothstep(0.0, 1.0, (t - dissolve) / reveal)
		# The tiles: a gold wash over each top.
		for m in members:
			var fill := gold
			fill.a = 0.8 * heat
			canvas.draw_colored_polygon(geometry.tops[m], fill)
		# The buildings: the old ones turn to gold, then the new one comes out of it.
		var tint := Color.WHITE.lerp(Color(2.2, 1.8, 0.8), heat)
		tint.a = heat
		if t < dissolve:
			for m in members:
				var name := art.building_sprite(state.map.get_tile(m).improvement, _faction_color(owner))
				_draw_atlas_sprite(canvas, name, _building_at(m), tint)
		else:
			var anchor: Vector2i = art.merge_anchor(members)
			_draw_atlas_sprite(canvas, art.merged_sprite(str(fx["merged"]), members, _faction_color(owner)), _building_at(anchor), tint)
		# One rim around the three, brightest at the swap.
		var ring := glow
		ring.a = heat
		for m in members:
			var top: PackedVector2Array = geometry.tops[m]
			for d in 6:
				var n: Vector2i = m + Hex.DIRECTIONS[d]
				if members.has(n):
					continue
				var e: int = DIR_TO_EDGE[d]
				canvas.draw_line(top[e], top[(e + 1) % 6], ring, 2.0 + 4.0 * heat)
		# Sparks rising off the tiles.
		var sparks := int(cfg.get("sparks", 18))
		for i in sparks:
			var m: Vector2i = members[i % 3]
			var top: PackedVector2Array = geometry.tops[m]
			var ctr: Vector2 = geometry.centers[m]
			var k := float(i) * 0.6180339
			var p := ctr.lerp(top[i % 6], fmod(k, 1.0) * 0.85)
			var life := fmod(t * 0.9 + fmod(k * 3.0, 1.0), 1.0)
			var spark := glow
			spark.a = heat * (1.0 - life)
			canvas.draw_circle(p - Vector2(0, life * layout.size * 1.1), 1.2 + 1.8 * (1.0 - life), spark)


# --- Finished improvements rising out of the map (Arlo, Dec 17) ---

## The empty socket a rising tile leaves: its walls darkened and a dark pit
## where its top was.
func _add_rise_socket(verts: PackedVector2Array, uvs: PackedVector2Array, cols: PackedColorArray, c: Vector2i, wall: Color, white_uv: Vector2) -> void:
	var cfg: Dictionary = _cfg.get("improvement_rise", {})
	var pit := Color(str(cfg.get("socket_color", "#120d0a")))
	var w: Array = geometry.walls[c]
	_add_poly_uv(verts, uvs, cols, w[0], wall.darkened(0.6), white_uv)
	_add_poly_uv(verts, uvs, cols, w[1], wall.darkened(0.7), white_uv)
	var top: PackedVector2Array = geometry.tops[c]
	_add_poly_uv(verts, uvs, cols, top, pit, white_uv)
	var center: Vector2 = geometry.centers[c]
	var inner := PackedVector2Array()
	for p in top:
		inner.append(center + (p - center) * 0.7)
	_add_poly_uv(verts, uvs, cols, inner, pit.darkened(0.5), white_uv)


## Play the rise on a tile whose improvement just finished. `delay` seconds
## before it starts (several finishing in one turn go one after another).
## Returns the seconds until it has landed, 0 when it doesn't play.
func play_rise(c: Vector2i, delay: float = 0.0) -> float:
	if state == null or _rise == null or not bool(_cfg.get("improvement_rise", {}).get("enabled", true)):
		return 0.0
	if not geometry.centers.has(c) or _rise_hold.has(c):
		return 0.0
	var tile = state.map.get_tile(c)
	if tile == null or tile.improvement == "":
		return 0.0
	_rise_hold[c] = true
	var season_busy := _wave_old != "" or (_flip != null and _flip.visible) or not _flip_queue.is_empty()
	if season_busy:
		_rise_queue.append([c, delay])
	else:
		_start_rise(c, delay)
	refresh()
	return delay + _rise.duration()


func _start_rise(c: Vector2i, delay: float) -> void:
	var tile = state.map.get_tile(c)
	var one: Array[Vector2i] = [c]
	var season := state.season()
	var imp: String = tile.improvement
	var merged: String = tile.merged
	_rise_meshing = true
	tile.merged = ""  # the building alone; a merge plays after it lands
	var fresh := _build_band_mesh(one, season)
	tile.improvement = ""
	var before := _build_band_mesh(one, season)
	tile.improvement = imp
	tile.merged = merged
	_rise_meshing = false
	_rise.rises.append({"c": c, "t": -delay, "center": geometry.centers[c], "old": before, "new": fresh})
	_rise.visible = true


## Seconds until the tile at `c` has finished rising, 0 when it isn't.
func rise_left(c: Vector2i) -> float:
	if not _rise_hold.has(c) or _rise == null:
		return 0.0
	for r in _rise.rises:
		if r["c"] == c:
			return maxf(0.0, _rise.duration() - float(r["t"]))
	for q in _rise_queue:
		if q[0] == c:
			return float(q[1]) + _rise.duration()
	return _rise.duration()


## Seconds between several tiles that finish in the same turn.
func rise_stagger() -> float:
	return float(_cfg.get("improvement_rise", {}).get("stagger", 0.25))


## True while a tile is rising or waiting to (tests and tools).
## data/view.json as loaded.
func view_config() -> Dictionary:
	return _cfg


## True while a season flip or a rising tile is playing, so screens that
## cover the map (the battle screen) can wait for it.
func effects_busy() -> bool:
	return rise_active() or _flip_target != "" or not _flip_wanted.is_empty() or (_flip != null and _flip.visible)


func rise_active() -> bool:
	return not _rise_hold.is_empty()


func _step_rise(delta: float) -> void:
	if _rise == null:
		return
	if not _rise_queue.is_empty():
		var season_busy := _wave_old != "" or (_flip != null and _flip.visible) or not _flip_queue.is_empty()
		if not season_busy:
			for q in _rise_queue:
				_start_rise(q[0], float(q[1]))
			_rise_queue.clear()
	if not _rise.busy():
		return
	var landed := false
	for r in _rise.rises:
		r["t"] = float(r["t"]) + minf(delta, 0.05)
		if float(r["t"]) >= _rise.duration():
			_rise_hold.erase(r["c"])
			landed = true
	_rise.rises = _rise.rises.filter(func(r) -> bool: return float(r["t"]) < _rise.duration())
	_rise.visible = _rise.busy()
	_rise.queue_redraw()
	if landed:
		refresh()
	elif _overlay != null:
		_overlay.queue_redraw()


## The light at the top when the old look turns into the new one, and the
## puff of dust where the tile lands. Drawn on the overlay, over the tile.
func _draw_rise_fx(canvas: CanvasItem) -> void:
	if _rise == null or not _rise.busy():
		return
	var cfg: Dictionary = _cfg.get("improvement_rise", {})
	var glow := Color(str(cfg.get("glow", "#fff1b8")))
	var dust := Color(str(cfg.get("dust", "#b49a78")))
	var size := layout.size
	for r in _rise.rises:
		var t := float(r["t"])
		if t <= 0.0:
			continue
		var c: Vector2 = r["center"]
		# Burst of light at the swap.
		var since := t - _rise.swap_time()
		if since > -0.12 and since < 0.45:
			var k := clampf((since + 0.12) / 0.57, 0.0, 1.0)
			var at := c - Vector2(0.0, _rise.height * _rise.rise_of(t))
			var ring := glow
			ring.a = 0.9 * (1.0 - k)
			canvas.draw_arc(at, size * (0.25 + 0.75 * k), 0.0, TAU, 32, ring, 2.0 + 3.0 * (1.0 - k))
			for i in 10:
				var ang := TAU * float(i) / 10.0 + 0.3
				var d := size * (0.2 + 0.8 * k)
				var mote := glow
				mote.a = 1.0 - k
				canvas.draw_circle(at + Vector2(cos(ang), sin(ang) * 0.55) * d - Vector2(0.0, size * 0.4 * k), 1.5 + 2.0 * (1.0 - k), mote)
		# Dust where it lands.
		var landed := t - (_rise.lift_time + _rise.hang + _rise.drop_time * 0.85)
		if landed > 0.0:
			var k2 := clampf(landed / (_rise.drop_time * 0.15 + 0.35), 0.0, 1.0)
			for i in 12:
				var ang := TAU * float(i) / 12.0
				var d := size * (0.7 + 0.5 * k2)
				var puff := dust
				puff.a = 0.55 * (1.0 - k2)
				canvas.draw_circle(c + Vector2(cos(ang), sin(ang) * 0.5) * d - Vector2(0.0, size * 0.15 * k2), size * (0.08 + 0.1 * k2), puff)


## The name of each merged building on a small plate under it ("Large farm",
## "Sawmill"), hidden when zoomed far out. Settings: view.json merged_label.
func _draw_merged_labels(canvas: CanvasItem, zoom: float) -> void:
	var cfg: Dictionary = _cfg.get("merged_label", {})
	if not bool(cfg.get("enabled", true)) or zoom < float(cfg.get("hide_below_zoom", 0.45)):
		return
	var k := clampf(1.0 / maxf(zoom, 0.01), 1.0, float(cfg.get("max_scale", 1.6)))
	var font := ThemeDB.fallback_font
	var fs := int(round(float(cfg.get("font_px", 11)) * k))
	var h := fs * 1.4
	var gold := Color(str(cfg.get("color", "#e8c46a")))
	for group in _merged_groups:
		var members: Array = group[0]
		if _merge_hold.has(members[0]) or not geometry.centers.has(members[0]):
			continue
		var low := -INF
		var mid := Vector2.ZERO
		for m in members:
			var p: Vector2 = geometry.centers[m]
			mid += p / 3.0
			low = maxf(low, p.y)
		var text := str(group[1])
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var box := Rect2(Vector2(mid.x - tw * 0.5 - fs * 0.5, low + layout.size * layout.y_scale * float(cfg.get("drop", 0.35))), Vector2(tw + fs, h))
		canvas.draw_rect(box.grow(1.0), Color(0, 0, 0, 0.45))
		canvas.draw_rect(box, Color(0.07, 0.05, 0.04, 0.82))
		canvas.draw_rect(box, Color(gold, 0.7), false, maxf(1.0, k * 0.8))
		canvas.draw_string(font, Vector2(box.position.x + fs * 0.5, box.position.y + h * 0.5 + fs * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, gold)


## Every merged building on the map as [members, name], rebuilt on refresh.
var _merged_groups: Array = []


func _collect_merged_groups() -> void:
	_merged_groups.clear()
	var seen := {}
	for c in state.map.tiles:
		var t = state.map.tiles[c]
		if t.merged == "" or seen.has(t.merge_key) or _city_owner.has(c):
			continue
		seen[t.merge_key] = true
		var members: Array = state.merge_members(c)
		if members.size() == 3:
			_merged_groups.append([members, state.data.merged_name(t.merged)])
