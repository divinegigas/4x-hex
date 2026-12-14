## Draws the hex map in 2.5D isometric for the current season and handles tile selection.
## Tiles are raised blocks (terrain elevation) drawn back to front.
## Placeholder art: one flat colour per terrain per season (data/terrain.json);
## view settings come from data/view.json.
##
## Speed (the map is 90 x 62): the terrain is split into bands of rows, each its
## own child node holding one mesh (tops, walls, outlines and border lines in
## draw order) plus its glyphs. A band is rebuilt only when something on it
## changes (`refresh`), and bands off screen are skipped by the engine. Things
## that change often (units, cities, highlights, hover, selection) are drawn by
## a separate overlay node on top.
extends Node2D

signal tile_selected(coord: Vector2i)

const HexLayout = preload("res://src/view/hex_layout.gd")
const IsoMapGeometry = preload("res://src/view/iso_map_geometry.gd")
const GameState = preload("res://src/sim/game_state.gd")

const VIEW_CONFIG_PATH := "res://data/view.json"
const OUTLINE_COLOR := Color(0, 0, 0, 0.35)
const SELECT_COLOR := Color("#e8c15a")
const LAIR_COLOR := Color("#5b0f12")
const LAIR_RIM_COLOR := Color("#c23b2e")
const RAVAGED_COLOR := Color("#2a1208")
const STONE_COLOR := Color("#3a3640")
const STONE_DARK := Color("#24212a")
const ROOF_COLOR := Color("#1a1719")
const FARM_COLOR := Color("#d9b44a")
const FARM_DARK := Color("#8a6a22")
const MINE_COLOR := Color("#120f12")
const TIMBER_COLOR := Color("#6b4a2a")
const LANTERN_COLOR := Color("#f2a83b")
const WAGON_COVER := Color("#e8dcc2")
const WAGON_WOOD := Color("#5a3b22")
const BORDER_SHADOW := Color(0.02, 0.03, 0.08, 0.85)
const MARKET_COLOR := Color("#b0473a")
const FORGE_GLOW := Color("#ff7a2a")
const LOG_COLOR := Color("#8a5a32")
## Rows of tiles per terrain band.
const BAND_ROWS := 6
## Hex direction index (Hex.DIRECTIONS) -> index of the top-face edge facing it
## (edge i runs from corner i to corner i + 1; see HexLayout.corners).
const DIR_TO_EDGE := [0, 5, 4, 3, 2, 1]
const Hex = preload("res://src/sim/hex.gd")

var layout: HexLayout
var geometry: IsoMapGeometry
var state: GameState
var selected: Vector2i
var has_selection := false
## Groups of tiles outlined in a highlight colour (unit reach, build sites):
## an Array of [Array[Vector2i], Color].
var _highlight_groups: Array = []
## Tiles marked with a small citizen figure (worked tiles on the citizens tab).
var _citizen_marks: Array = []
var _citizen_color := Color.WHITE
## The tile under the mouse pointer (PC), outlined thinly.
var hovered: Vector2i
var has_hover := false
var _shade_left := 0.25
var _shade_right := 0.45
var _bands: Array[TerrainBand] = []
var _overlay: Overlay


## One band of rows: a cached mesh of its tiles plus their glyphs.
class TerrainBand extends Node2D:
	var view
	var coords: Array[Vector2i] = []
	var mesh: ArrayMesh
	var signature := 0

	func _draw() -> void:
		if mesh != null:
			draw_mesh(mesh, null)
		view._draw_glyphs(self, coords)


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
	geometry.build(state.map.tiles.keys(), func(c: Vector2i) -> float:
		return state.data.terrain_elevation(state.map.get_tile(c).terrain)
	)
	for b in _bands:
		remove_child(b)
		b.queue_free()
	_bands.clear()
	if _overlay != null:
		remove_child(_overlay)
		_overlay.queue_free()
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
		for c in by_band[key]:
			band.coords.append(c)
		add_child(band)
		_bands.append(band)
	_overlay = Overlay.new()
	_overlay.view = self
	add_child(_overlay)
	refresh()


## Rebuild the terrain bands whose tiles changed (owner, improvement, terrain,
## ravage, season) and redraw the overlay. A changed band also rebuilds the
## bands next to it, whose border lines may face the changed tiles.
func refresh() -> void:
	if state == null:
		return
	var season := state.season()
	var dirty := {}
	for i in _bands.size():
		var band := _bands[i]
		var sig := _band_signature(band, season)
		if sig != band.signature or band.mesh == null:
			band.signature = sig
			for j in [i - 1, i, i + 1]:
				if j >= 0 and j < _bands.size():
					dirty[j] = true
	for i in dirty:
		var band := _bands[i]
		band.mesh = _build_band_mesh(band.coords, season)
		band.queue_redraw()
	_overlay.queue_redraw()


func _band_signature(band: TerrainBand, season: String) -> int:
	var parts := PackedStringArray([season])
	for c in band.coords:
		var t = state.map.tiles[c]
		parts.append("%s%d%s%d" % [t.terrain, t.owner_id, t.improvement, int(t.ravaged_seasons > 0)])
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
	_citizen_marks.clear()
	if _highlight_groups.is_empty():
		_redraw_overlay()
		return
	_highlight_groups.clear()
	_redraw_overlay()


## Mark tiles with a small citizen figure (cleared by clear_highlights).
func set_citizen_marks(coords: Array, color: Color) -> void:
	_citizen_marks = coords.duplicate()
	_citizen_color = color
	_redraw_overlay()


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
	refresh()


func _on_terrain_changed(c: Vector2i) -> void:
	geometry.rebuild_tile(c, state.data.terrain_elevation(state.map.get_tile(c).terrain))
	refresh()


# --- Terrain mesh ---

func _build_band_mesh(coords: Array[Vector2i], season: String) -> ArrayMesh:
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	for c in coords:
		var tile = state.map.get_tile(c)
		var color := state.data.terrain_color(tile.terrain, season)
		if tile.is_ravaged():
			color = color.darkened(0.35)
		var w: Array = geometry.walls[c]
		_add_poly(verts, cols, w[0], color.darkened(_shade_left))
		_add_poly(verts, cols, w[1], color.darkened(_shade_right))
		var top: PackedVector2Array = geometry.tops[c]
		_add_poly(verts, cols, top, color)
		for i in 6:
			_add_line(verts, cols, top[i], top[(i + 1) % 6], 1.5, OUTLINE_COLOR)
		if tile.owner_id >= 0:
			_add_border_edges(verts, cols, c, tile.owner_id, top, geometry.centers[c])
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Territory: a bold line along each edge that faces land of another owner (or
## the map edge), with a dark shadow under it so it reads on any terrain.
func _add_border_edges(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2i, owner: int, top: PackedVector2Array, center: Vector2) -> void:
	var color := _border_color(owner)
	for d in 6:
		var n = state.map.get_tile(c + Hex.DIRECTIONS[d])
		if n != null and n.owner_id == owner:
			continue
		var e: int = DIR_TO_EDGE[d]
		var a: Vector2 = center + (top[e] - center) * 0.9
		var b: Vector2 = center + (top[(e + 1) % 6] - center) * 0.9
		_add_line(verts, cols, a, b, 6.5, BORDER_SHADOW)
		_add_line(verts, cols, a, b, 3.5, color)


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


## Glyphs on a band's tiles (lairs, ravage marks, improvements), drawn by the band.
func _draw_glyphs(canvas: CanvasItem, coords: Array[Vector2i]) -> void:
	for c in coords:
		var tile = state.map.get_tile(c)
		var center: Vector2 = geometry.centers[c]
		if tile.is_ravaged():
			var sx := layout.size * 0.45
			var sy := sx * layout.y_scale
			canvas.draw_line(center + Vector2(-sx, -sy), center + Vector2(sx, sy), RAVAGED_COLOR, 3.0)
			canvas.draw_line(center + Vector2(-sx, sy), center + Vector2(sx, -sy), RAVAGED_COLOR, 3.0)
		if tile.savage_spawn:
			_draw_lair(canvas, center)
		match tile.improvement:
			"farm":
				_draw_farm(canvas, center)
			"mine":
				_draw_mine(canvas, center)
			"entertainment":
				_draw_district(canvas, center)
			"lumber_camp":
				_draw_lumber_camp(canvas, center)
			"market":
				_draw_market(canvas, center)
			"manufacturing":
				_draw_manufacturing(canvas, center)


func _draw_overlay(canvas: CanvasItem) -> void:
	if state == null:
		return
	for city in state.cities:
		_draw_city(canvas, geometry.centers[city.coord], _faction_color(city.owner_id))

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

	for c in _citizen_marks:
		if geometry.centers.has(c):
			_draw_citizen(canvas, geometry.centers[c], _citizen_color)

	for u in state.units:
		var at: Vector2 = geometry.centers[u.coord]
		if u.job != "":
			_draw_scaffold(canvas, at, state.job_rounds_left(u))
		if state.city_at(u.coord) != null:
			at += Vector2(layout.size * 0.32, layout.size * 0.18)  # beside the keep, not inside it
		var banner := _faction_color(u.owner_id)
		if bool(state.data.unit_type(u.type_id).get("builds", false)):
			_draw_engineers(canvas, at, banner, u.moves_left > 0.0)
		else:
			_draw_settlers(canvas, at, banner, u.moves_left > 0.0)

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
	return Color.html(state.data.race_border_color(f.race_id))


## A citizen at work: a small figure (head and shoulders) on the tile.
func _draw_citizen(canvas: CanvasItem, center: Vector2, color: Color) -> void:
	var s := layout.size
	var base := center + Vector2(-s * 0.3, s * 0.02)
	canvas.draw_circle(base + Vector2(0, -s * 0.06), s * 0.15, Color(0, 0, 0, 0.55))
	canvas.draw_colored_polygon(PackedVector2Array([
		base + Vector2(-s * 0.1, 0), base + Vector2(-s * 0.07, -s * 0.12),
		base + Vector2(s * 0.07, -s * 0.12), base + Vector2(s * 0.1, 0),
	]), color)
	canvas.draw_circle(base + Vector2(0, -s * 0.17), s * 0.055, color)


## Placeholder city: a stone keep with two towers and a banner in the owner's colour.
func _draw_city(canvas: CanvasItem, center: Vector2, banner: Color) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.18
	var hall := Rect2(center.x - s * 0.38, base_y - s * 0.42, s * 0.76, s * 0.42)
	canvas.draw_rect(hall, STONE_COLOR)
	canvas.draw_colored_polygon(PackedVector2Array([
		Vector2(hall.position.x - s * 0.05, hall.position.y),
		Vector2(center.x, hall.position.y - s * 0.28),
		Vector2(hall.end.x + s * 0.05, hall.position.y),
	]), ROOF_COLOR)
	for side in [-1.0, 1.0]:
		var tx: float = center.x + side * s * 0.42
		var tower := Rect2(tx - s * 0.12, base_y - s * 0.72, s * 0.24, s * 0.72)
		canvas.draw_rect(tower, STONE_DARK)
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(tower.position.x - s * 0.03, tower.position.y),
			Vector2(tx, tower.position.y - s * 0.22),
			Vector2(tower.end.x + s * 0.03, tower.position.y),
		]), ROOF_COLOR)
	canvas.draw_rect(Rect2(center.x - s * 0.08, base_y - s * 0.2, s * 0.16, s * 0.2), ROOF_COLOR)  # gate
	var pole_top := Vector2(center.x, hall.position.y - s * 0.62)
	canvas.draw_line(Vector2(center.x, hall.position.y - s * 0.26), pole_top, ROOF_COLOR, 2.0)
	canvas.draw_colored_polygon(PackedVector2Array([
		pole_top, pole_top + Vector2(s * 0.3, s * 0.07), pole_top + Vector2(0, s * 0.15),
	]), banner)


## A lair is a dark pit: an ellipse lying flat on the tile.
func _draw_lair(canvas: CanvasItem, center: Vector2) -> void:
	var r := layout.size * 0.26
	canvas.draw_set_transform(center, 0.0, Vector2(1.0, layout.y_scale))
	canvas.draw_circle(Vector2.ZERO, r, LAIR_COLOR)
	canvas.draw_arc(Vector2.ZERO, r, 0.0, TAU, 24, LAIR_RIM_COLOR, 2.5)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Placeholder farm: golden furrows lying flat on the tile.
func _draw_farm(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	canvas.draw_set_transform(center, 0.0, Vector2(1.0, layout.y_scale))
	for i in range(-2, 3):
		var y := float(i) * s * 0.13
		canvas.draw_line(Vector2(-s * 0.42, y), Vector2(s * 0.42, y), FARM_COLOR if i % 2 == 0 else FARM_DARK, s * 0.07)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Placeholder mine: a timber-framed dark entrance.
func _draw_mine(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	var base := center + Vector2(0, s * 0.12)
	canvas.draw_colored_polygon(PackedVector2Array([
		base + Vector2(-s * 0.26, 0), base + Vector2(-s * 0.18, -s * 0.36),
		base + Vector2(s * 0.18, -s * 0.36), base + Vector2(s * 0.26, 0),
	]), MINE_COLOR)
	canvas.draw_line(base + Vector2(-s * 0.22, 0), base + Vector2(-s * 0.16, -s * 0.4), TIMBER_COLOR, 3.0)
	canvas.draw_line(base + Vector2(s * 0.22, 0), base + Vector2(s * 0.16, -s * 0.4), TIMBER_COLOR, 3.0)
	canvas.draw_line(base + Vector2(-s * 0.22, -s * 0.4), base + Vector2(s * 0.22, -s * 0.4), TIMBER_COLOR, 3.0)


## Placeholder entertainment district: a timber hall with a lit lantern.
func _draw_district(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.12
	var hall := Rect2(center.x - s * 0.3, base_y - s * 0.32, s * 0.6, s * 0.32)
	canvas.draw_rect(hall, TIMBER_COLOR)
	canvas.draw_colored_polygon(PackedVector2Array([
		Vector2(hall.position.x - s * 0.05, hall.position.y),
		Vector2(center.x, hall.position.y - s * 0.24),
		Vector2(hall.end.x + s * 0.05, hall.position.y),
	]), ROOF_COLOR)
	canvas.draw_circle(Vector2(center.x, base_y - s * 0.16), s * 0.07, LANTERN_COLOR)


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


## Placeholder lumber camp: a stack of logs and a saw horse.
func _draw_lumber_camp(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	var base := center + Vector2(0, s * 0.1)
	for i in 3:
		var y := base.y - s * 0.08 * i
		var inset := s * 0.06 * i
		canvas.draw_line(Vector2(base.x - s * 0.3 + inset, y), Vector2(base.x + s * 0.3 - inset, y), LOG_COLOR.darkened(0.15 * i), s * 0.09)
	canvas.draw_circle(Vector2(base.x + s * 0.3, base.y), s * 0.045, FARM_COLOR)
	canvas.draw_circle(Vector2(base.x + s * 0.24, base.y - s * 0.08), s * 0.045, FARM_COLOR)
	canvas.draw_line(base + Vector2(-s * 0.36, -s * 0.3), base + Vector2(-s * 0.1, -s * 0.06), WAGON_COVER, 2.5)


## Placeholder market district: a striped awning over a stall.
func _draw_market(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.12
	canvas.draw_rect(Rect2(center.x - s * 0.28, base_y - s * 0.24, s * 0.56, s * 0.24), TIMBER_COLOR)
	for i in 4:
		var x0 := center.x - s * 0.34 + s * 0.17 * i
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(x0, base_y - s * 0.24), Vector2(x0 + s * 0.17, base_y - s * 0.24),
			Vector2(x0 + s * 0.14, base_y - s * 0.42), Vector2(x0 + s * 0.03, base_y - s * 0.42),
		]), MARKET_COLOR if i % 2 == 0 else WAGON_COVER)
	canvas.draw_circle(Vector2(center.x, base_y - s * 0.1), s * 0.06, FARM_COLOR)


## Placeholder manufacturing district: a workshop with a smoking chimney and a forge glow.
func _draw_manufacturing(canvas: CanvasItem, center: Vector2) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.12
	var hall := Rect2(center.x - s * 0.32, base_y - s * 0.3, s * 0.56, s * 0.3)
	canvas.draw_rect(hall, STONE_COLOR)
	canvas.draw_colored_polygon(PackedVector2Array([
		Vector2(hall.position.x - s * 0.04, hall.position.y), Vector2(center.x - s * 0.04, hall.position.y - s * 0.2),
		Vector2(hall.end.x + s * 0.04, hall.position.y),
	]), ROOF_COLOR)
	canvas.draw_rect(Rect2(center.x + s * 0.14, base_y - s * 0.62, s * 0.1, s * 0.34), STONE_DARK)
	canvas.draw_circle(Vector2(center.x + s * 0.22, base_y - s * 0.72), s * 0.07, Color(0.55, 0.55, 0.6, 0.6))
	canvas.draw_circle(Vector2(center.x + s * 0.3, base_y - s * 0.82), s * 0.09, Color(0.55, 0.55, 0.6, 0.4))
	canvas.draw_rect(Rect2(center.x - s * 0.12, base_y - s * 0.16, s * 0.16, s * 0.16), FORGE_GLOW)
