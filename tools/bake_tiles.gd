## Renders the KayKit Medieval Hexagon models into the map's 2D sprite atlas.
##
## Needs a display (it draws with the GPU), so on a server run it under Xvfb:
##   xvfb-run -a godot --path . --rendering-driver opengl3 --script res://tools/bake_tiles.gd
## Reads tools/kaykit_bake.json and data/view.json; writes
## assets/tiles/kaykit_atlas.png and assets/tiles/kaykit_atlas.json.
## The models stay in tools/kaykit_source (ignored by the game import); only the
## baked atlas ships with the game.
extends SceneTree

const SOURCE_DIR := "res://tools/kaykit_source/"
const CONFIG_PATH := "res://tools/kaykit_bake.json"
const VIEW_PATH := "res://data/view.json"
const OUT_PNG := "res://assets/tiles/kaykit_atlas.png"
const OUT_JSON := "res://assets/tiles/kaykit_atlas.json"
## KayKit hex: corners 1.1547 units from the centre, flat sides 1.0.
const KAYKIT_HEX_RADIUS := 1.1547005
const ATLAS_WIDTH := 2048
const PAD := 2
const WHITE_SIZE := 8
const SQRT3 := 1.7320508075688772
const DIRECTIONS := [
	Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1),
	Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1),
]

const SNOW_SHADER := """
shader_type spatial;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec4 snow_color : source_color = vec4(0.85, 0.87, 0.91, 1.0);
uniform vec4 ice_color : source_color = vec4(0.6, 0.72, 0.8, 1.0);
uniform float threshold = 0.6;
varying float up;
void vertex() {
	up = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
}
void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	float s = smoothstep(threshold, threshold + 0.2, up);
	// Water (blue in the palette) freezes to ice; everything else takes snow.
	float wet = step(c.r + 0.15, c.b);
	ALBEDO = mix(c, mix(snow_color.rgb, ice_color.rgb, wet), s);
	ROUGHNESS = mix(0.6, 0.85, s);
}
"""

var cfg: Dictionary
var px_per_unit: float
var viewport: SubViewport
var camera: Camera3D
var stage: Node3D
var albedo: Texture2D
var _scene_cache := {}
## The models are read from a copy outside the project: inside it, Godot would
## look for the texture as an imported resource (the folder is not imported).
var _work_dir := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	cfg = _load_json(CONFIG_PATH)
	var view: Dictionary = _load_json(VIEW_PATH)
	var hex_size := float(view.get("hex_size", 48.0))
	var y_scale := float(view.get("iso_y_scale", 0.6))
	px_per_unit = hex_size / KAYKIT_HEX_RADIUS * float(cfg.get("supersample", 1.5))
	_work_dir = ProjectSettings.globalize_path("user://kaykit_bake/")
	DirAccess.make_dir_recursive_absolute(_work_dir)
	for f in DirAccess.get_files_at(SOURCE_DIR):
		DirAccess.copy_absolute(ProjectSettings.globalize_path(SOURCE_DIR + f), _work_dir + f)
	var pal := Image.load_from_file(ProjectSettings.globalize_path(SOURCE_DIR + "hexagons_medieval.png"))
	_override_palette(pal)
	pal.generate_mipmaps()
	albedo = ImageTexture.create_from_image(pal)
	_build_stage(asin(y_scale))

	var sprites := {}  # name -> {image, origin}
	var rivers := []
	var tiles: Dictionary = cfg["tiles"]
	for name in tiles:
		var entry: Dictionary = tiles[name]
		for winter in [false, true]:
			var mode := str(entry.get("winter", "snow")) if winter else ""
			if winter and mode == "none":
				continue
			var shot := await _shoot(entry["parts"], 0.0, mode, true)
			sprites[name + ("@winter" if winter else "")] = shot
	var river_cfg: Dictionary = cfg["rivers"]
	var seen_masks := {}
	for piece in river_cfg["pieces"]:
		for k in 6:
			var parts := [{"model": piece}]
			var shot := await _shoot(parts, 60.0 * k, "", true)
			var mask := _river_mask(shot["raw"], shot["origin_raw"])
			if mask == 0 or seen_masks.has(mask):
				continue
			seen_masks[mask] = true
			var name := "%s_r%d" % [piece, k]
			sprites[name] = shot
			sprites[name + "@winter"] = await _shoot(parts, 60.0 * k, str(river_cfg.get("winter", "ice")), true)
			rivers.append({"name": name, "mask": mask})
	var buildings: Dictionary = cfg["buildings"]
	var default_scale := float(cfg.get("building_scale", 0.6))
	for name in buildings:
		var b: Dictionary = buildings[name]
		var colors: Array = ["neutral"] if bool(b.get("colorless", false)) else cfg["building_colors"]
		for color in colors:
			var model := str(b["model"]).replace("{color}", str(color))
			var parts := [{"model": model, "scale": float(b.get("scale", default_scale))}]
			var key: String = name if color == "neutral" else "%s_%s" % [name, color]
			sprites[key] = await _shoot(parts, 0.0, "", false)

	var grade: Dictionary = cfg.get("grade", {})
	for name in sprites:
		_grade(sprites[name]["image"], grade)
	_write_atlas(sprites, rivers)
	quit(0)


func _load_json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Could not read " + path)
		quit(1)
		return {}
	return parsed


func _build_stage(pitch: float) -> void:
	var size: Array = cfg.get("viewport", [320, 448])
	viewport = SubViewport.new()
	viewport.size = Vector2i(int(size[0]), int(size[1]))
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	var amb: Dictionary = cfg.get("ambient", {})
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.html(str(amb.get("color", "#404040")))
	env.ambient_light_energy = float(amb.get("energy", 0.5))
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)

	for key in ["light", "fill_light"]:
		if not cfg.has(key):
			continue
		var l: Dictionary = cfg[key]
		var light := DirectionalLight3D.new()
		var rot: Array = l.get("rotation_deg", [-45, -135, 0])
		light.rotation_degrees = Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
		light.light_color = Color.html(str(l.get("color", "#ffffff")))
		light.light_energy = float(l.get("energy", 1.0))
		light.shadow_enabled = bool(l.get("shadows", false))
		light.directional_shadow_max_distance = 20.0
		viewport.add_child(light)

	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = float(viewport.size.y) / px_per_unit
	camera.rotation = Vector3(-pitch, 0.0, 0.0)
	camera.position = Vector3(0.0, sin(pitch), cos(pitch)) * 30.0
	camera.near = 0.1
	camera.far = 100.0
	# Put the tile centre low in the frame so tall models fit above it.
	camera.v_offset = float(viewport.size.y) * 0.22 / px_per_unit
	viewport.add_child(camera)
	camera.current = true

	stage = Node3D.new()
	viewport.add_child(stage)


func _model(name: String) -> Node3D:
	if not _scene_cache.has(name):
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		var path := _work_dir + name + ".gltf"
		var err := doc.append_from_file(path, st, 0, _work_dir)
		if err != OK:
			push_error("Could not load %s (%d)" % [path, err])
			quit(1)
		_scene_cache[name] = doc.generate_scene(st)
	var n: Node3D = _scene_cache[name].duplicate()
	return n


## Repaint palette cells (KayKit's texture is an 8 x 4 grid of vertical
## gradients) so the grass reads as dark moss instead of bright yellow-green.
func _override_palette(pal: Image) -> void:
	var cw := pal.get_width() / 8
	var ch := pal.get_height() / 4
	for o in cfg.get("palette_overrides", []):
		var cell: Array = o["cell"]
		var top := Color.html(str(o["top"]))
		var bottom := Color.html(str(o["bottom"]))
		for y in ch:
			var col := top.lerp(bottom, float(y) / float(ch - 1))
			for x in cw:
				pal.set_pixel(int(cell[0]) * cw + x, int(cell[1]) * ch + y, col)


## Every KayKit model uses the same palette texture. Godot's glTF loader wants
## it as an imported resource, so the bake sets the material itself.
func _set_plain(node: Node) -> void:
	if node is MeshInstance3D:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = albedo
		mat.roughness = 0.6
		mat.metallic = 0.0
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_set_plain(child)


func _set_winter(node: Node) -> void:
	if node is MeshInstance3D:
		var mat := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = SNOW_SHADER
		mat.shader = sh
		mat.set_shader_parameter("albedo_tex", albedo)
		var w: Dictionary = cfg["winter"]
		mat.set_shader_parameter("snow_color", Color.html(str(w.get("snow_color", "#ffffff"))))
		mat.set_shader_parameter("ice_color", Color.html(str(w.get("ice_color", "#a0c0d0"))))
		mat.set_shader_parameter("threshold", float(cfg["winter"].get("threshold", 0.6)))
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_set_winter(child)


## Render one sprite. Returns {image (cropped), origin (tile centre in the
## cropped image), raw (uncropped), origin_raw}.
func _shoot(parts: Array, rot_deg: float, winter: String, is_tile: bool) -> Dictionary:
	for child in stage.get_children():
		stage.remove_child(child)
		child.queue_free()
	var base_y := float(cfg.get("base_y_scale", 0.3))
	for p in parts:
		var part: Dictionary = p
		var model := str(part["model"])
		var n := _model(model)
		var s := float(part.get("scale", 1.0))
		var ys := s * (base_y if model.begins_with("hex_") else 1.0)
		n.scale = Vector3(s, ys, s)
		n.rotation_degrees = Vector3(0.0, rot_deg + float(part.get("rot", 0.0)), 0.0)
		var y := float(part.get("y", 0.0))
		n.position = Vector3(float(part.get("x", 0.0)), y, float(part.get("z", 0.0))).rotated(Vector3.UP, deg_to_rad(rot_deg))
		if winter != "":
			_set_winter(n)
		else:
			_set_plain(n)
		stage.add_child(n)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var origin := camera.unproject_position(Vector3.ZERO)
	var used := img.get_used_rect()
	if used.size == Vector2i.ZERO:
		push_error("Empty render for %s" % str(parts))
		used = Rect2i(0, 0, 1, 1)
	var cropped := img.get_region(used)
	return {
		"image": cropped,
		"origin": origin - Vector2(used.position),
		"raw": img,
		"origin_raw": origin,
		"tile": is_tile,
	}


## Which hex sides (bit d = Hex.DIRECTIONS[d]) the river's water reaches, read
## from the rendered picture near the middle of each side.
func _river_mask(img: Image, origin: Vector2) -> int:
	var mask := 0
	var base_y := float(cfg.get("base_y_scale", 0.3))
	for d in 6:
		var dv: Vector2i = DIRECTIONS[d]
		var flat := Vector2(SQRT3 * dv.x + SQRT3 / 2.0 * dv.y, 1.5 * dv.y).normalized()
		var p3 := Vector3(flat.x * 0.86, -0.2 * base_y, flat.y * 0.86)
		var px := camera.unproject_position(p3)
		var sum := Color(0, 0, 0, 0)
		var n := 0
		for oy in range(-2, 3):
			for ox in range(-2, 3):
				var x := clampi(int(px.x) + ox, 0, img.get_width() - 1)
				var y := clampi(int(px.y) + oy, 0, img.get_height() - 1)
				sum += img.get_pixel(x, y)
				n += 1
		var c := sum / float(n)
		if c.b > c.g + 0.02 and c.b > c.r + 0.1:
			mask |= 1 << d
	return mask


func _grade(img: Image, g: Dictionary) -> void:
	var sat := float(g.get("saturation", 1.0))
	var con := float(g.get("contrast", 1.0))
	var bri := float(g.get("brightness", 1.0))
	var sh := Color.html(str(g.get("shadow_tint", "#000000")))
	var sh_amt := float(g.get("shadow_amount", 0.0))
	var hi := Color.html(str(g.get("highlight_tint", "#ffffff")))
	var hi_amt := float(g.get("highlight_amount", 0.0))
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a <= 0.0:
				continue
			var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var rgb := Vector3(lum, lum, lum).lerp(Vector3(c.r, c.g, c.b), sat)
			rgb = (rgb - Vector3(0.5, 0.5, 0.5)) * con + Vector3(0.5, 0.5, 0.5)
			rgb *= bri
			var w_sh := clampf(1.0 - lum * 2.0, 0.0, 1.0) * sh_amt
			var w_hi := clampf(lum * 2.0 - 1.0, 0.0, 1.0) * hi_amt
			rgb = rgb.lerp(Vector3(sh.r, sh.g, sh.b), w_sh)
			rgb = rgb.lerp(Vector3(hi.r, hi.g, hi.b), w_hi)
			img.set_pixel(x, y, Color(clampf(rgb.x, 0, 1), clampf(rgb.y, 0, 1), clampf(rgb.z, 0, 1), c.a))


## Shelf-pack every sprite into one atlas; a small white block at the top left
## lets the map draw plain-coloured shapes (walls, borders) from the same texture.
func _write_atlas(sprites: Dictionary, rivers: Array) -> void:
	var names: Array = sprites.keys()
	names.sort_custom(func(a: String, b: String) -> bool:
		var ha: int = sprites[a]["image"].get_height()
		var hb: int = sprites[b]["image"].get_height()
		if ha != hb:
			return ha > hb
		return a < b
	)
	var placed := {}
	var x := WHITE_SIZE + PAD * 2
	var y := 0
	var shelf_h := WHITE_SIZE + PAD * 2
	for name in names:
		var img: Image = sprites[name]["image"]
		var w := img.get_width() + PAD * 2
		var h := img.get_height() + PAD * 2
		if x + w > ATLAS_WIDTH:
			x = 0
			y += shelf_h
			shelf_h = 0
		placed[name] = Vector2i(x + PAD, y + PAD)
		x += w
		shelf_h = maxi(shelf_h, h)
	var height := y + shelf_h
	height = int(ceil(float(height) / 4.0)) * 4
	var atlas := Image.create(ATLAS_WIDTH, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(0, 0, 0, 0))
	atlas.fill_rect(Rect2i(PAD, PAD, WHITE_SIZE, WHITE_SIZE), Color.WHITE)
	var out := {
		"_notes": "Generated by tools/bake_tiles.gd from tools/kaykit_bake.json; do not edit by hand. rect = [x, y, w, h] in atlas pixels; origin = tile centre (top face) inside the rect; supersample = atlas pixels per world pixel. rivers: river sprites and the hex sides (bit d = Hex.DIRECTIONS[d]) their water reaches. white = a plain white block for untextured shapes.",
		"supersample": float(cfg.get("supersample", 1.5)),
		"white": [PAD, PAD, WHITE_SIZE, WHITE_SIZE],
		"sprites": {},
		"rivers": rivers,
	}
	for name in names:
		var img: Image = sprites[name]["image"]
		var at: Vector2i = placed[name]
		atlas.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), at)
		var o: Vector2 = sprites[name]["origin"]
		out["sprites"][name] = {
			"rect": [at.x, at.y, img.get_width(), img.get_height()],
			"origin": [snappedf(o.x, 0.01), snappedf(o.y, 0.01)],
		}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/tiles"))
	atlas.save_png(ProjectSettings.globalize_path(OUT_PNG))
	var f := FileAccess.open(ProjectSettings.globalize_path(OUT_JSON), FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "  ", false))
	f.close()
	print("Baked %d sprites into %dx%d atlas, %d river pieces" % [names.size(), ATLAS_WIDTH, height, rivers.size()])
