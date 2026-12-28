# Dark Fantasy Hex 4X

Turn-based dark fantasy 4X for PC first (Linux), with an Android port later, built in Godot 4.3 (GDScript). Every round
(shown to the player as a "turn"; code and JSON keep the name "round") is one month on a hex map (3 months a season, 12 a year; `seasons.json` `winter_shift` gives a
small seeded chance of an early or late winter, see `GameState.season_at`); depth comes from food, logistics, stamina and morale.

The design lives in `docs/design.md` (a snapshot of the living Claude Docs design doc;
the live doc is the source of truth). Read the relevant section before building a system.

## Layout

```
data/        Tunable numbers (JSON): terrain, seasons, races, economy, condition, units,
             improvements, map types, view. Balance changes go here, never in code.
src/sim/     Game rules. Pure RefCounted scripts: no Nodes, no UI, no input.
src/view/    Drawing and camera (Node2D / Camera2D). 2.5D isometric; settings in data/view.json.
src/ui/      HUD, menus (menus.gd) and the skull turn button (turn_button.gd), built in code.
src/main.gd  Wires sim -> view/ui. Only place that knows about all three.
scenes/      main.tscn (just Main + script).
tests/       Headless tests for src/sim (and pure view math).
docs/        Design doc snapshot.
assets/      Baked art (assets/tiles: KayKit sprite sheet + index). Generated, don't edit by hand.
tools/       Offline tools: bake_tiles.gd and its settings; kaykit_source/ holds the KayKit models
             (has .gdignore, so the game never imports or ships them); make_shores.py writes
             the shore tiles into shore_source/ (also .gdignore).
```

## Conventions

- **Simulation is separate from display.** `src/sim` must run headless (tests, AI-vs-AI,
  balance sims). It may use engine value types (Vector2i, FastNoiseLite, RNG) but never
  Nodes. The view listens to sim signals (e.g. `GameState.season_changed`).
- **Data-driven.** Races, units, tiers, districts, techs, seasonal multipliers and
  balance numbers belong in `data/*.json`. Every JSON file has a `_notes` key
  explaining its fields. `GameData` loads and validates them; add validation for new files.
- **No `class_name`.** Scripts reference each other with
  `const Foo = preload("res://...")`, which works in headless `--script` runs
  without an editor class cache. Use the preloaded const as a type hint.
- **Determinism.** Map generation and any randomness take an explicit seed. Sorts break
  ties by coordinate. Same seed => same game.
- **Hex coords** are axial `Vector2i(q, r)`, pointy-top. Rectangular maps are stored as
  odd-r offset rows. All hex math is in `src/sim/hex.gd`; pixel conversion is in
  `src/view/hex_layout.gd`.
- **Isometric view.** The grid is squashed vertically (`iso_y_scale`) and each tile is a
  block raised by its terrain `elevation`. `src/view/iso_map_geometry.gd` owns the shapes,
  back-to-front draw order and picking (front-most visible tile wins). Use its `centers`
  to place anything drawn on a tile, not `HexLayout.to_pixel`, which ignores elevation.
- **Typed GDScript.** Type variables and returns. Don't use `:=` on values from
  untyped variables (inference fails at parse time); write the type explicitly.
- **PC first, touch kept working.** Landscape, `canvas_items` stretch from 1280x720.
  Mouse and keyboard (`camera_controller.gd`, `main._unhandled_input`): left click selects,
  right click moves the selected unit, left or middle drag and WASD/arrows pan, wheel and
  +/- zoom, Enter or Space ends the turn (Shift+Enter skips the idle-unit reminder), M mutes the music, Tab selects the next unit waiting for orders, Esc deselects (or opens the menu when nothing is selected), 1-9
  press the numbered actions (on the open city tab when the city screen is up), Q/E switch city tabs. HUD buttons take no keyboard focus so keys reach the game.
  Touch still works for the Android port (tap selects, tap a blue tile moves, drag pans,
  pinch zooms); mouse events the engine makes up from touches are ignored.
- **UI style** (`src/ui/ui_style.gd`). Type scale SMALL 14 / BODY 16 / HEAD 20 / TITLE 28, Fira Sans
  with tabular figures; Grenze Gotisch only for titles. Every resource, cost and stat is icon +
  number in that resource's one colour (`UiStyle.COLORS`). Write UI text with icon tokens:
  `{gold 12}` becomes icon + number (`UiStyle.rich` for RichTextLabels, `UiStyle.plain` for Labels),
  `{turns}` alone is just the icon. Game terms link to `data/glossary.json` with
  `[url=term:supply]supply[/url]` (`UiStyle.term`); add a glossary entry for any new term.
- **Tooltips** (`src/ui/tooltips.gd`): `attach(control, text_or_callable)`. Links inside a tooltip
  open a second tooltip (nested), so explain a term once in the glossary instead of repeating it.
  Top-bar tooltips break next turn's change down by source (`src/sim/forecast.gd`, pure sim, tested).
- **HUD layout** (UI upgrade Dec 23, Arlo: "a mix of age of empires 2, StarCraft 2 and civ 5. The bottom
  left should be a section saved for units info"): Civ 5 style top strip (treasury left, date and controls
  right), tile panel top left under it, **unit panel** bottom left, **command card** bottom right beside the
  flask and skull. All panels share `src/ui/ui_frame.gd` (iron panel, bronze rim, gold corner brackets).
- **Unit panel** (`src/ui/unit_card.gd`) for units, armies, foreign units and the battle preview:
  `main._unit_card` builds a card dictionary: a framed `portrait` (the unit's own figure from the tile atlas,
  `main._unit_portrait`; the general's level as chevrons along its foot), health, work, moves, `morale`
  (bar with a notch at 100) and `rank` (12 pips, the army's average) beside it; chips, troops and notes below.
- **Command card** (`src/ui/command_card.gd`): the card's actions as a fixed 4 x 3 grid of square buttons
  (`main._dress` picks icons and short labels). Actions with a `group` (economy / districts / military;
  none = orders) are sorted into tabs, the builders' build menus: `improvements.json` `menu` puts each
  improvement in one, and its `about` line plus `main._improvement_tip` (yields, upkeep, terrain, what three
  merge into) are the hover text. The 1-9 keys press the open menu's buttons (`Hud.card_action_id`),
  Q / E switch menus when the city screen is shut, and the open menu is remembered per unit type (`menu_key`).
- **HUD tweaks** (Dec 24, Arlo: "still super clunky"): the command card is stacked on the unit panel in one
  bottom-left column (`Hud._unit_column`), shows only the rows it needs, and how-to lines (`main.HINT_STARTS`)
  go behind the panel's (i) icon (`card.hints`). The **turn order bar** (`src/ui/turn_order_bar.gd`) under
  the top strip lists `GameState.turn_order()`: you, each rival, city states, mercenaries, savages last.
  `GameState.end_round_plan()` runs the sides one at a time in that order (`main._run_turn` lights each,
  refreshes the map after each and holds `view.json` `turn_order.side_pause`); a battle with your pieces in
  it stops the turn there (`main._battle_event`: camera glides to it, battle screen until Continue). The new
  turn starts in stages (`main._after_round(staged)`, `view.json` `turn_start`): banner and top bar, then
  buildings rise, then the news line.
- **Map refresh is incremental** (Dec 24, the lag between actions): `Tile` setters record changed coords in
  `Tile.look_changed` (and bump `owner_version` / `merge_version`); `MapView.refresh` re-checks only the
  bands holding those, changed cities and camps, and rising or merging tiles, and rebuilds border lines and
  the merged list only when owners or merges changed. Bands are 2 rows (`BAND_ROWS`). A new field that
  changes a tile's look needs a setter like the others, or the map won't redraw it.
  `tools/turn_timing.gd` times the end-of-turn steps, the refresh and selection.
- **Checking layout:** `tools/ui_smoke.gd` opens the game, steps through city, units, army, tooltips,
  battle and message, and saves screenshots (command under Commands). Look at them after UI changes.
- **Android later:** the HUD is sized for 1280x720 and stays usable at wide phone shapes, but 14px
  text is small on a phone. The port should add a UI scale setting (theme default font size and
  `content_scale_factor`) rather than changing the sizes here.

## Commands

```sh
godot --headless --import                              # first run / after adding files
godot --headless --script res://tests/run_tests.gd     # run tests (exit 1 on failure)
godot --path .                                         # run the game
xvfb-run -a godot --rendering-driver opengl3 --resolution 1280x720 \
  -s res://tools/ui_smoke.gd -- /tmp/shots                # UI screenshots for a layout check
```

New test files go in `TEST_FILES` in `tests/run_tests.gd`; test methods start with `test_`.
CI (`.github/workflows/tests.yml`) runs the same tests on every push.

## Build order (design doc section 15)

1. [x] Hex map, tile data and season flipping
2. [x] One city: resources, food balance, storage cap
3. [x] Pace, rations, stamina and morale for cities
4. [x] City expansion: Settlers found cities; Engineers build adjoining districts, farms, mines over rounds
5. [x] Combat units and armies led by generals, city reserves, reinforcements, combat engineers, military camps and movement
   (plan in design doc section 15, "Step 5 plan": five PRs, units + reserve -> generals + armies -> reinforcements -> combat engineers + camps -> army orders/display; no fighting until step 7)
6. [x] Supply network: radius, camps, roads overlay, connectivity check, starvation
   (src/sim/supply.gd + data/supply.json, tests/test_supply.gd; built Dec 13 with placeholder numbers. Not yet: pillaging roads and raiding camps (step 7), carts on roads, starving stops stamina recovery, tech-raised radii)
7. [x] Auto-resolved combat with the battle preview
   (src/sim/battle.gd + data/battle.json, tests/test_battle.gd; built Dec 13 with placeholder numbers. Not yet: ransom/execute/interrogate, real enemies (steps 9 and 12))
8. [x] Lieutenants and splitting armies, general bonuses, the general pool and battle XP
   ("general" = commander and "lieutenant" = officer in the design doc; every army has a general whose level caps it at up to 6 units.
   Built Dec 15 with placeholder numbers, tests/test_commanders.gd. Not yet: ransom/execute/interrogate of captured
   generals, skills that hide morale or stamina from previews, units rising a tier (waits for military tech, step 13))
9. [x] Savages and lair spawning
   (src/sim/savages.gd + data/savages.json, tests/test_savages.gd; built Dec 16 with placeholder numbers. Not yet:
   savage AI beyond attack/march/ravage/wander, real werewolf/ogre/goblin models)
10. [x] Mercenaries and the bounty purse
   (src/sim/mercenaries.gd + data/mercenaries.json, src/sim/bounties.gd + data/bounties.json, tests/test_mercenaries.gd
   and tests/test_bounties.gd; built Dec 17 with placeholder numbers. Not yet: anonymous funders (espionage tech),
   payouts per district destroyed, AI factions posting bounties (steps 11-12), own mercenary figures)
11. [x] City states (mini-AI)
   (src/sim/city_states.gd + data/city_states.json, tests/test_city_states.gd; built Dec 17 with placeholder numbers.
   Not yet: city states trading with each other, wars between city states, spending their savings, own town models)
12. [x] Rival player AI
   (src/sim/rivals.gd + data/rivals.json, tests/test_rivals.gd; built Dec 17 with placeholder numbers, rival AI only.
   Not yet: diplomacy and peace deals, rivals building camps and roads, hiring mercenaries or posting bounties beyond
   a fallen city, tech, race rules (Elves/Orcs/Dwarves play the Human rules until step 15), own race models)
13. [~] Tech tree depth and victory conditions
   (tech tree built Dec 19: src/sim/tech.gd + data/techs.json, tests/test_tech.gd; navy and merchant routes in
   tests/test_navy.gd. Placeholder numbers. Victory conditions not yet)
14. [ ] Art, audio and polish (first pass Dec 12: KayKit tiles, buildings, dark lighting, fog; then unit figures, skeleton lairs, resource props)
15. [ ] Additional races, then Grey Aliens

Map notes: `src/sim/map_generator.gd` runs ocean -> coast buffer -> land terrain -> rivers ->
lairs. Invariants (tested): land never touches ocean (coast in between), lakes are inland,
every lake and river drains to the sea. Terrain `water` tag: "salt", "fresh" or none.
Map types (continents, islands, great lakes, river lands, highlands) are presets in
`data/map_types.json`; `setup.json` `map_type` picks one. A new type is usually just JSON;
one needing a different algorithm can add a `script` key and branch in the generator.
Continents (Dec 14, `script` "continents", `MapGenerator._continents`): 3-5 land masses as noisy
ellipses kept apart by straits in one ocean, small islands, salt water shut in by land turned to
lakes plus inland lakes, height rising inland (mountains in the interiors), and sand-dune
`desert` on west coasts (nearer the sea to the west than the east, inside `desert_band`).
Starting cities avoid sites with more than `economy.json` `city_site_max_desert` desert tiles
around them. The map is 191 x 131 (1.5 times the area of 156 x 107).

Step 2 notes: until farms/mines exist (step 4) every tile a city claims yields its raw
terrain stats. Food and manpower live in the city; wood, stone and gold in the faction
treasury. Economy math is in `src/sim/economy.gd` (`project` = report, `apply` = commit).

Step 3 notes: stamina/morale/pace/rations numbers live in `data/condition.json`. Pace and
morale scale all city output; stamina scales manpower only. Changes from a round take
effect next round. Rebellion rolls use `GameState.rng` (seeded from the map) so games
replay exactly; rebels are tracked in `City.rebels` for step 9 (savages).

Step 4 notes: Settlers and Engineers (`data/units.json`, `src/sim/unit.gd`) are the first units.
A city trains one unit at a time (`GameState.start_training`; cost and people leave when training
starts; the unit appears at the city or `free_tile_near` it). Settlers found
cities on unclaimed site terrain at least `city_min_distance` from any city. Movement lives in
`GameState.reachable` / `move_unit`: season-adjusted tile cost, a unit with any points left may
take one more step, one unit per tile. Improvements are data (`data/improvements.json`) and are
built by Engineers standing on the tile (`can_build` / `start_building`): paid when work starts,
finished when enough production is in (see below), Engineers can't move meanwhile,
`stop_building` loses the work.
The tile must adjoin the city centre or its developed tiles (`improvement_city` picks which of the
faction's cities it joins); finishing claims it. No improvement may sit on water (tested).
Yields join the tile's stats before seasonal multipliers; upkeep and stamina/morale effects are
per city in `Economy.improvement_effects`. Training and building advance in
`_resolve_end_of_round`, and what finished is in `GameState.last_round_events` for the HUD.
Military camps wait for combat engineers (step 5). Settlers don't eat yet.

Borders and city screen (Dec 11, on top of step 4): a city claims free tiles out to
`city_claim_radius` (2); which of them yield is now set by citizens (below). The border then grows one tile (Dec 14) for every `borders.population_per_hex`
people grown while morale >= `borders.high_morale` (`GameState._advance_border`, after the economy
resolves), or when bought (`can_buy_border` / `buy_border`, gold price rises per tile added,
`City.border_tiles_added`). The tile is `next_border_tile`: free land next to the border, nearest
the centre, then best `tile_score`. Growth never takes owned tiles or goes past
`borders.max_radius`; `City.border_radius` is the farthest claimed tile; each tile is a `"border"`
round event. The
city screen (`Hud.show_city_screen`) is a tabbed panel on the right: main.gd builds each tab as
blocks (heading, text, numbered actions, choice rows) in `_city_pages`. Choice rows send
`"pace:<id>"` / `"rations:<id>"` through `action_pressed`; Q/E switch tabs, 1-9 press the open tab's
numbered buttons, Esc or Close shuts it.

Citizens, production and districts (Dec 12, on top of borders):
- Citizens: a city has `floor(population)` citizens (`Economy.citizen_slots`); each works one claimed
  tile in `City.worked`, the centre is free. Districts need no worker and yield to the city
  directly. `GameState.sync_citizens` keeps the list valid (drops lost tiles, sends the worst home
  when the city shrinks, puts free citizens on the best free tiles); it runs at founding, on border
  growth, when an improvement finishes and at the end of every round. "Best" is
  `tile_score` = season-neutral yields x the city focus weights (`economy.json` `citizens.focus`;
  ties go to the lower coordinate). `work_tile` / `stop_working` / `set_city_focus` /
  `reassign_citizens` are the player's controls (Citizens tab; a map click on the city's land
  toggles a tile while that tab is open). Citizens view (Dec 18, Arlo): while that tab is open
  `MapView.set_citizen_view` draws each workable tile's yield as icons (one per whole unit, at
  least one, `MapView.citizen_icons`) and a dark circle bottom-left with a golden figure when the
  tile is worked (`view.json` `citizen_view`). HUD emits `city_tab_changed`.
- Production on the top bar (Dec 18): `GameState.production_breakdown(city)` feeds
  `HUD.show_production` (total per turn, per-city tooltip).
- Market (Dec 18, Arlo: more sold = cheaper, more bought = dearer): `src/sim/market.gd`, tunables
  in `data/market.json`. Every city's Economics tab can sell or buy one lot of food, wood or stone
  for gold. Prices are shared by everyone (`GameState.market_prices`, a multiplier on the base),
  fall by `sell_drop` per lot sold and rise by `buy_rise` per lot bought, clamped to
  `min_mult..max_mult`, and drift back by `recover` each round (`Market.end_round`). Buying costs
  more than selling pays (`spread`); a city with a market district gets `market_spread` instead.
  Food comes from and goes to the city's stores, wood and stone the treasury.
- Production: `Economy.production_rate` = (base + per_population x population + district
  `production`) x pace x morale, at least `min` (`economy.json` `production`). Units need
  `train_work` (`units.json`) and improvements `build_work` (`improvements.json`); each round
  the city's rate is added to its training and to every engineer job for that city (no split
  between jobs). Rates are taken before the round's economy resolves. Clearing is the
  engineers' own labour: a fixed `rounds`, not city production.
- Clearing: `improvements.json` `clearing` maps a terrain to what it becomes, its cost, rounds and
  one-time gain (forest -> plains, +wood). `can_clear` / `start_clearing`; the job id is `"clear"`
  with `job_city_id` -1; finishing changes the terrain, adds a `"cleared"` event and emits
  `GameState.terrain_changed`. New buildables: lumber camp (kind `lumber`, forest only), market and
  manufacturing districts (kind `district`; yields / `production`).
- Map: 156 x 107 since Dec 13 (about 3x the area of 90 x 62); river sources scale with tile count
  (`map_types.json` `river_reference_tiles`). Borders use the race `border_color`.
- View speed: `MapView` caches the terrain in bands of `BAND_ROWS` rows, each one `ArrayMesh`
  (tops, walls, outlines, border edges) plus glyphs; `refresh()` rebuilds only bands whose tiles
  changed (and their neighbours, for border edges). Units, cities, highlights, hover, selection
  and citizen marks are on a separate overlay node. `IsoMapGeometry.pick` uses a grid of buckets.
  Call `map_view.refresh()` after changing game state, not `queue_redraw()`.

Tile art (Dec 12): the map's look comes from the KayKit Medieval Hexagon Pack (free 1.0, CC0,
Kay Lousberg; credited in README). The 3D models are not used at runtime. `tools/bake_tiles.gd`
renders each tile, river piece and building with an orthographic camera tilted to match
`iso_y_scale` and `hex_size`, under the dark lighting in `tools/kaykit_bake.json` (moonlight,
violet ambient, colour grading, grass repainted to moss, winter copies with snow and ice), and
packs them into `assets/tiles/kaykit_atlas.png` + `.json` (sprite rects, tile-centre origins,
which hex sides each river piece's water reaches). Re-bake after changing the bake settings or
`hex_size` / `iso_y_scale` (needs a display; on a server use Xvfb):
`xvfb-run -a godot --path . --rendering-driver opengl3 --script res://tools/bake_tiles.gd`, then
`godot --headless --import`. The atlas imports with mipmaps (`.import` file) for zoomed-out views.
The same run bakes the shore tiles and the top-bar resource icons into `assets/ui/icons`
(`-- --icons` bakes only those). Shore tiles: one for each of the 63 patterns of land and water
sides, made in Blender by `tools/make_shores.py` (settings in `kaykit_bake.json` `shores`: beach
bands, colours, heights). Sand rises from the water to meet the land, and the beach band is
narrower than a tile so neighbouring shore tiles join without seams. Coast and lake tiles use
them (`view.json` `tile_art.shore_terrains`). After changing the shore settings run
`python tools/make_shores.py` with the `bpy` package (`pip install bpy`; Blender's own Python
also works: `blender -b -P tools/make_shores.py`), then re-bake and re-import.
Desert dune and swamp tiles (Dec 14) come the same way from `tools/make_terrain_tiles.py`
(`kaykit_bake.json` `terrain_tiles`) into `tools/terrain_source`, named `hex_*` so the bake squashes
them like the KayKit tiles; their rim sits at the grass height so they join flat land. Deserts
bake no winter sprite (no snow on the dunes); swamp pools freeze. Desert (Dec 18, Arlo: more
uniform): small ripples plus a broad swell (`dunes.*.swell`), both with wind at 0/60/120 degrees
and whole-number frequencies so they run on across tile edges. Swamps (Dec 18): purple fog
(`_add_swamp_fog`, thinner in winter) and gas bubbles on the pools (`_add_swamp_bubbles`, UVs
13-15, none in winter) are drawn by `terrain.gdshader`, not baked, so the atlas doesn't grow;
pool spots and look are in `view.json` `swamp_fx`. City models (Dec 14) are four
tiers composed from Medieval Hexagon buildings (`buildings.city_1..city_4` in `kaykit_bake.json`,
a `parts` list with `{color}`; the extra models were copied from the `kaykit-hex-extra` branch
into `tools/kaykit_source`), picked by population (`view.json` `city_tiers`).
- `src/view/tile_art.gd` (pure, tested in `tests/test_tile_art.gd`) picks sprites: terrain variant
  by coordinate hash, improvement ground swaps (fields and districts on plain ground, lumber camp
  on felled trees), river piece by neighbouring rivers and water, building colour nearest the
  owner's banner hue. Rules live in `view.json` `tile_art`.
- `MapView` draws each tile, in back-to-front order inside its band mesh, as: walls (plain colour
  from the atlas's white block), the ground sprite, a faint grid, then the city or improvement
  sprite. One draw per band with the atlas texture. Tints (world, season, terrain, building,
  ravaged) are vertex colours from `view.json`.
- Above the bands: `FogLayer` (one rect with `src/view/fog.gdshader`, drifting noise), then
  `BorderLayer` (all territory lines in one mesh, drawn above land and fog so borders always
  read, even behind mountains), then the overlay (units, highlights). `make_vignette_layer` adds
  a screen-edge shadow on CanvasLayer 1; the HUD is on layer 2. Cities are now sprites in the
  band mesh (the band signature includes the city), not overlay drawings.
- Units and lairs (Dec 12): figures from the free KayKit Adventurers and Skeletons packs (CC0), kept
  as rigged .glb in `tools/kaykit_source/characters` (trimmed to a few animations with
  `tools/glb_trim.py`; weapons for the skeletons are separate .gltf files). The bake's `characters`
  section poses each figure on one frame of an animation, shows only the listed accessories, puts
  `hold` weapons in a hand slot, adds props, and gives units their own brighter grade and a dark
  outline. `TileArt.unit_sprite` / `lair_sprite` pick sprites from `view.json` `tile_art.units` /
  `lairs`; engineers at work use `unit_engineer_working`. Units are drawn on the overlay standing in
  a ring of the owner's colour (`view.json` `unit_ring`); lairs are in the band mesh on a dark pit.
  Unused figures already baked for step 5: `unit_knight`, `unit_rogue`, `unit_mage`. Without a
  sprite the old placeholder drawings still work.
- Improvements carry resource props baked with the building (`kaykit_bake.json` building `props`):
  stone at mines, lumber at lumber camps, sacks on farms, crates and barrels at districts. The free
  KayKit Resource Bits pack is only on itch.io and not in the repo yet; these props are from the
  Medieval Hexagon Pack. There are no special resource tiles in the rules yet.
- Preview a few sprites without a full bake: add `-- --preview=unit_settler,lair_a,mine_blue` to the
  bake command; PNGs land in the bake folder under `user://`.

Web build: Project → Export → Add Web preset with Thread Support off (no special server headers
needed). `project.godot` switches the web build to the Compatibility renderer.

Army rules for step 5 (Arlo, Dec 12; numbers are placeholders for data files): one army per tile, up to 6 units
capped by the general's level (2 at level 1, +1 per level), army moves at its slowest unit's speed; unit cost is
food + gold + manpower; tier 1 = 100 health / 10 damage, +50% per tier; siege strong vs walls and camps, weak vs
units. Trained units wait in the city reserve (defence), reinforce a general's army, or garrison a supply camp.
Army art for now: the baked KayKit Adventurers figures (`unit_knight`, `unit_rogue`, `unit_mage`).

Step 5, piece 1 (combat units and the city reserve, Dec 12):
- `units.json` units now have a `class`: `civilian` (settlers, engineers: pieces on the map) or `combat`
  (infantry, cavalry, ranged, siege). Its `combat` block holds base health/damage, `tier_growth` (+50% a
  tier), `max_tier` 5 and `unlocked_tier` 1 (tiers 2-5 wait for military tech, step 13), and
  `cost_growth_per_tier` (higher tiers cost and take more). `counters`, `vs_structures`, `vs_units` are
  stored for step 7. `train_cost` can include `manpower`, paid from the city's store like food.
- A combat unit is a `Troop` (`src/sim/troop.gd`: type, tier, health), not a `Unit`: `Unit` stays a piece
  on the map. Finished combat units go into `City.reserve` (no map piece; "trained" event with `troop_id`).
  `GameState.make_troop`, `troop_max_health`, `troop_damage`, `train_cost(type, tier)`,
  `can_train/start_training(city, type, tier)`; `City.training_tier`.
- UI: a Military tab (reserve list, train buttons with stats in the tooltip); the map shows a small figure
  of the first reserve unit left of the keep with the count (`view.json` `reserve_marker`). Figures:
  `unit_infantry` (knight with sword and shield), `unit_cavalry` (barbarian, two-handed axe; no horses in
  the free packs), `unit_ranged` (hooded rogue, crossbow), `unit_siege` (mage with a barrel) in
  `kaykit_bake.json` and `view.json` `tile_art.units`.

Step 5, piece 2 (generals and armies, Dec 13):
- `data/generals.json`: `start_generals` 1 (in the capital), `pool_size` 3 more to hire for `hire_cost`
  (60 gold), `xp_per_round`, `level_xp` (total XP per level; its length is the max level, 5) and
  `army_size` (2 at level 1, +1 a level, max 6). Names come from `races.json` `general_names` in order
  (`GameState.setup_generals`, called by `GameSetup.start`); the rest wait in `Faction.general_pool`.
- `src/sim/general.gd` (`General`): level, xp, `city_id` (waiting) or `army_id` (leading). All in
  `GameState.generals`. Every general gains XP at end of round (`_advance_generals`, "general_level" event).
- An army is a `Unit` with `type_id` "army" (reserved: not in units.json), `general_id` and `troops`
  (Troop list). `unit_max_moves` = slowest troop (`army_moves`). One unit per tile still holds.
  `form_army(city, general_id, troop_ids)` spawns it on the city tile or next to it;
  `add_to_army`, `return_to_reserve` (keeps at least one) and `disband_army` work only when the army
  is on or next to its own city (`army_city`). `unit_label(u)` names pieces ("X's army").
- UI: Military tab Generals section (hire, "Lead out an army" with the first units of the reserve up to
  the cap); selecting an army shows its general and units with send-back/add/disband buttons. Figure
  `unit_general` (knight with cape and a yellow banner) with a unit-count tag on the map.

Step 5, piece 3 (reinforcements, Dec 13):
- `GameState.find_path(from, to, allow)` (A* on season move costs; tiles with pieces blocked except the
  goal) and `path_rounds(path, moves)`. Piece 5 reuses them for path previews.
- A detachment is a `Unit` with `type_id` "detachment" (reserved), `troops`, `target_id` (army) and
  `home_city_id`. `send_reinforcements(city, army, troop_ids)`: next to the city they join at once,
  otherwise a detachment spawns like an army. It takes no orders (`reachable` is empty) and marches in
  `_advance_detachments` at end of round, stopping next to its goal: it joins as many as the army has
  room for ("reinforced" event); the rest wait beside it. With the army gone, or after
  `recall_detachment`, it goes home and its units rejoin the reserve ("detachment_home").
  `default_reinforcements` fills the army's free places less `army_incoming`.
- UI: Military tab Reinforcements section (one button per army, ETA, units on the way); selecting a
  detachment shows its route in gold and a "Send them home" button. On the map a detachment is a smaller
  figure of its first unit (`view.json` `detachment_marker`) with a count tag.

Step 5, piece 4 (combat engineers and camps, Dec 13):
- `units.json` class `support`: trained on the Military tab (`GameData.is_military_unit`) but placed on the
  map like civilians. `combat_engineer` has `builds_camps` (engineers keep `builds` for improvements).
- `data/camps.json`: cost (treasury), `build_rounds`, `max_health`, `min_distance` between camps,
  `garrison_cap`, `repair_per_round` and `repair_cost` (per round).
- `src/sim/camp.gd` (`Camp`: name, owner, coord, health, garrison of Troops) in `GameState.camps`, not a tile
  improvement. Engineer jobs "camp" (fixed rounds, `start_camp`/`_finish_camp`, named "<nearest city> camp")
  and "repair" (`start_repair`/`_advance_repair`, pays each round, stalls without wood). `damage_camp` is
  only used by the debug Ravage button until step 7.
- Garrison: an army on or next to its camp (`camp_near`) can `station_troop` / `take_from_garrison`; a city
  can `send_to_camp` (a detachment with `target_camp_id`; stationed on arrival up to the cap).
- UI: combat engineer buttons (build here, repair), army panel station/take buttons, Military tab
  Reinforcements lists camps, tile info shows camp health and garrison. Map: baked `camp` sprite
  (`view.json` `tile_art.camp`, `camp_marker`) with a garrison tag and a health bar when damaged.
  Figures `unit_combat_engineer(_working)`. Extra CC0 props (tent, weaponrack, crate_long_A, flag_yellow).

Step 5, piece 5 (army orders, Dec 13):
- `GameState.blocks(owner, coord)`: other factions' cities and camps can't be entered or passed (used by
  `reachable`, `find_path`, `detachment_path`). Other pieces already block. Step 7 turns this into attacks.
- March orders: `Unit.marching` / `march_to`. `march_path`, `march_schedule` (round per tile: 0 = start,
  1 = this round), `can_march`, `order_march` (steps at once), `cancel_march`, `march_rounds_left`.
  `_begin_round` calls `_step_march` after moves reset; events `march_done` and `march_blocked` (stops).
  Moving by hand cancels the order.
- UI: right-click a tile out of reach to march there; hovering shows the route (`map_view.set_route`, gold
  line, ring and round count at each round's end). Army panel shows moves, a "Stop marching" button and
  hints. Tab skips marching units; Shift+Tab cycles armies.

Presentation (Dec 13, after step 5):
- Wording: the player sees "turn" (End turn, "3 turns left", Turn n in the top bar). Code, JSON keys
  and events keep "round"; only change player-facing strings.
- Unit roles: `TileArt.unit_role` (combat, support, settler, civilian) picks the colour and icon in
  `view.json` `unit_roles` (kept clear of border blue). `MapView` fills the disc under each figure with
  it and draws a name plate (`_draw_unit_badge`, `unit_badge_text`: "General n/cap" for armies,
  "Reinforcing n" for detachments) counter-scaled by zoom (`unit_badge`).
- Season change: `src/view/season_fx.gd` (CanvasLayer 2, the HUD is layer 3) blurs the screen
  (`season_blur.gdshader`, use `textureLod` there: plain `texture` with jittered taps goes black),
  shows "Season, Year n" in the middle in Grenze Gotisch (`assets/fonts`, OFL) with a glow made of
  wide faint outlines on copies of the label, and at full blur calls back so
  `MapView.start_season_sweep(wait, time)` sets up the card flip (`hold_season_change` first). The
  card flip (`FlipLayer`, made lighter Dec 18): `hold_season_change` queues the bands on screen and
  `_process` builds them in the new season one a frame (`_prepare_flip_band`) while the turn and blur
  play; the flip starts once they are ready (`_try_begin_card_flip`). Each card's old look is sliced
  from the band mesh on screen (`TerrainBand.ranges` = each tile's vertex range, filled by
  `_build_band_mesh(..., ranges)`), its new look from the prepared band, and the prepared bands then
  become the map (`_card_flip_step`), so nothing is built twice. Above `flip_max_cards` tiles,
  neighbouring tiles turn together as k-by-k cards; the clock moves at most `flip_max_step` a frame.
  Cards turn around their vertical axis (x scale about the centre, lifted mid-turn) in a sweep while
  the blur clears. With no flip layer it falls back to the band sweep (`band_season(i)`). Each season has a light
  effect (`view.json` `season_fx`: petals, sun rays via `sun_rays.gdshader`, leaves, snow) as
  CPUParticles2D with procedural textures. Both can be switched off in Settings.
- End of turn (Dec 14): `SeasonFx.show_turn("Turn n")` dims the screen a little and shows the turn
  high up (`view.json` `turn_transition`); skipped on a season change, which has its own.
- City ripple (Dec 14): `MapView.refresh` notes each city's model tier (`city_tier`); a new city or
  a bigger tier queues `ripple(c)`, and `RippleLayer` lifts single-tile copies within
  `city_ripple.radius` in a wave running outward (after any season change has finished).
- River mouths (Dec 14): `MapView.river_mouth` / `draw_elevation` (view only): a river tile next to a
  shore terrain is drawn as a shore tile at that water's height, and the river tile behind it is
  lowered `river_mouth.upstream_drop` of the way, so rivers step down into an estuary.
  Dec 15: the mouth is an estuary shore tile (`tools/make_shores.py`, `TileArt.estuary_sprite`)
  with the river's channel cut through the beach; the tile behind sits at `bank_height`.
- River waterfalls (Dec 15, Arlo): `MapView._plan_rivers` (view only) runs rivers at
  `river_falls.flat_level` (level with the grassland), lifts them among hills or mountains, and
  puts the tile behind a river mouth `mouth_drop` above the estuary banks; walking upstream from
  the mouths a river never drops, so it steps down out of the highland and into every mouth.
  Drops toward the viewer get a waterfall quad on the upper tile's wall; drops away from it
  (hidden behind the tile) get white water running to that edge, and sideways drops pour onto
  the lower tile (`_rapids`); a river's first tile gets a fall down a hill or mountain behind it,
  and foam marks where they land. Mist (Dec 15, Arlo: hide the sharp edges): a soft drifting
  cloud (`_add_mist`, UVs 9-11, `river_falls.mist_*`) over the foot of each fall and over the
  edge where a river drops out of sight; none in winter. `src/view/terrain.gdshader` (the bands' material) animates
  the water: fall quads carry UVs from 2 up, foam from 5 to 7, mist 9-11, swamp bubbles 13-15; the atlas is drawn as before.
- Inland lakes (Dec 15, Arlo: lakes sat low, then the river "magically raises"): `MapView._plan_lakes`
  (view only) draws each lake body at one level, `lakes.below_land` under its lowest land
  neighbour, so lakes in grassland sit just under the grass and hill or mountain lakes sit high.
  Lake shores use their own low beach tiles (`make_shores.py --lake`, `lake_NN` sprites,
  `TileArt.coast_sprite(..., true)`), so the shore doesn't drop a layer. A lake's outlet river is
  capped at the lake's bank height all the way to the sea, so water only runs downhill from lakes.
- Music: `src/audio/music.gd` loops `data/audio.json` `music.track` with a fade-in; Settings has a
  volume slider and mute (M). The track is original, made by `tools/make_music.py` (rerun to remake).
  Settings are saved in `user://settings.cfg` by `main.gd`.
- Path finding: `GameState.find_path` uses a binary heap (`_path_heap_*`); ties break by the order
  tiles were reached, as the old scan did. Lakes next to the sea become coast until none are left
  (`map_generator.gd`).
- Lakes and inlets (Dec 16, Arlo: "Lakes should have a minimum width of 2", then thin necks "should be
  river tiles ... closer to real world topography"): every map type places lakes inland with lake
  noise (`_inland_lake_spots`). `_shape_inlets` turns sea arms that aren't within one step of a
  tile ringed by sea into low land and starts a river at each arm's far end; `_shape_lakes` keeps
  only round basins (tiles within one step of a tile ringed by lake) and compact ponds (`_is_pond`),
  and turns thin arms and necks into low land that the lake's river runs down.
- No single-tile lakes (Dec 15, Arlo): `map_generator._drop_single_lakes` turns a lake with no
  lake beside it into its neighbours' most common land, at their average height (tested).

Step 7 (auto-resolved combat, Dec 13):
- `src/sim/battle.gd` is pure static: `engagement(state, army, target)` gathers both sides (an enemy army
  or detachment on the tile, a city's reserve at the city's morale behind `fortification.city`, a camp's
  garrison at `garrison_morale` behind walls worth `camp_bonus` x wall health). Civilians and support
  pieces on their own give up without a fight (kind "piece").
- `simulate(state, eng, rng)`: `exchanges` rounds of simultaneous hits on health copies. A hit is the
  design doc formula: damage x type (x`counter_multiplier` vs what it counters, `vs_units` otherwise,
  `vs_structures` vs walls) x morale/100 x stamina x general (step 8 chain bonuses) x season (attacker
  winter x0.8) / defender fort x luck +-`rng_spread`. Each fighter strikes the type it counters, else the
  weakest. Attacking siege batters camp walls while they stand. A side breaks when its health share falls
  under `break_share`. `preview` runs `preview_samples` trials on its own seeded dice (never the game's)
  for the win chance, 10th-90th percentile damage and average losses; `hit_lines` show the math.
- `GameState.attack(army, target)` (from next to it; the army steps there if it must) applies one
  simulate with `state.rng`: dead troops removed, morale +win / -loss -per casualty, moves end. A beaten
  army falls back one tile away (`retreat_tile`) or is lost when boxed in; its general goes home
  (`_break_up_army`). Winning a city: `capture_city` (owner, its tiles, reserve gone, morale -30, waiting
  generals flee). Winning at a camp: garrison gone, `raid_share` of its food taken, `raid_damage` of its
  walls; at 0 health `destroy_camp`. Results in `battle_log` (last 20). `pillage_road` removes an enemy
  road under the army. `attack_targets` drives the red rings.
- Debug raiders until steps 9 and 12: `debug_spawn_enemy_army/camp/town` make a "Raiders (debug)"
  faction with `Faction.forages` (skipped by supply). Raiders never take turns.
- UI (`main.gd`): red tiles = attackable; right-click one for the preview (win chance, damage ranges,
  expected losses, hit math) with Attack / Call it off; the result goes to the message line and the army
  panel ("This turn: ..."); Pillage the road button; tile info names enemy owners and city defenders;
  debug buttons "Enemy army/camp/town (debug)" in the tile panel.

Step 8 (generals' bonuses and lieutenants, Dec 15; numbers in data/generals.json):
- `General` has `bonus_id` (picked from the name by `pick_bonus`, no dice), `lieutenant_id`, `superior_id`
  and `earned_lieutenant`. A general and their lieutenants form a chain (`general_chain`, each has at most
  one lieutenant); the whole chain shares `city_id` / `army_id` (`_place_chain`). `generals_in(city)` lists
  chain heads only.
- `gain_general_xp` levels up and, the first time a general reaches `lieutenant_level`, adds a new level 1
  lieutenant named by `next_general_name` (Faction.general_names_used counts names handed out). XP per
  round and from battles (`battle_xp` fight / win) is x the season's `xp_gain` (`xp_multiplier`).
- Battle: `general_mult(army, troop_type, role, target_kind)` = `commander_multiplier` x (1 + the chain's
  bonuses that apply: unit type, assault vs city/camp as attacker, defence as defender). Morale bonuses
  scale `_battle_morale`. `_battle_xp` gives XP to both chains and surviving units.
- `split_army` (the head's lieutenant leads troops to `split_tile`, capped by their own level), `join_army`
  (troops must fit the cap; the joining general fills `open_lieutenant_place` or goes home),
  `appoint_lieutenant` (a general waiting in the army's city fills the open place).
- The hiring pool grows by seasons.json `commander_pool_growth` per round (spring) up to `pool_max`.
- Units: `Troop.xp`, units.json `combat.veterancy`; `gain_troop_xp` raises the tier only up to
  `unlocked_tier`, so for now the card says "ready once military tech allows it".
- UI: army card names lieutenants; the level tooltip lists the chain and summed bonuses; Split army,
  Join <army>, Appoint <general> actions; news lines for lieutenants and new pool names; debug "+ Level".

Merged districts and water (Dec 16, Arlo; numbers in data/improvements.json `merges` and units.json):
- Three of the same improvement merge when the third is finished (`GameState._try_merge` from
  `place_improvement`): districts and farms when the three tiles all touch (`merge_shapes`, shape
  "triangle"), docks in a straight row (shape "line") into a shipyard. Same city, none merged yet,
  level ground (land within 0.25 terrain height, water the same terrain); ties go to the group whose
  sorted coordinates come first. `Tile.merged` names the building, `Tile.merge_key` is the group's
  lowest coordinate; `merge_members(c)` lists the three. A tile merges once.
- Output: `GameData.merge_output` multiplies yields (Tile.stats for worked farms, Economy for
  districts), production, stamina and morale; upkeep stays; a rule's `extra` counts once, on the key
  tile. A shipyard's `naval_train_work` scales boats' `train_work(type, tier, city)`.
- Water improvements (`water: true`: dock, fishery, pearl farm) go only on open water (coast, ocean,
  lake, never rivers; validated); `needs_shore` = must touch land. Worker boats (`naval`, `sails`,
  `builds_water`) build them; engineers build land ones (`GameData.unit_builds`). Boats move with
  `can_enter` (their sails terrains, never into a city), used by `reachable`, `find_path(..., type_id)`
  and `free_tile_near(at, type_id)`; a city trains them only with sailable water within 2 tiles.
- Art: `kaykit_bake.json` `merged_buildings` lists each merged building's parts per shape (up, down,
  line_e, line_ne, line_nw: member offsets from the front-most tile, which the map draws last); the
  bake expands them into `<id>_<shape>` building entries rendered in a bigger `frame` at a lower
  `supersample` (stored per sprite in the atlas index; `_add_sprite` honours it). The map draws the
  big sprite on `TileArt.merge_anchor` and nothing on the other two (falls back to three single
  buildings when the sprite is missing). Docks, fisheries, pearl farms and the worker boat are plain
  entries. Extra models (docks, shipyard, workshop, ship, merchant cart, boat, haybale...) were copied
  from the Medieval Hexagon SOURCE pack on branch kaykit-hex-extra (CC0) into tools/kaykit_source.
- Dec 16 follow-up (Arlo's screenshot): lumber camps merge too, into a sawmill; the great farm is
  shown as "Large farm" (ids unchanged). A merged building reads as one larger tile: its three tiles
  get one ground colour and a gold rim around the outside, with no grid lines between them
  (`MapView._add_merge_ground`, view.json `merged_ground`), and its name on a small plate
  (`_draw_merged_labels`, `merged_label`). The large farm's three fields overlap into one field.
  When a merge happens main.gd calls `MapView.play_merge(coord)`: the old buildings stay
  (`_merge_hold`) while the tiles and buildings turn gold, then the big building replaces them and
  the gold fades off it (`merge_fx`: dissolve, reveal, sparks). The "merged" event names the
  improvement that merged.
- Tests: tests/test_districts_water.gd.

Savages (step 9, Dec 16; numbers in data/savages.json, rules in its `_notes`):
- The Savages are one extra faction (`GameState.savage_faction()`, `Faction.is_savage`) set up by
  `Savages.place_lairs` on every lair tile the map generator marks. A lair is a `Camp` with
  `lair_kind` (barbarians, goblins, ogres; picked from its coordinate) and guard units; armies attack
  it like a camp, and when it falls `Savages.clear_lair` pays `clear_reward` before `destroy_camp`.
- Spawning (`Savages.spawn_from_lairs`, after Supply.resolve): a lair wakes once another faction's
  city is within `wake_range`; no band before `first_spawn_round`; then one band every `spawn_every`
  rounds (`winter_spawn_every` in winter, when werewolf bands join), `bands_per_lair` per lair,
  `max_bands` on the map. A band is a general (its kind's chief, levelled until `army_cap` fits)
  with `band_size` units, growing every `grow_every` rounds. Units carry `band_kind`, `band_home`
  and `band_rounds`.
- Turns (`Savages.take_turn`, start of end-of-round): attack a reachable target in `aggro_range`,
  else march toward one, else ravage the improved tile it stands on, else wander near home. Bands
  ignore their own lairs and a city they plundered within `plunder_cooldown` unless an army is in it.
  Bands kill unescorted pieces (settlers, engineers, boats) they catch.
- A savage win against a city is `Savages.plunder`, not a capture: gold share, people, morale,
  `City.plundered_round`.
- Rebels: `Savages.spawn_rebels` turns `City.rebels` into rebel bands near the city; they disband
  after `rebels.savage_rounds` (step 10 will turn them into mercenaries).
- Art: `unit_savage_barbarian` and `unit_savage` figures in kaykit_bake.json characters; lairs draw
  no camp tent (the map's skeleton lair props stand in). main.gd `_savage_news` writes the news lines.
- Tests: tests/test_savages.gd.

Mercenaries and bounties (step 10, Dec 17; numbers in data/mercenaries.json and data/bounties.json, rules in their `_notes`):
- The Mercenaries are one extra faction (`GameState.mercenary_faction()`, `Faction.is_mercenary`). At setup
  `Mercenaries.place_war_camps` puts war camps (`Camp.war_kind`) on open land away from cities, lairs and each other.
- Companies are armies with `Unit.merc_kind`, `merc_name`, `merc_home` and `contract_rounds`, led by their kind's
  captain. `Mercenaries.muster` (after savage spawns) sends them out; `Mercenaries.take_turn` (after
  `Savages.take_turn`) makes free companies recruit at camp, hunt the best bounty (`Bounties.hunt_spots`), ravage
  or attack, else wait near home. A free company that beats a city plunders it like savages.
- Hiring: `Mercenaries.can_hire/hire` set the company's owner (units, troops and captain chain);
  `pay_upkeep` (after generals advance, before Supply.resolve) charges gold each round and `release`s the company
  when unpaid or the contract ends; `extend` adds turns. Hired companies skip supply (`Supply.resolve`) and the
  food forecast; their pay shows as gold lines in `Forecast`. `GameState.MERC_RULE` blocks split, join, lieutenants,
  reserve and garrison moves, reinforcements and disbanding.
- Rebels: `Savages` calls `GameState.rebels_turn_mercenary` when a rebel band's savage_rounds run out; it becomes a
  free company ("Free ..."), keeping units and tiers.
- Bounties: `state.bounties` is an array of dicts {id, kind faction|general|city, target_id, pot, funders, posted_round}.
  `Bounties.post` adds to the one pot per target. `GameState.attack` and `_after_win` call `Bounties.on_kills`,
  `on_army_destroyed` and `on_city_fall`; ravaging calls `on_ravage`; `tidy` refunds pots whose target is gone.
  Payouts and refunds are `bounty_paid` / `bounty_refunded` events.
- UI (main.gd): `_foreign_card` for other sides' armies and cities (Hire, bounty buttons), `_company_panel`
  (Extend, Dismiss), `_contract_chip`, the Military tab's Mercenaries and Bounty purse lists, `_mercenary_news`.
  Map figure from `Mercenaries.company_figure`. Debug buttons "+ Mercs" and "+ Bounty".
- Tests: tests/test_mercenaries.gd, tests/test_bounties.gd.

City states (step 11, Dec 17; numbers in data/city_states.json, rules in its `_notes`):
- Each city state is its own faction (`Faction.is_city_state`, `cs_kind`, `border_html`, `attitude`, `pacts`,
  `bounty_rounds`) with one city. `CityStates.place_city_states` runs in GameSetup after the lairs and before the war
  camps; `CityStates.found` takes kinds from `kind_order` in turn. `CityStates.debug_spawn` backs the "+ City state"
  debug button.
- `CityStates.take_turn` runs first in `GameState._resolve_end_of_round`: moods drift, pacts pay or break, a hostile
  city state posts a faction bounty, then `_train` (garrison, else one engineer), `_engineers` (builds its kind's
  list next to the city) and `_defend` (the warden forms an army against threats within defend_range, chases up to
  chase_range, then disbands back into the reserve). It is the stepping stone for step 12's rival AI.
- Attitude hooks: `GameState.attack` calls `CityStates.on_battle`, `_after_win` calls `on_city_fall`, clearing a lair
  calls `on_lair_cleared`, `pillage_road` calls `on_pillage`. Changes are `city_state_mood` / `city_state_standing`
  events; main.gd `_city_state_news` writes the news lines and `_mood_text` adds the mood change to attack messages.
- City states don't wake savage lairs (`wakes_lairs`, checked in `Savages.is_awake`).
- Pact income shows in `Forecast` as gold and food lines. UI: `_city_state_actions` (Gift 25/100, Trade pact,
  End pact) on the foreign city card, the Military tab's City states list, map borders in the city state's colour.
- Economy keeps each city's tile list between claims (`Economy.owned_tiles`, invalidated by `Tile.claims_version`,
  which the `Tile.city_id` setter bumps); seven cities rescanning the 191x131 map several times each slowed turns.
- Tests: tests/test_city_states.gd.

Rival kingdoms (step 12, Dec 17; numbers in data/rivals.json, rules in its `_notes`):
- Each rival is its own faction (`Faction.is_rival`, `ai` dictionary for its plans: war_round, settle goals, army
  targets, caches) of a race from `races` in turn (Elves, Orcs, Dwarves, `playable: false` in races.json, with
  faction_name, colours and names). `Rivals.place_rivals` runs in GameSetup after the lairs and before the city
  states, aiming at ideal_distance from the player's capital. `Rivals.found` starts a rival like the player (race
  start, settler, engineer, generals). `Rivals.debug_spawn` backs "+ Rival" (short peace, head start units).
- `Rivals.take_turn` runs right after `CityStates.take_turn`: `_hire`, `_train` per city (threat, garrison, settler,
  engineer, field units at `muster_city`), `_settlers` (best_site, walk, found), `_engineers` (shares
  `CityStates.plan_build`), `_armies` (sortie, campaign, then `_field` per army: attack what it can beat by
  `win_chance` (Battle.simulate samples), go home when weak unless it can still take its target city, defend, march
  on `war_targets` or lairs). Everything goes through GameState's own rules.
- Peace until `war_round` (peace_rounds); attacking a rival starts its war (`Rivals.on_battle`); a rival whose city
  falls posts a faction bounty (`Rivals.on_city_fall`); no cities and no settler = `_fallen`. Events: rival_war,
  rival_city, rival_attack, rival_sortie, rival_bounty, rival_fallen, rival_arrived; main.gd `_rival_news`,
  `_rival_text` (after your attacks), `_rival_standing` on cards, the Military tab's Rivals list (`_rivals_page`),
  debug "Watch rivals" (`_watch_next_rival`). Glossary term "rival".
- Speed (Dec 17): `GameState.reachable` builds an occupied/walled lookup once instead of `unit_at`/`blocks` per step;
  `attack_targets` computes reach once; `Savages.take_turn` collects nearby things once per band; rivals cache lair
  tiles per round, failed site searches (no_site_until) and unreachable goals (no_route). With 3 rivals an 80-turn
  AI-only run (tools/rival_sim.gd) averages about 160 ms per turn headless (p90 ~275-320, max ~410-480), against ~75-95 ms without rivals.
- Known gap: on a 20-30 tile march savage bands often wear rival armies down, so in AI-only runs rivals rarely take a
  city; close by (tests, debug spawn) they do.
- Tests: tests/test_rivals.gd. `godot --headless -s res://tools/rival_sim.gd -- <seed> <rounds> [no_rivals] [probe]`
  runs the AI alone and prints timing.

Menus and the skull turn button (Dec 17, Arlo: main menu, new game setup, settings, a big next-turn
button bottom right that is a metal skull ringed with chains whose eyes burn on the computer's turn and
that points you to idle units):
- The game opens on the main menu (`src/ui/menus.gd`, CanvasLayer 5; HUD hidden until a game starts):
  Resume (once a game runs; Esc with nothing selected or the Menu button brings it back), New game,
  Settings, Quit (not on web). The emblem is a TurnButton in emblem mode with its eyes burning.
- New game: map type, size (data/new_game.json `map_sizes`), seed (blank = random, New seed), Preview map
  (`src/view/map_thumbnail.gd`, red dots = lairs; Start reuses the previewed map when type, size, seed and
  savages still match), rival kingdoms 0-3, city states 0-12, savages None/Few/Normal/Many/Swarming.
  `src/sim/game_options.gd` (pure): `normalized`, `apply` (a per-game `GameData.clone` with setup, rivals,
  city_states and savages copied and changed: map size, lair count by area x level, rival and city state
  spacing by sqrt(area), band timing by level), `start` (generate + GameSetup, `state.game_options`).
- Settings (user://settings.cfg via main.gd `_load_settings`/`_on_setting_changed`): music volume and mute,
  season effects, season change, "Turn N" banner, idle-unit reminder, debug buttons, full screen,
  interface size (root `content_scale_factor`).
- Turn button (`src/ui/turn_button.gd`, in hud.gd bottom right; the unit card sits left of it via
  `UnitCard.right_gap`; hidden while the city screen is open). Art baked by `tools/bake_turn_button.gd`
  (`tools/turn_button_bake.json`: KayKit skeleton head in iron + a torus-link chain ring) into
  assets/ui/turn_button/ (skull.png, chains.png, turn_button.json with the eye sockets). Numbers in
  view.json `turn_button`. The eyes smoulder at rest, pulse while units wait (label "N units waiting",
  polled from `GameState.idle_units`), and burn with flames while the chains turn during the other
  sides' turn. main.gd `_run_turn` runs `GameState.end_round_steps()` one step a frame (city states,
  rivals, savages, mercenaries, the economy, the new round) so the animation runs, for at least
  `min_burn` seconds; map clicks and keys wait meanwhile. `end_turn_now()` is the instant version.
- Idle units (`GameState.idle_units`: yours, no job, moves left, not marching, laying road, holding or
  skipped this round). With the reminder on, each End turn press first selects the next idle unit not yet
  shown this turn; Shift ends at once. Unit card actions Skip this turn (`skip_unit`) and Hold here
  (`hold_unit`, until any order). Tests: tests/test_new_game.gd.

Batch 2 tweaks (Dec 18, Arlo's Dec 17 list; numbers are placeholders in the data files named):
- Borders: `next_border_tile` weights tiles that yield a resource the city has none of
  (`missing_resources`; `economy.json` `borders.diversity`). Starts: `ensure_start_resources` turns a
  near tile into forest or hills when wood or stone is missing (`economy.json` `start_resources`).
  New settlements get a free garrison (`economy.json` `settlement.garrison`, 1 infantry).
- Gold deposits (`data/deposits.json`, `src/sim/deposits.gd`): `Tile.deposit` adds gold; placed away
  from starts, each with a savage lair beside it when lairs are on. Drawn by `MapView._draw_deposit`.
- Winter: deserts, forest treetops and mountain tops get light snow in the bake (`kaykit_bake.json`
  snow params; the atlas is still 4096x4660).
- Finished improvements rise (`MapView.play_rise`, RiseLayer, `view.json` `improvement_rise`): the
  tile lifts out of a dark socket, swaps to its new look at the top and drops back; the builder hides
  meanwhile; merges wait for their tiles' rise.
- Caravans (`data/trade.json`, `src/sim/trade.gd`): only food and manpower are per city, so only they
  move (gold, wood and stone are one shared treasury). `Trade.send` needs a road between the cities
  (`road_distance` over roads that carry supply), takes `travel_turns` and arrives into room left
  (`room`); standing routes send `route_amount` each turn. City screen Stores tab; the resource
  tooltip shows Total, each city, on the road, then Change (`Hud.show_holdings`).
- Combat: units.json `attack` / `defense` per type x `Faction.combat_mods` (for tech later,
  `"type:attack"` or `"attack"`) = `GameState.stance_mult`, a factor in `Battle.hit_before_luck`.
  Repeat attacks (`battle.json` `repeat_attacks`): the first attack each turn is free, then
  `morale_cost` + `morale_step` per attack after, paid before the fight, never below `min_morale`;
  a win costs `move_cost` moves, a loss ends the move (`Unit.attacks_made`, reset each round).
  Attack move (`order_attack_move`, `Unit.attack_moving/attack_to/attack_unit_id`): march to the
  cheapest free tile beside the target (`_approach_tile`), follow it if it is an army, attack when in
  reach (`attack_move_battle` event), stop with `attack_move_gone` when it is gone. Reports carry
  `attacker_rows` / `defender_rows` (health before and after) and both sides' morale.
- UI: right-click an enemy out of reach for the Attack move card; the red arrow
  (`MapView.set_attack_arrow`, `view.json` `attack_arrow`) shows on the preview, the attack move card
  and an army on an attack move. The battle screen (`src/ui/battle_screen.gd`, `Hud.show_battle`,
  `main.battle_info`) opens after your attacks and at the start of a turn for fights that touch you
  (`view.json` `battle_screen.max_per_turn`, after the map's effects finish), with the battle sting
  (`audio.json` `sfx.battle`, `assets/audio/battle_horns.ogg` made by `tools/make_battle_sound.py`,
  silent while the music is muted). Unit tips show attack and defence hits.

Tech tree, navy, ranks and training grounds (step 13, Dec 19; Arlo: "a research tile, an academy then when you
morph 3 it becomes a university ... 3 different lines with different choices, military, trade, production", then
"navy, melee ships, ranged ships, transport, worker boat and trade ships ... trade carts ... Each unit should rank 1-12
so a tier 1 unit at rank 8 should be an equal to a tier 2 ... training grounds"; numbers are placeholders):
- `data/techs.json` (rules in its `_notes`): lines military, trade, production; 6 tiers of 2 techs each. A tier opens
  when any tech of the tier below in that line is known; `requires` chains the unit-tier techs. Cost = base x growth^(tier-1).
- `src/sim/tech.gd` (pure static): `research_rate` (capital + per_city + academies' `research` yields, x pace and
  morale, x (1 + research mods)), `set_research`, `end_round` (called from `_resolve_end_of_round`; spare points carry
  over, AI sides `ai_pick` the cheapest open tech by `ai_order`), `learn` applies effects to the Faction:
  `unit_tiers` (GameState.best_tier; can_train checks it), `combat_mods` (stance_mult), `tech_mods` (summed "mod" keys).
  Faction fields: techs, researching, research_progress, unit_tiers, tech_mods.
- Mods reach the rules through `GameState.tech_mod(owner, key)` / `tech_mods(owner)`: Economy.project /
  base_production / improvement_effects / production_rate take a `mods` dict (yield:<k>, improvement:<id>:<k>,
  improvement_production:<id>, production, merge_output, food_cap); road_cost(owner), Trade.travel_turns(extra),
  Trade.route_amount, Market.spread, build_speed (_advance_building), clear_rounds (start_clearing), xp, start_rank.
  Not yet: supply radii and camps (supply.json radii are global), espionage, transcendence.
- `requires_tech` on units.json units and improvements.json improvements (can_train / can_place_improvement check it).
- Academies (district, yields research) merge into a university (`merges.academy`, extra research). Training grounds
  (`drill`: start_rank, xp, max_rank) merge into a War college (its rule's `drill`). `GameState.city_drill`,
  `start_rank`, `_advance_drill` (reserve units drill each round, capped).
- Ranks: `Troop.rank` 1-12, `veterancy.rank_xp` / `rank_growth` (0.06: rank 8 = x1.50 = one tier). XP raises the rank,
  never the tier (the old tier_xp rise is gone). `troop_max_health` / `troop_damage` / `troop_hit` take a rank;
  `troop_full_health(t)` everywhere a troop is at hand.
- Navy: warships (`galley`, `ballista_ship`: combat + naval) train into a war fleet piece (type_id "fleet",
  units.json `fleet`: name, max_ships, sails) on the nearest water; `join_fleet`; fleets attack only on water
  (`is_sea_tile`, `_strike_why`) and armies can't strike fleets. Battle kind "fleet". Fleets need no supply.
  Transports (`carries_army`): `board` moves the army's general chain and units aboard (the army leaves the map),
  `land_army` puts it on a free land tile next to the transport (moves 0); `_sink` loses the cargo and sends the
  general home when a transport is taken.
- Merchant routes (`src/sim/merchants.gd`, trade.json `merchant`): trade carts / ships (`trades`, `route_gold`)
  on or next to another city open a route from their home city (`Unit.home_city_id`, set when trained);
  `state.merchant_routes`; gold each turn (Forecast lines), partner share for foreign cities; cap = base_cap +
  route_cap mods; closes on capture or war.
- Rivals research, train at their best tier and build academies (rivals.json builds).
- UI: the research flask (Arlo Dec 19: a smaller green bubbling flask left of the next-turn skull; hover slides
  out a sword with the current research, click opens the research menu): `src/ui/research_flask.gd`, drawn in code,
  `view.json` `research_flask`, `Hud.research_flask` / `show_research_status`. The research screen
  (`src/ui/tech_screen.gd`, `Hud.show_research`, R key, main.gd `_research_info`, `_on_tech_picked`); fleet / transport / trader panels in main.gd (`_fleet_panel`,
  `_transport_panel`, `_trader_panel`); right-click land next to a loaded transport lands the army. Art: baked
  academy, training_grounds, university and war_college merged shapes, unit_galley, unit_ballista_ship,
  unit_transport, unit_trade_ship, unit_trade_cart (the atlas is now 4096x4776). UI icons research, academy, ...
  (tools/ui_icons.json). ui_smoke adds research, navy and university shots.

Commit after each step works. Hooks for later steps are marked in code
(e.g. `GameState._resolve_end_of_round`).
