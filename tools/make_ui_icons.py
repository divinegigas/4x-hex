#!/usr/bin/env python3
"""Copy the UI icons listed in tools/ui_icons.json from a local clone of
https://github.com/game-icons/icons into assets/ui/gi/<id>.svg.

The originals are a white shape on a black square; this drops the square and
sizes them to 128 px so Godot imports a crisp white silhouette the HUD tints.
Usage: python3 tools/make_ui_icons.py /path/to/game-icons-clone
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def main() -> None:
    src = pathlib.Path(sys.argv[1])
    icons = json.loads((ROOT / "tools/ui_icons.json").read_text())
    out = ROOT / "assets/ui/gi"
    out.mkdir(parents=True, exist_ok=True)
    authors = set()
    for key, rel in icons.items():
        if key.startswith("_"):
            continue
        svg = (src / (rel + ".svg")).read_text()
        svg = svg.replace('<path d="M0 0h512v512H0z"/>', "")
        svg = re.sub(r"<svg ", '<svg width="128" height="128" ', svg, count=1)
        (out / f"{key}.svg").write_text(svg)
        authors.add(rel.split("/")[0])
    print("authors:", ", ".join(sorted(authors)))


if __name__ == "__main__":
    main()
