## A city: population plus the food and manpower stored in it.
## Its tiles are the map tiles whose city_id is this city's id; it works the
## centre plus the tiles in `worked`.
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
## Control range: how far out from its centre the city's border reaches.
## Starts at economy.json city_claim_radius (every tile that far is claimed);
## after that the border grows one tile at a time (GameState.grow_border /
## buy_border) and this is the farthest claimed tile.
var border_radius: int = 0
## Tiles the border has taken since founding (grown or bought); prices the next.
var border_tiles_added: int = 0
## People grown while morale was high, toward the next tile of border.
var border_progress: float = 0.0
## The unit type being trained ("" when idle) and the production put into it
## so far; it appears once that reaches the type's train_work.
var training: String = ""
var training_progress: float = 0.0
## Tier of the unit being trained (combat units; civilians are always 1).
var training_tier: int = 1
## Combat units waiting in the city (Troop). They defend it (fighting comes in
## build step 7) until a general takes them into an army.
var reserve: Array = []
## Tiles the citizens work (one per whole person; the centre is free and not
## listed). See GameState.sync_citizens / work_tile / stop_working.
var worked: Array[Vector2i] = []
## Which yields new citizens look for: an id from economy.json citizens.focus.
var focus: String = "balanced"
## The Economy report from the last resolved round (empty before the first).
var last_report: Dictionary = {}
## The round savages last plundered this city (build step 9): they leave it
## alone for savages.json plunder_cooldown rounds after.
var plundered_round: int = -1000


func _init(city_id: int = 0, display_name: String = "", owner: int = -1, at: Vector2i = Vector2i.ZERO) -> void:
	id = city_id
	city_name = display_name
	owner_id = owner
	coord = at
