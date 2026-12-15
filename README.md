# Dark Fantasy Hex 4X

A turn-based dark fantasy 4X strategy game for PC (Linux first, Android port later), built in Godot 4.3.
Every round is a month and a season is three months (a 12-round year, with the odd early or late winter); food, logistics, stamina and morale decide wars.

- Design: [`docs/design.md`](docs/design.md)
- Architecture and conventions: [`CLAUDE.md`](CLAUDE.md)

## Running

Install Godot 4.3+ (on Fedora: the official binary from godotengine.org, or `flatpak install flathub org.godotengine.Godot`).

```sh
godot --path .                                         # play
godot --headless --import && godot --headless --script res://tests/run_tests.gd   # tests
```

Controls (mouse and keyboard):

- **Left click** selects a tile, unit or city. Click a city again when a unit stands in it to switch between the two.
- **Right click** moves the selected unit to a blue tile.
- **Drag** (left or middle button) or **WASD / arrow keys** pan; **mouse wheel** or **+ / -** zoom.
- **Enter** ends the round, **Tab** selects your next unit that can still act, **Esc** deselects.
- **1-9** press the numbered buttons in the actions panel or on the open city tab. A greyed-out button says why.
- **Q / E** switch tabs on the city screen.
- **L** (or the **Supply** button) shows your supply zone, supply lines and cut-off camps.

How to play: your Engineers build farms, mines, lumber camps and districts (market,
manufacturing, entertainment) on the tile they stand on (green tiles show where), and can
clear a forest into plains for wood. Cities train Settlers and Engineers one at a time.
How fast anything gets made depends on the city's **production**, which grows with its
people and its manufacturing districts. Move Settlers at least 4 tiles from any city onto
open grassland or plains and press **Found city here**.

City screen: select your city to open its tabs. **Production** shows the production stat,
what is being made and what you can start; **Citizens** shows which tiles your people work
(one tile per person; click your city's land on the map to move them, or pick a focus);
**Military** trains infantry, cavalry, ranged and siege (tier 1 for now; they cost food, gold
and manpower) and lists the city's reserve, the trained units waiting there to defend it;
**Population** shows people, morale and the border; **Agriculture** shows food and rations;
**Economics** shows income and districts. A city controls land 2 tiles out (outlined in
blue). Keep morale at 110 or more and every new person adds a tile to the border, or buy
the next tile with gold on the Population tab.

Armies: the Military tab also lists the generals waiting in the city. Hire more for gold, or
have one lead units out of the reserve as an army (2 units at level 1, one more per level, 6 at
level 5). Select an army on the map to move it at its slowest unit's speed, or, while it is in
or next to one of your cities, to add units, send them back or disband it. Generals gain
experience every round. A city can also send reserve units to an army anywhere on the map:
they march on their own at the end of each round and join when they reach it. Combat
engineers (also on the Military tab) build camps in the field and repair them. An army next to
its camp can station units there, and cities can send reserve units straight to a camp.
Right-click a tile out of reach to march there over several rounds; hovering shows the route
and how many rounds it takes. Tab skips marching units, Shift+Tab cycles your armies. Armies
can't enter other factions' cities, camps or armies yet: fighting comes in a later build step.

Supplies: cities feed armies within 8 tiles, and camps 6 tiles around them while a road of
yours runs back to a city (or to a camp that is itself connected). Engineers and combat
engineers lay roads (**Lay road here**, or **Lay a road to...** then right-click the end; roads
also halve moving cost). Camps go inside your supply zone, keep a food store and feed nearby
units from it if their road is cut. Out of supply, an army loses morale and health each round
and can starve away. Selecting an army or engineer shows the zone: green is supplied, amber
only by a cut-off camp's store; a red cross marks a cut-off camp. The top bar shows gold, wood,
stone, and the food and manpower in all your cities, each by its icon.

Touch controls still work for the Android port: drag to pan, pinch to zoom, tap to
select, tap a blue tile to move.

Options (top bar): music volume, mute (also the M key), season effects and the season-change
transition, saved to `user://settings.cfg`.

## Art credits

Map tiles, cities and buildings come from the
[KayKit Medieval Hexagon Pack](https://kaylousberg.itch.io/kaykit-medieval-hexagon) (free version 1.0)
by Kay Lousberg ([www.kaylousberg.com](https://www.kaylousberg.com)), released under
[CC0 1.0](http://creativecommons.org/publicdomain/zero/1.0/). Thank you, Kay. The models used are
in `tools/kaykit_source` (with the pack's licence) and are baked into the dark-lit sprite sheet in
`assets/tiles` by `tools/bake_tiles.gd` (see CLAUDE.md).

The four city sizes (hamlet, town hall, castle, walled city) use buildings from the source version
of the same KayKit Medieval Hexagon Pack (also CC0), copied into `tools/kaykit_source` from the
`kaykit-hex-extra` branch. The dune and marsh tiles are made by `tools/make_terrain_tiles.py`.

Unit figures and the skeleton camps on savage lairs come from
[KayKit Character Pack: Adventurers](https://kaylousberg.itch.io/kaykit-adventurers) and
[KayKit Character Pack: Skeletons](https://kaylousberg.itch.io/kaykit-skeletons) (free versions 1.0),
also by Kay Lousberg under CC0 1.0. Their models (trimmed to a few poses by `tools/glb_trim.py`) and
licences are in `tools/kaykit_source/characters`. The resource piles on improvements (stone, lumber,
sacks, crates, barrels) are props from the Medieval Hexagon Pack.

The shore pieces on coast tiles are the Medieval Hexagon Pack's coast tiles. The top-bar resource
icons are baked from free KayKit models too: wood and stone from the Medieval Hexagon Pack, and the
coin stack, sword and shield, and plate of food from
[KayKit Dungeon Remastered](https://kaylousberg.itch.io/kaykit-dungeon-remastered) (free version, CC0 1.0,
Kay Lousberg). They are in `assets/ui/icons`, baked by `tools/bake_tiles.gd` (see CLAUDE.md).

## Font

The season title uses [Grenze Gotisch](https://github.com/Omnibus-Type/Grenze-Gotisch) by
Omnibus-Type (Copyright 2020 The Grenze Gotisch Project Authors), under the SIL Open Font
License 1.1, which allows bundling it in a game that is sold. The font and its licence are in
`assets/fonts` (`GrenzeGotisch.ttf`, `GrenzeGotisch-OFL.txt`).

The rest of the interface uses [Fira Sans](https://github.com/mozilla/Fira) (Regular and Medium,
Copyright 2012-2015 The Mozilla Foundation and Telefonica S.A.), also under the SIL Open Font
License 1.1. The fonts and their licence are in `assets/fonts` (`FiraSans-*.ttf`, `FiraSans-OFL.txt`).

## Interface icons

The interface icons in `assets/ui/gi` come from [game-icons.net](https://game-icons.net), under
[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), which allows use in a game that is sold
as long as the artists are credited. They were recoloured to plain white silhouettes so the game can
tint them. Icons made by Lorc, Delapouite, Sbed and Skoll, available on https://game-icons.net.
The health icon is by Zeromancer (CC0 1.0). `tools/ui_icons.json` lists which icon is which file.

## Music

The background loop `assets/audio/dark_ambient_loop.ogg` is original to this project: it is
generated from code by `tools/make_music.py` (numpy and ffmpeg), so there is no outside licence
to follow. Rerun the script to change or remake it.

## Android export

In the editor: Editor → Manage Export Templates (install 4.3 templates), set the
Android SDK and debug keystore under Editor Settings → Export → Android, then
Project → Export → Add Android preset. `export_presets.cfg` is git-ignored because
it can contain keystore credentials.
