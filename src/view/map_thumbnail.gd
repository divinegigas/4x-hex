## A small picture of a generated map for the New game screen's preview:
## each tile a `px` square in its terrain's colour for `season_id`, odd rows
## shifted half a tile like the hex grid, savage lairs as dark red dots when
## `show_lairs`. Pure (an Image, no nodes), so it is tested headless.
extends RefCounted

const Hex = preload("res://src/sim/hex.gd")

const LAIR_COLOR := Color("#c0281e")


static func image(data, map, season_id: String, px: int = 2, show_lairs: bool = true) -> Image:
	var w: int = map.width * px + (px / 2 if px > 1 else 0)
	var h: int = map.height * px
	var img := Image.create(maxi(w, 1), maxi(h, 1), false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var cache := {}
	var lairs: Array[Rect2i] = []
	for c in map.tiles:
		var t = map.tiles[c]
		if not cache.has(t.terrain):
			cache[t.terrain] = data.terrain_color(t.terrain, season_id)
		var off: Vector2i = Hex.axial_to_offset(c)
		var x0: int = off.x * px + ((px / 2) if (off.y & 1) == 1 else 0)
		var r := Rect2i(x0, off.y * px, px, px)
		img.fill_rect(r, cache[t.terrain])
		if show_lairs and t.savage_spawn:
			lairs.append(r.grow(1))  # a dot a little bigger than a tile, so it shows on a small preview
	for r in lairs:
		img.fill_rect(r.intersection(Rect2i(0, 0, w, h)), LAIR_COLOR)
	return img
