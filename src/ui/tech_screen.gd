## The research screen (build step 13, Arlo Dec 19: "3 different lines with
## different choices, military, trade, production"). A dimmed backdrop and a
## panel with one column per line and one row per tier; each tier has its
## choices side by side. Known techs are gold, the one being researched glows
## with its progress, open ones can be picked, locked ones say why in their
## tooltip. R, Esc or Close shuts it.
##
## show_research(info): built by main.gd `_research_info`
##   header   rich text under the title (research a turn, current tech)
##   columns  [{"id", "name", "text", "tiers": [[tech, ...], ...]}]
##            tech = {"id", "name", "text", "state" (known, current, open,
##                    locked), "why", "cost", "turns", "progress" 0..1}
extends Control

const UiStyle = preload("res://src/ui/ui_style.gd")
const Tooltips = preload("res://src/ui/tooltips.gd")

signal closed
signal picked(tech_id: String)

const WIDTH := 1200.0
const CARD_WIDTH := 186.0
const CARD_HEIGHT := 76.0

var _panel: PanelContainer
var _col: VBoxContainer
var info: Dictionary = {}
var tips: Tooltips


func _init() -> void:
	visible = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.01, 0.02, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(WIDTH, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.055, 0.07, 0.98)
	sb.border_color = Color(0.45, 0.38, 0.22)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(14)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = 16
	_panel.add_theme_stylebox_override("panel", sb)
	center.add_child(_panel)
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 8)
	_panel.add_child(_col)


func is_open() -> bool:
	return visible


func show_research(research: Dictionary) -> void:
	info = research.duplicate(true)
	for child in _col.get_children():
		_col.remove_child(child)
		child.queue_free()
	var top := HBoxContainer.new()
	var title := Label.new()
	title.text = "Research"
	title.add_theme_font_override("font", UiStyle.display_font())
	title.add_theme_font_size_override("font_size", UiStyle.TITLE)
	title.add_theme_color_override("font_color", UiStyle.BONE)
	top.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	var close_button := Button.new()
	close_button.text = "Close  [R]"
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.pressed.connect(close)
	top.add_child(close_button)
	_col.add_child(top)
	_col.add_child(_rich(str(info.get("header", "")), UiStyle.BODY, UiStyle.BONE, WIDTH - 30.0))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	for column in info.get("columns", []):
		cols.add_child(_column(column))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(WIDTH - 28.0, minf(560.0, get_viewport_rect().size.y - 170.0))
	scroll.add_child(cols)
	_col.add_child(scroll)
	visible = true


func _column(column: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.custom_minimum_size = Vector2(CARD_WIDTH * 2 + 8, 0)
	var head := Label.new()
	head.text = str(column.get("name", ""))
	head.add_theme_font_override("font", UiStyle.display_font())
	head.add_theme_font_size_override("font_size", UiStyle.HEAD + 4)
	head.add_theme_color_override("font_color", UiStyle.GOLD)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(head)
	box.add_child(_rich("[center]%s[/center]" % str(column.get("text", "")), UiStyle.SMALL, UiStyle.ASH, CARD_WIDTH * 2 + 8))
	var tier := 1
	for row in column.get("tiers", []):
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		for tech in row:
			line.add_child(_card(tech, tier))
		box.add_child(line)
		tier += 1
	return box


func _card(tech: Dictionary, tier: int) -> Control:
	var state := str(tech.get("state", "locked"))
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(CARD_WIDTH, CARD_HEIGHT)
	b.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(4)
	sb.set_border_width_all(2)
	sb.set_content_margin_all(6)
	match state:
		"known":
			sb.bg_color = Color(0.2, 0.16, 0.07)
			sb.border_color = UiStyle.GOLD
		"current":
			sb.bg_color = Color(0.1, 0.14, 0.2)
			sb.border_color = UiStyle.color_of("research")
		"open":
			sb.bg_color = Color(0.11, 0.09, 0.11)
			sb.border_color = Color(0.5, 0.45, 0.4)
		_:
			sb.bg_color = Color(0.06, 0.05, 0.06)
			sb.border_color = Color(0.2, 0.18, 0.18)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	if state == "open":
		hover.border_color = UiStyle.BONE
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_stylebox_override("disabled", sb)
	b.disabled = state != "open" and state != "current"
	var id := str(tech.get("id", ""))
	b.pressed.connect(func() -> void: picked.emit(id))
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.offset_left = 6
	col.offset_top = 4
	col.offset_right = -6
	col.add_theme_constant_override("separation", 0)
	var name_col: Color = UiStyle.GOLD if state == "known" else (UiStyle.BONE if state != "locked" else UiStyle.ASH)
	var status := ""
	match state:
		"known":
			status = "known"
		"current":
			status = "{turns %d}" % int(tech.get("turns", 0)) if int(tech.get("turns", -1)) > 0 else "researching"
		"open":
			status = "{research %d}" % roundi(float(tech.get("cost", 0.0)))
		_:
			status = "tier %d" % tier
	col.add_child(_rich("[b]%s[/b]  [color=#%s]%s[/color]" % [str(tech.get("name", id)), UiStyle.ASH.to_html(false), status],
		UiStyle.SMALL, name_col, CARD_WIDTH - 12.0))
	col.add_child(_rich(str(tech.get("short", tech.get("text", ""))), 12, UiStyle.ASH if state == "locked" else UiStyle.BONE, CARD_WIDTH - 12.0))
	b.add_child(col)
	if state == "current":
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.max_value = 1.0
		bar.value = clampf(float(tech.get("progress", 0.0)), 0.0, 1.0)
		bar.custom_minimum_size = Vector2(0, 4)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		bar.offset_top = -6
		bar.offset_left = 4
		bar.offset_right = -4
		bar.offset_bottom = -2
		var fill := StyleBoxFlat.new()
		fill.bg_color = UiStyle.color_of("research")
		bar.add_theme_stylebox_override("fill", fill)
		b.add_child(bar)
	if tips != null:
		var tip := "[b]%s[/b]   %s\n%s" % [str(tech.get("name", id)), "{research %d}" % roundi(float(tech.get("cost", 0.0))), str(tech.get("text", ""))]
		if str(tech.get("unlocks", "")) != "":
			tip += "\n" + str(tech["unlocks"])
		match state:
			"known":
				tip += "\nKnown."
			"current":
				tip += "\nResearching now."
			"open":
				tip += "\nClick to research it next."
			_:
				tip += "\n" + str(tech.get("why", ""))
		tips.attach(b, tip)
	return b


func _rich(text: String, size: int, color: Color, width: float) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.custom_minimum_size = Vector2(width, 0)
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_font_override("bold_font", UiStyle.medium_font())
	r.add_theme_color_override("default_color", color)
	r.text = UiStyle.rich(text, size)
	return r


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k: int = event.keycode
	if k == KEY_ESCAPE or k == KEY_R:
		close()
		get_viewport().set_input_as_handled()
