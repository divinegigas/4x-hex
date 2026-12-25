## Drives the real game through the HUD's main views and saves screenshots,
## to check the layout by eye. Needs a display (not --headless), e.g.:
##   xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 \
##       --resolution 1280x720 -s res://tools/ui_smoke.gd -- /tmp/shots
## Prints "SMOKE OK" at the end; any script error shows in the log.
extends SceneTree

const UiStyle = preload("res://src/ui/ui_style.gd")
const Hex = preload("res://src/sim/hex.gd")
const Tech = preload("res://src/sim/tech.gd")

var main: Node
var out_dir := "/tmp/ui_shots"
var frame := 0
var step := 0
var army = null
var steps: Array = []
## While this returns true the run waits before the next step (a turn playing out).
var hold: Callable
var _extra = null  # the engineer _engineer_economy adds


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	steps = [
		["main_menu", func() -> void: pass],
		["new_game", func() -> void: main.menus.show_screen("new_game")],
		["new_game_preview", func() -> void:
			main.menus.opts["seed"] = int(main.data.setup.get("seed", 0))
			main.menus._load_opts_to_controls()
			main.menus._make_preview()],
		["settings", func() -> void: main.menus.show_screen("settings")],
		["game_start", func() -> void: main.menus._on_start()],
		["skull_idle", _skull_idle],
		["skull_burning", func() -> void:
			main.hud.set_turn_busy(true)],
		["menu_in_game", func() -> void:
			main.hud.set_turn_busy(false)
			main.menus.show_screen("main")],
		["city", _city],
		["city_citizens", func() -> void:
			main.camera.zoom = Vector2(1.6, 1.6)
			main.hud.open_city_tab("citizens")],
		["city_market", func() -> void:
			main.camera.zoom = Vector2.ONE
			main.hud.open_city_tab("economics")
			main._on_city_action("sell:wood", main.state.cities[0])
			main.hud.open_city_tab("economics")],
		["city_stores", _stores],
		["settler", _settler],
		["engineer", _engineer],
		["engineer_economy", _engineer_economy],
		["engineer_economy_tip", func() -> void: _tip_on_action("build_farm")],
		["engineer_districts_tip", func() -> void:
			main.hud._tips.close_all()
			main.hud.open_command_tab("districts")
			_tip_on_action.call_deferred("build_market")],
		["engineer_military", func() -> void:
			main.hud._tips.close_all()
			main.hud.open_command_tab("military")],
		["engineer_hint", func() -> void:
			var info = main.hud._card.find_child("Hints", true, false)
			if info != null:
				_open_tip_on(info)],
		["engineer_gone", func() -> void:
			# The extra engineer leaves, so the capital has room for the army.
			main.hud._tips.close_all()
			if _extra != null:
				main.state.remove_unit(_extra)
				_extra = null
			main._deselect()
			main.map_view.refresh()],
		["improvement_rise", _rise],
		["army", _army],
		["army_tip_health", _tip_health],
		["army_lieutenant", _lieutenant],
		["army_tip_general", _tip_general],
		["top_tip_food", _tip_food],
		["top_tip_production", func() -> void:
			main.hud._tips.close_all()
			_open_tip_on(main.hud._top_bar.get_child(0).get_child(5))],  # after manpower
		["nested_tip", _tip_nested],
		["battle", _battle],
		["battle_screen", _battle_screen],
		["attack_move_card", _attack_move_card],
		["attack_moving", _attack_moving],
		["message", _message],
		["city_military", _city_military],
		["merc_card", _merc_card],
		["merc_hired", _merc_hired],
		["bounty_purse", _bounty_purse],
		["city_state_card", _city_state_card],
		["city_state_friendly", _city_state_friendly],
		["city_state_military", _city_state_military],
		["rival_spawn", _rival_spawn],
		["rival_military", _city_state_military],
		["rival_war", _rival_war],
		["rival_watch", _rival_watch],
		["research", _research],
		["research_progress", _research_progress],
		["navy", _navy],
		["academy_university", _academies],
		["academy_university_later", func() -> void: main.map_view.refresh()],
		["research_flask", func() -> void: main.hud.research_flask.hovered = false],
		["research_flask_sword", func() -> void: main.hud.research_flask.hovered = true],
		["research_flask_pick", func() -> void:
			var f = main.state.get_faction(0)
			f.researching = ""
			main._update_research_button()],
		["research_flask_click", func() -> void:
			main.hud.research_flask.hovered = false
			main.hud.research_flask.pressed.emit()],
		# HUD tweaks Dec 24: the sides move one at a time with the turn order bar lit.
		["turn_sequence", func() -> void:
			main.hud.hide_research()
			main._deselect()
			main.camera.zoom = Vector2(0.8, 0.8)
			main._run_turn()],
		["turn_done", func() -> void:
			hold = func() -> bool:
				if main.hud.battle_open():
					# A battle of yours stopped the turn: keep a picture, then press Continue.
					if not FileAccess.file_exists("%s/turn_battle_event.png" % out_dir):
						root.get_texture().get_image().save_png("%s/turn_battle_event.png" % out_dir)
					print("turn stopped for a battle: ", main.hud.battle_info().get("title", ""), " · lit: ", main.hud.turn_order.active())
					main.hud.hide_battle()
				return main._turn_running],
		["battle_event", _battle_event],
		["engineer_stacked", func() -> void:
			main.hud.hide_battle()
			_engineer_economy()],
		["savage_turn_bar", func() -> void:
			main.hud.set_turn_active("savages")],
	]


func _process(_delta: float) -> bool:
	frame += 1
	if frame < 20 or frame % 12 != 0:
		return false
	if hold.is_valid():
		if hold.call():
			return false
		hold = Callable()
		return false  # one more beat for the new turn's first stage to draw
	if step > 0:
		_shot(steps[step - 1][0])
	if step >= steps.size():
		print("SMOKE OK")
		return true
	(steps[step][1] as Callable).call()
	step += 1
	return false


## Build step 13: the research screen, fresh and part way.
func _research() -> void:
	main.hud.hide_battle()
	main.hud.hide_city_screen()
	main._deselect()
	main._toggle_research()


func _research_progress() -> void:
	var s = main.state
	var f = s.get_faction(0)
	for t in ["coinage", "trade_carts", "drill_grounds", "shipwrights", "tempered_steel", "irrigation", "masonry", "tool_making"]:
		Tech.learn(s, f, t)
	Tech.set_research(s, f, "fletching")
	f.research_progress = 14.0
	main._update_research_button()
	main.hud.show_research(main._research_info())


## Ships, a loaded transport and a trade ship off the capital's coast.
func _navy() -> void:
	main.hud.hide_research()
	var s = main.state
	var cap = s.cities[0]
	var sea: Array = []
	for r in range(1, 9):
		for c in Hex.ring(cap.coord, r):
			if s.is_sea_tile(c) and s.unit_at(c) == null:
				sea.append(c)
		if sea.size() >= 3:
			break
	if sea.size() < 3:
		print("no sea near the capital")
		return
	var fleet = s.spawn_unit(0, "fleet", sea[0])
	fleet.home_city_id = cap.id
	fleet.troops = [s.make_troop(0, "galley", 2), s.make_troop(0, "galley", 2), s.make_troop(0, "ballista_ship")]
	fleet.moves_left = s.unit_max_moves(fleet)
	var tr = s.spawn_unit(0, "transport", sea[1])
	var ship = s.spawn_unit(0, "trade_ship", sea[2])
	ship.home_city_id = cap.id
	main.map_view.refresh()
	main.camera.position = main.map_view.geometry.centers[fleet.coord]
	main.camera.zoom = Vector2(1.4, 1.4)
	main._select(fleet.coord, false)
	print("navy: fleet ", main.state.unit_label(fleet), " transport ", tr.id, " sprite ", main.map_view.art.unit_sprite("galley"))


## Three academies merged into a university, and training grounds, on land near the capital.
func _academies() -> void:
	var s = main.state
	var cap = s.cities.filter(func(c) -> bool: return c.owner_id == 0)[0]
	Tech.learn(s, s.get_faction(0), "drill_grounds")
	var land := func(c: Vector2i) -> bool:
		var t = s.map.get_tile(c)
		return t != null and t.improvement == "" and s.city_at(c) == null and s.data.terrain_water(t.terrain) == "" and t.terrain != "mountains"
	var trio: Array = []
	for r in range(1, 6):
		for a in Hex.ring(cap.coord, r):
			if not trio.is_empty() or not land.call(a):
				continue
			for b in Hex.ring(a, 1):
				for cc in Hex.ring(a, 1):
					if Hex.distance(cc, b) == 1 and land.call(b) and land.call(cc) and trio.is_empty():
						trio = [a, b, cc]
	if trio.is_empty():
		print("no room for academies")
		return
	for c in trio:
		var t = s.map.get_tile(c)
		t.terrain = "grassland"
		t.owner_id = 0
		t.city_id = cap.id
		var u = s.unit_at(c)
		if u != null:
			s.remove_unit(u)
		s.terrain_changed.emit(c)
		s.place_improvement(cap, "academy", c)
	var spot: Variant = null
	for r in range(1, 7):
		for c in Hex.ring(trio[0], r):
			if spot == null and land.call(c) and s.unit_at(c) == null:
				spot = c
	if spot != null:
		var t2 = s.map.get_tile(spot)
		t2.terrain = "grassland"
		t2.owner_id = 0
		t2.city_id = cap.id
		s.terrain_changed.emit(spot)
		s.place_improvement(cap, "training_grounds", spot)
	main._deselect()
	main.map_view.refresh()
	main.camera.position = main.map_view.geometry.centers[trio[0]]
	main.camera.zoom = Vector2(1.7, 1.7)
	print("academies: ", s.map.get_tile(trio[0]).merged, " research ", Tech.research_rate(s, 0)["total"], " grounds ", spot)


func _shot(name: String) -> void:
	var img := root.get_texture().get_image()
	img.save_png("%s/%02d_%s.png" % [out_dir, step, name])


func _unit_of(type_id: String):
	for u in main.state.units:
		if u.owner_id == 0 and u.type_id == type_id:
			return u
	return null


func _skull_idle() -> void:
	main._deselect()
	main._on_end_round()  # the idle-unit reminder selects the first waiting unit


func _city() -> void:
	main.menus.hide_menus()
	var c = main.state.cities[0]
	main._select(c.coord, false)
	if not main.hud.city_screen_open():
		main._select(c.coord, true)
	main.hud.open_city_tab("production")


func _settler() -> void:
	main.camera.zoom = Vector2.ONE
	main.hud.hide_city_screen()
	var u = _unit_of("settler")
	if u == null:
		u = main.state.spawn_unit(0, "settler", main.state.cities[0].coord + Vector2i(1, 0))
	main._select(u.coord, false)


func _engineer() -> void:
	var u = _unit_of("engineer")
	if u == null:
		u = main.state.spawn_unit(0, "engineer", main.state.cities[0].coord + Vector2i(0, 1))
	main._select(u.coord, false)


## HUD tweaks Dec 24: a battle of yours during the turn plays as an event: the
## camera glides to it and the battle screen waits for Continue.
func _battle_event() -> void:
	var s = main.state
	var a = null
	for u in s.units:
		if u.owner_id == 0 and u.type_id == "army" and not u.troops.is_empty():
			a = u
			break
	if a == null:
		print("no army for the battle event")
		return
	main.camera.position = main.map_view.world_pos_of(a.coord)
	a.moves_left = s.unit_max_moves(a)
	var target = null
	# Raiders where there is room: next to the army first, then a little farther.
	for r in [1, 2, 3]:
		for c in Hex.ring(a.coord, r):
			if target != null:
				break
			if not s.is_walkable(c) or s.unit_at(c) != null:
				continue
			main.map_view.selected = c
			main.map_view.has_selection = true
			main._on_debug_enemy("army")
			for t in s.attack_targets(a):
				target = t
				break
	if target == null:
		print("no target for the battle event")
		return
	a.moves_left = s.unit_max_moves(a)
	var report: Dictionary = s.attack(a, target)
	main.camera.position = main.map_view.world_pos_of(s.cities[0].coord)
	main._battle_event(report)


## UI upgrade (Dec 23): an engineer next to the capital with the command
## card's Economy menu open, then hover tips on its build buttons.
func _engineer_economy() -> void:
	var s = main.state
	var cap = s.cities[0]
	var spot = null
	for c in Hex.ring(cap.coord, 1):
		if s.is_walkable(c) and s.unit_at(c) == null and s.city_at(c) == null:
			var u = s.spawn_unit(0, "engineer", c)
			if s.can_build(u, "farm") == "" or spot == null:
				if spot != null:
					s.remove_unit(spot)
				spot = u
				if s.can_build(u, "farm") == "":
					break
			else:
				s.remove_unit(u)
	if spot == null:
		return
	_extra = spot
	main.map_view.refresh()
	main._select(spot.coord, false)
	main.hud.open_command_tab("economy")
	print("command tabs: ", main.hud._command.tab_ids(), " open: ", main.hud.command_tab(), " ids: ", main.hud._command.open_ids())


func _tip_on_action(id: String) -> void:
	var b = main.hud._command.find_child("Action_" + id, true, false)
	if b != null:
		_open_tip_on(b)
	else:
		print("no button ", id)


## A second city joined by road, a caravan on the way and the Stores tab.
func _stores() -> void:
	var s = main.state
	var cap = s.cities[0]
	var target := Vector2i(999, 999)
	for c in Hex.ring(cap.coord, 5):
		if s.is_walkable(c) and s.city_at(c) == null:
			target = c
			break
	if target.x == 999:
		print("stores: no site for a second city")
		return
	var prev := {cap.coord: cap.coord}
	var open: Array[Vector2i] = [cap.coord]
	var i := 0
	while i < open.size() and not prev.has(target):
		var c: Vector2i = open[i]
		i += 1
		for n in Hex.neighbors(c):
			if not prev.has(n) and s.is_walkable(n) and Hex.distance(n, cap.coord) <= 7:
				prev[n] = c
				open.append(n)
	var second = s.found_city(0, target, "Greyhollow")
	var step: Vector2i = prev.get(target, cap.coord)
	while step != cap.coord:
		s.map.get_tile(step).road_owner = 0
		step = prev[step]
	cap.food = maxf(cap.food, 30.0)
	print("stores: road ", main.Trade.road_distance(s, cap, second), " send ", main.Trade.send(s, cap, second, "food", 10.0), " route ", main.Trade.add_route(s, cap, second, "food", 5.0))
	main.map_view.refresh()
	main._refresh_round()
	main._select(cap.coord, false)
	if not main.hud.city_screen_open():
		main._select(cap.coord, true)
	main.hud.open_city_tab("stores")


## A finished farm rising out of the map (Dec 17), caught mid-lift.
func _rise() -> void:
	var s = main.state
	var city = s.cities[0]
	for n in Hex.within(city.coord, 2):
		var t = s.map.get_tile(n)
		if t != null and t.improvement == "" and s.can_place_improvement(city, "farm", n) == "":
			s.place_improvement(city, "farm", n)
			main._deselect()
			print("rise plays: ", main.map_view.play_rise(n) > 0.0, " ", main.map_view.rise_active())
			return
	print("rise: no farm tile near the capital")


func _army() -> void:
	var s = main.state
	var city = s.cities[0]
	for t in ["infantry", "cavalry", "ranged"]:
		city.reserve.append(s.make_troop(0, t))
	var g = s.generals_in(city)[0]
	army = s.form_army(city, g.id, s.default_army_troops(city, g))
	if army == null:
		print("army: ", s.can_form_army(city, g.id, s.default_army_troops(city, g)), " units ", s.units.size())
		return
	army.troops[0].health *= 0.55
	army.moves_left = 1.0
	main.map_view.refresh()
	main._select(army.coord, false)
	if main.hud.city_screen_open():
		main._select(army.coord, true)
	main.hud.show_resources({"gold": 120, "wood": 40, "stone": 12, "food": 30, "manpower": 4},
		main.Forecast.turn_changes(s, 0))
	print("card shown: ", main.hud.card_shown())
	print("cavalry: ", UiStyle.plain(main._unit_tooltip("cavalry", 1)), " | infantry: ", UiStyle.plain(main._unit_tooltip("infantry", 1)))
	print(UiStyle.plain(main.hud.resource_tip("gold")))
	print(UiStyle.plain(main.hud.resource_tip("food")))


func _open_tip_on(control: Control) -> void:
	main.hud._tips._open_for_control(control)


func _find(node: Node, pred: Callable) -> Control:
	if node is Control and pred.call(node):
		return node
	for c in node.get_children():
		var f := _find(c, pred)
		if f != null:
			return f
	return null


func _tip_health() -> void:
	var c := _find(main.hud._card, func(n: Control) -> bool: return n.has_meta("tip") and str(n.get_meta("tip")).begins_with("[b]Health"))
	if c != null:
		_open_tip_on(c)


## Build step 8: the general reaches level 5 and gains a lieutenant; the card
## then offers to split the army.
func _lieutenant() -> void:
	main.hud._tips.close_all()
	var s = main.state
	var g = s.army_general(army)
	for _i in 4:
		s.debug_level_up(g)
	main.map_view.refresh()
	main._select(army.coord, false)
	print("chain: ", s.general_chain(g).map(func(m) -> String: return m.general_name))


func _tip_general() -> void:
	var c := _find(main.hud._card, func(n: Control) -> bool: return n.has_meta("tip") and str(n.get_meta("tip")).contains("Lieutenants"))
	if c != null:
		_open_tip_on(c)
	else:
		print("no general tooltip found")


func _tip_food() -> void:
	main.hud._tips.close_all()
	var row: Node = main.hud._top_bar.get_child(0)
	_open_tip_on(row.get_child(3))  # gold, wood, stone, food (the date is on the right now)


func _tip_nested() -> void:
	main.hud._tips._open_term("supply", 1, Vector2(700, 200))


func _battle() -> void:
	main.hud._tips.close_all()
	var s = main.state
	var enemy = s.debug_spawn_enemy_army(army.coord, 3)
	if enemy == null:
		print("no room for an enemy army")
		return
	var targets: Array = s.attack_targets(army)
	if targets.is_empty():
		# Put the raiders right next to the army.
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
			var c: Vector2i = army.coord + d
			if s.unit_at(c) == null and s.city_at(c) == null and s.map.get_tile(c) != null and s.map.get_tile(c).stats(s.data, s.season())["passable"]:
				enemy.coord = c
				break
		targets = s.attack_targets(army)
	main.map_view.refresh()
	if not targets.is_empty():
		main._show_battle_preview(army, targets[0])
	else:
		print("no attack target")


func _battle_screen() -> void:
	print("arrow before attack: ", main.map_view.attack_arrow().size())
	main._on_action("attack")
	print("battle screen: ", main.hud.battle_open(), " ", main.hud.battle_info().get("banner", ""),
		" rows ", (main.hud.battle_info().get("left", {}).get("rows", []) as Array).size(), "/", (main.hud.battle_info().get("right", {}).get("rows", []) as Array).size(),
		" sound ", main.music.sfx_stream("battle") != null)


func _attack_move_card() -> void:
	main.hud.hide_battle()
	var s = main.state
	if s.get_unit(army.id) == null:
		print("army lost, no attack move")
		return
	army.moves_left = s.unit_max_moves(army)
	var far: Variant = null
	for c in Hex.ring(army.coord, 5):
		var t = s.map.get_tile(c)
		if t != null and s.unit_at(c) == null and s.city_at(c) == null and t.stats(s.data, s.season())["passable"] and s.find_path(army.coord, c, [], 0, "army").size() > 0:
			far = c
			break
	if far == null:
		print("no room for a far target")
		return
	var enemy = s.debug_spawn_enemy_army(far, 2)
	enemy.coord = far
	main.map_view.refresh()
	main._select(army.coord, false)
	print("attack move why: '", s.can_attack(army, far), "' / '", s.can_attack_move(army, far), "'")
	main._show_attack_move_card(army, far)
	print("attack move arrow: ", main.map_view.attack_arrow().size())


func _attack_moving() -> void:
	main._on_action("attack_move")
	print("attack moving: ", army.attack_moving, " marching ", army.marching, " arrow ", main.map_view.attack_arrow().size())
	print(main.hud.message_text())


func _message() -> void:
	main.hud.show_message("Road started: {wood 2}  {gold 1}  {turns 1}")


func _city_military() -> void:
	var c = main.state.cities[0]
	main._select(c.coord, false)
	if not main.hud.city_screen_open():
		main._select(c.coord, true)
	main.hud.open_city_tab("military")


var merc = null


func _merc_card() -> void:
	main.hud.hide_city_screen()
	var s = main.state
	merc = main.Mercenaries.spawn_company(s, "sellswords", s.cities[0].coord, 4, s.cities[0].coord)
	if merc == null:
		print("no room for a company")
		return
	main.map_view.refresh()
	main._select(merc.coord, false)
	print("merc card shown: ", main.hud.card_shown())


func _merc_hired() -> void:
	if merc == null:
		return
	main.state.get_faction(0).treasury["gold"] = 2000.0
	main._on_action("merc_hire:%d" % merc.id)
	print("hired: ", merc.owner_id == 0, " contract ", merc.contract_rounds)
	main._select(merc.coord, false)


func _bounty_purse() -> void:
	main._on_debug_enemy("bounty")
	var raiders = main.state.debug_raiders()
	main.state.get_faction(0).treasury["gold"] = 2000.0
	main._on_action("bounty:faction:%d:100" % raiders.id)
	print("bounties: ", main.state.bounties.size())
	var c = main.state.cities[0]
	main._select(c.coord, false)
	if not main.hud.city_screen_open():
		main._select(c.coord, true)
	main.hud.open_city_tab("military")


var cs = null


func _city_state_card() -> void:
	main.hud.hide_city_screen()
	var s = main.state
	cs = main.CityStates.debug_spawn(s, s.cities[0].coord)
	if cs == null:
		print("no room for a city state")
		return
	main.map_view.refresh()
	var home = main.CityStates.home(s, cs)
	var cam_at = main.map_view.world_pos_of(home.coord)
	main.camera.position = cam_at
	main._select(home.coord, false)
	print("city state card shown: ", main.hud.card_shown())


func _city_state_friendly() -> void:
	if cs == null:
		return
	main.state.get_faction(0).treasury["gold"] = 2000.0
	main._on_action("cs_gift:%d:100" % cs.id)
	main._on_action("cs_pact:%d" % cs.id)
	print("pact: ", main.CityStates.has_pact(cs, 0), " attitude ", main.CityStates.attitude(main.state, cs, 0))
	main._select(main.CityStates.home(main.state, cs).coord, false)


func _city_state_military() -> void:
	var c = main.state.cities[0]
	main._select(c.coord, false)
	if not main.hud.city_screen_open():
		main._select(c.coord, true)
	main.hud.open_city_tab("military")


func _rival_spawn() -> void:
	main.hud.hide_city_screen()
	main._select(main.state.cities[0].coord, false)
	main._on_debug_enemy("rival")
	var rv = main.Rivals.all(main.state)
	print("rivals: ", rv.size())
	var f = rv[rv.size() - 1]
	var home = main.Rivals.cities_of(main.state, f)[0]
	main.camera.position = main.map_view.world_pos_of(home.coord)
	main._select(home.coord, false)
	print("rival card shown: ", main.hud.card_shown())


func _rival_war() -> void:
	for i in 6:
		main.end_turn_now()
	print("after 6 turns: ", main.hud._message_label.text)


func _rival_watch() -> void:
	main._on_debug_enemy("watch_rival")
