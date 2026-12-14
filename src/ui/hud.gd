## PC-first HUD, built in code: a top bar (season, turn, treasury, controls, Options),
## a bottom-left tile-info panel, a bottom-right panel of numbered actions for the
## selected unit, a tabbed city screen on the right for the selected city
## (Production, Military, Citizens, Population, Agriculture, Economics), and a short message line. Buttons take no keyboard
## focus, so keys reach the game (main.gd). Emits signals; owns no game logic.
## Sizes are for the 1280x720 base resolution, which scales up with the window.
extends CanvasLayer

signal end_round_pressed
signal new_map_pressed
signal map_type_pressed
signal ravage_pressed
## Debug (build step 7): spawn an enemy "army", "camp" or "town" near the selected tile.
signal debug_enemy_pressed(kind: String)
## An action button in the actions panel or the city screen; ids are chosen by
## the caller. City-screen choice rows send "<choice id>:<option id>".
signal action_pressed(action_id: String)
signal city_screen_closed
signal next_unit_pressed
signal supply_pressed
## Options panel (music and season effects); main.gd applies and saves them.
signal music_volume_changed(value: float)
signal music_muted_changed(muted: bool)
signal effects_toggled(on: bool)
signal transition_toggled(on: bool)

## Resources on the top bar, in order, with the tooltip for each. Icons are
## baked from free KayKit models (see tools/kaykit_bake.json, icons).
const RESOURCE_ICONS := {
	"gold": "Gold in your treasury",
	"wood": "Wood in your treasury",
	"stone": "Stone in your treasury",
	"food": "Food stored in all your cities",
	"manpower": "Manpower (people ready to train) in all your cities",
}
const FONT_SIZE := 15
const SMALL_FONT := 13
const BUTTON_SIZE := Vector2(0, 30)
const ACTION_WIDTH := 360.0
const CITY_WIDTH := 470.0
## City screen tabs, in order: id -> title.
const CITY_TABS := [["production", "Production"], ["military", "Military"], ["citizens", "Citizens"], ["population", "Population"], ["agriculture", "Agriculture"], ["economics", "Economics"]]

var _top_bar: PanelContainer
var _season_label: Label
var _supply_button: Button
var _resource_labels := {}  # resource -> Label beside its icon on the top bar
var _map_type_button: Button
var _tile_panel: PanelContainer
var _tile_label: Label
var _city_panel: PanelContainer
var _city_title: Label
var _city_tabs: TabContainer
## Tab id -> the VBoxContainer its blocks are built into.
var _city_pages := {}
## Tab id -> ids of its numbered action buttons (enabled or not), for the 1-9 keys.
var _city_action_ids := {}
var _theme: Theme
var _actions_panel: PanelContainer
var _actions_title: Label
var _actions_box: GridContainer
var _message_panel: PanelContainer
var _message_label: Label
var _message_tween: Tween
var _options_panel: PanelContainer
var _music_slider: HSlider
var _mute_box: CheckBox
var _effects_box: CheckBox
var _transition_box: CheckBox


func _ready() -> void:
	var theme := _make_theme()
	_theme = theme

	_top_bar = PanelContainer.new()
	_top_bar.theme = theme
	add_child(_top_bar)
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_top_bar.add_child(row)
	_season_label = Label.new()
	_season_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_season_label.clip_text = true
	_season_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_season_label)
	for key in RESOURCE_ICONS:
		var item := HBoxContainer.new()
		item.add_theme_constant_override("separation", 2)
		item.tooltip_text = RESOURCE_ICONS[key]
		item.mouse_filter = Control.MOUSE_FILTER_PASS
		var icon := TextureRect.new()
		var path := "res://assets/ui/icons/%s.png" % key
		if ResourceLoader.exists(path):
			icon.texture = load(path)
		icon.custom_minimum_size = Vector2(26, 26)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		item.add_child(icon)
		var label := Label.new()
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_color_override("font_color", Color("#e8c15a"))
		label.custom_minimum_size = Vector2(22, 0)
		item.add_child(label)
		row.add_child(item)
		_resource_labels[key] = label
	_map_type_button = _make_button("Continents", map_type_pressed)
	_map_type_button.tooltip_text = "Switch map type and start a new map"
	row.add_child(_map_type_button)
	row.add_child(_make_button("New map", new_map_pressed))
	var next := _make_button("Next unit  [Tab]", next_unit_pressed)
	next.tooltip_text = "Select your next unit that can still act"
	row.add_child(next)
	_supply_button = _make_button("Supply  [L]", supply_pressed)
	_supply_button.toggle_mode = true
	_supply_button.tooltip_text = "Show your supply zone, supply lines and cut-off camps"
	row.add_child(_supply_button)
	var opts := Button.new()
	opts.text = "Options"
	opts.custom_minimum_size = BUTTON_SIZE
	opts.focus_mode = Control.FOCUS_NONE
	opts.tooltip_text = "Music volume and season effects  [M mutes]"
	opts.pressed.connect(func() -> void: _options_panel.visible = not _options_panel.visible)
	row.add_child(opts)
	var end := _make_button("End turn  [Enter]", end_round_pressed)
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
	var debug_row := HBoxContainer.new()
	debug_row.add_theme_constant_override("separation", 6)
	debug_row.add_child(ravage)
	for kind in ["army", "camp", "town"]:
		var b := Button.new()
		b.text = "Enemy %s (debug)" % kind
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 11)
		b.custom_minimum_size = Vector2(0, 22)
		b.tooltip_text = "Puts a raider %s near this tile so you can try battles (raiders never move)" % kind
		b.pressed.connect(func() -> void: debug_enemy_pressed.emit(kind))
		debug_row.add_child(b)
	col.add_child(debug_row)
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
	_actions_box = GridContainer.new()
	_actions_box.columns = 1
	_actions_box.add_theme_constant_override("v_separation", 4)
	acol.add_child(_actions_box)
	_actions_panel.visible = false

	_build_city_screen(theme)
	_build_options(theme)

	_message_panel = PanelContainer.new()
	_message_panel.theme = theme
	_message_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_message_panel)
	_message_label = Label.new()
	_message_label.add_theme_font_size_override("font_size", FONT_SIZE + 1)
	_message_label.add_theme_color_override("font_color", Color("#e8c15a"))
	_message_panel.add_child(_message_label)
	_message_panel.visible = false


## The Options panel under the top bar's right end: music volume, mute, and the
## season effects and season change switches.
func _build_options(theme: Theme) -> void:
	_options_panel = PanelContainer.new()
	_options_panel.theme = theme
	_options_panel.visible = false
	add_child(_options_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_options_panel.add_child(col)
	var head := Label.new()
	head.text = "Music volume"
	head.add_theme_font_size_override("font_size", SMALL_FONT)
	col.add_child(head)
	_music_slider = HSlider.new()
	_music_slider.min_value = 0.0
	_music_slider.max_value = 1.0
	_music_slider.step = 0.05
	_music_slider.custom_minimum_size = Vector2(220, 24)
	_music_slider.focus_mode = Control.FOCUS_NONE
	_music_slider.value_changed.connect(func(v: float) -> void: music_volume_changed.emit(v))
	col.add_child(_music_slider)
	_mute_box = _make_check("Mute music  [M]", func(on: bool) -> void: music_muted_changed.emit(on))
	col.add_child(_mute_box)
	_effects_box = _make_check("Season effects (petals, leaves, snow, sun)", func(on: bool) -> void: effects_toggled.emit(on))
	col.add_child(_effects_box)
	_transition_box = _make_check("Season change blur and title", func(on: bool) -> void: transition_toggled.emit(on))
	col.add_child(_transition_box)
	_options_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_options_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	_options_panel.offset_top = 52


func _make_check(text: String, on_toggle: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.add_theme_font_size_override("font_size", SMALL_FONT)
	c.toggled.connect(on_toggle)
	return c


## Put the saved settings into the Options panel (sends no signals).
func set_options(volume: float, muted: bool, effects: bool, transition: bool) -> void:
	_music_slider.set_value_no_signal(volume)
	_mute_box.set_pressed_no_signal(muted)
	_effects_box.set_pressed_no_signal(effects)
	_transition_box.set_pressed_no_signal(transition)


## Keep the Supply button's pressed look in step with the L key.
func set_supply_shown(on: bool) -> void:
	_supply_button.set_pressed_no_signal(on)


func set_muted(muted: bool) -> void:
	_mute_box.set_pressed_no_signal(muted)


func show_round(text: String) -> void:
	_season_label.text = text


func show_map_type(text: String) -> void:
	_map_type_button.text = text


## Top-bar numbers, one per resource beside its icon (keys of RESOURCE_ICONS).
func show_resources(values: Dictionary) -> void:
	for key in values:
		if _resource_labels.has(key):
			(_resource_labels[key] as Label).text = str(roundi(float(values[key])))


func show_tile(text: String) -> void:
	_tile_label.text = text
	_tile_panel.visible = true
	# Re-anchor so the panel stays pinned bottom-left as its content changes height.
	_tile_panel.reset_size()
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)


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
		_actions_box.add_child(_make_action_button(actions[i], i, ACTION_WIDTH))
	_actions_box.visible = not actions.is_empty()
	_layout_actions()


## One numbered action button (see show_actions for the dictionary's keys).
func _make_action_button(a: Dictionary, index: int, width: float) -> Button:
	var b := Button.new()
	var key := ("%d  " % (index + 1)) if index < 9 else ""
	var detail := str(a.get("detail", ""))
	var why := str(a.get("why", ""))
	var enabled := bool(a.get("enabled", true))
	if not enabled and why != "":
		detail = why  # The reason it can't be done now; the cost moves to the tooltip.
	b.text = key + str(a.get("label", "")) + (("\n      " + detail) if detail != "" else "")
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(width, 0)
	b.add_theme_font_size_override("font_size", FONT_SIZE - 1)
	b.disabled = not enabled
	b.tooltip_text = str(a.get("detail", "")) if b.disabled and why != "" else str(a.get("tooltip", ""))
	var id := str(a.get("id", ""))
	b.pressed.connect(func() -> void: action_pressed.emit(id))
	return b


func hide_actions() -> void:
	for child in _actions_box.get_children():
		_actions_box.remove_child(child)
		child.queue_free()
	_actions_box.visible = false
	_actions_title.visible = false
	_layout_actions()


func _layout_actions() -> void:
	_actions_panel.visible = _actions_box.visible or _actions_title.visible
	_actions_panel.reset_size()
	_actions_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)


# --- City screen ---

func _build_city_screen(theme: Theme) -> void:
	_city_panel = PanelContainer.new()
	_city_panel.theme = theme
	add_child(_city_panel)
	_city_panel.anchor_left = 1.0
	_city_panel.anchor_right = 1.0
	_city_panel.anchor_top = 0.0
	_city_panel.anchor_bottom = 1.0
	_city_panel.offset_left = -CITY_WIDTH - 12.0
	_city_panel.offset_right = -12.0
	_city_panel.offset_top = 58.0
	_city_panel.offset_bottom = -12.0
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_city_panel.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	_city_title = Label.new()
	_city_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_city_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_city_title.custom_minimum_size = Vector2(CITY_WIDTH - 130.0, 0)
	_city_title.add_theme_color_override("font_color", Color("#e8c15a"))
	head.add_child(_city_title)
	var close := Button.new()
	close.text = "Close  [Esc]"
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", SMALL_FONT)
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close.pressed.connect(func() -> void: city_screen_closed.emit())
	head.add_child(close)
	_city_tabs = TabContainer.new()
	_city_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_city_tabs.tab_focus_mode = Control.FOCUS_NONE
	_city_tabs.add_theme_font_size_override("font_size", SMALL_FONT - 1)
	col.add_child(_city_tabs)
	for tab in CITY_TABS:
		var scroll := ScrollContainer.new()
		scroll.name = str(tab[1])
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_city_tabs.add_child(scroll)
		var page := VBoxContainer.new()
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.add_theme_constant_override("separation", 6)
		scroll.add_child(page)
		_city_pages[tab[0]] = page
	var hint := Label.new()
	hint.text = "Q / E switch tabs  ·  1-9 press the numbered buttons"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.6, 0.57, 0.53))
	col.add_child(hint)
	_city_panel.visible = false


## Show the city screen. `pages` maps a tab id (CITY_TABS) to an Array of blocks:
##   {"heading": String}                 a section title
##   {"text": String}                    lines of plain text
##   {"actions": Array}                  numbered buttons, as in show_actions
##   {"choice": id, "title": String, "options": [[id, label], ...], "selected": id}
## The open tab stays open when the screen is refreshed.
func show_city_screen(title: String, pages: Dictionary) -> void:
	_city_title.text = title
	for tab in CITY_TABS:
		var page: VBoxContainer = _city_pages[tab[0]]
		for child in page.get_children():
			page.remove_child(child)
			child.queue_free()
		var ids: Array = []
		for block in pages.get(tab[0], []):
			_add_city_block(page, block, ids)
		_city_action_ids[tab[0]] = ids
	_city_panel.visible = true
	_fit_city_panel.call_deferred()


## Size the city screen to its tallest tab (so switching tabs doesn't jump),
## at most the height below the top bar; longer tabs scroll.
func _fit_city_panel() -> void:
	var tallest := 0.0
	for id in _city_pages:
		tallest = maxf(tallest, (_city_pages[id] as VBoxContainer).get_combined_minimum_size().y)
	var vp := get_viewport().get_visible_rect().size
	var top := _city_panel.offset_top
	# Header, tab bar, hint line and margins around the tab content.
	var chrome := _city_panel.get_combined_minimum_size().y
	var height := minf(chrome + tallest + 20.0, vp.y - top - 12.0)
	_city_panel.anchor_bottom = 0.0
	_city_panel.offset_bottom = top + height


func _add_city_block(page: VBoxContainer, block: Dictionary, ids: Array) -> void:
	var inner := CITY_WIDTH - 40.0
	if block.has("heading"):
		var h := Label.new()
		h.text = str(block["heading"])
		h.add_theme_color_override("font_color", Color("#e8c15a"))
		page.add_child(h)
	elif block.has("text"):
		var t := Label.new()
		t.text = str(block["text"])
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t.custom_minimum_size = Vector2(inner, 0)
		t.add_theme_font_size_override("font_size", SMALL_FONT)
		t.add_theme_color_override("font_color", Color("#d8cfc0"))
		page.add_child(t)
	elif block.has("actions"):
		for a in block["actions"]:
			page.add_child(_make_action_button(a, ids.size(), inner))
			ids.append(str(a.get("id", "")))
	elif block.has("choice"):
		_add_choice_row(page, str(block.get("title", "")), block.get("options", []), str(block["choice"]), str(block.get("selected", "")))


func hide_city_screen() -> void:
	_city_panel.visible = false


func city_screen_open() -> bool:
	return _city_panel.visible


## Id of the numbered button `n` (0-based) on the open city tab, or "".
func city_action_id(n: int) -> String:
	var tab_id: String = CITY_TABS[_city_tabs.current_tab][0]
	var ids: Array = _city_action_ids.get(tab_id, [])
	return str(ids[n]) if n >= 0 and n < ids.size() else ""


## Id of the open city tab ("production", "citizens", ...).
func current_city_tab() -> String:
	return str(CITY_TABS[_city_tabs.current_tab][0])


## Move to the next (step 1) or previous (step -1) city tab.
func cycle_city_tab(step: int) -> void:
	var n := _city_tabs.get_tab_count()
	_city_tabs.current_tab = (_city_tabs.current_tab + step + n) % n


## Open a city tab by id ("production", ...).
func open_city_tab(tab_id: String) -> void:
	for i in CITY_TABS.size():
		if CITY_TABS[i][0] == tab_id:
			_city_tabs.current_tab = i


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
	for panel in [_top_bar, _tile_panel, _actions_panel, _city_panel, _options_panel]:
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


## A labelled row of mutually exclusive toggle buttons; pressing one sends
## action_pressed("<choice_id>:<option id>").
func _add_choice_row(parent: Container, title: String, choices: Array, choice_id: String, selected: String) -> void:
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
	for choice in choices:
		var id: String = choice[0]
		var b := Button.new()
		b.text = choice[1]
		b.toggle_mode = true
		b.button_group = group
		b.set_pressed_no_signal(id == selected)
		b.custom_minimum_size = Vector2(80, 26)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", SMALL_FONT)
		b.pressed.connect(func() -> void: action_pressed.emit(choice_id + ":" + id))
		row.add_child(b)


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
	var tab_sel := StyleBoxFlat.new()
	tab_sel.bg_color = Color("#3d3445")
	tab_sel.border_color = Color("#e8c15a")
	tab_sel.border_width_bottom = 2
	tab_sel.set_content_margin_all(6)
	tab_sel.content_margin_left = 6
	tab_sel.content_margin_right = 6
	theme.set_stylebox("tab_selected", "TabContainer", tab_sel)
	for state_name in ["tab_unselected", "tab_hovered"]:
		var ts := StyleBoxFlat.new()
		ts.bg_color = Color("#2a2530") if state_name == "tab_unselected" else Color("#352e3c")
		ts.set_content_margin_all(6)
		ts.content_margin_left = 6
		ts.content_margin_right = 6
		theme.set_stylebox(state_name, "TabContainer", ts)
	var tab_panel := StyleBoxFlat.new()
	tab_panel.bg_color = Color(0.1, 0.09, 0.11, 0.6)
	tab_panel.set_content_margin_all(8)
	theme.set_stylebox("panel", "TabContainer", tab_panel)
	theme.set_color("font_selected_color", "TabContainer", Color("#e8c15a"))
	theme.set_color("font_unselected_color", "TabContainer", Color("#bdb4a8"))
	var tip := StyleBoxFlat.new()
	tip.bg_color = Color(0.04, 0.035, 0.05, 0.96)
	tip.border_color = Color("#6b4f1d")
	tip.set_border_width_all(1)
	tip.set_content_margin_all(6)
	theme.set_stylebox("panel", "TooltipPanel", tip)
	theme.set_font_size("font_size", "TooltipLabel", SMALL_FONT)
	return theme
