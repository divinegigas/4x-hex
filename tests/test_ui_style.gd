extends "res://tests/test_case.gd"
## The HUD's shared style (src/ui/ui_style.gd): icon tokens, the glossary
## behind nested tooltips, and the icon set (UI research changes 1, 2 and 4).

const UiStyle = preload("res://src/ui/ui_style.gd")


func test_tokens_become_icons_and_coloured_numbers() -> void:
	var bb := UiStyle.rich("Costs {gold 12} and {turns 3}")
	check(bb.contains("[img=") and bb.contains("gold.svg"), "gold icon")
	check(bb.contains("[color=#%s]12[/color]" % UiStyle.COLORS["gold"].to_html(false)), "number in gold's colour")
	check(bb.contains("turns.svg"), "turns icon")
	check_eq(UiStyle.plain("Costs {gold 12} and {turns 3}"), "Costs 12 gold and 3 turns")
	check_eq(UiStyle.plain("[url=term:morale]morale[/url] {food}"), "morale food")
	check_eq(UiStyle.rich("{nonsense 4}"), "{nonsense 4}", "unknown tokens are left alone")


func test_numbers_and_changes() -> void:
	check_eq(UiStyle.num(12.0), "12")
	check_eq(UiStyle.num(2.25), "2.2")
	check_eq(UiStyle.signed(3.0), "+3")
	check_eq(UiStyle.signed(-1.5), "-1.5")
	check_eq(UiStyle.signed(0.01), "0")
	check(UiStyle.delta_bb(2.0).contains(UiStyle.GOOD.to_html(false)), "gains are green")
	check(UiStyle.delta_bb(-2.0).contains(UiStyle.BAD.to_html(false)), "losses are red")


func test_type_scale_has_nothing_under_14() -> void:
	for size in [UiStyle.SMALL, UiStyle.BODY, UiStyle.HEAD, UiStyle.TITLE]:
		check(size >= 14, "size %d" % size)
	check(UiStyle.body_font() != null, "body font loads")
	check(UiStyle.display_font() != null, "display font loads")


func test_every_icon_in_the_list_exists() -> void:
	var f := FileAccess.open("res://tools/ui_icons.json", FileAccess.READ)
	var icons: Dictionary = JSON.parse_string(f.get_as_text())
	for key in icons:
		if str(key).begins_with("_"):
			continue
		check(UiStyle.has_icon(key), "icon %s" % key)
	for key in UiStyle.COLORS:
		check(UiStyle.has_icon(key), "coloured stat %s has an icon" % key)


func test_glossary_links_point_at_real_entries() -> void:
	var g := UiStyle.glossary()
	check(g.size() >= 10, "glossary loaded")
	var link := RegEx.create_from_string("\\[url=term:([a-z_]+)\\]")
	for id in g:
		check(str(g[id].get("title", "")) != "", "%s has a title" % id)
		for m in link.search_all(str(g[id].get("text", ""))):
			check(g.has(m.get_string(1)), "%s links to %s" % [id, m.get_string(1)])
	check(UiStyle.term_tip("morale").contains("Morale"), "term tooltip text")
	check_eq(UiStyle.term_tip("no_such_term"), "")
