## The menus over the game (Arlo, Dec 17): the main menu (the game opens on it;
## Esc brings it back in a game, with Resume), the New game screen (map type,
## size and seed with a preview, rival kingdoms, city states and how often
## savages come; src/sim/game_options.gd turns these into the game) and
## Settings (sound, effects, the idle-unit reminder, debug buttons, full screen
## and interface size). Built in code like the HUD. Emits signals; main.gd
## starts games and applies and saves settings.
extends CanvasLayer

const UiStyle = preload("res://src/ui/ui_style.gd")
const GameOptions = preload("res://src/sim/game_options.gd")
const MapThumbnail = preload("res://src/view/map_thumbnail.gd")
const TurnButton = preload("res://src/ui/turn_button.gd")

## Start a game with these choices; `map` is the previewed map for them, or null.
signal start_requested(opts: Dictionary, map: Variant)
signal resume_requested
signal quit_requested
## A setting changed on the Settings screen (key as in SETTING_KEYS).
signal setting_changed(key: String, value: Variant)
## Shown or hidden (main.gd pauses map input while a menu is up).
signal shown_changed(on: bool)

const SETTING_KEYS := ["music_volume", "music_muted", "season_effects", "season_transition", "turn_banner", "idle_prompt", "show_debug", "fullscreen", "ui_scale"]
const UI_SCALES := [0.9, 1.0, 1.15, 1.3]
const PREVIEW_SIZE := Vector2(380, 260)

var data
## True once a game is running, so the main menu offers Resume.
var game_running := false
var screen := ""
var settings: Dictionary = {}
var opts: Dictionary = {}

var _root: Control
var _backdrop: ColorRect
var _theme: Theme
var _screens := {}  # id -> Control
var _resume: Button
var _quit: Button
var _emblem: Control
var _busy_panel: PanelContainer
var _busy_label: Label
# New game screen
var _type_pick: OptionButton
var _size_pick: OptionButton
var _seed_edit: LineEdit
var _rival_pick: OptionButton
var _cs_slider: HSlider
var _cs_value: Label
var _savage_pick: OptionButton
var _savage_text: Label
var _preview: TextureRect
var _preview_note: Label
var _summary: Label
var _preview_map = null  # the map last previewed
var _preview_key := ""  # type/size/seed it was made for
# Settings screen
var _setting_controls := {}  # key -> control


func _init(game_data = null) -> void:
	data = game_data
	layer = 5


func _ready() -> void:
	if data != null and opts.is_empty():
		opts = GameOptions.defaults(data)
	_theme = _make_theme()
	_root = Control.new()
	_root.theme = _theme
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop = ColorRect.new()
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var glow := TextureRect.new()
	glow.texture = _ember_texture()
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	_root.add_child(glow)
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screens["main"] = _build_main()
	_screens["new_game"] = _build_new_game()
	_screens["settings"] = _build_settings()
	for id in _screens:
		var c: Control = _screens[id]
		_root.add_child(c)
		c.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
		c.grow_horizontal = Control.GROW_DIRECTION_BOTH
		c.grow_vertical = Control.GROW_DIRECTION_BOTH
		c.visible = false
	_busy_panel = PanelContainer.new()
	_busy_label = _label("Making the world...", UiStyle.HEAD, UiStyle.GOLD)
	_busy_panel.add_child(_busy_label)
	_root.add_child(_busy_panel)
	_busy_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_busy_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_busy_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_busy_panel.visible = false
	_apply_settings_to_controls()
	_load_opts_to_controls()
	show_screen("main")


# --- Showing ---

func show_screen(id: String) -> void:
	var was := is_open()
	screen = id
	for k in _screens:
		(_screens[k] as Control).visible = k == id
	_root.visible = id != ""
	_backdrop.color = Color(0.02, 0.015, 0.03, 0.86 if game_running else 0.97)
	if _resume != null:
		_resume.visible = game_running
	if id == "new_game" and _preview_map == null:
		_refresh_summary()
	if was != is_open():
		shown_changed.emit(is_open())


func hide_menus() -> void:
	show_screen("")


func is_open() -> bool:
	return screen != ""


func set_game_running(on: bool) -> void:
	game_running = on
	if is_open():
		show_screen(screen)


## Settings as main.gd loaded them (keys of SETTING_KEYS); sends no signals.
func set_settings(values: Dictionary) -> void:
	settings = values.duplicate()
	if is_inside_tree() and not _setting_controls.is_empty():
		_apply_settings_to_controls()


func _unhandled_input(event: InputEvent) -> void:
	if not is_open() or not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.keycode == KEY_ESCAPE:
		if screen == "main":
			if game_running:
				resume_requested.emit()
		else:
			show_screen("main")
		get_viewport().set_input_as_handled()
	elif event.keycode in [KEY_ENTER, KEY_KP_ENTER] and screen == "new_game":
		_on_start()
		get_viewport().set_input_as_handled()
	else:
		get_viewport().set_input_as_handled()  # keys don't reach the map under a menu


# --- Main menu ---

func _build_main() -> Control:
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 10)
	col.custom_minimum_size = Vector2(360, 0)
	var holder := CenterContainer.new()
	holder.custom_minimum_size = Vector2(0, 210)
	var tb := TurnButton.new(200.0, true)
	tb.set_busy(true)
	_emblem = tb
	holder.add_child(tb)
	col.add_child(holder)
	var title := Label.new()
	title.text = "Dark Fantasy Hex"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", UiStyle.display_font())
	title.add_theme_font_size_override("font_size", 60)
	title.add_theme_color_override("font_color", UiStyle.GOLD)
	title.add_theme_color_override("font_outline_color", Color(0.25, 0.05, 0.0, 0.8))
	title.add_theme_constant_override("outline_size", 8)
	col.add_child(title)
	var sub := _label("Found cities, raise armies, outlast the dark", UiStyle.BODY, UiStyle.ASH)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(sub)
	col.add_child(_spacer(14))
	_resume = _menu_button("Resume", func() -> void: resume_requested.emit())
	col.add_child(_resume)
	col.add_child(_menu_button("New game", func() -> void: show_screen("new_game")))
	col.add_child(_menu_button("Settings", func() -> void: show_screen("settings")))
	_quit = _menu_button("Quit", func() -> void: quit_requested.emit())
	_quit.visible = not OS.has_feature("web")
	col.add_child(_quit)
	return col


# --- New game ---

func _build_new_game() -> Control:
	var panel := PanelContainer.new()
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 12)
	panel.add_child(outer)
	outer.add_child(_heading("New game"))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 22)
	outer.add_child(cols)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 10)
	cols.add_child(grid)

	_type_pick = _option(func(i: int) -> void: _set_opt("map_type", _type_pick.get_item_metadata(i)))
	if data != null:
		for id in data.map_type_ids():
			_type_pick.add_item(data.map_type_name(id))
			_type_pick.set_item_metadata(_type_pick.item_count - 1, id)
	_row(grid, "Map", _type_pick)

	_size_pick = _option(func(i: int) -> void: _set_opt("map_size", _size_pick.get_item_metadata(i)))
	if data != null:
		for id in GameOptions.size_ids(data):
			var d := GameOptions.map_dims(data, id)
			_size_pick.add_item("%s  (%d × %d)" % [GameOptions.size_name(data, id), d.x, d.y])
			_size_pick.set_item_metadata(_size_pick.item_count - 1, id)
	_row(grid, "Size", _size_pick)

	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 6)
	_seed_edit = LineEdit.new()
	_seed_edit.placeholder_text = "Random"
	_seed_edit.custom_minimum_size = Vector2(150, 32)
	_seed_edit.text_changed.connect(func(t: String) -> void: _set_opt("seed", int(t) if t.is_valid_int() else 0))
	seed_row.add_child(_seed_edit)
	var reroll := _small_button("New seed", func() -> void:
		_seed_edit.text = str(randi_range(1, 999999999))
		_set_opt("seed", int(_seed_edit.text)))
	seed_row.add_child(reroll)
	_row(grid, "Seed", seed_row)

	_rival_pick = _option(func(i: int) -> void: _set_opt("rivals", _rival_pick.get_item_metadata(i)))
	if data != null:
		var rr := GameOptions.rival_range(data)
		var races: Array = data.rivals.get("races", [])
		for n in range(rr.x, rr.y + 1):
			var names: PackedStringArray = []
			for i in mini(n, races.size()):
				names.append(str(data.race(str(races[i])).get("faction_name", str(races[i]).capitalize())))
			_rival_pick.add_item("None" if n == 0 else "%d  (%s)" % [n, ", ".join(names)])
			_rival_pick.set_item_metadata(_rival_pick.item_count - 1, n)
	_row(grid, "Rival kingdoms", _rival_pick)

	var cs_row := HBoxContainer.new()
	cs_row.add_theme_constant_override("separation", 8)
	_cs_slider = HSlider.new()
	_cs_slider.step = 1
	_cs_slider.custom_minimum_size = Vector2(200, 28)
	_cs_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if data != null:
		var cr := GameOptions.city_state_range(data)
		_cs_slider.min_value = cr.x
		_cs_slider.max_value = cr.y
	_cs_slider.value_changed.connect(func(v: float) -> void:
		_cs_value.text = str(int(v))
		_set_opt("city_states", int(v)))
	cs_row.add_child(_cs_slider)
	_cs_value = _label("6", UiStyle.BODY, UiStyle.BONE)
	_cs_value.custom_minimum_size = Vector2(26, 0)
	cs_row.add_child(_cs_value)
	_row(grid, "City states", cs_row)

	var sv_col := VBoxContainer.new()
	_savage_pick = _option(func(i: int) -> void: _set_opt("savages", _savage_pick.get_item_metadata(i)))
	if data != null:
		for id in GameOptions.savage_ids(data):
			_savage_pick.add_item(GameOptions.savage_name(data, id))
			_savage_pick.set_item_metadata(_savage_pick.item_count - 1, id)
	sv_col.add_child(_savage_pick)
	_savage_text = _label("", UiStyle.SMALL, UiStyle.ASH)
	_savage_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_savage_text.custom_minimum_size = Vector2(280, 0)
	sv_col.add_child(_savage_text)
	_row(grid, "Savages", sv_col)

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 8)
	cols.add_child(right)
	var frame := PanelContainer.new()
	var fs := StyleBoxFlat.new()
	fs.bg_color = Color(0.02, 0.03, 0.06, 1.0)
	fs.border_color = Color(UiStyle.GOLD, 0.3)
	fs.set_border_width_all(1)
	fs.set_content_margin_all(4)
	frame.add_theme_stylebox_override("panel", fs)
	_preview = TextureRect.new()
	_preview.custom_minimum_size = PREVIEW_SIZE
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	frame.add_child(_preview)
	_preview_note = _label("Preview the map to see it before you start.", UiStyle.SMALL, UiStyle.ASH)
	_preview_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_note.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_preview.add_child(_preview_note)
	right.add_child(frame)
	var prev_row := HBoxContainer.new()
	prev_row.add_theme_constant_override("separation", 8)
	prev_row.add_child(_small_button("Preview map", func() -> void: _make_preview()))
	var key := _label("Red dots are savage lairs", UiStyle.SMALL, UiStyle.ASH)
	key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	prev_row.add_child(key)
	right.add_child(prev_row)

	_summary = _label("", UiStyle.SMALL, UiStyle.BONE)
	outer.add_child(_summary)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 10)
	buttons.add_child(_menu_button("Back", func() -> void: show_screen("main"), 140))
	var start := _menu_button("Start game", _on_start, 180)
	start.add_theme_color_override("font_color", UiStyle.GOLD)
	buttons.add_child(start)
	outer.add_child(buttons)
	return panel


func _row(grid: GridContainer, title: String, control: Control) -> void:
	var l := _label(title, UiStyle.BODY, UiStyle.BONE)
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	l.custom_minimum_size = Vector2(0, 32)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(l)
	grid.add_child(control)


func _set_opt(key: String, value) -> void:
	opts[key] = value
	_refresh_summary()


func _load_opts_to_controls() -> void:
	if data == null:
		return
	opts = GameOptions.normalized(data, opts)
	_select_meta(_type_pick, opts["map_type"])
	_select_meta(_size_pick, opts["map_size"])
	_seed_edit.text = "" if int(opts["seed"]) == 0 else str(opts["seed"])
	_select_meta(_rival_pick, opts["rivals"])
	_cs_slider.set_value_no_signal(int(opts["city_states"]))
	_cs_value.text = str(int(opts["city_states"]))
	_select_meta(_savage_pick, opts["savages"])
	_refresh_summary()


func _select_meta(pick: OptionButton, value) -> void:
	for i in pick.item_count:
		if str(pick.get_item_metadata(i)) == str(value):
			pick.select(i)
			return


func _refresh_summary() -> void:
	if data == null or _summary == null:
		return
	var o := GameOptions.normalized(data, opts)
	_summary.text = GameOptions.summary(data, o) + ("" if int(o["seed"]) == 0 else "  ·  seed %d" % int(o["seed"]))
	_savage_text.text = str(GameOptions.savage_def(data, str(o["savages"])).get("text", ""))
	var stale := _preview_map != null and _key_of(o) != _preview_key
	if stale:
		_preview.modulate = Color(1, 1, 1, 0.35)
		_preview_note.text = "Changed since the preview"
		_preview_note.visible = true
	elif _preview_map != null:
		_preview.modulate = Color.WHITE
		_preview_note.visible = false


## The choices that change the map itself (rivals and the rest are placed on it).
func _key_of(o: Dictionary) -> String:
	return "%s/%s/%d/%s" % [o["map_type"], o["map_size"], int(o["seed"]), o["savages"]]


## Generate the map for the current choices (picking a seed if none) and show it.
func _make_preview() -> void:
	if data == null:
		return
	if int(opts.get("seed", 0)) == 0:
		opts["seed"] = randi_range(1, 999999999)
		_seed_edit.text = str(opts["seed"])
	var o := GameOptions.normalized(data, opts)
	await _show_busy("Making the world...")
	var g = GameOptions.apply(data, o)
	_preview_map = GameOptions.generate_map(g, int(o["seed"]))
	_preview_key = _key_of(o)
	var px := 2 if _preview_map.width <= 200 else 1
	var img := MapThumbnail.image(g, _preview_map, "spring", px)
	_preview.texture = ImageTexture.create_from_image(img)
	_busy_panel.visible = false
	_refresh_summary()


func _on_start() -> void:
	if data == null or (_busy_panel != null and _busy_panel.visible):
		return
	var o := GameOptions.normalized(data, opts)
	var map = _preview_map if (_preview_map != null and _key_of(o) == _preview_key) else null
	await _show_busy("Making the world..." if map == null else "Raising the kingdoms...")
	start_requested.emit(o, map)
	_busy_panel.visible = false
	_preview_map = null
	_preview_key = ""
	_preview.texture = null
	_preview.modulate = Color.WHITE
	_preview_note.text = "Preview the map to see it before you start."
	_preview_note.visible = true


## Show the busy line and let it draw before slow work runs.
func _show_busy(text: String) -> void:
	_busy_label.text = text
	_busy_panel.visible = true
	if is_inside_tree():
		await get_tree().process_frame
		await get_tree().process_frame


# --- Settings ---

func _build_settings() -> Control:
	var panel := PanelContainer.new()
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.custom_minimum_size = Vector2(460, 0)
	panel.add_child(col)
	col.add_child(_heading("Settings"))
	col.add_child(_section("Sound"))
	var vol := HSlider.new()
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.05
	vol.custom_minimum_size = Vector2(260, 26)
	vol.value_changed.connect(func(v: float) -> void: _change("music_volume", v))
	col.add_child(_labelled("Music volume", vol))
	_setting_controls["music_volume"] = vol
	_check(col, "music_muted", "Mute music  [M]")
	col.add_child(_section("Effects"))
	_check(col, "season_effects", "Season effects (petals, leaves, snow, sun)")
	_check(col, "season_transition", "Season change blur and title")
	_check(col, "turn_banner", "\"Turn N\" banner at the end of each turn")
	col.add_child(_section("Play"))
	_check(col, "idle_prompt", "End turn first visits units still waiting for orders")
	_check(col, "show_debug", "Show the debug buttons on the tile panel")
	col.add_child(_section("Screen"))
	_check(col, "fullscreen", "Full screen")
	var scale := _option(func(i: int) -> void: _change("ui_scale", UI_SCALES[i]))
	for s in UI_SCALES:
		scale.add_item("%d%%" % roundi(float(s) * 100.0))
	col.add_child(_labelled("Interface size", scale))
	_setting_controls["ui_scale"] = scale
	col.add_child(_spacer(6))
	var back := HBoxContainer.new()
	back.alignment = BoxContainer.ALIGNMENT_END
	back.add_child(_menu_button("Back", func() -> void: show_screen("main"), 140))
	col.add_child(back)
	return panel


func _check(parent: Container, key: String, text: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(func(on: bool) -> void: _change(key, on))
	parent.add_child(c)
	_setting_controls[key] = c
	return c


func _change(key: String, value) -> void:
	settings[key] = value
	setting_changed.emit(key, value)


func _apply_settings_to_controls() -> void:
	for key in _setting_controls:
		if not settings.has(key):
			continue
		var c = _setting_controls[key]
		if c is CheckBox:
			(c as CheckBox).set_pressed_no_signal(bool(settings[key]))
		elif c is HSlider:
			(c as HSlider).set_value_no_signal(float(settings[key]))
		elif c is OptionButton:
			var best := 0
			for i in UI_SCALES.size():
				if absf(float(UI_SCALES[i]) - float(settings[key])) < absf(float(UI_SCALES[best]) - float(settings[key])):
					best = i
			(c as OptionButton).select(best)


# --- Small builders ---

func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", UiStyle.display_font())
	l.add_theme_font_size_override("font_size", 40)
	l.add_theme_color_override("font_color", UiStyle.GOLD)
	return l


func _section(text: String) -> Label:
	var l := _label(text, UiStyle.BODY, UiStyle.GOLD)
	l.add_theme_font_override("font", UiStyle.medium_font())
	return l


func _label(text: String, size_px: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	return l


func _labelled(text: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := _label(text, UiStyle.SMALL, UiStyle.BONE)
	l.custom_minimum_size = Vector2(120, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	row.add_child(control)
	return row


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _menu_button(text: String, on_press: Callable, width := 300) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 46)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", UiStyle.medium_font())
	b.add_theme_font_size_override("font_size", UiStyle.HEAD)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(on_press)
	return b


func _small_button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 32)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", UiStyle.SMALL)
	b.pressed.connect(on_press)
	return b


func _option(on_pick: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size = Vector2(280, 32)
	o.add_theme_font_size_override("font_size", UiStyle.BODY)
	o.item_selected.connect(on_pick)
	return o


## A soft ember glow low in the middle of the screen behind the menus.
func _ember_texture() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(0.45, 0.12, 0.03, 0.35))
	g.set_color(1, Color(0, 0, 0, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.42)
	t.fill_to = Vector2(1.05, 0.42)
	t.width = 256
	t.height = 256
	return t


func _make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = UiStyle.body_font()
	theme.default_font_size = UiStyle.BODY
	theme.set_color("font_color", "Label", UiStyle.BONE)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.06, 0.05, 0.07, 0.96)
	panel.border_color = Color(UiStyle.GOLD, 0.25)
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(8)
	panel.set_content_margin_all(22)
	panel.shadow_color = Color(0, 0, 0, 0.5)
	panel.shadow_size = 14
	theme.set_stylebox("panel", "PanelContainer", panel)
	for state_name in ["normal", "hover", "pressed", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = {"normal": Color("#221d27"), "hover": Color("#3a2f35"), "pressed": Color("#5a3e1c"), "disabled": Color("#17141a")}[state_name]
		sb.border_color = {"normal": Color("#4a3c2a"), "hover": UiStyle.GOLD, "pressed": UiStyle.GOLD, "disabled": Color("#2a2420")}[state_name]
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		sb.set_content_margin_all(6)
		sb.content_margin_left = 12
		sb.content_margin_right = 12
		theme.set_stylebox(state_name, "Button", sb)
		theme.set_stylebox(state_name, "OptionButton", sb)
	theme.set_color("font_color", "Button", UiStyle.BONE)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", UiStyle.GOLD)
	theme.set_color("font_color", "OptionButton", UiStyle.BONE)
	theme.set_color("font_hover_color", "OptionButton", Color.WHITE)
	for state_name in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var e := StyleBoxEmpty.new()
		e.content_margin_left = 2
		e.content_margin_top = 3
		e.content_margin_bottom = 3
		theme.set_stylebox(state_name, "CheckBox", e)
	theme.set_color("font_color", "CheckBox", UiStyle.BONE)
	theme.set_color("font_pressed_color", "CheckBox", UiStyle.BONE)
	theme.set_color("font_hover_pressed_color", "CheckBox", Color.WHITE)
	theme.set_color("font_hover_color", "CheckBox", Color.WHITE)
	theme.set_font_size("font_size", "CheckBox", UiStyle.BODY)
	var edit := StyleBoxFlat.new()
	edit.bg_color = Color("#151218")
	edit.border_color = Color("#4a3c2a")
	edit.set_border_width_all(1)
	edit.set_corner_radius_all(4)
	edit.set_content_margin_all(6)
	theme.set_stylebox("normal", "LineEdit", edit)
	theme.set_stylebox("focus", "LineEdit", edit)
	theme.set_color("font_color", "LineEdit", UiStyle.BONE)
	theme.set_color("font_placeholder_color", "LineEdit", UiStyle.ASH)
	var popup := StyleBoxFlat.new()
	popup.bg_color = Color("#1a161d")
	popup.border_color = Color("#4a3c2a")
	popup.set_border_width_all(1)
	popup.set_content_margin_all(4)
	theme.set_stylebox("panel", "PopupMenu", popup)
	theme.set_color("font_color", "PopupMenu", UiStyle.BONE)
	theme.set_color("font_hover_color", "PopupMenu", UiStyle.GOLD)
	return theme
