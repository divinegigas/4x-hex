## The research button by the next-turn skull (Arlo, Dec 19: "a green bubbling
## flask. It should be smaller and to the left of the next turn. And when you
## hover over it the current research is shown on a sword that slides out. And
## if you click it opens the research menu").
##
## A round-bottomed glass flask of green brew on a dark disc ringed with the
## skull's chains; bubbles rise and pop out of its neck. Hovering slides a
## sword out to the left, its blade engraved with what is being researched and
## the turns left, a thin line of progress along the edge. With nothing picked
## the brew turns amber and pulses, and the blade asks you to pick. Drawn in
## code, no baked art; numbers are data/view.json "research_flask". Emits
## pressed. Owns no game logic: hud.gd feeds it set_research.
extends Control

const UiStyle = preload("res://src/ui/ui_style.gd")
const CHAINS := "res://assets/ui/turn_button/chains.png"

signal pressed

var cfg: Dictionary = {}
var hovered := false
## What the blade says (plain text), progress 0..1, and whether nothing is picked.
var blade_text := "Research"
var progress := 0.0
var needs_pick := false

var _size := 92.0
var _time := 0.0
var _slide := 0.0  # 0 sheathed, 1 fully out
var _bubbles: Array = []  # [{x, y, r, v, life}]
var _spawn := 0.0
var _sword: Control
var _chains_tex: Texture2D
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	cfg = _load_cfg()
	_size = float(cfg.get("size", 92.0))
	custom_minimum_size = Vector2(_size, _size)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_rng.seed = 7
	if ResourceLoader.exists(CHAINS):
		_chains_tex = load(CHAINS)
	_sword = Control.new()
	_sword.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sword.show_behind_parent = true
	_sword.draw.connect(_draw_sword)
	add_child(_sword)
	_layout_sword()


func _load_cfg() -> Dictionary:
	var f := FileAccess.open("res://data/view.json", FileAccess.READ)
	if f == null:
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d.get("research_flask", {}) if d is Dictionary else {}


func _layout_sword() -> void:
	var length := float(cfg.get("sword_length", 360.0))
	_sword.position = Vector2(-length, _size * 0.5 - 22.0)
	_sword.size = Vector2(length + _size * 0.5, 44.0)


## What is being researched: the blade's words, progress 0..1, and whether the
## player still has to pick something.
func set_research(text: String, done: float, pick: bool) -> void:
	blade_text = text
	progress = clampf(done, 0.0, 1.0)
	needs_pick = pick
	_sword.queue_redraw()


func _on_flask(p: Vector2) -> bool:
	return p.distance_to(Vector2(_size, _size) * 0.5) <= _size * 0.5


func _has_point(point: Vector2) -> bool:
	return _on_flask(point)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _on_flask(event.position)
		if h != hovered:
			hovered = h
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		if _on_flask(event.position):
			pressed.emit()
		accept_event()
	elif event is InputEventScreenTouch and not event.pressed:
		pressed.emit()
		accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		hovered = false


func _process(delta: float) -> void:
	_time += delta
	var target := 1.0 if hovered else 0.0
	_slide = move_toward(_slide, target, delta / maxf(0.05, float(cfg.get("slide_time", 0.22))))
	# Bubbles: rise from the brew, wobble, and pop above the neck.
	_spawn -= delta
	if _spawn <= 0.0:
		_spawn = float(cfg.get("bubble_every", 0.16)) * (0.6 if hovered else 1.0)
		_bubbles.append({"x": _rng.randf_range(-0.16, 0.16), "y": 0.18, "r": _rng.randf_range(0.018, 0.04),
			"v": _rng.randf_range(0.22, 0.38), "life": 0.0, "seed": _rng.randf() * TAU})
	for b in _bubbles:
		b["y"] = float(b["y"]) - float(b["v"]) * delta
		b["life"] = float(b["life"]) + delta
	_bubbles = _bubbles.filter(func(b) -> bool: return float(b["y"]) > -0.62)
	queue_redraw()
	_sword.queue_redraw()


func _brew_color() -> Color:
	if needs_pick:
		var pulse := 0.5 + 0.5 * sin(_time * 4.0)
		return Color(cfg.get("pick_color", "#e6a23c")).lerp(Color("#ffd27a"), pulse * 0.4)
	return Color(cfg.get("brew_color", "#5fd35a"))


func _draw() -> void:
	var s := _size
	var c := Vector2(s, s) * 0.5
	# Dark disc and the skull's chain ring, small.
	draw_circle(c, s * 0.47, Color(0.03, 0.02, 0.04, 0.6))
	if _chains_tex != null:
		draw_set_transform(c, _time * 0.05, Vector2.ONE)
		draw_texture_rect(_chains_tex, Rect2(-c, Vector2(s, s)), false, Color(0.85, 0.85, 0.9, 0.9))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	draw_arc(c, s * 0.47, 0.0, TAU, 48, Color(UiStyle.GOLD, 0.35 if hovered else 0.12), 1.5, true)
	# The flask, in units of the disc: body centre a little low, a neck up top.
	var u := s * 0.5
	var body_c := c + Vector2(0, u * 0.18)
	var body_r := u * 0.36
	var neck_w := u * 0.13
	var neck_top := c.y - u * 0.5
	var neck_bottom := body_c.y - body_r * 0.8
	var brew := _brew_color()
	# Glow behind the glass.
	for i in 4:
		draw_circle(body_c, body_r * (1.25 + i * 0.18), Color(brew, 0.07 - i * 0.012))
	# Brew: the lower part of the body under a gently rocking surface.
	var r := body_r * 0.94
	var level := body_c.y - body_r * 0.12
	var a0 := asin(clampf((level - body_c.y) / r, -1.0, 1.0))  # right edge of the surface
	var shape := PackedVector2Array()
	var steps := 28
	for i in steps + 1:
		var a := lerpf(a0, PI - a0, float(i) / float(steps))  # right, round the bottom, to the left
		shape.append(body_c + Vector2(cos(a), sin(a)) * r)
	var hw := r * cos(a0)
	for i in range(1, 8):
		var t := float(i) / 8.0
		var x := lerpf(body_c.x - hw, body_c.x + hw, t)
		var y := level + sin(t * PI * 2.0 + _time * 3.0) * body_r * 0.035 + sin(_time * 2.3) * body_r * 0.05 * (t - 0.5)
		shape.append(Vector2(x, y))
	draw_colored_polygon(shape, Color(brew, 0.92))
	# A darker floor of the brew.
	draw_arc(body_c, body_r * 0.8, PI * 0.2, PI * 0.8, 16, Color(brew.darkened(0.45), 0.6), body_r * 0.28)
	# Bubbles inside the brew and rising out of the neck.
	for b in _bubbles:
		var y := float(b["y"])
		var px := c.x + float(b["x"]) * u * (1.0 if y > -0.3 else 0.35) + sin(float(b["seed"]) + float(b["life"]) * 9.0) * u * 0.02
		var py := c.y + y * u
		if py > level + 2.0 or py < neck_bottom:
			var col := Color(brew.lightened(0.45), 0.85 if py > level else 0.6)
			draw_arc(Vector2(px, py), float(b["r"]) * u, 0.0, TAU, 12, col, 1.2, true)
	# Glass: the body ring, the neck, a lip and highlights.
	var glass := Color(0.86, 0.9, 0.95, 0.85)
	draw_arc(body_c, body_r, -PI * 0.5 + 0.38, -PI * 0.5 - 0.38 + TAU, 40, glass, 2.0, true)
	draw_line(Vector2(c.x - neck_w, neck_bottom), Vector2(c.x - neck_w, neck_top), glass, 2.0, true)
	draw_line(Vector2(c.x + neck_w, neck_bottom), Vector2(c.x + neck_w, neck_top), glass, 2.0, true)
	draw_line(Vector2(c.x - neck_w * 1.5, neck_top), Vector2(c.x + neck_w * 1.5, neck_top), glass, 3.0, true)
	draw_rect(Rect2(c.x - neck_w + 1.0, neck_top + 2.0, neck_w * 2.0 - 2.0, neck_bottom - neck_top), Color(0.8, 0.88, 1.0, 0.08))
	draw_arc(body_c, body_r * 0.72, PI * 1.1, PI * 1.38, 10, Color(1, 1, 1, 0.55), 2.0, true)
	draw_circle(body_c + Vector2(body_r * 0.42, -body_r * 0.38), body_r * 0.06, Color(1, 1, 1, 0.5))
	if hovered:
		draw_arc(body_c, body_r + 2.0, 0.0, TAU, 40, Color(brew, 0.5), 1.5, true)


## The sword: hilt at the flask, blade sliding out to the left with the words.
func _draw_sword() -> void:
	if _slide <= 0.001:
		return
	var e := ease(_slide, -2.2)
	var full := float(cfg.get("sword_length", 360.0))
	var w := _sword.size.x
	var mid := _sword.size.y * 0.5
	var hilt_x := w - _size * 0.5 - 4.0  # crossguard just left of the flask's centre... behind the disc
	var tip_x := hilt_x - full * e
	var half := 15.0
	# Grip and pommel peek out behind the disc; the crossguard sits at its edge.
	var guard_x := hilt_x - _size * 0.36
	var steel_top := Color("#c9ced6")
	var steel_bot := Color("#6f7682")
	if tip_x < guard_x - 20.0:
		var blade := PackedVector2Array([Vector2(guard_x, mid - half), Vector2(tip_x + 26.0, mid - half),
			Vector2(tip_x, mid), Vector2(tip_x + 26.0, mid + half), Vector2(guard_x, mid + half)])
		var cols := PackedColorArray([steel_top, steel_top, steel_top.lerp(steel_bot, 0.5), steel_bot, steel_bot])
		_sword.draw_polygon(blade, cols)
		_sword.draw_polyline(PackedVector2Array([Vector2(guard_x, mid - half), Vector2(tip_x + 26.0, mid - half), Vector2(tip_x, mid),
			Vector2(tip_x + 26.0, mid + half), Vector2(guard_x, mid + half)]), Color(0.08, 0.07, 0.09, 0.9), 1.5, true)
		# The fuller: a dark groove along the blade, then progress as a gold line on the edge.
		_sword.draw_line(Vector2(guard_x - 6.0, mid - half * 0.62), Vector2(tip_x + 36.0, mid - half * 0.62), Color(0.25, 0.27, 0.32, 0.55), 1.5)
		var len := guard_x - (tip_x + 26.0)
		if progress > 0.0 and not needs_pick:
			_sword.draw_line(Vector2(guard_x, mid + half - 2.0), Vector2(guard_x - len * progress, mid + half - 2.0), UiStyle.color_of("research"), 3.0)
		# The words, engraved: dark text with a faint light edge, clipped to the blade.
		var font := UiStyle.medium_font()
		var fs := int(cfg.get("font_size", 15))
		var text := blade_text
		var room := len - 18.0
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		while tw > room and text.length() > 4:
			text = text.substr(0, text.length() - 2) + "…"
			tw = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if tw <= room:
			var at := Vector2(guard_x - 10.0 - tw, mid + fs * 0.36)
			var alpha := clampf((e - 0.55) / 0.45, 0.0, 1.0)
			_sword.draw_string(font, at + Vector2(0, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.35 * alpha))
			_sword.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(UiStyle.color_of("research").darkened(0.7) if not needs_pick else Color("#4a2a08"), alpha))
	# Crossguard and grip, iron and leather.
	_sword.draw_rect(Rect2(guard_x - 5.0, mid - half - 9.0, 10.0, (half + 9.0) * 2.0), Color("#3a3438"))
	_sword.draw_rect(Rect2(guard_x - 5.0, mid - half - 9.0, 10.0, (half + 9.0) * 2.0), Color(UiStyle.GOLD, 0.6), false, 1.5)
	_sword.draw_rect(Rect2(guard_x + 5.0, mid - 6.0, hilt_x - guard_x, 12.0), Color("#4a2e22"))
