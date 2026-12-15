## Season look in screen space (Dec 12, Arlo's feedback): a light effect for each
## season (spring petals, summer sun rays, fall leaves, winter snow) and the season
## change itself: the screen blurs and darkens, "Summer, Year 1" shows in the
## middle while the tiles flip in a sweep (MapView.start_season_sweep), then it
## clears. Sits above the map and vignette, below the HUD; ignores the mouse.
## Settings: data/view.json season_fx and season_transition. Particle shapes are
## drawn in code, so there are no art files.
extends CanvasLayer

## Season effects (particles, rays) on or off; the transition has its own switch.
var effects_enabled := true:
	set(v):
		effects_enabled = v
		_apply_ambient()
var transition_enabled := true

var _fx_cfg := {}
var _tr_cfg := {}
var _season := ""
var _rays: ColorRect
var _ambient: CPUParticles2D
var _blur: ColorRect
var _burst: CPUParticles2D
var _title: Label
var _subtitle: Label
## Soft halo behind the title: copies of it with wide, faint outlines.
var _glow: Array[Label] = []
var _title_font: Font
var _tween: Tween
var _textures := {}
var _blur_amount := 0.0
## End-of-turn cue (Dec 14): a light dim and "Turn N" high on the screen.
var _turn_cfg := {}
var turn_enabled := true
var _turn_dim: ColorRect
var _turn_label: Label
var _turn_tween: Tween


func setup(view_cfg: Dictionary) -> void:
	_fx_cfg = view_cfg.get("season_fx", {})
	_tr_cfg = view_cfg.get("season_transition", {})
	transition_enabled = bool(_tr_cfg.get("enabled", true))
	_turn_cfg = view_cfg.get("turn_transition", {})
	turn_enabled = bool(_turn_cfg.get("enabled", true))


func _ready() -> void:
	_rays = ColorRect.new()
	_rays.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rays.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rm := ShaderMaterial.new()
	rm.shader = preload("res://src/view/sun_rays.gdshader")
	_rays.material = rm
	_rays.visible = false
	add_child(_rays)

	_ambient = CPUParticles2D.new()
	add_child(_ambient)

	_blur = ColorRect.new()
	_blur.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bm := ShaderMaterial.new()
	bm.shader = preload("res://src/view/season_blur.gdshader")
	_blur.material = bm
	_blur.visible = false
	add_child(_blur)

	_burst = CPUParticles2D.new()
	_burst.emitting = false
	add_child(_burst)

	_title_font = _load_title_font()
	var px := int(_tr_cfg.get("title_px", 54))
	var glow := Color.html(str(_tr_cfg.get("glow_color", "#ffb35c")))
	var layers: Array = _tr_cfg.get("glow_layers", [[8, 0.4], [16, 0.2], [28, 0.09]])
	for i in range(layers.size() - 1, -1, -1):
		var g := _make_label(px, _title_font)
		g.label_settings.font_color = Color(glow, float(layers[i][1]))
		g.label_settings.outline_size = int(layers[i][0])
		g.label_settings.outline_color = Color(glow, float(layers[i][1]))
		g.label_settings.shadow_size = 0
		g.label_settings.shadow_color = Color(0, 0, 0, 0)
		_glow.append(g)
	_title = _make_label(px, _title_font)
	_title.label_settings.outline_size = maxi(3, px / 12)
	_title.label_settings.shadow_color = Color(0, 0, 0, 0.0)
	_subtitle = _make_label(px / 3)
	_turn_dim = ColorRect.new()
	_turn_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_turn_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_dim.color = Color(0, 0, 0, 0)
	add_child(_turn_dim)
	_turn_label = _make_label(int(_turn_cfg.get("title_px", 30)), _title_font)
	_turn_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	get_viewport().size_changed.connect(_layout)
	_layout()


## The season title's font (view.json season_transition.title_font, a variable font
## set to title_weight). Falls back to the theme font if the file is missing.
func _load_title_font() -> Font:
	var path := str(_tr_cfg.get("title_font", ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	var base := load(path) as Font
	if base == null:
		return null
	var fv := FontVariation.new()
	fv.base_font = base
	var ts := TextServerManager.get_primary_interface()
	fv.variation_opentype = {ts.name_to_tag("wght"): int(_tr_cfg.get("title_weight", 600))}
	fv.spacing_glyph = int(_tr_cfg.get("title_spacing", 2))
	return fv


func _make_label(px: int, font: Font = null) -> Label:
	var l := Label.new()
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var ls := LabelSettings.new()
	if font != null:
		ls.font = font
	ls.font_size = px
	ls.font_color = Color.html(str(_tr_cfg.get("title_color", "#ecd9a8")))
	ls.outline_size = maxi(4, px / 7)
	ls.outline_color = Color(0.04, 0.03, 0.05, 0.9)
	ls.shadow_size = maxi(4, px / 5)
	ls.shadow_color = Color(0, 0, 0, 0.6)
	ls.shadow_offset = Vector2(0, 3)
	l.label_settings = ls
	l.modulate.a = 0.0
	add_child(l)
	return l


func _screen() -> Vector2:
	return get_viewport().get_visible_rect().size


func _layout() -> void:
	var size := _screen()
	(_rays.material as ShaderMaterial).set_shader_parameter("aspect", size.x / maxf(size.y, 1.0))
	_subtitle.offset_top = int(_tr_cfg.get("title_px", 54)) * 1.25
	if _turn_label != null:
		_turn_label.offset_top = size.y * float(_turn_cfg.get("y", 0.2))
	if _season != "":
		_configure(_ambient, _season, false)


## Show season `id`'s steady effect. With `animate`, also run the season change:
## blur, `title` (and `subtitle`) in the middle, and `on_flip` called at full blur
## to set up the tile flip, which starts at `flip_start`. Without the transition,
## `on_flip` is called at once.
func show_season(id: String, animate: bool, title: String = "", subtitle: String = "", on_flip: Callable = Callable()) -> void:
	_season = id
	_apply_ambient()
	if not animate or not transition_enabled:
		if on_flip.is_valid():
			on_flip.call()
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	# Timeline: blur in with the title; the blur clears while the tiles flip over
	# in a ripple (MapView), so the flip is seen; the title fades last.
	var blur_in := float(_tr_cfg.get("blur_in", 0.45))
	var hold := float(_tr_cfg.get("hold", 0.35))
	var blur_out := float(_tr_cfg.get("blur_out", 0.6))
	var title_hold := float(_tr_cfg.get("title_hold", 2.4))
	var title_fade := float(_tr_cfg.get("title_fade", 0.6))
	var mat := _blur.material as ShaderMaterial
	mat.set_shader_parameter("radius", float(_tr_cfg.get("blur_radius", 5.0)))
	mat.set_shader_parameter("darken", float(_tr_cfg.get("darken", 0.35)))
	_title.text = title
	_subtitle.text = subtitle
	for g in _glow:
		g.text = title
	_blur.visible = true
	if effects_enabled:
		_configure(_burst, id, true)
		_burst.restart()
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_method(_set_blur, _blur_amount, 1.0, blur_in).set_trans(Tween.TRANS_SINE)
	for l in _title_labels():
		_tween.tween_property(l, "modulate:a", 1.0, blur_in)
	if on_flip.is_valid():
		# Called at full blur, so the map's set-up work is hidden; the tiles start
		# turning `flip_start` seconds into the change (main.gd passes the gap on).
		_tween.tween_callback(on_flip).set_delay(blur_in)
	var out_at := blur_in + hold
	_tween.tween_method(_set_blur, 1.0, 0.0, blur_out).set_delay(out_at).set_trans(Tween.TRANS_SINE)
	_tween.tween_callback(func() -> void: _blur.visible = false).set_delay(out_at + blur_out)
	for l in _title_labels():
		_tween.tween_property(l, "modulate:a", 0.0, title_fade).set_delay(title_hold)


## The end-of-turn cue: the screen dims a little and `title` ("Turn 5") shows
## high on the screen, then both fade. Much lighter than the season change, and
## skipped while one is on screen. Settings: view.json turn_transition.
func show_turn(title: String) -> void:
	if not turn_enabled or is_transitioning():
		return
	if _turn_tween != null and _turn_tween.is_valid():
		_turn_tween.kill()
	var fade_in := float(_turn_cfg.get("fade_in", 0.18))
	var hold := float(_turn_cfg.get("hold", 0.55))
	var fade_out := float(_turn_cfg.get("fade_out", 0.55))
	var darken := float(_turn_cfg.get("darken", 0.16))
	_turn_label.text = title
	_layout()
	var top := _turn_label.offset_top
	_turn_label.offset_top = top + 8.0
	_turn_tween = create_tween()
	_turn_tween.set_parallel(true)
	_turn_tween.tween_property(_turn_dim, "color:a", darken, fade_in).set_trans(Tween.TRANS_SINE)
	_turn_tween.tween_property(_turn_dim, "color:a", 0.0, fade_out).set_delay(fade_in + hold * 0.5).set_trans(Tween.TRANS_SINE)
	_turn_tween.tween_property(_turn_label, "modulate:a", 1.0, fade_in)
	_turn_tween.tween_property(_turn_label, "offset_top", top, fade_in + hold).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_turn_tween.tween_property(_turn_label, "modulate:a", 0.0, fade_out).set_delay(fade_in + hold)


## True while the end-of-turn cue is on screen.
func is_showing_turn() -> bool:
	return _turn_label != null and _turn_label.modulate.a > 0.01


func _title_labels() -> Array[Label]:
	var out: Array[Label] = [_title, _subtitle]
	out.append_array(_glow)
	return out


## True while the season change is on screen.
func is_transitioning() -> bool:
	return _blur.visible or _title.modulate.a > 0.01


func _set_blur(v: float) -> void:
	_blur_amount = v
	(_blur.material as ShaderMaterial).set_shader_parameter("amount", v)


func _apply_ambient() -> void:
	if _ambient == null:
		return
	var cfg: Dictionary = _fx_cfg.get(_season, {})
	var on := effects_enabled and not cfg.is_empty()
	_rays.visible = on and str(cfg.get("kind", "")) == "rays"
	if _rays.visible:
		(_rays.material as ShaderMaterial).set_shader_parameter("strength", float(cfg.get("ray_strength", 0.12)))
	if not on:
		_ambient.emitting = false
		_burst.emitting = false
		return
	_configure(_ambient, _season, false)
	_ambient.emitting = true


## Set up an emitter for a season. The steady one drifts in from above the
## screen; the burst (season change) appears all over the screen and is quicker.
func _configure(p: CPUParticles2D, season: String, burst: bool) -> void:
	var cfg: Dictionary = _fx_cfg.get(season, {})
	var kind := str(cfg.get("kind", "snow"))
	var size := _screen()
	var scale := float(cfg.get("size", 1.0))
	var count := int(cfg.get("burst" if burst else "amount", 20))
	if count <= 0:
		p.emitting = false
		return
	p.amount = count
	p.one_shot = burst
	p.explosiveness = 0.0
	p.texture = _texture(kind)
	p.local_coords = false
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.color_initial_ramp = _color_ramp(cfg.get("colors", ["#ffffff"]))
	p.color_ramp = _fade_ramp()
	p.scale_amount_min = 0.35 * scale
	p.scale_amount_max = 0.65 * scale
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.gravity = Vector2(0, 4)
	var speed := 1.0
	match kind:
		"petals":
			p.direction = Vector2(0.55, 1.0)
			p.spread = 18.0
			p.angular_velocity_min = -80.0
			p.angular_velocity_max = 80.0
			speed = 48.0
		"leaves":
			p.direction = Vector2(0.4, 1.0)
			p.spread = 25.0
			p.angular_velocity_min = -160.0
			p.angular_velocity_max = 160.0
			speed = 58.0
		"snow":
			p.direction = Vector2(0.15, 1.0)
			p.spread = 15.0
			p.angular_velocity_min = -20.0
			p.angular_velocity_max = 20.0
			speed = 38.0
		_:  # rays: a few warm motes floating up in the light
			p.direction = Vector2(0.2, -1.0)
			p.spread = 60.0
			p.gravity = Vector2(0, -2)
			p.angular_velocity_min = 0.0
			p.angular_velocity_max = 0.0
			speed = 8.0
	if burst:
		p.lifetime = 4.0
		p.initial_velocity_min = speed * 1.6
		p.initial_velocity_max = speed * 2.4
		p.position = size * 0.5
		p.emission_rect_extents = size * 0.55
	elif kind == "rays":
		p.lifetime = 9.0
		p.initial_velocity_min = speed * 0.6
		p.initial_velocity_max = speed * 1.4
		p.position = size * 0.5
		p.emission_rect_extents = size * 0.5
	else:
		# Long enough to cross the screen; starts a little above the top, spread
		# wide to the left because the drift is to the right.
		p.initial_velocity_min = speed * 0.75
		p.initial_velocity_max = speed * 1.25
		p.lifetime = (size.y + 60.0) / (speed * 0.75)
		p.position = Vector2(size.x * 0.35, -30.0)
		p.emission_rect_extents = Vector2(size.x * 0.75, 20.0)
		p.preprocess = p.lifetime  # already falling when the season starts


func _color_ramp(colors: Array) -> Gradient:
	var g := Gradient.new()
	var cols := PackedColorArray()
	var offs := PackedFloat32Array()
	for i in colors.size():
		cols.append(Color.html(str(colors[i])))
		offs.append(float(i) / maxf(1.0, float(colors.size() - 1)))
	if cols.size() == 1:
		cols.append(cols[0])
		offs = PackedFloat32Array([0.0, 1.0])
	g.colors = cols
	g.offsets = offs
	g.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	return g


## Fade each particle in and out over its life.
func _fade_ramp() -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.12, 0.8, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.85), Color(1, 1, 1, 0.85), Color(1, 1, 1, 0)])
	return g


func _texture(kind: String) -> Texture2D:
	if not _textures.has(kind):
		_textures[kind] = ImageTexture.create_from_image(make_particle_image(kind))
	return _textures[kind]


## A small white shape for a particle (tinted by its colour): a petal, a leaf
## with a darker vein, a snowflake (soft dot with a faint cross) or a soft mote.
static func make_particle_image(kind: String, n: int = 24) -> Image:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var u := (float(x) + 0.5) / float(n) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(n) * 2.0 - 1.0
			var a := 0.0
			var shade := 1.0
			match kind:
				"petals":
					# A rounded petal, wider at one end, with a small notch.
					var w := 0.42 + 0.18 * (u + 1.0) * 0.5
					var d := u * u + (v / w) * (v / w)
					a = clampf((1.0 - d) * 4.0, 0.0, 1.0)
					if u > 0.75 and absf(v) < 0.12:
						a = 0.0
				"leaves":
					var half := 0.55 * (1.0 - u * u)
					a = clampf((half - absf(v)) * 10.0, 0.0, 1.0) if absf(u) < 1.0 else 0.0
					if absf(v) < 0.06:
						shade = 0.65
				"snow":
					var r := sqrt(u * u + v * v)
					a = pow(clampf(1.0 - r * 1.6, 0.0, 1.0), 1.2)
					if (absf(u) < 0.07 or absf(v) < 0.07) and r < 0.95:
						a = maxf(a, 0.55 * (1.0 - r))
				_:
					var r2 := sqrt(u * u + v * v)
					a = pow(clampf(1.0 - r2, 0.0, 1.0), 2.0)
			img.set_pixel(x, y, Color(shade, shade, shade, a))
	return img
