## PC-first HUD, built in code: a top bar (season, round, treasury, controls),
## a bottom-left tile-info panel, a bottom-right panel of numbered actions for the
## selected city or unit, and a short message line. Buttons take no keyboard
## focus, so keys reach the game (main.gd). Emits signals; owns no game logic.
## Sizes are for the 1280x720 base resolution, which scales up with the window.
extends CanvasLayer

signal end_round_pressed
signal new_map_pressed
signal map_type_pressed
signal ravage_pressed
signal pace_selected(pace_id: String)
signal rations_selected(rations_id: String)
## An action button in the actions panel; ids are chosen by the caller.
signal action_pressed(action_id: String)
signal next_unit_pressed

const FONT_SIZE := 15
const SMALL_FONT := 13
const BUTTON_SIZE := Vector2(0, 30)
const ACTION_WIDTH := 360.0

var _top_bar: PanelContainer
var _season_label: Label
var _treasury_label: Label
var _map_type_button: Button
var _tile_panel: PanelContainer
var _tile_label: Label
var _city_controls: VBoxContainer
var _pace_buttons := {}
var _rations_buttons := {}
var _actions_panel: PanelContainer
var _actions_title: Label
var _actions_box: GridContainer
var _message_panel: PanelContainer
var _message_label: Label
var _message_tween: Tween


func _ready() -> void:
	var theme := _make_theme()

	_top_bar = PanelContainer.new()
	_top_bar.theme = theme
	add_child(_top_bar)
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_top_bar.add_child(row)
	_season_label = Label.new()
	_season_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_season_label.clip_text = true
	_season_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_season_label)
	_treasury_label = Label.new()
	_treasury_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_treasury_label.add_theme_color_override("font_color", Color("#e8c15a"))
	row.add_child(_treasury_label)
	_map_type_button = _make_button("Continents", map_type_pressed)
	_map_type_button.tooltip_text = "Switch map type and start a new map"
	row.add_child(_map_type_button)
	row.add_child(_make_button("New map", new_map_pressed))
	var next := _make_button("Next unit  [Tab]", next_unit_pressed)
	next.tooltip_text = "Select your next unit that can still act"
	row.add_child(next)
	var end := _make_button("End round  [Enter]", end_round_pressed)
	end.add_theme_color_override("font_color", Color("#e8c15a"))
	row.add_child(end)

	_tile_panel = PanelContainer.new()
	_tile_panel.theme = theme
	_tile_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_tile_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_tile_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_tile_panel.add_child(col)
	_tile_label = Label.new()
	_tile_label.custom_minimum_size = Vector2(330, 0)
	_tile_label.add_theme_font_size_override("font_size", SMALL_FONT)
	col.add_child(_tile_label)
	var ravage := _make_button("Ravage (debug)", ravage_pressed)
	ravage.add_theme_font_size_override("font_size", 11)
	ravage.custom_minimum_size = Vector2(0, 22)
	ravage.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_child(ravage)
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	_tile_panel.visible = false

	_actions_panel = PanelContainer.new()
	_actions_panel.theme = theme
	_actions_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_actions_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_actions_panel)
	var acol := VBoxContainer.new()
	acol.add_theme_constant_override("separation", 8)
	_actions_panel.add_child(acol)
	_actions_title = Label.new()
	_actions_title.custom_minimum_size = Vector2(ACTION_WIDTH, 0)
	_actions_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_actions_title.add_theme_font_size_override("font_size", SMALL_FONT)
	_actions_title.add_theme_color_override("font_color", Color("#d8cfc0"))
	acol.add_child(_actions_title)
	_city_controls = VBoxContainer.new()
	_city_controls.add_theme_constant_override("separation", 6)
	acol.add_child(_city_controls)
	_pace_buttons = _add_choice_row(_city_controls, "Pace",
		[["low", "Low"], ["normal", "Normal"], ["high", "High"]], pace_selected)
	_rations_buttons = _add_choice_row(_city_controls, "Rations",
		[["half", "Half"], ["normal", "Normal"], ["extra", "Extra"]], rations_selected)
	_city_controls.visible = false
	_actions_box = GridContainer.new()
	_actions_box.columns = 1
	_actions_box.add_theme_constant_override("v_separation", 4)
	acol.add_child(_actions_box)
	_actions_panel.visible = false

	_message_panel = PanelContainer.new()
	_message_panel.theme = theme
	_message_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_message_panel)
	_message_label = Label.new()
	_message_label.add_theme_font_size_override("font_size", FONT_SIZE + 1)
	_message_label.add_theme_color_override("font_color", Color("#e8c15a"))
	_message_panel.add_child(_message_label)
	_message_panel.visible = false


func show_round(text: String) -> void:
	_season_label.text = text


func show_map_type(text: String) -> void:
	_map_type_button.text = text


func show_treasury(text: String) -> void:
	_treasury_label.text = text


func show_tile(text: String) -> void:
	_tile_label.text = text
	_tile_panel.visible = true
	# Re-anchor so the panel stays pinned bottom-left as its content changes height.
	_tile_panel.reset_size()
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)


## Show the pace/rations controls with the city's current settings pressed.
func show_city_controls(pace_id: String, rations_id: String) -> void:
	_city_controls.visible = true
	for id in _pace_buttons:
		_pace_buttons[id].set_pressed_no_signal(id == pace_id)
	for id in _rations_buttons:
		_rations_buttons[id].set_pressed_no_signal(id == rations_id)
	_layout_actions()


func hide_city_controls() -> void:
	_city_controls.visible = false
	_layout_actions()


func hide_tile() -> void:
	_tile_panel.visible = false


## Show the actions panel. `actions` is an Array of {id, label, detail, enabled, why}.
## Buttons are numbered 1-9 for the keyboard; `detail` (cost, rounds) sits on a
## second line and `why` explains a greyed-out button in its tooltip.
## `note` is a short line above the buttons.
func show_actions(note: String, actions: Array) -> void:
	for child in _actions_box.get_children():
		_actions_box.remove_child(child)
		child.queue_free()
	_actions_title.text = note
	_actions_title.visible = note != ""
	for i in actions.size():
		var a: Dictionary = actions[i]
		var b := Button.new()
		var key := ("%d  " % (i + 1)) if i < 9 else ""
		var detail := str(a.get("detail", ""))
		var why := str(a.get("why", ""))
		var enabled := bool(a.get("enabled", true))
		if not enabled and why != "":
			detail = why  # The reason it can't be done now; the cost moves to the tooltip.
		b.text = key + str(a.get("label", "")) + (("\n      " + detail) if detail != "" else "")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(ACTION_WIDTH, 0)
		b.add_theme_font_size_override("font_size", FONT_SIZE - 1)
		b.disabled = not enabled
		b.tooltip_text = str(a.get("detail", "")) if b.disabled and why != "" else str(a.get("tooltip", ""))
		var id := str(a.get("id", ""))
		b.pressed.connect(func() -> void: action_pressed.emit(id))
		_actions_box.add_child(b)
	_actions_box.visible = not actions.is_empty()
	_layout_actions()


func hide_actions() -> void:
	for child in _actions_box.get_children():
		_actions_box.remove_child(child)
		child.queue_free()
	_actions_box.visible = false
	_actions_title.visible = false
	_layout_actions()


func _layout_actions() -> void:
	_actions_panel.visible = _actions_box.visible or _actions_title.visible or _city_controls.visible
	_actions_panel.reset_size()
	_actions_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)


## A short message under the top bar that fades after a few seconds.
func show_message(text: String) -> void:
	_message_label.text = text
	_message_panel.visible = true
	_message_panel.modulate.a = 1.0
	_message_panel.reset_size()
	var vp := get_viewport().get_visible_rect().size
	var top := _top_bar.size.y + 12.0
	_message_panel.position = Vector2((vp.x - _message_panel.size.x) * 0.5, top)
	if _message_tween != null:
		_message_tween.kill()
	_message_tween = create_tween()
	_message_tween.tween_interval(3.0)
	_message_tween.tween_property(_message_panel, "modulate:a", 0.0, 0.6)
	_message_tween.tween_callback(func() -> void: _message_panel.visible = false)


## True when `screen_pos` is over a visible HUD panel, so the map ignores it.
func covers(screen_pos: Vector2) -> bool:
	for panel in [_top_bar, _tile_panel, _actions_panel]:
		if panel.visible and panel.get_global_rect().has_point(screen_pos):
			return true
	return false


func _make_button(text: String, sig: Signal) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = BUTTON_SIZE
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func() -> void: sig.emit())
	return b


## A labelled row of mutually exclusive toggle buttons. Returns id -> Button.
func _add_choice_row(parent: Container, title: String, choices: Array, sig: Signal) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(70, 0)
	label.add_theme_font_size_override("font_size", SMALL_FONT)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	var group := ButtonGroup.new()
	var buttons := {}
	for choice in choices:
		var id: String = choice[0]
		var b := Button.new()
		b.text = choice[1]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(80, 26)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", SMALL_FONT)
		b.pressed.connect(func() -> void: sig.emit(id))
		row.add_child(b)
		buttons[id] = b
	return buttons


func _make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = FONT_SIZE
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.07, 0.06, 0.08, 0.88)
	panel.set_corner_radius_all(6)
	panel.set_content_margin_all(8)
	theme.set_stylebox("panel", "PanelContainer", panel)
	var pressed := StyleBoxFlat.new()
	pressed.bg_color = Color("#6b4f1d")
	pressed.border_color = Color("#e8c15a")
	pressed.set_border_width_all(2)
	pressed.set_corner_radius_all(4)
	pressed.set_content_margin_all(5)
	theme.set_stylebox("pressed", "Button", pressed)
	for state_name in ["normal", "hover", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = {"normal": Color("#2a2530"), "hover": Color("#3d3445"), "disabled": Color("#1b181e")}[state_name]
		sb.set_corner_radius_all(4)
		sb.set_content_margin_all(5)
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		theme.set_stylebox(state_name, "Button", sb)
	theme.set_color("font_disabled_color", "Button", Color(0.55, 0.52, 0.5))
	var tip := StyleBoxFlat.new()
	tip.bg_color = Color(0.04, 0.035, 0.05, 0.96)
	tip.border_color = Color("#6b4f1d")
	tip.set_border_width_all(1)
	tip.set_content_margin_all(6)
	theme.set_stylebox("panel", "TooltipPanel", tip)
	theme.set_font_size("font_size", "TooltipLabel", SMALL_FONT)
	return theme
