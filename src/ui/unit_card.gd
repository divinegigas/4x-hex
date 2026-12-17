## The unit card (UI research change 5), bottom right, in place of the old text
## actions panel. State reads at a glance as colour, bars and icons; the words
## sit in tooltips. Also shows the battle preview (build step 7).
##
## show_card(card, actions). `card` keys (all optional but title):
##   title, subtitle        name and a short second line
##   role                   "combat", "support", "settler", "civilian": header colour
##   icon                   icon id for the header (ui_style.gd icon set)
##   level, level_tip       general level as chevrons, and its tooltip
##   health [cur, max], health_tip
##   moves [left, max], moves_tip     move pips
##   job {"text", "done", "total", "tip"}   work in progress as a bar
##   meter {"label", "value" 0..1, "tip"}   a big bar, e.g. chance to win
##   chips [{"icon", "text", "color", "tip"}]   small stat chips in a row
##   troops [{"type", "tier", "health", "max", "label"}]   an army's units
##   lines [String]         short lines of rich text (icon tokens allowed)
## `actions` as in hud.gd: {id, label, short, icon, detail, enabled, why, tooltip};
## each becomes an icon button with its 1-9 key on a corner badge.
extends PanelContainer

## Room kept free at the right for the skull next-turn button (hud.gd).
var right_gap := 0.0

const UiStyle = preload("res://src/ui/ui_style.gd")

signal action_pressed(action_id: String)

const WIDTH := 392.0
const COLUMNS := 3
const BUTTON_SIZE := Vector2(122, 62)

var tooltips: Node  # tooltips.gd, set by the HUD
var _col: VBoxContainer
var _bar_style: StyleBoxFlat


func _ready() -> void:
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 7)
	add_child(_col)
	visible = false


func show_card(card: Dictionary, actions: Array) -> void:
	for child in _col.get_children():
		_col.remove_child(child)
		child.queue_free()
	var role := str(card.get("role", "civilian"))
	var role_col: Color = UiStyle.ROLE_COLORS.get(role, UiStyle.ASH)
	var box := get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	if box != null:
		box.border_color = role_col
		box.border_width_left = 4
		add_theme_stylebox_override("panel", box)
	_col.add_child(_header(card, role_col))
	if card.has("meter"):
		var m: Dictionary = card["meter"]
		_col.add_child(_meter(str(m.get("label", "")), float(m.get("value", 0.0)), str(m.get("tip", ""))))
	var health: Array = card.get("health", [])
	if health.size() == 2 and float(health[1]) > 0.0:
		_col.add_child(_bar_row("health", float(health[0]), float(health[1]), "%s / %s" % [UiStyle.num(float(health[0])), UiStyle.num(float(health[1]))], str(card.get("health_tip", ""))))
	var job: Dictionary = card.get("job", {})
	if not job.is_empty():
		_col.add_child(_bar_row("turns", float(job.get("done", 0.0)), maxf(0.001, float(job.get("total", 1.0))), str(job.get("text", "")), str(job.get("tip", "")), UiStyle.color_of("production")))
	var moves: Array = card.get("moves", [])
	if moves.size() == 2:
		_col.add_child(_moves_row(float(moves[0]), float(moves[1]), str(card.get("moves_tip", ""))))
	var chips: Array = card.get("chips", [])
	if not chips.is_empty():
		_col.add_child(_chips(chips))
	var troops: Array = card.get("troops", [])
	if not troops.is_empty():
		_col.add_child(_troop_row(troops))
	for line in card.get("lines", []):
		if str(line) == "":
			continue
		_col.add_child(_rich(str(line), UiStyle.SMALL, UiStyle.ASH))
	if not actions.is_empty():
		var grid := GridContainer.new()
		grid.columns = COLUMNS
		grid.add_theme_constant_override("h_separation", 5)
		grid.add_theme_constant_override("v_separation", 5)
		for i in actions.size():
			grid.add_child(_action_button(actions[i], i))
		_col.add_child(grid)
	visible = true
	_relayout.call_deferred()


func hide_card() -> void:
	visible = false


func _relayout() -> void:
	reset_size()
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	offset_left -= right_gap
	offset_right -= right_gap


func _header(card: Dictionary, role_col: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var disc := PanelContainer.new()
	var ds := StyleBoxFlat.new()
	ds.bg_color = Color(role_col.r * 0.35, role_col.g * 0.35, role_col.b * 0.35, 1.0)
	ds.border_color = role_col
	ds.set_border_width_all(2)
	ds.set_corner_radius_all(22)
	ds.set_content_margin_all(5)
	disc.add_theme_stylebox_override("panel", ds)
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var icon := TextureRect.new()
	icon.texture = UiStyle.icon(str(card.get("icon", "")))
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.modulate = UiStyle.BONE
	disc.add_child(icon)
	row.add_child(disc)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := Label.new()
	title.text = str(card.get("title", ""))
	title.add_theme_font_override("font", UiStyle.medium_font())
	title.add_theme_font_size_override("font_size", UiStyle.HEAD)
	title.add_theme_color_override("font_color", UiStyle.BONE)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size.x = WIDTH - 120.0
	names.add_child(title)
	var sub := str(card.get("subtitle", ""))
	if sub != "":
		var s := _rich(sub, UiStyle.SMALL, role_col.lerp(UiStyle.BONE, 0.45))
		names.add_child(s)
	row.add_child(names)
	var level := int(card.get("level", 0))
	if level > 0:
		var chev := HBoxContainer.new()
		chev.add_theme_constant_override("separation", -6)
		chev.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		chev.mouse_filter = Control.MOUSE_FILTER_PASS
		for i in level:
			var c := TextureRect.new()
			c.texture = UiStyle.icon("rank")
			c.custom_minimum_size = Vector2(20, 20)
			c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			c.modulate = UiStyle.color_of("rank")
			c.mouse_filter = Control.MOUSE_FILTER_PASS
			chev.add_child(c)
		_tip(chev, str(card.get("level_tip", "")))
		row.add_child(chev)
	return row


## Icon, a filled bar and its numbers, e.g. health 240 / 300.
func _bar_row(icon_key: String, value: float, top: float, text: String, tip: String, fill: Color = Color(0, 0, 0, 0)) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_icon(icon_key, 20))
	var ratio := clampf(value / top, 0.0, 1.0) if top > 0.0 else 0.0
	var col := fill
	if col.a == 0.0:
		col = UiStyle.GOOD if ratio > 0.6 else (UiStyle.WARN if ratio > 0.3 else UiStyle.BAD)
	var bar := _bar(ratio, col, 12.0)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(bar)
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_color_override("font_color", UiStyle.BONE)
	row.add_child(l)
	_tip(row, tip)
	return row


func _meter(label: String, value: float, tip: String) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	col.mouse_filter = Control.MOUSE_FILTER_PASS
	var head := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_color_override("font_color", UiStyle.BONE)
	head.add_child(l)
	var pct := Label.new()
	pct.text = "%d%%" % roundi(value * 100.0)
	pct.add_theme_font_override("font", UiStyle.medium_font())
	pct.add_theme_font_size_override("font_size", UiStyle.HEAD)
	var colr := UiStyle.GOOD if value >= 0.6 else (UiStyle.WARN if value >= 0.4 else UiStyle.BAD)
	pct.add_theme_color_override("font_color", colr)
	head.add_child(pct)
	col.add_child(head)
	col.add_child(_bar(value, colr, 14.0))
	_tip(col, tip)
	return col


func _bar(ratio: float, fill: Color, height: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = ratio
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, height)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.0, 0.0, 0.0, 0.55)
	bg.border_color = Color(1, 1, 1, 0.12)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(3)
	var fg := StyleBoxFlat.new()
	fg.bg_color = fill
	fg.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	return bar


## One pip per move point: full, part used (half) or spent.
func _moves_row(left: float, top: float, tip: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_icon("moves", 20))
	var pips := Control.new()
	var count := clampi(ceili(top - 0.001), 1, 10)
	pips.custom_minimum_size = Vector2(count * 18.0, 16.0)
	pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pips.mouse_filter = Control.MOUSE_FILTER_PASS
	var col := UiStyle.color_of("moves")
	pips.draw.connect(func() -> void:
		for i in count:
			var c := Vector2(8.0 + i * 18.0, 8.0)
			var fillv := clampf(left - float(i), 0.0, 1.0)
			pips.draw_circle(c, 6.5, Color(0, 0, 0, 0.6))
			if fillv >= 0.999:
				pips.draw_circle(c, 6.0, col)
			elif fillv > 0.0:
				pips.draw_arc(c, 3.0, 0.0, TAU, 16, col, 6.0)
			pips.draw_arc(c, 6.5, 0.0, TAU, 20, col.darkened(0.3), 1.5))
	row.add_child(pips)
	var l := Label.new()
	l.text = "%s / %s" % [UiStyle.num(left), UiStyle.num(top)]
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_color_override("font_color", UiStyle.BONE if left > 0.0 else UiStyle.ASH)
	row.add_child(l)
	_tip(row, tip)
	return row


func _chips(chips: Array) -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 4)
	for chip in chips:
		var p := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		var col: Color = chip.get("color", UiStyle.BONE) if chip.get("color") is Color else UiStyle.color_of(str(chip.get("color", chip.get("icon", ""))))
		sb.bg_color = Color(col.r * 0.18, col.g * 0.18, col.b * 0.18, 0.9)
		sb.border_color = col.darkened(0.2)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		sb.content_margin_left = 6
		sb.content_margin_right = 9
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		p.add_theme_stylebox_override("panel", sb)
		p.mouse_filter = Control.MOUSE_FILTER_PASS
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ic := _icon(str(chip.get("icon", "")), 16)
		ic.modulate = col
		row.add_child(ic)
		var l := Label.new()
		l.text = str(chip.get("text", ""))
		l.add_theme_font_size_override("font_size", UiStyle.SMALL)
		l.add_theme_color_override("font_color", col.lerp(UiStyle.BONE, 0.35))
		row.add_child(l)
		p.add_child(row)
		_tip(p, str(chip.get("tip", "")))
		flow.add_child(p)
	return flow


## An army's units: one small tile each with the type icon, tier and a health strip.
func _troop_row(troops: Array) -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	for t in troops:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 2)
		cell.mouse_filter = Control.MOUSE_FILTER_PASS
		var p := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.0, 0.0, 0.0, 0.45)
		sb.border_color = Color(1, 1, 1, 0.14)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		sb.set_content_margin_all(3)
		p.add_theme_stylebox_override("panel", sb)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var holder := Control.new()
		holder.custom_minimum_size = Vector2(34, 34)
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ic := _icon(str(t.get("type", "")), 34)
		ic.modulate = UiStyle.BONE
		ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		holder.add_child(ic)
		p.add_child(holder)
		var tier := Label.new()
		tier.text = "%d" % int(t.get("tier", 1))
		tier.add_theme_font_size_override("font_size", UiStyle.SMALL)
		tier.add_theme_color_override("font_color", UiStyle.GOLD)
		tier.add_theme_constant_override("outline_size", 4)
		tier.add_theme_color_override("font_outline_color", Color.BLACK)
		tier.position = Vector2(26, -6)
		tier.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(tier)
		cell.add_child(p)
		var ratio := clampf(float(t.get("health", 0.0)) / maxf(1.0, float(t.get("max", 1.0))), 0.0, 1.0)
		cell.add_child(_bar(ratio, UiStyle.GOOD if ratio > 0.6 else (UiStyle.WARN if ratio > 0.3 else UiStyle.BAD), 5.0))
		_tip(cell, "[b]%s[/b]\n{health %s / %s}" % [str(t.get("label", "")), UiStyle.num(float(t.get("health", 0.0))), UiStyle.num(float(t.get("max", 0.0)))]
			+ ("\n" + str(t.get("stats", "")) if str(t.get("stats", "")) != "" else ""))
		flow.add_child(cell)
	return flow


## A square action button: icon, short name, and its number key on a badge.
func _action_button(a: Dictionary, index: int) -> Button:
	var b := Button.new()
	b.custom_minimum_size = BUTTON_SIZE
	b.focus_mode = Control.FOCUS_NONE
	var enabled := bool(a.get("enabled", true))
	b.disabled = not enabled
	var id := str(a.get("id", ""))
	b.pressed.connect(func() -> void: action_pressed.emit(id))
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_top = 6
	box.offset_bottom = -3
	box.offset_left = 3
	box.offset_right = -3
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := _icon(str(a.get("icon", "info")), 28)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.modulate = UiStyle.BONE if enabled else Color(0.5, 0.47, 0.45)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(ic)
	var l := Label.new()
	l.text = str(a.get("short", a.get("label", "")))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.max_lines_visible = 2
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_constant_override("line_spacing", -3)
	l.add_theme_color_override("font_color", UiStyle.BONE if enabled else Color(0.55, 0.52, 0.5))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(l)
	b.add_child(box)
	if index < 9:
		var badge := Label.new()
		badge.text = str(index + 1)
		badge.position = Vector2(5, 1)
		badge.add_theme_font_override("font", UiStyle.medium_font())
		badge.add_theme_font_size_override("font_size", UiStyle.SMALL)
		badge.add_theme_color_override("font_color", UiStyle.GOLD if enabled else UiStyle.ASH)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	_tip(b, action_tip(a, index))
	return b


## Tooltip for an action: its name and key, what it costs, and why it can't be done now.
static func action_tip(a: Dictionary, index: int) -> String:
	var lines: PackedStringArray = []
	var key := ("   [color=#%s][%d][/color]" % [UiStyle.ASH.to_html(false), index + 1]) if index < 9 else ""
	lines.append("[b]%s[/b]%s" % [str(a.get("label", "")), key])
	if str(a.get("detail", "")) != "":
		lines.append(str(a["detail"]))
	if str(a.get("tooltip", "")) != "":
		lines.append(str(a["tooltip"]))
	if not bool(a.get("enabled", true)) and str(a.get("why", "")) != "":
		lines.append("[color=#%s]%s[/color]" % [UiStyle.WARN.to_html(false), str(a["why"])])
	return "\n".join(lines)


func _icon(key: String, size: float) -> TextureRect:
	var t := TextureRect.new()
	t.texture = UiStyle.icon(key)
	t.custom_minimum_size = Vector2(size, size)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.modulate = UiStyle.color_of(key)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t


func _rich(text: String, size: int, color: Color) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.custom_minimum_size.x = WIDTH - 20.0
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_font_override("bold_font", UiStyle.medium_font())
	r.add_theme_color_override("default_color", color)
	r.text = UiStyle.rich(text, size)
	return r


func _tip(control: Control, text: String) -> void:
	if tooltips != null and text != "":
		tooltips.attach(control, text)
