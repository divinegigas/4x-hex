## One hex of the world map. Holds state only; stats are derived on demand
## from terrain data plus the current season, so a season flip needs no
## per-tile rewrite.
extends RefCounted

const YIELD_KEYS := ["food", "wood", "stone", "gold"]

var coord: Vector2i
## Coords of tiles whose look changed (terrain, owner, improvement, merge,
## road, ravage) since the map view last looked (HUD tweaks Dec 24, Arlo:
## "a big lag sometimes between actions and turns"): MapView.refresh only
## re-checks the bands of rows that hold these, instead of the whole map.
static var look_changed: Dictionary = {}
## Bumped when any tile changes owner or merge, so the map view rebuilds its
## border lines and merged-building list only then.
static var owner_version: int = 0
static var merge_version: int = 0
var terrain: String:
	set(v):
		if v != terrain:
			look_changed[coord] = true
		terrain = v
## Faction id; -1 means unclaimed.
var owner_id: int = -1:
	set(v):
		if v != owner_id:
			look_changed[coord] = true
			owner_version += 1
		owner_id = v
## Id of the city this tile belongs to and yields for; -1 when none.
## Any change of any tile's city bumps claims_version, so Economy can keep each
## city's tile list between changes instead of scanning the whole map.
var city_id: int = -1:
	set(v):
		if v != city_id:
			claims_version += 1
		city_id = v
static var claims_version: int = 0
## "" or "city", or an id from improvements.json ("farm", "mine", "lumber_camp",
## "market", ...). Camps and roads join in steps 5-6.
var improvement: String = "":
	set(v):
		if v != improvement:
			look_changed[coord] = true
		improvement = v
## The merged building this tile is part of (improvements.json "merges", e.g.
## "grand_market"), or "". Three tiles merge; `merge_key` is the group's lowest
## coordinate, the same on all three.
var merged: String = "":
	set(v):
		if v != merged:
			look_changed[coord] = true
			merge_version += 1
		merged = v
var merge_key: Vector2i = Vector2i.ZERO
## Savage lair: savages spawn here (build step 9).
var savage_spawn: bool = false
## A resource deposit on this tile ("gold", or ""); data/deposits.json (Dec 18).
var deposit: String = ""
## Faction whose road runs over this tile (build step 6), or -1 for none.
var road_owner: int = -1:
	set(v):
		if v != road_owner:
			look_changed[coord] = true
		road_owner = v
## Seasons of reduced yield left after pillaging or ravaging.
var ravaged_seasons: int = 0:
	set(v):
		if (v > 0) != (ravaged_seasons > 0):
			look_changed[coord] = true
		ravaged_seasons = v


func _init(c: Vector2i = Vector2i.ZERO, terrain_id: String = "") -> void:
	coord = c
	terrain = terrain_id


func is_ravaged() -> bool:
	return ravaged_seasons > 0


## Season-neutral stats ("" matches no season, so no seasonal multiplier):
## used to rank tiles for citizens.
func neutral_stats(data) -> Dictionary:
	return stats(data, "")


## Called once per season flip.
func tick_season() -> void:
	if ravaged_seasons > 0:
		ravaged_seasons -= 1


## Effective stat block for `season_id`:
## terrain base -> terrain season override -> improvement yields (farms, mines,
## lumber camps; not districts, which yield to their city)
## -> global season multipliers -> ravaged. Improvement upkeep is not included
## (the economy charges it per city, after pace and morale).
## Returns {passable, move_cost, food, wood, stone, gold}.
func stats(data, season_id: String) -> Dictionary:
	var t: Dictionary = data.terrain(terrain)
	var base: Dictionary = t.get("base", {})
	var out: Dictionary = base.duplicate(true)
	var all_overrides: Dictionary = t.get("season_overrides", {})
	var overrides: Dictionary = all_overrides.get(season_id, {})
	for k in overrides:
		out[k] = overrides[k]

	for k in YIELD_KEYS:
		out[k] = float(out.get(k, 0.0))
	if improvement != "" and improvement != "city":
		var imp: Dictionary = data.improvement(improvement)
		# District yields go to the city directly (Economy.improvement_effects).
		if str(imp.get("kind", "")) != "district":
			var adds: Dictionary = imp.get("yields", {})
			var mult: float = data.merge_output(merged)
			for k in adds:
				out[k] = float(out.get(k, 0.0)) + float(adds[k]) * mult
	if deposit != "":
		var extra: Dictionary = data.deposits.get(deposit, {}).get("yields", {})
		for k in extra:
			out[k] = float(out.get(k, 0.0)) + float(extra[k])
		if improvement == "mine":
			var bonus: Dictionary = data.deposits.get(deposit, {}).get("mine_bonus", {})
			for k in bonus:
				out[k] = float(out.get(k, 0.0)) + float(bonus[k])
	out["passable"] = bool(out.get("passable", true))

	var move_mult: float = data.season_value(season_id, "movement_cost", 1.0)
	out["move_cost"] = float(out.get("move_cost", 1.0)) * move_mult
	if road_owner >= 0:
		out["move_cost"] = float(out["move_cost"]) * float(data.supply.get("road", {}).get("move_cost_multiplier", 1.0))
	# The doc's "farm output" row scales all food: raw land and farms alike.
	var food_mult: float = data.season_value(season_id, "farm_output", 1.0)
	out["food"] = float(out["food"]) * food_mult

	if is_ravaged():
		var ravaged_mult: float = float(data.setup.get("ravaged_yield_multiplier", 0.5))
		for k in YIELD_KEYS:
			out[k] = float(out[k]) * ravaged_mult
	return out
