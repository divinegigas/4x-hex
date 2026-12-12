## Camera for PC and touch.
## PC: left-drag or middle-drag pans, the wheel zooms at the pointer, WASD or the
## arrow keys pan, + and - zoom; a left click without movement is `clicked`, a
## right click is `right_clicked`, and pointer movement reports `hovered`.
## Touch (Android, later): one-finger drag pans, two-finger pinch zooms, and a
## short touch without movement is `tapped`. Mouse events that the engine makes
## up from touches are ignored, so a touch is never handled twice.
extends Camera2D

signal tapped(screen_pos: Vector2)
signal clicked(screen_pos: Vector2)
signal right_clicked(screen_pos: Vector2)
signal hovered(screen_pos: Vector2)

@export var min_zoom := 0.12
@export var max_zoom := 2.5
## A touch that moves further than this (in screen pixels) is a drag, not a tap.
@export var tap_slop := 14.0
## Keyboard pan speed in screen pixels per second.
@export var key_pan_speed := 900.0

## Returns true when a screen position is over UI that should eat the touch.
var ui_hit_test: Callable

var _touches := {}  # touch index -> screen position
var _drag_distance := 0.0
var _pinch_start_dist := 0.0
var _pinch_start_zoom := 1.0
var _bounds := Rect2()
var _mouse_down := false
var _mouse_drag := 0.0


func set_bounds(rect: Rect2) -> void:
	_bounds = rect
	_clamp_position()


## Centre on the map and zoom so most of it is visible.
func frame(rect: Rect2) -> void:
	set_bounds(rect)
	position = rect.get_center()
	var vp := get_viewport_rect().size
	var fit := minf(vp.x / maxf(rect.size.x, 1.0), vp.y / maxf(rect.size.y, 1.0))
	var z := clampf(maxf(fit, 0.5), min_zoom, max_zoom)
	zoom = Vector2(z, z)


## Screen (viewport) position -> world position. Computed directly from
## position and zoom so it is correct within the same frame as a zoom change.
func screen_to_world(screen_pos: Vector2) -> Vector2:
	var vp := get_viewport_rect().size
	return position + (screen_pos - vp * 0.5) / zoom


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_on_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_on_drag(event as InputEventScreenDrag)
	elif event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return  # Made up from a touch, which the handlers above already took.
	elif event is InputEventMouseButton:
		_on_mouse_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		_on_mouse_motion(event as InputEventMouseMotion)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
				_zoom_at(get_viewport_rect().size * 0.5, zoom.x * 1.2)
				get_viewport().set_input_as_handled()
			KEY_MINUS, KEY_KP_SUBTRACT:
				_zoom_at(get_viewport_rect().size * 0.5, zoom.x / 1.2)
				get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		dir.y += 1.0
	if dir != Vector2.ZERO:
		position += dir.normalized() * key_pan_speed * delta / zoom
		_clamp_position()


func _on_mouse_button(event: InputEventMouseButton) -> void:
	if event.pressed and _over_ui(event.position):
		return
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			if event.pressed:
				_zoom_at(event.position, zoom.x * 1.1)
		MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed:
				_zoom_at(event.position, zoom.x / 1.1)
		MOUSE_BUTTON_LEFT:
			if event.pressed:
				_mouse_down = true
				_mouse_drag = 0.0
			elif _mouse_down:
				_mouse_down = false
				if _mouse_drag < tap_slop:
					clicked.emit(event.position)
		MOUSE_BUTTON_RIGHT:
			if event.pressed:
				right_clicked.emit(event.position)
		_:
			return
	get_viewport().set_input_as_handled()


func _on_mouse_motion(event: InputEventMouseMotion) -> void:
	var panning := (event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE)) != 0
	if panning and (_mouse_down or (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0):
		_mouse_drag += event.relative.length()
		position -= event.relative / zoom
		_clamp_position()
		get_viewport().set_input_as_handled()
	hovered.emit(event.position)


func _on_touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		if _over_ui(event.position):
			return
		_touches[event.index] = event.position
		if _touches.size() == 1:
			_drag_distance = 0.0
		elif _touches.size() == 2:
			_start_pinch()
		get_viewport().set_input_as_handled()
	elif _touches.has(event.index):
		var was_single := _touches.size() == 1
		_touches.erase(event.index)
		if was_single and _drag_distance < tap_slop:
			tapped.emit(event.position)
		get_viewport().set_input_as_handled()


func _on_drag(event: InputEventScreenDrag) -> void:
	if not _touches.has(event.index):
		return
	_touches[event.index] = event.position
	if _touches.size() == 1:
		_drag_distance += event.relative.length()
		position -= event.relative / zoom
		_clamp_position()
	elif _touches.size() == 2:
		_update_pinch()
	get_viewport().set_input_as_handled()


func _start_pinch() -> void:
	var pts: Array = _touches.values()
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	_pinch_start_dist = a.distance_to(b)
	_pinch_start_zoom = zoom.x
	_drag_distance = INF  # Lifting fingers after a pinch is never a tap.


func _update_pinch() -> void:
	if _pinch_start_dist < 1.0:
		return
	var pts: Array = _touches.values()
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	var target := _pinch_start_zoom * a.distance_to(b) / _pinch_start_dist
	_zoom_at((a + b) * 0.5, target)


## Zoom to `target_zoom`, keeping the world point under `screen_pos` fixed.
func _zoom_at(screen_pos: Vector2, target_zoom: float) -> void:
	var before := screen_to_world(screen_pos)
	var z := clampf(target_zoom, min_zoom, max_zoom)
	zoom = Vector2(z, z)
	position += before - screen_to_world(screen_pos)
	_clamp_position()


func _clamp_position() -> void:
	if _bounds.has_area():
		position = position.clamp(_bounds.position, _bounds.end)


func _over_ui(screen_pos: Vector2) -> bool:
	return ui_hit_test.is_valid() and bool(ui_hit_test.call(screen_pos))
