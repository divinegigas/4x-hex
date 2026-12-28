## Times what the player waits on: each end-of-turn step, the new-turn work
## (main._after_round), selecting units and the map refresh. Needs a display
## for real meshes, e.g.:
##   xvfb-run -a godot --rendering-driver opengl3 --resolution 1280x720 \
##       -s res://tools/turn_timing.gd -- <turns>
## Prints one line per measure, in milliseconds.
extends SceneTree

var main: Node
var frame := 0
var turns := 8
var started := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		turns = int(args[0])
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _ms(t0: int) -> float:
	return float(Time.get_ticks_usec() - t0) / 1000.0


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 20:
		main.menus._on_start()
		return false
	if frame < 60 or started:
		return false
	started = true
	var s = main.state
	var totals := {}
	var t0 := 0
	for turn in turns:
		var steps: Array = s.end_round_steps()
		for i in steps.size():
			t0 = Time.get_ticks_usec()
			(steps[i] as Callable).call()
			totals["step %d" % i] = float(totals.get("step %d" % i, 0.0)) + _ms(t0)
		t0 = Time.get_ticks_usec()
		main.map_view.refresh()
		totals["refresh after steps"] = float(totals.get("refresh after steps", 0.0)) + _ms(t0)
		t0 = Time.get_ticks_usec()
		main._after_round()
		totals["after_round"] = float(totals.get("after_round", 0.0)) + _ms(t0)
		t0 = Time.get_ticks_usec()
		main.map_view.refresh()
		totals["map refresh"] = float(totals.get("map refresh", 0.0)) + _ms(t0)
		t0 = Time.get_ticks_usec()
		main.map_view.refresh()
		totals["map refresh again"] = float(totals.get("map refresh again", 0.0)) + _ms(t0)
		for type_id in ["army", "engineer"]:
			for u in s.units:
				if u.owner_id == 0 and u.type_id == type_id:
					t0 = Time.get_ticks_usec()
					main._select(u.coord, false)
					totals["select " + type_id] = float(totals.get("select " + type_id, 0.0)) + _ms(t0)
					break
	t0 = Time.get_ticks_usec()
	main.map_view._build_border_mesh()
	print("TIMING border mesh %8.1f ms" % _ms(t0))
	t0 = Time.get_ticks_usec()
	main.map_view._rebuild_band(main.map_view._bands[main.map_view._bands.size() / 2], s.season())
	print("TIMING one band %8.1f ms (of %d)" % [_ms(t0), main.map_view._bands.size()])
	t0 = Time.get_ticks_usec()
	main.map_view._collect_merged_groups()
	print("TIMING merged groups %8.1f ms" % _ms(t0))
	for k in totals:
		print("TIMING %-16s %8.1f ms a turn" % [k, float(totals[k]) / turns])
	print("TIMING units %d cities %d" % [s.units.size(), s.cities.size()])
	return true
