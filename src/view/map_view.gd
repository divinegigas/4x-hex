## Draws the hex map in 2.5D isometric for the current season and handles tile selection.
## Tiles are raised blocks (terrain elevation) drawn back to front.
## Placeholder art: one flat colour per terrain per season (data/terrain.json);
## view settings come from data/view.json.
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

var layout: HexLayout
var geometry: IsoMapGeometry
var state: GameState
var selected: Vector2i
var has_selection := false
## Groups of tiles outlined in a highlight colour (unit reach, build sites):
## an Array of [Array[Vector2i], Color].
var _highlight_groups: Array = []
## The tile under the mouse pointer (PC), outlined thinly.
var hovered: Vector2i
var has_hover := false
var _shade_left := 0.25
var _shade_right := 0.45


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
	has_selection = false
	geometry.build(state.map.tiles.keys(), func(c: Vector2i) -> float:
		return state.data.terrain_elevation(state.map.get_tile(c).terrain)
	)
	queue_redraw()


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
	queue_redraw()
	tile_selected.emit(selected)
	return true


## Select a tile without emitting tile_selected (the caller already handled it).
func set_selected(c: Vector2i) -> void:
	selected = c
	has_selection = true
	queue_redraw()


## The tile drawn under a world position, or null.
func tile_at_world(world_pos: Vector2) -> Variant:
	if state == null:
		return null
	return geometry.pick(to_local(world_pos))


func clear_selection() -> void:
	has_selection = false
	queue_redraw()


## Replace all highlights with one group.
func set_highlights(coords: Array, color: Color) -> void:
	_highlight_groups.clear()
	add_highlights(coords, color)


## Add a group of highlighted tiles on top of the existing ones.
func add_highlights(coords: Array, color: Color) -> void:
	if coords.is_empty():
		return
	_highlight_groups.append([coords.duplicate(), color])
	queue_redraw()


func clear_highlights() -> void:
	if _highlight_groups.is_empty():
		return
	_highlight_groups.clear()
	queue_redraw()


func set_hover(c: Variant) -> void:
	if c == null:
		if has_hover:
			has_hover = false
			queue_redraw()
		return
	if has_hover and hovered == c:
		return
	hovered = c
	has_hover = true
	queue_redraw()


func _on_season_changed(_season_id: String) -> void:
	queue_redraw()


func _draw() -> void:
	if state == null:
		return
	var season := state.season()
	for c in geometry.order:
		var tile = state.map.get_tile(c)
		var color := state.data.terrain_color(tile.terrain, season)
		if tile.is_ravaged():
			color = color.darkened(0.35)
		var w: Array = geometry.walls[c]
		draw_colored_polygon(w[0], color.darkened(_shade_left))
		draw_colored_polygon(w[1], color.darkened(_shade_right))
		var top: PackedVector2Array = geometry.tops[c]
		draw_colored_polygon(top, color)
		var loop := top.duplicate()
		loop.append(top[0])
		draw_polyline(loop, OUTLINE_COLOR, 1.5)

		var center: Vector2 = geometry.centers[c]
		if tile.is_ravaged():
			var sx := layout.size * 0.45
			var sy := sx * layout.y_scale
			draw_line(center + Vector2(-sx, -sy), center + Vector2(sx, sy), RAVAGED_COLOR, 3.0)
			draw_line(center + Vector2(-sx, sy), center + Vector2(sx, -sy), RAVAGED_COLOR, 3.0)
		if tile.savage_spawn:
			_draw_lair(center)
		match tile.improvement:
			"farm":
				_draw_farm(center)
			"mine":
				_draw_mine(center)
			"entertainment":
				_draw_district(center)
		if tile.owner_id >= 0:
			_draw_border(top, center, _faction_color(tile.owner_id))

	# Cities after all tiles so their towers stand above the terrain around them.
	for city in state.cities:
		_draw_city(geometry.centers[city.coord], _faction_color(city.owner_id))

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
			draw_polyline(ring, group[1], 3.0)
		inset -= 0.14  # A later group sits inside an earlier one on shared tiles.

	for u in state.units:
		var at: Vector2 = geometry.centers[u.coord]
		if u.job != "":
			_draw_scaffold(at, u.job_rounds_left)
		if state.city_at(u.coord) != null:
			at += Vector2(layout.size * 0.32, layout.size * 0.18)  # beside the keep, not inside it
		var banner := _faction_color(u.owner_id)
		if bool(state.data.unit_type(u.type_id).get("builds", false)):
			_draw_engineers(at, banner, u.moves_left > 0.0)
		else:
			_draw_settlers(at, banner, u.moves_left > 0.0)

	if has_hover and geometry.tops.has(hovered) and not (has_selection and hovered == selected):
		var hv: PackedVector2Array = geometry.tops[hovered]
		var hline := hv.duplicate()
		hline.append(hv[0])
		draw_polyline(hline, Color(1, 1, 1, 0.55), 2.0)

	# Drawn last so the selection stays visible even behind tall terrain.
	if has_selection:
		var sel: PackedVector2Array = geometry.tops[selected]
		var outline := sel.duplicate()
		outline.append(sel[0])
		draw_polyline(outline, SELECT_COLOR, 4.0)


func _faction_color(faction_id: int) -> Color:
	var f = state.get_faction(faction_id)
	if f == null:
		return Color.WHITE
	return Color.html(f.color_html)


## Territory: an inset outline of the top face in the owner's colour.
func _draw_border(top: PackedVector2Array, center: Vector2, color: Color) -> void:
	var inset := PackedVector2Array()
	for p in top:
		inset.append(center + (p - center) * 0.86)
	inset.append(inset[0])
	draw_polyline(inset, Color(color, 0.85), 2.5)


## Placeholder city: a stone keep with two towers and a banner in the owner's colour.
func _draw_city(center: Vector2, banner: Color) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.18
	var hall := Rect2(center.x - s * 0.38, base_y - s * 0.42, s * 0.76, s * 0.42)
	draw_rect(hall, STONE_COLOR)
	draw_colored_polygon(PackedVector2Array([
		Vector2(hall.position.x - s * 0.05, hall.position.y),
		Vector2(center.x, hall.position.y - s * 0.28),
		Vector2(hall.end.x + s * 0.05, hall.position.y),
	]), ROOF_COLOR)
	for side in [-1.0, 1.0]:
		var tx: float = center.x + side * s * 0.42
		var tower := Rect2(tx - s * 0.12, base_y - s * 0.72, s * 0.24, s * 0.72)
		draw_rect(tower, STONE_DARK)
		draw_colored_polygon(PackedVector2Array([
			Vector2(tower.position.x - s * 0.03, tower.position.y),
			Vector2(tx, tower.position.y - s * 0.22),
			Vector2(tower.end.x + s * 0.03, tower.position.y),
		]), ROOF_COLOR)
	draw_rect(Rect2(center.x - s * 0.08, base_y - s * 0.2, s * 0.16, s * 0.2), ROOF_COLOR)  # gate
	var pole_top := Vector2(center.x, hall.position.y - s * 0.62)
	draw_line(Vector2(center.x, hall.position.y - s * 0.26), pole_top, ROOF_COLOR, 2.0)
	draw_colored_polygon(PackedVector2Array([
		pole_top, pole_top + Vector2(s * 0.3, s * 0.07), pole_top + Vector2(0, s * 0.15),
	]), banner)


## A lair is a dark pit: an ellipse lying flat on the tile.
func _draw_lair(center: Vector2) -> void:
	var r := layout.size * 0.26
	draw_set_transform(center, 0.0, Vector2(1.0, layout.y_scale))
	draw_circle(Vector2.ZERO, r, LAIR_COLOR)
	draw_arc(Vector2.ZERO, r, 0.0, TAU, 24, LAIR_RIM_COLOR, 2.5)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Placeholder farm: golden furrows lying flat on the tile.
func _draw_farm(center: Vector2) -> void:
	var s := layout.size
	draw_set_transform(center, 0.0, Vector2(1.0, layout.y_scale))
	for i in range(-2, 3):
		var y := float(i) * s * 0.13
		draw_line(Vector2(-s * 0.42, y), Vector2(s * 0.42, y), FARM_COLOR if i % 2 == 0 else FARM_DARK, s * 0.07)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Placeholder mine: a timber-framed dark entrance.
func _draw_mine(center: Vector2) -> void:
	var s := layout.size
	var base := center + Vector2(0, s * 0.12)
	draw_colored_polygon(PackedVector2Array([
		base + Vector2(-s * 0.26, 0), base + Vector2(-s * 0.18, -s * 0.36),
		base + Vector2(s * 0.18, -s * 0.36), base + Vector2(s * 0.26, 0),
	]), MINE_COLOR)
	draw_line(base + Vector2(-s * 0.22, 0), base + Vector2(-s * 0.16, -s * 0.4), TIMBER_COLOR, 3.0)
	draw_line(base + Vector2(s * 0.22, 0), base + Vector2(s * 0.16, -s * 0.4), TIMBER_COLOR, 3.0)
	draw_line(base + Vector2(-s * 0.22, -s * 0.4), base + Vector2(s * 0.22, -s * 0.4), TIMBER_COLOR, 3.0)


## Placeholder entertainment district: a timber hall with a lit lantern.
func _draw_district(center: Vector2) -> void:
	var s := layout.size
	var base_y := center.y + s * 0.12
	var hall := Rect2(center.x - s * 0.3, base_y - s * 0.32, s * 0.6, s * 0.32)
	draw_rect(hall, TIMBER_COLOR)
	draw_colored_polygon(PackedVector2Array([
		Vector2(hall.position.x - s * 0.05, hall.position.y),
		Vector2(center.x, hall.position.y - s * 0.24),
		Vector2(hall.end.x + s * 0.05, hall.position.y),
	]), ROOF_COLOR)
	draw_circle(Vector2(center.x, base_y - s * 0.16), s * 0.07, LANTERN_COLOR)


## Placeholder settlers: a covered wagon with a pennant in the owner's colour.
## Dimmed once it has no movement left this round.
func _draw_settlers(center: Vector2, banner: Color, can_move: bool) -> void:
	var s := layout.size
	var tint := Color.WHITE if can_move else Color(0.6, 0.6, 0.6)
	var base := center + Vector2(0, s * 0.05)
	draw_rect(Rect2(base.x - s * 0.3, base.y - s * 0.14, s * 0.6, s * 0.14), WAGON_WOOD * tint)
	draw_colored_polygon(PackedVector2Array([
		base + Vector2(-s * 0.28, -s * 0.14), base + Vector2(-s * 0.22, -s * 0.4),
		base + Vector2(s * 0.22, -s * 0.4), base + Vector2(s * 0.28, -s * 0.14),
	]), WAGON_COVER * tint)
	for side in [-1.0, 1.0]:
		var wc: Vector2 = base + Vector2(side * s * 0.18, s * 0.02)
		draw_circle(wc, s * 0.09, ROOF_COLOR)
		draw_circle(wc, s * 0.04, WAGON_WOOD)
	var pole := base + Vector2(s * 0.22, -s * 0.4)
	draw_line(pole, pole + Vector2(0, -s * 0.28), ROOF_COLOR, 2.0)
	draw_colored_polygon(PackedVector2Array([
		pole + Vector2(0, -s * 0.28), pole + Vector2(s * 0.22, -s * 0.22), pole + Vector2(0, -s * 0.16),
	]), banner)


## Placeholder engineers: a pick and a shovel crossed over a toolbox, with a
## pennant in the owner's colour. Dimmed once it has no movement left this round.
func _draw_engineers(center: Vector2, banner: Color, can_move: bool) -> void:
	var s := layout.size
	var tint := Color.WHITE if can_move else Color(0.6, 0.6, 0.6)
	var base := center + Vector2(0, s * 0.05)
	draw_rect(Rect2(base.x - s * 0.22, base.y - s * 0.16, s * 0.44, s * 0.16), WAGON_WOOD * tint)
	draw_rect(Rect2(base.x - s * 0.22, base.y - s * 0.16, s * 0.44, s * 0.04), TIMBER_COLOR.lightened(0.2) * tint)
	draw_line(base + Vector2(-s * 0.24, -s * 0.5), base + Vector2(s * 0.12, -s * 0.12), WAGON_COVER * tint, 3.0)
	draw_line(base + Vector2(s * 0.24, -s * 0.5), base + Vector2(-s * 0.12, -s * 0.12), WAGON_COVER * tint, 3.0)
	draw_line(base + Vector2(-s * 0.34, -s * 0.44), base + Vector2(-s * 0.14, -s * 0.56), STONE_COLOR.lightened(0.5) * tint, 4.0)
	draw_colored_polygon(PackedVector2Array([
		base + Vector2(s * 0.2, -s * 0.48), base + Vector2(s * 0.3, -s * 0.56), base + Vector2(s * 0.32, -s * 0.46),
	]), STONE_COLOR.lightened(0.5) * tint)
	var pole := base + Vector2(-s * 0.22, -s * 0.16)
	draw_line(pole, pole + Vector2(0, -s * 0.5), ROOF_COLOR, 2.0)
	draw_colored_polygon(PackedVector2Array([
		pole + Vector2(0, -s * 0.5), pole + Vector2(-s * 0.2, -s * 0.44), pole + Vector2(0, -s * 0.38),
	]), banner)


## Work in progress: a timber frame on the tile and the rounds left.
func _draw_scaffold(center: Vector2, rounds_left: int) -> void:
	var s := layout.size
	for x in [-0.42, 0.42]:
		draw_line(center + Vector2(s * x, s * 0.1), center + Vector2(s * x, -s * 0.55), TIMBER_COLOR, 3.0)
	draw_line(center + Vector2(-s * 0.46, -s * 0.5), center + Vector2(s * 0.46, -s * 0.5), TIMBER_COLOR, 3.0)
	draw_line(center + Vector2(-s * 0.42, s * 0.05), center + Vector2(s * 0.42, -s * 0.5), TIMBER_COLOR.darkened(0.3), 2.0)
	var font := ThemeDB.fallback_font
	var label := str(rounds_left)
	var fs := int(s * 0.42)
	var pos := center + Vector2(s * 0.5, -s * 0.5)
	draw_circle(pos + Vector2(fs * 0.3, -fs * 0.35), fs * 0.62, Color(0.07, 0.06, 0.08, 0.9))
	draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, LANTERN_COLOR)
