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
- **1-9** press the numbered buttons in the actions panel. A greyed-out button says why.

How to play step 4: your Engineers build farms, mines and districts on the tile they
stand on (green tiles show where), which takes a few rounds. Cities train Settlers and
Engineers, one at a time, over a couple of rounds. Move Settlers at least 4 tiles from
any city onto open grassland or plains and press **Found city here**.

Touch controls still work for the Android port: drag to pan, pinch to zoom, tap to
select, tap a blue tile to move.

## Android export

In the editor: Editor → Manage Export Templates (install 4.3 templates), set the
Android SDK and debug keystore under Editor Settings → Export → Android, then
Project → Export → Add Android preset. `export_presets.cfg` is git-ignored because
it can contain keystore credentials.
