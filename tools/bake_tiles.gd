## Renders the KayKit Medieval Hexagon models into the map's 2D sprite atlas.
##
## Needs a display (it draws with the GPU), so on a server run it under Xvfb:
##   xvfb-run -a godot --path . --rendering-driver opengl3 --script res://tools/bake_tiles.gd
## To look at a few characters or buildings without re-baking, add
##   -- --preview=unit_settler,lair_a
## which writes those sprites (graded) to the bake folder in user:// and stops.
## Reads tools/kaykit_bake.json and data/view.json; writes
## assets/tiles/kaykit_atlas.png and assets/tiles/kaykit_atlas.json.
## The models stay in tools/kaykit_source (ignored by the game import); only the
## baked atlas ships with the game. Characters (KayKit Skeletons and Adventurers,
## CC0) are in tools/kaykit_source/characters: rigged .glb files, posed by
## playing one frame of an animation, keeping their own textures.
## Desert dune and swamp tiles come from tools/terrain_source (made by
## tools/make_terrain_tiles.py in Blender).
## Shore tiles come from tools/shore_source (made by tools/make_shores.py in
## Blender); they carry vertex colours instead of the palette texture.
extends SceneTree

const SOURCE_DIR := "res://tools/kaykit_source/"
const SHORE_DIR := "res://tools/shore_source/"
const TERRAIN_DIR := "res://tools/terrain_source/"
const CONFIG_PATH := "res://tools/kaykit_bake.json"
const VIEW_PATH := "res://data/view.json"
const OUT_PNG := "res://assets/tiles/kaykit_atlas.png"
const OUT_JSON := "res://assets/tiles/kaykit_atlas.json"
const ICON_DIR := "res://assets/ui/icons/"
## KayKit hex: corners 1.1547 units from the centre, flat sides 1.0.
const KAYKIT_HEX_RADIUS := 1.1547005
## 4096 wide since the river-mouth tiles (Dec 15): keeps the height under 4096 too,
## the size most phone GPUs can load.
const ATLAS_WIDTH := 4096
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
// Dec 18 (Arlo: snow on tree tops and mountain tops, a light dusting on the
// desert): steeper faces above min_height also take snow (steep_threshold 2 = off);
// coverage < 1 leaves patches bare (world-space noise), strength < 1 lets the
// ground show through.
uniform float steep_threshold = 2.0;
uniform float min_height = 0.0;
uniform float height_fade = 0.15;
uniform float coverage = 1.0;
uniform float strength = 1.0;
uniform float noise_scale = 6.0;
// Shore tiles: colour from the vertex colours, ice multiplied by ice_tint.
uniform bool use_vertex_color = false;
uniform vec4 ice_tint : source_color = vec4(1.0);
varying float up;
varying vec3 world;
void vertex() {
	// Shore slopes are squashed by base_y_scale like the KayKit tiles; their
	// normals go through the normal matrix so the gentle beach still reads as
	// facing up and takes snow (the KayKit models keep their original look).
	vec3 n = use_vertex_color ? MODEL_NORMAL_MATRIX * NORMAL : (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	up = normalize(n).y;
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void fragment() {
	vec3 c = use_vertex_color ? COLOR.rgb : texture(albedo_tex, UV).rgb;
	float s = smoothstep(threshold, threshold + 0.2, up);
	float steep = smoothstep(steep_threshold, steep_threshold + 0.2, up) * smoothstep(min_height, min_height + height_fade, world.y);
	s = max(s, steep);
	if (coverage < 0.999) {
		float n = 0.65 * vnoise(world.xz * noise_scale) + 0.35 * vnoise(world.xz * noise_scale * 2.7 + 7.0);
		s *= smoothstep(1.0 - coverage - 0.08, 1.0 - coverage + 0.08, n);
	}
	s *= strength;
	// Water (blue in the palette) freezes to ice; everything else takes snow.
	float wet = step(c.r + 0.15, c.b);
	vec3 ice = use_vertex_color ? ice_color.rgb * ice_tint.rgb : ice_color.rgb;
	ALBEDO = mix(c, mix(snow_color.rgb, ice, wet), s);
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
	for dir in [SOURCE_DIR, SOURCE_DIR + "characters/", SHORE_DIR, TERRAIN_DIR]:
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
			continue
		for f in DirAccess.get_files_at(dir):
			DirAccess.copy_absolute(ProjectSettings.globalize_path(dir + f), _work_dir + f)
	var pal := Image.load_from_file(ProjectSettings.globalize_path(SOURCE_DIR + "hexagons_medieval.png"))
	_override_palette(pal)
	pal.generate_mipmaps()
	albedo = ImageTexture.create_from_image(pal)
	_build_stage(asin(y_scale))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--preview="):
			await _preview(arg.trim_prefix("--preview=").split(","))
			quit(0)
			return
		if arg == "--icons":
			await _bake_icons()
			quit(0)
			return

	var sprites := {}  # name -> {image, origin}
	var rivers := []
	var tiles: Dictionary = cfg["tiles"]
	for name in tiles:
		var entry: Dictionary = tiles[name]
		for winter in [false, true]:
			var mode := str(entry.get("winter", "snow")) if winter else ""
			if winter and mode == "none":
				continue
			var shot := await _shoot(entry["parts"], 0.0, mode, true, entry.get("snow", {}))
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
	# Shore pieces: water with a beach on some sides, baked in all 6
	# rotations; the mask records which sides stay water (same test as rivers).
	var coasts := []
	var estuaries := []
	var coast_cfg: Dictionary = cfg.get("coasts", {})
	var seen_coast := {}
	for piece in coast_cfg.get("pieces", []):
		for k in 6:
			var parts := [{"model": piece}]
			var shot := await _shoot(parts, 60.0 * k, "", true)
			var mask := _river_mask(shot["raw"], shot["origin_raw"])
			if mask == 0 or mask == 63 or seen_coast.has(mask):
				continue
			seen_coast[mask] = true
			var name := "%s_r%d" % [piece, k]
			sprites[name] = shot
			sprites[name + "@winter"] = await _shoot(parts, 60.0 * k, str(coast_cfg.get("winter", "snow")), true)
			coasts.append({"name": name, "mask": mask})
	# Smooth shore tiles (tools/make_shores.py): one per water mask, so the mask
	# is known from the name; no rotations (the lighting is fixed).
	var shore_cfg: Dictionary = cfg.get("shores", {})
	if not shore_cfg.is_empty():
		# Sea shores, then inland lake shores (low beach, make_shores.py --lake).
		var kinds := ["shore", "lake"] if shore_cfg.has("lake") else ["shore"]
		for kind in kinds:
			for mask in 63:
				var model := "hex_%s_%02d" % [kind, mask]
				if not FileAccess.file_exists(_work_dir + model + ".glb") and not FileAccess.file_exists(_work_dir + model + ".gltf"):
					push_error("Missing %s: run tools/make_shores.py first" % model)
					quit(1)
					return
				var parts := [{"model": model, "vertex_colors": true}]
				var name := "%s_%02d" % [kind, mask]
				sprites[name] = await _shoot(parts, 0.0, "", true)
				sprites[name + "@winter"] = await _shoot(parts, 0.0, "snow", true)
				coasts.append({"name": name, "mask": mask, "lake": kind == "lake"})
			# River mouths: shore tile NN with a river coming in through land side D.
			if shore_cfg.has("estuary"):
				for mask in range(1, 63):
					for river in 6:
						if mask & (1 << river):
							continue
						var model := "hex_%s_%02d_r%d" % [kind, mask, river]
						if not FileAccess.file_exists(_work_dir + model + ".glb"):
							push_error("Missing %s: run tools/make_shores.py first" % model)
							quit(1)
							return
						var parts := [{"model": model, "vertex_colors": true}]
						var name := "%s_%02d_r%d" % [kind, mask, river]
						sprites[name] = await _shoot(parts, 0.0, "", true)
						sprites[name + "@winter"] = await _shoot(parts, 0.0, "snow", true)
						estuaries.append({"name": name, "mask": mask, "river": river, "lake": kind == "lake"})
	var buildings: Dictionary = _all_buildings()
	var default_scale := float(cfg.get("building_scale", 0.6))
	for name in buildings:
		var b: Dictionary = buildings[name]
		var colors: Array = ["neutral"] if bool(b.get("colorless", false)) else cfg["building_colors"]
		_set_frame(b)
		for color in colors:
			var parts := _building_parts(b, str(color), default_scale)
			var key: String = name if color == "neutral" else "%s_%s" % [name, color]
			sprites[key] = await _shoot(parts, 0.0, "", false)
			if b.has("supersample"):
				sprites[key]["ss"] = float(b["supersample"])
		_set_frame({})

	# Units and lairs: posed characters plus props, no ground.
	var characters: Dictionary = cfg.get("characters", {})
	for name in characters:
		sprites[name] = await _shoot(characters[name]["parts"], 0.0, "", false)

	var grade: Dictionary = cfg.get("grade", {})
	for name in sprites:
		if characters.has(name):
			_finish_character(sprites[name], characters[name])
		else:
			_grade(sprites[name]["image"], grade)
	_write_atlas(sprites, rivers, coasts, estuaries)
	await _bake_icons()
	quit(0)


## Top-bar resource icons: each model shot on its own, fitted into a square,
## outlined and saved as assets/ui/icons/<name>.png.
func _bake_icons() -> void:
	var icons: Dictionary = cfg.get("icons", {})
	var size := int(icons.get("size", 48))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ICON_DIR))
	var items: Dictionary = icons.get("items", {})
	for name in items:
		var entry: Dictionary = items[name]
		var shot := await _shoot(entry["parts"], 0.0, "", false)
		var img: Image = shot["image"]
		_grade(img, cfg.get(str(icons.get("grade", "unit_grade")), {}))
		var inner := size - 6
		var k := minf(float(inner) / img.get_width(), float(inner) / img.get_height())
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
		img = _outlined(img, Color.html(str(icons.get("outline", "#100c16cc"))))
		var out := Image.create(size, size, false, Image.FORMAT_RGBA8)
		out.fill(Color(0, 0, 0, 0))
		out.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), (Vector2i(size, size) - img.get_size()) / 2)
		out.save_png(ProjectSettings.globalize_path(ICON_DIR + name + ".png"))


## Bake only the named tiles (name@winter for the winter look), characters or
## buildings (building names with colour, e.g. mine_blue) into separate PNGs, for tuning poses and props.
func _preview(names: PackedStringArray) -> void:
	var characters: Dictionary = cfg.get("characters", {})
	var buildings: Dictionary = _all_buildings()
	for name in names:
		var parts: Array = []
		var winter := ""
		var snow := {}
		var tiles: Dictionary = cfg["tiles"]
		var base := name.trim_suffix("@winter")
		_set_frame({})
		if tiles.has(base):
			parts = tiles[base]["parts"]
			if base != name:
				winter = str(tiles[base].get("winter", "snow"))
				snow = tiles[base].get("snow", {})
		elif characters.has(name):
			parts = characters[name]["parts"]
		else:
			for b in buildings:
				var entry: Dictionary = buildings[b]
				for color in cfg["building_colors"] + ["neutral"]:
					var key: String = b if color == "neutral" else "%s_%s" % [b, color]
					if key == name:
						parts = _building_parts(entry, str(color), float(cfg.get("building_scale", 0.6)))
						_set_frame(entry)
		if parts.is_empty():
			push_error("No tile, character or building named " + name)
			continue
		var shot := await _shoot(parts, 0.0, winter, tiles.has(base), snow)
		if characters.has(name):
			_finish_character(shot, characters[name])
		else:
			_grade(shot["image"], cfg.get("grade", {}))
		var out := _work_dir + "preview_" + name + ".png"
		shot["image"].save_png(out)
		print("wrote ", out, " ", shot["image"].get_size(), " origin ", shot["origin"])


## The buildings to bake: "buildings" plus every shape of every merged
## building ("merged_buildings", sprite <id>_<shape>).
func _all_buildings() -> Dictionary:
	var out: Dictionary = cfg.get("buildings", {}).duplicate()
	var merged: Dictionary = cfg.get("merged_buildings", {})
	var shapes: Dictionary = merged.get("shapes", {})
	for id in merged:
		if id.begins_with("_") or id == "shapes" or typeof(merged[id]) != TYPE_DICTIONARY or not merged[id].has("layouts"):
			continue
		var m: Dictionary = merged[id]
		var layouts: Dictionary = m["layouts"]
		for shape in layouts:
			if not shapes.has(shape):
				push_error("merged_buildings.%s: unknown shape %s" % [id, shape])
				continue
			var parts: Array = []
			for p in layouts[shape]:
				parts.append(_place_on_member(p, shapes[shape]))
			var entry := {"parts": parts}
			for key in ["frame", "supersample", "colorless"]:
				if m.has(key):
					entry[key] = m[key]
				elif merged.has(key):
					entry[key] = merged[key]
			out["%s_%s" % [id, shape]] = entry
	return out


## A merged building's part, moved from its member tile (index "tile" into the
## shape's axial offsets from the drawing tile; "mid" = the middle of the three)
## into the drawing tile's frame.
static func _place_on_member(p: Dictionary, members: Array) -> Dictionary:
	var part: Dictionary = p.duplicate()
	var at := Vector2.ZERO
	var tile: Variant = p.get("tile", 0)
	var picks: Array = members if str(tile) == "mid" else [members[int(tile)]]
	for m in picks:
		var q := float(m[0])
		var r := float(m[1])
		at += Vector2(2.0 * (q + r / 2.0), SQRT3 * r)
	at /= float(picks.size())
	part["x"] = float(p.get("x", 0.0)) + at.x
	part["z"] = float(p.get("z", 0.0)) + at.y
	part.erase("tile")
	return part


## Size the render for one entry: "frame" [w, h, low] (low = share of the
## height the tile centre sits below the middle) and its own "supersample".
## {} puts back the defaults.
func _set_frame(entry: Dictionary) -> void:
	var size: Array = entry.get("frame", cfg.get("viewport", [320, 448]))
	var low := float(size[2]) if size.size() > 2 else 0.22
	viewport.size = Vector2i(int(size[0]), int(size[1]))
	var ppu := px_per_unit * float(entry.get("supersample", cfg.get("supersample", 1.5))) / float(cfg.get("supersample", 1.5))
	camera.size = float(viewport.size.y) / ppu
	camera.v_offset = float(viewport.size.y) * low / ppu


## A building's parts in one colour: its "model" (at "scale") and "props", or
## for a group of buildings (the city tiers) a "parts" list; "{color}" in a
## model name becomes the colour.
func _building_parts(b: Dictionary, color: String, default_scale: float) -> Array:
	var parts: Array = []
	if b.has("model"):
		parts.append({"model": str(b["model"]).replace("{color}", color), "scale": float(b.get("scale", default_scale))})
	for key in ["parts", "props"]:
		for p in b.get(key, []):
			var part: Dictionary = (p as Dictionary).duplicate()
			part["model"] = str(part["model"]).replace("{color}", color)
			parts.append(part)
	return parts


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
		if not FileAccess.file_exists(path):
			path = _work_dir + name + ".glb"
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


## A posed character: shows only the listed accessories (the KayKit models
## carry every weapon and hat at once), puts `hold` models (separate weapon
## files) in hand slots, and is posed after it enters the scene (_pose).
func _character(part: Dictionary) -> Node3D:
	var n := _model(str(part["character"]))
	var show: Array = part.get("show", [])
	for att in n.find_children("*", "BoneAttachment3D", true, false):
		(att as Node3D).visible = show.has(str(att.name))
	var skel: Skeleton3D = n.find_child("Skeleton3D", true, false)
	for h in part.get("hold", []):
		var held: Dictionary = h
		var ba := BoneAttachment3D.new()
		ba.bone_name = str(held.get("bone", "handslot_r"))
		skel.add_child(ba)
		var w := _model(str(held["model"]))
		if held.has("texture"):
			_set_texture(w, str(held["texture"]))
		w.rotation_degrees = Vector3(float(held.get("rx", 0.0)), float(held.get("ry", 0.0)), float(held.get("rz", 0.0)))
		ba.add_child(w)
	return n


## Weapon files name their texture as an outside image, which Godot's glTF
## loader can't read at runtime; load it here.
func _set_texture(node: Node, file: String) -> void:
	if node is MeshInstance3D:
		var img := Image.load_from_file(_work_dir + file)
		img.generate_mipmaps()
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = ImageTexture.create_from_image(img)
		mat.roughness = 0.6
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_set_texture(child, file)


func _pose(n: Node3D, part: Dictionary) -> void:
	var ap: AnimationPlayer = n.find_child("AnimationPlayer", true, false)
	if ap == null:
		return
	var anim := str(part.get("anim", "Idle"))
	if not ap.has_animation(anim):
		push_error("%s has no animation %s" % [part["character"], anim])
		return
	ap.play(anim)
	ap.seek(float(part.get("time", 0.0)), true)
	ap.pause()


## Every KayKit model uses the same palette texture. Godot's glTF loader wants
## it as an imported resource, so the bake sets the material itself.
func _set_plain(node: Node, vertex_colors: bool = false) -> void:
	if node is MeshInstance3D:
		var mat := StandardMaterial3D.new()
		if vertex_colors:
			mat.vertex_color_use_as_albedo = true
		else:
			mat.albedo_texture = albedo
		mat.roughness = 0.6
		mat.metallic = 0.0
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_set_plain(child, vertex_colors)


func _set_winter(node: Node, vertex_colors: bool = false, snow: Dictionary = {}) -> void:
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
		mat.set_shader_parameter("use_vertex_color", vertex_colors)
		# Per-tile and per-part snow settings (kaykit_bake.json tiles.<name>.snow / parts[].snow).
		for key in snow:
			if not str(key).begins_with("_"):
				mat.set_shader_parameter(str(key), float(snow[key]))
		if vertex_colors:
			mat.set_shader_parameter("ice_tint", Color.html(str(cfg.get("shores", {}).get("ice_tint", "#ffffff"))))
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_set_winter(child, vertex_colors, snow)


## Render one sprite. Returns {image (cropped), origin (tile centre in the
## cropped image), raw (uncropped), origin_raw}.
func _shoot(parts: Array, rot_deg: float, winter: String, is_tile: bool, snow: Dictionary = {}) -> Dictionary:
	for child in stage.get_children():
		stage.remove_child(child)
		child.queue_free()
	var base_y := float(cfg.get("base_y_scale", 0.3))
	for p in parts:
		var part: Dictionary = p
		var is_character := part.has("character")
		var model := str(part.get("model", part.get("character", "")))
		var n := _character(part) if is_character else _model(model)
		var s := float(part.get("scale", 1.0))
		var ys := s * (base_y if model.begins_with("hex_") else 1.0)
		n.scale = Vector3(s, ys, s)
		n.rotation_degrees = Vector3(0.0, rot_deg + float(part.get("rot", 0.0)), 0.0)
		var y := float(part.get("y", 0.0))
		n.position = Vector3(float(part.get("x", 0.0)), y, float(part.get("z", 0.0))).rotated(Vector3.UP, deg_to_rad(rot_deg))
		if is_character or bool(part.get("own_texture", false)):
			pass  # characters and models with their own texture keep it
		elif winter != "":
			var part_snow: Dictionary = snow.duplicate()
			part_snow.merge(part.get("snow", {}), true)
			_set_winter(n, bool(part.get("vertex_colors", false)), part_snow)
		else:
			_set_plain(n, bool(part.get("vertex_colors", false)))
		stage.add_child(n)
		if is_character:
			_pose(n, part)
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


## Characters may use their own grade (a key of the config, e.g. unit_grade:
## units stay a little brighter than the land so they read) and a dark
## outline so small figures stand out at any zoom.
func _finish_character(shot: Dictionary, entry: Dictionary) -> void:
	_grade(shot["image"], cfg.get(str(entry.get("grade", "grade")), cfg.get("grade", {})))
	if entry.has("outline"):
		shot["image"] = _outlined(shot["image"], Color.html(str(entry["outline"])))
		shot["origin"] = shot["origin"] + Vector2(2, 2)


## The picture padded by 2 pixels with a solid edge of `color` around every
## opaque pixel.
func _outlined(img: Image, color: Color) -> Image:
	var w := img.get_width() + 4
	var h := img.get_height() + 4
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	for y in h:
		for x in w:
			var a := 0.0
			for oy in range(-2, 3):
				for ox in range(-2, 3):
					if ox * ox + oy * oy > 5:
						continue
					var sx := x - 2 + ox
					var sy := y - 2 + oy
					if sx >= 0 and sy >= 0 and sx < img.get_width() and sy < img.get_height():
						a = maxf(a, img.get_pixel(sx, sy).a)
			if a > 0.0:
				out.set_pixel(x, y, Color(color.r, color.g, color.b, a * color.a))
	out.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(2, 2))
	return out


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
func _write_atlas(sprites: Dictionary, rivers: Array, coasts: Array, estuaries: Array = []) -> void:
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
		"_notes": "Generated by tools/bake_tiles.gd from tools/kaykit_bake.json; do not edit by hand. rect = [x, y, w, h] in atlas pixels; origin = tile centre (top face) inside the rect; supersample = atlas pixels per world pixel. rivers: river sprites and the hex sides (bit d = Hex.DIRECTIONS[d]) their water reaches. coasts: shore tiles and the sides that stay water (the others are land). estuaries: river-mouth shore tiles: mask = water sides, river = the side the river comes in through. lake: true for the inland lake versions (low beach). A sprite's own supersample (merged buildings use a lower one) overrides the atlas one. merged_shapes: merged building shape -> member offsets from the front tile, which is the sprite's origin. white = a plain white block for untextured shapes.",
		"supersample": float(cfg.get("supersample", 1.5)),
		"white": [PAD, PAD, WHITE_SIZE, WHITE_SIZE],
		"sprites": {},
		"rivers": rivers,
		"coasts": coasts,
		"estuaries": estuaries,
		"merged_shapes": cfg.get("merged_buildings", {}).get("shapes", {}),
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
		if sprites[name].has("ss"):
			out["sprites"][name]["supersample"] = sprites[name]["ss"]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/tiles"))
	atlas.save_png(ProjectSettings.globalize_path(OUT_PNG))
	var f := FileAccess.open(ProjectSettings.globalize_path(OUT_JSON), FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "  ", false))
	f.close()
	print("Baked %d sprites into %dx%d atlas, %d river pieces, %d coast pieces, %d river mouths" % [names.size(), ATLAS_WIDTH, height, rivers.size(), coasts.size(), estuaries.size()])
