## The console frame (UI upgrade, Arlo Dec 23: "a mix of Age of Empires 2,
## StarCraft 2 and Civ 5"): the dark iron panel with a thin gold rim that the
## unit panel, the command card, the tile panel and the top bar share, and the
## gold corner brackets drawn over it. Drawn in code, nothing copied from those
## games: their layout, our own dark fantasy look.
extends RefCounted

const UiStyle = preload("res://src/ui/ui_style.gd")

## Panel colours: near-black iron, a bronze outer rim and a faint inner line.
const IRON := Color(0.06, 0.05, 0.07, 0.94)
const RIM := Color("#6e5426")
const INNER := Color(1, 1, 1, 0.05)
## Slot colour for an empty command-card cell.
const SLOT := Color(0.0, 0.0, 0.0, 0.35)


## The shared panel style. `accent` (optional) tints the rim, e.g. a unit's role colour.
static func panel_style(accent: Color = Color(0, 0, 0, 0), margin: float = 10.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = IRON
	sb.border_color = RIM if accent.a == 0.0 else RIM.lerp(accent, 0.55)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(margin)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 6
	return sb


## The top bar: the same iron, rimmed only along its bottom edge (Civ 5 style strip).
static func bar_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = IRON
	sb.border_color = RIM
	sb.border_width_bottom = 2
	sb.content_margin_left = 10
	sb.content_margin_right = 8
	sb.content_margin_top = 5
	sb.content_margin_bottom = 5
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 5
	return sb


## Gold corner brackets drawn on `panel` itself, over its style box and under
## its children (the content margin keeps them clear).
static func add_corners(panel: Control, color: Color = UiStyle.GOLD, length: float = 14.0) -> void:
	var c := color
	c.a = 0.85
	panel.draw.connect(func() -> void:
		var s := panel.size
		var w := 2.0
		var corners := [[Vector2(1, 1), Vector2(1, 1)], [Vector2(s.x - 1, 1), Vector2(-1, 1)],
			[Vector2(1, s.y - 1), Vector2(1, -1)], [Vector2(s.x - 1, s.y - 1), Vector2(-1, -1)]]
		for k in corners:
			var p: Vector2 = k[0]
			var d: Vector2 = k[1]
			panel.draw_line(p, p + Vector2(d.x * length, 0), c, w)
			panel.draw_line(p, p + Vector2(0, d.y * length), c, w)
			panel.draw_rect(Rect2(p + d * 4.0 - Vector2(1.5, 1.5), Vector2(3, 3)), c))
