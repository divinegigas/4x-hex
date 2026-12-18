## The battle screen (Arlo, Dec 17: "when a battle happens there should be a
## battle noise ... and it should bring up a battle menu, attackers on the left,
## defenders on the right"). A dimmed backdrop over the map and a panel with
## the result across the top, each side's units with their health before and
## after, and a Continue button. Enter, Space or Esc closes it too.
##
## show_battle(info): info keys (all optional but left and right)
##   banner           "Victory", "Defeat", "Held", ...
##   good             true when the banner is good news for the player
##   title            e.g. "Your army attacked Grimhold"
##   subtitle         a short second line
##   left, right      {"name", "color", "role" ("Attackers"/"Defenders"),
##                     "rows": [{"type", "label", "tier", "before", "after", "max"}],
##                     "lines": [rich text]}
##   lines            rich text lines under both sides (captures, loot, ...)
extends Control

const UiStyle = preload("res://src/ui/ui_style.gd")

signal closed

const WIDTH := 820.0
const SIDE_WIDTH := 360.0

var _panel: PanelContainer
var _col: VBoxContainer
var _shown_at := 0
var info: Dictionary = {}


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
	sb.border_color = Color(0.55, 0.16, 0.13)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(18)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = 16
	_panel.add_theme_stylebox_override("panel", sb)
	center.add_child(_panel)
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 10)
	_panel.add_child(_col)
	visible = false


func is_open() -> bool:
	return visible


func show_battle(battle: Dictionary) -> void:
	info = battle.duplicate(true)
	for child in _col.get_children():
		_col.remove_child(child)
		child.queue_free()
	var good := bool(info.get("good", true))
	var banner := Label.new()
	banner.text = str(info.get("banner", "Battle"))
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_font_override("font", UiStyle.display_font())
	banner.add_theme_font_size_override("font_size", 44)
	banner.add_theme_color_override("font_color", UiStyle.GOOD if good else UiStyle.BAD)
	banner.add_theme_constant_override("outline_size", 8)
	banner.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_col.add_child(banner)
	if str(info.get("title", "")) != "":
		_col.add_child(_rich("[center]%s[/center]" % str(info["title"]), UiStyle.HEAD, UiStyle.BONE, WIDTH - 24.0))
	if str(info.get("subtitle", "")) != "":
		_col.add_child(_rich("[center]%s[/center]" % str(info["subtitle"]), UiStyle.SMALL, UiStyle.ASH, WIDTH - 24.0))
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", 12)
	sides.alignment = BoxContainer.ALIGNMENT_CENTER
	sides.add_child(_side(info.get("left", {}), true))
	var vs := VBoxContainer.new()
	vs.alignment = BoxContainer.ALIGNMENT_CENTER
	var swords := TextureRect.new()
	swords.texture = UiStyle.icon("attack")
	swords.custom_minimum_size = Vector2(44, 44)
	swords.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	swords.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	swords.modulate = UiStyle.BAD
	vs.add_child(swords)
	var vlabel := Label.new()
	vlabel.text = "vs"
	vlabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vlabel.add_theme_font_override("font", UiStyle.display_font())
	vlabel.add_theme_font_size_override("font_size", UiStyle.HEAD)
	vlabel.add_theme_color_override("font_color", UiStyle.ASH)
	vs.add_child(vlabel)
	sides.add_child(vs)
	sides.add_child(_side(info.get("right", {}), false))
	_col.add_child(sides)
	for line in info.get("lines", []):
		if str(line) != "":
			_col.add_child(_rich("[center]%s[/center]" % str(line), UiStyle.BODY, UiStyle.BONE, WIDTH - 24.0))
	var button := Button.new()
	button.text = "Continue"
	button.custom_minimum_size = Vector2(180, 38)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.pressed.connect(close)
	_col.add_child(button)
	visible = true
	_shown_at = Time.get_ticks_msec()
	button.grab_focus.call_deferred()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	# A short guard, so the key that started the fight doesn't close it.
	if Time.get_ticks_msec() - _shown_at < 250:
		return
	var k: int = event.keycode
	if k == KEY_ENTER or k == KEY_KP_ENTER or k == KEY_SPACE or k == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


## One side's column: who they are, then a row per unit.
func _side(side: Dictionary, left: bool) -> Control:
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var tint: Color = side.get("color", UiStyle.BONE)
	sb.bg_color = Color(0, 0, 0, 0.35)
	sb.border_color = Color(tint.r, tint.g, tint.b, 0.8)
	if left:
		sb.border_width_left = 4
	else:
		sb.border_width_right = 4
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(10)
	box.add_theme_stylebox_override("panel", sb)
	box.custom_minimum_size = Vector2(SIDE_WIDTH, 0)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	box.add_child(col)
	var role := Label.new()
	role.text = str(side.get("role", "Attackers" if left else "Defenders")).to_upper()
	role.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if left else HORIZONTAL_ALIGNMENT_RIGHT
	role.add_theme_font_size_override("font_size", UiStyle.SMALL)
	role.add_theme_color_override("font_color", tint)
	col.add_child(role)
	var name := Label.new()
	name.text = str(side.get("name", ""))
	name.horizontal_alignment = role.horizontal_alignment
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name.custom_minimum_size = Vector2(SIDE_WIDTH - 24.0, 0)
	name.add_theme_font_override("font", UiStyle.display_font())
	name.add_theme_font_size_override("font_size", 24)
	name.add_theme_color_override("font_color", UiStyle.BONE)
	col.add_child(name)
	var rows: Array = side.get("rows", [])
	if rows.is_empty():
		col.add_child(_rich("No one stood to fight.", UiStyle.SMALL, UiStyle.ASH, SIDE_WIDTH - 24.0))
	for r in rows:
		col.add_child(_row(r))
	for line in side.get("lines", []):
		if str(line) != "":
			col.add_child(_rich(str(line), UiStyle.SMALL, UiStyle.ASH, SIDE_WIDTH - 24.0))
	return box


## One unit: icon and tier, name, a bar with the health it lost shown as a
## faded band, and the numbers before and after (or Fallen).
func _row(r: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(32, 32)
	var ic := TextureRect.new()
	ic.texture = UiStyle.icon(str(r.get("type", "")))
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dead := float(r.get("after", 0.0)) <= 0.0001
	ic.modulate = Color(0.5, 0.45, 0.42, 0.7) if dead else UiStyle.BONE
	holder.add_child(ic)
	var tier := Label.new()
	tier.text = "%d" % int(r.get("tier", 1))
	tier.add_theme_font_size_override("font_size", UiStyle.SMALL)
	tier.add_theme_color_override("font_color", UiStyle.GOLD)
	tier.add_theme_constant_override("outline_size", 4)
	tier.add_theme_color_override("font_outline_color", Color.BLACK)
	tier.position = Vector2(24, -6)
	holder.add_child(tier)
	row.add_child(holder)
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 3)
	var label := Label.new()
	label.text = str(r.get("label", ""))
	label.add_theme_font_size_override("font_size", UiStyle.SMALL)
	label.add_theme_color_override("font_color", UiStyle.ASH if dead else UiStyle.BONE)
	mid.add_child(label)
	mid.add_child(_health_bar(float(r.get("before", 0.0)), float(r.get("after", 0.0)), maxf(1.0, float(r.get("max", 1.0)))))
	row.add_child(mid)
	var nums := Label.new()
	nums.custom_minimum_size = Vector2(86, 0)
	nums.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	nums.add_theme_font_size_override("font_size", UiStyle.SMALL)
	if dead:
		nums.text = "Fallen"
		nums.add_theme_color_override("font_color", UiStyle.BAD)
	else:
		nums.text = "%d → %d" % [roundi(float(r.get("before", 0.0))), roundi(float(r.get("after", 0.0)))]
		nums.add_theme_color_override("font_color", UiStyle.BONE)
	row.add_child(nums)
	return row


func _health_bar(before: float, after: float, top: float) -> Control:
	var bar := Control.new()
	bar.custom_minimum_size = Vector2(0, 8)
	bar.draw.connect(func() -> void:
		var w := bar.size.x
		bar.draw_rect(Rect2(Vector2.ZERO, Vector2(w, 8)), Color(0, 0, 0, 0.55))
		var b := clampf(before / top, 0.0, 1.0)
		var a := clampf(after / top, 0.0, 1.0)
		bar.draw_rect(Rect2(Vector2.ZERO, Vector2(w * b, 8)), Color(UiStyle.BAD.r, UiStyle.BAD.g, UiStyle.BAD.b, 0.45))
		var fill := UiStyle.GOOD if a > 0.6 else (UiStyle.WARN if a > 0.3 else UiStyle.BAD)
		bar.draw_rect(Rect2(Vector2.ZERO, Vector2(w * a, 8)), fill)
		bar.draw_rect(Rect2(Vector2.ZERO, Vector2(w, 8)), Color(1, 1, 1, 0.12), false, 1.0))
	return bar


func _rich(text: String, size: int, color: Color, width: float) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.custom_minimum_size.x = width
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_font_override("bold_font", UiStyle.medium_font())
	r.add_theme_color_override("default_color", color)
	r.text = UiStyle.rich(text, size)
	return r
