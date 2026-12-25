extends "res://tests/test_case.gd"
## The HUD (src/ui/hud.gd) built for real: the top bar's per-turn changes and
## their breakdown tooltip, the unit card, city-screen buttons and messages
## (UI research changes 2-5). Layout is checked by eye with tools/ui_smoke.gd.

const Hud = preload("res://src/ui/hud.gd")
const UnitCard = preload("res://src/ui/unit_card.gd")
const CommandCard = preload("res://src/ui/command_card.gd")
const GameData = preload("res://src/sim/game_data.gd")
const Main = preload("res://src/main.gd")
const UiStyle = preload("res://src/ui/ui_style.gd")


func _hud() -> Node:
	# The runner works before the scene tree runs, so _ready is called by hand.
	var hud = Hud.new()
	hud._ready()
	hud._card._ready()
	hud._command._ready()
	hud._tips._ready()
	return hud


func _done(hud: Node) -> void:
	hud.free()


func test_top_bar_shows_next_turns_change_and_where_it_comes_from() -> void:
	var hud = _hud()
	var changes := {"gold": {"total": 7.0, "lines": [{"label": "Ashford", "amount": 9.0, "note": "{gold 9} made"},
		{"label": "Repairs", "amount": -2.0, "note": ""}]}, "food": {"total": -3.0, "lines": []}}
	hud.show_resources({"gold": 120.0, "wood": 40.0, "stone": 12.0, "food": 30.0, "manpower": 4.0}, changes)
	check_eq((hud._resource_values["gold"] as Label).text, "120")
	check_eq(hud._resource_deltas["gold"].text, "+7")
	check_eq(hud._resource_deltas["food"].text, "-3")
	check_eq(hud._resource_deltas["wood"].text, "", "no change shown without a forecast")
	var tip := UiStyle.plain(hud.resource_tip("gold"))
	check(tip.contains("120"), tip)
	check(tip.contains("Total  120"), tip)
	check(tip.contains("Change  +7 next turn"), tip)
	check(tip.contains("+9  Ashford") and tip.contains("-2  Repairs"), tip)
	check(UiStyle.plain(hud.resource_tip("food")).contains("Nothing changes it"), "empty breakdown says so")
	hud.show_holdings({"food": [["Ashford", 18.0], ["Brightwater", 12.0]], "food:road": 10.0})
	var food := UiStyle.plain(hud.resource_tip("food"))
	check(food.contains("Ashford  18") and food.contains("Brightwater  12"), food)
	check(food.contains("On the road  10"), food)
	_done(hud)


func test_unit_card_buttons_and_their_tooltips() -> void:
	var hud = _hud()
	var card := {"title": "Aldric Vane's army", "role": "combat", "icon": "army", "health": [150.0, 200.0],
		"moves": [1.0, 2.0], "level": 2, "chips": [{"icon": "supply", "text": "Supplied", "color": "supply"}],
		"troops": [{"type": "infantry", "tier": 1, "health": 50.0, "max": 100.0, "label": "Infantry (tier 1)"}],
		"lines": ["Right-click to move"]}
	var actions := [{"id": "attack", "label": "Attack", "icon": "attack"},
		{"id": "found", "label": "Found city here", "short": "Found city", "detail": "Uses up the settlers", "enabled": false, "why": "Too close to Ashford"}]
	hud.show_card(card, actions)
	check(hud.card_shown(), "card up")
	var tip := UiStyle.plain(UnitCard.action_tip(actions[1], 1))
	check(tip.contains("Found city here") and tip.contains("[2]"), tip)
	check(tip.contains("Too close to Ashford"), "a greyed-out button says why")
	hud.hide_actions()
	check(not hud.card_shown(), "card hidden")
	_done(hud)


## UI upgrade (Dec 23): builders' buttons sort into build menus on the command
## card; the number keys press the open menu's buttons; Q / E switch menus and
## the open menu is remembered per unit type.
func test_command_card_sorts_builder_buttons_into_menus() -> void:
	var hud = _hud()
	var actions := [{"id": "road_here", "label": "Lay road here"},
		{"id": "build:farm", "label": "Build farm", "group": "economy"},
		{"id": "build:mine", "label": "Build mine", "group": "economy", "enabled": false, "why": "Needs hills"},
		{"id": "build:market", "label": "Build market district", "group": "districts"},
		{"id": "build:training_grounds", "label": "Build training grounds", "group": "military"},
		{"id": "hold", "label": "Hold here"}]
	hud.show_card({"title": "Engineers", "menu_key": "engineer"}, actions)
	check(hud.command_shown(), "command card up")
	check_eq(hud._command.tab_ids(), ["orders", "economy", "districts", "military"])
	check_eq(hud.command_tab(), "orders", "opens on Orders the first time")
	check_eq(hud.card_action_id(0), "road_here")
	check_eq(hud.card_action_id(1), "hold", "keys count the open menu only")
	check_eq(hud.card_action_id(2), "")
	check(hud.cycle_command_tab(1), "E moves on")
	check_eq(hud.command_tab(), "economy")
	check_eq(hud.card_action_id(0), "build:farm")
	check_eq(hud.card_action_id(1), "build:mine")
	check(hud.cycle_command_tab(-1) and hud.command_tab() == "orders", "Q goes back")
	hud.cycle_command_tab(-1)
	check_eq(hud.command_tab(), "military", "Q wraps round")
	hud.open_command_tab("districts")
	hud.show_card({"title": "Aldric's army", "menu_key": "army"}, [{"id": "attack", "label": "Attack"}])
	check(not hud._command.has_tabs(), "one group: no tabs")
	check(not hud.cycle_command_tab(1), "Q / E do nothing without tabs")
	check_eq(hud.card_action_id(0), "attack")
	hud.show_card({"title": "Engineers", "menu_key": "engineer"}, actions)
	check_eq(hud.command_tab(), "districts", "an engineer reopens on the menu used last")
	hud.show_card({"title": "Raiders"}, [])
	check(hud.card_shown() and not hud.command_shown(), "no buttons: unit panel only")
	_done(hud)


func test_command_card_keeps_a_fixed_grid() -> void:
	var cc = CommandCard.new()
	cc._ready()
	cc.show_actions([{"id": "a", "label": "A"}, {"id": "b", "label": "B"}])
	check_eq(cc._grid.get_child_count(), CommandCard.COLUMNS * CommandCard.MIN_ROWS, "empty sockets fill the grid")
	var many: Array = []
	for i in 14:
		many.append({"id": "x%d" % i, "label": "X"})
	cc.show_actions(many)
	check_eq(cc._grid.get_child_count(), 16, "grows by whole rows")
	check_eq(CommandCard.group_of({"group": "nonsense"}), "orders", "unknown groups are Orders")
	var split: Dictionary = CommandCard.split([{"id": "a", "group": "military"}, {"id": "b"}, {"id": "c", "group": "military"}])
	check_eq((split["military"] as Array).map(func(a: Dictionary) -> String: return str(a["id"])), ["a", "c"])
	cc.free()


func test_unit_panel_shows_portrait_morale_and_rank() -> void:
	var hud = _hud()
	hud.show_card({"title": "Aldric Vane's army", "role": "combat", "icon": "army", "level": 3,
		"health": [150.0, 200.0], "moves": [1.0, 2.0], "morale": [130.0, 200.0], "rank": [4, 12],
		"morale_tip": "[b]Morale[/b]", "rank_tip": "[b]Rank[/b]"}, [])
	check(hud._card.find_child("Portrait", true, false) != null, "a framed portrait")
	var tips: Array = []
	_collect_tips(hud._card, tips)
	check(tips.has("[b]Morale[/b]") and tips.has("[b]Rank[/b]"), str(tips))
	_done(hud)


func _collect_tips(node: Node, out: Array) -> void:
	if node.has_meta("tip"):
		out.append(node.get_meta("tip"))
	for c in node.get_children():
		_collect_tips(c, out)


func test_every_improvement_has_a_build_menu() -> void:
	var data = GameData.new()
	check(data.errors.is_empty(), str(data.errors))
	for id in data.improvements:
		check(["economy", "districts", "military"].has(data.improvement_menu(id)), id)
		check(str(data.improvement(id).get("about", "")) != "", "%s says what it does" % id)
	check_eq(data.improvement_menu("farm"), "economy")
	check_eq(data.improvement_menu("academy"), "districts")
	check_eq(data.improvement_menu("training_grounds"), "military")


## HUD tweaks Dec 24: the command card sits on top of the unit panel in one
## bottom-left column, shows only the rows it needs, and how-to lines go
## behind the panel's (i) icon.
func test_build_menu_stacks_on_the_unit_panel() -> void:
	var hud = _hud()
	hud.show_card({"title": "Engineers", "menu_key": "engineer", "lines": ["Laying a road"], "hints": ["Right-click a blue tile to move"]},
		[{"id": "road_here", "label": "Lay road here"}, {"id": "hold", "label": "Hold"}])
	check(hud._command.get_parent() == hud._unit_column and hud._card.get_parent() == hud._unit_column, "one column")
	check(hud._command.get_index() < hud._card.get_index(), "the menu above the unit panel")
	check_eq(hud._command._grid.get_child_count(), CommandCard.COLUMNS, "one row for two buttons")
	var hints = hud._card.find_child("Hints", true, false)
	check(hints != null and str(hints.get_meta("tip")).contains("Right-click"), "how-to lines behind (i)")
	_done(hud)


func test_turn_order_bar_lights_the_side_moving() -> void:
	var hud = _hud()
	hud.turn_order._ready()
	hud.show_turn_order([{"key": "you", "name": "Humans", "color": "#ffffff", "kind": "player"},
		{"key": "rival:1", "name": "Elven Court", "color": "#3fa34d", "kind": "rival", "tip": "[b]Elven Court[/b]"},
		{"key": "savages", "name": "Savages", "color": "#8a2a22", "kind": "savages"}])
	check_eq(hud.turn_order.keys(), ["you", "rival:1", "savages"])
	hud.set_turn_active("rival:1")
	check_eq(hud.turn_order.active(), "rival:1")
	var you: Control = hud.turn_order.find_child("Side_you", true, false)
	var elves: Control = hud.turn_order.find_child("Side_rival_1", true, false)
	check(you.modulate.a < 1.0, "sides that have moved are dimmed")
	check(elves.modulate.a == 1.0, "the side moving now is not")
	check_eq(str(elves.get_meta("tip")), "[b]Elven Court[/b]")
	_done(hud)


func test_how_to_lines_are_told_apart() -> void:
	check(Main.is_hint("Right-click a blue tile to move, or a farther tile to march there"), "move hint")
	check(Main.is_hint("Shift+Tab picks your next army"), "army hint")
	check(not Main.is_hint("Click the tile again for Ashford"), "what is true now stays on the panel")


func test_city_buttons_keep_their_number_keys() -> void:
	var hud = _hud()
	hud.show_city_screen("Ashford  ·  click the tile again for the engineers", {
		"production": [{"heading": "Available"}, {"text": "Costs {food 10}"},
			{"actions": [{"id": "train:settler:1", "label": "Train Settlers", "detail": "{food 15}  {turns 3}"},
				{"id": "train:engineer:1", "label": "Train Engineers", "enabled": false, "why": "Not enough food"}]}],
	})
	hud.open_city_tab("production")
	check(hud.city_screen_open(), "open")
	check_eq(hud.city_action_id(0), "train:settler:1")
	check_eq(hud.city_action_id(1), "train:engineer:1")
	check_eq(hud.city_action_id(2), "")
	check_eq(hud._city_title.text, "Ashford", "the name alone in the big title")
	_done(hud)


func test_messages_show_icons_as_text() -> void:
	var hud = _hud()
	hud.show_message("Road started: {wood 2}  {turns 1}")
	var words := " ".join(hud.message_text().split(" ", false))
	check_eq(words.strip_edges(), "Road started: 2 1")
	_done(hud)


func test_battle_screen_shows_both_sides() -> void:
	var hud = _hud()
	hud._battle._ready()
	check(not hud.battle_open(), "closed at first")
	hud.show_battle({"banner": "Victory", "good": true, "title": "A attacked B",
		"left": {"name": "A", "rows": [{"type": "infantry", "label": "Infantry", "tier": 1, "before": 100.0, "after": 40.0, "max": 100.0}]},
		"right": {"name": "B", "rows": [{"type": "cavalry", "label": "Cavalry", "tier": 1, "before": 80.0, "after": 0.0, "max": 100.0}]},
		"lines": ["B fell back"]})
	check(hud.battle_open(), "open after a battle")
	check(hud.covers(Vector2(5, 5)), "the map ignores clicks under it")
	check_eq(str(hud.battle_info()["banner"]), "Victory")
	hud.hide_battle()
	check(not hud.battle_open(), "Continue closes it")
	hud.free()
