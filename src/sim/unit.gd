## A piece on the map (design doc section 10). Build step 4 has the civilian
## Settlers and Engineers. Build step 5 adds armies: type_id "army", led by a
## general (general_id) and carrying combat units (troops, Troop objects).
extends RefCounted

var id: int
## Key into units.json, e.g. "settler".
var type_id: String
var owner_id: int
var coord: Vector2i
## Movement points left this round (reset at the start of every round).
var moves_left: float = 0.0
## Engineers: the improvement being built where the unit stands ("" when
## idle, "clear" when clearing the terrain), the city it is for (-1 for
## clearing), and progress toward job_work. Improvements gain the city's
## production each round; clearing gains 1 a round (job_work is its rounds).
var job: String = ""
var job_city_id: int = -1
var job_progress: float = 0.0
var job_work: float = 0.0
## Armies: the general leading it and its combat units (Troop).
## Detachments (type_id "detachment") carry troops too, but have no general.
var general_id: int = -1
var troops: Array = []
## Detachments: the army they march to join (-1: heading home) and the city
## they came from, which takes them back if the army is gone.
var target_id: int = -1
var home_city_id: int = -1
## Detachments sent to a camp's garrison instead of an army (-1: none).
var target_camp_id: int = -1
## Armies (build step 6): morale (0-200, 100 = steady), turns in a row without
## enough food, and where last turn's food came from ("city", "camp", "store"
## or "none"; "" before the first supply check).
var morale: float = 100.0
## Attacks this army has made this turn (battle.json repeat_attacks).
var attacks_made: int = 0
var starving_rounds: int = 0
var supply: String = ""
## Road order (engineers and combat engineers): lay road tile by tile to road_to.
var laying_road: bool = false
## Savage bands (build step 9): the kind of band ("" for everyone else, a
## savages.json bands key or "rebels"), the lair or city it came from, and for
## rebels the rounds left before they disband.
var band_kind: String = ""
var band_home: Vector2i = Vector2i.ZERO
var band_rounds: int = 0
## Mercenary companies (build step 10): the kind of company ("" for everyone
## else, a mercenaries.json companies key or "rebels"), its name ("Iron
## Wolves"), the war camp it musters at (its home), and while hired the
## rounds left on its contract (0 while free).
var merc_kind: String = ""
var merc_name: String = ""
var merc_home: Vector2i = Vector2i.ZERO
var contract_rounds: int = 0
var road_to: Vector2i = Vector2i.ZERO
## March order (build step 5, piece 5): the piece walks toward march_to at
## the start of every round until it arrives or the way is blocked.
var marching: bool = false
## Attack move (Arlo, Dec 17): march on `attack_to` and attack it on reaching
## it. attack_unit_id follows an enemy piece that moves (-1 for a city or camp).
var attack_moving: bool = false
var attack_to: Vector2i = Vector2i.ZERO
var attack_unit_id: int = -1
var march_to: Vector2i = Vector2i.ZERO
## Orders for the idle-unit prompt (next-turn button, Dec 17): a held piece
## stays put and isn't counted as idle until it is given an order; a skipped
## one isn't counted for the round it was skipped in.
var holding: bool = false
var skipped_round: int = 0


func _init(unit_id: int = 0, unit_type: String = "", owner: int = -1, at: Vector2i = Vector2i.ZERO) -> void:
	id = unit_id
	type_id = unit_type
	owner_id = owner
	coord = at
