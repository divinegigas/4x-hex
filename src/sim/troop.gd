## One combat unit (design doc section 10's "unit": infantry, cavalry, ranged
## or siege at a tier). Troops are not pieces on the map by themselves: a troop
## waits in a city's reserve (City.reserve), marches in an army (Unit.troops)
## or, from later pieces of build step 5, travels as a reinforcement or
## garrisons a camp. Map pieces are Unit (src/sim/unit.gd).
extends RefCounted

var id: int
## Key into units.json, e.g. "infantry".
var type_id: String
## 1-5. Health and damage are base x (1 + tier_growth)^(tier - 1).
var tier: int = 1
var owner_id: int
## Current health; starts at the tier's maximum. Battles (build step 7) lower it.
var health: float = 0.0
## Battle experience (build step 8, units.json veterancy). A unit with enough
## rises a tier, but only up to the tier that can be trained.
var xp: float = 0.0


func _init(troop_id: int = 0, troop_type: String = "", owner: int = -1, troop_tier: int = 1) -> void:
	id = troop_id
	type_id = troop_type
	owner_id = owner
	tier = troop_tier
