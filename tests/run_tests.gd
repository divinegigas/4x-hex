## Headless test runner. From the project root:
##   godot --headless --import          (first run only, or after adding files)
##   godot --headless --script res://tests/run_tests.gd
## Runs every `test_*` method in TEST_FILES; exit code 1 on any failure.
extends SceneTree

const TEST_FILES := [
	"res://tests/test_hex.gd",
	"res://tests/test_seasons.gd",
	"res://tests/test_map.gd",
	"res://tests/test_iso.gd",
	"res://tests/test_economy.gd",
	"res://tests/test_condition.gd",
	"res://tests/test_units.gd",
	"res://tests/test_expansion.gd",
	"res://tests/test_districts_water.gd",
	"res://tests/test_savages.gd",
	"res://tests/test_mercenaries.gd",
	"res://tests/test_bounties.gd",
	"res://tests/test_city_states.gd",
	"res://tests/test_rivals.gd",
	"res://tests/test_market.gd",
	"res://tests/test_start_and_borders.gd",
	"res://tests/test_trade.gd",
	"res://tests/test_borders.gd",
	"res://tests/test_map_feedback.gd",
	"res://tests/test_citizens.gd",
	"res://tests/test_tile_art.gd",
	"res://tests/test_military.gd",
	"res://tests/test_generals.gd",
	"res://tests/test_commanders.gd",
	"res://tests/test_reinforcements.gd",
	"res://tests/test_camps.gd",
	"res://tests/test_army_orders.gd",
	"res://tests/test_battle.gd",
	"res://tests/test_supply.gd",
	"res://tests/test_presentation.gd",
	"res://tests/test_forecast.gd",
	"res://tests/test_ui_style.gd",
	"res://tests/test_hud.gd",
	"res://tests/test_new_game.gd",
	"res://tests/test_tech.gd",
	"res://tests/test_navy.gd",
]


func _initialize() -> void:
	var total := 0
	var failed := 0
	for path in TEST_FILES:
		var script: GDScript = load(path)
		if script == null or not script.can_instantiate():
			failed += 1
			total += 1
			print("FAIL  %s did not load (parse error?)" % path)
			continue
		var suite = script.new()
		for m in script.get_script_method_list():
			var method_name: String = m["name"]
			if not method_name.begins_with("test_"):
				continue
			total += 1
			suite.current = "%s::%s" % [str(path).get_file(), method_name]
			var before: int = suite.failures.size()
			suite.call(method_name)
			if suite.failures.size() > before:
				failed += 1
				print("FAIL  ", suite.current)
				for i in range(before, suite.failures.size()):
					print("      ", suite.failures[i])
			else:
				print("ok    ", suite.current)
	print("\n%d tests, %d failed" % [total, failed])
	quit(1 if failed > 0 or total == 0 else 0)
