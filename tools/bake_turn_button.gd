## Bakes the next-turn button art (Arlo, Dec 17: "a metal skull with a ring of
## chains around it with glowing eyes"): the head and jaw of the free KayKit
## Skeleton Minion (CC0, tools/kaykit_source/characters) re-skinned as dark
## iron, and a ring of chain links made from torus meshes. Writes two
## transparent PNGs of the same size and centre, so the chain ring can turn on
## its own while the computer plays, plus a JSON with where the eye sockets are
## (the runtime draws the burning eyes there; src/ui/turn_button.gd).
##   xvfb-run -a godot --path . --rendering-driver opengl3 --script res://tools/bake_turn_button.gd
## then `godot --headless --import`. Settings are in tools/turn_button_bake.json.
extends SceneTree

const SETTINGS := "res://tools/turn_button_bake.json"
const OUT_DIR := "res://assets/ui/turn_button/"

var cfg: Dictionary
var viewport: SubViewport
var camera: Camera3D
var stage: Node3D


func _initialize() -> void:
	cfg = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_build_stage()
	var head := _load_head()
	# Skull alone.
	stage.add_child(head)
	var skull_img := await _shoot()
	var eyes := _eye_points(head)
	# Chains alone.
	stage.remove_child(head)
	var chains := _chain_ring()
	stage.add_child(chains)
	var chain_img := await _shoot()
	var out := int(cfg.get("output_size", 320))
	var scale := float(out) / float(viewport.size.x)
	for pair in [[skull_img, "skull.png"], [chain_img, "chains.png"]]:
		var img: Image = pair[0]
		img.resize(out, out, Image.INTERPOLATE_LANCZOS)
		img.save_png(ProjectSettings.globalize_path(OUT_DIR + str(pair[1])))
	var info := {
		"_notes": "Written by tools/bake_turn_button.gd. size: the PNGs' side in pixels; eyes: centre and radius of each eye socket in those pixels (left eye first, as seen).",
		"size": out,
		"eyes": eyes.map(func(e: Dictionary) -> Dictionary:
			return {"x": snappedf(float(e["x"]) * scale, 0.1), "y": snappedf(float(e["y"]) * scale, 0.1), "r": snappedf(float(e["r"]) * scale, 0.1)}),
	}
	var f := FileAccess.open(OUT_DIR + "turn_button.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(info, "  "))
	f.close()
	print("Baked turn button art to ", OUT_DIR, " eyes ", info["eyes"])
	quit()


func _build_stage() -> void:
	var px := int(cfg.get("render_size", 640))
	viewport = SubViewport.new()
	viewport.size = Vector2i(px, px)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_8X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	# A sky only for light and reflections (metal needs something to reflect);
	# the background stays clear.
	var sky_mat := ProceduralSkyMaterial.new()
	var sk: Dictionary = cfg.get("sky", {})
	sky_mat.sky_top_color = Color.html(str(sk.get("top", "#2a2238")))
	sky_mat.sky_horizon_color = Color.html(str(sk.get("horizon", "#7a5a48")))
	sky_mat.ground_horizon_color = Color.html(str(sk.get("ground_horizon", "#3a2a24")))
	sky_mat.ground_bottom_color = Color.html(str(sk.get("ground", "#0c0a0e")))
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = float(sk.get("ambient_energy", 0.6))
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)

	for l in cfg.get("lights", []):
		var light := DirectionalLight3D.new()
		var rot: Array = l.get("rotation_deg", [-30, -30, 0])
		light.rotation_degrees = Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
		light.light_color = Color.html(str(l.get("color", "#ffffff")))
		light.light_energy = float(l.get("energy", 1.0))
		light.light_specular = float(l.get("specular", 1.0))
		viewport.add_child(light)

	var cam: Dictionary = cfg.get("camera", {})
	var centre := _v3(cam.get("look_at", [0, 1.72, 0]))
	camera = Camera3D.new()
	camera.fov = float(cam.get("fov", 22.0))
	camera.position = centre + _v3(cam.get("offset", [0, 0.25, 5.0]))
	camera.near = 0.1
	camera.far = 50.0
	camera.look_at_from_position(camera.position, centre, Vector3.UP)
	viewport.add_child(camera)
	camera.current = true

	stage = Node3D.new()
	viewport.add_child(stage)


func _v3(a: Array) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


## Head and jaw of the skeleton in its rest pose, re-skinned as iron. The
## eyes mesh is kept (hidden) so _eye_points can find the sockets.
func _load_head() -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var path := ProjectSettings.globalize_path("res://tools/kaykit_source/characters/" + str(cfg.get("model", "Skeleton_Minion.glb")))
	var err := doc.append_from_file(path, st)
	if err != OK:
		push_error("Can't read %s" % path)
		quit(1)
	var scene := doc.generate_scene(st) as Node3D
	var keep: Array = cfg.get("keep_meshes", ["Head", "Jaw", "Eyes"])
	var m: Dictionary = cfg.get("skull_material", {})
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var part := str(mi.name).get_slice("_", str(mi.name).get_slice_count("_") - 1)
		if not keep.has(part):
			mi.visible = false
			continue
		if part == "Eyes":
			mi.visible = false
			mi.set_meta("eyes", true)
			continue
		var src: Material = (mi as MeshInstance3D).mesh.surface_get_material(0)
		var mat := StandardMaterial3D.new()
		if src is BaseMaterial3D:
			mat.albedo_texture = (src as BaseMaterial3D).albedo_texture
		mat.albedo_color = Color.html(str(m.get("albedo", "#8a8690")))
		mat.metallic = float(m.get("metallic", 0.85))
		mat.roughness = float(m.get("roughness", 0.38))
		mat.metallic_specular = float(m.get("specular", 0.6))
		(mi as MeshInstance3D).material_override = mat
	return scene


## Screen-space centre and radius of each eye (as seen: left first), from the
## eyes mesh's vertices split by side.
func _eye_points(head: Node3D) -> Array:
	var eyes_mi: MeshInstance3D = null
	for mi in head.find_children("*", "MeshInstance3D", true, false):
		if mi.has_meta("eyes"):
			eyes_mi = mi
	if eyes_mi == null:
		return []
	var verts: PackedVector3Array = eyes_mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var sides := {-1: [], 1: []}
	for v in verts:
		sides[1 if v.x > 0.0 else -1].append(v)
	var out: Array = []
	for side in [-1, 1]:
		var pts: Array = sides[side]
		if pts.is_empty():
			continue
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		for v in pts:
			lo = lo.min(v)
			hi = hi.max(v)
		var c := (lo + hi) * 0.5
		var sc := camera.unproject_position(c)
		var edge := camera.unproject_position(Vector3(hi.x, c.y, c.z))
		out.append({"x": sc.x, "y": sc.y, "r": absf(edge.x - sc.x)})
	out.sort_custom(func(a, b) -> bool: return float(a["x"]) < float(b["x"]))
	return out


## A ring of chain links around the skull, facing the camera: each link is a
## stretched torus, every other one turned edge-on so they interlock.
func _chain_ring() -> Node3D:
	var c: Dictionary = cfg.get("chains", {})
	var ring := Node3D.new()
	var centre := _v3(cfg.get("camera", {}).get("look_at", [0, 1.72, 0]))
	var radius := float(c.get("radius", 0.8))
	var count := int(c.get("links", 26))
	var link_r := float(c.get("link_radius", 0.072))
	var wire := float(c.get("wire", 0.026))
	var stretch := float(c.get("stretch", 1.7))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.html(str(c.get("albedo", "#5a5560")))
	mat.metallic = float(c.get("metallic", 0.9))
	mat.roughness = float(c.get("roughness", 0.42))
	var torus := TorusMesh.new()
	torus.inner_radius = link_r - wire
	torus.outer_radius = link_r
	torus.rings = 24
	torus.ring_segments = 10
	torus.material = mat
	for i in count:
		var a := TAU * float(i) / float(count)
		var r := Vector3(cos(a), sin(a), 0.0)
		var t := Vector3(-sin(a), cos(a), 0.0)
		var normal := Vector3(0, 0, 1) if i % 2 == 0 else r
		var x := t
		var y := normal
		var z := x.cross(y).normalized()
		var link := MeshInstance3D.new()
		link.mesh = torus
		link.transform = Transform3D(Basis(x * stretch, y, z), centre + r * radius)
		ring.add_child(link)
	return ring


func _shoot() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	return img
