## A faction on the map: for now just identity and a treasury.
## Turn order (Leader stat), AI control and diplomacy join in later build steps.
extends RefCounted

const TREASURY_KEYS := ["wood", "stone", "gold"]

var id: int
var faction_name: String
var race_id: String
## Display colour for borders and banners (html string from races.json).
var color_html: String
var is_player: bool
## Faction-wide stock of wood, stone and gold.
var treasury: Dictionary = {"wood": 0.0, "stone": 0.0, "gold": 0.0}
## Combat bonuses from tech: "attack", "defense" or "<unit>:attack" -> multiplier.
var combat_mods: Dictionary = {}
## Tech tree (build step 13, src/sim/tech.gd): known tech ids, the tech being
## researched ("" for none) and the points put into it (spare points wait here).
var techs: Array = []
var researching: String = ""
var research_progress: float = 0.0
## Highest trainable tier per unit type that tech raised (units.json
## combat.unlocked_tier for the rest).
var unit_tiers: Dictionary = {}
## Sums of the techs' "mod" effects (techs.json _notes lists the keys).
var tech_mods: Dictionary = {}
## Names of generals that can still be hired (generals.json pool_size).
var general_pool: Array[String] = []
## How many names of the race's general_names have been given out (to the
## starting generals, the pool and new lieutenants).
var general_names_used: int = 0
## Lives off the land: its armies and garrisons need no supply and never
## starve (the debug raiders now; savages in build step 9).
var forages: bool = false
## The Savages faction (build step 9): bands from lairs and rebels.
var is_savage: bool = false
## The Mercenaries faction (build step 10): war camps and free companies.
var is_mercenary: bool = false


func _init(faction_id: int = 0, display_name: String = "", race: String = "", color: String = "#ffffff", player: bool = false) -> void:
	id = faction_id
	faction_name = display_name
	race_id = race
	color_html = color
	is_player = player
## A city state (build step 11): a neutral town with its own mini-AI
## (src/sim/city_states.gd). Its kind is a city_states.json kinds key.
var is_city_state: bool = false
var cs_kind: String = ""
## Border colour on the map ("" = the race's border colour). City states each
## have their own.
var border_html: String = ""
## City states: how they feel about each other side (faction id -> -100..100).
var attitude: Dictionary = {}
## City states: sides with a trade pact (faction id -> the round it was signed).
var pacts: Dictionary = {}
## City states: the round they last put a bounty on a side (faction id -> round).
var bounty_rounds: Dictionary = {}
## A rival kingdom (build step 12): an AI side that plays like the player
## (src/sim/rivals.gd).
var is_rival: bool = false
## Rivals: the AI's memory (war round, settler goals, army targets, fallen).
var ai: Dictionary = {}
