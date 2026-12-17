## AI-vs-AI run (build step 12): starts a game on the real map for a seed,
## lets the player sit still, plays N rounds and prints how the rivals grow,
## what they fight and how long each end of turn takes. Headless:
##   godot --headless -s res://tools/rival_sim.gd -- <seed> <rounds> [no_rivals]
## "no_rivals" turns the rivals off, to compare turn times.
extends SceneTree

const GameData = preload("res://src/sim/game_data.gd")
const GameSetup = preload("res://src/sim/game_setup.gd")
const MapGenerator = preload("res://src/sim/map_generator.gd")
const Rivals = preload("res://src/sim/rivals.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := int(args[0]) if args.size() > 0 else 2024
	var rounds := int(args[1]) if args.size() > 1 else 80
	var data := GameData.new()
	if args.size() > 2 and args[2] == "no_rivals":
		data.rivals["enabled"] = false
	if not data.errors.is_empty():
		print("DATA ERRORS: ", data.errors)
	var map := MapGenerator.generate(data, seed_value)
	var t0 := Time.get_ticks_msec()
	var state := GameSetup.start(data, map)
	print("setup %d ms; rivals %d" % [Time.get_ticks_msec() - t0, Rivals.all(state).size()])
	for f in Rivals.all(state):
		var cap = Rivals.cities_of(state, f)[0]
		print("  %s (%s) at %s, %d tiles from your capital" % [f.faction_name, f.race_id, cap.coord, cap.coord.distance_to(state.cities[0].coord)])
	var times: Array = []
	var counts := {}
	for r in rounds:
		var t := Time.get_ticks_usec()
		state.end_round()
		times.append((Time.get_ticks_usec() - t) / 1000.0)
		for e in state.last_round_events:
			var k := str(e["kind"])
			if k.begins_with("rival_"):
				counts[k] = int(counts.get(k, 0)) + 1
				if k in ["rival_war", "rival_fallen", "rival_bounty"]:
					print("  round %d: %s %s" % [state.round_number - 1, k, e])
				if k == "rival_attack":
					var rep: Dictionary = e["report"]
					print("  round %d: %s attacks %s (%s) -> %s%s" % [state.round_number - 1, state.get_faction(int(rep["attacker_owner"])).faction_name, rep.get("defender_name", "?"), rep["kind"], rep.get("winner", "?"), " CAPTURED" if rep.get("captured", false) else ""])
		if (r + 1) % 20 == 0:
			_summary(state, times)
			if OS.get_cmdline_user_args().has("probe"):
				_probe(state)
	times.sort()
	var total := 0.0
	for x in times:
		total += x
	print("turn ms: mean %.1f, median %.1f, p90 %.1f, max %.1f" % [total / times.size(), times[times.size() / 2], times[int(times.size() * 0.9)], times[-1]])
	print("events: ", counts)
	quit()


func _summary(state, times: Array) -> void:
	var recent := 0.0
	for i in range(maxi(0, times.size() - 20), times.size()):
		recent += times[i]
	print("-- round %d (last 20 turns mean %.1f ms) --" % [state.round_number, recent / 20.0])
	for f in state.factions:
		var mine: Array = state.cities.filter(func(c) -> bool: return c.owner_id == f.id)
		if mine.is_empty() and not f.is_rival:
			continue
		var pop := 0.0
		var reserve := 0
		for c in mine:
			pop += c.population
			reserve += c.reserve.size()
		var armies: Array = state.units.filter(func(u) -> bool: return u.owner_id == f.id and u.type_id == "army")
		var in_field := 0
		for a in armies:
			in_field += a.troops.size()
		var kind := "rival" if f.is_rival else ("player" if f.is_player else ("city state" if f.is_city_state else "other"))
		print("  %-16s %-10s cities %d pop %.0f reserve %d armies %d (%d units) gold %.0f%s" % [f.faction_name, kind, mine.size(), pop, reserve, armies.size(), in_field, float(f.treasury.get("gold", 0.0)), " FALLEN" if f.ai.get("fallen", false) else ""])


func _probe(state) -> void:
	for f in Rivals.alive(state):
		var mine: Array = Rivals.cities_of(state, f)
		var gens: Array = state.generals.filter(func(g) -> bool: return g.owner_id == f.id and g.superior_id < 0)
		print("  probe %s: generals %s pool %d, targets %s, ai targets %s" % [f.faction_name, gens.map(func(g) -> String: return "L%d %s" % [g.level, "army" if g.army_id >= 0 else "city %d" % g.city_id]), f.general_pool.size(), Rivals.war_targets(state, f, mine).slice(0, 3), f.ai.get("targets", {})])
		for u in Rivals.units_of(state, f, "army"):
			print("    army %d at %s troops %d health %.2f morale %.0f" % [u.id, u.coord, u.troops.size(), Rivals.army_health(state, u), u.morale])
			for t in Rivals.war_targets(state, f, mine).slice(0, 3):
				var c: Vector2i = t["coord"]
				var city = state.city_at(c)
				print("      target %s %s owner %s path %d supply-at-target %s" % [c, city.city_name, state.get_faction(city.owner_id).faction_name, state.find_path(u.coord, c).size(), state.in_supply(f.id, c)])
