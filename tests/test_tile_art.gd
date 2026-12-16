extends "res://tests/test_case.gd"
## KayKit tile art (Dec 12): every terrain, season, city and improvement has a
## baked sprite, variants are stable per tile, rivers join their neighbours and
## buildings take the colour closest to the owner's banner. Units and lairs
## (Dec 12) use the KayKit Adventurers and Skeletons figures.

const Hex = preload("res://src/sim/hex.gd")
const GameData = preload("res://src/sim/game_data.gd")
const TileArt = preload("res://src/view/tile_art.gd")
const MapView = preload("res://src/view/map_view.gd")


func _art() -> TileArt:
	return TileArt.new(MapView.load_view_config())


func test_atlas_loads() -> void:
	var art := _art()
	check(art.errors.is_empty(), ", ".join(art.errors))
	check(art.sprites.size() > 50, "atlas has sprites")
	check(art.rivers.size() > 6, "atlas has river pieces")
	check(FileAccess.file_exists(TileArt.ATLAS_PNG), "atlas picture exists")


func test_every_terrain_has_art_in_every_season() -> void:
	var art := _art()
	var data := GameData.new()
	for t in data.terrains:
		for winter in [false, true]:
			for x in 4:
				var name := art.terrain_sprite(t, Vector2i(x, 3 - x), winter, "", 1, 8)
				check(art.has_sprite(name), "%s (winter %s) -> missing sprite '%s'" % [t, winter, name])


func test_winter_uses_snow_art_on_land() -> void:
	var art := _art()
	check(art.terrain_sprite("grassland", Vector2i.ZERO, true).ends_with("@winter"), "grass snows")
	check(not art.terrain_sprite("ocean", Vector2i.ZERO, true).ends_with("@winter"), "the sea does not freeze")


func test_variants_are_stable_and_varied() -> void:
	var art := _art()
	var seen := {}
	for x in 12:
		var c := Vector2i(x, -x)
		var a := art.terrain_sprite("forest", c, false)
		check_eq(art.terrain_sprite("forest", c, false), a, "same tile, same art")
		seen[a] = true
	check(seen.size() > 1, "forests use more than one variant")


func test_every_improvement_and_city_has_a_building() -> void:
	var art := _art()
	var data := GameData.new()
	var banner := Color("#c9a04a")
	for tier in ["city_1", "city_2", "city_3", "city_4"]:
		check(art.building_sprite(tier, banner) != "", "%s sprite" % tier)
	for id in data.improvements:
		check(art.building_sprite(id, banner) != "", "building sprite for %s" % id)


func test_buildings_take_the_closest_banner_colour() -> void:
	var art := _art()
	check_eq(art.building_sprite("city_1", Color("#c9a04a")), "city_1_yellow", "gold banner")
	check_eq(art.building_sprite("city_2", Color("#2f6cff")), "city_2_blue", "blue banner")
	check_eq(art.building_sprite("city_4", Color("#c0302a")), "city_4_red", "red banner")
	check_eq(art.building_sprite("farm", Color("#c0302a")), "farm", "fields have no colour")


func test_improvements_change_the_ground() -> void:
	var art := _art()
	check_eq(art.terrain_sprite("forest", Vector2i(2, 2), false, "lumber_camp"), "forest_cut", "lumber camp fells the trees")
	check_eq(art.terrain_sprite("plains", Vector2i(2, 2), false, "farm"), "grass", "farm on open ground")


func _mask_of(art: TileArt, name: String) -> int:
	for r in art.rivers:
		if str(r["name"]) == name:
			return int(r["mask"])
	return -1


func test_rivers_join_their_neighbours() -> void:
	var art := _art()
	# A straight run east-west, a bend, and a river meeting a lake.
	for wanted in [(1 << 0) | (1 << 3), (1 << 0) | (1 << 2), (1 << 1) | (1 << 4)]:
		var name := art.river_sprite(wanted, 0)
		var m := _mask_of(art, name)
		check(m >= 0, "river piece %s is known" % name)
		check_eq(m & wanted, wanted, "piece %s reaches both river sides of %d (has %d)" % [name, wanted, m])
	var into_lake := art.river_sprite(1 << 2, 1 << 5)
	var lm := _mask_of(art, into_lake)
	check_eq(lm & ((1 << 2) | (1 << 5)), (1 << 2) | (1 << 5), "river runs from its source into the lake")


func test_every_unit_type_has_a_figure() -> void:
	var art := _art()
	var data := GameData.new()
	for type_id in data.units:
		var name := art.unit_sprite(type_id)
		check(name != "" and art.has_sprite(name), "unit %s has a baked figure (got '%s')" % [type_id, name])


func test_engineers_at_work_change_pose() -> void:
	var art := _art()
	check_eq(art.unit_sprite("engineer", true), "unit_engineer_working", "working engineer")
	check_eq(art.unit_sprite("engineer", false), "unit_engineer", "idle engineer")
	check_eq(art.unit_sprite("settler", true), "unit_settler", "no working pose falls back to the plain figure")
	check_eq(art.unit_sprite("no_such_unit"), "", "unknown unit gets the placeholder")


func test_lairs_have_stable_skeleton_camps() -> void:
	var art := _art()
	var seen := {}
	for x in 12:
		var c := Vector2i(x, 5 - x)
		var name := art.lair_sprite(c)
		check(art.has_sprite(name), "lair at %s has art (got '%s')" % [c, name])
		check_eq(art.lair_sprite(c), name, "same lair, same camp")
		seen[name] = true
	check(seen.size() > 1, "lairs vary across the map")


func test_shore_pieces_turn_their_beach_to_the_land() -> void:
	var art := _art()
	check(art.coasts.size() >= 12, "shore pieces baked")
	for piece in art.coasts:
		var m := int(piece["mask"])
		check_eq(art.coast_sprite(m), str(piece["name"]), "exact water sides pick that piece")
		check(art.sprites.has(str(piece["name"]) + "@winter"), "winter copy of %s" % piece["name"])
	check_eq(art.coast_sprite(63), "", "open water stays plain")
	var land_west: int = 63 & ~(1 << 3) & ~(1 << 4)
	check(art.coast_sprite(land_west) != "", "land on two sides gets a beach")
	check(art.terrain_sprite("coast", Vector2i.ZERO, false, "", 0, 0, land_west).begins_with("shore_"), "coast tiles use it")
	check(art.is_shore(art.coast_sprite(land_west)), "a shore sprite is known as one")
	check(not art.is_shore("water"), "plain water is not a shore sprite")
	check_eq(art.terrain_sprite("coast", Vector2i.ZERO, false, "", 0, 0, 63), art.terrain_sprite("coast", Vector2i.ZERO, false), "open coast keeps plain water")


func test_every_coast_shape_has_its_own_shore_tile() -> void:
	var art := _art()
	for m in 63:
		var name := art.coast_sprite(m)
		check_eq(name, "shore_%02d" % m, "water mask %d gets its exact shore tile" % m)
		check(art.sprites.has(name + "@winter"), "winter copy of %s" % name)
	check_eq(art.terrain_sprite("lake", Vector2i.ZERO, false, "", 0, 0, 0), "lake_00", "a pond ringed by land gets a (low) beach all round")
	for m in 63:
		check_eq(art.coast_sprite(m, true), "lake_%02d" % m, "lake water mask %d gets its exact lake shore tile" % m)
	check_eq(art.terrain_sprite("coast", Vector2i.ZERO, true, "", 0, 0, 7), "shore_07@winter", "winter shore")


func test_resource_icons_are_baked() -> void:
	for key in ["gold", "wood", "stone", "food", "manpower"]:
		check(ResourceLoader.exists("res://assets/ui/icons/%s.png" % key), "%s icon" % key)
