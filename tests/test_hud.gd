extends "res://tests/test_case.gd"
## The HUD (src/ui/hud.gd) built for real: the top bar's per-turn changes and
## their breakdown tooltip, the unit card, city-screen buttons and messages
## (UI research changes 2-5). Layout is checked by eye with tools/ui_smoke.gd.

const Hud = preload("res://src/ui/hud.gd")
const UnitCard = preload("res://src/ui/unit_card.gd")
const UiStyle = preload("res://src/ui/ui_style.gd")


func _hud() -> Node:
	# The runner works before the scene tree runs, so _ready is called by hand.
	var hud = Hud.new()
	hud._ready()
	hud._card._ready()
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
