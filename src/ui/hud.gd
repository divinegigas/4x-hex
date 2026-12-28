## PC-first HUD, built in code. Layout (UI upgrade, Arlo Dec 23: a mix of
## Age of Empires 2, StarCraft 2 and Civ 5): a Civ 5 style top strip (the
## treasury with each resource's change next turn on the left, the date and the
## controls on the right), the turn order bar under it (turn_order_bar.gd), the
## tile-info panel under it on the left, and bottom left the command card
## (command_card.gd: a button grid with build menus in tabs) stacked on the
## unit panel (unit_card.gd: portrait and stats; HUD tweaks Dec 24), the
## flask and the skull next-turn button in the corner (research_flask.gd,
## turn_button.gd), a tabbed city screen on the right for the selected city
## (Production, Military, Citizens, Population, Agriculture, Economics), and a
## short message line. All panels share the console frame (ui_frame.gd).
## Buttons take no keyboard focus, so keys reach the game (main.gd). Emits
## signals; owns no game logic.
##
## Look (UI research changes 1-5): the type scale, colours and icons come from
## ui_style.gd; any text may hold icon tokens like {gold 12}; tooltips are
## tooltips.gd's (they can nest: hover a gold word for its glossary entry).
## Sizes are for the 1280x720 base resolution, which scales up with the window.
extends CanvasLayer

const UiStyle = preload("res://src/ui/ui_style.gd")
const Tooltips = preload("res://src/ui/tooltips.gd")
const UnitCard = preload("res://src/ui/unit_card.gd")
const CommandCard = preload("res://src/ui/command_card.gd")
const UiFrame = preload("res://src/ui/ui_frame.gd")
const TurnOrderBar = preload("res://src/ui/turn_order_bar.gd")
const TurnButton = preload("res://src/ui/turn_button.gd")
const BattleScreen = preload("res://src/ui/battle_screen.gd")
const TechScreen = preload("res://src/ui/tech_screen.gd")
const ResearchFlask = preload("res://src/ui/research_flask.gd")

## The skull button or Enter; `force` (Shift) ends the turn without visiting idle units.
signal end_round_pressed(force: bool)
## The Menu button: main.gd opens the menus (menus.gd).
signal menu_pressed
signal ravage_pressed
## Debug (build step 7): spawn an enemy "army", "camp" or "town" near the selected
## tile; "level" (build step 8) levels up the selected army's general.
signal debug_enemy_pressed(kind: String)
## An action button on the unit card or the city screen; ids are chosen by
## the caller. City-screen choice rows send "<choice id>:<option id>".
signal action_pressed(action_id: String)
signal city_screen_closed
signal battle_closed
## The city screen moved to another tab (id from CITY_TABS).
signal city_tab_changed(tab_id: String)
signal next_unit_pressed
signal supply_pressed
## Build step 13: the Research button (R) and a pick on the research screen.
signal research_pressed
signal tech_picked(tech_id: String)
signal research_closed

## Resources on the top bar, in order. Their tooltips are where next turn's
## change comes from (Forecast lines) plus the glossary entry.
const RESOURCES := ["gold", "wood", "stone", "food", "manpower"]
const RESOURCE_WHERE := {
	"gold": "in your treasury, shared by every city",
	"wood": "in your treasury, shared by every city",
	"stone": "in your treasury, shared by every city",
	"food": "stored in all your cities",
	"manpower": "ready to train in all your cities",
}
const BUTTON_HEIGHT := 30.0
const CITY_WIDTH := 480.0
const TILE_WIDTH := 330.0
## City screen tabs, in order: id -> title.
const CITY_TABS := [["production", "Production"], ["military", "Military"], ["citizens", "Citizens"], ["population", "Population"], ["agriculture", "Agriculture"], ["economics", "Economics"], ["stores", "Stores"]]

var _top_bar: PanelContainer
var _season_label: Label
var _supply_button: Button
var _research: TechScreen
var _resource_values := {}  # resource -> Label with the amount
var _resource_deltas := {}  # resource -> Label with next turn's change
var _amounts := {}  # resource -> float, last shown
var _changes := {}  # resource -> Forecast entry {"total", "lines"}
var _production_value: Label
var _production_total := 0.0
var _production_cities: Array = []
var _tile_panel: PanelContainer
var _tile_label: RichTextLabel
var _city_panel: PanelContainer
var _city_title: Label
var _city_hint: Label
var _city_tabs: TabContainer
## Tab id -> the VBoxContainer its blocks are built into.
var _city_pages := {}
## Tab id -> ids of its numbered action buttons (enabled or not), for the 1-9 keys.
var _city_action_ids := {}
var _theme: Theme
var _card: UnitCard
var _command: CommandCard
## Bottom left (HUD tweaks Dec 24, Arlo: "Like a menu on-top of the unit
## panel"): the command card stacked on the unit panel, growing upward.
var _unit_column: VBoxContainer
var turn_order: TurnOrderBar
var _message_panel: PanelContainer
var _message_label: RichTextLabel
var _message_tween: Tween
var _debug_row: HFlowContainer
var turn_button: TurnButton
## The green bubbling flask left of the skull (research, Arlo Dec 19).
var research_flask: ResearchFlask
var _battle: BattleScreen
var _tips: Tooltips  # the top child, so tooltips draw over everything


func _ready() -> void:
	var theme := _make_theme()
	_theme = theme
	_tips = Tooltips.new()

	# Civ 5 style strip: the treasury on the left, the date and controls on the right.
	_top_bar = PanelContainer.new()
	_top_bar.theme = theme
	_top_bar.add_theme_stylebox_override("panel", UiFrame.bar_style())
	add_child(_top_bar)
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_top_bar.add_child(row)
	for key in RESOURCES:
		row.add_child(_make_resource_item(key))
	row.add_child(_make_production_item())
	_season_label = Label.new()
	_season_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_season_label.clip_text = true
	_season_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_season_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_season_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_season_label.add_theme_color_override("font_color", UiStyle.GOLD.lerp(UiStyle.BONE, 0.4))
	_tips.attach(_season_label, func() -> String: return "[b]%s[/b]\n%s" % [_season_label.text, str(UiStyle.glossary().get("turn", {}).get("text", ""))])
	row.add_child(_season_label)
	row.add_child(_bar_divider())
	var next := _make_button("Next unit  [Tab]", next_unit_pressed)
	_tips.attach(next, "[b]Next unit[/b]   [Tab]\nSelect your next unit that can still act. Shift+Tab picks the next army.")
	row.add_child(next)
	_supply_button = _make_button("Supply  [L]", supply_pressed)
	_supply_button.toggle_mode = true
	_tips.attach(_supply_button, "[b]Supply view[/b]   [L]\nShow your [url=term:supply]supply[/url] zone, supply lines and cut-off camps.")
	row.add_child(_supply_button)
	var menu := _make_button("Menu  [Esc]", menu_pressed)
	_tips.attach(menu, "[b]Menu[/b]   [Esc]\nNew game, settings, and back to the main menu.   [M] mutes the music.")
	row.add_child(menu)

	# The tile panel sits under the top strip on the left: the bottom left is
	# kept for the unit panel (Arlo Dec 23).
	_tile_panel = PanelContainer.new()
	_tile_panel.theme = theme
	_tile_panel.add_theme_stylebox_override("panel", UiFrame.panel_style(Color(0, 0, 0, 0), 8.0))
	_tile_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_tile_panel.grow_vertical = Control.GROW_DIRECTION_END
	add_child(_tile_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_tile_panel.add_child(col)
	_tile_label = _make_rich(TILE_WIDTH, UiStyle.SMALL, UiStyle.BONE)
	col.add_child(_tile_label)
	var debug_row := HFlowContainer.new()  # wraps, so the tile panel stays narrow beside the unit card
	debug_row.custom_minimum_size = Vector2(TILE_WIDTH, 0)
	debug_row.add_theme_constant_override("v_separation", 4)
	_debug_row = debug_row
	debug_row.add_theme_constant_override("separation", 4)
	var debug_label := Label.new()
	debug_label.text = "Debug:"
	debug_label.add_theme_font_size_override("font_size", UiStyle.SMALL)
	debug_label.add_theme_color_override("font_color", UiStyle.ASH)
	debug_row.add_child(debug_label)
	var ravage := _make_small_button("Ravage")
	ravage.pressed.connect(func() -> void: ravage_pressed.emit())
	_tips.attach(ravage, "[b]Ravage (debug)[/b]\nWrecks this tile's improvements, to try repairs.")
	debug_row.add_child(ravage)
	for kind in ["army", "camp", "town"]:
		var b := _make_small_button("+ %s" % kind.capitalize())
		_tips.attach(b, "[b]Enemy %s (debug)[/b]\nPuts a raider %s near this tile so you can try battles. Raiders never move." % [kind, kind])
		b.pressed.connect(func() -> void: debug_enemy_pressed.emit(kind))
		debug_row.add_child(b)
	var mercs := _make_small_button("+ Mercs")
	_tips.attach(mercs, "[b]Mercenaries (debug)[/b]\nPuts a free mercenary company near this tile so you can try hiring.")
	mercs.pressed.connect(func() -> void: debug_enemy_pressed.emit("mercs"))
	debug_row.add_child(mercs)
	var cs := _make_small_button("+ City state")
	_tips.attach(cs, "[b]City state (debug)[/b]\nFounds a city state a few tiles from this tile, so you can try gifts, trade pacts and its warden.")
	cs.pressed.connect(func() -> void: debug_enemy_pressed.emit("city_state"))
	debug_row.add_child(cs)
	var rival := _make_small_button("+ Rival")
	_tips.attach(rival, "[b]Rival (debug)[/b]\nFounds a rival kingdom a few tiles from this tile with units in its reserve and only 3 turns of peace, so you can watch it go to war.")
	rival.pressed.connect(func() -> void: debug_enemy_pressed.emit("rival"))
	debug_row.add_child(rival)
	var watch := _make_small_button("Watch rivals")
	_tips.attach(watch, "[b]Watch rivals (debug)[/b]\nMoves the view to the next rival army, or rival city when none is out, and selects it.")
	watch.pressed.connect(func() -> void: debug_enemy_pressed.emit("watch_rival"))
	debug_row.add_child(watch)
	var bounty := _make_small_button("+ Bounty")
	_tips.attach(bounty, "[b]Bounty (debug)[/b]\nThe debug raiders put 100 gold on your head, so free companies come hunting you.")
	bounty.pressed.connect(func() -> void: debug_enemy_pressed.emit("bounty"))
	debug_row.add_child(bounty)
	var lvl := _make_small_button("+ Level")
	_tips.attach(lvl, "[b]Level up (debug)[/b]\nRaises the selected army's general one level now, so you can try lieutenants and splitting without waiting.")
	lvl.pressed.connect(func() -> void: debug_enemy_pressed.emit("level"))
	debug_row.add_child(lvl)
	col.add_child(debug_row)
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 10)
	_tile_panel.offset_top = 52.0
	_tile_panel.visible = false

	_unit_column = VBoxContainer.new()
	_unit_column.name = "UnitColumn"
	_unit_column.add_theme_constant_override("separation", 6)
	_unit_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unit_column.grow_horizontal = Control.GROW_DIRECTION_END
	_unit_column.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_unit_column)
	_command = CommandCard.new()
	_command.theme = theme
	_command.tooltips = _tips
	_command.action_pressed.connect(func(id: String) -> void: action_pressed.emit(id))
	_command.relayout = _relayout_unit_column
	_unit_column.add_child(_command)
	_card = UnitCard.new()
	_card.theme = theme
	_card.tooltips = _tips
	_card.relayout = _relayout_unit_column
	_unit_column.add_child(_card)
	turn_order = TurnOrderBar.new()
	turn_order.theme = theme
	turn_order.tooltips = _tips
	add_child(turn_order)
	turn_order.resized.connect(_place_turn_order)

	turn_button = TurnButton.new()
	turn_button.pressed.connect(func(force: bool) -> void: end_round_pressed.emit(force))
	_tips.attach(turn_button, func() -> String: return _end_turn_tip())
	add_child(turn_button)
	turn_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	turn_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	turn_button.grow_vertical = Control.GROW_DIRECTION_BEGIN
	turn_button.offset_right = -8.0
	turn_button.offset_bottom = -6.0
	turn_button.offset_left = turn_button.offset_right - turn_button.custom_minimum_size.x
	turn_button.offset_top = turn_button.offset_bottom - turn_button.custom_minimum_size.y
	research_flask = ResearchFlask.new()
	research_flask.pressed.connect(func() -> void: research_pressed.emit())
	add_child(research_flask)
	research_flask.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	research_flask.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	research_flask.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var skull_mid := turn_button.offset_bottom - turn_button.custom_minimum_size.y + turn_button.custom_minimum_size.x * 0.5
	research_flask.offset_right = turn_button.offset_left - 2.0
	research_flask.offset_left = research_flask.offset_right - research_flask.custom_minimum_size.x
	research_flask.offset_top = skull_mid - research_flask.custom_minimum_size.y * 0.5 + 18.0
	research_flask.offset_bottom = research_flask.offset_top + research_flask.custom_minimum_size.y

	_build_city_screen(theme)

	_message_panel = PanelContainer.new()
	_message_panel.theme = theme
	_message_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_message_panel)
	_message_label = RichTextLabel.new()
	_message_label.bbcode_enabled = true
	_message_label.fit_content = true
	_message_label.scroll_active = false
	_message_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_message_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_message_label.add_theme_font_size_override("normal_font_size", UiStyle.BODY)
	_message_label.add_theme_color_override("default_color", UiStyle.GOLD)
	_message_panel.add_child(_message_label)
	_message_panel.visible = false

	_research = TechScreen.new()
	_research.theme = theme
	_research.tips = _tips
	_research.closed.connect(func() -> void: research_closed.emit())
	_research.picked.connect(func(id: String) -> void: tech_picked.emit(id))
	add_child(_research)
	_battle = BattleScreen.new()
	_battle.theme = theme
	_battle.closed.connect(func() -> void: battle_closed.emit())
	add_child(_battle)

	add_child(_tips)
	if is_inside_tree():  # tests build the HUD outside a running scene
		get_viewport().size_changed.connect(_place_under_top_bar)
		_place_under_top_bar.call_deferred()
		# The HUD stays hidden under the main menu until a game starts; its bar has no height till then.
		visibility_changed.connect(func() -> void:
			if visible:
				_place_under_top_bar.call_deferred())


## One top-bar resource: its icon, the amount in its colour, and next turn's
## change in green or red. The tooltip says where the change comes from.
func _make_resource_item(key: String) -> Control:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 3)
	item.mouse_filter = Control.MOUSE_FILTER_PASS
	var icon := TextureRect.new()
	icon.texture = UiStyle.icon(key)
	icon.custom_minimum_size = Vector2(22, 22)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.modulate = UiStyle.color_of(key)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_child(icon)
	var value := Label.new()
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.add_theme_font_override("font", UiStyle.medium_font())
	value.add_theme_color_override("font_color", UiStyle.color_of(key))
	value.custom_minimum_size = Vector2(26, 0)
	item.add_child(value)
	var delta := Label.new()
	delta.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	delta.add_theme_font_size_override("font_size", UiStyle.SMALL)
	item.add_child(delta)
	_resource_values[key] = value
	_resource_deltas[key] = delta
	_tips.attach(item, func() -> String: return resource_tip(key))
	return item


## Production capacity on the top bar (Arlo, Dec 17): how much all your cities
## put into training and building each turn, with each city's share in the
## tooltip. Set by show_production.
func _make_production_item() -> Control:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 3)
	item.mouse_filter = Control.MOUSE_FILTER_PASS
	var icon := TextureRect.new()
	icon.texture = UiStyle.icon("production")
	icon.custom_minimum_size = Vector2(22, 22)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.modulate = UiStyle.color_of("production")
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_child(icon)
	_production_value = Label.new()
	_production_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_production_value.add_theme_font_override("font", UiStyle.medium_font())
	_production_value.add_theme_color_override("font_color", UiStyle.color_of("production"))
	_production_value.custom_minimum_size = Vector2(0, 0)
	item.add_child(_production_value)
	var per := Label.new()
	per.text = "/turn"
	per.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	per.add_theme_font_size_override("font_size", UiStyle.SMALL)
	per.add_theme_color_override("font_color", UiStyle.ASH)
	item.add_child(per)
	_tips.attach(item, production_tip)
	return item


## Top-bar production: `total` per turn across your cities, `cities` holds
## {name, rate, base, from_population, from_districts, multiplier} per city.
func show_production(total: float, cities: Array) -> void:
	_production_total = total
	_production_cities = cities
	_production_value.text = UiStyle.num(snappedf(total, 0.1))


func production_tip() -> String:
	var g: Dictionary = UiStyle.glossary().get("production", {})
	var lines: PackedStringArray = []
	lines.append("[b]Production capacity[/b]   {production %s} a turn in all your cities" % UiStyle.num(snappedf(_production_total, 0.1)))
	for c in _production_cities:
		var parts: PackedStringArray = ["%s base" % UiStyle.num(snappedf(float(c["base"]), 0.1))]
		if float(c["from_population"]) > 0.0:
			parts.append("%s from people" % UiStyle.num(snappedf(float(c["from_population"]), 0.1)))
		if float(c["from_districts"]) > 0.0:
			parts.append("%s from manufacturing" % UiStyle.num(snappedf(float(c["from_districts"]), 0.1)))
		var mult := float(c["multiplier"])
		var tail := "" if absf(mult - 1.0) < 0.01 else ", x%s for pace and morale" % UiStyle.num(snappedf(mult, 0.01))
		lines.append("  %s: {production %s}   [color=#%s]%s%s[/color]" % [str(c["name"]), UiStyle.num(snappedf(float(c["rate"]), 0.1)), UiStyle.ASH.to_html(false), ", ".join(parts), tail])
	if _production_cities.is_empty():
		lines.append("  [color=#%s]You have no cities.[/color]" % UiStyle.ASH.to_html(false))
	lines.append(str(g.get("text", "")))
	return "\n".join(lines)


## The breakdown tooltip for one top-bar resource.
func resource_tip(key: String) -> String:
	var g: Dictionary = UiStyle.glossary().get(key, {})
	var ash := UiStyle.ASH.to_html(false)
	var lines: PackedStringArray = []
	# Arlo, Dec 17: the total first, then what each city holds, then a Change
	# heading with next turn's change line by line.
	lines.append("[b]%s[/b]" % str(g.get("title", key.capitalize())))
	lines.append("Total  {%s %s}  [color=#%s]%s[/color]" % [key, UiStyle.num(float(_amounts.get(key, 0.0))), ash, RESOURCE_WHERE.get(key, "")])
	var held: Array = _holdings.get(key, [])
	for i in held.size():
		if i >= 8:
			lines.append("  [color=#%s]and %d more cities[/color]" % [ash, held.size() - i])
			break
		lines.append("  %s  {%s %s}" % [str(held[i][0]), key, UiStyle.num(float(held[i][1]))])
	var road := float(_holdings.get(key + ":road", 0.0))
	if road > 0.0:
		lines.append("  On the road  {%s %s}  [color=#%s]in caravans between your cities[/color]" % [key, UiStyle.num(road), ash])
	var ch: Dictionary = _changes.get(key, {})
	if not ch.is_empty():
		lines.append("[b]Change[/b]  %s next turn" % UiStyle.delta_bb(float(ch.get("total", 0.0))))
		var all: Array = ch.get("lines", [])
		for i in all.size():
			if i >= 8:
				lines.append("  [color=#%s]and %d more[/color]" % [ash, all.size() - i])
				break
			var l: Dictionary = all[i]
			lines.append("  %s  %s" % [UiStyle.delta_bb(float(l.get("amount", 0.0))), str(l.get("label", ""))])
			if str(l.get("note", "")) != "":
				lines.append("      [color=#%s]%s[/color]" % [ash, str(l["note"])])
		if all.is_empty():
			lines.append("  [color=#%s]Nothing changes it this turn.[/color]" % ash)
	lines.append(str(g.get("text", "")))
	return "\n".join(lines)


## What each city holds, for the resource tooltips: key -> [[city name,
## amount], ...], and key + ":road" -> the amount in caravans.
var _holdings: Dictionary = {}


func show_holdings(holdings: Dictionary) -> void:
	_holdings = holdings


func _end_turn_tip() -> String:
	var parts: PackedStringArray = []
	for key in RESOURCES:
		var ch: Dictionary = _changes.get(key, {})
		if not ch.is_empty():
			parts.append("{%s} %s" % [key, UiStyle.delta_bb(float(ch.get("total", 0.0)))])
	var text := "[b]End turn[/b]   [Enter]\nEverything moves on one month: cities grow and work, armies march and eat, and battles are fought. While the skull's eyes burn the other sides are moving."
	if turn_button != null and turn_button.idle_count > 0:
		text += "\n%d of your units are waiting for orders: pressing it shows them one by one (or Skip or Hold them). Shift+click ends the turn now." % turn_button.idle_count
	if not parts.is_empty():
		text += "\nNext turn: " + "   ".join(parts)
	return text


## Panels that hang under the top bar follow its height (which follows the font).
func _place_under_top_bar() -> void:
	_place_turn_order()
	var top := _panels_top()
	_city_panel.offset_top = top
	_tile_panel.offset_top = top
	if _city_panel.visible:
		_fit_city_panel()


## Where panels under the top strip start: below the turn order bar when it shows.
func _panels_top() -> float:
	if turn_order != null and turn_order.visible:
		return turn_order.position.y + turn_order.size.y + 6.0
	return _top_bar.size.y + 10.0


## Show or hide the Debug row on the tile panel (Settings > Show the debug buttons).
func set_debug_visible(on: bool) -> void:
	_debug_row.visible = on


func hide_tips() -> void:
	_tips.close_all()


## The computer's turn: the skull's eyes burn (turn_button.gd).
func set_turn_busy(on: bool) -> void:
	turn_button.set_busy(on)


## Keep the Supply button's pressed look in step with the L key.
func set_supply_shown(on: bool) -> void:
	_supply_button.set_pressed_no_signal(on)


func show_round(text: String) -> void:
	_season_label.text = text


## Top-bar numbers, one per resource beside its icon (RESOURCES), and next
## turn's change for each: `changes` is Forecast.turn_changes' result.
func show_resources(values: Dictionary, changes: Dictionary = {}) -> void:
	for key in values:
		if _resource_values.has(key):
			_amounts[key] = float(values[key])
			(_resource_values[key] as Label).text = UiStyle.num(roundf(float(values[key])))
	_changes = changes
	for key in _resource_deltas:
		var d: Label = _resource_deltas[key]
		var ch: Dictionary = changes.get(key, {})
		if ch.is_empty():
			d.text = ""
			continue
		var v := float(ch.get("total", 0.0))
		d.text = UiStyle.signed(v)
		d.add_theme_color_override("font_color", UiStyle.GOOD if v > 0.05 else (UiStyle.BAD if v < -0.05 else UiStyle.ASH))


## The tile panel (top left, under the turn order bar); `text` may hold icon tokens.
func show_tile(text: String) -> void:
	_tile_label.text = UiStyle.rich(text, UiStyle.SMALL)
	_tile_panel.visible = true
	# Re-anchor so the panel stays pinned top-left as its content changes height.
	_relayout_tile.call_deferred()


## The turn order bar: centred under the top strip.
func _place_turn_order() -> void:
	if turn_order == null or _top_bar == null:
		return
	turn_order.reset_size()
	var vp := get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(1280, 720)
	turn_order.position = Vector2(roundf((vp.x - turn_order.size.x) * 0.5), _top_bar.size.y + 6.0)


## The bottom-left column (command card over unit panel) keeps its foot on the
## screen's bottom edge as its panels change height.
func _relayout_unit_column() -> void:
	_unit_column.visible = _card.visible or _command.visible
	_unit_column.reset_size()
	_unit_column.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 10)


## The turn order bar's sides (GameState.turn_order, each may carry "tip").
func show_turn_order(sides: Array) -> void:
	turn_order.show_order(sides)
	_place_under_top_bar.call_deferred()


## Light the side moving now on the turn order bar ("you" on your turn).
func set_turn_active(key: String) -> void:
	turn_order.set_active(key)


func _relayout_tile() -> void:
	_tile_panel.reset_size()
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 10)
	_tile_panel.offset_top = _panels_top()


func hide_tile() -> void:
	_tile_panel.visible = false


## Show the unit panel (see unit_card.gd for `card`'s keys) and its buttons on
## the command card. `actions` is an Array of {id, label, short, icon, detail,
## enabled, why, tooltip, group}; the open menu's buttons get the 1-9 keys in
## order (command_card.gd). `card.menu_key` (e.g. the unit type) remembers which
## build menu was open.
func show_card(card: Dictionary, actions: Array) -> void:
	_card.show_card(card)
	_command.show_actions(actions, str(card.get("menu_key", "")))


## Older form: a card with just a title line and notes.
func show_actions(note: String, actions: Array) -> void:
	var lines := note.split("\n")
	var card := {"title": lines[0] if lines.size() > 0 else "", "lines": Array(lines.slice(1))}
	show_card(card, actions)


func hide_actions() -> void:
	_card.hide_card()
	_command.hide_card()
	_tips.close_all()


## True while the unit panel is up (for tests).
func card_shown() -> bool:
	return _card.visible


## True while the command card is up (for tests).
func command_shown() -> bool:
	return _command.visible


## Id of the command card's button `n` (0-based, the key n+1) on its open menu, or "".
func card_action_id(n: int) -> String:
	return _command.action_id(n) if _command.visible else ""


## Q / E on the command card: the next or previous build menu. False when it has none.
func cycle_command_tab(step: int) -> bool:
	return _command.visible and _command.cycle_tab(step)


## The command card's open menu ("orders", "economy", ...).
func command_tab() -> String:
	return _command.open_tab()


func open_command_tab(group_id: String) -> void:
	_command.open_group(group_id)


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
	_city_panel.offset_top = 60.0
	_city_panel.offset_bottom = -12.0
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_city_panel.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	_city_title = Label.new()
	_city_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_city_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_city_title.custom_minimum_size = Vector2(CITY_WIDTH - 140.0, 0)
	_city_title.add_theme_font_override("font", UiStyle.display_font())
	_city_title.add_theme_font_size_override("font_size", UiStyle.TITLE)
	_city_title.add_theme_color_override("font_color", UiStyle.GOLD)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_child(_city_title)
	_city_hint = Label.new()
	_city_hint.add_theme_font_size_override("font_size", UiStyle.SMALL)
	_city_hint.add_theme_color_override("font_color", UiStyle.ASH)
	_city_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_city_hint.custom_minimum_size = Vector2(CITY_WIDTH - 140.0, 0)
	names.add_child(_city_hint)
	head.add_child(names)
	var close := Button.new()
	close.text = "Close  [Esc]"
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", UiStyle.SMALL)
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close.pressed.connect(func() -> void: city_screen_closed.emit())
	head.add_child(close)
	_city_tabs = TabContainer.new()
	_city_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_city_tabs.tab_focus_mode = Control.FOCUS_NONE
	_city_tabs.tab_changed.connect(func(_i: int) -> void: city_tab_changed.emit(current_city_tab()))
	_city_tabs.add_theme_font_size_override("font_size", UiStyle.SMALL)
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
	hint.add_theme_font_size_override("font_size", UiStyle.SMALL)
	hint.add_theme_color_override("font_color", UiStyle.ASH)
	col.add_child(hint)
	_city_panel.visible = false


## Show the city screen. `pages` maps a tab id (CITY_TABS) to an Array of blocks:
##   {"heading": String}                 a section title
##   {"text": String}                    lines of text (icon tokens allowed)
##   {"actions": Array}                  numbered buttons, as on the unit card
##   {"choice": id, "title": String, "options": [[id, label], ...], "selected": id}
## The open tab stays open when the screen is refreshed. A title like
## "Ashford  ·  click the tile again..." shows the name large and the rest small.
func show_city_screen(title: String, pages: Dictionary) -> void:
	turn_button.visible = false  # the city screen runs to the bottom; Enter still ends the turn
	research_flask.visible = false
	var at := title.find("  ·  ")
	_city_title.text = title if at < 0 else title.substr(0, at)
	_city_hint.text = "" if at < 0 else title.substr(at + 5)
	_city_hint.visible = at >= 0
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
		h.add_theme_font_override("font", UiStyle.medium_font())
		h.add_theme_font_size_override("font_size", UiStyle.HEAD)
		h.add_theme_color_override("font_color", UiStyle.GOLD)
		page.add_child(h)
	elif block.has("text"):
		page.add_child(_make_rich(inner, UiStyle.SMALL, UiStyle.BONE, str(block["text"])))
	elif block.has("actions"):
		for a in block["actions"]:
			page.add_child(_make_action_row(a, ids.size(), inner))
			ids.append(str(a.get("id", "")))
	elif block.has("choice"):
		_add_choice_row(page, str(block.get("title", "")), block.get("options", []), str(block["choice"]), str(block.get("selected", "")))


## A numbered list button for the city screen: key, icon and name on the
## first line, the cost (or why it can't be done) in icons on the second.
func _make_action_row(a: Dictionary, index: int, width: float) -> Button:
	var b := Button.new()
	var enabled := bool(a.get("enabled", true))
	var detail := str(a.get("detail", ""))
	var why := str(a.get("why", ""))
	var second := ""
	if not enabled and why != "":
		second = "[color=#%s]%s[/color]" % [UiStyle.WARN.to_html(false), why]
	elif detail != "":
		second = detail
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = not enabled
	b.custom_minimum_size = Vector2(width, 54.0 if second != "" else 36.0)
	b.clip_contents = true
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 10
	box.offset_right = -8
	box.offset_top = 4
	box.offset_bottom = -4
	box.add_theme_constant_override("separation", 0)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var key := ("[color=#%s]%d[/color]   " % [(UiStyle.GOLD if enabled else UiStyle.ASH).to_html(false), index + 1]) if index < 9 else ""
	var icon_id := str(a.get("icon", ""))
	var icon := (UiStyle.icon_bb(icon_id, UiStyle.BODY, UiStyle.BONE if enabled else UiStyle.ASH) + " ") if icon_id != "" and UiStyle.has_icon(icon_id) else ""
	var first := _make_rich(0.0, UiStyle.BODY, UiStyle.BONE if enabled else UiStyle.ASH, key + icon + str(a.get("label", "")), false)
	first.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(first)
	if second != "":
		var s := _make_rich(0.0, UiStyle.SMALL, UiStyle.ASH, "       " + second, false)
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(s)
	b.add_child(box)
	_tips.attach(b, UnitCard.action_tip(a, index))
	var id := str(a.get("id", ""))
	b.pressed.connect(func() -> void: action_pressed.emit(id))
	return b


func hide_city_screen() -> void:
	turn_button.visible = true
	research_flask.visible = true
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


## A short message under the top bar that fades after a few seconds; `text`
## may hold icon tokens.
var _research_tip := "[b]Research[/b]   [R]\nPick what your scholars work on: military, trade and production lines."


## The research flask's blade ("Coinage  ·  3 turns"), progress and tooltip text.
func show_research_status(label: String, tip: String, needs_pick: bool, done: float = 0.0) -> void:
	research_flask.set_research("Pick what to research" if needs_pick else label, done, needs_pick)
	_research_tip = tip


## The research screen (tech_screen.gd): one column per line, a row per tier.
func show_research(info: Dictionary) -> void:
	hide_tips()
	_research.show_research(info)


func research_open() -> bool:
	return _research != null and _research.is_open()


func hide_research() -> void:
	if _research != null:
		_research.close()


## The battle screen (battle_screen.gd): attackers left, defenders right.
func show_battle(info: Dictionary) -> void:
	hide_tips()
	_battle.show_battle(info)


func battle_open() -> bool:
	return _battle != null and _battle.is_open()


func hide_battle() -> void:
	if _battle != null:
		_battle.close()


func battle_info() -> Dictionary:
	return _battle.info if _battle != null else {}


func show_message(text: String) -> void:
	_message_label.text = UiStyle.rich(text, UiStyle.BODY)
	_message_panel.visible = true
	_message_panel.modulate.a = 1.0
	if _message_tween != null:
		_message_tween.kill()
	_place_message.call_deferred()
	_message_tween = create_tween()
	_message_tween.tween_interval(3.5)
	_message_tween.tween_property(_message_panel, "modulate:a", 0.0, 0.6)
	_message_tween.tween_callback(func() -> void: _message_panel.visible = false)


func _place_message() -> void:
	var vp := get_viewport().get_visible_rect().size
	_message_label.custom_minimum_size = Vector2(0, 0)
	var width := minf(float(_message_label.get_content_width()) + 4.0, vp.x - 80.0)
	_message_label.custom_minimum_size = Vector2(width, 0)
	_message_panel.reset_size()
	var below := _top_bar.size.y + 12.0
	if turn_order != null and turn_order.visible:
		below = turn_order.position.y + turn_order.size.y + 6.0
	_message_panel.position = Vector2((vp.x - _message_panel.size.x) * 0.5, below)


## Text of the last message, without markup (for tests).
func message_text() -> String:
	return _message_label.get_parsed_text()


## True when `screen_pos` is over a visible HUD panel or tooltip, so the map ignores it.
func covers(screen_pos: Vector2) -> bool:
	if battle_open() or research_open():
		return true
	if _tips.covers(screen_pos):
		return true
	if turn_button.visible and turn_button.get_global_rect().has_point(screen_pos):
		return turn_button._has_point(screen_pos - turn_button.get_global_rect().position)
	if research_flask.visible and research_flask.get_global_rect().has_point(screen_pos):
		return research_flask._has_point(screen_pos - research_flask.get_global_rect().position)
	for panel in [_top_bar, _tile_panel, _card, _command, turn_order, _city_panel]:
		if panel.visible and panel.get_global_rect().has_point(screen_pos):
			return true
	return false


## A thin bronze upright between the date and the controls on the top strip.
func _bar_divider() -> Control:
	var d := ColorRect.new()
	d.color = UiFrame.RIM
	d.custom_minimum_size = Vector2(2, 24)
	d.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return d


func _make_button(text: String, sig: Signal) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", UiStyle.SMALL)
	b.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func() -> void: sig.emit())
	return b


func _make_small_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", UiStyle.SMALL)
	b.custom_minimum_size = Vector2(0, 28)
	return b


## A RichTextLabel that grows to fit its text. Width 0 with wrap off fits one line.
func _make_rich(width: float, size: int, color: Color, text: String = "", wrap: bool = true) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrap else TextServer.AUTOWRAP_OFF
	r.custom_minimum_size = Vector2(width, 0)
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_font_override("bold_font", UiStyle.medium_font())
	r.add_theme_color_override("default_color", color)
	if text != "":
		r.text = UiStyle.rich(text, size)
	return r


## A labelled row of mutually exclusive toggle buttons; pressing one sends
## action_pressed("<choice_id>:<option id>").
func _add_choice_row(parent: Container, title: String, choices: Array, choice_id: String, selected: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(76, 0)
	label.add_theme_font_size_override("font_size", UiStyle.SMALL)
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
		b.custom_minimum_size = Vector2(80, 30)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", UiStyle.SMALL)
		b.pressed.connect(func() -> void: action_pressed.emit(choice_id + ":" + id))
		row.add_child(b)


func _make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = UiStyle.body_font()
	theme.default_font_size = UiStyle.BODY
	theme.set_color("font_color", "Label", UiStyle.BONE)
	theme.set_color("default_color", "RichTextLabel", UiStyle.BONE)
	theme.set_font("bold_font", "RichTextLabel", UiStyle.medium_font())
	theme.set_stylebox("panel", "PanelContainer", UiFrame.panel_style())
	var pressed := StyleBoxFlat.new()
	pressed.bg_color = Color("#6b4f1d")
	pressed.border_color = UiStyle.GOLD
	pressed.set_border_width_all(2)
	pressed.set_corner_radius_all(4)
	pressed.set_content_margin_all(5)
	pressed.content_margin_left = 10
	pressed.content_margin_right = 10
	theme.set_stylebox("pressed", "Button", pressed)
	for state_name in ["normal", "hover", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = {"normal": Color("#2a2530"), "hover": Color("#3d3445"), "disabled": Color("#1b181e")}[state_name]
		if state_name == "hover":
			sb.border_color = Color("#8a6a2e")
			sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		sb.set_content_margin_all(5)
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		theme.set_stylebox(state_name, "Button", sb)
	theme.set_color("font_color", "Button", UiStyle.BONE)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", UiStyle.GOLD)
	theme.set_color("font_disabled_color", "Button", Color(0.55, 0.52, 0.5))
	theme.set_color("font_color", "CheckBox", UiStyle.BONE)
	var tab_sel := StyleBoxFlat.new()
	tab_sel.bg_color = Color("#3d3445")
	tab_sel.border_color = UiStyle.GOLD
	tab_sel.border_width_bottom = 2
	tab_sel.set_content_margin_all(6)
	theme.set_stylebox("tab_selected", "TabContainer", tab_sel)
	for state_name in ["tab_unselected", "tab_hovered"]:
		var ts := StyleBoxFlat.new()
		ts.bg_color = Color("#2a2530") if state_name == "tab_unselected" else Color("#352e3c")
		ts.set_content_margin_all(6)
		theme.set_stylebox(state_name, "TabContainer", ts)
	var tab_panel := StyleBoxFlat.new()
	tab_panel.bg_color = Color(0.1, 0.09, 0.11, 0.6)
	tab_panel.set_content_margin_all(8)
	theme.set_stylebox("panel", "TabContainer", tab_panel)
	theme.set_color("font_selected_color", "TabContainer", UiStyle.GOLD)
	theme.set_color("font_unselected_color", "TabContainer", Color("#bdb4a8"))
	return theme
