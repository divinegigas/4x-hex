## A general (design doc section 11: "commander" in the doc). Every army is led
## by one; a general not leading an army waits in one of the faction's cities.
## Level caps the army's size (generals.json army_size). Lieutenants, bonus
## types and battle XP come in build step 8.
extends RefCounted

var id: int
var general_name: String
var owner_id: int
var level: int = 1
var xp: float = 0.0
## The city the general waits in, or -1 while leading an army.
var city_id: int = -1
## The army (a Unit of type "army") the general leads, or -1.
var army_id: int = -1


func _init(general_id: int = 0, display_name: String = "", owner: int = -1) -> void:
	id = general_id
	general_name = display_name
	owner_id = owner
