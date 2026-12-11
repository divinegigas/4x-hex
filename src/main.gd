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
## Selected player unit (its reach is highlighted; tapping a reachable tile moves it).
var selected_unit_id: int = -1
## While choosing where to build: the improvement id and the building city's id.
var build_improvement_id: String = ""
var build_city_id: int = -1

const REACH_COLOR := Color("#9fd3ff")
const BUILD_COLOR := Color("#7ee07e")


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
	map_view.tile_selected.connect(_on_tile_selected)
	hud.end_round_pressed.connect(_on_end_round)
	hud.new_map_pressed.connect(func() -> void: _start_game(0))
	hud.map_type_pressed.connect(_on_map_type_pressed)
	map_type = str(data.setup.get("map_type", "continents"))
	hud.show_map_type(data.map_type_name(map_type))
	hud.ravage_pressed.connect(_on_ravage)
	hud.pace_selected.connect(_on_pace_selected)
	hud.rations_selected.connect(_on_rations_selected)
	hud.action_pressed.connect(_on_action)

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
	_cancel_build()
	hud.hide_tile()
	hud.hide_actions()
	_refresh_round()
	# Start looking at the capital, with it selected so its numbers are visible.
	if not state.cities.is_empty():
		var capital := state.cities[0]
		camera.position = map_view.world_pos_of(capital.coord)
		camera.zoom = Vector2.ONE
		map_view.select_at_world(map_view.world_pos_of(capital.coord))
	print("New %s map, seed %d" % [data.map_type_name(map_type), map_seed])


## Cycle to the next map type and generate a fresh map of it.
func _on_map_type_pressed() -> void:
	var ids := data.map_type_ids()
	var i := ids.find(map_type)
	map_type = ids[(i + 1) % ids.size()]
	hud.show_map_type(data.map_type_name(map_type))
	_start_game(0)


func _on_tapped(screen_pos: Vector2) -> void:
	map_view.select_at_world(camera.screen_to_world(screen_pos))


func _on_end_round() -> void:
	_cancel_build()
	state.end_round()


func _on_season_changed(_season_id: String) -> void:
	_refresh_round()
	map_view.queue_redraw()
	if map_view.has_selection:
		_show_selection(map_view.selected)


func _on_tile_selected(c: Vector2i) -> void:
	# Choosing a build site: a highlighted tile builds, anything else cancels.
	if build_improvement_id != "":
		var city := state.get_city(build_city_id)
		var imp_id := build_improvement_id
		_cancel_build()
		if city != null and state.build_improvement(city, imp_id, c):
			hud.show_message("%s built a %s" % [city.city_name, data.improvement_name(imp_id).to_lower()])
			_refresh_round()
		elif city != null:
			hud.show_message("Build cancelled")
	# A selected unit moves to a reachable tile it was tapped onto.
	var unit = state.get_unit(selected_unit_id)
	if unit != null and unit.coord != c and state.reachable(unit).has(c):
		state.move_unit(unit, c)
		map_view.set_selected(c)
	_show_selection(c)


## Tile info, city controls and the actions panel for tile `c`.
func _show_selection(c: Vector2i) -> void:
	hud.show_tile(_describe_tile(c))
	var city := state.city_at(c)
	if city != null and city.owner_id == 0:
		hud.show_city_controls(city.pace, city.rations)
	else:
		hud.hide_city_controls()

	var notes: PackedStringArray = []
	var actions: Array = []
	var unit = state.unit_at(c)
	if unit != null and unit.owner_id == 0:
		selected_unit_id = unit.id
		var reach: Dictionary = state.reachable(unit)
		map_view.set_highlights(reach.keys(), REACH_COLOR)
		if unit.moves_left > 0.0:
			notes.append("%s: tap a blue tile to move" % data.unit_name(unit.type_id))
		else:
			notes.append("%s: no moves left this round" % data.unit_name(unit.type_id))
		if data.unit_type(unit.type_id).has("founds_city"):
			var why := state.can_found_city(unit)
			actions.append({"id": "found", "label": "Found city here", "enabled": why == ""})
			if why != "":
				notes.append(why)
	else:
		selected_unit_id = -1
		map_view.clear_highlights()

	if city != null and city.owner_id == 0:
		var t: Dictionary = data.unit_type("settler")
		var why_train := state.can_train(city, "settler")
		actions.append({"id": "train:settler", "label": "Train %s\n%s" % [data.unit_name("settler"), _cost_text(t.get("train_cost", {}), float(t.get("train_population", 0.0)))], "enabled": why_train == ""})
		if why_train != "" and why_train != "Move the unit out of the city first":
			notes.append("Train: " + why_train)
		for imp_id in data.improvements:
			var imp: Dictionary = data.improvement(imp_id)
			var ok := state.can_afford_improvement(city, imp_id) == "" and not state.improvement_sites(city, imp_id).is_empty()
			actions.append({"id": "build:" + imp_id, "label": "%s\n%s" % [str(imp.get("short_name", imp.get("name", imp_id))), _cost_text(imp.get("cost", {}), 0.0)], "enabled": ok})
		if city.built_this_round:
			notes.append("Already built this round")
	hud.show_actions("\n".join(notes), actions)


func _cost_text(cost: Dictionary, people: float) -> String:
	var parts: PackedStringArray = []
	for k in ["food", "wood", "stone", "gold"]:
		if cost.has(k):
			parts.append("%d %s" % [roundi(float(cost[k])), k])
	if people > 0.0:
		parts.append("%d pop" % roundi(people))
	return " · ".join(parts)


func _on_action(action_id: String) -> void:
	if not map_view.has_selection:
		return
	var c: Vector2i = map_view.selected
	if action_id == "found":
		var unit = state.get_unit(selected_unit_id)
		if unit == null:
			return
		var city = state.found_city_with(unit)
		if city != null:
			hud.show_message("%s founded" % city.city_name)
	elif action_id.begins_with("train:"):
		var city = state.city_at(c)
		if city != null and state.train_unit(city, action_id.trim_prefix("train:")) != null:
			hud.show_message("%s trained in %s" % [data.unit_name(action_id.trim_prefix("train:")), city.city_name])
	elif action_id.begins_with("build:"):
		var city = state.city_at(c)
		if city == null:
			return
		var imp_id := action_id.trim_prefix("build:")
		var sites: Array[Vector2i] = state.improvement_sites(city, imp_id)
		if sites.is_empty():
			hud.show_message("Nowhere to build a %s" % data.improvement_name(imp_id).to_lower())
			return
		build_improvement_id = imp_id
		build_city_id = city.id
		map_view.set_highlights(sites, BUILD_COLOR)
		hud.hide_actions()
		hud.show_message("Tap a green tile to build the %s" % data.improvement_name(imp_id).to_lower())
		return
	_refresh_round()
	map_view.queue_redraw()
	_show_selection(c)


func _cancel_build() -> void:
	build_improvement_id = ""
	build_city_id = -1
	if map_view != null:
		map_view.clear_highlights()


func _selected_city():
	if not map_view.has_selection:
		return null
	return state.city_at(map_view.selected)


func _on_pace_selected(pace_id: String) -> void:
	var city = _selected_city()
	if city != null and state.set_city_pace(city, pace_id):
		_on_tile_selected(city.coord)


func _on_rations_selected(rations_id: String) -> void:
	var city = _selected_city()
	if city != null and state.set_city_rations(city, rations_id):
		_on_tile_selected(city.coord)


func _on_ravage() -> void:
	if not map_view.has_selection:
		return
	state.map.get_tile(map_view.selected).ravaged_seasons = 2
	map_view.queue_redraw()
	_on_tile_selected(map_view.selected)


func _refresh_round() -> void:
	var player := state.get_faction(0)
	if player != null:
		hud.show_treasury("Gold %d  ·  Wood %d  ·  Stone %d" % [
			roundi(player.treasury["gold"]), roundi(player.treasury["wood"]), roundi(player.treasury["stone"])])
	hud.show_round("Year %d  ·  %s  ·  Round %d" % [
		state.year(), data.season_name(state.season()), state.round_number])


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
		lines.append("%s  ·  moves %.1f / %.0f" % [data.unit_name(unit.type_id), unit.moves_left, state.unit_max_moves(unit)])
	if tile.savage_spawn:
		lines.append("Savage lair")
	if tile.is_ravaged():
		lines.append("Ravaged: %d more season(s)" % tile.ravaged_seasons)
	var city := state.city_at(c)
	if city != null:
		lines.append("")
		lines.append_array(_describe_city(city))
	return "\n".join(lines)


## The city's numbers for the round in progress, with the math shown.
func _describe_city(city) -> PackedStringArray:
	var r := state.project_city(city)
	var prod: Dictionary = r["production"]
	var lines: PackedStringArray = []
	lines.append("— %s —" % city.city_name)
	lines.append("Population %.1f  →  %.1f" % [r["population_before"], r["population_after"]])
	lines.append("Stamina %d%%  →  %d%%     Morale %d  →  %d" % [
		roundi(r["stamina_before"]), roundi(r["stamina_after"]), roundi(r["morale_before"]), roundi(r["morale_after"])])
	var why: PackedStringArray = []
	var changes: Dictionary = r["morale_changes"]
	for k in changes:
		why.append("%s %+d" % [k, roundi(changes[k])])
	if not why.is_empty():
		lines.append("   morale: " + ", ".join(why))
	lines.append("Output ×%.2f  (pace ×%.2f · morale ×%.2f)   manpower also ×%.2f stamina" % [
		r["output_multiplier"], r["pace_multiplier"], r["morale_multiplier"], r["stamina_multiplier"]])
	var cap: float = r["food_cap"]
	lines.append("Food %.1f / %s   +%.1f grown  −%.1f eaten  →  %.1f" % [
		r["food_before"], ("%d" % cap) if cap < INF else "∞", prod["food"], r["food_eaten"], r["food_after"]])
	if float(r["food_wasted"]) > 0.0:
		lines.append("   %.1f food spoils (storage full)" % r["food_wasted"])
	if float(r["ration_multiplier"]) != 1.0:
		lines.append("   eating ×%.1f (%s)" % [r["ration_multiplier"], data.rations(city.rations).get("name", city.rations)])
	if r["starving"]:
		lines.append("   STARVING: short %.1f food, population shrinks" % r["food_shortfall"])
	if float(r["rebellion_chance"]) > 0.0:
		lines.append("   REBELLION RISK %d%% this round" % roundi(float(r["rebellion_chance"]) * 100.0))
	if city.last_report.get("rebelled", false):
		lines.append("   %.1f people rebelled last round" % float(city.last_report["rebels"]))
	lines.append("Manpower %.1f  (+%.1f)" % [city.manpower, r["manpower_produced"]])
	lines.append("Per round: Gold %+.1f · Wood %+.1f · Stone %+.1f" % [prod["gold"], prod["wood"], prod["stone"]])
	var upkeep: Dictionary = r.get("upkeep", {})
	if float(upkeep.get("gold", 0.0)) > 0.0 or float(upkeep.get("food", 0.0)) > 0.0:
		lines.append("   after upkeep: %.1f food, %.1f gold" % [upkeep.get("food", 0.0), upkeep.get("gold", 0.0)])
	lines.append("(%d tiles worked · %s)" % [r["tiles_worked"], data.season_name(state.season())])
	return lines
