## Shared HUD look (UI research changes 1 and 2): the type scale, text and
## meaning colours, one fixed colour per resource and stat, and the icon set.
##
## Text anywhere in the HUD may carry icon tokens, which `rich` turns into
## BBCode for a RichTextLabel:
##   {gold 12}     the gold icon and "12", both in gold's colour
##   {food -3.5}   numbers keep their sign; a "+"/"-" is shown as written
##   {turns 4}     works for every key in COLORS (resources and stats)
##   {gold}        the icon alone
## and glossary links: [url=term:morale]morale[/url] opens a nested tooltip
## (see tooltips.gd and data/glossary.json). Labels that can't show BBCode
## use `plain`, which writes "12 gold".
extends RefCounted

## Type scale at the 1280x720 base resolution (it scales up with the window).
## Nothing a player must read is under SMALL.
const SMALL := 14
const BODY := 16
const HEAD := 20
const TITLE := 28

## Text colours: bone for body, ash for secondary, gold for headings and what
## can be pressed, green / red for gains and losses.
const BONE := Color("#e6dcc8")
const ASH := Color("#a39a8c")
const GOLD := Color("#e8c15a")
const GOOD := Color("#8fbf63")
const BAD := Color("#d8553f")
const WARN := Color("#e6a23c")

## One fixed colour per resource and stat, the same in every place it appears.
const COLORS := {
	"gold": Color("#e8c15a"),
	"wood": Color("#c08a52"),
	"stone": Color("#aab2bb"),
	"food": Color("#9fca5c"),
	"manpower": Color("#e0907a"),
	"population": Color("#d9c7a3"),
	"supply": Color("#6fbcc4"),
	"turns": Color("#b9b0a2"),
	"health": Color("#e0605a"),
	"damage": Color("#e9d8b6"),
	"moves": Color("#8db8e8"),
	"morale": Color("#c69be0"),
	"production": Color("#d7a36a"),
	"walls": Color("#aab2bb"),
	"general": Color("#e8c15a"),
	"rank": Color("#e8c15a"),
	"win": Color("#8fbf63"),
	"losses": Color("#d8553f"),
	"research": Color("#7fb3e8"),
}
## Words used by `plain` for each token.
const NAMES := {
	"gold": "gold", "wood": "wood", "stone": "stone", "food": "food", "manpower": "manpower",
	"population": "population", "supply": "supply", "turns": "turns", "health": "health",
	"damage": "damage", "moves": "moves", "morale": "morale", "production": "production",
	"walls": "walls", "general": "", "rank": "rank", "win": "", "losses": "lost",
	"research": "research",
}
## Unit roles, matching the map's name plates (data/view.json unit_roles).
const ROLE_COLORS := {
	"combat": Color("#d0473c"),
	"support": Color("#e6a23c"),
	"settler": Color("#6cc35a"),
	"civilian": Color("#b8b0a0"),
}

const ICON_DIR := "res://assets/ui/gi/"
const BODY_FONT := "res://assets/fonts/FiraSans-Regular.ttf"
const MEDIUM_FONT := "res://assets/fonts/FiraSans-Medium.ttf"
const DISPLAY_FONT := "res://assets/fonts/GrenzeGotisch.ttf"

static var _fonts := {}
static var _icons := {}
static var _glossary := {}
static var _token := RegEx.create_from_string("\\{([a-z_]+)(?: ([^{}]*))?\\}")


## Fira Sans (SIL OFL) with tabular figures, so numbers line up and don't jiggle.
static func body_font() -> Font:
	return _font(BODY_FONT, true)


static func medium_font() -> Font:
	return _font(MEDIUM_FONT, true)


## Grenze Gotisch, for display only: city names and screen titles.
static func display_font() -> Font:
	return _font(DISPLAY_FONT, false)


static func _font(path: String, tabular: bool) -> Font:
	if _fonts.has(path):
		return _fonts[path]
	var f: Font = null
	if ResourceLoader.exists(path):
		var base: Font = load(path)
		if tabular:
			var v := FontVariation.new()
			v.base_font = base
			var ts := TextServerManager.get_primary_interface()
			v.opentype_features = {ts.name_to_tag("tnum"): 1}
			f = v
		else:
			f = base
	_fonts[path] = f
	return f


## The icon texture for `key` (a resource, stat, action or unit type), or null.
static func icon(key: String) -> Texture2D:
	if _icons.has(key):
		return _icons[key]
	var path := ICON_DIR + key + ".svg"
	var tex: Texture2D = load(path) if ResourceLoader.exists(path) else null
	_icons[key] = tex
	return tex


static func has_icon(key: String) -> bool:
	return icon(key) != null


static func color_of(key: String, fallback: Color = BONE) -> Color:
	return COLORS.get(key, fallback)


## BBCode for one icon at `size` px, tinted.
static func icon_bb(key: String, size: int = BODY, tint: Color = Color(0, 0, 0, 0)) -> String:
	if not has_icon(key):
		return ""
	var col := tint if tint.a > 0.0 else color_of(key)
	return "[img=%dx%d color=#%s]%s%s.svg[/img]" % [size, size, col.to_html(false), ICON_DIR, key]


## A number as the HUD writes it: whole numbers plain, others to one decimal.
static func num(v: float) -> String:
	if absf(v - roundf(v)) < 0.05:
		return str(roundi(v))
	return "%.1f" % v


## "+12" / "-3.5" / "0" for a per-turn change.
static func signed(v: float) -> String:
	if absf(v) < 0.05:
		return "0"
	return ("+" if v > 0.0 else "-") + num(absf(v))


## A per-turn change in green (up) or red (down); grey when it doesn't move.
static func delta_bb(v: float) -> String:
	var col := GOOD if v > 0.05 else (BAD if v < -0.05 else ASH)
	return "[color=#%s]%s[/color]" % [col.to_html(false), signed(v)]


## Turn icon tokens ({gold 12}) into BBCode icons and coloured numbers. Text
## is otherwise left as it is, so it may already hold BBCode.
static func rich(text: String, size: int = BODY) -> String:
	var out := ""
	var at := 0
	for m in _token.search_all(text):
		out += text.substr(at, m.get_start() - at)
		var key := m.get_string(1)
		var value := m.get_string(2)
		if not has_icon(key):
			out += m.get_string()
		else:
			out += icon_bb(key, size)
			if value != "":
				out += "[color=#%s]%s[/color]" % [color_of(key).to_html(false), value]
		at = m.get_end()
	return out + text.substr(at)


## Tokens written out as words ("{gold 12}" -> "12 gold"), and BBCode removed,
## for plain Labels and tests.
static func plain(text: String) -> String:
	var out := ""
	var at := 0
	for m in _token.search_all(text):
		out += text.substr(at, m.get_start() - at)
		var key := m.get_string(1)
		var value := m.get_string(2)
		var word: String = NAMES.get(key, key)
		out += (value + (" " + word if word != "" else "")) if value != "" else word
		at = m.get_end()
	out += text.substr(at)
	return RegEx.create_from_string("\\[/?[a-z]+[^\\]]*\\]").sub(out, "", true)


## A glossary link: hovering `text` opens the term's own tooltip.
static func term(id: String, text: String = "") -> String:
	return "[url=term:%s]%s[/url]" % [id, text if text != "" else id]


## Glossary entries from data/glossary.json: id -> {"title", "text"}.
static func glossary() -> Dictionary:
	if _glossary.is_empty():
		var f := FileAccess.open("res://data/glossary.json", FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				for k in parsed:
					if not str(k).begins_with("_"):
						_glossary[k] = parsed[k]
	return _glossary


## The tooltip text for a glossary term, or "".
static func term_tip(id: String) -> String:
	var e: Dictionary = glossary().get(id, {})
	if e.is_empty():
		return ""
	return "[b]%s[/b]\n%s" % [str(e.get("title", id)), str(e.get("text", ""))]
