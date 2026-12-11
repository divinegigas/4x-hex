## A city: population plus the food and manpower stored in it.
## Its tiles are the map tiles whose city_id is this city's id.
extends RefCounted

var id: int
var city_name: String
var owner_id: int
var coord: Vector2i
var population: float = 1.0
var food: float = 0.0
var manpower: float = 0.0
## 0-100. Scales manpower (doc section 8).
var stamina: float = 100.0
## 0-200. morale / 100 multiplies everything the city produces.
var morale: float = 100.0
## "low", "normal" or "high" (condition.json).
var pace: String = "normal"
## "half", "normal" or "extra" (condition.json).
var rations: String = "normal"
## Population lost to rebellion so far; becomes savages in build step 9.
var rebels: float = 0.0
## True when last round's food ran out (doc section 7: "when food hits zero").
var starving: bool = false
## One unit trained and one improvement built per round (doc section 6);
## both reset when a new round starts.
var trained_this_round: bool = false
var built_this_round: bool = false
## The Economy report from the last resolved round (empty before the first).
var last_report: Dictionary = {}


func _init(city_id: int = 0, display_name: String = "", owner: int = -1, at: Vector2i = Vector2i.ZERO) -> void:
	id = city_id
	city_name = display_name
	owner_id = owner
	coord = at
