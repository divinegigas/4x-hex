extends "res://tests/test_case.gd"
## Unit readability, music and season looks (Dec 12, Arlo's feedback): every map
## piece has a role with a colour, the music file is there and loops, every
## season has an effect, and the particle shapes are drawn.

const GameData = preload("res://src/sim/game_data.gd")
const TileArt = preload("res://src/view/tile_art.gd")
const MapView = preload("res://src/view/map_view.gd")
const Music = preload("res://src/audio/music.gd")
const SeasonFx = preload("res://src/view/season_fx.gd")


func test_every_unit_has_a_role_with_a_colour() -> void:
	var data := GameData.new()
	var roles: Dictionary = MapView.load_view_config().get("unit_roles", {})
	for id in data.units:
		var role := TileArt.unit_role(id, data.unit_type(id))
		check(roles.has(role), "%s -> %s has view settings" % [id, role])
	for id in ["army", "detachment"]:
		check_eq(TileArt.unit_role(id, {}), "combat", id)
	check_eq(TileArt.unit_role("settler", data.unit_type("settler")), "settler", "settlers")
	check_eq(TileArt.unit_role("engineer", data.unit_type("engineer")), "support", "engineers")
	check_eq(TileArt.unit_role("combat_engineer", data.unit_type("combat_engineer")), "support", "combat engineers")
	check_eq(TileArt.unit_role("infantry", data.unit_type("infantry")), "combat", "infantry")


func test_role_colours_are_not_border_blue() -> void:
	var roles: Dictionary = MapView.load_view_config().get("unit_roles", {})
	for role in roles:
		var c := Color.html(str(roles[role]["color"]))
		check(not (c.b > c.r and c.b > c.g), "%s colour is not blue-ish" % role)


func test_music_track_loads_and_loops() -> void:
	var cfg: Dictionary = Music.load_audio_config().get("music", {})
	var path := str(cfg.get("track", ""))
	check(ResourceLoader.exists(path), "music file %s" % path)
	var stream = load(path)
	check(stream is AudioStreamOggVorbis, "Ogg Vorbis")
	if stream is AudioStreamOggVorbis:
		check(stream.get_length() > 30.0, "a loop of some length (%.1f s)" % stream.get_length())


func test_volume_curve() -> void:
	check(Music.volume_db(0.0, -40.0) <= -79.0, "0 is silent")
	check_eq(Music.volume_db(1.0, -40.0), 0.0, "full is 0 dB")
	check(Music.volume_db(0.25, -40.0) < Music.volume_db(0.5, -40.0), "rises with the slider")


func test_every_season_has_an_effect() -> void:
	var data := GameData.new()
	var fx: Dictionary = MapView.load_view_config().get("season_fx", {})
	for s in data.season_order:
		check(fx.has(s), "%s has an effect" % s)


func test_particle_shapes_are_drawn() -> void:
	for kind in ["petals", "leaves", "snow", "rays"]:
		var img := SeasonFx.make_particle_image(kind)
		var solid := 0
		for y in img.get_height():
			for x in img.get_width():
				if img.get_pixel(x, y).a > 0.5:
					solid += 1
		check(solid > 6, "%s has a visible shape (%d pixels)" % [kind, solid])


func test_season_title_font_loads_with_its_licence() -> void:
	var tr: Dictionary = MapView.load_view_config().get("season_transition", {})
	var path := str(tr.get("title_font", ""))
	check(ResourceLoader.exists(path), "title font %s" % path)
	var f = load(path)
	check(f is Font, "a font")
	if f is Font:
		check(f.has_char("S".unicode_at(0)) and f.has_char("1".unicode_at(0)), "has letters and digits")
	check(FileAccess.file_exists("res://assets/fonts/GrenzeGotisch-OFL.txt"), "OFL licence sits next to it")


func test_card_flip_settings_fit_the_timeline() -> void:
	var tr: Dictionary = MapView.load_view_config().get("season_transition", {})
	check(float(tr.get("flip_tile_time", 0.0)) < float(tr.get("flip_time", 0.0)), "one tile flips faster than the ripple")
	check(float(tr.get("flip_start", 0.0)) + float(tr.get("flip_time", 0.0)) <= float(tr.get("title_hold", 0.0)) + float(tr.get("title_fade", 0.0)) + 0.01, "the title stays up while tiles flip")
	check(int(tr.get("flip_max_tiles", 0)) > 500, "a normal screen of tiles flips")
