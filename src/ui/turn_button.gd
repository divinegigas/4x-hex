## The big next-turn button bottom right (Arlo, Dec 17): a metal skull in a ring
## of chains. At rest its eyes smoulder; when you have units waiting for orders
## they pulse and the label counts them; while the other sides move (the
## computer's turn) the eyes burn with flames and the chains turn. The art is
## baked by tools/bake_turn_button.gd into assets/ui/turn_button/ (skull,
## chains, and where the eye sockets are); the numbers are data/view.json
## "turn_button". Emits pressed(force): force is true with Shift held, which
## ends the turn without visiting idle units. Owns no game logic.
extends Control

const UiStyle = preload("res://src/ui/ui_style.gd")
const ART_DIR := "res://assets/ui/turn_button/"

signal pressed(force: bool)

var cfg: Dictionary = {}
## Called now and then for the number of your units waiting for orders (main.gd).
var idle_source: Callable = Callable()
var busy := false
var idle_count := 0
var hovered := false
## Just the art, for the main menu: no label, no clicks.
var emblem := false

var _size := 150.0
var _art_size := 320.0
var _eyes: Array = []  # [{x, y, r}] in art pixels
var _ring: Control
var _skull: TextureRect
var _glow: Control
var _label: Label
var _angle := 0.0
var _time := 0.0
var _heat := 0.0  # 0 at rest, 1 burning; eased so the eyes flare up and die down
var _poll := 0.0
var _chains_tex: Texture2D
var _glow_tex: Texture2D


func _init(size_px := 0.0, as_emblem := false) -> void:
	cfg = _load_cfg()
	_size = size_px if size_px > 0.0 else float(cfg.get("size", 150.0))
	emblem = as_emblem
	var meta := _load_json(ART_DIR + "turn_button.json")
	_art_size = float(meta.get("size", 320.0))
	_eyes = meta.get("eyes", [])
	mouse_filter = Control.MOUSE_FILTER_IGNORE if emblem else Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	custom_minimum_size = Vector2(_size, _size if emblem else _size + 26.0)
	size = custom_minimum_size

	_chains_tex = _tex("chains.png")
	_ring = Control.new()
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ring.size = Vector2(_size, _size)
	_ring.draw.connect(_draw_ring)
	add_child(_ring)

	_skull = TextureRect.new()
	_skull.texture = _tex("skull.png")
	_skull.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_skull.stretch_mode = TextureRect.STRETCH_SCALE
	_skull.size = Vector2(_size, _size)
	_skull.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_skull)

	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	grad.add_point(0.25, Color(1, 1, 1, 0.75))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 64
	gt.height = 64
	_glow_tex = gt
	_glow = Control.new()
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.size = Vector2(_size, _size)
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_glow.material = add
	_glow.draw.connect(_draw_glow)
	add_child(_glow)

	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_override("font", UiStyle.medium_font())
	_label.add_theme_font_size_override("font_size", UiStyle.BODY)
	_label.add_theme_color_override("font_color", UiStyle.GOLD)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_label.add_theme_constant_override("outline_size", 5)
	_label.position = Vector2(-30.0, _size - 8.0)
	_label.size = Vector2(_size + 60.0, 28.0)
	_label.visible = not emblem
	add_child(_label)
	_update_label()


func _load_cfg() -> Dictionary:
	return _load_json("res://data/view.json").get("turn_button", {})


static func _load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


static func _tex(file: String) -> Texture2D:
	var path := ART_DIR + file
	if ResourceLoader.exists(path):
		return load(path)
	var img := Image.load_from_file(path)  # not imported yet (fresh checkout)
	return ImageTexture.create_from_image(img) if img != null else null


func _scale() -> float:
	return _size / _art_size


func _eye_pos(e: Dictionary) -> Vector2:
	return Vector2(float(e.get("x", 0.0)), float(e.get("y", 0.0))) * _scale()


## The computer's turn: the eyes burn and the chains turn until set back.
func set_busy(on: bool) -> void:
	busy = on
	_update_label()


func set_idle_count(n: int) -> void:
	if n == idle_count:
		return
	idle_count = n
	_update_label()


func label_text() -> String:
	return _label.text


func _update_label() -> void:
	if busy:
		_label.text = "The world stirs..."
	elif idle_count > 0:
		_label.text = "%d unit%s waiting" % [idle_count, "" if idle_count == 1 else "s"]
	else:
		_label.text = "End turn"
	_label.add_theme_color_override("font_color", UiStyle.ASH if busy else UiStyle.GOLD)


## True when `p` (local) is on the skull and chains, not the corners.
func _on_button(p: Vector2) -> bool:
	var c := Vector2(_size, _size) * 0.5
	return p.distance_to(c) <= _size * 0.5 or Rect2(_label.position, _label.size).has_point(p)


func _has_point(point: Vector2) -> bool:
	return _on_button(point)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _on_button(event.position)
		if h != hovered:
			hovered = h
			queue_redraw()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		if _on_button(event.position) and not busy:
			pressed.emit(event.shift_pressed)
		accept_event()
	elif event is InputEventScreenTouch and not event.pressed and not busy:
		pressed.emit(false)
		accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and hovered:
		hovered = false
		queue_redraw()


func _process(delta: float) -> void:
	_time += delta
	_heat = move_toward(_heat, 1.0 if busy else 0.0, delta * (6.0 if busy else 1.2))
	var spin := float(cfg.get("spin", 0.9)) * _heat
	if idle_count > 0 and not busy:
		spin += float(cfg.get("idle_spin", 0.12))
	_angle = fmod(_angle + spin * delta, TAU)
	_poll -= delta
	if _poll <= 0.0 and idle_source.is_valid() and not busy:
		_poll = 0.3
		set_idle_count(int(idle_source.call()))
	# The skull darkens as its eyes catch fire, so the flames show against it.
	var lit := Color(1.12, 1.08, 1.05) if hovered and not busy else Color.WHITE
	_skull.modulate = lit.lerp(Color(0.5, 0.42, 0.42), _heat)
	_ring.queue_redraw()
	_glow.queue_redraw()


func _draw() -> void:
	if emblem:
		return
	# A dark disc behind, so the skull reads over any land.
	var c := Vector2(_size, _size) * 0.5
	draw_circle(c, _size * 0.47, Color(0.03, 0.02, 0.04, 0.55))
	draw_arc(c, _size * 0.47, 0.0, TAU, 64, Color(UiStyle.GOLD, 0.35 if hovered else 0.15), 1.5, true)


func _draw_ring() -> void:
	if _chains_tex == null:
		return
	var c := Vector2(_size, _size) * 0.5
	_ring.draw_set_transform(c, _angle, Vector2.ONE)
	_ring.draw_texture_rect(_chains_tex, Rect2(-c, Vector2(_size, _size)), false)
	_ring.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The eye glow: a soft ember at rest, a pulse while units wait, a flickering
## blaze while the other sides move. Added on top (additive blend).
func _draw_glow() -> void:
	var ember := float(cfg.get("ember", 0.35))
	var rest := ember * (0.8 + 0.2 * sin(_time * 1.7))
	if idle_count > 0:
		rest = ember * (0.75 + 0.55 * (0.5 + 0.5 * sin(_time * 4.0)))
	if hovered:
		rest += 0.2
	var flicker := 0.85 + 0.15 * sin(_time * 23.0) * sin(_time * 7.3)
	var strength := lerpf(rest, 1.4 * flicker, _heat)
	var col: Color = Color(str(cfg.get("eye_color", "#c8401a"))).lerp(Color(str(cfg.get("burn_color", "#ff8a2a"))), _heat)
	for e in _eyes:
		var p := _eye_pos(e)
		var r := float(e.get("r", 9.0)) * _scale()
		var gr := r * float(cfg.get("glow_radius", 4.0)) * (1.0 + 0.6 * _heat)
		_glow.draw_texture_rect(_glow_tex, Rect2(p - Vector2(gr, gr), Vector2(gr, gr) * 2.0), false, Color(col, clampf(strength * 0.6, 0.0, 1.0)))
		var core := r * 1.5
		_glow.draw_texture_rect(_glow_tex, Rect2(p - Vector2(core, core), Vector2(core, core) * 2.0), false, Color(col.lerp(Color("#ffe8a0"), _heat * 0.7), clampf(strength, 0.0, 1.0)))
		if _heat > 0.01:
			_draw_flames(p, r, int(e.get("x", 0.0)))


## Flames licking up out of an eye: soft blobs that rise, sway, shrink and
## fade, yellow at the socket to deep red at the tips (additive).
func _draw_flames(eye: Vector2, r: float, seed_x: int) -> void:
	var n := int(cfg.get("flame_amount", 14))
	var rise := r * 8.0
	for i in n:
		var phase := fmod(_time * 1.6 + float(i) / float(n) + float(seed_x) * 0.137, 1.0)
		var sway := sin(_time * 5.0 + float(i) * 2.3) * r * 0.6 * phase
		var pos := eye + Vector2(sway + (float(i % 3) - 1.0) * r * 0.35, -phase * rise)
		var sz := r * lerpf(2.2, 0.6, phase)
		var c := Color("#fff0a0").lerp(Color("#ff8a2a"), minf(phase * 2.0, 1.0)).lerp(Color("#b01e08"), maxf(phase * 2.0 - 1.0, 0.0))
		c.a = (1.0 - phase) * 0.85 * _heat
		_glow.draw_texture_rect(_glow_tex, Rect2(pos - Vector2(sz, sz), Vector2(sz, sz) * 2.0), false, c)
