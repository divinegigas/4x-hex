## The unit panel, bottom left (UI upgrade, Arlo Dec 23: "The bottom left
## should be a section saved for units info", in the spirit of Age of Empires 2
## and StarCraft 2). A framed portrait of the unit beside its stats; state
## reads at a glance as colour, bars and icons, and the words sit in tooltips.
## Also shows foreign units and the battle preview. Its buttons live on the
## command card (command_card.gd), bottom right beside the skull.
##
## show_card(card). `card` keys (all optional but title):
##   title, subtitle        name and a short second line
##   role                   "combat", "support", "settler", "civilian": frame colour
##   icon                   icon id, the portrait when there is no `portrait`
##   portrait               Texture2D, the unit's own figure from the map art
##   level, level_tip       general level as chevrons on the portrait, and its tooltip
##   health [cur, max], health_tip
##   moves [left, max], moves_tip     move pips
##   morale [value, max], morale_tip  morale bar (100 = steady, marked)
##   rank [value, max], rank_tip      rank pips (1-12, veterancy)
##   job {"text", "done", "total", "tip"}   work in progress as a bar
##   meter {"label", "value" 0..1, "tip"}   a big bar, e.g. chance to win
##   chips [{"icon", "text", "color", "tip"}]   small stat chips in a row
##   troops [{"type", "tier", "rank", "health", "max", "label"}]   an army's units
##   lines [String]         short lines of rich text (icon tokens allowed): what is true now
##   hints [String]         how-to lines, behind the (i) icon by the name (HUD tweaks Dec 24)
extends PanelContainer

const UiStyle = preload("res://src/ui/ui_style.gd")
const UiFrame = preload("res://src/ui/ui_frame.gd")

const WIDTH := 412.0
const PORTRAIT := Vector2(92, 92)
const STEADY_MORALE := 100.0

var tooltips: Node  # tooltips.gd, set by the HUD
## The HUD's column relayout (hud.gd), called when the panel changes size.
var relayout: Callable
var _col: VBoxContainer
## The card on show (for tests and the smoke run).
var card: Dictionary = {}


func _ready() -> void:
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	custom_minimum_size = Vector2(WIDTH, 0)
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 6)
	add_child(_col)
	add_theme_stylebox_override("panel", UiFrame.panel_style())
	UiFrame.add_corners(self)
	visible = false


func show_card(c: Dictionary, _actions: Array = []) -> void:
	card = c
	for child in _col.get_children():
		_col.remove_child(child)
		child.queue_free()
	var role := str(card.get("role", "civilian"))
	var role_col: Color = UiStyle.ROLE_COLORS.get(role, UiStyle.ASH)
	add_theme_stylebox_override("panel", UiFrame.panel_style(role_col))
	_col.add_child(_header(card, role_col))
	if card.has("meter"):
		var m: Dictionary = card["meter"]
		_col.add_child(_meter(str(m.get("label", "")), float(m.get("value", 0.0)), str(m.get("tip", ""))))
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
	visible = true
	_relayout.call_deferred()


## The stat rows beside the portrait: health, work, moves, morale and rank.
func _stats(card_in: Dictionary) -> Array:
	var rows: Array = []
	var health: Array = card_in.get("health", [])
	if health.size() == 2 and float(health[1]) > 0.0:
		rows.append(_bar_row("health", float(health[0]), float(health[1]), "%s / %s" % [UiStyle.num(float(health[0])), UiStyle.num(float(health[1]))], str(card_in.get("health_tip", ""))))
	var job: Dictionary = card_in.get("job", {})
	if not job.is_empty():
		rows.append(_bar_row("turns", float(job.get("done", 0.0)), maxf(0.001, float(job.get("total", 1.0))), str(job.get("text", "")), str(job.get("tip", "")), UiStyle.color_of("production")))
	var moves: Array = card_in.get("moves", [])
	if moves.size() == 2:
		rows.append(_moves_row(float(moves[0]), float(moves[1]), str(card_in.get("moves_tip", ""))))
	var morale: Array = card_in.get("morale", [])
	if morale.size() == 2 and float(morale[1]) > 0.0:
		rows.append(_morale_row(float(morale[0]), float(morale[1]), str(card_in.get("morale_tip", ""))))
	var rank: Array = card_in.get("rank", [])
	if rank.size() == 2 and int(rank[1]) > 0:
		rows.append(_rank_row(int(rank[0]), int(rank[1]), str(card_in.get("rank_tip", ""))))
	return rows


func hide_card() -> void:
	visible = false
	if relayout.is_valid():
		relayout.call_deferred()


func _relayout() -> void:
	reset_size()
	if relayout.is_valid():
		relayout.call()


## The portrait in its role-coloured frame (the general's level as chevrons
## along its foot), and beside it the name, the second line and the stat rows.
func _header(card_in: Dictionary, role_col: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_child(_portrait(card_in, role_col))
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 3)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := Label.new()
	title.text = str(card_in.get("title", ""))
	title.add_theme_font_override("font", UiStyle.medium_font())
	title.add_theme_font_size_override("font_size", UiStyle.HEAD)
	title.add_theme_color_override("font_color", UiStyle.BONE)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size.x = WIDTH - PORTRAIT.x - 64.0
	names.add_child(title)
	var sub := str(card_in.get("subtitle", ""))
	if sub != "":
		names.add_child(_rich(sub, UiStyle.SMALL, role_col.lerp(UiStyle.BONE, 0.45), WIDTH - PORTRAIT.x - 40.0))
	for r in _stats(card_in):
		names.add_child(r)
	row.add_child(names)
	var hints: Array = card_in.get("hints", [])
	if not hints.is_empty():
		var info := _icon("info", 20)
		info.name = "Hints"
		info.modulate = UiStyle.ASH
		info.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		info.mouse_filter = Control.MOUSE_FILTER_PASS
		_tip(info, "[b]How to[/b]\n" + "\n".join(PackedStringArray(hints.map(func(h) -> String: return str(h)))))
		row.add_child(info)
	return row


func _portrait(card_in: Dictionary, role_col: Color) -> Control:
	var frame := PanelContainer.new()
	frame.name = "Portrait"
	var fs := StyleBoxFlat.new()
	fs.bg_color = Color(role_col.r * 0.22, role_col.g * 0.22, role_col.b * 0.22, 1.0)
	fs.border_color = role_col.lerp(UiStyle.GOLD, 0.35)
	fs.set_border_width_all(2)
	fs.set_corner_radius_all(4)
	fs.set_content_margin_all(3)
	fs.shadow_color = Color(0, 0, 0, 0.5)
	fs.shadow_size = 3
	frame.add_theme_stylebox_override("panel", fs)
	frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	frame.mouse_filter = Control.MOUSE_FILTER_PASS
	var holder := Control.new()
	holder.custom_minimum_size = PORTRAIT
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A soft light behind the figure, like a lit alcove.
	var glow := role_col.lerp(UiStyle.BONE, 0.3)
	holder.draw.connect(func() -> void:
		var mid := PORTRAIT * Vector2(0.5, 0.58)
		for i in 6:
			var r := PORTRAIT.x * (0.5 - i * 0.07)
			holder.draw_circle(mid, r, Color(glow.r, glow.g, glow.b, 0.05)))
	var pic := TextureRect.new()
	var tex = card_in.get("portrait")
	var has_figure: bool = tex is Texture2D
	pic.texture = tex if has_figure else UiStyle.icon(str(card_in.get("icon", "")))
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not has_figure:
		pic.offset_left = 16
		pic.offset_top = 16
		pic.offset_right = -16
		pic.offset_bottom = -16
		pic.modulate = UiStyle.BONE
	holder.add_child(pic)
	var level := int(card_in.get("level", 0))
	if level > 0:
		var chev := HBoxContainer.new()
		chev.add_theme_constant_override("separation", -7)
		chev.alignment = BoxContainer.ALIGNMENT_CENTER
		chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chev.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		chev.offset_top = -22
		chev.offset_bottom = -1
		for i in mini(level, 8):
			var c := TextureRect.new()
			c.texture = UiStyle.icon("rank")
			c.custom_minimum_size = Vector2(19, 19)
			c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			c.modulate = UiStyle.color_of("rank")
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			chev.add_child(c)
		var shade := ColorRect.new()
		shade.color = Color(0, 0, 0, 0.55)
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		shade.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		shade.offset_top = -23
		holder.add_child(shade)
		holder.add_child(chev)
	frame.add_child(holder)
	_tip(frame, str(card_in.get("level_tip", "")))
	return frame


## Morale as a bar over 0..max with a notch at steady (100): purple above it,
## amber then red below.
func _morale_row(value: float, top: float, tip: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_icon("morale", 20))
	var ratio := clampf(value / top, 0.0, 1.0)
	var col := UiStyle.color_of("morale") if value >= STEADY_MORALE * 0.8 else (UiStyle.WARN if value >= STEADY_MORALE * 0.5 else UiStyle.BAD)
	var bar := _bar(ratio, col, 10.0)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var steady := clampf(STEADY_MORALE / top, 0.0, 1.0)
	bar.draw.connect(func() -> void:
		var x := bar.size.x * steady
		bar.draw_line(Vector2(x, -2), Vector2(x, bar.size.y + 2), UiStyle.BONE, 2.0))
	row.add_child(bar)
	var l := Label.new()
	l.text = UiStyle.num(roundf(value))
	l.custom_minimum_size.x = 34
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_color_override("font_color", UiStyle.BONE)
	row.add_child(l)
	_tip(row, tip)
	return row


## Rank 1..max as small diamonds, filled up to `value`.
func _rank_row(value: int, top: int, tip: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_icon("rank", 20))
	var pips := Control.new()
	var count := clampi(top, 1, 12)
	var step := 13.0
	pips.custom_minimum_size = Vector2(count * step, 14.0)
	pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pips.mouse_filter = Control.MOUSE_FILTER_PASS
	var col := UiStyle.color_of("rank")
	pips.draw.connect(func() -> void:
		for i in count:
			var c := Vector2(6.0 + i * step, 7.0)
			var pts := PackedVector2Array([c + Vector2(0, -5.5), c + Vector2(5, 0), c + Vector2(0, 5.5), c + Vector2(-5, 0)])
			pips.draw_colored_polygon(pts, col if i < value else Color(0, 0, 0, 0.55))
			pts.append(pts[0])
			pips.draw_polyline(pts, col.darkened(0.35), 1.2))
	row.add_child(pips)
	var l := Label.new()
	l.text = "%d" % value
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_color_override("font_color", UiStyle.BONE)
	row.add_child(l)
	_tip(row, tip)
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


func _rich(text: String, size: int, color: Color, width: float = WIDTH - 24.0) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.custom_minimum_size.x = width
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
