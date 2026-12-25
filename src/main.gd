## Entry point: wires the simulation (src/sim) to the view (src/view) and HUD (src/ui).
extends Node

const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapView = preload("res://src/view/map_view.gd")
const CameraController = preload("res://src/view/camera_controller.gd")
const Hud = preload("res://src/ui/hud.gd")
const Hex = preload("res://src/sim/hex.gd")
const Supply = preload("res://src/sim/supply.gd")
const Savages = preload("res://src/sim/savages.gd")
const Mercenaries = preload("res://src/sim/mercenaries.gd")
const Bounties = preload("res://src/sim/bounties.gd")
const CityStates = preload("res://src/sim/city_states.gd")
const Rivals = preload("res://src/sim/rivals.gd")
const SeasonFx = preload("res://src/view/season_fx.gd")
const Music = preload("res://src/audio/music.gd")
const UiStyle = preload("res://src/ui/ui_style.gd")
const Forecast = preload("res://src/sim/forecast.gd")
const Market = preload("res://src/sim/market.gd")
const Trade = preload("res://src/sim/trade.gd")
const Tech = preload("res://src/sim/tech.gd")
const Merchants = preload("res://src/sim/merchants.gd")
const TileArt = preload("res://src/view/tile_art.gd")
const GameOptions = preload("res://src/sim/game_options.gd")
const Menus = preload("res://src/ui/menus.gd")
const SETTINGS_PATH := "user://settings.cfg"

var data: GameData
var state: GameState
var map_view: MapView
var camera: CameraController
var hud: Hud
var season_fx: SeasonFx
var music: Music
## Main menu, New game and Settings (Arlo, Dec 17). The game opens on it.
var menus: Menus
## True while the other sides take their turn (the skull's eyes burn).
var _turn_running := false
## Idle units already shown by the end-turn prompt this turn (unit id -> true).
var _prompted := {}
## Settings > Play and Effects (saved in user://settings.cfg).
var _idle_prompt := true
var _turn_banner := true
var _show_debug := true
var _fullscreen := false
var _ui_scale := 1.0
## Selected player unit (its reach is highlighted; right-click moves it).
var selected_unit_id: int = -1
var _watch_index := -1  # debug Watch rivals: which rival piece was shown last
## The actions shown for the current selection, so number keys can press them.
var _actions: Array = []
## When a unit stands in one of your cities, the first click shows the unit and
## a second click on the same tile shows the city.
var _focus_city := false
## The tile the march preview was last drawn for, so hovering doesn't redo the route every frame.
var _route_tile: Variant = null
## Supply view (build step 6): on with the L key or the Supply button, and
## shown anyway while an army or engineer of yours is selected.
var _supply_on := false
## Picking where an engineer's road should go (Lay a road to...).
var _road_pick := false
## The enemy tile whose battle preview is showing (build step 7), or null.
var _attack_tile: Variant = null
## Battles from the last turn waiting to show on the battle screen, oldest first.
var _battle_queue: Array = []

const REACH_COLOR := Color("#9fd3ff")
const BUILD_COLOR := Color("#7ee07e")
const CITY_COLOR := Color(0.91, 0.76, 0.35, 0.55)
const ROUTE_COLOR := Color("#e8c46a")
const ROAD_COLOR := Color("#e0a050")
const ATTACK_COLOR := Color("#e0503c")


## Shows waiting battles one at a time, once the map's effects are done.
func _process(_delta: float) -> void:
	if _battle_queue.is_empty() or hud == null or hud.battle_open() or _turn_running:
		return
	if map_view != null and map_view.effects_busy():
		return
	_show_battle_screen(_battle_queue.pop_front())


func _ready() -> void:
	data = GameData.new()
	for err in data.errors:
		push_error(err)

	map_view = MapView.new()
	add_child(map_view)
	RenderingServer.set_default_clear_color(map_view.background_color())
	add_child(map_view.make_vignette_layer())
	camera = CameraController.new()
	add_child(camera)
	camera.make_current()
	season_fx = SeasonFx.new()
	season_fx.setup(MapView.load_view_config())
	season_fx.layer = 2  # above the map and vignette (layer 1), below the HUD
	add_child(season_fx)
	music = Music.new()
	add_child(music)
	hud = Hud.new()
	hud.layer = 3
	hud.visible = false  # until a game starts
	add_child(hud)
	menus = Menus.new(data)
	add_child(menus)
	_load_settings()

	camera.ui_hit_test = func(p: Vector2) -> bool: return state == null or menus.is_open() or hud.covers(p)
	camera.tapped.connect(_on_tapped)
	camera.clicked.connect(_on_clicked)
	camera.right_clicked.connect(_on_right_clicked)
	camera.hovered.connect(_on_hovered)
	hud.city_tab_changed.connect(_on_city_tab_changed)
	hud.end_round_pressed.connect(_on_end_round)
	hud.menu_pressed.connect(_open_menu)
	hud.next_unit_pressed.connect(_select_next_unit)
	hud.supply_pressed.connect(_toggle_supply)
	hud.research_pressed.connect(_toggle_research)
	hud.tech_picked.connect(_on_tech_picked)
	hud.ravage_pressed.connect(_on_ravage)
	hud.debug_enemy_pressed.connect(_on_debug_enemy)
	hud.action_pressed.connect(_on_action)
	hud.city_screen_closed.connect(_deselect)
	hud.battle_closed.connect(func() -> void:
		if map_view.has_selection:
			_show_selection(map_view.selected))
	hud.turn_button.idle_source = func() -> int: return 0 if state == null else state.idle_units(0).size()
	menus.start_requested.connect(func(opts: Dictionary, map: Variant) -> void: start_new_game(opts, map))
	menus.resume_requested.connect(func() -> void: menus.hide_menus())
	menus.quit_requested.connect(func() -> void: get_tree().quit())
	menus.setting_changed.connect(_on_setting_changed)
	menus.shown_changed.connect(func(on: bool) -> void:
		camera.set_process(not on)  # no keyboard panning under a menu
		if on:
			hud.hide_tips())
	camera.set_process(false)


func _open_menu() -> void:
	if state != null and not _turn_running:
		menus.show_screen("main")


## Start a game with the New game screen's choices (data/new_game.json keys;
## see src/sim/game_options.gd). `map`, when given, is the previewed map.
func start_new_game(opts: Dictionary, map: Variant = null) -> void:
	state = GameOptions.start(data, opts, map)
	state.season_changed.connect(_on_season_changed)
	_prompted = {}
	map_view.bind(state)
	map_view.animate_seasons = season_fx.transition_enabled
	season_fx.show_season(state.season(), false)
	camera.frame(map_view.world_rect())
	selected_unit_id = -1
	_deselect()
	hud.visible = true
	_refresh_round()
	hud.show_turn_order(_turn_order_sides())
	hud.set_turn_active("you")
	menus.set_game_running(true)
	menus.hide_menus()
	# Start looking at the capital, with it selected so its numbers are visible.
	if not state.cities.is_empty():
		var capital := state.cities[0]
		camera.position = map_view.world_pos_of(capital.coord)
		camera.zoom = Vector2.ONE
		_select(capital.coord)
	print("New game: %s, seed %d" % [GameOptions.summary(data, state.game_options), int(state.game_options.get("seed", 0))])


# --- Pointer and keyboard ---

func _tile_under(screen_pos: Vector2) -> Variant:
	return map_view.tile_at_world(camera.screen_to_world(screen_pos))


## PC left click: select whatever is on the tile. With a city's Citizens tab
## open, a click on that city's land moves a citizen there (or takes them off).
func _on_clicked(screen_pos: Vector2) -> void:
	if state == null or _turn_running:
		return
	var c = _tile_under(screen_pos)
	if c != null and not _toggle_citizen_at(c):
		_select(c)


## The player city whose screen is open, or null.
func _open_city():
	if not hud.city_screen_open() or not map_view.has_selection:
		return null
	var city = state.city_at(map_view.selected)
	return city if city != null and city.owner_id == 0 else null


## On the Citizens tab: put a citizen on tile `c`, or take them off it.
## Returns false when the click should select the tile as usual.
func _toggle_citizen_at(c: Vector2i) -> bool:
	var city = _open_city()
	if city == null or hud.current_city_tab() != "citizens" or c == city.coord:
		return false
	var tile := state.map.get_tile(c)
	if tile == null or tile.city_id != city.id:
		return false
	if city.worked.has(c):
		_on_city_action("unwork:%d,%d" % [c.x, c.y], city)
	else:
		_on_city_action("work:%d,%d" % [c.x, c.y], city)
	return true


## PC right click: move the selected unit there.
func _on_right_clicked(screen_pos: Vector2) -> void:
	if state == null or _turn_running:
		return
	var c = _tile_under(screen_pos)
	var unit = state.get_unit(selected_unit_id)
	if c == null or unit == null or c == unit.coord:
		return
	if _road_pick:
		_order_road(unit, c)
		return
	if state.carries_army(unit) and state.landing_tiles(unit).has(c):
		_land_army(unit, c)
		return
	if unit.type_id == "fleet" and state.is_enemy_target(unit.owner_id, c):
		var fwhy := state.can_attack(unit, c)
		if fwhy != "":
			hud.show_message(fwhy)
			return
		_show_battle_preview(unit, c)
		return
	if unit.type_id == "army" and state.is_enemy_target(unit.owner_id, c):
		var why := state.can_attack(unit, c)
		if why != "" and not why.begins_with("Too worn") and state.can_attack_move(unit, c) == "":
			_show_attack_move_card(unit, c)
			return
		if why != "":
			hud.show_message(why)
			return
		_show_battle_preview(unit, c)
		return
	if state.reachable(unit).has(c):
		_move_selected(c)
	elif unit.job != "":
		hud.show_message("%s are busy building" % data.unit_name(unit.type_id))
	elif unit.type_id == "detachment":
		hud.show_message("Reinforcements march on their own")
	else:
		var why := state.can_march(unit, c)
		if why != "":
			hud.show_message(why)
			return
		state.order_march(unit, c)
		if unit.marching:
			var n := state.march_rounds_left(unit)
			hud.show_message("%s marching: about %d turn%s to go. Press Enter to end the turn" % [state.unit_label(unit), n, "" if n == 1 else "s"])
		map_view.refresh()
		_select(unit.coord, false)


## Touch (Android, later): a tap on a reachable tile moves the selected unit,
## any other tap selects.
func _on_tapped(screen_pos: Vector2) -> void:
	if state == null or _turn_running:
		return
	var c = _tile_under(screen_pos)
	if c == null:
		return
	if _toggle_citizen_at(c):
		return
	var unit = state.get_unit(selected_unit_id)
	if _road_pick and unit != null and c != unit.coord:
		_order_road(unit, c)
	elif unit != null and c != unit.coord and state.reachable(unit).has(c):
		_move_selected(c)
	else:
		_select(c)


func _on_hovered(screen_pos: Vector2) -> void:
	if state == null or _turn_running:
		return
	var c = null if hud.covers(screen_pos) else _tile_under(screen_pos)
	map_view.set_hover(c)
	_preview_route(c)


## While one of your pieces is selected, hovering a tile shows the route it
## would march there and the rounds it takes (right-click to order it).
func _preview_route(c) -> void:
	if c == _route_tile:
		return
	_route_tile = c
	var unit = state.get_unit(selected_unit_id)
	if unit == null or unit.owner_id != 0 or hud.city_screen_open():
		return
	if _road_pick:
		_preview_road(unit, c)
		return
	if c == null or c == unit.coord or state.can_march(unit, c) != "":
		_show_unit_route(unit)
		return
	var path: Array = state.march_path(unit, c)
	map_view.set_route(path, state.march_schedule(unit, path))


## Road pick mode: the road's route to the hovered tile, the tiles that still
## need road ringed in amber, and its cost on the message line.
func _preview_road(unit, c) -> void:
	map_view.clear_highlights()
	if c == null or c == unit.coord:
		map_view.clear_route()
		return
	var path: Array = state.road_path(unit, c)
	if path.is_empty():
		map_view.clear_route()
		hud.show_message("No way to lay a road there")
		return
	var need: Array = path.filter(func(t: Vector2i) -> bool: return state.needs_road(unit.owner_id, t))
	map_view.set_route(path, _road_schedule(unit, path))
	map_view.set_highlights(need, ROAD_COLOR)
	var why := state.can_lay_road_to(unit, c)
	var cost := {}
	for k in state.road_cost(0):
		cost[k] = float(state.road_cost(0)[k]) * need.size()
	hud.show_message(("Right-click to lay %d tile%s of road: %s. Esc cancels" % [need.size(), "" if need.size() == 1 else "s", _cost_text(cost, 0.0, 0)]) if why == "" else why)


## Turn by turn along a road route: each new tile takes road_rounds to lay,
## and the engineers walk on over finished road (for the route numbers).
func _road_schedule(unit, path: Array) -> Array:
	var out: Array = [1]
	var turn := 1
	var moves := float(state.unit_max_moves(unit))
	var left: float = unit.moves_left
	for i in range(1, path.size()):
		var c: Vector2i = path[i - 1]
		if state.needs_road(unit.owner_id, c):
			turn += state.road_rounds()
			left = moves
		var step := state.move_cost(path[i])
		if step > left:
			turn += 1
			left = moves
		left -= step
		out.append(turn)
	return out


func _order_road(unit, c: Vector2i) -> void:
	var why := state.can_lay_road_to(unit, c)
	if why != "":
		hud.show_message(why)
		return
	_road_pick = false
	state.order_road(unit, c)
	hud.show_message("Engineers laying a road: each tile costs %s and takes %d turn%s" % [_cost_text(state.road_cost(0), 0.0, 0), state.road_rounds(), "" if state.road_rounds() == 1 else "s"])
	_refresh_round()
	map_view.refresh()
	_select(unit.coord, false)


## Supply view on or off (L key, Supply button).
func _toggle_supply() -> void:
	_supply_on = not _supply_on
	hud.set_supply_shown(_supply_on)
	_update_supply_view()
	hud.show_message("Supply view on: green is supplied, amber only by a cut-off camp's store, red crosses mark cut-off camps" if _supply_on else "Supply view off")


## Show your supply zone while the view is on or an army or engineer of
## yours is selected.
func _update_supply_view() -> void:
	var show := _supply_on
	var unit = state.get_unit(selected_unit_id)
	if unit != null and unit.owner_id == 0:
		var t: Dictionary = data.unit_type(unit.type_id)
		if unit.type_id == "army" or bool(t.get("builds_roads", false)) or bool(t.get("builds_camps", false)):
			show = true
	map_view.set_supply_view(0 if show else -1)


## A marching piece's current route, or none.
func _show_unit_route(unit) -> void:
	if unit != null and unit.marching:
		var path: Array = state.march_path(unit, unit.march_to)
		map_view.set_route(path, state.march_schedule(unit, path))
	else:
		map_view.clear_route()
	if unit != null and unit.attack_moving:
		map_view.set_attack_arrow([unit.march_to if unit.marching else unit.coord, unit.attack_to])
	else:
		map_view.clear_attack_arrow()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if state == null or menus.is_open() or hud.battle_open() or hud.research_open():
		return
	if _turn_running:
		get_viewport().set_input_as_handled()
		return
	var key: int = event.keycode
	if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_SPACE:
		_on_end_round(event.shift_pressed)
	elif key == KEY_TAB and event.shift_pressed:
		_select_next_unit(true)
	elif key == KEY_TAB:
		_select_next_unit()
	elif key == KEY_ESCAPE and _road_pick:
		_road_pick = false
		hud.show_message("Road cancelled")
		if map_view.has_selection:
			_show_selection(map_view.selected)
	elif key == KEY_ESCAPE and (map_view.has_selection or hud.city_screen_open()):
		_deselect()
	elif key == KEY_ESCAPE:
		_open_menu()
	elif key == KEY_L:
		_toggle_supply()
	elif key == KEY_R:
		_toggle_research()
	elif key >= KEY_1 and key <= KEY_9:
		var i := key - KEY_1
		if hud.city_screen_open():
			var id := hud.city_action_id(i)
			var a := _find_action(id)
			if id != "" and bool(a.get("enabled", true)):
				_on_action(id)
		else:
			var cid := hud.card_action_id(i)
			var ca := _find_action(cid)
			if cid != "" and bool(ca.get("enabled", true)):
				_on_action(cid)
	elif key == KEY_M:
		music.set_muted(not music.muted)
		menus.set_settings(_settings())
		hud.show_message("Music off" if music.muted else "Music on")
		_save_settings()
	elif (key == KEY_Q or key == KEY_E) and hud.city_screen_open():
		hud.cycle_city_tab(-1 if key == KEY_Q else 1)
	elif (key == KEY_Q or key == KEY_E) and hud.cycle_command_tab(-1 if key == KEY_Q else 1):
		pass  # the command card's build menus (Orders, Economy, Districts, Military)
	else:
		return
	get_viewport().set_input_as_handled()


## Select tile `c`. Clicking the selected tile again switches between the unit
## and the city when both are there; `toggle` false always shows the unit.
func _select(c: Vector2i, toggle := true) -> void:
	var again := map_view.has_selection and map_view.selected == c
	_focus_city = (not _focus_city) if (again and toggle and _unit_and_city_at(c)) else false
	map_view.set_selected(c)
	_show_selection(c)


## True when one of your units stands in one of your cities at `c`.
func _unit_and_city_at(c: Vector2i) -> bool:
	var unit = state.unit_at(c)
	var city = state.city_at(c)
	return unit != null and city != null and unit.owner_id == 0 and city.owner_id == 0


func _deselect() -> void:
	selected_unit_id = -1
	_road_pick = false
	_attack_tile = null
	map_view.clear_attack_arrow()
	_update_supply_view()
	_route_tile = null
	map_view.clear_route()
	_actions = []
	map_view.clear_selection()
	map_view.clear_highlights()
	hud.hide_tile()
	hud.hide_actions()
	hud.hide_city_screen()


func _move_selected(c: Vector2i) -> void:
	var unit = state.get_unit(selected_unit_id)
	if unit == null or not state.move_unit(unit, c):
		return
	_select(c)


## Select the player's next unit that can still move and has no march order
## (Tab), or with `armies_only` the next army whatever it is doing (Shift+Tab).
func _select_next_unit(armies_only := false) -> void:
	var mine: Array
	if armies_only:
		mine = state.units.filter(func(u) -> bool: return u.owner_id == 0 and u.type_id == "army")
	else:
		mine = state.idle_units(0)
	if mine.is_empty():
		hud.show_message("You have no armies yet. Lead one out from a city's Military tab" if armies_only else "No units can act. Press Enter to end the turn")
		return
	var pick = mine[0]
	for i in mine.size():
		if mine[i].id == selected_unit_id:
			pick = mine[(i + 1) % mine.size()]
			break
	camera.position = map_view.world_pos_of(pick.coord)
	_select(pick.coord, false)


## The skull button or Enter. With the idle-unit reminder on, each press first
## shows the next unit still waiting for orders this turn (Arlo, Dec 17); once
## each has been shown, or with `force` (Shift), the turn ends.
func _on_end_round(force := false) -> void:
	if state == null or _turn_running or menus.is_open():
		return
	if _idle_prompt and not force:
		var waiting: Array = state.idle_units(0)
		var unseen := waiting.filter(func(u) -> bool: return not _prompted.has(u.id))
		if not unseen.is_empty():
			var u = unseen[0]
			_prompted[u.id] = true
			camera.position = map_view.world_pos_of(u.coord)
			_select(u.coord, false)
			var more := unseen.size() - 1
			hud.show_message("Waiting for orders: %s%s. Give an order, Skip or Hold, or press End turn again %s. Shift+click ends the turn now" % [
				state.unit_label(u), (" (%d more after this)" % more) if more > 0 else "", "for the next" if more > 0 else "to end the turn"])
			return
	_run_turn()


## End the turn one side at a time (HUD tweaks Dec 24, Arlo: "The turns for
## the other players ... should be one at a time in sequence. With savages
## ending each turn. And combat involving your peices should always be a
## event"): the turn order bar lights each side while it moves, the map shows
## its moves, and any battle with your pieces in it stops the turn there: the
## camera goes to it and the battle screen opens until you press Continue.
## The skull's eyes burn throughout (at least min_burn seconds).
func _run_turn() -> void:
	_turn_running = true
	var s := state
	hud.set_turn_busy(true)
	hud.hide_tips()
	var started := Time.get_ticks_msec()
	var cfg: Dictionary = map_view.view_config().get("turn_order", {})
	var pause := float(cfg.get("side_pause", 0.3))
	await get_tree().process_frame
	for entry in s.end_round_plan():
		if state != s:
			break
		var key := str(entry["key"])
		if key != "":
			hud.set_turn_active(key)  # "you": your marches and attack moves open your next turn
		var before: int = s.last_round_events.size()
		var t0 := Time.get_ticks_msec()
		(entry["step"] as Callable).call()
		if key != "":
			map_view.refresh()  # this side's moves show now, not all at the end
		await get_tree().process_frame
		for r in _player_battles(s.last_round_events.slice(mini(before, s.last_round_events.size()))):
			await _battle_event(r)
		if key != "" and key != "you":
			var left_side := pause - float(Time.get_ticks_msec() - t0) / 1000.0
			if left_side > 0.0:
				await get_tree().create_timer(left_side).timeout
	var min_burn := float(hud.turn_button.cfg.get("min_burn", 0.9))
	var left := min_burn - float(Time.get_ticks_msec() - started) / 1000.0
	if left > 0.0:
		await get_tree().create_timer(left).timeout
	hud.set_turn_busy(false)
	_turn_running = false
	if state == s:
		_after_round(true)


## Battle reports in `events` that your pieces fought (attacking or attacked),
## not yet shown.
func _player_battles(events: Array) -> Array:
	var out: Array = []
	for e in events:
		var r: Dictionary = e.get("report", {})
		if not r.has("exchanges") or bool(r.get("shown", false)):
			continue
		if int(r.get("attacker_owner", -1)) == 0 or int(r.get("defender_owner", -1)) == 0:
			out.append(r)
	return out


## One battle of yours as an event during the turn: the camera glides to it,
## then the battle screen stays up until you press Continue.
func _battle_event(r: Dictionary) -> void:
	r["shown"] = true
	if not bool(map_view.view_config().get("battle_screen", {}).get("enabled", true)):
		return
	var at: Variant = r.get("target")
	if at is Vector2i and map_view.geometry.centers.has(at):
		var tw := create_tween()
		tw.tween_property(camera, "position", map_view.world_pos_of(at), 0.4).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		await tw.finished
		map_view.refresh()
	_show_battle_screen(r)
	if hud.battle_open():
		await hud.battle_closed


## The turn order bar's sides, with who each is and how they stand with you.
func _turn_order_sides() -> Array:
	var sides: Array = state.turn_order()
	for side in sides:
		var tip := "[b]%s[/b]\n" % str(side["name"])
		match str(side["kind"]):
			"player":
				tip += "Your turn: give your orders, then press the skull (Enter). The others then move in this order, one at a time."
			"rival":
				var f = state.get_faction(int(side["faction_id"]))
				tip += "Rival kingdom, %s." % _rival_standing(f)
			"city_states":
				tip += "%d city states move together: training, building and riding out against raiders." % CityStates.all(state).size()
			"mercenaries":
				tip += "Free companies hunt [url=term:bounty]bounties[/url] and wander."
			"savages":
				tip += "Savage bands end every turn: they raid, wander and spawn from their lairs."
		side["tip"] = tip
	return sides


## End the turn at once (tools/ui_smoke.gd and debug runs).
func end_turn_now() -> void:
	state.end_round()
	_after_round()


## What a new turn shows, in stages when `staged` (HUD tweaks Dec 24, Arlo:
## "Maybe the start of each turn could run things in stages rather then all at
## once"): first the turn banner, the top bar and your selection; then, a beat
## later, each finished building rises one after another and merges play; the
## news line comes last. data/view.json "turn_start" sets the beats.
func _after_round(staged: bool = false) -> void:
	_prompted = {}
	hud.show_turn_order(_turn_order_sides())
	hud.set_turn_active("you")
	_refresh_round()
	if _turn_banner and not state.last_round_events.any(func(e) -> bool: return e["kind"] == "season"):
		season_fx.show_turn("Turn %d" % state.round_number)
	if map_view.has_selection:
		_show_selection(map_view.selected)
	var s := state
	var beats: Dictionary = map_view.view_config().get("turn_start", {})
	if staged:
		await get_tree().create_timer(float(beats.get("buildings_after", 0.45))).timeout
		if state != s:
			return
	var rise_delay := 0.0
	for e in state.last_round_events:
		if e["kind"] == "built":
			var builder_city = state.get_city(int(e.get("city_id", -1)))
			if builder_city != null and builder_city.owner_id == 0:
				# The finished tile rises out of the map and comes back down new.
				if map_view.play_rise(e["coord"], rise_delay) > 0.0:
					rise_delay += map_view.rise_stagger()
	for e in state.last_round_events:
		if e["kind"] == "merged":
			map_view.play_merge(e["coord"])  # the three tiles turn gold, then the larger building shows
	_queue_battles(state.last_round_events)
	if staged:
		await get_tree().create_timer(float(beats.get("news_after", 0.5))).timeout
		if state != s:
			return
	var news: PackedStringArray = []
	var drilled := 0
	for e in state.last_round_events:
		if e["kind"] == "season":
			var name := data.season_name(str(e["season"]))
			if e["shift"] == "early":
				news.insert(0, "%s came a month early" % name)
			elif e["shift"] == "late":
				news.insert(0, "%s is lasting a month longer" % name)
			else:
				news.insert(0, "%s begins" % name)
			continue
		var city = state.get_city(int(e.get("city_id", -1)))
		var where: String = city.city_name if city != null else ""
		if city != null and city.owner_id != 0 and e["kind"] in ["trained", "built", "merged", "detachment_home", "border"]:
			continue  # another side's city (city states, step 11)
		if e["kind"] == "trained" and e.has("troop_id") and not e.has("unit_id"):
			news.append("%s joined %s's reserve" % [data.unit_name(str(e["type_id"])), where])
		elif e["kind"] == "trained":
			var u = state.get_unit(int(e["unit_id"]))
			if u != null:
				news.append("%s ready in %s" % [data.unit_name(u.type_id), where])
		elif e["kind"] == "built":
			news.append("%s finished for %s" % [data.improvement_name(str(e["improvement"])), where])
		elif e["kind"] == "caravan_arrived" and int(e.get("owner_id", -1)) == 0 and int(e.get("route_id", -1)) < 0:
			var src = state.get_city(int(e.get("from_id", -1)))
			news.append("A caravan brought {%s %s} to %s%s" % [e["good"], UiStyle.num(float(e["amount"])), where, (" from %s" % src.city_name) if src != null else ""])
		elif e["kind"] == "caravan_lost" and int(e.get("owner_id", -1)) == 0:
			news.append("A caravan of {%s %s} from %s was lost with the city it was going to" % [e["good"], UiStyle.num(float(e["amount"])), where])
		elif e["kind"] == "merged":
			var from := data.improvement_name(str(e.get("improvement", ""))).to_lower()
			news.append("Three %ss in %s merged into a %s (output ×%s)" % [from.trim_suffix("s"), where, data.merged_name(str(e["merged"])).to_lower(), UiStyle.num(data.merge_output(str(e["merged"])))])
		elif e["kind"] == "cleared":
			var wood := roundi(float(e.get("gain", {}).get("wood", 0.0)))
			news.append("Forest cleared into %s%s" % [data.terrain_name(str(e["terrain"])).to_lower(), (", +%d wood" % wood) if wood > 0 else ""])
		elif e["kind"] == "reinforced":
			var army = state.get_unit(int(e["army_id"]))
			if army != null and army.owner_id == 0:
				var n := int(e["count"])
				var line := "%d unit%s joined %s" % [n, "" if n == 1 else "s", state.unit_label(army)]
				if int(e.get("waiting", 0)) > 0:
					line += " (%d wait beside it: the army is full)" % int(e["waiting"])
				news.append(line)
		elif e["kind"] == "garrisoned":
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				var line := "%d unit%s stationed at %s" % [int(e["count"]), "" if int(e["count"]) == 1 else "s", camp.camp_name]
				if int(e.get("waiting", 0)) > 0:
					line += " (%d wait beside it: the camp is full)" % int(e["waiting"])
				news.append(line)
		elif e["kind"] == "camp_built":
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				news.append("%s is built" % camp.camp_name)
		elif e["kind"] == "camp_repaired":
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				news.append("%s is repaired" % camp.camp_name)
		elif e["kind"] == "repair_stalled":
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				news.append("Repairs at %s paused: not enough wood" % camp.camp_name)
		elif e["kind"] == "detachment_home":
			news.append("%d unit%s returned to %s's reserve" % [int(e["count"]), "" if int(e["count"]) == 1 else "s", where])
		elif e["kind"] == "march_blocked":
			var mu = state.get_unit(int(e["unit_id"]))
			if mu != null and mu.owner_id == 0:
				news.append("%s found the way blocked and stopped" % state.unit_label(mu))
		elif e["kind"] == "attack_move_gone":
			var mu = state.get_unit(int(e["unit_id"]))
			if mu != null and mu.owner_id == 0:
				news.append("%s's target is gone, so it stopped" % state.unit_label(mu))
		elif e["kind"] == "march_done":
			var mu = state.get_unit(int(e["unit_id"]))
			if mu != null and mu.owner_id == 0:
				news.append("%s arrived" % state.unit_label(mu))
		elif e["kind"] == "general_level":
			var g = state.get_general(int(e["general_id"]))
			if g != null and g.owner_id == 0:
				if g.superior_id >= 0:
					news.append("Lieutenant %s reached level %d" % [g.general_name, int(e["level"])])
				else:
					news.append("%s reached level %d and can lead %d units" % [g.general_name, int(e["level"]), state.army_cap(g)])
		elif e["kind"] == "lieutenant":
			var g = state.get_general(int(e["general_id"]))
			var lt = state.get_general(int(e["lieutenant_id"]))
			if g != null and lt != null and g.owner_id == 0:
				news.append("%s gained a lieutenant, %s (%s)" % [g.general_name, lt.general_name, _bonus_text(lt)])
		elif e["kind"] == "general_pool":
			if int(e["owner_id"]) == 0:
				news.append("%s is ready to be hired as a general" % str(e["name"]))
		elif e["kind"] in ["supply_cut", "supply_restored"]:
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				if e["kind"] == "supply_cut":
					news.insert(0, "%s is cut off from supply: it lives on its store" % camp.camp_name)
				else:
					news.append("%s is back on a supply line" % camp.camp_name)
		elif e["kind"] == "army_starving":
			var su = state.get_unit(int(e["unit_id"]))
			if su != null and su.owner_id == 0:
				news.insert(0, "%s is starving out of supply" % state.unit_label(su))
		elif e["kind"] == "garrison_starving":
			var camp = state.get_camp(int(e["camp_id"]))
			if camp != null and camp.owner_id == 0:
				news.insert(0, "%s's garrison is starving" % camp.camp_name)
		elif e["kind"] == "army_lost":
			if int(e.get("owner_id", -1)) == 0:
				var g = state.get_general(int(e.get("general_id", -1)))
				news.insert(0, "An army starved to nothing%s" % ((": %s went home to %s" % [g.general_name, where]) if g != null and where != "" else ""))
		elif e["kind"] in ["road_done", "road_stalled", "road_blocked"]:
			var ru = state.get_unit(int(e["unit_id"]))
			if ru != null and ru.owner_id == 0:
				var rname := data.unit_name(ru.type_id)
				if e["kind"] == "road_done":
					news.append("%s finished their road" % rname)
				elif e["kind"] == "road_stalled":
					news.append("%s stopped laying road: %s" % [rname, str(e.get("why", ""))])
				else:
					news.append("%s found the road's way blocked and stopped" % rname)
		elif e["kind"] == "border":
			news.append("%s's border took in another tile" % where)
		elif e["kind"] == "tech_done":
			if int(e.get("owner_id", -1)) == 0:
				news.insert(0, "Research done: %s" % Tech.tech_name(state, str(e["tech_id"])))
		elif e["kind"] == "research_idle":
			if int(e.get("owner_id", -1)) == 0:
				news.insert(0, "Pick the next research (press R)")
		elif e["kind"] == "merchant_route_closed":
			if int(e.get("owner_id", -1)) == 0:
				var ra = state.get_city(int(e["from"]))
				var rb = state.get_city(int(e["to"]))
				news.insert(0, "The merchant route %s to %s closed" % [ra.city_name if ra != null else "?", rb.city_name if rb != null else "?"])
		elif e["kind"] == "drilled":
			if city != null and city.owner_id == 0:
				drilled += 1
		else:
			var line := _savage_news(e, where)
			if line == "":
				line = _mercenary_news(e)
			if line == "":
				line = _city_state_news(e)
			if line == "":
				line = _rival_news(e)
			if line != "":
				news.insert(0, line)
	if drilled > 0:
		news.append("%d unit%s rose a rank on the training grounds" % [drilled, "" if drilled == 1 else "s"])
	if not news.is_empty():
		hud.show_message(" · ".join(news))


## A new season: the blurred title card ("Summer, Year 1") while the tiles flip
## over like cards in a ripple, then the season's effect (SeasonFx). With the transition off in
## Options the map flips at once (MapView handles that itself).
func _on_season_changed(season_id: String) -> void:
	map_view.hold_season_change()
	_refresh_round()
	var sub := ""
	match state.season_shift_at(state.round_number):
		"early":
			sub = "%s came a month early" % data.season_name(season_id)
		"late":
			sub = "%s is lasting a month longer" % data.season_name(season_id)
	var tr: Dictionary = MapView.load_view_config().get("season_transition", {})
	var flip_time := float(tr.get("flip_time", 1.6))
	var flip_wait := maxf(float(tr.get("flip_start", 1.0)) - float(tr.get("blur_in", 0.45)), 0.0)
	season_fx.show_season(season_id, true, "%s, Year %d" % [data.season_name(season_id), state.year()], sub,
		func() -> void: map_view.start_season_sweep(flip_wait, flip_time))
	map_view.refresh()
	if map_view.has_selection:
		_show_selection(map_view.selected)


# --- Selection panel ---

## Tile info, city controls and the actions panel for tile `c`.
func _show_selection(c: Vector2i) -> void:
	hud.show_tile(_describe_tile(c))
	var city := state.city_at(c)
	var unit = state.unit_at(c)
	var both := _unit_and_city_at(c)
	if not both:
		_focus_city = false
	var show_city := city != null and city.owner_id == 0 and (not both or _focus_city)

	var notes: PackedStringArray = []
	var actions: Array = []
	var card := {}
	map_view.clear_highlights()
	_route_tile = null
	_attack_tile = null
	map_view.clear_attack_arrow()
	_show_unit_route(unit if unit != null and unit.owner_id == 0 else null)
	if unit != null and unit.owner_id == 0 and not (both and _focus_city):
		selected_unit_id = unit.id
		card = _unit_card(unit)
		var reach: Dictionary = state.reachable(unit)
		map_view.set_highlights(reach.keys(), REACH_COLOR)
		var utype: Dictionary = data.unit_type(unit.type_id)
		var builds := bool(utype.get("builds", false)) or bool(utype.get("builds_water", false))
		if unit.type_id == "detachment":
			_detachment_panel(unit, notes, actions)
		elif unit.job != "":
			actions.append({"id": "stop", "label": "Stop work", "detail": "The work and its cost are lost"})
		elif unit.marching:
			actions.append({"id": "march_stop", "label": "Stop marching", "detail": "stays here and waits for orders"})
		elif unit.moves_left > 0.0:
			notes.append("Right-click a blue tile to move, or a farther tile to march there")
		else:
			notes.append("No moves left. Right-click a tile to march there from next turn")
		if unit.type_id == "army" or unit.type_id == "fleet":
			var targets := state.attack_targets(unit)
			map_view.add_highlights(targets, ATTACK_COLOR)
			if not targets.is_empty():
				notes.append("Red tiles can be attacked: right-click one to see the odds first")
			if unit.type_id == "army":
				_army_panel(unit, notes, actions)
			else:
				_fleet_panel(unit, notes, actions)
		if state.is_transport(unit):
			_transport_panel(unit, notes, actions)
		if Merchants.is_trader(state, unit):
			_trader_panel(unit, notes, actions)
		if bool(data.unit_type(unit.type_id).get("builds_roads", false)):
			_road_actions(unit, notes, actions)
		if bool(data.unit_type(unit.type_id).get("builds_camps", false)) and unit.job == "":
			_camp_builder_actions(unit, actions)
		if data.unit_type(unit.type_id).has("founds_city"):
			var why := state.can_found_city(unit)
			actions.append({"id": "found", "label": "Found city here", "detail": "Uses up the settlers", "enabled": why == "", "why": why})
		if builds and unit.job == "":
			var sites: Array = []
			for t in reach.keys() + [unit.coord]:
				for imp_id in data.improvements:
					if data.unit_builds(unit.type_id, imp_id) and state.improvement_city(0, imp_id, t) != null:
						sites.append(t)
						break
			map_view.add_highlights(sites, BUILD_COLOR)
			if not sites.is_empty():
				notes.append("Green tiles can be built on")
			var clear := state.clearing_for(unit.coord) if bool(utype.get("builds", false)) else {}
			if not clear.is_empty():
				var why := state.can_clear(unit)
				var gain: Dictionary = clear.get("gain", {})
				var rounds := int(clear.get("rounds", 1))
				var detail := _cost_text(clear.get("cost", {}), 0.0, rounds)
				if not gain.is_empty():
					detail += " · gives %d wood, becomes %s" % [roundi(float(gain.get("wood", 0.0))), data.terrain_name(str(clear.get("becomes", ""))).to_lower()]
				actions.append({"id": "clear", "label": str(clear.get("name", "Clear land")), "detail": detail, "enabled": why == "", "why": why,
					"tooltip": "Clears this tile so it can be built on. The engineers do the work themselves, without the city's production."})
			for imp_id in data.improvements:
				if not data.unit_builds(unit.type_id, imp_id):
					continue
				var imp: Dictionary = data.improvement(imp_id)
				var why := state.can_build(unit, imp_id)
				actions.append({"id": "build:" + imp_id, "label": "Build %s" % str(imp.get("name", imp_id)).to_lower(),
					"detail": _cost_text(imp.get("cost", {}), 0.0, state.build_rounds(imp_id, _builder_city(unit, imp_id))), "enabled": why == "", "why": why,
					"group": data.improvement_menu(imp_id), "tooltip": _improvement_tip(imp_id)})
		_wait_actions(unit, actions)
		if both:
			notes.append("Click the tile again for %s" % city.city_name)
	else:
		selected_unit_id = -1
		_road_pick = false
		if not show_city:
			card = _foreign_card(c, notes, actions)
	_update_supply_view()

	if show_city:
		var pages := _city_pages(city)
		_actions = _dress(_page_actions(pages))
		hud.hide_actions()
		var title := city.city_name
		if both:
			title += "  ·  click the tile again for %s" % (state.unit_label(unit) if unit.type_id == "army" else "the " + data.unit_name(unit.type_id).to_lower())
		hud.show_city_screen(title, pages)
		map_view.set_highlights(_border_tiles(city), CITY_COLOR)
		_show_citizen_view(city)
		return
	hud.hide_city_screen()
	_actions = _dress(actions)
	if card.is_empty():
		hud.hide_actions()
		return
	# HUD tweaks Dec 24 (Arlo: "only show the relivent information"): how-to
	# lines go behind the panel's (i) icon; only what is true of this unit now shows.
	var lines: Array = card.get("lines", [])
	var hints: Array = card.get("hints", [])
	for n in notes:
		if is_hint(n):
			hints.append(n)
		else:
			lines.append(n)
	card["lines"] = lines
	card["hints"] = hints
	hud.show_card(card, _actions)


## How-to lines that move behind the unit panel's (i) icon.
const HINT_STARTS := ["Right-click a blue tile", "No moves left", "Red tiles can be attacked", "Green tiles can be built on",
	"Shift+Tab picks", "Reinforcements march on their own", "Bring the army into", "Hire them while",
	"Right-click a green tile to land", "Empty. Move an army next to it"]


static func is_hint(line: String) -> bool:
	for h in HINT_STARTS:
		if line.begins_with(h):
			return true
	return false


## Skip turn and Hold for a unit with nothing to do (Arlo, Dec 17: the end-turn
## button points you to idle units; these tell it to leave one be).
func _wait_actions(unit, actions: Array) -> void:
	if unit.type_id == "detachment" or unit.job != "" or unit.marching or unit.laying_road:
		return
	if unit.holding:
		actions.append({"id": "unhold", "label": "Stop holding", "detail": "End turn will point to it again when it can move"})
		return
	if unit.moves_left > 0.0 and unit.skipped_round != state.round_number:
		actions.append({"id": "skip_turn", "label": "Skip this turn", "detail": "End turn won't point to it until next turn"})
	actions.append({"id": "hold", "label": "Hold here", "detail": "Stays put and End turn stops pointing to it, until you give it an order"})


## Icon and short button name for each action id (unit card and city rows).
## Ids with a ":" look up the part before it; "build:<improvement>" uses the
## improvement's own icon and name. An action's own "icon" / "short" win.
const ACTION_LOOK := {
	"stop": ["stop", "Stop work"], "march_stop": ["halt", "Halt"], "found": ["found", "Found city"],
	"clear": ["clear", "Clear land"], "road_here": ["road", "Road here"], "road_to": ["road_to", "Road to…"],
	"road_stop": ["halt", "Stop road"], "build_camp": ["camp", "Build camp"], "repair_camp": ["repair", "Repair camp"],
	"detach_home": ["home", "Send home"], "pillage": ["pillage", "Pillage road"], "army_disband": ["disband", "Disband"],
	"attack": ["attack", "Attack"], "attack_move": ["attack", "Attack move"], "attack_cancel": ["cancel", "Call off"], "station": ["station", ""],
	"ungarrison": ["take", ""], "army_back": ["home", ""], "army_add": ["add", ""],
	"hire_general": ["general", ""], "form_army": ["army", ""], "reinforce": ["march", ""], "garrison": ["camp", ""],
	"split": ["army", ""], "join": ["add", ""], "appoint": ["general", ""],
	"work": ["population", ""], "unwork": ["population", ""], "buy_border": ["gold", ""], "reassign": ["population", ""],
	"cs_gift": ["gold", ""], "cs_pact": ["market", "Trade pact"], "cs_pact_end": ["disband", "End pact"],
	"skip_turn": ["turns", "Skip turn"], "hold": ["station", "Hold"], "unhold": ["march", "Stop holding"],
	"fleet_join": ["fleet", "Join fleet"], "board": ["board", "Board"], "land": ["march", "Land army"], "open_route": ["route", "Open route"],
	"merc_hire": ["gold", "Hire"], "merc_extend": ["turns", "Extend"], "merc_dismiss": ["disband", "Dismiss"], "bounty": ["gold", ""],
}


## Give each action its icon and short name (see ACTION_LOOK); returns `actions`.
func _dress(actions: Array) -> Array:
	for a in actions:
		var id := str(a.get("id", ""))
		var head := id.get_slice(":", 0)
		var look: Array = ACTION_LOOK.get(head, ["", ""])
		if head == "build":
			var imp := id.get_slice(":", 1)
			look = [imp, data.improvement_name(imp).trim_suffix(" district")]
		elif head == "train":
			look = [id.get_slice(":", 1), ""]
		if not a.has("icon") and str(look[0]) != "":
			a["icon"] = look[0]
		if not a.has("short") and str(look[1]) != "":
			a["short"] = look[1]
	return actions


## The unit card for one of your units (see unit_card.gd): what it is, its
## health and moves, what it is doing, and for armies the general, supply,
## morale and every unit in it.
func _unit_card(unit) -> Dictionary:
	var def: Dictionary = data.unit_type(unit.type_id)
	var card := {"title": state.unit_label(unit), "role": TileArt.unit_role(unit.type_id, def), "icon": unit.type_id,
		"menu_key": unit.type_id}
	var figure := _unit_portrait(unit)
	if figure != null:
		card["portrait"] = figure
	var army: bool = unit.type_id == "army" or unit.type_id == "detachment" or unit.type_id == "fleet" or state.carries_army(unit)
	if unit.type_id != "detachment":
		card["moves"] = [unit.moves_left, state.unit_max_moves(unit)]
		card["moves_tip"] = _moves_tip(unit)
	if unit.job != "":
		var left := state.job_rounds_left(unit)
		var done: float = unit.job_progress
		var total: float = unit.job_work
		var camp = state.camp_near(unit.owner_id, unit.coord) if unit.job == "repair" else null
		if camp != null:
			done = camp.health
			total = camp.max_health
		var label := state.job_label(unit)
		card["subtitle"] = label.substr(0, 1).to_upper() + label.substr(1)
		card["job"] = {"text": "%d turn%s left" % [left, "" if left == 1 else "s"], "done": done, "total": total,
			"tip": "[b]%s[/b]\n{turns %d} left. Stopping now loses the work and its cost." % [card["subtitle"], left]}
	elif unit.attack_moving:
		var n := state.march_rounds_left(unit)
		card["subtitle"] = "Attack move on %s, about %d turn%s away" % [_target_label(unit.attack_to), maxi(n, 1), "" if maxi(n, 1) == 1 else "s"]
	elif unit.marching:
		var n := state.march_rounds_left(unit)
		card["subtitle"] = "Marching, about %d turn%s to go" % [n, "" if n == 1 else "s"]
	elif unit.laying_road:
		card["subtitle"] = "Laying a road to %s" % _tile_short(unit.road_to)
	elif unit.type_id == "detachment":
		card["subtitle"] = "Reinforcements on the march"
	else:
		card["subtitle"] = "Ready for orders" if unit.moves_left > 0.0 else "Done for this turn"
	if army:
		var hp := 0.0
		var top := 0.0
		var troops: Array = []
		var by_type := {}
		for t in unit.troops:
			var mx: float = state.troop_full_health(t)
			hp += t.health
			top += mx
			troops.append({"type": t.type_id, "tier": t.tier, "health": t.health, "max": mx, "label": state.troop_label(t),
				"stats": _unit_tooltip(t.type_id, t.tier, t.rank) + _troop_xp_line(t)})
			var key: String = state.troop_label(t)
			if not by_type.has(key):
				by_type[key] = [0.0, 0.0, 0]
			by_type[key][0] += t.health
			by_type[key][1] += mx
			by_type[key][2] += 1
		card["troops"] = troops
		if top > 0.0:
			card["health"] = [hp, top]
			var lines: PackedStringArray = ["[b]Health[/b]   {health %s / %s}" % [UiStyle.num(hp), UiStyle.num(top)]]
			for key in by_type:
				lines.append("  %d × %s   {health %s / %s}" % [by_type[key][2], key, UiStyle.num(by_type[key][0]), UiStyle.num(by_type[key][1])])
			lines.append("A unit dies at zero [url=term:health]health[/url]. Fed units heal a little every turn; starving ones lose health.")
			card["health_tip"] = "\n".join(lines)
	if unit.type_id == "army":
		var g = state.army_general(unit)
		var chips: Array = []
		var cap: int = unit.troops.size() + state.army_room(unit)
		chips.append({"icon": "army", "text": "%d / %d units" % [unit.troops.size(), cap], "color": "general",
			"tip": "[b]Units[/b]\n%s\n%s can lead up to %d. [url=term:reinforcements]Reinforcements[/url] fill the gaps." % [
				_troop_summary(unit.troops), g.general_name if g != null else "The general", cap]})
		if Mercenaries.is_company(unit) and unit.owner_id == 0:
			chips.append(_contract_chip(unit))
		elif unit.owner_id == 0:
			chips.append(_supply_chip(unit))
		card["morale"] = [unit.morale, MORALE_TOP]
		card["morale_tip"] = "[b]Morale[/b]   {morale %d}   [color=#%s](100 is steady, marked on the bar)[/color]\n%s" % [roundi(unit.morale), UiStyle.ASH.to_html(false), str(UiStyle.glossary().get("morale", {}).get("text", ""))]
		if not unit.troops.is_empty():
			var ranks := 0
			var best := 1
			for t in unit.troops:
				ranks += t.rank
				best = maxi(best, t.rank)
			var avg := roundi(float(ranks) / unit.troops.size())
			card["rank"] = [avg, state.max_rank()]
			card["rank_tip"] = "[b]Rank[/b]   %d of %d on average, best %d\nUnits rise a rank as they gain experience in battle and at training grounds. Each rank makes a unit about %d%% stronger." % [avg, state.max_rank(), best, roundi(float(state.veterancy().get("rank_growth", 0.06)) * 100.0)]
		card["chips"] = chips
		if g != null:
			card["level"] = g.level
			card["level_tip"] = _general_tip(g)
			var chain: Array = state.general_chain(g)
			var led: String = g.general_name
			if chain.size() == 2:
				led += " and lieutenant %s" % chain[1].general_name
			elif chain.size() > 2:
				led += " and %d lieutenants" % (chain.size() - 1)
			if unit.job == "" and not unit.marching:
				card["subtitle"] = "Led by %s · %s" % [led, str(card["subtitle"]).to_lower()]
	elif not army:
		var what := ""
		if def.has("founds_city"):
			what = "Founds a new city. Costs the city that trained it population."
		elif bool(def.get("builds", false)):
			what = "Builds farms, mines and districts for nearby cities, clears land and lays roads."
		elif bool(def.get("builds_water", false)):
			what = "Sails lakes and the sea. Builds docks, fisheries and pearl farms on water next to your cities."
		elif bool(def.get("builds_camps", false)):
			what = "Builds and repairs military camps and lays roads."
		elif bool(def.get("carries_army", false)):
			what = "Carries one army over water. Move an army next to it and press Board; right-click land next to it to put the army ashore."
		elif bool(def.get("trades", false)):
			what = "Take it to another city and open a merchant route: gold every turn, more for far and foreign cities."
		if what != "":
			card["hints"] = [what]
	return card


## Morale's top for the unit panel's bar (unit.gd: 0-200, 100 = steady).
const MORALE_TOP := 200.0


## The unit's own figure from the map art, for the unit panel's portrait (as the
## map draws it: savage bands and companies their figure, fleets their first
## ship, reinforcements their first unit), or null when the atlas has none.
func _unit_portrait(unit) -> Texture2D:
	if map_view == null or map_view.art == null or map_view.atlas == null:
		return null
	var art = map_view.art
	var name: String = art.unit_sprite(unit.type_id, unit.job != "")
	var figure := Savages.band_figure(state, unit)
	if figure == "":
		figure = Mercenaries.company_figure(state, unit)
	if figure != "" and art.unit_sprite(figure) != "":
		name = art.unit_sprite(figure)
	if (unit.type_id == "fleet" or unit.type_id == "detachment") and not unit.troops.is_empty() and art.unit_sprite(unit.troops[0].type_id) != "":
		name = art.unit_sprite(unit.troops[0].type_id)
	if name == "" or not art.sprites.has(name):
		return null
	var tex := AtlasTexture.new()
	tex.atlas = map_view.atlas
	tex.region = art.sprites[name]["rect"]
	return tex


## Hover text for an improvement's build button: what it does, what it gives
## and costs each turn, where it can go, and what three of them become.
func _improvement_tip(imp_id: String) -> String:
	var imp: Dictionary = data.improvement(imp_id)
	var lines: PackedStringArray = []
	if str(imp.get("about", "")) != "":
		lines.append(str(imp["about"]))
	var gives: PackedStringArray = []
	var y: Dictionary = imp.get("yields", {})
	for k in ["food", "wood", "stone", "gold", "research"]:
		if float(y.get(k, 0.0)) != 0.0:
			gives.append("{%s %s}" % [k, UiStyle.num(float(y[k]))])
	if float(imp.get("production", 0.0)) != 0.0:
		gives.append("{production %s}" % UiStyle.num(float(imp["production"])))
	if float(imp.get("morale", 0.0)) != 0.0:
		gives.append("{morale %s}" % UiStyle.signed(float(imp["morale"])))
	if float(imp.get("stamina", 0.0)) != 0.0:
		gives.append("%s stamina" % UiStyle.signed(float(imp["stamina"])))
	if not gives.is_empty():
		lines.append("Gives  %s  a turn%s" % ["  ".join(gives), " while worked" if str(imp.get("kind", "")) != "district" else ""])
	var drill: Dictionary = imp.get("drill", {})
	if not drill.is_empty():
		lines.append("New troops start at rank %d; reserve troops drill up to rank %d" % [int(drill.get("start_rank", 1)), int(drill.get("max_rank", 1))])
	var up: Dictionary = imp.get("upkeep", {})
	if not up.is_empty():
		lines.append("Upkeep  %s  a turn" % _cost_text(up, 0.0, 0))
	var where: PackedStringArray = []
	for t in imp.get("terrains", []):
		where.append(data.terrain_name(str(t)).to_lower())
	if not where.is_empty():
		lines.append("[color=#%s]Goes on %s%s[/color]" % [UiStyle.ASH.to_html(false), ", ".join(where), ", next to the city or its other buildings" if not bool(imp.get("water", false)) else ", next to the city"])
	var m: Dictionary = data.merge_rule(imp_id)
	if not m.is_empty():
		lines.append("[color=#%s]Three %s become a %s (x%s output)[/color]" % [UiStyle.GOLD.to_html(false),
			"in a row" if str(m.get("shape", "")) == "line" else "touching", str(m.get("name", "")), UiStyle.num(float(m.get("output", 1.0)))])
	return "\n".join(lines)


## Tooltip for a unit's moves: how many are left, and for an army which unit sets its speed.
func _moves_tip(unit) -> String:
	var lines: PackedStringArray = ["[b]Moves[/b]   {moves %s / %s}" % [UiStyle.num(unit.moves_left), UiStyle.num(state.unit_max_moves(unit))]]
	if unit.type_id == "army" and not unit.troops.is_empty():
		var slowest := ""
		var speed := INF
		for t in unit.troops:
			var m: float = float(data.unit_type(t.type_id).get("moves", 1.0))
			if m < speed:
				speed = m
				slowest = data.unit_name(t.type_id)
		lines.append("The army moves at its slowest unit's speed: %s, {moves %s}." % [slowest, UiStyle.num(speed)])
	lines.append("Terrain and season change each tile's cost, and [url=term:road]roads[/url] halve it. Right-click past the blue tiles to march over several turns.")
	return "\n".join(lines)


## Every action the city screen offers (all tabs), so number keys can check them.
func _page_actions(pages: Dictionary) -> Array:
	var all: Array = []
	for id in pages:
		for block in pages[id]:
			if block.has("actions"):
				all.append_array(block["actions"])
	return all


## The city an engineer's improvement would serve here, or their nearest city,
## so the build time can be shown before they start.
func _builder_city(unit, imp_id: String):
	var city = state.improvement_city(unit.owner_id, imp_id, unit.coord)
	if city != null:
		return city
	for c in state.cities:
		if c.owner_id == unit.owner_id and (city == null or Hex.distance(c.coord, unit.coord) < Hex.distance(city.coord, unit.coord)):
			city = c
	return city


func _faction_color(faction_id: int) -> Color:
	var f = state.get_faction(faction_id)
	return Color.html(f.color_html) if f != null else Color.WHITE


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if str(a.get("id", "")) == id:
			return a
	return {}


## Train buttons: civilians (Production tab) or, with `combat`, the combat units
## at the highest tier that can be trained now (Military tab).
func _train_actions(city, combat := false) -> Array:
	var actions: Array = []
	for type_id in data.units:
		if data.is_military_unit(type_id) != combat:
			continue
		var t: Dictionary = data.unit_type(type_id)
		var tier: int = state.best_tier(city.owner_id, type_id) if data.is_combat_unit(type_id) else 1
		var why := state.can_train(city, type_id, tier)
		var label := "Train %s" % data.unit_name(type_id)
		if data.is_combat_unit(type_id):
			label += " (tier %d)" % tier
		actions.append({"id": "train:%s:%d" % [type_id, tier], "label": label,
			"detail": _cost_text(state.train_cost(type_id, tier), float(t.get("train_population", 0.0)), state.train_rounds(type_id, city, tier)),
			"enabled": why == "", "why": why, "tooltip": _unit_tooltip(type_id, tier)})
	return actions


## Stats line for a combat unit type, in icons: health, damage, moves, and
## what it beats ("{health 100} · {damage 10} · {moves 2} · beats cavalry").
func _unit_tooltip(type_id: String, tier: int, rank: int = 1) -> String:
	if not data.is_combat_unit(type_id):
		return ""
	var t: Dictionary = data.unit_type(type_id)
	var parts: PackedStringArray = ["{health %s}" % UiStyle.num(state.troop_max_health(type_id, tier, rank)),
		"attack {damage %s}" % UiStyle.num(state.troop_hit(0, type_id, tier, "attacker", rank)),
		"defence {damage %s}" % UiStyle.num(state.troop_hit(0, type_id, tier, "defender", rank)), "{moves %d}" % int(t.get("moves", 1))]
	if str(t.get("counters", "")) != "":
		parts.append("[url=term:counters]beats[/url] %s" % data.unit_name(str(t["counters"])).to_lower())
	if t.has("vs_structures"):
		parts.append("×%s against walls and camps, ×%s against units" % [str(t["vs_structures"]), str(t.get("vs_units", 1.0))])
	return " · ".join(parts)


## Rounds for reinforcements from `city` to reach `army` (marching at their slowest unit's speed).
func _eta(city, army, ids: Array) -> int:  # `army` may also be a camp: only its coord is used
	var moves := INF
	for id in ids:
		var t = state.reserve_troop(city, int(id))
		if t != null:
			moves = minf(moves, float(data.unit_type(t.type_id).get("moves", 1.0)))
	var path: Array = state.find_path(city.coord, army.coord, [city.coord])
	if path.size() <= 2 or moves == INF:
		return 1
	return maxi(1, state.path_rounds(path.slice(0, path.size() - 1), moves))


## "2 × Infantry (tier 1), 1 × Cavalry (tier 1)"
func _troop_summary(troops: Array) -> String:
	var counts := {}
	var order: Array = []
	for t in troops:
		var key := state.troop_label(t)
		if not counts.has(key):
			counts[key] = 0
			order.append(key)
		counts[key] += 1
	var parts: PackedStringArray = []
	for key in order:
		parts.append("%d × %s" % [counts[key], key])
	return ", ".join(parts)


## One troop of each kind (label) in `troops`, in order.
func _first_of_each(troops: Array) -> Array:
	var seen := {}
	var out: Array = []
	for t in troops:
		var key := state.troop_label(t)
		if not seen.has(key):
			seen[key] = true
			out.append(t)
	return out


## Tooltip for a general on the unit card: level, experience and how many units they lead.
func _general_tip(g) -> String:
	var next := state.general_next_xp(g)
	var xp := ("{rank} %d / %d experience to level %d" % [floori(g.xp), roundi(next), g.level + 1]) if next >= 0.0 else "{rank} Highest level"
	var lines: PackedStringArray = ["[b]%s[/b], level %d" % [g.general_name, g.level], xp,
		"Leads up to %d units. %s" % [state.army_cap(g), _bonus_text(g)]]
	var chain: Array = state.general_chain(g)
	if chain.size() > 1:
		lines.append("[b][url=term:lieutenant]Lieutenants[/url][/b]")
		for i in range(1, chain.size()):
			var m = chain[i]
			lines.append("  %s, level %d: %s" % [m.general_name, m.level, _bonus_text(m)])
		var total := _chain_bonus_text(chain)
		if total != "":
			lines.append("Together: %s" % total)
	var place = state.open_lieutenant_place(g)
	if place != null:
		lines.append("%s has room for a lieutenant: appoint a general waiting in a nearby city, or join another army." % place.general_name)
	elif g.lieutenant_id < 0 and g.level < state.lieutenant_level():
		lines.append("Gains a lieutenant at level %d." % state.lieutenant_level())
	lines.append(str(UiStyle.glossary().get("general", {}).get("text", "")))
	return "\n".join(lines)


## "+12% cavalry hits" for one general's bonus.
func _bonus_text(g) -> String:
	return _bonus_amount_text(g.bonus_id, state.general_bonus(g))


func _bonus_amount_text(bonus_id: String, amount: float) -> String:
	var info: Dictionary = state.bonus_info(bonus_id)
	var pct := roundi(amount * 100.0)
	match str(info.get("applies", "")):
		"unit":
			return "+%d%% %s hits" % [pct, str(info.get("name", bonus_id)).to_lower()]
		"assault":
			return "+%d%% hits attacking cities and camps" % pct
		"defence":
			return "+%d%% hits when attacked" % pct
		"morale":
			return "%d%% smaller morale losses after battles, bigger gains" % pct
	return ""


## The chain's bonuses added up, by type, or "" when it has only one type.
func _chain_bonus_text(chain: Array) -> String:
	var sums := {}
	for m in chain:
		sums[m.bonus_id] = float(sums.get(m.bonus_id, 0.0)) + state.general_bonus(m)
	var parts: PackedStringArray = []
	for id in sums:
		parts.append(_bonus_amount_text(id, float(sums[id])))
	return ", ".join(parts)


## The unit's battle experience, for its tooltip (build step 8).
## Step 13: XP raises the rank (1-12), each rank x%s health and damage.
func _troop_xp_line(t) -> String:
	var need := state.troop_next_xp(t)
	var mult := "×%s" % UiStyle.num(state.rank_multiplier(t.rank))
	if need < 0.0:
		return "\n{rank} Rank %d (top rank, %s health and damage)" % [t.rank, mult]
	return "\n{rank} Rank %d (%s health and damage) · %d / %d [url=term:rank]experience[/url] to rank %d" % [t.rank, mult, floori(t.xp), roundi(need), t.rank + 1]


## "Aldric Vane · level 2 (9 / 20 XP) · leads up to 3"
func _general_line(g) -> String:
	var next := state.general_next_xp(g)
	var xp := ("%d / %d XP" % [floori(g.xp), roundi(next)]) if next >= 0.0 else "max level"
	var line := "%s · level %d (%s) · leads up to %d · %s" % [g.general_name, g.level, xp, state.army_cap(g), _bonus_text(g)]
	var chain: Array = state.general_chain(g)
	if chain.size() > 1:
		line += " · with %s" % ", ".join(chain.slice(1).map(func(m) -> String: return m.general_name))
	return line


## Engineers and combat engineers: roads (build step 6). One tile where they
## stand, or a road order to a tile they lay turn by turn.
func _road_actions(u, notes: PackedStringArray, actions: Array) -> void:
	if u.laying_road:
		var left: int = state.road_tiles_needed(u, state.road_path(u, u.road_to))
		notes.append("Laying a road to %s: %d tile%s still to lay" % [_tile_short(u.road_to), left, "" if left == 1 else "s"])
		actions.append({"id": "road_stop", "label": "Stop the road", "detail": "road laid so far stays"})
		return
	if u.job != "":
		return
	var why := state.can_build_road(u)
	actions.append({"id": "road_here", "label": "Lay road here",
		"detail": _cost_text(state.road_cost(0), 0.0, state.road_rounds()) + " · carries supply, halves moving cost",
		"enabled": why == "", "why": why})
	actions.append({"id": "road_to", "label": "Lay a road to...",
		"detail": "pick a tile: they lay it tile by tile, %s each" % _cost_text(state.road_cost(0), 0.0, 0)})
	if _road_pick:
		notes.append("Pick where the road goes: right-click a tile. Esc cancels")


## Where the army eats this turn.
func _supply_note(army) -> String:
	var src: Dictionary = state.supply_source(army.owner_id, army.coord)
	var food := "{food %d} a turn" % roundi(state.data.supply.get("food_per_unit", 1.0) * army.troops.size())
	match str(src["kind"]):
		"city":
			return "Supplied by %s (%s)" % [state.get_city(int(src["city_id"])).city_name, food]
		"camp":
			return "Supplied by %s along the roads (%s)" % [state.get_camp(int(src["camp_id"])).camp_name, food]
		"store":
			var camp = state.get_camp(int(src["camp_id"]))
			var t := Supply.store_turns(state, camp)
			return "Eating %s's store: it is cut off, about {turns %d} of food left (%s)" % [camp.camp_name, t, food]
	var starving := " (starving for {turns %d})" % army.starving_rounds if army.starving_rounds > 0 else ""
	return "Out of supply%s: each turn here it loses {morale} morale and {health} health. Go back inside the green zone." % starving


## The supply chip on an army's card: a word, a colour and the full note.
func _supply_chip(army) -> Dictionary:
	var src: Dictionary = state.supply_source(army.owner_id, army.coord)
	var tip := "[b]Supply[/b]\n%s\nPress L to see the [url=term:supply]supply[/url] zone." % _supply_note(army)
	match str(src["kind"]):
		"city", "camp":
			return {"icon": "supply", "text": "Supplied", "color": "supply", "tip": tip}
		"store":
			var t := Supply.store_turns(state, state.get_camp(int(src["camp_id"])))
			return {"icon": "supply", "text": "Store, %d turn%s" % [t, "" if t == 1 else "s"], "color": UiStyle.WARN, "tip": tip}
	return {"icon": "supply", "text": "Starving" if army.starving_rounds > 0 else "Out of supply", "color": UiStyle.BAD, "tip": tip}


## Combat engineers: build a camp here, or repair one on or next to this tile.
func _camp_builder_actions(u, actions: Array) -> void:
	var why := state.can_build_camp(u)
	actions.append({"id": "build_camp", "label": "Build a camp here", "group": "military",
		"tooltip": "A [url=term:camp]military camp[/url]: holds a garrison away from your cities, keeps a small food store and passes [url=term:supply]supply[/url] on along roads.",
		"detail": _cost_text(data.camps.get("cost", {}), 0.0, int(data.camps.get("build_rounds", 4))) + " · holds %d units" % int(data.camps.get("garrison_cap", 6)),
		"enabled": why == "", "why": why})
	var camp = state.camp_near(u.owner_id, u.coord)
	if camp != null:
		var rwhy := state.can_repair_camp(u)
		actions.append({"id": "repair_camp", "label": "Repair %s" % camp.camp_name, "group": "military",
			"detail": "health %d / %d · %s a turn, +%d health a turn" % [roundi(camp.health), roundi(camp.max_health),
				_cost_text(data.camps.get("repair_cost", {}), 0.0, 0), int(data.camps.get("repair_per_round", 50))],
			"enabled": rwhy == "", "why": rwhy})


## Selected reinforcements: where they are going, their route and a recall button.
func _detachment_panel(d, notes: PackedStringArray, actions: Array) -> void:
	var path: Array = state.detachment_path(d)
	map_view.set_highlights(path.slice(1), ROUTE_COLOR)
	var rounds := state.detachment_rounds_left(d)
	var when := "at the end of this turn" if rounds <= 1 else "in about %d turns" % rounds
	var army = state.get_unit(d.target_id)
	var camp = state.get_camp(d.target_camp_id) if army == null else null
	if path.is_empty():
		notes.append("No route right now: they wait here")
	elif army != null and state.army_room(army) <= 0 and Hex.distance(d.coord, army.coord) <= 1:
		notes.append("The army is full, so they wait beside it until there is room")
	elif camp != null and state.garrison_room(camp) <= 0 and Hex.distance(d.coord, camp.coord) <= 1:
		notes.append("The camp is full, so they wait beside it until there is room")
	elif army != null:
		notes.append("They reach the army %s. The gold line shows the route." % when)
	elif camp != null:
		notes.append("They reach %s %s. The gold line shows the route." % [camp.camp_name, when])
	else:
		notes.append("They reach home %s." % when)
	notes.append("Reinforcements march on their own at the end of each turn and can't fight")
	if army != null or camp != null:
		actions.append({"id": "detach_home", "label": "Send them home", "detail": "back to the reserve they came from"})


## The selected army: its general, units and swaps with a nearby city.
func _army_panel(army, notes: PackedStringArray, actions: Array) -> void:
	var g = state.army_general(army)
	notes.append("Shift+Tab picks your next army")
	var last := _last_battle(army)
	if not last.is_empty():
		notes.append("This turn: " + _battle_text(last))
	var tile = state.map.get_tile(army.coord)
	if tile != null and tile.road_owner >= 0 and tile.road_owner != army.owner_id:
		var pwhy := state.can_pillage(army)
		actions.append({"id": "pillage", "label": "Pillage the road", "detail": "tears up the enemy road here, uses the rest of the turn",
			"enabled": pwhy == "", "why": pwhy})
	if Mercenaries.is_company(army):
		_company_panel(army, notes, actions)
		return
	var camp = state.camp_near(army.owner_id, army.coord)
	if camp != null:
		notes.append("%s: %d / %d stationed%s" % [camp.camp_name, camp.garrison.size(), state.garrison_cap(camp),
			(": " + _troop_summary(camp.garrison)) if not camp.garrison.is_empty() else ""])
		for t in _first_of_each(army.troops):
			var why := state.can_station(army, t.id)
			actions.append({"id": "station:%d" % t.id, "label": "Station one %s" % state.troop_label(t), "short": "Station %s" % data.unit_name(t.type_id),
				"detail": "leave it at %s" % camp.camp_name, "enabled": why == "", "why": why})
		for t in _first_of_each(camp.garrison):
			var why := state.can_take_from_garrison(army, t.id)
			actions.append({"id": "ungarrison:%d" % t.id, "label": "Take one %s" % state.troop_label(t), "short": "Take %s" % data.unit_name(t.type_id), "icon": t.type_id,
				"detail": "from %s" % camp.camp_name, "enabled": why == "", "why": why})
	_command_actions(army, notes, actions)
	for tr in state.board_targets(army):
		var bwhy := state.can_board(army, tr)
		actions.append({"id": "board:%d" % tr.id, "label": "Board the transport", "short": "Board",
			"detail": "the army goes aboard and sails with it; it lands next to the transport later", "enabled": bwhy == "", "why": bwhy})
	var city = state.army_city(army)
	if city == null:
		if camp == null:
			notes.append("Bring the army into or next to one of your cities or camps to add or leave units")
		return
	if g != null and state.open_lieutenant_place(g) != null:
		for w in state.generals_in(city):
			var awhy := state.can_appoint_lieutenant(army, w.id)
			actions.append({"id": "appoint:%d" % w.id, "label": "Appoint %s as lieutenant" % w.general_name, "short": "Appoint %s" % w.general_name,
				"detail": "%s, level %d, joins the chain: %s" % [w.general_name, w.level, _bonus_text(w)], "enabled": awhy == "", "why": awhy})
	for t in _first_of_each(army.troops):
		var why := state.can_return_to_reserve(army, t.id)
		actions.append({"id": "army_back:%d" % t.id, "label": "Send one %s back" % state.troop_label(t), "short": "Return %s" % data.unit_name(t.type_id),
			"detail": "to %s's reserve" % city.city_name, "enabled": why == "", "why": why})
	for t in _first_of_each(city.reserve):
		var why := state.can_add_to_army(army, t.id)
		actions.append({"id": "army_add:%d" % t.id, "label": "Add one %s" % state.troop_label(t), "short": "Add %s" % data.unit_name(t.type_id), "icon": t.type_id,
			"detail": "from %s's reserve" % city.city_name, "enabled": why == "", "why": why, "tooltip": _unit_tooltip(t.type_id, t.tier)})
	var why := state.can_disband_army(army)
	actions.append({"id": "army_disband", "label": "Disband the army",
		"detail": "units go to %s's reserve, %s waits there" % [city.city_name, g.general_name if g != null else "the general"], "enabled": why == "", "why": why})


## Build step 13: a war fleet's card actions: join a fleet next to it.
func _fleet_panel(fleet, notes: PackedStringArray, actions: Array) -> void:
	notes.append("%d / %d ships. Fleets fight other ships at sea; armies on land can't reach them." % [fleet.troops.size(), data.fleet_max_ships()])
	var last := _last_battle(fleet)
	if not last.is_empty():
		notes.append("This turn: " + _battle_text(last))
	for other in state.fleet_join_targets(fleet):
		var why := state.can_join_fleet(fleet, other)
		actions.append({"id": "fleet_join:%d" % other.id, "label": "Join %s" % state.unit_label(other), "short": "Join fleet",
			"detail": "these ships sail with it from now on", "enabled": why == "", "why": why})


## Build step 13: a transport's card: what it carries and the Land button.
func _transport_panel(tr, notes: PackedStringArray, actions: Array) -> void:
	if not state.carries_army(tr):
		notes.append("Empty. Move an army next to it and press Board on the army's card")
		return
	var spots: Array = state.landing_tiles(tr)
	notes.append("Carrying %s" % _troop_summary(tr.troops))
	if not spots.is_empty():
		map_view.add_highlights(spots, BUILD_COLOR)
		notes.append("Right-click a green tile to land the army there")
	actions.append({"id": "land", "label": "Land the army", "short": "Land army",
		"detail": "on the first free shore tile; the army can move again next turn",
		"enabled": not spots.is_empty(), "why": "" if not spots.is_empty() else "No free open land next to the transport"})


## Build step 13: a trade cart's or trade ship's card: open a merchant route.
func _trader_panel(u, notes: PackedStringArray, actions: Array) -> void:
	var why := Merchants.can_open(state, u)
	var detail := ""
	var home = state.get_city(u.home_city_id)
	var to = Merchants.partner_for(state, u)
	if home != null and to != null:
		detail = "%s to %s: {gold %s} a turn" % [home.city_name, to.city_name, UiStyle.num(Merchants.route_gold(state, u.owner_id, home, to, float(data.unit_type(u.type_id).get("route_gold", 1.0))))]
	notes.append("Merchant routes %d / %d. Home city: %s" % [Merchants.routes_of(state, u.owner_id).size(), Merchants.cap(state, u.owner_id), home.city_name if home != null else "none"])
	actions.append({"id": "open_route", "label": "Open a merchant route", "short": "Open route", "detail": detail if detail != "" else "uses up the unit",
		"enabled": why == "", "why": why})


func _land_army(tr, at: Vector2i) -> void:
	var army = state.land_army(tr, at)
	if army == null:
		hud.show_message(state.can_land(tr, at))
		return
	hud.show_message("%s is ashore. It can move again next turn" % state.unit_label(army))
	map_view.refresh()
	_select(army.coord, false)


## Build step 13: the research screen's contents.
func _research_info() -> Dictionary:
	var f := state.get_faction(0)
	var rate: Dictionary = Tech.research_rate(state, 0)
	var header := "{research %s} a turn" % UiStyle.num(float(rate["total"]))
	if f.researching != "":
		var left := Tech.turns_left(state, f)
		header += "  ·  Researching [b]%s[/b]: %s / %s%s" % [Tech.tech_name(state, f.researching), UiStyle.num(f.research_progress),
			UiStyle.num(Tech.cost(state, f.researching)), ("  ·  {turns %d}" % left) if left > 0 else ""]
	else:
		header += "  ·  [color=#%s]Pick what to research next.[/color]" % UiStyle.WARN.to_html(false)
		if f.research_progress > 0.5:
			header += " {research %s} waits to be spent." % UiStyle.num(f.research_progress)
	header += "\nAcademies make most research; three side by side merge into a university. Each line opens tier by tier, and every tech can be learned in the end."
	var columns: Array = []
	for line in Tech.line_ids(state):
		var tiers: Array = []
		for tier in range(1, Tech.max_tier(state, line) + 1):
			var row: Array = []
			for id in Tech.techs_at(state, line, tier):
				var st := "locked"
				if Tech.has(f, id):
					st = "known"
				elif f.researching == id:
					st = "current"
				elif Tech.is_open(state, f, id):
					st = "open"
				var cost := Tech.cost(state, id)
				var unlocks: Dictionary = Tech.unlocks(state, id)
				var names: PackedStringArray = []
				for u in unlocks["units"]:
					names.append(data.unit_name(str(u)))
				for imp in unlocks["improvements"]:
					names.append(data.improvement_name(str(imp)))
				var turns := -1
				if float(rate["total"]) > 0.0:
					turns = maxi(1, ceili((cost - (f.research_progress if st == "current" else 0.0)) / float(rate["total"])))
				row.append({"id": id, "name": Tech.tech_name(state, id), "text": str(Tech.info(state, id).get("text", "")),
					"state": st, "why": Tech.why_locked(state, f, id), "cost": cost, "turns": turns,
					"progress": (f.research_progress / cost) if st == "current" else 0.0,
					"unlocks": ("Unlocks: " + ", ".join(names)) if not names.is_empty() else ""})
			tiers.append(row)
		var ldoc: Dictionary = data.techs.get("lines", {}).get(line, {})
		columns.append({"id": line, "name": Tech.line_name(state, line), "text": str(ldoc.get("text", "")), "tiers": tiers})
	return {"header": header, "columns": columns}


func _toggle_research() -> void:
	if state == null:
		return
	if hud.research_open():
		hud.hide_research()
		return
	hud.show_research(_research_info())


func _on_tech_picked(tech_id: String) -> void:
	if Tech.set_research(state, state.get_faction(0), tech_id):
		hud.show_message("Researching %s" % Tech.tech_name(state, tech_id))
	hud.show_research(_research_info())
	_update_research_button()


func _update_research_button() -> void:
	var f := state.get_faction(0)
	if f == null:
		return
	var rate := float(Tech.research_rate(state, 0)["total"])
	var label := "Research  [R]"
	var tip := "[b]Research[/b]   [R]   {research %s} a turn\n" % UiStyle.num(rate)
	if f.researching != "":
		var left := Tech.turns_left(state, f)
		label = "%s  ·  %s" % [Tech.tech_name(state, f.researching), ("{turns %d}" % left) if left > 0 else "no research coming in"]
		tip += "Researching %s: %s / %s.\n" % [Tech.tech_name(state, f.researching), UiStyle.num(f.research_progress), UiStyle.num(Tech.cost(state, f.researching))]
	else:
		tip += "Nothing picked: press R to choose.\n"
	tip += "%d of %d techs known. Academies make most [url=term:research]research[/url]." % [f.techs.size(), Tech.all_techs(state).size()]
	var needs_pick: bool = f.researching == "" and not Tech.open_techs(state, f).is_empty()
	var done: float = (f.research_progress / Tech.cost(state, f.researching)) if f.researching != "" else 0.0
	hud.show_research_status(UiStyle.plain(label), tip, needs_pick, done)


## Build step 10: a hired mercenary company's contract as a card chip.
func _contract_chip(u) -> Dictionary:
	var n: int = u.contract_rounds
	var tip := "[b][url=term:contract]Contract[/url][/b]\n%d turn%s left. They take {gold %s} a turn at the end of every turn and live off their pay, not your [url=term:supply]supply[/url]." % [
		n, "" if n == 1 else "s", UiStyle.num(Mercenaries.upkeep(state, u))]
	return {"icon": "turns", "text": "%d turn%s" % [n, "" if n == 1 else "s"], "color": UiStyle.WARN if n <= 2 else UiStyle.color_of("gold"), "tip": tip}


## A hired company's own orders: extend the contract or dismiss them.
func _company_panel(u, notes: PackedStringArray, actions: Array) -> void:
	notes.append("Hired %s: they fight for you but keep to their own company, so units can't move in or out." % ("rebels" if u.merc_kind == "rebels" else "mercenaries"))
	var why := Mercenaries.can_extend(state, u)
	actions.append({"id": "merc_extend", "label": "Extend the contract", "short": "Extend",
		"detail": "%d gold for %d more turns" % [roundi(Mercenaries.extend_price(state, u)), int(data.mercenaries.get("hire", {}).get("extend_rounds", 12))],
		"enabled": why == "", "why": why})
	actions.append({"id": "merc_dismiss", "label": "Dismiss the company", "short": "Dismiss",
		"detail": "they leave at once and go back to hunting bounties"})


## Bounty buttons for one target: one per bounties.json post_amounts.
func _bounty_actions(kind: String, target_id: int, what: String, actions: Array) -> void:
	var open := Bounties.find(state, kind, target_id)
	for amount in data.bounties.get("post_amounts", [25, 100]):
		var a := float(amount)
		var why := Bounties.can_post(state, 0, kind, target_id, a)
		var label := ("Add %d gold to the bounty on %s" if not open.is_empty() else "Put a %d gold bounty on %s") % [roundi(a), what]
		actions.append({"id": "bounty:%s:%d:%d" % [kind, target_id, roundi(a)], "label": label, "short": "+%d on %s" % [roundi(a), {"general": "general", "city": "city"}.get(kind, what.get_slice(" ", 0))],
			"detail": ("pot %d gold" % roundi(float(open["pot"]))) if not open.is_empty() else "paid to whoever kills its units", "enabled": why == "", "why": why})


## One line about an open bounty: target, pot and who put the gold in.
func _bounty_line(b: Dictionary) -> String:
	var funders: Array = []
	for k in b["funders"]:
		var f = state.get_faction(int(k))
		funders.append("you" if int(k) == 0 else (f.faction_name if f != null else "?"))
	var what := {"faction": "", "general": "general ", "city": "city of "}
	return "%s%s  {gold %d}  ·  from %s" % [what.get(str(b["kind"]), ""), Bounties.bounty_name(state, b), roundi(float(b["pot"])), ", ".join(funders)]


## Card for something that isn't yours: another side's army (a free company
## can be hired here) or city, with bounty buttons. {} for anything else.
func _foreign_card(c: Vector2i, notes: PackedStringArray, actions: Array) -> Dictionary:
	var unit = state.unit_at(c)
	var city = state.city_at(c)
	if unit != null and unit.owner_id != 0 and unit.type_id == "army":
		var card := _unit_card(unit)
		card.erase("moves")
		var f = state.get_faction(unit.owner_id)
		var g = state.army_general(unit)
		if f != null and f.is_city_state:
			card["subtitle"] = "%s's warden · %s" % [f.faction_name, CityStates.kind_name(state, f).to_lower()]
			_city_state_actions(f, notes, actions)
		elif Mercenaries.is_free(state, unit):
			card["subtitle"] = "Free company · for hire"
			var price := Mercenaries.hire_price(state, unit)
			var why := Mercenaries.can_hire(state, 0, unit)
			var turns := int(data.mercenaries.get("hire", {}).get("contract_rounds", 12))
			actions.append({"id": "merc_hire:%d" % unit.id, "label": "Hire the %s" % unit.merc_name, "short": "Hire",
				"detail": "%d gold now, then %s gold a turn for %d turns" % [roundi(price), UiStyle.num(Mercenaries.upkeep(state, unit)), turns],
				"enabled": why == "", "why": why})
			notes.append("Hire them while they stand within %d tiles of your city or army. They hunt [url=term:bounty]bounties[/url] while free." % int(data.mercenaries.get("hire", {}).get("range", 3)))
		elif Mercenaries.is_hired(state, unit):
			card["subtitle"] = "Mercenaries hired by %s" % (f.faction_name if f != null else "another side")
		elif f != null and f.is_rival:
			card["subtitle"] = "%s · [url=term:rival]rival[/url] · %s" % [f.faction_name, _rival_standing(f)]
		else:
			card["subtitle"] = f.faction_name if f != null else "Enemy"
		if g != null:
			_bounty_actions("general", g.id, g.general_name, actions)
		if f != null and not f.is_mercenary:
			_bounty_actions("faction", f.id, f.faction_name, actions)
		var open := Bounties.find(state, "general", g.id) if g != null else {}
		if not open.is_empty():
			notes.append("Bounty: " + _bounty_line(open))
		return card
	if city != null and city.owner_id != 0:
		var f = state.get_faction(city.owner_id)
		var card := {"title": city.city_name, "role": "civilian", "icon": "walls", "subtitle": f.faction_name if f != null else "Enemy city"}
		if f != null and f.is_city_state:
			card["subtitle"] = "%s · [url=term:city state]city state[/url]" % CityStates.kind_name(state, f)
			var army = CityStates.warden_army(state, f)
			card["lines"] = ["{population %s}  ·  defenders: %s%s" % [UiStyle.num(city.population),
				_troop_summary(city.reserve) if not city.reserve.is_empty() else "none",
				("  ·  its warden is out with %d" % army.troops.size()) if army != null else ""]]
			_city_state_actions(f, notes, actions)
		elif f != null and f.is_rival:
			card["subtitle"] = "%s · [url=term:rival]rival[/url] · %s" % [f.faction_name, _rival_standing(f)]
			card["lines"] = ["{population %s}  ·  defenders: %s" % [UiStyle.num(city.population),
				_troop_summary(city.reserve) if not city.reserve.is_empty() else "none"]]
			if not Rivals.at_war(state, f):
				notes.append("Attacking %s before turn %d starts their war at once." % [f.faction_name, Rivals.war_round(state, f)])
		_bounty_actions("city", city.id, city.city_name, actions)
		if f != null:
			_bounty_actions("faction", f.id, f.faction_name, actions)
		var open := Bounties.find(state, "city", city.id)
		if not open.is_empty():
			notes.append("Bounty: " + _bounty_line(open))
		return card
	return {}


## Build step 11: attitude, gift and trade pact for a city state's card.
func _city_state_actions(f, notes: PackedStringArray, actions: Array) -> void:
	var a := CityStates.attitude(state, f, 0)
	notes.append("[url=term:attitude]Attitude[/url] toward you: %s (%d)%s" % [CityStates.standing(state, a), roundi(a),
		"  ·  hostile: it attacks your pieces near it" if CityStates.is_hostile(state, f, 0) else ""])
	var per := float(data.city_states.get("attitude", {}).get("gift_per_gold", 0.4))
	for amount in CityStates.gift_amounts(state):
		var g := float(amount)
		var why := CityStates.can_gift(state, 0, f, g)
		actions.append({"id": "cs_gift:%d:%d" % [f.id, roundi(g)], "label": "Give %s %d gold" % [f.faction_name, roundi(g)], "short": "Gift %d" % roundi(g),
			"detail": "attitude +%d" % roundi(g * per), "enabled": why == "", "why": why})
	var pact: Dictionary = data.city_states.get("pact", {})
	if CityStates.has_pact(f, 0):
		notes.append("[url=term:trade pact]Trade pact[/url]: {gold %d} and {food %d} a turn for you" % [int(pact.get("gold_to_you", 3)), int(pact.get("food_to_you", 2))])
		actions.append({"id": "cs_pact_end:%d" % f.id, "label": "End the trade pact with %s" % f.faction_name, "detail": "no more gold and food from them"})
	else:
		var why := CityStates.can_sign_pact(state, 0, f)
		actions.append({"id": "cs_pact:%d" % f.id, "label": "Sign a trade pact with %s" % f.faction_name,
			"detail": "{gold %d} and {food %d} a turn for you, attitude +%d a turn" % [int(pact.get("gold_to_you", 3)), int(pact.get("food_to_you", 2)), int(data.city_states.get("attitude", {}).get("pact_per_round", 1))],
			"enabled": why == "", "why": why})


## What an action just did to city states' attitude toward you, as " · ..." (or "").
func _mood_text(since: int) -> String:
	var parts: PackedStringArray = []
	for i in range(since, state.last_round_events.size()):
		var e: Dictionary = state.last_round_events[i]
		if e["kind"] == "city_state_mood" and int(e["other_id"]) == 0:
			var f = state.get_faction(int(e["faction_id"]))
			parts.append("%s attitude %+d" % [f.faction_name, roundi(float(e["amount"]))])
	return (" · " + ", ".join(parts)) if not parts.is_empty() else ""


## A line of news about city states that touches the player, or "".
func _city_state_news(e: Dictionary) -> String:
	var f = state.get_faction(int(e.get("faction_id", -1)))
	if f == null or not f.is_city_state:
		return ""
	match str(e["kind"]):
		"city_state_standing":
			if int(e["other_id"]) == 0:
				return "%s is now %s toward you" % [f.faction_name, str(e["standing"]).to_lower()]
		"city_state_mood":
			if int(e["other_id"]) == 0 and str(e["why"]) in ["defended", "lair"]:
				return "%s is grateful you %s (attitude %+d)" % [f.faction_name, "beat the raiders near them" if str(e["why"]) == "defended" else "cleared a lair near them", roundi(float(e["amount"]))]
		"pact_ended":
			if int(e["other_id"]) == 0:
				match str(e["why"]):
					"mood":
						return "%s ended your trade pact: they no longer think well enough of you" % f.faction_name
					"range":
						return "Your trade pact with %s ended: none of your cities is near enough" % f.faction_name
					"fallen":
						return "Your trade pact with %s ended: the city fell" % f.faction_name
		"city_state_bounty":
			if int(e["other_id"]) == 0:
				return "%s put %d gold on your head" % [f.faction_name, roundi(float(e["amount"]))]
		"city_state_attack":
			var r: Dictionary = e["report"]
			if int(r["defender_owner"]) != 0:
				return ""
			if r.has("taken") and not r.has("exchanges"):
				return "%s's warden caught and killed your %s" % [f.faction_name, str(r["taken"]).to_lower()]
			if r["winner"] == "attacker":
				return "%s's warden beat %s" % [f.faction_name, str(r.get("defender_name", "your army"))]
			return "%s's warden attacked %s and was beaten back" % [f.faction_name, str(r.get("defender_name", "your army"))]
	return ""


## Build step 12: a line of news about the rival kingdoms, or "".
func _rival_news(e: Dictionary) -> String:
	var f = state.get_faction(int(e.get("faction_id", -1)))
	if f == null or not f.is_rival:
		return ""
	match str(e["kind"]):
		"rival_war":
			if int(e.get("provoked_by", -1)) == 0:
				return "%s are at war with you: you attacked them" % f.faction_name
			return "The %s's peace is over: they are at war with you, the other kingdoms and the city states" % f.faction_name
		"rival_city":
			var c = state.get_city(int(e.get("city_id", -1)))
			var near = _nearest_own_city(c.coord) if c != null else null
			if c != null and near != null and Hex.distance(c.coord, near.coord) <= 16:
				return "%s founded %s, %d tiles from %s" % [f.faction_name, c.city_name, Hex.distance(c.coord, near.coord), near.city_name]
		"rival_attack":
			var r: Dictionary = e["report"]
			if int(r.get("defender_owner", -1)) != 0:
				return ""
			var foe := str(r.get("defender_name", "your army"))
			if r.get("captured", false):
				return "%s took %s!" % [f.faction_name, foe]
			if r.has("taken") and not r.has("exchanges"):
				return "%s caught and killed your %s" % [f.faction_name, str(r["taken"]).to_lower()]
			if r["winner"] == "attacker":
				return "%s beat %s" % [f.faction_name, foe]
			return "%s attacked %s and were beaten back" % [f.faction_name, foe]
		"rival_bounty":
			if int(e.get("other_id", -1)) == 0:
				return "%s put %d gold on your head for taking their city" % [f.faction_name, roundi(float(e["amount"]))]
		"rival_fallen":
			return "%s have fallen: their last city is gone" % f.faction_name
	return ""


## The player's city nearest to `c` (null when there is none).
func _nearest_own_city(c: Vector2i):
	var best = null
	for city in state.cities:
		if city.owner_id == 0 and (best == null or Hex.distance(city.coord, c) < Hex.distance(best.coord, c)):
			best = city
	return best


## What an action just did with the rivals, as " · ..." (or ""): a war it
## started, a bounty for a city taken.
func _rival_text(since: int) -> String:
	var parts: PackedStringArray = []
	for i in range(since, state.last_round_events.size()):
		var e: Dictionary = state.last_round_events[i]
		if e["kind"] in ["rival_war", "rival_bounty"]:
			var line := _rival_news(e)
			if line != "":
				parts.append(line)
	return (" · " + " · ".join(parts)) if not parts.is_empty() else ""


## Build step 12: "at war with you" or "at peace until turn N", for cards.
func _rival_standing(f) -> String:
	if Rivals.at_war(state, f):
		return "at war"
	return "at peace until turn %d" % Rivals.war_round(state, f)


## The Military tab: generals, the reserve and combat-unit training.
func _military_page(city) -> Array:
	var page: Array = [{"heading": "Reserve (%d)" % city.reserve.size()}]
	if city.reserve.is_empty():
		page.append({"text": "No combat units here. Units you train wait in the reserve and defend the city until a general leads them out."})
	else:
		var counts := {}
		var order: Array = []
		for t in city.reserve:
			var key := state.troop_label(t)
			if not counts.has(key):
				counts[key] = [0, 0.0, 0.0]
				order.append(key)
			counts[key][0] += 1
			counts[key][1] += t.health
			counts[key][2] += state.troop_full_health(t)
		var lines: PackedStringArray = []
		for key in order:
			var c: Array = counts[key]
			lines.append("%d × %s   {health %d / %d}" % [c[0], key, roundi(c[1]), roundi(c[2])])
		lines.append("They defend %s if it is attacked." % city.city_name)
		page.append({"text": "\n".join(lines)})
	page.append({"heading": "Generals"})
	var waiting: Array = state.generals_in(city)
	var gen_actions: Array = []
	if waiting.is_empty():
		page.append({"text": "No general waits in %s. Every army needs a general to lead it." % city.city_name})
	else:
		page.append({"text": "\n".join(waiting.map(func(g) -> String: return _general_line(g)))})
	for g in waiting:
		var pick: Array = state.default_army_troops(city, g)
		var why := state.can_form_army(city, g.id, pick)
		gen_actions.append({"id": "form_army:%d" % g.id, "label": "Lead out an army with %s" % g.general_name,
			"detail": "takes %d unit%s from the reserve" % [pick.size(), "" if pick.size() == 1 else "s"],
			"enabled": why == "", "why": why})
	var f = state.get_faction(city.owner_id)
	var hire_why := state.can_hire_general(city)
	var next_name: String = f.general_pool[0] if f != null and not f.general_pool.is_empty() else ""
	gen_actions.append({"id": "hire_general", "label": "Hire a general",
		"detail": _cost_text(state.hire_cost(), 0.0, 0) + ((" · %s waits here" % next_name) if next_name != "" else ""),
		"enabled": hire_why == "", "why": hire_why})
	page.append({"actions": gen_actions})
	page.append({"text": "A general leads up to 2 units at level 1, one more each level, 6 at level 5. Generals gain experience every turn. Select an army on the map to add or send back units while it is in or next to one of your cities. %d more general%s can be hired." % [f.general_pool.size() if f != null else 0, "" if f != null and f.general_pool.size() == 1 else "s"]})
	var armies: Array = state.units.filter(func(u) -> bool: return u.type_id == "army" and u.owner_id == city.owner_id and u.merc_kind == "")
	var my_camps: Array = state.camps.filter(func(cp) -> bool: return cp.owner_id == city.owner_id)
	if not armies.is_empty() or not my_camps.is_empty() or not city.reserve.is_empty():
		page.append({"heading": "Reinforcements"})
		var r_actions: Array = []
		for army in armies:
			var ids: Array = state.default_reinforcements(city, army)
			var why := state.can_send_reinforcements(city, army, ids)
			var detail := ""
			if why == "":
				var near := Hex.distance(city.coord, army.coord) <= 1
				var eta := "joins at once" if near else "about %d turn%s away" % [_eta(city, army, ids), "" if _eta(city, army, ids) == 1 else "s"]
				detail = "%d unit%s · %s" % [ids.size(), "" if ids.size() == 1 else "s", eta]
			r_actions.append({"id": "reinforce:%d" % army.id, "label": "Send units to %s" % state.unit_label(army),
				"detail": detail, "enabled": why == "", "why": why})
		for cp in my_camps:
			var ids: Array = state.default_garrison(city, cp)
			var why := state.can_send_to_camp(city, cp, ids)
			var detail := "garrison %d / %d" % [cp.garrison.size(), state.garrison_cap(cp)]
			if why == "":
				var e := _eta(city, cp, ids)
				detail += " · sends %d unit%s · about %d turn%s away" % [ids.size(), "" if ids.size() == 1 else "s", e, "" if e == 1 else "s"]
			r_actions.append({"id": "garrison:%d" % cp.id, "label": "Send units to %s" % cp.camp_name,
				"detail": detail, "enabled": why == "", "why": why})
		if not r_actions.is_empty():
			page.append({"actions": r_actions})
		var lines: PackedStringArray = []
		for d in state.units:
			if d.type_id == "detachment" and d.home_city_id == city.id:
				var rl := state.detachment_rounds_left(d)
				var target = state.get_unit(d.target_id)
				var tcamp = state.get_camp(d.target_camp_id)
				var where_to: String = ("to " + state.unit_label(target)) if target != null else (("to " + tcamp.camp_name) if tcamp != null else "coming home")
				lines.append("On the way: %s %s, %s" % [_troop_summary(d.troops), where_to, ("about %d turns" % rl) if rl > 1 else "arriving this turn"])
		lines.append("Units from the reserve fill the free places of an army or a camp. Away from the city they march on their own as reinforcements, which can't fight, and join when they arrive." if not (armies.is_empty() and my_camps.is_empty()) else "Lead an army out or build a camp first, then send it units from here.")
		page.append({"text": "\n".join(lines)})
	page.append({"heading": "Train"})
	page.append({"actions": _train_actions(city, true)})
	var lines2: PackedStringArray = []
	lines2.append("Costs food and manpower from this city, gold and wood from the treasury. Manpower here: %.1f." % city.manpower)
	lines2.append("Units train at the highest tier your [url=term:research]research[/url] allows (press R). Each tier is ×1.5 health and damage.")
	var drill: Dictionary = state.city_drill(city)
	if not drill.is_empty():
		lines2.append("Training grounds: new units start at {rank %d} and the reserve drills %s experience a turn up to {rank %d}." % [state.start_rank(city), UiStyle.num(float(drill.get("xp", 0.0))), int(drill.get("max_rank", 1))])
	else:
		lines2.append("Units start at {rank %d}. [url=term:training_grounds]Training grounds[/url] start them higher and drill the reserve." % state.start_rank(city))
	lines2.append("Infantry beats cavalry, cavalry beats ranged, ranged beats infantry. Siege is strong against walls and camps and weak against units. War galleys beat ballista ships. Hover a button for stats.")
	page.append({"text": "\n".join(lines2)})
	page.append_array(_rivals_page(city))
	page.append_array(_bounty_page())
	return page


## Build step 12: the rival kingdoms, for the Military tab.
func _rivals_page(city) -> Array:
	var list: Array = Rivals.all(state)
	if list.is_empty():
		return []
	var lines: PackedStringArray = []
	for f in list:
		if bool(f.ai.get("fallen", false)):
			lines.append("%s: fallen" % f.faction_name)
			continue
		var theirs: Array = Rivals.cities_of(state, f)
		var nearest := -1
		for c in theirs:
			var d := Hex.distance(c.coord, city.coord)
			if nearest < 0 or d < nearest:
				nearest = d
		var armies := Rivals.units_of(state, f, "army").size()
		lines.append("%s: %s · %d cit%s, nearest %d tiles from %s · %d arm%s in the field" % [f.faction_name, _rival_standing(f),
			theirs.size(), "y" if theirs.size() == 1 else "ies", nearest, city.city_name, armies, "y" if armies == 1 else "ies"])
	lines.append("Rivals keep the peace for a while, then march on the weakest city they can reach. Attacking one starts its war at once.")
	return [{"heading": "Rivals"}, {"text": "\n".join(lines)}]


## Build step 10: the bounty purse on the Military tab, and your hired companies.
func _bounty_page() -> Array:
	var page: Array = []
	var hired: Array = state.units.filter(func(u) -> bool: return u.owner_id == 0 and Mercenaries.is_company(u))
	if not hired.is_empty():
		page.append({"heading": "Mercenaries (%d)" % hired.size()})
		page.append({"text": "\n".join(hired.map(func(u) -> String: return "%s  ·  %d units  ·  {turns %d} left  ·  {gold %s} a turn" % [
			u.merc_name, u.troops.size(), u.contract_rounds, UiStyle.num(Mercenaries.upkeep(state, u))]))})
	var states: Array = CityStates.all(state).filter(func(f) -> bool: return CityStates.home(state, f) != null)
	if not states.is_empty():
		page.append({"heading": "City states (%d)" % states.size()})
		var capital = null
		for cc in state.cities:
			if cc.owner_id == 0:
				capital = cc
				break
		var cs_lines: PackedStringArray = []
		for f in states:
			var home = CityStates.home(state, f)
			var a := CityStates.attitude(state, f, 0)
			cs_lines.append("%s  ·  %s  ·  %s (%d)%s%s" % [f.faction_name, CityStates.kind_name(state, f).to_lower(), CityStates.standing(state, a), roundi(a),
				("  ·  %d tiles away" % Hex.distance(home.coord, capital.coord)) if capital != null else "", "  ·  trade pact" if CityStates.has_pact(f, 0) else ""])
		cs_lines.append("Select a [url=term:city state]city state[/url] on the map to give it gold or sign a [url=term:trade pact]trade pact[/url].")
		page.append({"text": "\n".join(cs_lines)})
	page.append({"heading": "Bounty purse"})
	var lines: PackedStringArray = []
	var mine: Array = state.bounties.filter(func(b) -> bool: return (b["funders"] as Dictionary).has(0))
	var on_me: Array = state.bounties.filter(func(b) -> bool: return Bounties.target_owner(state, str(b["kind"]), int(b["target_id"])) == 0)
	for b in mine:
		lines.append("Yours: " + _bounty_line(b))
	for b in on_me:
		lines.append("[color=#%s]On you: %s[/color]" % [UiStyle.BAD.to_html(false), _bounty_line(b)])
	if lines.is_empty():
		lines.append("No bounties open.")
	lines.append("Select another side's army or city on the map to put a [url=term:bounty]bounty[/url] on it. Whoever kills its units collects, free [url=term:mercenaries]mercenaries[/url] first among them; damage alone pays nothing.")
	page.append({"text": "\n".join(lines)})
	return page


func _buy_border_action(city) -> Dictionary:
	var why := state.can_buy_border(city)
	return {"id": "buy_border", "label": "Buy one more tile of land",
		"detail": "{gold %d} · claims the next free tile by the border" % roundi(state.border_buy_cost(city)),
		"enabled": why == "", "why": why}


## Tiles this city claims, for the map highlight while its screen is open.
func _border_tiles(city) -> Array:
	var out: Array = []
	for c in state.map.tiles:
		if state.map.get_tile(c).city_id == city.id:
			out.append(c)
	return out


## The city tabs: Production, Citizens, Population, Agriculture, Economics.
func _city_pages(city) -> Dictionary:
	var r := state.project_city(city)
	var prod: Dictionary = r["production"]
	var plural := func(n: int) -> String: return "" if n == 1 else "s"

	# Production: the production stat, what is being made now, what can be made, and the work pace.
	var rate: Dictionary = r["production_breakdown"]
	var production: Array = [{"heading": "Production %.1f a turn" % float(rate["rate"])}]
	var parts: PackedStringArray = ["%.1f base" % float(rate["base"]), "%.1f from %.1f people" % [float(rate["from_population"]), city.population]]
	if float(rate["from_districts"]) > 0.0:
		parts.append("%.1f from districts" % float(rate["from_districts"]))
	production.append({"text": "(%s) × %.2f pace and morale.\nTraining units, and engineers building for this city, each get the full rate every turn." % [" + ".join(parts), float(rate["multiplier"])]})
	production.append({"heading": "In production"})
	var now: PackedStringArray = []
	if city.training != "":
		var tl := state.training_rounds_left(city)
		now.append("Training %s: %d of %d work done, about %d turn%s left" % [data.unit_name(city.training), floori(city.training_progress),
			roundi(state.train_work(city.training, city.training_tier, city)), tl, plural.call(tl)])
	for u in state.units:
		if u.job != "" and u.job_city_id == city.id:
			var jl := state.job_rounds_left(u)
			now.append("%s at (%d, %d): about %d turn%s left, by %s" % [data.improvement_name(u.job), u.coord.x, u.coord.y,
				jl, plural.call(jl), data.unit_name(u.type_id)])
	if now.is_empty():
		now.append("Nothing is being made right now.")
	production.append({"text": "\n".join(now)})
	production.append({"heading": "Available"})
	production.append({"actions": _train_actions(city)})
	var imps: PackedStringArray = []
	var wet: PackedStringArray = []
	for imp_id in data.improvements:
		var line := "%s (%d turns)" % [data.improvement_name(imp_id).to_lower(), state.build_rounds(imp_id, city)]
		if data.is_water_improvement(imp_id):
			wet.append(line)
		else:
			imps.append(line)
	production.append({"text": "Engineers build " + ", ".join(imps) + ". Select an Engineers unit on a green tile next to the city."})
	if not wet.is_empty():
		production.append({"text": "Worker boats build " + ", ".join(wet) + " on water next to the city. Three of the same district side by side merge into one bigger building; three docks in a row make a shipyard."})
	production.append({"heading": "Work pace"})
	production.append({"choice": "pace", "title": "Pace", "options": [["low", "Low"], ["normal", "Normal"], ["high", "High"]], "selected": city.pace})
	var pace: Dictionary = data.pace(city.pace)
	production.append({"text": "Output ×%.2f · stamina %+d a turn" % [float(pace.get("output", 1.0)), roundi(float(pace.get("stamina", 0.0)))]})
	production.append({"text": "All output ×%.2f now (pace ×%.2f · morale ×%.2f)" % [r["output_multiplier"], r["pace_multiplier"], r["morale_multiplier"]]})

	# Citizens: who works which tile, and the focus new citizens follow.
	var citizens: Array = [{"heading": "Citizens"}]
	var slots := state.citizen_slots(city)
	var idle := state.free_citizens(city)
	var cl: PackedStringArray = []
	cl.append("%d citizen%s for %d whole people. The city centre is worked for free." % [slots, plural.call(slots), slots])
	if idle > 0:
		cl.append("%d idle: they go to the best free tile at the end of the turn." % idle)
	cl.append("Click your city's land on the map to move a citizen there, or click a worked tile to take them off.")
	citizens.append({"text": "\n".join(cl)})
	var fopts: Array = []
	for f in state.focus_ids():
		fopts.append([f, state.focus_name(f).replace("Wood and stone", "Materials")])
	citizens.append({"choice": "focus", "title": "Focus", "options": fopts, "selected": city.focus})
	citizens.append({"text": "Picking a focus moves everybody to the best tiles for it. New citizens follow it too."})
	citizens.append({"actions": [{"id": "reassign", "label": "Put everybody on the best tiles", "detail": "For the %s focus" % state.focus_name(city.focus).to_lower()}]})
	citizens.append({"heading": "Worked tiles (%d of %d)" % [city.worked.size(), slots]})
	var worked_actions: Array = []
	for c in city.worked:
		worked_actions.append({"id": "unwork:%d,%d" % [c.x, c.y], "label": "Take off %s" % _tile_short(c), "detail": _yield_text(c)})
	if worked_actions.is_empty():
		citizens.append({"text": "No tiles are worked."})
	else:
		citizens.append({"actions": worked_actions})
	citizens.append({"heading": "Best free tiles"})
	var free_actions: Array = []
	for c in state.workable_tiles(city):
		if city.worked.has(c):
			continue
		var why := state.can_work_tile(city, c)
		free_actions.append({"id": "work:%d,%d" % [c.x, c.y], "label": "Work %s" % _tile_short(c),
			"detail": _yield_text(c) + ("" if idle > 0 else " · moves a citizen off the weakest tile"), "enabled": why == "", "why": why})
		if free_actions.size() >= 6:
			break
	if free_actions.is_empty():
		citizens.append({"text": "Every tile the city can work is worked."})
	else:
		citizens.append({"actions": free_actions})

	# Population: people, stamina, morale, manpower and the border.
	var population: Array = [{"heading": "People"}]
	var lines: PackedStringArray = []
	lines.append("[url=term:population]Population[/url]  {population %s}  →  {population %s}" % [UiStyle.num(r["population_before"]), UiStyle.num(r["population_after"])])
	lines.append("[url=term:stamina]Stamina[/url]  %d%%  →  %d%%" % [roundi(r["stamina_before"]), roundi(r["stamina_after"])])
	lines.append("[url=term:morale]Morale[/url]  {morale %d}  →  {morale %d}" % [roundi(r["morale_before"]), roundi(r["morale_after"])])
	var why: PackedStringArray = []
	var changes: Dictionary = r["morale_changes"]
	for k in changes:
		why.append("%s %+d" % [k, roundi(changes[k])])
	if not why.is_empty():
		lines.append("   morale: " + ", ".join(why))
	if float(r["rebellion_chance"]) > 0.0:
		lines.append("[color=#%s]Rebellion risk %d%% this turn[/color]" % [UiStyle.BAD.to_html(false), roundi(float(r["rebellion_chance"]) * 100.0)])
	if city.last_report.get("rebelled", false):
		lines.append("%.1f people rebelled last turn" % float(city.last_report["rebels"]))
	lines.append("[url=term:manpower]Manpower[/url]  {manpower %s}  (%s a turn, ×%.2f stamina)" % [UiStyle.num(city.manpower), UiStyle.delta_bb(r["manpower_produced"]), r["stamina_multiplier"]])
	population.append({"text": "\n".join(lines)})
	population.append({"heading": "Borders"})
	var high := data.border_value("high_morale", 120.0)
	var per_hex := data.border_value("population_per_hex", 1.0)
	var blines: PackedStringArray = []
	blines.append("Control range %d tiles · %d tiles claimed, %d worked" % [city.border_radius, r["tiles_claimed"], r["tiles_worked"]])
	if state.free_border_tiles(city) == 0:
		blines.append("The border can't grow: no free land within %d tiles." % state.border_max_radius())
	else:
		blines.append("Next tile: %.1f of %s new people" % [city.border_progress, UiStyle.num(per_hex)])
		if state.border_morale_ok(city):
			blines.append("Morale is high, so new people push the border out.")
		else:
			blines.append("Growth only counts while morale is %d or more (now %d)." % [roundi(high), roundi(city.morale)])
	population.append({"text": "\n".join(blines)})
	population.append({"actions": [_buy_border_action(city)]})

	# Agriculture: the food balance and rations.
	var agriculture: Array = [{"heading": "Food"}]
	var cap: float = r["food_cap"]
	var flines: PackedStringArray = []
	flines.append("Stored  {food %s / %s}" % [UiStyle.num(r["food_before"]), ("%d" % cap) if cap < INF else "∞"])
	flines.append("Grown %s  ·  eaten %s  ·  next turn {food %s}" % [UiStyle.delta_bb(prod["food"]), UiStyle.delta_bb(-float(r["food_eaten"])), UiStyle.num(r["food_after"])])
	if float(r["food_wasted"]) > 0.0:
		flines.append("%.1f food spoils (storage full)" % r["food_wasted"])
	if r["starving"]:
		flines.append("[color=#%s]Starving: short {food %s}, population shrinks[/color]" % [UiStyle.BAD.to_html(false), UiStyle.num(r["food_shortfall"])])
	var farms := 0
	for c in state.map.tiles:
		var t = state.map.get_tile(c)
		if t.city_id == city.id and data.improvement(t.improvement).get("kind", "") == "farm":
			farms += 1
	flines.append("Farms %d  ·  %s farm output ×%.2f" % [farms, data.season_name(state.season()), data.season_value(state.season(), "farm_output", 1.0)])
	agriculture.append({"text": "\n".join(flines)})
	agriculture.append({"heading": "Rations"})
	agriculture.append({"choice": "rations", "title": "Rations", "options": [["half", "Half"], ["normal", "Normal"], ["extra", "Extra"]], "selected": city.rations})
	var rat: Dictionary = data.rations(city.rations)
	agriculture.append({"text": "Each person eats ×%.1f · stamina %+d, morale %+d a turn" % [
		float(rat.get("food_use", 1.0)), roundi(float(rat.get("stamina", 0.0))), roundi(float(rat.get("morale", 0.0)))]})

	# Economics: the city's income and its districts.
	var economics: Array = [{"heading": "This city each turn"}]
	var elines: PackedStringArray = []
	elines.append("{gold} %s   {wood} %s   {stone} %s" % [UiStyle.delta_bb(prod["gold"]), UiStyle.delta_bb(prod["wood"]), UiStyle.delta_bb(prod["stone"])])
	var upkeep: Dictionary = r.get("upkeep", {})
	if float(upkeep.get("gold", 0.0)) > 0.0 or float(upkeep.get("food", 0.0)) > 0.0:
		elines.append("After [url=term:upkeep]upkeep[/url] of {food %s} and {gold %s}" % [UiStyle.num(float(upkeep.get("food", 0.0))), UiStyle.num(float(upkeep.get("gold", 0.0)))])
	economics.append({"text": "\n".join(elines)})
	economics.append({"heading": "Districts"})
	var dlines: PackedStringArray = []
	var merged_seen := {}
	for c in state.map.tiles:
		var t = state.map.get_tile(c)
		if t.city_id != city.id or str(data.improvement(t.improvement).get("kind", "")) != "district":
			continue
		var imp: Dictionary = data.improvement(t.improvement)
		var mult := data.merge_output(t.merged)
		var count := 1
		if t.merged != "":
			# A merged building is listed once, with all three tiles' output.
			if merged_seen.has(t.merge_key):
				continue
			merged_seen[t.merge_key] = true
			count = 3
		var gives: PackedStringArray = []
		var y: Dictionary = imp.get("yields", {})
		for k in y:
			gives.append("%s %s" % [UiStyle.signed(float(y[k]) * mult * count), k])
		var prod_total := float(imp.get("production", 0.0)) * mult * count
		var extra: Dictionary = data.merged_rule(t.merged).get("extra", {}) if t.merged != "" else {}
		prod_total += float(extra.get("production", 0.0))
		if prod_total > 0.0:
			gives.append("%s production" % UiStyle.signed(prod_total))
		if float(imp.get("morale", 0.0)) != 0.0:
			gives.append("%s morale" % UiStyle.signed(float(imp["morale"]) * mult * count))
		if t.merged != "":
			dlines.append("%s (3 %s merged, ×%s) at (%d, %d): %s" % [data.merged_name(t.merged), str(imp.get("name", t.improvement)).to_lower(), UiStyle.num(mult), t.merge_key.x, t.merge_key.y, ", ".join(gives)])
		else:
			dlines.append("%s at (%d, %d): %s" % [str(imp.get("name", t.improvement)), c.x, c.y, ", ".join(gives)])
	if dlines.is_empty():
		dlines.append("No districts yet. Engineers build markets (gold) and manufacturing (production) on land next to the city.")
	else:
		dlines.append("Districts need no citizens to work them.")
	economics.append({"text": "\n".join(dlines)})
	if city.owner_id == 0:
		_market_section(city, economics)

	return {"production": production, "military": _military_page(city), "citizens": citizens, "population": population, "agriculture": agriculture, "economics": economics, "stores": _stores_page(city)}


## The Stores tab (Arlo, Dec 17): what the city holds, caravans coming and
## going, sending food and manpower to your other cities by road, and standing
## routes that send some every turn (src/sim/trade.gd, data/trade.json).
func _stores_page(city) -> Array:
	var page: Array = []
	var ash := UiStyle.ASH.to_html(false)
	page.append({"heading": "Stores"})
	var lines: PackedStringArray = []
	for good in Trade.goods(data):
		var cap: float = data.storage_cap(good)
		var room := ("  [color=#%s]room for %d more[/color]" % [ash, floori(Trade.room(state, city, good))]) if cap < INF else ""
		lines.append("{%s %s} %s%s" % [good, UiStyle.num(Trade.stock(city, good)), good, room])
	if city.owner_id != 0:
		page.append({"text": "\n".join(lines)})
		return page
	for k in state.caravans:
		var other = null
		var dir := ""
		if int(k["to"]) == city.id:
			other = state.get_city(int(k["from"]))
			dir = "from"
		elif int(k["from"]) == city.id:
			other = state.get_city(int(k["to"]))
			dir = "to"
		if other != null:
			var when := "held up: the road is cut" if bool(k.get("stuck", false)) else ("arrives next turn" if int(k["turns_left"]) <= 1 else "arrives in %d turns" % int(k["turns_left"]))
			lines.append("Caravan %s %s: {%s %s}, %s" % [dir, other.city_name, k["good"], UiStyle.num(float(k["amount"])), when])
	page.append({"text": "\n".join(lines)})

	page.append({"heading": "Send to your other cities"})
	var n := Trade.lot(data)
	var per_turn := Trade.route_amount(state, city.owner_id)
	var text: PackedStringArray = ["Caravans carry food and manpower along your roads (road tiles, cities and camps), %d tiles a turn. Gold, wood and stone sit in the shared treasury, so every city can already use them." % int(data.trade.get("tiles_per_turn", 6))]
	var actions: Array = []
	var no_road: PackedStringArray = []
	for other in state.cities:
		if other.owner_id != city.owner_id or other.id == city.id:
			continue
		var tiles := Trade.road_distance(state, city, other)
		if tiles < 0:
			no_road.append(other.city_name)
			continue
		var turns := Trade.travel_turns(data, tiles, state.tech_mod(city.owner_id, "caravan_turns"))
		text.append("%s: %d road tiles, %s" % [other.city_name, tiles, "next turn" if turns == 1 else "%d turns" % turns])
		for good in Trade.goods(data):
			var why := Trade.can_send(state, city, other, good, float(n))
			actions.append({"id": "ship:%s:%d" % [good, other.id], "label": "Send %d %s to %s" % [n, good, other.city_name], "detail": "arrives %s" % ("next turn" if turns == 1 else "in %d turns" % turns), "enabled": why == "", "why": why})
			var rwhy := Trade.can_add_route(state, city, other, good)
			actions.append({"id": "route:%s:%d" % [good, other.id], "label": "Send %s %s a turn to %s" % [UiStyle.num(per_turn), good, other.city_name], "detail": "a standing route until you stop it", "enabled": rwhy == "", "why": rwhy})
	if not no_road.is_empty():
		text.append("[color=#%s]No road yet to %s. Engineers lay roads.[/color]" % [ash, ", ".join(no_road)])
	if text.size() == 1 and no_road.is_empty():
		text.append("[color=#%s]You have no other cities yet.[/color]" % ash)
	page.append({"text": "\n".join(text)})
	if not actions.is_empty():
		page.append({"actions": actions})

	var routes: Array = Trade.routes_from(state, city) + Trade.routes_to(state, city)
	if not routes.is_empty():
		page.append({"heading": "Routes"})
		var rlines: PackedStringArray = []
		var stops: Array = []
		for r in routes:
			var a = state.get_city(int(r["from"]))
			var b = state.get_city(int(r["to"]))
			if a == null or b == null:
				continue
			var status := str(r.get("status", ""))
			rlines.append("{%s %s} a turn, %s to %s%s" % [r["good"], UiStyle.num(float(r["amount"])), a.city_name, b.city_name, ("  [color=#%s](%s)[/color]" % [ash, status]) if status != "" else ""])
			stops.append({"id": "unroute:%d" % int(r["id"]), "label": "Stop %s to %s" % [r["good"], b.city_name if a.id == city.id else a.city_name], "detail": "", "enabled": true, "why": ""})
		page.append({"text": "\n".join(rlines)})
		page.append({"actions": stops})
	return page


## The market on the Economics tab (Arlo, Dec 17): a sell and a buy button for
## each good, a lot at a time, at prices that move with every trade
## (src/sim/market.gd, data/market.json).
func _market_section(city, page: Array) -> void:
	page.append({"heading": "Market"})
	var n := Market.lot(data)
	var lines: PackedStringArray = []
	var where := "This city has a market district, so it trades at a better rate." if Market.has_market(state, city) else "A market district here would get you a better rate."
	lines.append("Trade %d at a time for {gold} at the [url=term:market]market[/url]. Selling drops the price, buying raises it, and prices drift back each turn. %s" % [n, where])
	var actions: Array = []
	for good in Market.goods(data):
		lines.append("{%s} %s: worth {gold %s} each, %s" % [good, good.capitalize(), UiStyle.num(snappedf(Market.price(state, good), 0.01)), Market.trend(state, good)])
		var swhy := Market.can_sell(state, city, good)
		var bwhy := Market.can_buy(state, city, good)
		actions.append({"id": "sell:" + good, "label": "Sell %d %s" % [n, good], "detail": "for {gold %d}" % Market.sell_gold(state, city, good), "enabled": swhy == "", "why": swhy})
		actions.append({"id": "buy:" + good, "label": "Buy %d %s" % [n, good], "detail": "for {gold %d}" % Market.buy_gold(state, city, good), "enabled": bwhy == "", "why": bwhy})
	page.append({"text": "\n".join(lines)})
	page.append({"actions": actions})


## The Citizens tab on the map: every tile the city can work shows its yields
## as icons and whether a citizen works it (map_view.set_citizen_view). Only
## while that tab is open; other tabs show the plain map.
func _show_citizen_view(city) -> void:
	if hud.current_city_tab() != "citizens" or city.owner_id != 0:
		map_view.set_citizen_view([])
		return
	var season := state.season()
	var entries: Array = [[city.coord, state.map.get_tile(city.coord).stats(data, season), true]]
	for c in state.workable_tiles(city):
		if c != city.coord:
			entries.append([c, state.map.get_tile(c).stats(data, season), city.worked.has(c)])
	map_view.set_citizen_view(entries)


func _on_city_tab_changed(_tab_id: String) -> void:
	var city = _open_city()
	if city != null:
		_show_citizen_view(city)


## "Grassland (3, -2)" for the citizens list.
func _tile_short(c: Vector2i) -> String:
	var t := state.map.get_tile(c)
	var name := data.terrain_name(t.terrain)
	if t.improvement != "":
		name = data.improvement_name(t.improvement)
	return "%s (%d, %d)" % [name, c.x, c.y]


## What a citizen makes on tile `c` this season, in icons: "{food 3}  {wood 1}".
func _yield_text(c: Vector2i) -> String:
	var s := state.map.get_tile(c).stats(data, state.season())
	var parts: PackedStringArray = []
	for k in ["food", "wood", "stone", "gold"]:
		if float(s[k]) > 0.0:
			parts.append("{%s %s}" % [k, UiStyle.num(float(s[k]))])
	return "  ".join(parts) if not parts.is_empty() else "nothing this season"


## A cost in icons: "{wood 10}  {gold 5}  {population 1}  {turns 3}". Every
## resource keeps its one colour (ui_style.gd), here and on the top bar.
func _cost_text(cost: Dictionary, people: float, rounds: int) -> String:
	var parts: PackedStringArray = []
	for k in ["food", "wood", "stone", "gold", "manpower"]:
		if cost.has(k):
			parts.append("{%s %d}" % [k, roundi(float(cost[k]))])
	if people > 0.0:
		parts.append("{population %d}" % roundi(people))
	if rounds > 0:
		parts.append("{turns %d}" % rounds)
	return "  ".join(parts)


## A city-screen action for `city` (also used by map clicks on the Citizens tab).
func _on_city_action(action_id: String, city) -> void:
	if action_id.begins_with("work:") or action_id.begins_with("unwork:"):
		var xy := action_id.get_slice(":", 1).split(",")
		var t := Vector2i(int(xy[0]), int(xy[1]))
		if action_id.begins_with("unwork:"):
			if state.stop_working(city, t):
				hud.show_message("Citizen taken off %s. They are idle until you place them or the turn ends" % _tile_short(t))
		else:
			var why := state.can_work_tile(city, t)
			var left = state.work_tile(city, t)
			if left == null:
				hud.show_message(why)
			elif left != t:
				hud.show_message("Moved a citizen from %s to %s" % [_tile_short(left), _tile_short(t)])
	elif action_id.begins_with("focus:"):
		if state.set_city_focus(city, action_id.trim_prefix("focus:"), true):
			hud.show_message("%s now favours %s" % [city.city_name, state.focus_name(city.focus).to_lower()])
	elif action_id == "reassign":
		state.reassign_citizens(city)
	elif action_id.begins_with("ship:") or action_id.begins_with("route:"):
		var good := action_id.get_slice(":", 1)
		var other = state.get_city(int(action_id.get_slice(":", 2)))
		if action_id.begins_with("ship:"):
			var amount := float(Trade.lot(data))
			if Trade.send(state, city, other, good, amount):
				hud.show_message("A caravan left %s with %d %s for %s" % [city.city_name, int(amount), good, other.city_name])
			else:
				hud.show_message(Trade.can_send(state, city, other, good, amount))
		else:
			var per_turn := Trade.route_amount(state, city.owner_id)
			if Trade.add_route(state, city, other, good, per_turn) > 0:
				hud.show_message("%s now sends %s %s a turn to %s" % [city.city_name, UiStyle.num(per_turn), good, other.city_name])
			else:
				hud.show_message(Trade.can_add_route(state, city, other, good))
	elif action_id.begins_with("unroute:"):
		if Trade.remove_route(state, int(action_id.get_slice(":", 1))):
			hud.show_message("Route stopped")
	elif action_id.begins_with("sell:") or action_id.begins_with("buy:"):
		var good := action_id.get_slice(":", 1)
		var selling := action_id.begins_with("sell:")
		var gold := Market.sell(state, city, good) if selling else Market.buy(state, city, good)
		if gold == 0:
			hud.show_message(Market.can_sell(state, city, good) if selling else Market.can_buy(state, city, good))
		else:
			hud.show_message("%s %d %s for {gold %d}. The price is now {gold %s} each" % ["Sold" if selling else "Bought", Market.lot(data), good, gold, UiStyle.num(snappedf(Market.price(state, good), 0.01))])
	_refresh_round()
	map_view.refresh()
	_show_selection(city.coord)


## Splitting off the lieutenant and joining a nearby army (build step 8).
func _command_actions(army, notes: PackedStringArray, actions: Array) -> void:
	var g = state.army_general(army)
	if g == null:
		return
	var lt = state.get_general(g.lieutenant_id) if g.lieutenant_id >= 0 else null
	var ids: Array = state.default_split_troops(army)
	var why := state.can_split_army(army, ids if not ids.is_empty() else [-1])
	if lt != null:
		actions.append({"id": "split", "label": "Split off %s" % lt.general_name, "short": "Split army",
			"detail": "%s leads %d unit%s (%s) to the next tile as their own army" % [lt.general_name, ids.size(), "" if ids.size() == 1 else "s",
				_troop_summary(army.troops.filter(func(t) -> bool: return ids.has(t.id)))],
			"enabled": why == "", "why": why})
	for other in state.join_targets(army):
		var jwhy := state.can_join_army(army, other)
		actions.append({"id": "join:%d" % other.id, "label": "Join %s" % state.unit_label(other), "short": "Join army",
			"detail": "all %d unit%s move in; %s" % [army.troops.size(), "" if army.troops.size() == 1 else "s", state.join_outcome(army, other)],
			"enabled": jwhy == "", "why": jwhy})


func _on_action(action_id: String) -> void:
	if state == null or _turn_running or not map_view.has_selection:
		return
	var c: Vector2i = map_view.selected
	if action_id in ["skip_turn", "hold", "unhold"]:
		var wu = state.get_unit(selected_unit_id)
		if wu == null:
			return
		if action_id == "skip_turn":
			state.skip_unit(wu)
		else:
			state.hold_unit(wu, action_id == "hold")
		if action_id != "unhold" and not state.idle_units(0).is_empty():
			_select_next_unit()
		else:
			_show_selection(c)
		return
	for prefix in ["work:", "unwork:", "focus:", "reassign", "sell:", "buy:", "ship:", "route:", "unroute:"]:
		if action_id.begins_with(prefix) and state.city_at(c) != null:
			_on_city_action(action_id, state.city_at(c))
			return
	var unit = state.get_unit(selected_unit_id)
	if action_id.begins_with("fleet_join:") and unit != null:
		var into = state.get_unit(int(action_id.get_slice(":", 1)))
		if into != null and state.join_fleet(unit, into):
			hud.show_message("The ships joined %s" % state.unit_label(into))
			map_view.refresh()
			_select(into.coord, false)
		elif into != null:
			hud.show_message(state.can_join_fleet(unit, into))
		return
	if action_id.begins_with("board:") and unit != null:
		var tr = state.get_unit(int(action_id.get_slice(":", 1)))
		var who: String = state.unit_label(unit)
		if tr != null and state.board(unit, tr):
			hud.show_message("%s went aboard. Sail the transport, then right-click land next to it to go ashore" % who)
			map_view.refresh()
			_select(tr.coord, false)
		elif tr != null:
			hud.show_message(state.can_board(unit, tr))
		return
	if action_id == "land" and unit != null:
		var spots: Array = state.landing_tiles(unit)
		if not spots.is_empty():
			_land_army(unit, spots[0])
		return
	if action_id == "open_route" and unit != null:
		var route: Dictionary = Merchants.open_route(state, unit)
		if route.is_empty():
			hud.show_message(Merchants.can_open(state, unit))
		else:
			var ra = state.get_city(int(route["from"]))
			var rb = state.get_city(int(route["to"]))
			hud.show_message("Merchant route opened, %s to %s: {gold %s} a turn" % [ra.city_name, rb.city_name, UiStyle.num(float(Merchants.payout(state, route)["owner_gold"]))])
			_deselect()
			map_view.refresh()
			_refresh_round()
		return
	if action_id == "attack_move":
		var target: Variant = _attack_tile
		_attack_tile = null
		map_view.clear_attack_arrow()
		if unit != null and target != null:
			var seen := state.last_round_events.size()
			if not state.order_attack_move(unit, target):
				hud.show_message(state.can_attack_move(unit, target))
			else:
				var fought := false
				for i in range(seen, state.last_round_events.size()):
					var e: Dictionary = state.last_round_events[i]
					if str(e.get("kind", "")) == "attack_move_battle" and int(e["unit_id"]) == unit.id:
						fought = true
						_show_battle_screen(e["report"])
						hud.show_message(_battle_text(e["report"]) + _mood_text(seen) + _rival_text(seen))
				if not fought:
					var n := state.march_rounds_left(unit)
					hud.show_message("%s on an attack move: about %d turn%s to reach %s" % [state.unit_label(unit), n, "" if n == 1 else "s", _target_label(unit.attack_to)])
			_refresh_round()
			map_view.refresh()
			if state.get_unit(unit.id) != null:
				_select(unit.coord, false)
			else:
				_deselect()
		return
	if action_id == "attack" or action_id == "attack_cancel":
		var target: Variant = _attack_tile
		_attack_tile = null
		map_view.clear_attack_arrow()
		if action_id == "attack" and unit != null and target != null:
			var seen := state.last_round_events.size()
			var report := state.attack(unit, target)
			if report.is_empty():
				hud.show_message(state.can_attack(unit, target))
			else:
				_show_battle_screen(report)
				hud.show_message(_battle_text(report) + _mood_text(seen) + _rival_text(seen))
			_refresh_round()
			map_view.refresh()
			if state.get_unit(unit.id) != null:
				_select(unit.coord, false)
			else:
				_deselect()
			return
		_refresh_round()
		map_view.refresh()
		_show_selection(c)
		return
	if action_id.begins_with("merc_hire:"):
		var company = state.get_unit(int(action_id.get_slice(":", 1)))
		if company != null:
			var price := Mercenaries.hire_price(state, company)
			if Mercenaries.hire(state, 0, company):
				hud.show_message("The %s are yours for %d turns (%d gold)" % [company.merc_name, company.contract_rounds, roundi(price)])
				_refresh_round()
				map_view.refresh()
				_select(company.coord, false)
				return
			hud.show_message(Mercenaries.can_hire(state, 0, company))
	elif action_id.begins_with("bounty:"):
		var kind := action_id.get_slice(":", 1)
		var target := int(action_id.get_slice(":", 2))
		var amount := float(action_id.get_slice(":", 3))
		var b := Bounties.post(state, 0, kind, target, amount)
		if b.is_empty():
			hud.show_message(Bounties.can_post(state, 0, kind, target, amount))
		else:
			hud.show_message("Bounty on %s: the pot is %d gold" % [Bounties.bounty_name(state, b), roundi(float(b["pot"]))])
	elif action_id == "merc_extend":
		if unit != null and Mercenaries.extend(state, unit):
			hud.show_message("The %s signed on for %d turns in all" % [unit.merc_name, unit.contract_rounds])
	elif action_id == "merc_dismiss":
		if unit != null and Mercenaries.is_hired(state, unit):
			Mercenaries.release(state, unit, "dismissed")
			hud.show_message("The %s are dismissed and go back to hunting bounties" % unit.merc_name)
			selected_unit_id = -1
	elif action_id == "pillage":
		var seen := state.last_round_events.size()
		if unit != null and state.pillage_road(unit):
			hud.show_message("Road pillaged" + _mood_text(seen))
	elif action_id.begins_with("cs_gift:"):
		var csf = state.get_faction(int(action_id.get_slice(":", 1)))
		var amount := float(action_id.get_slice(":", 2))
		if CityStates.gift(state, 0, csf, amount):
			hud.show_message("%s took your %d gold: they are %s toward you (%d)" % [csf.faction_name, roundi(amount),
				CityStates.standing(state, CityStates.attitude(state, csf, 0)).to_lower(), roundi(CityStates.attitude(state, csf, 0))])
		else:
			hud.show_message(CityStates.can_gift(state, 0, csf, amount))
	elif action_id.begins_with("cs_pact:"):
		var csf = state.get_faction(int(action_id.get_slice(":", 1)))
		if CityStates.sign_pact(state, 0, csf):
			var pact: Dictionary = data.city_states.get("pact", {})
			hud.show_message("Trade pact with %s: {gold %d} and {food %d} a turn for you" % [csf.faction_name, int(pact.get("gold_to_you", 3)), int(pact.get("food_to_you", 2))])
		else:
			hud.show_message(CityStates.can_sign_pact(state, 0, csf))
	elif action_id.begins_with("cs_pact_end:"):
		var csf = state.get_faction(int(action_id.get_slice(":", 1)))
		CityStates.end_pact(state, csf, 0, "ended")
		hud.show_message("You ended the trade pact with %s" % csf.faction_name)
	elif action_id == "found":
		if unit == null:
			return
		var city = state.found_city_with(unit)
		if city != null:
			hud.show_message("%s founded" % city.city_name)
	elif action_id == "stop":
		if unit != null:
			state.stop_building(unit)
			state.cancel_road(unit)
			hud.show_message("Work stopped")
	elif action_id.begins_with("train:"):
		var city = state.city_at(c)
		var type_id := action_id.get_slice(":", 1)
		var tier := int(action_id.get_slice(":", 2)) if action_id.get_slice_count(":") > 2 else 1
		if city != null and state.start_training(city, type_id, tier):
			hud.show_message("%s will be ready in %s in about %d turns" % [data.unit_name(type_id), city.city_name, state.training_rounds_left(city)])
	elif action_id == "hire_general":
		var city = state.city_at(c)
		var g = state.hire_general(city) if city != null else null
		if g != null:
			hud.show_message("%s now waits in %s" % [g.general_name, city.city_name])
	elif action_id.begins_with("form_army:"):
		var city = state.city_at(c)
		var g = state.get_general(int(action_id.get_slice(":", 1)))
		if city != null and g != null:
			var army = state.form_army(city, g.id, state.default_army_troops(city, g))
			if army != null:
				_focus_city = false
				hud.show_message("%s leads %d unit%s out of %s" % [g.general_name, army.troops.size(), "" if army.troops.size() == 1 else "s", city.city_name])
				_refresh_round()
				map_view.refresh()
				_select(army.coord, false)
				return
	elif action_id.begins_with("reinforce:"):
		var city = state.city_at(c)
		var army = state.get_unit(int(action_id.get_slice(":", 1)))
		if city != null and army != null:
			var ids: Array = state.default_reinforcements(city, army)
			var sent = state.send_reinforcements(city, army, ids)
			if sent == army:
				hud.show_message("%d unit%s joined %s" % [ids.size(), "" if ids.size() == 1 else "s", state.unit_label(army)])
			elif sent != null:
				hud.show_message("%d unit%s set out for %s: about %d turn%s" % [ids.size(), "" if ids.size() == 1 else "s", state.unit_label(army), state.detachment_rounds_left(sent), "" if state.detachment_rounds_left(sent) == 1 else "s"])
	elif action_id.begins_with("garrison:"):
		var city = state.city_at(c)
		var camp = state.get_camp(int(action_id.get_slice(":", 1)))
		if city != null and camp != null:
			var ids: Array = state.default_garrison(city, camp)
			var sent = state.send_to_camp(city, camp, ids)
			if sent != null:
				var r := state.detachment_rounds_left(sent)
				hud.show_message("%d unit%s set out for %s: about %d turn%s" % [ids.size(), "" if ids.size() == 1 else "s", camp.camp_name, r, "" if r == 1 else "s"])
	elif action_id == "build_camp":
		if unit != null and state.start_camp(unit):
			hud.show_message("Camp started: ready in %d turns" % state.job_rounds_left(unit))
	elif action_id == "repair_camp":
		if unit != null and state.start_repair(unit):
			hud.show_message("Repairs started: about %d turns" % state.job_rounds_left(unit))
	elif action_id.begins_with("station:"):
		if unit != null and state.station_troop(unit, int(action_id.get_slice(":", 1))):
			hud.show_message("Unit stationed at %s" % state.camp_near(unit.owner_id, unit.coord).camp_name)
	elif action_id.begins_with("ungarrison:"):
		if unit != null and state.take_from_garrison(unit, int(action_id.get_slice(":", 1))):
			hud.show_message("Unit joined %s" % state.unit_label(unit))
	elif action_id == "road_here":
		if unit != null and state.start_road(unit):
			hud.show_message("Road started: done in %d turn%s" % [state.road_rounds(), "" if state.road_rounds() == 1 else "s"])
	elif action_id == "road_to":
		_road_pick = true
		hud.show_message("Right-click where the road should go. Esc cancels")
	elif action_id == "road_stop":
		if unit != null:
			state.cancel_road(unit)
			hud.show_message("Road order stopped")
	elif action_id == "march_stop":
		if unit != null:
			state.cancel_march(unit)
			hud.show_message("%s stopped" % state.unit_label(unit))
	elif action_id == "detach_home":
		if unit != null and unit.type_id == "detachment":
			state.recall_detachment(unit)
			hud.show_message("The reinforcements turn back")
	elif action_id.begins_with("army_back:"):
		if unit != null and state.return_to_reserve(unit, int(action_id.get_slice(":", 1))):
			hud.show_message("Unit sent back to %s's reserve" % state.army_city(unit).city_name)
	elif action_id.begins_with("army_add:"):
		if unit != null and state.add_to_army(unit, int(action_id.get_slice(":", 1))):
			hud.show_message("Unit joined %s" % state.unit_label(unit))
	elif action_id == "split":
		if unit != null:
			var lt = state.get_general(state.army_general(unit).lieutenant_id)
			var b = state.split_army(unit, state.default_split_troops(unit))
			if b != null:
				hud.show_message("%s leads %d unit%s off" % [lt.general_name, b.troops.size(), "" if b.troops.size() == 1 else "s"])
	elif action_id.begins_with("join:"):
		var into = state.get_unit(int(action_id.get_slice(":", 1)))
		if unit != null and into != null:
			var outcome := state.join_outcome(unit, into)
			if state.join_army(unit, into):
				hud.show_message("Joined %s: %s" % [state.unit_label(into), outcome])
				selected_unit_id = into.id
				_refresh_round()
				map_view.refresh()
				_select(into.coord, false)
				return
	elif action_id.begins_with("appoint:"):
		var w = state.get_general(int(action_id.get_slice(":", 1)))
		if unit != null and w != null and state.appoint_lieutenant(unit, w.id):
			hud.show_message("%s is now a lieutenant in %s" % [w.general_name, state.unit_label(unit)])
	elif action_id == "army_disband":
		if unit != null:
			var city = state.army_city(unit)
			var g = state.army_general(unit)
			if state.disband_army(unit):
				hud.show_message("%s disbanded the army in %s" % [g.general_name if g != null else "The general", city.city_name])
				selected_unit_id = -1
	elif action_id.begins_with("pace:"):
		var city = state.city_at(c)
		if city != null:
			state.set_city_pace(city, action_id.trim_prefix("pace:"))
	elif action_id.begins_with("rations:"):
		var city = state.city_at(c)
		if city != null:
			state.set_city_rations(city, action_id.trim_prefix("rations:"))
	elif action_id == "buy_border":
		var city = state.city_at(c)
		if city != null and state.buy_border(city):
			hud.show_message("%s's border took in another tile" % city.city_name)
	elif action_id.begins_with("build:"):
		var imp_id := action_id.trim_prefix("build:")
		if unit != null and state.start_building(unit, imp_id):
			hud.show_message("%s started: ready in about %d turns" % [data.improvement_name(imp_id), state.job_rounds_left(unit)])
	elif action_id == "clear":
		if unit != null and state.start_clearing(unit):
			hud.show_message("Clearing started: done in %d turns" % state.job_rounds_left(unit))
	_refresh_round()
	map_view.refresh()
	_show_selection(c)


func _on_ravage() -> void:
	if not map_view.has_selection:
		return
	state.map.get_tile(map_view.selected).ravaged_seasons = 2
	var camp = state.camp_at(map_view.selected)
	if camp != null:
		state.damage_camp(camp, camp.max_health * 0.6)  # debug: lets you try repairs before fighting exists
	map_view.refresh()
	_show_selection(map_view.selected)


# --- Battles (build step 7) ---

## The battle preview for `army` attacking `target`, shown in the actions panel
## with Attack and Call it off. Numbers come from a few hundred trial runs.
func _show_battle_preview(army, target: Vector2i) -> void:
	var p := state.battle_preview(army, target)
	if p.is_empty():
		return
	_attack_tile = target
	var name := _target_label(target)
	var n := int(p["attacker_count"])
	var hits: PackedStringArray = ["[b]Your hits[/b]"]
	for l in p["lines"]["attacker"]:
		hits.append(str(l))
	if not (p["lines"]["defender"] as PackedStringArray).is_empty():
		hits.append("[b]Their hits[/b]")
		for l in p["lines"]["defender"]:
			hits.append(str(l))
	var chips: Array = [
		{"icon": "damage", "text": "Deal %d to %d" % [roundi(float(p["dealt_low"])), roundi(float(p["dealt_high"]))],
			"tip": "[b]Damage you deal[/b]\nYour %d unit%s usually deal {damage %d} to {damage %d} in this battle.\n%s" % [n, "" if n == 1 else "s",
				roundi(float(p["dealt_low"])), roundi(float(p["dealt_high"])), "\n".join(hits)]},
		{"icon": "health", "text": "Lose %d to %d" % [roundi(float(p["taken_low"])), roundi(float(p["taken_high"]))],
			"tip": "[b]Damage you take[/b]\nYour army usually loses {health %d} to {health %d}.\n%s" % [roundi(float(p["taken_low"])), roundi(float(p["taken_high"])), "\n".join(hits)]},
		{"icon": "losses", "text": "You lose %s" % UiStyle.num(float(p["attacker_losses"])),
			"tip": "[b]Your expected losses[/b]\nAbout %s of your %d unit%s die, on average." % [UiStyle.num(float(p["attacker_losses"])), n, "" if n == 1 else "s"]},
		{"icon": "win", "text": "They lose %s of %d" % [UiStyle.num(float(p["defender_losses"])), int(p["defender_count"])],
			"tip": "[b]Their expected losses[/b]\nAbout %s of their %d unit%s die, on average." % [UiStyle.num(float(p["defender_losses"])), int(p["defender_count"]), "" if int(p["defender_count"]) == 1 else "s"]},
	]
	if float(p["wall_damage"]) > 0.0:
		chips.append({"icon": "walls", "text": "%d" % roundi(float(p["wall_damage"])),
			"tip": "[b]Wall damage[/b]\nAbout {walls %d} off their [url=term:walls]walls[/url]." % roundi(float(p["wall_damage"]))})
	var lines: Array = []
	if p["from"] != army.coord:
		lines.append("The army steps next to it first.")
	var cost := state.attack_morale_cost(army)
	if cost > 0.0:
		lines.append("Attack %d this turn: costs {morale %d} morale before the fight." % [army.attacks_made + 1, roundi(cost)])
	map_view.set_attack_arrow([army.coord, p["from"], target])
	var card := {
		"title": "Attack %s?" % name,
		"subtitle": "%s with %d unit%s" % [state.unit_label(army), n, "" if n == 1 else "s"],
		"role": "combat", "icon": "attack",
		"meter": {"label": "Chance to win", "value": float(p["win_chance"]),
			"tip": UiStyle.term_tip("win_chance") + "\n" + "\n".join(hits)},
		"chips": chips,
		"lines": lines,
	}
	var r: Dictionary = data.battle.get("repeat_attacks", {})
	var actions := _dress([
		{"id": "attack", "label": "Attack", "detail": "Fights it out now. A win costs %s move, a loss ends the army's move." % UiStyle.num(float(r.get("move_cost", 1.0)))},
		{"id": "attack_cancel", "label": "Call it off", "detail": "Back to the army's orders."},
	])
	map_view.set_highlights([target], ATTACK_COLOR)
	_actions = actions
	hud.show_card(card, actions)


## The attack move card: `target` is out of reach this turn, so the army can
## march on it and attack when it gets there. The route and the red arrow
## show on the map until the player decides.
func _show_attack_move_card(army, target: Vector2i) -> void:
	var step: Variant = state._approach_tile(army, target)
	if step == null:
		return
	_attack_tile = target
	var path: Array = state.march_path(army, step)
	var sched: Array = state.march_schedule(army, path)
	var n := state.rounds_to_reach(sched)
	map_view.set_route(path, sched)
	map_view.set_attack_arrow([step, target])
	map_view.set_highlights([target], ATTACK_COLOR)
	var lines: Array = ["The army marches next to it, then attacks the moment it can.",
		"About %d turn%s away. If it moves, the army follows; if it's gone, the army stops." % [maxi(n, 1), "" if maxi(n, 1) == 1 else "s"]]
	var cost := state.attack_morale_cost(army)
	if cost > 0.0:
		lines.append("If it attacks this turn, it costs {morale %d} morale (attack %d this turn)." % [roundi(cost), army.attacks_made + 1])
	var card := {
		"title": "Attack move on %s?" % _target_label(target),
		"subtitle": "%s with %d unit%s" % [state.unit_label(army), army.troops.size(), "" if army.troops.size() == 1 else "s"],
		"role": "combat", "icon": "attack",
		"lines": lines,
	}
	var actions := _dress([
		{"id": "attack_move", "label": "Attack move", "detail": "March on it and attack on arrival, without asking again."},
		{"id": "attack_cancel", "label": "Call it off", "detail": "Back to the army's orders."},
	])
	_actions = actions
	hud.show_card(card, actions)


## Last turn's fights that touch the player, for the battle screen: your
## attack moves, and anyone's attacks on you. At most battle_screen
## max_per_turn (view.json); the rest are in the turn's news.
func _queue_battles(events: Array) -> void:
	var cfg: Dictionary = map_view.view_config().get("battle_screen", {})
	if not bool(cfg.get("enabled", true)):
		return
	var cap := int(cfg.get("max_per_turn", 3))
	for e in events:
		if not str(e.get("kind", "")) in ["attack_move_battle", "rival_attack", "savage_attack", "mercenary_attack", "city_state_attack"]:
			continue
		var r: Dictionary = e.get("report", {})
		if not r.has("exchanges") or bool(r.get("shown", false)):
			continue  # a piece taken without a fight, or already shown during the turn
		if int(r.get("attacker_owner", -1)) != 0 and int(r.get("defender_owner", -1)) != 0:
			continue
		if _battle_queue.size() >= cap:
			break
		_battle_queue.append(r)


## Open the battle screen for `report` (GameState.attack) with the horns.
func _show_battle_screen(report: Dictionary) -> void:
	if not report.has("exchanges"):
		return
	hud.show_battle(battle_info(report))
	music.play_sfx("battle")


## The battle screen's contents for `report`: attackers left, defenders right.
func battle_info(r: Dictionary) -> Dictionary:
	var att_owner := int(r.get("attacker_owner", -1))
	var def_owner := int(r.get("defender_owner", -1))
	var won: bool = str(r.get("winner", "")) == "attacker"
	var mine_attacking := att_owner == 0
	var banner := "Battle"
	var good := true
	if mine_attacking:
		banner = "Victory" if won else "Defeat"
		good = won
	elif def_owner == 0:
		banner = "Defeat" if won else "Held"
		good = not won
	var subtitle: PackedStringArray = []
	if int(r.get("attack_number", 1)) > 1:
		subtitle.append("Attack %d this turn, paid {morale %d}" % [int(r["attack_number"]), roundi(float(r.get("morale_spent", 0.0)))])
	subtitle.append("%d exchange%s of blows" % [int(r["exchanges"]), "" if int(r["exchanges"]) == 1 else "s"])
	var left := _battle_side(r, "attacker", att_owner)
	var right := _battle_side(r, "defender", def_owner)
	return {"banner": banner, "good": good,
		"title": "%s attacked %s" % [str(r.get("attacker_name", "An army")), str(r.get("defender_name", "them"))],
		"subtitle": " · ".join(subtitle), "left": left, "right": right, "lines": _battle_outcome(r)}


func _battle_side(r: Dictionary, role: String, owner: int) -> Dictionary:
	var f = state.get_faction(owner) if owner >= 0 else null
	var color := Color.html(f.color_html) if f != null and Color.html_is_valid(f.color_html) else UiStyle.BONE
	var rows: Array = []
	for row in r.get(role + "_rows", []):
		var d: Dictionary = row.duplicate()
		d["label"] = data.unit_name(str(d.get("type", "")))
		rows.append(d)
	var lines: Array = []
	var morale: Array = r.get(role + "_morale", [])
	if morale.size() == 2:
		lines.append("Morale {morale %d} → {morale %d}" % [roundi(float(morale[0])), roundi(float(morale[1]))])
	var dealt := float(r.get(role + "_dealt", 0.0))
	lines.append("Dealt {damage %d}, lost %d unit%s" % [roundi(dealt), (r.get(role + "_lost", []) as Array).size(), "" if (r.get(role + "_lost", []) as Array).size() == 1 else "s"])
	var who := str(r.get(role + "_name", ""))
	if f != null and f.faction_name != "" and owner != 0:
		who = "%s (%s)" % [who, f.faction_name]
	return {"name": who, "color": color, "role": "Attackers" if role == "attacker" else "Defenders", "rows": rows, "lines": lines}


## What came of the battle, in plain words for both sides.
func _battle_outcome(r: Dictionary) -> Array:
	var out: Array = []
	var foe := str(r.get("defender_name", "them"))
	match str(r.get("defender_fate", "")):
		"fell back":
			out.append("%s fell back" % foe)
		"lost", "surrounded":
			out.append("%s is destroyed" % foe)
	if r.get("captured", false):
		out.append("%s is taken" % foe)
	if r.get("plundered", false):
		out.append("%s was plundered" % foe)
	if float(r.get("wall_damage", 0.0)) > 0.0:
		out.append("{walls %d} off the walls" % roundi(float(r["wall_damage"])))
	if r.has("food_taken"):
		out.append("{food %d} taken" % roundi(float(r["food_taken"])))
	if r.get("lair_cleared", false):
		out.append("The lair is cleared for good")
	elif r.get("camp_destroyed", false):
		out.append("The camp is destroyed")
	if str(r.get("attacker_fate", "")) == "lost":
		out.append("%s was wiped out" % str(r.get("attacker_name", "The attacking army")))
	if int(r.get("units_risen", 0)) > 0:
		out.append("%d unit%s rose a rank" % [int(r["units_risen"]), "" if int(r["units_risen"]) == 1 else "s"])
	return out


func _target_label(c: Vector2i) -> String:
	var city = state.city_at(c)
	if city != null:
		return city.city_name
	var camp = state.camp_at(c)
	if camp != null:
		return camp.camp_name
	var u = state.unit_at(c)
	if u != null:
		return state.unit_label(u) if u.type_id == "army" else data.unit_name(u.type_id).to_lower()
	return "it"


## This turn's battle by `army`, or {}.
func _last_battle(army) -> Dictionary:
	for i in range(state.battle_log.size() - 1, -1, -1):
		var r: Dictionary = state.battle_log[i]
		if int(r["round"]) != state.round_number:
			break
		if int(r["attacker_id"]) == army.id:
			return r
	return {}


## A line of news about savages that touches the player, or "".
func _savage_news(e: Dictionary, where: String) -> String:
	match str(e["kind"]):
		"savage_band":
			var c: Vector2i = e["coord"]
			if state.map.get_tile(c) != null and state.map.get_tile(c).owner_id == 0:
				return "A band of %s came out of the %s on your land" % [state.unit_label(state.get_unit(int(e["unit_id"]))).to_lower(), str(e.get("lair", "lair")).to_lower()]
		"rebel_band":
			return "Rebels left %s and took to the hills as savages" % where if int(state.get_city(int(e["city_id"])).owner_id) == 0 else ""
		"ravaged":
			if int(e.get("owner_id", -1)) == 0:
				var t = state.map.get_tile(e["coord"])
				var who := "Mercenaries" if str(e.get("by", "")) == "mercenaries" else "Savages"
				return "%s ravaged a %s" % [who, data.improvement_name(t.improvement).to_lower()] if t != null and t.improvement != "" else "%s ravaged your land" % who
		"savage_attack":
			var r: Dictionary = e["report"]
			if int(r["defender_owner"]) != 0:
				return ""
			var them := str(r.get("attacker_name", "Savages"))
			if r.get("plundered", false):
				var gold := roundi(float(r.get("gold_taken", 0.0)))
				var people := roundi(float(r.get("people_taken", 0.0)))
				if gold <= 0 and people <= 0:
					return "%s broke into %s but found little to take" % [them, str(r.get("defender_name", "a city"))]
				return "%s plundered %s: %d gold and %d %s taken" % [them, str(r.get("defender_name", "a city")), gold, people, "person" if people == 1 else "people"]
			if r.has("taken") and not r.has("exchanges"):
				return "%s caught and killed your %s" % [them, str(r["taken"]).to_lower()]
			if r["winner"] == "attacker":
				return "%s beat %s" % [them, str(r.get("defender_name", "your army"))]
			return "%s attacked %s and were beaten back" % [them, str(r.get("defender_name", "your army"))]
	return ""


## A line of news about mercenaries and bounties that touches the player, or "".
func _mercenary_news(e: Dictionary) -> String:
	match str(e["kind"]):
		"bounty_paid":
			var amount := roundi(float(e["amount"]))
			var target := str(e["target"])
			if int(e["claimer"]) == 0:
				return "You collected %d gold of the bounty on %s" % [amount, target]
			if (e.get("funders", []) as Array).has(0):
				var who = state.get_faction(int(e["claimer"]))
				return "%s collected %d gold of your bounty on %s%s" % [who.faction_name if who != null else "Someone", amount, target, " (paid out)" if bool(e.get("closed", false)) else ""]
		"bounty_refunded":
			if (e.get("funders", []) as Array).has(0):
				return "Your bounty on %s was closed: %d gold went back to its funders" % [str(e["target"]) if str(e["target"]) != "" else "a target that is gone", roundi(float(e["amount"]))]
		"company_left":
			if int(e["owner_id"]) == 0:
				match str(e["why"]):
					"unpaid":
						return "The %s left: the treasury couldn't pay them" % str(e["name"])
					"contract_over":
						return "The %s's contract ran out and they left" % str(e["name"])
		"contract_ending":
			var u = state.get_unit(int(e["unit_id"]))
			if u != null and u.owner_id == 0:
				return "The %s's contract ends next turn: extend it to keep them" % u.merc_name
		"rebels_mercenary":
			return "Rebels who left your cities became a free company, the %s, and can be hired" % str(e["name"]) if _near_player(e["coord"]) else ""
		"company_mustered":
			return "A free company, %s, came out of the %s" % [state.unit_label(state.get_unit(int(e["unit_id"]))), str(e.get("camp", "war camp")).to_lower()] if _near_player(e["coord"]) else ""
		"mercenary_attack":
			var r: Dictionary = e["report"]
			if int(r["defender_owner"]) != 0:
				return ""
			var them := str(r.get("attacker_name", "Mercenaries"))
			if r.get("plundered", false):
				return "%s plundered %s for a bounty: %d gold taken" % [them, str(r.get("defender_name", "a city")), roundi(float(r.get("gold_taken", 0.0)))]
			if r["winner"] == "attacker":
				return "Bounty hunters, the %s, beat %s" % [them, str(r.get("defender_name", "your army"))]
			return "Bounty hunters, the %s, attacked %s and were beaten back" % [them, str(r.get("defender_name", "your army"))]
	return ""


## Is `c` within 12 tiles of one of the player's cities?
func _near_player(c: Vector2i) -> bool:
	for city in state.cities:
		if city.owner_id == 0 and Hex.distance(city.coord, c) <= 12:
			return true
	return false


## One or two sentences on how a battle went.
func _battle_text(r: Dictionary) -> String:
	var foe := str(r.get("defender_name", "them"))
	if r.has("taken") and not r.has("exchanges"):
		return "The %s gave up without a fight" % str(r["taken"]).to_lower()
	var parts: PackedStringArray = []
	if r["winner"] == "attacker":
		parts.append("Won against %s" % foe)
	else:
		parts.append("Beaten back by %s" % foe)
	var lost: Array = r.get("attacker_lost", [])
	var killed: Array = r.get("defender_lost", [])
	parts.append("you lost %d unit%s, they lost %d" % [lost.size(), "" if lost.size() == 1 else "s", killed.size()])
	match str(r.get("defender_fate", "")):
		"fell back":
			parts.append("their army fell back")
		"lost", "surrounded":
			parts.append("their army is gone")
	if r.get("captured", false):
		parts.append("%s is yours" % foe)
	if r.has("food_taken"):
		parts.append("took %d food" % roundi(float(r["food_taken"])))
	if r.get("lair_cleared", false):
		var gold := roundi(float(r.get("reward", {}).get("gold", 0.0)))
		parts.append("the lair is cleared for good%s" % ((", +%d gold" % gold) if gold > 0 else ""))
	elif r.get("camp_destroyed", false):
		parts.append("the camp is destroyed")
	if r.has("taken"):
		parts.append("captured their %s" % str(r["taken"]).to_lower())
	if str(r.get("attacker_fate", "")) == "lost":
		parts.append("your army was wiped out")
	return ", ".join(parts)


## Debug: put a raider army, camp or town near the selected tile (or the capital).
func _on_debug_enemy(kind: String) -> void:
	var near := Vector2i.ZERO
	if map_view.has_selection:
		near = map_view.selected
	else:
		for city in state.cities:
			if city.owner_id == 0:
				near = city.coord
				break
	if kind == "level":
		var su = state.get_unit(selected_unit_id)
		var sg = state.army_general(su) if su != null and su.type_id == "army" else null
		if sg == null:
			hud.show_message("Select one of your armies first")
			return
		state.last_round_events.clear()
		state.debug_level_up(sg)
		hud.show_message("%s is now level %d%s" % [sg.general_name, sg.level,
			(" and has a lieutenant, %s" % state.get_general(sg.lieutenant_id).general_name) if sg.lieutenant_id >= 0 else ""])
		map_view.refresh()
		_show_selection(map_view.selected)
		return
	if kind == "mercs":
		var kinds: Array = (data.mercenaries.get("companies", {}) as Dictionary).keys()
		kinds.sort()
		var made_co = Mercenaries.spawn_company(state, str(kinds[state.rng.randi_range(0, kinds.size() - 1)]), near, Mercenaries.company_size(state), near)
		if made_co != null:
			made_co.moves_left = state.unit_max_moves(made_co)
		hud.show_message(("The %s are nearby, ready to hire" % made_co.merc_name) if made_co != null else "No room nearby for a company")
		map_view.refresh()
		if map_view.has_selection:
			_show_selection(map_view.selected)
		return
	if kind == "city_state":
		var made_cs = CityStates.debug_spawn(state, near)
		hud.show_message(("%s, a %s, is nearby" % [made_cs.faction_name, CityStates.kind_name(state, made_cs).to_lower()]) if made_cs != null else "No room nearby for a city state")
		map_view.refresh()
		if map_view.has_selection:
			_show_selection(map_view.selected)
		return
	if kind == "rival":
		var made_rv = Rivals.debug_spawn(state, near)
		hud.show_message(("%s founded %s nearby: their war starts on turn %d" % [made_rv.faction_name, Rivals.cities_of(state, made_rv)[0].city_name, Rivals.war_round(state, made_rv)]) if made_rv != null else "No room nearby for a rival")
		map_view.refresh()
		if map_view.has_selection:
			_show_selection(map_view.selected)
		return
	if kind == "watch_rival":
		_watch_next_rival()
		return
	if kind == "bounty":
		var raiders = state.debug_raiders()
		raiders.treasury["gold"] = float(raiders.treasury.get("gold", 0.0)) + 100.0
		var why := Bounties.can_post(state, raiders.id, "faction", 0, 100.0)
		if why == "":
			Bounties.post(state, raiders.id, "faction", 0, 100.0)
		hud.show_message("The raiders put 100 gold on your head" if why == "" else why)
		if map_view.has_selection:
			_show_selection(map_view.selected)
		return
	var made: Variant = null
	match kind:
		"army":
			made = state.debug_spawn_enemy_army(near)
		"camp":
			made = state.debug_spawn_enemy_camp(near)
		"town":
			made = state.debug_spawn_enemy_town(near)
	hud.show_message(("Raider %s placed nearby" % kind) if made != null else "No room nearby for a raider %s" % kind)
	map_view.refresh()
	if map_view.has_selection:
		_show_selection(map_view.selected)


## Debug: centre on the next rival army (or rival city when none is out) and
## select it, with a line on what that rival is doing.
func _watch_next_rival() -> void:
	var spots: Array = []
	for f in Rivals.alive(state):
		for u in Rivals.units_of(state, f, "army"):
			spots.append({"coord": u.coord, "faction": f, "army": u})
	if spots.is_empty():
		for f in Rivals.alive(state):
			for c in Rivals.cities_of(state, f):
				spots.append({"coord": c.coord, "faction": f, "army": null})
	if spots.is_empty():
		hud.show_message("No rivals in the game")
		return
	_watch_index = (_watch_index + 1) % spots.size()
	var pick: Dictionary = spots[_watch_index]
	camera.position = map_view.world_pos_of(pick["coord"])
	_select(pick["coord"], false)
	var f = pick["faction"]
	var what := "%s (%s)" % [f.faction_name, _rival_standing(f)]
	if pick["army"] != null:
		var goal = (f.ai.get("targets", {}) as Dictionary).get(pick["army"].id)
		var gcity = state.city_at(goal) if goal != null else null
		if gcity != null and gcity.owner_id == f.id:
			gcity = null  # already theirs
		var gcamp = state.camp_at(goal) if goal != null else null
		var aim: String = (" marching on %s" % gcity.city_name) if gcity != null else ((" heading for %s" % gcamp.camp_name) if gcamp != null else "")
		what += ": %s with %d unit%s%s" % [state.unit_label(pick["army"]), pick["army"].troops.size(), "" if pick["army"].troops.size() == 1 else "s", aim]
	hud.show_message("%s · %d of %d" % [what, _watch_index + 1, spots.size()])


func _refresh_round() -> void:
	var player := state.get_faction(0)
	if player != null:
		var food := 0.0
		var manpower := 0.0
		for city in state.cities:
			if city.owner_id == player.id:
				food += city.food
				manpower += city.manpower
		hud.show_resources({
			"gold": player.treasury["gold"], "wood": player.treasury["wood"],
			"stone": player.treasury["stone"], "food": food, "manpower": manpower,
		}, Forecast.turn_changes(state, player.id))
		var total := 0.0
		var per_city: Array = []
		for city in state.cities:
			if city.owner_id == player.id:
				var r: Dictionary = state.production_breakdown(city)
				total += float(r["rate"])
				r["name"] = city.city_name
				per_city.append(r)
		hud.show_production(total, per_city)
		var holdings := {"food": [], "manpower": []}
		for city in state.cities:
			if city.owner_id == player.id:
				holdings["food"].append([city.city_name, city.food])
				holdings["manpower"].append([city.city_name, city.manpower])
		for k in Trade.caravans_of(state, player.id):
			holdings[str(k["good"]) + ":road"] = float(holdings.get(str(k["good"]) + ":road", 0.0)) + float(k["amount"])
		hud.show_holdings(holdings)
	_update_research_button()
	hud.show_round("Year %d  ·  Month %d, %s  ·  Turn %d" % [
		state.year(), state.month_of_year(), data.season_name(state.season()), state.round_number])


func _describe_tile(c: Vector2i) -> String:
	var tile := state.map.get_tile(c)
	var s := tile.stats(data, state.season())
	var lines: PackedStringArray = []
	lines.append("[b]%s[/b]   [color=#%s](%d, %d)[/color]" % [data.terrain_name(tile.terrain), UiStyle.ASH.to_html(false), c.x, c.y])
	var water := data.terrain_water(tile.terrain)
	if water != "":
		lines.append("Fresh water" if water == "fresh" else "Salt water")
	if s["passable"]:
		lines.append("{moves %s} to enter" % UiStyle.num(float(s["move_cost"])))
	else:
		lines.append("Impassable on foot")
	lines.append("Yields  " + _yield_text(c))
	if tile.owner_id < 0:
		lines.append("Unclaimed")
	else:
		var owner_name := state.get_faction(tile.owner_id).faction_name
		var home := state.get_city(tile.city_id)
		lines.append("%s land%s" % [owner_name, (" (%s)" % home.city_name) if home != null else ""])
	if tile.merged != "":
		lines.append("[b]%s[/b]: three %ss merged, output ×%s" % [data.merged_name(tile.merged), data.improvement_name(tile.improvement).to_lower().trim_suffix("s"),
			UiStyle.num(data.merge_output(tile.merged))])
	elif tile.improvement != "":
		lines.append(data.improvement_name(tile.improvement))
	var home = state.get_city(tile.city_id)
	if home != null and home.coord != c:
		if str(data.improvement(tile.improvement).get("kind", "")) == "district":
			lines.append("District: needs no citizen")
		elif home.worked.has(c):
			lines.append("Worked by a citizen of %s" % home.city_name)
		else:
			lines.append("Not worked")
	var unit = state.unit_at(c)
	if unit != null:
		if unit.job != "":
			lines.append("%s  ·  %s, {turns %d} left" % [state.unit_label(unit), state.job_label(unit), state.job_rounds_left(unit)])
		elif unit.owner_id != 0:
			lines.append("%s  ·  %s" % [state.unit_label(unit), state.get_faction(unit.owner_id).faction_name])
		else:
			lines.append("%s  ·  {moves %s / %s}" % [state.unit_label(unit), UiStyle.num(unit.moves_left), UiStyle.num(state.unit_max_moves(unit))])
			if unit.type_id == "army":
				lines.append("%d unit%s: %s" % [unit.troops.size(), "" if unit.troops.size() == 1 else "s", _troop_summary(unit.troops)])
	var camp = state.camp_at(c)
	if camp != null and camp.lair_kind != "":
		lines.append("%s  ·  savage lair  ·  {health %d / %d}  ·  guards: %s" % [camp.camp_name, roundi(camp.health), roundi(camp.max_health),
			_troop_summary(camp.garrison) if not camp.garrison.is_empty() else "none"])
		lines.append("Sends out %s while a city is within %d tiles. Clear it for good to take %d gold." % [
			str(Savages.band_def(state, camp.lair_kind).get("name", "bands")).to_lower(),
			int(data.savages.get("lair", {}).get("wake_range", 14)), int(data.savages.get("clear_reward", {}).get("gold", 0))])
	elif camp != null and camp.war_kind != "":
		lines.append("%s  ·  mercenary war camp  ·  {health %d / %d}  ·  guards: %s" % [camp.camp_name, roundi(camp.health), roundi(camp.max_health),
			_troop_summary(camp.garrison) if not camp.garrison.is_empty() else "none"])
		lines.append("Sends out free %s for hire. See [url=term:war camp]war camps[/url]." % str(Mercenaries.company_def(state, camp.war_kind).get("name", "companies")).to_lower())
	elif camp != null:
		lines.append("%s  ·  {health %d / %d}  ·  garrison %d / %d" % [camp.camp_name, roundi(camp.health), roundi(camp.max_health), camp.garrison.size(), state.garrison_cap(camp)])
		var net: Dictionary = state.supply_network(camp.owner_id)
		var link: String = "on a supply line" if net["connected"].has(camp.id) else "[color=#%s]cut off: no road back to a city[/color]" % UiStyle.BAD.to_html(false)
		lines.append("Store {food %d / %d}  ·  %s" % [roundi(camp.food), roundi(Supply.camp_storage(state)), link])
		if not camp.garrison.is_empty():
			lines.append(_troop_summary(camp.garrison))
	if tile.savage_spawn and camp == null:
		lines.append("Savage lair")
	if tile.deposit != "":
		var dep: Dictionary = data.deposits.get(tile.deposit, {})
		var dep_bits: Array = []
		for k in dep.get("yields", {}):
			dep_bits.append("{%s +%s}" % [k, UiStyle.num(float(dep["yields"][k]))])
		var bonus_bits: Array = []
		for k in dep.get("mine_bonus", {}):
			bonus_bits.append("{%s +%s}" % [k, UiStyle.num(float(dep["mine_bonus"][k]))])
		lines.append("%s  ·  %s a turn when worked%s" % [str(dep.get("name", "Deposit")), " ".join(dep_bits),
			("; a mine adds " + " ".join(bonus_bits)) if not bonus_bits.is_empty() else ""])
	if tile.is_ravaged():
		lines.append("Ravaged: %d more season(s)" % tile.ravaged_seasons)
	var city := state.city_at(c)
	if city != null:
		lines.append("")
		lines.append("[b]%s[/b]   {population %s}  {morale %d}  {food %d}" % [city.city_name, UiStyle.num(city.population), roundi(city.morale), roundi(city.food)])
		var cf = state.get_faction(city.owner_id)
		if cf != null and cf.is_city_state:
			var ca := CityStates.attitude(state, cf, 0)
			lines.append("%s  ·  [url=term:city state]city state[/url]  ·  %s toward you (%d)  ·  defenders: %s" % [CityStates.kind_name(state, cf), CityStates.standing(state, ca), roundi(ca),
				_troop_summary(city.reserve) if not city.reserve.is_empty() else "none"])
		elif cf != null and cf.is_rival:
			lines.append("%s  ·  [url=term:rival]rival[/url], %s  ·  defenders: %s" % [cf.faction_name, _rival_standing(cf),
				_troop_summary(city.reserve) if not city.reserve.is_empty() else "none"])
		elif city.owner_id != 0:
			lines.append("%s  ·  defenders: %s" % [state.get_faction(city.owner_id).faction_name,
				_troop_summary(city.reserve) if not city.reserve.is_empty() else "none"])
	return "\n".join(lines)


# --- Settings (Options panel) ---

## Music volume and the season effect switches, kept between games in user://settings.cfg.
func _load_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)  # a missing file just leaves the defaults
	music.set_volume(float(cfg.get_value("audio", "music_volume", music.volume)))
	music.set_muted(bool(cfg.get_value("audio", "music_muted", false)))
	season_fx.effects_enabled = bool(cfg.get_value("view", "season_effects", true))
	season_fx.transition_enabled = bool(cfg.get_value("view", "season_transition", season_fx.transition_enabled))
	_turn_banner = bool(cfg.get_value("view", "turn_banner", true))
	_idle_prompt = bool(cfg.get_value("play", "idle_prompt", true))
	_show_debug = bool(cfg.get_value("play", "show_debug", true))
	_fullscreen = bool(cfg.get_value("screen", "fullscreen", false))
	_ui_scale = float(cfg.get_value("screen", "ui_scale", 1.0))
	for key in ["fullscreen", "ui_scale", "show_debug"]:
		_apply_setting(key)
	menus.set_settings(_settings())


func _settings() -> Dictionary:
	return {
		"music_volume": music.volume, "music_muted": music.muted,
		"season_effects": season_fx.effects_enabled, "season_transition": season_fx.transition_enabled,
		"turn_banner": _turn_banner, "idle_prompt": _idle_prompt, "show_debug": _show_debug,
		"fullscreen": _fullscreen, "ui_scale": _ui_scale,
	}


## A change on the Settings screen (menus.gd): apply it and save.
func _on_setting_changed(key: String, value: Variant) -> void:
	match key:
		"music_volume":
			music.set_volume(float(value))
			if float(value) > 0.0 and music.muted:
				music.set_muted(false)
				menus.set_settings(_settings())
		"music_muted":
			music.set_muted(bool(value))
		"season_effects":
			season_fx.effects_enabled = bool(value)
		"season_transition":
			season_fx.transition_enabled = bool(value)
			map_view.animate_seasons = bool(value)
			map_view.finish_season_sweep()
		"turn_banner":
			_turn_banner = bool(value)
		"idle_prompt":
			_idle_prompt = bool(value)
		"show_debug":
			_show_debug = bool(value)
		"fullscreen":
			_fullscreen = bool(value)
		"ui_scale":
			_ui_scale = float(value)
	_apply_setting(key)
	_save_settings()


func _apply_setting(key: String) -> void:
	match key:
		"show_debug":
			hud.set_debug_visible(_show_debug)
		"fullscreen":
			if _fullscreen != (DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN):
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if _fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
		"ui_scale":
			get_tree().root.content_scale_factor = clampf(_ui_scale, 0.75, 1.5)


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "music_volume", music.volume)
	cfg.set_value("audio", "music_muted", music.muted)
	cfg.set_value("view", "season_effects", season_fx.effects_enabled)
	cfg.set_value("view", "season_transition", season_fx.transition_enabled)
	cfg.set_value("view", "turn_banner", _turn_banner)
	cfg.set_value("play", "idle_prompt", _idle_prompt)
	cfg.set_value("play", "show_debug", _show_debug)
	cfg.set_value("screen", "fullscreen", _fullscreen)
	cfg.set_value("screen", "ui_scale", _ui_scale)
	cfg.save(SETTINGS_PATH)
