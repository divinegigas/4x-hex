## The command card, bottom right beside the flask and the skull (UI upgrade,
## Arlo Dec 23: "For our building units they should have organized build menus
## like sc or aoe that you can hover over for details"). A fixed grid of square
## buttons, like StarCraft 2's; builders get tabs over it (Orders, Economy,
## Districts, Military), like Age of Empires 2's build menus. Hover a button
## for its cost, build time, what it does and why it can't be done yet.
##
## show_actions(actions, memory_key). Each action is the HUD's usual
## {id, label, short, icon, detail, tooltip, enabled, why}, plus an optional
## "group" (GROUPS); actions without one are Orders. Tabs appear only when the
## actions fall into more than one group. The 1-9 keys press the open tab's
## buttons in order (action_id); Q / E switch tabs (cycle_tab). The open tab
## is remembered per `memory_key` (the unit type), so an engineer reopens on
## the menu you used last.
extends PanelContainer

const UiStyle = preload("res://src/ui/ui_style.gd")
const UiFrame = preload("res://src/ui/ui_frame.gd")

signal action_pressed(action_id: String)

## Group id -> [tab title, tab icon], in tab order.
const GROUPS := [["orders", "Orders", "march"], ["economy", "Economy", "farm"],
	["districts", "Districts", "market"], ["military", "Military", "camp"]]
const COLUMNS := 4
## The grid shows only the rows its buttons need (HUD tweaks Dec 24, Arlo:
## "the menus should be stacked to only show the relivent information"); the
## last row's empty cells stay as dark sockets.
const MIN_ROWS := 1
const BUTTON_SIZE := Vector2(96, 58)

var tooltips: Node  # tooltips.gd, set by the HUD
## The HUD's column relayout (hud.gd), called when the card changes size.
var relayout: Callable
var _col: VBoxContainer
var _tab_row: HBoxContainer
var _grid: GridContainer
var _hint: Label
var _actions: Array = []
## Group id -> its actions, in order; only groups that have any.
var _by_group: Dictionary = {}
var _tabs: Array = []  # group ids shown as tabs, in GROUPS order
var _open := "orders"
var _memory_key := ""
var _remembered := {}  # memory key -> last open group


func _ready() -> void:
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_theme_stylebox_override("panel", UiFrame.panel_style(Color(0, 0, 0, 0), 8.0))
	UiFrame.add_corners(self)
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 6)
	add_child(_col)
	_tab_row = HBoxContainer.new()
	_tab_row.add_theme_constant_override("separation", 4)
	_col.add_child(_tab_row)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	_col.add_child(_grid)
	_hint = Label.new()
	_hint.add_theme_font_size_override("font_size", UiStyle.SMALL)
	_hint.add_theme_color_override("font_color", UiStyle.ASH)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_hint)
	visible = false


## The group an action belongs to: its own "group", else Orders.
static func group_of(a: Dictionary) -> String:
	var g := str(a.get("group", "orders"))
	for entry in GROUPS:
		if entry[0] == g:
			return g
	return "orders"


## Sort `actions` into groups (GROUPS order, each keeping the actions' order).
static func split(actions: Array) -> Dictionary:
	var out := {}
	for a in actions:
		var g := group_of(a)
		if not out.has(g):
			out[g] = []
		(out[g] as Array).append(a)
	return out


func show_actions(actions: Array, memory_key: String = "") -> void:
	_actions = actions
	_memory_key = memory_key
	_by_group = split(actions)
	_tabs = []
	for entry in GROUPS:
		if _by_group.has(entry[0]):
			_tabs.append(str(entry[0]))
	if actions.is_empty():
		hide_card()
		return
	var want := str(_remembered.get(memory_key, _open if memory_key == "" else ""))
	if not _tabs.has(want):
		want = str(_tabs[0])
	_open = want
	_rebuild()
	visible = true


func hide_card() -> void:
	visible = false
	if relayout.is_valid():
		relayout.call_deferred()


## Ids of the open tab's buttons, in order.
func open_ids() -> Array:
	var ids: Array = []
	for a in _by_group.get(_open, []):
		ids.append(str(a.get("id", "")))
	return ids


## Id of the open tab's button `n` (0-based, the key n+1), or "".
func action_id(n: int) -> String:
	var ids := open_ids()
	return str(ids[n]) if n >= 0 and n < ids.size() else ""


func open_tab() -> String:
	return _open


func tab_ids() -> Array:
	return _tabs.duplicate()


func has_tabs() -> bool:
	return _tabs.size() > 1


func open_group(group_id: String) -> void:
	if not _tabs.has(group_id) or group_id == _open:
		return
	_open = group_id
	if _memory_key != "":
		_remembered[_memory_key] = group_id
	_rebuild()
	if tooltips != null:
		tooltips.close_all()


## Next (1) or previous (-1) tab; false when there are no tabs.
func cycle_tab(step: int) -> bool:
	if not has_tabs():
		return false
	var i := _tabs.find(_open)
	open_group(str(_tabs[(i + step + _tabs.size()) % _tabs.size()]))
	return true


func _rebuild() -> void:
	for child in _tab_row.get_children():
		_tab_row.remove_child(child)
		child.queue_free()
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_tab_row.visible = has_tabs()
	if has_tabs():
		for entry in GROUPS:
			if _tabs.has(entry[0]):
				_tab_row.add_child(_tab_button(str(entry[0]), str(entry[1]), str(entry[2])))
	var shown: Array = _by_group.get(_open, [])
	for i in shown.size():
		_grid.add_child(_action_button(shown[i], i))
	var slots := maxi(COLUMNS * MIN_ROWS, ceili(shown.size() / float(COLUMNS)) * COLUMNS)
	for i in range(shown.size(), slots):
		_grid.add_child(_empty_slot())
	_hint.visible = false  # the keys are in each tab's and button's tooltip
	_relayout.call_deferred()


func _relayout() -> void:
	reset_size()
	if relayout.is_valid():
		relayout.call()


## A tab: its icon, its name and how many of its buttons can be pressed now.
func _tab_button(group_id: String, title: String, icon_id: String) -> Button:
	var b := Button.new()
	b.name = "Tab_" + group_id
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.set_pressed_no_signal(group_id == _open)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 30)
	b.icon = UiStyle.icon(icon_id)
	b.expand_icon = false
	b.add_theme_constant_override("icon_max_width", 16)
	b.add_theme_font_size_override("font_size", UiStyle.SMALL)
	var can_do := 0
	for a in _by_group.get(group_id, []):
		if bool(a.get("enabled", true)):
			can_do += 1
	b.text = title
	b.pressed.connect(func() -> void: open_group(group_id))
	if tooltips != null:
		var names: PackedStringArray = []
		for a in _by_group.get(group_id, []):
			names.append(str(a.get("short", a.get("label", ""))))
		tooltips.attach(b, "[b]%s[/b]   [color=#%s][Q / E][/color]\n%d of %d can be done now: %s" % [
			title, UiStyle.ASH.to_html(false), can_do, (_by_group.get(group_id, []) as Array).size(), ", ".join(names)])
	return b


func _empty_slot() -> Control:
	var p := Panel.new()
	p.custom_minimum_size = BUTTON_SIZE
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiFrame.SLOT
	sb.border_color = Color(1, 1, 1, 0.04)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	p.add_theme_stylebox_override("panel", sb)
	return p


## A square button: icon, short name, its number key on a badge and, for
## anything with a cost, a thin cost line along its foot.
func _action_button(a: Dictionary, index: int) -> Button:
	var b := Button.new()
	b.custom_minimum_size = BUTTON_SIZE
	b.focus_mode = Control.FOCUS_NONE
	var enabled := bool(a.get("enabled", true))
	b.disabled = not enabled
	var id := str(a.get("id", ""))
	b.name = "Action_" + id.replace(":", "_")
	b.pressed.connect(func() -> void: action_pressed.emit(id))
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_top = 4
	box.offset_bottom = -3
	box.offset_left = 2
	box.offset_right = -2
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := TextureRect.new()
	ic.texture = UiStyle.icon(str(a.get("icon", "info")))
	ic.custom_minimum_size = Vector2(26, 26)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.modulate = UiStyle.BONE if enabled else Color(0.45, 0.42, 0.4)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(ic)
	var l := Label.new()
	l.text = str(a.get("short", a.get("label", "")))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.max_lines_visible = 2
	l.add_theme_font_size_override("font_size", UiStyle.SMALL)
	l.add_theme_constant_override("line_spacing", -4)
	l.add_theme_color_override("font_color", UiStyle.BONE if enabled else Color(0.52, 0.49, 0.47))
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
	if not enabled:
		# A small red lock mark in the corner: hover says why.
		var lock := Control.new()
		lock.custom_minimum_size = Vector2(10, 10)
		lock.position = Vector2(BUTTON_SIZE.x - 15, 5)
		lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lock.draw.connect(func() -> void:
			lock.draw_circle(Vector2(5, 5), 4.5, UiStyle.BAD.darkened(0.2))
			lock.draw_line(Vector2(2.5, 5), Vector2(7.5, 5), Color(0, 0, 0, 0.8), 1.5))
		b.add_child(lock)
	if tooltips != null:
		tooltips.attach(b, action_tip(a, index))
	return b


## Tooltip for an action: its name and key, what it costs, what it does, and
## why it can't be done now.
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


## True while shown (for tests).
func shown() -> bool:
	return visible
