## The turn order bar under the top strip (HUD tweaks Dec 24, Arlo: "We also
## need to add a bar somewhere that shows the turn order"). One banner per
## side in the order they move (GameState.turn_order): you, each rival
## kingdom, the city states, the mercenaries, the savages last. The side
## moving now is lit gold and a little larger, sides that have moved this turn
## are dimmed, and an arrow joins each to the next. Hover a banner for who it
## is and how they stand with you. Owns no game logic: main.gd calls
## show_order and set_active.
extends PanelContainer

const UiStyle = preload("res://src/ui/ui_style.gd")
const UiFrame = preload("res://src/ui/ui_frame.gd")

var tooltips: Node  # tooltips.gd, set by the HUD
var _row: HBoxContainer
var _sides: Array = []  # entries from GameState.turn_order (plus "tip")
var _active := ""
var _chips := {}  # key -> PanelContainer


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	var sb := UiFrame.panel_style(Color(0, 0, 0, 0), 4.0)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	add_theme_stylebox_override("panel", sb)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 2)
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(_row)
	visible = false


## `sides`: GameState.turn_order entries, each may carry "tip" (BBCode).
func show_order(sides: Array) -> void:
	var keys := sides.map(func(s: Dictionary) -> String: return str(s["key"]))
	var same := keys == _sides.map(func(s: Dictionary) -> String: return str(s["key"]))
	_sides = sides
	if not same:
		for child in _row.get_children():
			_row.remove_child(child)
			child.queue_free()
		_chips.clear()
		for i in sides.size():
			if i > 0:
				_row.add_child(_arrow())
			var chip := _chip(sides[i])
			_chips[str(sides[i]["key"])] = chip
			_row.add_child(chip)
	for s in sides:
		var chip: Control = _chips.get(str(s["key"]))
		if chip != null and tooltips != null:
			tooltips.attach(chip, str(s.get("tip", "[b]%s[/b]" % str(s["name"]))))
	visible = not sides.is_empty()
	set_active(_active)


## Light the side whose turn it is (`key` from turn_order; "" for none). Sides
## before it in the order are drawn as done.
func set_active(key: String) -> void:
	_active = key
	var at := -1
	for i in _sides.size():
		if str(_sides[i]["key"]) == key:
			at = i
	for i in _sides.size():
		var chip: PanelContainer = _chips.get(str(_sides[i]["key"]))
		if chip == null:
			continue
		var col := Color.html(str(_sides[i]["color"]))
		var now := i == at
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(col.r * 0.3, col.g * 0.3, col.b * 0.3, 0.95) if now else Color(0, 0, 0, 0.35)
		sb.border_color = UiStyle.GOLD if now else col.darkened(0.2)
		sb.set_border_width_all(2 if now else 1)
		sb.set_corner_radius_all(3)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		chip.add_theme_stylebox_override("panel", sb)
		chip.modulate = Color(1, 1, 1, 0.45) if (at >= 0 and i < at) else Color.WHITE
		var label: Label = chip.get_meta("label")
		label.add_theme_color_override("font_color", UiStyle.GOLD if now else UiStyle.BONE)


func active() -> String:
	return _active


## Side keys in order (for tests).
func keys() -> Array:
	return _sides.map(func(s: Dictionary) -> String: return str(s["key"]))


func _chip(side: Dictionary) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "Side_" + str(side["key"]).replace(":", "_")
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := Color.html(str(side["color"]))
	# A small pennant in the side's colour.
	var flag := Control.new()
	flag.custom_minimum_size = Vector2(10, 16)
	flag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flag.draw.connect(func() -> void:
		flag.draw_colored_polygon(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 16), Vector2(5, 12), Vector2(0, 16)]), col)
		flag.draw_polyline(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 16), Vector2(5, 12), Vector2(0, 16), Vector2(0, 0)]), Color(0, 0, 0, 0.6), 1.0))
	row.add_child(flag)
	var label := Label.new()
	label.text = "You" if str(side["kind"]) == "player" else str(side["name"])
	label.add_theme_font_size_override("font_size", UiStyle.SMALL)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)
	p.set_meta("label", label)
	p.add_child(row)
	return p


func _arrow() -> Control:
	var a := Control.new()
	a.custom_minimum_size = Vector2(12, 16)
	a.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	a.draw.connect(func() -> void:
		a.draw_colored_polygon(PackedVector2Array([Vector2(3, 4), Vector2(9, 8), Vector2(3, 12)]), UiStyle.ASH))
	return a
