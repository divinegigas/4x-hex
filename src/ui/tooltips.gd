## Breakdown tooltips with nested glossary tooltips (UI research change 4),
## in place of Godot's built-in tooltips.
##
## `attach(control, tip)` gives a control a tooltip: `tip` is BBCode (with icon
## tokens, see ui_style.gd) or a Callable returning it, so numbers are worked
## out when the tooltip opens. Hovering a [url=term:id] link inside a tooltip
## opens that glossary entry beside it, and so on (up to MAX_LEVELS). Tooltips
## stay open while the mouse is over them, so links can be reached; Esc or a
## right click closes the top one. A tap on a link opens it too (touch).
extends Control

const UiStyle = preload("res://src/ui/ui_style.gd")

const OPEN_DELAY := 0.35
const NESTED_DELAY := 0.25
const CLOSE_DELAY := 0.25
const MAX_WIDTH := 340.0
const MIN_WIDTH := 120.0
const MAX_LEVELS := 4

## Open tooltips, lowest first: {"panel": PanelContainer, "label": RichTextLabel, "key": String}.
var _levels: Array = []
var _theme_box: StyleBoxFlat
## What is waiting to open: {"control": Control} or {"term": String, "level": int}.
var _pending: Dictionary = {}
var _pending_left := 0.0
var _close_left := -1.0
## The control whose tooltip is level 0 (or is about to be).
var _source: Control = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_theme_box = StyleBoxFlat.new()
	_theme_box.bg_color = Color(0.05, 0.04, 0.06, 0.97)
	_theme_box.border_color = Color("#8a6a2e")
	_theme_box.set_border_width_all(1)
	_theme_box.set_corner_radius_all(4)
	_theme_box.set_content_margin_all(8)
	_theme_box.content_margin_left = 10
	_theme_box.content_margin_right = 10


## Give `control` a tooltip. `tip` is a String or a Callable returning one;
## an empty tip shows nothing. Calling it again replaces the tip.
func attach(control: Control, tip: Variant) -> void:
	control.set_meta("tip", tip)
	control.tooltip_text = ""
	if control.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		control.mouse_filter = Control.MOUSE_FILTER_PASS
	if not control.has_meta("tip_wired"):
		control.set_meta("tip_wired", true)
		control.mouse_entered.connect(_on_enter.bind(control))
		control.mouse_exited.connect(_on_exit.bind(control))
		control.tree_exiting.connect(func() -> void:
			if _source == control:
				close_all())


func is_open() -> bool:
	return not _levels.is_empty()


## True when `pos` (screen) is over an open tooltip.
func covers(pos: Vector2) -> bool:
	for lv in _levels:
		if (lv["panel"] as Control).get_global_rect().has_point(pos):
			return true
	return false


func close_all() -> void:
	_close_from(0)
	_pending.clear()
	_source = null


## Close the top tooltip (Esc / right click). Returns false when none is open.
func close_top() -> bool:
	if _levels.is_empty():
		return false
	_close_from(_levels.size() - 1)
	if _levels.is_empty():
		_source = null
	return true


func _input(event: InputEvent) -> void:
	if _levels.is_empty():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close_top()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		close_top()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# A click anywhere but on a tooltip closes them; a click on one keeps it.
		if not covers(event.position):
			close_all()


func _process(delta: float) -> void:
	if not _pending.is_empty():
		_pending_left -= delta
		if _pending_left <= 0.0:
			var p := _pending
			_pending = {}
			if p.has("control"):
				var c: Control = p["control"]
				if is_instance_valid(c) and c.is_visible_in_tree() and c.get_global_rect().has_point(get_global_mouse_position()):
					_open_for_control(c)
			elif p.has("term"):
				_open_term(str(p["term"]), int(p["level"]), p["at"])
	if _close_left >= 0.0:
		_close_left -= delta
		if _close_left < 0.0:
			_close_unhovered()


func _on_enter(control: Control) -> void:
	_close_left = -1.0
	if _source == control and not _levels.is_empty():
		return
	_pending = {"control": control}
	# Moving along a row of controls with a tooltip already open switches at once.
	_pending_left = 0.05 if not _levels.is_empty() else OPEN_DELAY


func _on_exit(control: Control) -> void:
	if _pending.get("control") == control:
		_pending.clear()
	_close_left = CLOSE_DELAY


func _open_for_control(control: Control) -> void:
	var tip: Variant = control.get_meta("tip", "")
	var text: String = str(tip.call()) if tip is Callable else str(tip)
	close_all()
	if text.strip_edges() == "":
		return
	_source = control
	var lv := _make_level(text, 0)
	var r := control.get_global_rect()
	_place(lv["panel"], r)


func _open_term(id: String, level: int, at: Vector2) -> void:
	var text := UiStyle.term_tip(id)
	if text == "" or level >= MAX_LEVELS:
		return
	_close_from(level)
	var lv := _make_level(text, level)
	lv["key"] = id
	_place(lv["panel"], Rect2(at - Vector2(4, 4), Vector2(8, 8)), true)


func _make_level(text: String, level: int) -> Dictionary:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _theme_box)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.add_theme_font_override("normal_font", UiStyle.body_font())
	label.add_theme_font_override("bold_font", UiStyle.medium_font())
	label.add_theme_font_size_override("normal_font_size", UiStyle.SMALL)
	label.add_theme_font_size_override("bold_font_size", UiStyle.SMALL)
	label.add_theme_color_override("default_color", UiStyle.BONE)
	label.add_theme_constant_override("line_separation", 3)
	label.meta_underlined = true
	var rich := UiStyle.rich(text, UiStyle.SMALL)
	# Glossary words show in a soft gold so they read as something to hover.
	rich = rich.replace("[url=", "[color=#%s][url=" % UiStyle.GOLD.to_html(false)).replace("[/url]", "[/url][/color]")
	label.text = rich
	label.custom_minimum_size.x = _width_for(UiStyle.plain(text))
	label.meta_hover_started.connect(func(meta: Variant) -> void: _on_link_hover(str(meta), level))
	label.meta_hover_ended.connect(func(_meta: Variant) -> void:
		if _pending.has("term"):
			_pending.clear())
	label.meta_clicked.connect(func(meta: Variant) -> void:
		var m := str(meta)
		if m.begins_with("term:"):
			_open_term(m.substr(5), level + 1, get_global_mouse_position()))
	panel.add_child(label)
	add_child(panel)
	panel.mouse_entered.connect(func() -> void: _close_left = -1.0)
	panel.mouse_exited.connect(func() -> void: _close_left = CLOSE_DELAY)
	var lv := {"panel": panel, "label": label, "key": ""}
	_levels.append(lv)
	return lv


func _on_link_hover(meta: String, level: int) -> void:
	if not meta.begins_with("term:"):
		return
	var id := meta.substr(5)
	if _levels.size() > level + 1 and str(_levels[level + 1]["key"]) == id:
		return
	_pending = {"term": id, "level": level + 1, "at": get_global_mouse_position()}
	_pending_left = NESTED_DELAY


## Width that fits the text on one line, up to MAX_WIDTH (then it wraps).
func _width_for(plain: String) -> float:
	var font := UiStyle.body_font()
	var widest := 0.0
	for line in plain.split("\n"):
		widest = maxf(widest, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, UiStyle.SMALL).x)
	return clampf(widest + 26.0, MIN_WIDTH, MAX_WIDTH)


## Put `panel` below `anchor` (or above it, or beside it for nested ones),
## kept inside the screen.
func _place(panel: PanelContainer, anchor: Rect2, beside: bool = false) -> void:
	panel.reset_size()
	var size := panel.get_combined_minimum_size()
	var vp := get_viewport_rect().size
	var pos := Vector2()
	if beside:
		pos = Vector2(anchor.end.x + 10.0, anchor.position.y - 10.0)
		if pos.x + size.x > vp.x - 4.0:
			pos.x = anchor.position.x - size.x - 10.0
	else:
		pos = Vector2(anchor.position.x, anchor.end.y + 6.0)
		if pos.y + size.y > vp.y - 4.0:
			pos.y = anchor.position.y - size.y - 6.0
	pos.x = clampf(pos.x, 4.0, maxf(4.0, vp.x - size.x - 4.0))
	pos.y = clampf(pos.y, 4.0, maxf(4.0, vp.y - size.y - 4.0))
	panel.position = pos
	panel.size = size


func _close_from(level: int) -> void:
	while _levels.size() > level:
		var lv: Dictionary = _levels.pop_back()
		(lv["panel"] as Node).queue_free()


## After the mouse leaves: keep the tooltips the mouse is over (and those
## under them), and the first one while its control is still hovered.
func _close_unhovered() -> void:
	var mouse := get_global_mouse_position()
	var keep := 0
	for i in _levels.size():
		if (_levels[i]["panel"] as Control).get_global_rect().has_point(mouse):
			keep = i + 1
	if keep == 0 and _source != null and is_instance_valid(_source) and _source.get_global_rect().has_point(mouse):
		keep = 1
	_close_from(keep)
	if _levels.is_empty():
		_source = null
