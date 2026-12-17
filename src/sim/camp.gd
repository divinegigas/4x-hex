## A military camp (design doc section 10): built by combat engineers, holds a
## garrison of units (Troop). Stores and supply lines come in build step 6,
## fighting over camps in step 7.
extends RefCounted

var id: int
var camp_name: String
var owner_id: int
var coord: Vector2i
var health: float
var max_health: float
## Units stationed here (Troop).
var garrison: Array = []
## Food in store (build step 6): refilled while the camp is connected to a
## city by road, eaten by its garrison and nearby armies when cut off.
var food: float = 0.0
## Whether last turn's supply check found it connected, and whether it ever was.
var connected: bool = false
var ever_connected: bool = false
## Savage lairs (build step 9) are camps of the Savages faction: lair_kind is
## the savages.json band kind it sends out ("" for an ordinary camp).
var lair_kind: String = ""
var last_spawn_round: int = -1000
## Mercenary war camps (build step 10) are camps of the Mercenaries faction:
## war_kind is the mercenaries.json company kind it musters ("" otherwise).
var war_kind: String = ""


func _init(camp_id: int = 0, display_name: String = "", owner: int = -1, at: Vector2i = Vector2i.ZERO, hp: float = 100.0) -> void:
	id = camp_id
	camp_name = display_name
	owner_id = owner
	coord = at
	health = hp
	max_health = hp
