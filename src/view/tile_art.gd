## Which baked KayKit sprite each tile, building and river shows.
## Pure (no Nodes): reads the atlas index (assets/tiles/kaykit_atlas.json, made
## by tools/bake_tiles.gd) and the picking rules in data/view.json `tile_art`,
## so it can be tested headless.
extends RefCounted

const ATLAS_JSON := "res://assets/tiles/kaykit_atlas.json"
const ATLAS_PNG := "res://assets/tiles/kaykit_atlas.png"

## Atlas pixels per world pixel.
var supersample := 1.5
## name -> {"rect": Rect2 (atlas pixels), "origin": Vector2 (tile centre inside rect),
## "supersample": atlas pixels per world pixel for this sprite}
var sprites := {}
## Merged buildings (Dec 15): shape name -> the member tiles as axial offsets
## from the tile the big sprite is drawn on (tools/kaykit_bake.json merged_buildings).
var merged_shapes := {}
## [{"name": String, "mask": int}] river sprites and the hex sides their water reaches.
var rivers: Array = []
## Shore tiles: [{"name", "mask"}], mask = the sides that stay water.
var coasts: Array = []
## Inland lake shore tiles (low beach, Dec 15), the same shape.
var lake_coasts: Array = []
## River-mouth shore tiles: "<mask>_<river side>" -> sprite name.
var estuaries := {}
## The same for river mouths on inland lakes.
var lake_estuaries := {}
## Names of the shore sprites, for is_shore.
var _shore_names := {}
## Atlas rect of a plain white block, for untextured shapes.
var white := Rect2(2, 2, 8, 8)
## data/view.json tile_art.
var rules := {}
var errors: PackedStringArray = []


func _init(view_config: Dictionary = {}, atlas_path: String = ATLAS_JSON) -> void:
	rules = view_config.get("tile_art", {})
	if not FileAccess.file_exists(atlas_path):
		errors.append("Missing tile atlas index %s" % atlas_path)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(atlas_path))
	if typeof(parsed) != TYPE_DICTIONARY:
		errors.append("Could not parse %s" % atlas_path)
		return
	supersample = float(parsed.get("supersample", 1.5))
	var w: Array = parsed.get("white", [2, 2, 8, 8])
	white = Rect2(float(w[0]), float(w[1]), float(w[2]), float(w[3]))
	var raw: Dictionary = parsed.get("sprites", {})
	for name in raw:
		var r: Array = raw[name]["rect"]
		var o: Array = raw[name]["origin"]
		sprites[name] = {
			"rect": Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3])),
			"origin": Vector2(float(o[0]), float(o[1])),
			"supersample": float(raw[name].get("supersample", supersample)),
		}
	var shapes: Dictionary = parsed.get("merged_shapes", {})
	for shape in shapes:
		var offs: Array[Vector2i] = []
		for m in shapes[shape]:
			offs.append(Vector2i(int(m[0]), int(m[1])))
		offs.sort_custom(_coord_less)
		merged_shapes[shape] = offs
	rivers = parsed.get("rivers", [])
	for piece in parsed.get("coasts", []):
		if bool(piece.get("lake", false)):
			lake_coasts.append(piece)
		else:
			coasts.append(piece)
		_shore_names[str(piece["name"])] = true
		_shore_names[str(piece["name"]) + "@winter"] = true
	for piece in parsed.get("estuaries", []):
		var into: Dictionary = lake_estuaries if bool(piece.get("lake", false)) else estuaries
		into["%d_%d" % [int(piece["mask"]), int(piece["river"])]] = str(piece["name"])
		_shore_names[str(piece["name"])] = true
		_shore_names[str(piece["name"]) + "@winter"] = true


## What a map piece is for, which picks its badge colour and icon (view.json
## `unit_roles`): "combat" (armies, reinforcements, combat units), "support"
## (anything that builds: engineers, combat engineers), "settler" (founds
## cities) or "civilian". `unit_def` is the type's units.json entry ({} for the
## reserved army / detachment types).
static func unit_role(type_id: String, unit_def: Dictionary) -> String:
	if type_id == "army" or type_id == "detachment" or type_id == "fleet":
		return "combat"
	var cls := str(unit_def.get("class", ""))
	if cls == "combat":
		return "combat"
	if cls == "support" or unit_def.has("builds") or unit_def.has("builds_water") or unit_def.has("builds_camps"):
		return "support"
	if unit_def.has("founds_city"):
		return "settler"
	return "civilian"


func has_sprite(name: String) -> bool:
	return sprites.has(name)


## Same coordinate -> same variant, so the map looks the same every time.
static func variant_index(c: Vector2i, count: int) -> int:
	if count <= 1:
		return 0
	var h: int = (c.x * 73856093) ^ (c.y * 19349663)
	return posmod(h, count)


## The ground sprite for a tile. `river_strong` / `river_weak` are the masks of
## neighbouring river tiles and other water (only used for river terrain).
func terrain_sprite(terrain: String, c: Vector2i, winter: bool, improvement: String = "", river_strong: int = 0, river_weak: int = 0, coast_water: int = -1) -> String:
	var name := ""
	var bases: Dictionary = rules.get("improvement_ground", {})
	if improvement != "" and bases.has(improvement):
		name = str(bases[improvement])
	elif terrain == "river":
		name = river_sprite(river_strong, river_weak)
	elif coast_water >= 0 and coast_sprite(coast_water, terrain == "lake") != "":
		name = coast_sprite(coast_water, terrain == "lake")
	else:
		var by_terrain: Dictionary = rules.get("terrain", {})
		var options: Array = by_terrain.get(terrain, [rules.get("fallback", "grass")])
		name = str(options[variant_index(c, options.size())])
	if winter and sprites.has(name + "@winter"):
		return name + "@winter"
	return name


## Pick the river piece whose water best matches the wanted sides: river
## neighbours count most, then lakes and the sea; water running into dry land
## costs, and a river neighbour left unjoined costs a little.
func river_sprite(strong: int, weak: int) -> String:
	var best := ""
	var best_score := -1000
	for r in rivers:
		var m := int(r["mask"])
		var score := 3 * _bits(m & strong) + _bits(m & weak) - 2 * _bits(m & ~(strong | weak)) - _bits(strong & ~m)
		if score > best_score or (score == best_score and str(r["name"]) < best):
			best_score = score
			best = str(r["name"])
	return best if best != "" else str(rules.get("fallback", "grass"))


## The river-mouth shore tile for a tile whose water sides are `water` with a
## river coming in through side `river` (a land side), or "" when none is baked.
## `lake` picks the inland lake version (low banks).
func estuary_sprite(water: int, river: int, winter: bool = false, lake: bool = false) -> String:
	var table: Dictionary = lake_estuaries if lake and not lake_estuaries.is_empty() else estuaries
	var name: String = table.get("%d_%d" % [water & 63, river], "")
	if name != "" and winter and sprites.has(name + "@winter"):
		return name + "@winter"
	return name


## True for a shore sprite (land and water in one tile), summer or winter.
func is_shore(sprite_name: String) -> bool:
	return _shore_names.has(sprite_name)


## The shore piece whose water sides match `water` (bit d = Hex.DIRECTIONS[d]
## is a water neighbour) on at least `coast_min_match` of the 6 sides (view.json
## tile_art), best match first; "" when none is close (open water stays plain).
## `lake` picks the inland lake version (low beach).
func coast_sprite(water: int, lake: bool = false) -> String:
	if water & 63 == 63:
		return ""
	var pieces: Array = lake_coasts if lake and not lake_coasts.is_empty() else coasts
	var need := int(rules.get("coast_min_match", 5))
	var best := ""
	var best_score := -1
	for piece in pieces:
		var score := 6 - _bits(int(piece["mask"]) ^ water)
		if score > best_score or (score == best_score and str(piece["name"]) < best):
			best_score = score
			best = str(piece["name"])
	return best if best_score >= need else ""


static func _bits(v: int) -> int:
	var n := 0
	var x := v & 63
	while x != 0:
		n += x & 1
		x >>= 1
	return n


## The building sprite for an improvement or "city", in the KayKit colour
## closest to the owner's banner. "" if there is none.
func building_sprite(kind: String, banner: Color) -> String:
	if sprites.has(kind):
		return kind
	var best := ""
	var best_d := 10.0
	var colors: Dictionary = rules.get("building_hues", {"blue": 0.6, "red": 0.0, "green": 0.33, "yellow": 0.13})
	for color in colors:
		var name := "%s_%s" % [kind, color]
		if not sprites.has(name):
			continue
		var d := absf(banner.h - float(colors[color]))
		d = minf(d, 1.0 - d)
		if d < best_d:
			best_d = d
			best = name
	return best


static func _coord_less(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y or (a.y == b.y and a.x < b.x)


## The member a merged building is drawn on: the front-most (highest row, then
## furthest right), which the map draws last of the three.
static func merge_anchor(members: Array) -> Vector2i:
	var best: Vector2i = members[0]
	for m in members:
		if _coord_less(best, m):
			best = m
	return best


## The shape name ("up", "down", "line_e", ...) of three member tiles, or "".
func merged_shape(members: Array) -> String:
	if members.size() != 3:
		return ""
	var anchor := merge_anchor(members)
	var offs: Array[Vector2i] = []
	for m in members:
		offs.append(Vector2i(m) - anchor)
	offs.sort_custom(_coord_less)
	for shape in merged_shapes:
		if merged_shapes[shape] == offs:
			return shape
	return ""


## The big sprite for a merged building ("<merged>_<shape>" in the colour
## nearest the banner), or "" when the atlas has none (the map then draws the
## three buildings on their own).
func merged_sprite(merged_id: String, members: Array, banner: Color) -> String:
	var shape := merged_shape(members)
	if shape == "":
		return ""
	return building_sprite("%s_%s" % [merged_id, shape], banner)


## The military camp sprite (tile_art.camp), or "" when the atlas has none.
func camp_sprite() -> String:
	var name := str(rules.get("camp", ""))
	return name if sprites.has(name) else ""


## The sprite for a unit type (data/view.json tile_art.units), or "" when it
## has none (the map then draws a placeholder). Engineers at work use the
## "_working" pose when the atlas has one.
func unit_sprite(type_id: String, working: bool = false) -> String:
	var units: Dictionary = rules.get("units", {})
	var name := str(units.get(type_id, ""))
	if name == "" or not sprites.has(name):
		return ""
	if working and sprites.has(name + "_working"):
		return name + "_working"
	return name


## The skeleton camp drawn on a savage lair: one of tile_art.lairs, picked by
## coordinate so a lair always looks the same. "" when the atlas has none.
func lair_sprite(c: Vector2i) -> String:
	var options: Array = []
	for name in rules.get("lairs", []):
		if sprites.has(str(name)):
			options.append(str(name))
	if options.is_empty():
		return ""
	return options[variant_index(c, options.size())]
