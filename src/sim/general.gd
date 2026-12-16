## A general (design doc section 11: "commander" in the doc). Every army is led
## by one; a general not leading an army waits in one of the faction's cities.
## Level caps the army's size (generals.json army_size).
##
## Build step 8: each general has one bonus type (generals.json bonus_types)
## that grows with level, and a general who reaches lieutenant_level gains a
## lieutenant. The general and their lieutenants form a chain (each has at most
## one lieutenant); the whole chain travels and waits together, and its
## bonuses add up. A lieutenant can split off to lead a smaller army.
extends RefCounted

var id: int
var general_name: String
var owner_id: int
var level: int = 1
var xp: float = 0.0
## The city the general waits in, or -1 while leading an army. A lieutenant
## waits wherever their chain's head waits.
var city_id: int = -1
## The army (a Unit of type "army") the general's chain leads, or -1.
var army_id: int = -1
## Key into generals.json bonus_types, e.g. "cavalry".
var bonus_id: String = ""
## This general's own lieutenant (a General id), or -1.
var lieutenant_id: int = -1
## The general this one serves as lieutenant, or -1 when they head a chain.
var superior_id: int = -1
## True once reaching lieutenant_level has given them a lieutenant; after that
## an empty place is only filled by appointing a waiting general.
var earned_lieutenant: bool = false


func _init(general_id: int = 0, display_name: String = "", owner: int = -1) -> void:
	id = general_id
	general_name = display_name
	owner_id = owner


func is_lieutenant() -> bool:
	return superior_id >= 0
