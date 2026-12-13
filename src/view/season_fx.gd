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
var _tween: Tween
var _textures := {}
var _blur_amount := 0.0


func setup(view_cfg: Dictionary) -> void:
	_fx_cfg = view_cfg.get("season_fx", {})
	_tr_cfg = view_cfg.get("season_transition", {})
	transition_enabled = bool(_tr_cfg.get("enabled", true))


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

	_title = _make_label(int(_tr_cfg.get("title_px", 54)))
	_subtitle = _make_label(int(_tr_cfg.get("title_px", 54)) / 3)
	get_viewport().size_changed.connect(_layout)
	_layout()


func _make_label(px: int) -> Label:
	var l := Label.new()
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var ls := LabelSettings.new()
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
	_subtitle.offset_top = int(_tr_cfg.get("title_px", 54)) * 1.1
	if _season != "":
		_configure(_ambient, _season, false)


## Show season `id`'s steady effect. With `animate`, also run the season change:
## blur, `title` (and `subtitle`) in the middle, and `on_flip` called when the tiles
## should start to flip. Without the transition, `on_flip` is called at once.
func show_season(id: String, animate: bool, title: String = "", subtitle: String = "", on_flip: Callable = Callable()) -> void:
	_season = id
	_apply_ambient()
	if not animate or not transition_enabled:
		if on_flip.is_valid():
			on_flip.call()
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var blur_in := float(_tr_cfg.get("blur_in", 0.45))
	var hold := float(_tr_cfg.get("hold", 1.3))
	var blur_out := float(_tr_cfg.get("blur_out", 0.8))
	var mat := _blur.material as ShaderMaterial
	mat.set_shader_parameter("radius", float(_tr_cfg.get("blur_radius", 5.0)))
	mat.set_shader_parameter("darken", float(_tr_cfg.get("darken", 0.35)))
	_title.text = title
	_subtitle.text = subtitle
	_blur.visible = true
	if effects_enabled:
		_configure(_burst, id, true)
		_burst.restart()
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_method(_set_blur, _blur_amount, 1.0, blur_in).set_trans(Tween.TRANS_SINE)
	_tween.tween_property(_title, "modulate:a", 1.0, blur_in)
	_tween.tween_property(_subtitle, "modulate:a", 1.0, blur_in)
	if on_flip.is_valid():
		_tween.tween_callback(on_flip).set_delay(float(_tr_cfg.get("flip_start", 0.25)))
	var out_at := blur_in + hold
	_tween.tween_method(_set_blur, 1.0, 0.0, blur_out).set_delay(out_at).set_trans(Tween.TRANS_SINE)
	_tween.tween_property(_title, "modulate:a", 0.0, blur_out).set_delay(out_at)
	_tween.tween_property(_subtitle, "modulate:a", 0.0, blur_out).set_delay(out_at)
	_tween.tween_callback(func() -> void: _blur.visible = false).set_delay(out_at + blur_out)


## True while the season change is on screen.
func is_transitioning() -> bool:
	return _blur.visible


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
