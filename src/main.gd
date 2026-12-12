## Entry point: wires the simulation (src/sim) to the view (src/view) and HUD (src/ui).
extends Node

const GameData = preload("res://src/sim/game_data.gd")
const GameState = preload("res://src/sim/game_state.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapView = preload("res://src/view/map_view.gd")
const CameraController = preload("res://src/view/camera_controller.gd")
const Hud = preload("res://src/ui/hud.gd")

var data: GameData
var state: GameState
var map_view: MapView
var camera: CameraController
var hud: Hud
var map_type: String
## Selected player unit (its reach is highlighted; right-click moves it).
var selected_unit_id: int = -1
## The actions shown for the current selection, so number keys can press them.
var _actions: Array = []
## When a unit stands in one of your cities, the first click shows the unit and
## a second click on the same tile shows the city.
var _focus_city := false

const REACH_COLOR := Color("#9fd3ff")
const BUILD_COLOR := Color("#7ee07e")
const CITY_COLOR := Color(0.91, 0.76, 0.35, 0.55)


func _ready() -> void:
	data = GameData.new()
	for err in data.errors:
		push_error(err)

	map_view = MapView.new()
	add_child(map_view)
	camera = CameraController.new()
	add_child(camera)
	camera.make_current()
	hud = Hud.new()
	add_child(hud)

	camera.ui_hit_test = hud.covers
	camera.tapped.connect(_on_tapped)
	camera.clicked.connect(_on_clicked)
	camera.right_clicked.connect(_on_right_clicked)
	camera.hovered.connect(_on_hovered)
	hud.end_round_pressed.connect(_on_end_round)
	hud.new_map_pressed.connect(func() -> void: _start_game(0))
	hud.map_type_pressed.connect(_on_map_type_pressed)
	hud.next_unit_pressed.connect(_select_next_unit)
	map_type = str(data.setup.get("map_type", "continents"))
	hud.show_map_type(data.map_type_name(map_type))
	hud.ravage_pressed.connect(_on_ravage)
	hud.action_pressed.connect(_on_action)
	hud.city_screen_closed.connect(_deselect)

	_start_game(int(data.setup.get("seed", 0)))


## map_seed 0 picks a random seed.
func _start_game(map_seed: int) -> void:
	if map_seed == 0:
		map_seed = randi_range(1, 2147483647)
	var map := MapGenerator.generate(data, map_seed, {"map_type": map_type})
	state = GameSetup.start(data, map)
	state.season_changed.connect(_on_season_changed)
	map_view.bind(state)
	camera.frame(map_view.world_rect())
	selected_unit_id = -1
	map_view.clear_highlights()
	hud.hide_tile()
	hud.hide_actions()
	_refresh_round()
	# Start looking at the capital, with it selected so its numbers are visible.
	if not state.cities.is_empty():
		var capital := state.cities[0]
		camera.position = map_view.world_pos_of(capital.coord)
		camera.zoom = Vector2.ONE
		_select(capital.coord)
	print("New %s map, seed %d" % [data.map_type_name(map_type), map_seed])


## Cycle to the next map type and generate a fresh map of it.
func _on_map_type_pressed() -> void:
	var ids := data.map_type_ids()
	var i := ids.find(map_type)
	map_type = ids[(i + 1) % ids.size()]
	hud.show_map_type(data.map_type_name(map_type))
	_start_game(0)


# --- Pointer and keyboard ---

func _tile_under(screen_pos: Vector2) -> Variant:
	return map_view.tile_at_world(camera.screen_to_world(screen_pos))


## PC left click: select whatever is on the tile.
func _on_clicked(screen_pos: Vector2) -> void:
	var c = _tile_under(screen_pos)
	if c != null:
		_select(c)


## PC right click: move the selected unit there.
func _on_right_clicked(screen_pos: Vector2) -> void:
	var c = _tile_under(screen_pos)
	var unit = state.get_unit(selected_unit_id)
	if c == null or unit == null or c == unit.coord:
		return
	if state.reachable(unit).has(c):
		_move_selected(c)
	elif unit.job != "":
		hud.show_message("%s are busy building" % data.unit_name(unit.type_id))
	elif unit.moves_left <= 0.0:
		hud.show_message("%s have no moves left this round" % data.unit_name(unit.type_id))
	else:
		hud.show_message("Too far, or the way is blocked")


## Touch (Android, later): a tap on a reachable tile moves the selected unit,
## any other tap selects.
func _on_tapped(screen_pos: Vector2) -> void:
	var c = _tile_under(screen_pos)
	if c == null:
		return
	var unit = state.get_unit(selected_unit_id)
	if unit != null and c != unit.coord and state.reachable(unit).has(c):
		_move_selected(c)
	else:
		_select(c)


func _on_hovered(screen_pos: Vector2) -> void:
	map_view.set_hover(null if hud.covers(screen_pos) else _tile_under(screen_pos))


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var key: int = event.keycode
	if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_SPACE:
		_on_end_round()
	elif key == KEY_TAB:
		_select_next_unit()
	elif key == KEY_ESCAPE:
		_deselect()
	elif key >= KEY_1 and key <= KEY_9:
		var i := key - KEY_1
		if hud.city_screen_open():
			var id := hud.city_action_id(i)
			var a := _find_action(id)
			if id != "" and bool(a.get("enabled", true)):
				_on_action(id)
		elif i < _actions.size() and bool(_actions[i].get("enabled", true)):
			_on_action(str(_actions[i]["id"]))
	elif (key == KEY_Q or key == KEY_E) and hud.city_screen_open():
		hud.cycle_city_tab(-1 if key == KEY_Q else 1)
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


## Select the player's next unit that can still move (Tab), and look at it.
func _select_next_unit() -> void:
	var mine: Array = state.units.filter(func(u) -> bool: return u.owner_id == 0 and u.job == "" and u.moves_left > 0.0)
	if mine.is_empty():
		hud.show_message("No units can act. Press Enter to end the round")
		return
	var pick = mine[0]
	for i in mine.size():
		if mine[i].id == selected_unit_id:
			pick = mine[(i + 1) % mine.size()]
			break
	camera.position = map_view.world_pos_of(pick.coord)
	_select(pick.coord, false)


func _on_end_round() -> void:
	state.end_round()
	_refresh_round()
	var news: PackedStringArray = []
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
		if e["kind"] == "trained":
			var u = state.get_unit(int(e["unit_id"]))
			if u != null:
				news.append("%s ready in %s" % [data.unit_name(u.type_id), where])
		elif e["kind"] == "built":
			news.append("%s finished for %s" % [data.improvement_name(str(e["improvement"])), where])
		elif e["kind"] == "border":
			news.append("%s's border grew to %d tiles" % [where, int(e["radius"])])
	if not news.is_empty():
		hud.show_message(" · ".join(news))


func _on_season_changed(_season_id: String) -> void:
	_refresh_round()
	map_view.queue_redraw()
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
	map_view.clear_highlights()
	if unit != null and unit.owner_id == 0 and not (both and _focus_city):
		selected_unit_id = unit.id
		var uname := data.unit_name(unit.type_id)
		var reach: Dictionary = state.reachable(unit)
		map_view.set_highlights(reach.keys(), REACH_COLOR)
		var builds := bool(data.unit_type(unit.type_id).get("builds", false))
		if unit.job != "":
			notes.append("%s: building a %s, %d round%s left" % [uname, data.improvement_name(unit.job).to_lower(), unit.job_rounds_left, "" if unit.job_rounds_left == 1 else "s"])
			actions.append({"id": "stop", "label": "Stop building", "detail": "The work and its cost are lost"})
		elif unit.moves_left > 0.0:
			notes.append("%s: right-click a blue tile to move" % uname)
		else:
			notes.append("%s: no moves left this round" % uname)
		if data.unit_type(unit.type_id).has("founds_city"):
			var why := state.can_found_city(unit)
			actions.append({"id": "found", "label": "Found city here", "detail": "Uses up the settlers", "enabled": why == "", "why": why})
		if builds and unit.job == "":
			var sites: Array = []
			for t in reach.keys() + [unit.coord]:
				for imp_id in data.improvements:
					if state.improvement_city(0, imp_id, t) != null:
						sites.append(t)
						break
			map_view.add_highlights(sites, BUILD_COLOR)
			if not sites.is_empty():
				notes.append("Green tiles can be built on")
			for imp_id in data.improvements:
				var imp: Dictionary = data.improvement(imp_id)
				var why := state.can_build(unit, imp_id)
				actions.append({"id": "build:" + imp_id, "label": "Build %s" % str(imp.get("name", imp_id)).to_lower(),
					"detail": _cost_text(imp.get("cost", {}), 0.0, state.build_rounds(imp_id)), "enabled": why == "", "why": why})
		if both:
			notes.append("Click the tile again for %s" % city.city_name)
	else:
		selected_unit_id = -1

	if show_city:
		_actions = _city_actions(city)
		hud.hide_actions()
		var title := city.city_name
		if both:
			title += "  ·  click the tile again for the %s" % data.unit_name(unit.type_id).to_lower()
		hud.show_city_screen(title, _city_pages(city))
		map_view.set_highlights(_border_tiles(city), CITY_COLOR)
		return
	hud.hide_city_screen()
	_actions = actions
	hud.show_actions("\n".join(notes), actions)


## Every action the city screen offers (all tabs), so number keys can check them.
func _city_actions(city) -> Array:
	var all: Array = _train_actions(city)
	all.append(_buy_border_action(city))
	return all


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if str(a.get("id", "")) == id:
			return a
	return {}


func _train_actions(city) -> Array:
	var actions: Array = []
	for type_id in ["settler", "engineer"]:
		var t: Dictionary = data.unit_type(type_id)
		var why := state.can_train(city, type_id)
		actions.append({"id": "train:" + type_id, "label": "Train %s" % data.unit_name(type_id),
			"detail": _cost_text(t.get("train_cost", {}), float(t.get("train_population", 0.0)), state.train_rounds(type_id)),
			"enabled": why == "", "why": why})
	return actions


func _buy_border_action(city) -> Dictionary:
	var why := state.can_buy_border(city)
	var free := state.free_tiles_in_next_ring(city)
	return {"id": "buy_border", "label": "Buy the next ring of land",
		"detail": "%d gold · claims %d free tile%s" % [roundi(state.border_buy_cost(city)), free, "" if free == 1 else "s"],
		"enabled": why == "", "why": why}


## Tiles this city claims, for the map highlight while its screen is open.
func _border_tiles(city) -> Array:
	var out: Array = []
	for c in state.map.tiles:
		if state.map.get_tile(c).city_id == city.id:
			out.append(c)
	return out


## The four city tabs: Production, Population, Agriculture, Economics.
func _city_pages(city) -> Dictionary:
	var r := state.project_city(city)
	var prod: Dictionary = r["production"]
	var plural := func(n: int) -> String: return "" if n == 1 else "s"

	# Production: what is being made now, what can be made, and the work pace.
	var production: Array = [{"heading": "In production"}]
	var now: PackedStringArray = []
	if city.training != "":
		now.append("Training %s: %d round%s left" % [data.unit_name(city.training), city.training_rounds_left, plural.call(city.training_rounds_left)])
	for u in state.units:
		if u.job != "" and u.job_city_id == city.id:
			now.append("%s at (%d, %d): %d round%s left, by %s" % [data.improvement_name(u.job), u.coord.x, u.coord.y,
				u.job_rounds_left, plural.call(u.job_rounds_left), data.unit_name(u.type_id)])
	if now.is_empty():
		now.append("Nothing is being made right now.")
	production.append({"text": "\n".join(now)})
	production.append({"heading": "Available"})
	production.append({"actions": _train_actions(city)})
	var imps: PackedStringArray = []
	for imp_id in data.improvements:
		imps.append("%s (%d rounds)" % [data.improvement_name(imp_id).to_lower(), state.build_rounds(imp_id)])
	production.append({"text": "Engineers build " + ", ".join(imps) + ". Select an Engineers unit on a green tile next to the city."})
	production.append({"heading": "Work pace"})
	production.append({"choice": "pace", "title": "Pace", "options": [["low", "Low"], ["normal", "Normal"], ["high", "High"]], "selected": city.pace})
	var pace: Dictionary = data.pace(city.pace)
	production.append({"text": "Output ×%.2f · stamina %+d a round" % [float(pace.get("output", 1.0)), roundi(float(pace.get("stamina", 0.0)))]})
	production.append({"text": "All output ×%.2f now (pace ×%.2f · morale ×%.2f)" % [r["output_multiplier"], r["pace_multiplier"], r["morale_multiplier"]]})

	# Population: people, stamina, morale, manpower and the border.
	var population: Array = [{"heading": "People"}]
	var lines: PackedStringArray = []
	lines.append("Population %.1f  →  %.1f" % [r["population_before"], r["population_after"]])
	lines.append("Stamina %d%%  →  %d%%" % [roundi(r["stamina_before"]), roundi(r["stamina_after"])])
	lines.append("Morale %d  →  %d" % [roundi(r["morale_before"]), roundi(r["morale_after"])])
	var why: PackedStringArray = []
	var changes: Dictionary = r["morale_changes"]
	for k in changes:
		why.append("%s %+d" % [k, roundi(changes[k])])
	if not why.is_empty():
		lines.append("   morale: " + ", ".join(why))
	if float(r["rebellion_chance"]) > 0.0:
		lines.append("REBELLION RISK %d%% this round" % roundi(float(r["rebellion_chance"]) * 100.0))
	if city.last_report.get("rebelled", false):
		lines.append("%.1f people rebelled last round" % float(city.last_report["rebels"]))
	lines.append("Manpower %.1f  (+%.1f a round, ×%.2f stamina)" % [city.manpower, r["manpower_produced"], r["stamina_multiplier"]])
	population.append({"text": "\n".join(lines)})
	population.append({"heading": "Borders"})
	var high := data.border_value("high_morale", 120.0)
	var per_ring := data.border_value("population_per_ring", 2.0)
	var blines: PackedStringArray = []
	blines.append("Control range %d tiles · %d tiles claimed, %d worked" % [city.border_radius, r["tiles_claimed"], r["tiles_worked"]])
	if city.border_radius >= state.border_max_radius():
		blines.append("The border is at its widest.")
	else:
		blines.append("Next ring: %.1f of %d new people" % [city.border_progress, roundi(per_ring)])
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
	flines.append("Stored %.1f / %s" % [r["food_before"], ("%d" % cap) if cap < INF else "∞"])
	flines.append("Grown +%.1f  ·  eaten −%.1f  ·  next round %.1f" % [prod["food"], r["food_eaten"], r["food_after"]])
	if float(r["food_wasted"]) > 0.0:
		flines.append("%.1f food spoils (storage full)" % r["food_wasted"])
	if r["starving"]:
		flines.append("STARVING: short %.1f food, population shrinks" % r["food_shortfall"])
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
	agriculture.append({"text": "Each person eats ×%.1f · stamina %+d, morale %+d a round" % [
		float(rat.get("food_use", 1.0)), roundi(float(rat.get("stamina", 0.0))), roundi(float(rat.get("morale", 0.0)))]})

	# Economics: a placeholder until trade and taxes exist.
	var economics: Array = [{"heading": "This city each round"}]
	var elines: PackedStringArray = []
	elines.append("Gold %+.1f · Wood %+.1f · Stone %+.1f" % [prod["gold"], prod["wood"], prod["stone"]])
	var upkeep: Dictionary = r.get("upkeep", {})
	if float(upkeep.get("gold", 0.0)) > 0.0 or float(upkeep.get("food", 0.0)) > 0.0:
		elines.append("After upkeep of %.1f food and %.1f gold" % [upkeep.get("food", 0.0), upkeep.get("gold", 0.0)])
	economics.append({"text": "\n".join(elines)})
	economics.append({"text": "Taxes, trade and markets will live here later."})

	return {"production": production, "population": population, "agriculture": agriculture, "economics": economics}


func _cost_text(cost: Dictionary, people: float, rounds: int) -> String:
	var parts: PackedStringArray = []
	for k in ["food", "wood", "stone", "gold"]:
		if cost.has(k):
			parts.append("%d %s" % [roundi(float(cost[k])), k])
	if people > 0.0:
		parts.append("%d population" % roundi(people))
	parts.append("%d round%s" % [rounds, "" if rounds == 1 else "s"])
	return " · ".join(parts)


func _on_action(action_id: String) -> void:
	if not map_view.has_selection:
		return
	var c: Vector2i = map_view.selected
	var unit = state.get_unit(selected_unit_id)
	if action_id == "found":
		if unit == null:
			return
		var city = state.found_city_with(unit)
		if city != null:
			hud.show_message("%s founded" % city.city_name)
	elif action_id == "stop":
		if unit != null:
			state.stop_building(unit)
			hud.show_message("Work stopped")
	elif action_id.begins_with("train:"):
		var city = state.city_at(c)
		var type_id := action_id.trim_prefix("train:")
		if city != null and state.start_training(city, type_id):
			hud.show_message("%s will be ready in %s in %d rounds" % [data.unit_name(type_id), city.city_name, state.train_rounds(type_id)])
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
			hud.show_message("%s's border now reaches %d tiles" % [city.city_name, city.border_radius])
	elif action_id.begins_with("build:"):
		var imp_id := action_id.trim_prefix("build:")
		if unit != null and state.start_building(unit, imp_id):
			hud.show_message("%s started: ready in %d rounds" % [data.improvement_name(imp_id), state.build_rounds(imp_id)])
	_refresh_round()
	map_view.queue_redraw()
	_show_selection(c)


func _on_ravage() -> void:
	if not map_view.has_selection:
		return
	state.map.get_tile(map_view.selected).ravaged_seasons = 2
	map_view.queue_redraw()
	_show_selection(map_view.selected)


func _refresh_round() -> void:
	var player := state.get_faction(0)
	if player != null:
		hud.show_treasury("Gold %d  ·  Wood %d  ·  Stone %d" % [
			roundi(player.treasury["gold"]), roundi(player.treasury["wood"]), roundi(player.treasury["stone"])])
	hud.show_round("Year %d  ·  %s, month %d  ·  Round %d" % [
		state.year(), data.season_name(state.season()), state.month_of_season(), state.round_number])


func _describe_tile(c: Vector2i) -> String:
	var tile := state.map.get_tile(c)
	var s := tile.stats(data, state.season())
	var lines: PackedStringArray = []
	lines.append("%s   (%d, %d)" % [data.terrain_name(tile.terrain), c.x, c.y])
	var water := data.terrain_water(tile.terrain)
	if water != "":
		lines.append("Fresh water" if water == "fresh" else "Salt water")
	if s["passable"]:
		lines.append("Move cost: %.1f" % s["move_cost"])
	else:
		lines.append("Impassable on foot")
	lines.append("Food %.1f · Wood %.1f · Stone %.1f · Gold %.1f" % [s["food"], s["wood"], s["stone"], s["gold"]])
	if tile.owner_id < 0:
		lines.append("Unclaimed")
	else:
		var owner_name := state.get_faction(tile.owner_id).faction_name
		var home := state.get_city(tile.city_id)
		lines.append("%s land%s" % [owner_name, (" (%s)" % home.city_name) if home != null else ""])
	if tile.improvement != "":
		lines.append(data.improvement_name(tile.improvement))
	var unit = state.unit_at(c)
	if unit != null:
		if unit.job != "":
			lines.append("%s  ·  building a %s (%d left)" % [data.unit_name(unit.type_id), data.improvement_name(unit.job).to_lower(), unit.job_rounds_left])
		else:
			lines.append("%s  ·  moves %.1f / %.0f" % [data.unit_name(unit.type_id), unit.moves_left, state.unit_max_moves(unit)])
	if tile.savage_spawn:
		lines.append("Savage lair")
	if tile.is_ravaged():
		lines.append("Ravaged: %d more season(s)" % tile.ravaged_seasons)
	var city := state.city_at(c)
	if city != null:
		lines.append("")
		lines.append("%s  ·  population %.1f  ·  morale %d  ·  food %d" % [city.city_name, city.population, roundi(city.morale), roundi(city.food)])
	return "\n".join(lines)
