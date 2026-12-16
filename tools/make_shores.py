"""Builds the smooth shore tiles (tools/shore_source/hex_shore_NN.glb) with Blender.

Run with Blender 4.2 or newer (or the `bpy` module from PyPI):
    blender -b -P tools/make_shores.py
    python3.11 tools/make_shores.py          # with `pip install bpy`

One tile per water mask NN (0-62; bit d = Hex.DIRECTIONS[d] is water, the
other sides are land). The shore is a distance field to the tile's land sides:
a thin moss lip at the land edge, dry sand, wet sand, a faint foam line, then
shallow water fading to open water. Because a coast tile and its neighbour
measure the same distance along their shared edge (only the land hexes at that
edge's two ends are close enough to count), the bands run on from tile to tile
without a seam, so the coastline follows the shape of the land instead of hex
by hex. The sand rises toward the land so the beach meets the raised land tiles
(grassland height) without a cliff.

Estuaries (river mouths): hex_shore_NN_rD is shore tile NN with a river
coming in through land side D. That side is drawn like the edge of a KayKit
river piece (moss banks at "bank_height", water 0.1 below) so the river tile
behind it joins without a seam, and the channel runs down through the beach,
widening and turning from river water to the sea's colours as it opens into
the water. Settings in tools/kaykit_bake.json "shores" "estuary".

Inland lakes: with --lake the same tiles are made as hex_lake_NN(_rD) with the
low beach and banks of "shores" "lake", so a lake sits just below the land
around it (Arlo, Dec 15: lakes higher than the sea, rivers only run downhill).

Colours come from the KayKit Medieval Hexagon palette (CC0, Kay Lousberg; the
coast, grass and water cells its own coast tiles use, with the moss grass from
tools/kaykit_bake.json palette_overrides) and are stored as vertex colours.
Settings are in tools/kaykit_bake.json "shores". tools/bake_tiles.gd renders
these into the atlas like the other tiles.
"""
import json
import math
import os
import sys

import bpy
import bmesh

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG = os.path.join(HERE, "kaykit_bake.json")
OUT_DIR = os.path.join(HERE, "shore_source")

R = 1.1547005  # KayKit hex: centre to corner (flat sides at 1.0)
SQRT3 = math.sqrt(3.0)
DIRECTIONS = [(1, 0), (1, -1), (0, -1), (-1, 0), (-1, 1), (0, 1)]


def vcol(c):
    """Vertex colour for an sRGB colour. Written as sRGB numbers: Godot's glTF
    import reads COLOR_0 as sRGB and converts it once (checked against the
    KayKit palette colours in a bake)."""
    return [c[0] / 255.0, c[1] / 255.0, c[2] / 255.0, 1.0]


def hex_color(s):
    s = s.lstrip("#")
    return [int(s[i:i + 2], 16) for i in (0, 2, 4)]


def side_normals():
    out = []
    for q, r in DIRECTIONS:
        x, z = SQRT3 * q + SQRT3 / 2.0 * r, 1.5 * r
        l = math.hypot(x, z)
        out.append((x / l, z / l))
    return out


def smin(a, b, k):
    """Polynomial smooth minimum: rounds the corner where two bands meet."""
    if k <= 0.0:
        return min(a, b)
    h = max(k - abs(a - b), 0.0) / k
    return min(a, b) - h * h * k * 0.25


def land_distance(px, pz, land_sides, normals, cfg):
    """Distance from a point (Godot x, z) to the land sides, with a soft corner
    and a gentle bulge in the middle of each side (zero at the corners, the same
    on both tiles of a shared edge)."""
    bulge = float(cfg.get("bulge", 0.0))
    k = float(cfg.get("corner_round", 0.0))
    best = 99.0
    for d in land_sides:
        nx, nz = normals[d]
        tx, tz = -nz, nx
        cx, cz = nx, nz  # side midpoint (apothem 1.0)
        s = (px - cx) * tx + (pz - cz) * tz
        s = max(-R / 2.0, min(R / 2.0, s))
        qx, qz = cx + tx * s, cz + tz * s
        dist = math.hypot(px - qx, pz - qz) - bulge * math.cos(math.pi * s / R)
        best = smin(best, dist, k)
    return best


def lerp(a, b, t):
    return [a[i] + (b[i] - a[i]) * t for i in range(len(a))]


def smooth(e0, e1, x):
    if e1 == e0:
        return 1.0 if x >= e1 else 0.0
    t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3.0 - 2.0 * t)


def band_color(d, cfg, cols):
    """Colour (sRGB 0-255) at distance d from the land."""
    stops = cfg["bands"]  # [[distance, colour name], ...] ascending
    if d <= stops[0][0]:
        return cols[stops[0][1]]
    for i in range(len(stops) - 1):
        d0, c0 = stops[i]
        d1, c1 = stops[i + 1]
        if d <= d1:
            return lerp(cols[c0], cols[c1], smooth(d0, d1, d))
    return cols[stops[-1][1]]


def height(d, cfg):
    """Top height in KayKit units (before the bake's base_y_scale)."""
    top = float(cfg["land_height"])
    water = float(cfg["water_height"])
    lip, shore = float(cfg["lip"]), float(cfg["waterline"])
    if d <= lip:
        return top
    if d >= shore:
        return water
    t = (d - lip) / (shore - lip)
    # Beach profile: falls off the land, flattens toward the water.
    return water + (top - water) * (1.0 - t) ** float(cfg.get("profile", 1.6))


def bezier(p0, c, p1, t):
    u = 1.0 - t
    return (u * u * p0[0] + 2 * u * t * c[0] + t * t * p1[0],
            u * u * p0[1] + 2 * u * t * c[1] + t * t * p1[1])


def side_distance(px, pz, d, normals):
    """Distance from a point to hex side d (a segment)."""
    nx, nz = normals[d]
    tx, tz = -nz, nx
    s = (px - nx) * tx + (pz - nz) * tz
    s = max(-R / 2.0, min(R / 2.0, s))
    return math.hypot(px - (nx + tx * s), pz - (nz + tz * s))


def estuary_point(x, z, land, normals, cfg, cols, est):
    """Height and colour of a point on an estuary tile. The beach is the usual
    distance field, with the river side as a low bank (bank_height instead of
    land_height); weights by distance keep every land side at land height and
    the river side exactly at the river piece's edge profile. Then the channel
    is cut through it."""
    e = cfg["estuary"]
    d_land = land_distance(x, z, land, normals, cfg) if land else 99.0
    d_riv = side_distance(x, z, est.river, normals)
    # 1 on the land sides, 0 on the river side.
    wl = d_riv * d_riv / (d_riv * d_riv + d_land * d_land + 1e-9)
    h_land = height(d_land, cfg) if land else est.water
    h_riv = height(d_riv, est.bank_cfg)
    h = wl * h_land + (1.0 - wl) * h_riv
    d = smin(d_land, d_riv, float(cfg.get("corner_round", 0.0)))
    col = band_color(d, cfg, cols)
    # The channel: full strength at the river side, none on the land sides.
    carve = 1.0 - wl
    if carve <= 0.001:
        return h, col
    t, across = est.nearest(x, z)
    w = est.half_width(t)
    bw = est.bank_width(t)
    lvl = est.level(t)
    surface = max(h, lvl)
    open_t = smooth(float(e.get("blend_start", 0.45)), 1.0, t)
    if across <= w:
        k = across / w if w > 0 else 0.0
        water_col = lerp(est.river_col[1], est.river_col[0], k * k)
        ch_col = lerp(water_col, band_color(max(d, float(cfg["waterline"]) + 0.06), cfg, cols), open_t)
        ch_h = lvl
    elif across <= w + bw:
        k = (across - w) / bw
        ch_h = (lvl + float(e.get("bank_step", 0.05))) * (1.0 - k) + surface * k
        bank = cols[e.get("bank_color", "moss")]
        ch_col = lerp(bank, col, smooth(0.0, 1.0, max(open_t, k)))
    else:
        return h, col
    return h * (1.0 - carve) + ch_h * carve, lerp(col, ch_col, carve)


class Estuary:
    """The channel of a river mouth: a curve from the middle of the river side
    (entering straight in, like a KayKit river piece) to a point out in the
    tile's water, with the width, water level and colour along it."""

    def __init__(self, mask, river, cfg, cols, normals):
        self.cfg = cfg["estuary"]
        e = self.cfg
        self.river = river
        nx, nz = normals[river]
        self.p0 = (nx, nz)
        ax = sum(normals[d][0] for d in range(6) if mask & (1 << d))
        az = sum(normals[d][1] for d in range(6) if mask & (1 << d))
        l = math.hypot(ax, az)
        if l < 0.3:  # water all round: run straight across
            ax, az, l = -nx, -nz, 1.0
        reach = float(e.get("reach", 0.72))
        self.p1 = (ax / l * reach, az / l * reach)
        straight = float(e.get("straight", 0.45))
        self.c = (nx * (1.0 - straight), nz * (1.0 - straight))
        n = 48
        self.samples = [bezier(self.p0, self.c, self.p1, i / n) for i in range(n + 1)]
        self.top = float(e["bank_height"])
        self.water = float(cfg["water_height"])
        self.river_col = [hex_color(e["river_edge"]), hex_color(e["river_middle"])]
        self.normals = normals
        self.bank_cfg = dict(cfg)
        self.bank_cfg["land_height"] = self.top

    def nearest(self, px, pz):
        """(t along the channel 0-1, distance across it)."""
        best, bt = 99.0, 0.0
        n = len(self.samples) - 1
        for i in range(n):
            ax, az = self.samples[i]
            bx, bz = self.samples[i + 1]
            vx, vz = bx - ax, bz - az
            ll = vx * vx + vz * vz
            u = 0.0 if ll == 0 else max(0.0, min(1.0, ((px - ax) * vx + (pz - az) * vz) / ll))
            dist = math.hypot(px - (ax + vx * u), pz - (az + vz * u))
            if dist < best:
                best, bt = dist, (i + u) / n
        return bt, best

    def half_width(self, t):
        e = self.cfg
        return float(e["half_width"]) + (float(e["open_half_width"]) - float(e["half_width"])) * smooth(0.0, 1.0, t)

    def bank_width(self, t):
        e = self.cfg
        return float(e["bank_width"]) + (float(e["open_bank_width"]) - float(e["bank_width"])) * smooth(0.0, 1.0, t)

    def level(self, t):
        """Water surface along the channel: the river's level at the side, then
        following the beach down (water_drop below the bank, so the channel
        stays cut into the sand) until it reaches the sea."""
        x, z = bezier(self.p0, self.c, self.p1, t)
        d = side_distance(x, z, self.river, self.normals)
        return max(self.water, height(d, self.bank_cfg) - float(self.cfg["water_drop"]))


def build(mask, cfg, cols, wall_cols, river=-1, prefix="hex_shore"):
    normals = side_normals()
    land = [d for d in range(6) if not mask & (1 << d) and d != river]
    est = Estuary(mask, river, cfg, cols, normals) if river >= 0 else None
    n = int(cfg.get("subdiv", 40))
    bottom = float(cfg.get("bottom", -1.0))
    corners = []
    for k in range(6):
        a = math.radians(30.0 + 60.0 * k)
        corners.append((R * math.cos(a), R * math.sin(a)))

    bm = bmesh.new()
    col_layer = bm.loops.layers.float_color.new("Col")
    index = {}
    top_info = {}

    def vert(x, z):
        key = (round(x, 5), round(z, 5))
        v = index.get(key)
        if v is None:
            if est is None:
                d = land_distance(x, z, land, normals, cfg) if land else 99.0
                h = height(d, cfg) if land else float(cfg["water_height"])
                c = band_color(d, cfg, cols) if land else cols[cfg["bands"][-1][1]]
            else:
                h, c = estuary_point(x, z, land, normals, cfg, cols, est)
            v = bm.verts.new((x, -z, h))  # Godot (x, z) -> Blender (x, -z); z up
            index[key] = v
            top_info[v] = c
        return v

    for k in range(6):
        a, b = corners[k], corners[(k + 1) % 6]
        grid = {}
        for i in range(n + 1):
            for j in range(i + 1):
                x = a[0] * i / n + (b[0] - a[0]) * j / n
                z = a[1] * i / n + (b[1] - a[1]) * j / n
                grid[(i, j)] = vert(x, z)
        for i in range(n):
            for j in range(i + 1):
                tris = [(grid[(i, j)], grid[(i + 1, j + 1)], grid[(i + 1, j)])]
                if j < i:
                    tris.append((grid[(i, j)], grid[(i, j + 1)], grid[(i + 1, j + 1)]))
                for t in tris:
                    f = bm.faces.new(t)
                    for loop in f.loops:
                        c = top_info[loop.vert]
                        loop[col_layer] = vcol(c)

    # Slab walls round the edge, following the top down to the bottom.
    ring = []
    for k in range(6):
        a, b = corners[k], corners[(k + 1) % 6]
        for j in range(n):
            ring.append(vert(a[0] + (b[0] - a[0]) * j / n, a[1] + (b[1] - a[1]) * j / n))
    for idx in range(len(ring)):
        v0, v1 = ring[idx], ring[(idx + 1) % len(ring)]
        b0 = bm.verts.new((v0.co.x, v0.co.y, bottom))
        b1 = bm.verts.new((v1.co.x, v1.co.y, bottom))
        f = bm.faces.new((v0, b0, b1, v1))
        f.smooth = False
        wet = v0.co.z <= float(cfg["water_height"]) + 0.01 and v1.co.z <= float(cfg["water_height"]) + 0.01
        c = wall_cols["water" if wet else "land"]
        for loop in f.loops:
            loop[col_layer] = vcol(c)
    # Bottom cap (hidden by the map, but keeps the mesh closed).
    for f in bm.faces:
        if len(f.verts) == 3:
            f.smooth = True
    bm.normal_update()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])

    name = prefix + "_%02d" % mask + ("_r%d" % river if river >= 0 else "")
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.color_attributes.active_color = me.color_attributes["Col"]
    me.color_attributes.render_color_index = me.color_attributes.active_color_index
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob




def main():
    cfg_all = json.load(open(CONFIG))
    cfg = cfg_all["shores"]
    prefix = "hex_shore"
    if "--lake" in sys.argv:
        # Inland lakes (Dec 15): the same tiles with a low beach, so a lake sits
        # just below the land around it instead of down at sea level.
        lake = cfg["lake"]
        cfg = dict(cfg)
        cfg["land_height"] = float(lake["land_height"])
        cfg["water_height"] = float(lake["water_height"])
        cfg["estuary"] = dict(cfg["estuary"], bank_height=float(lake["bank_height"]))
        prefix = "hex_lake"
    cols = {k: hex_color(v) for k, v in cfg["colors"].items()}
    wall_cols = {k: hex_color(v) for k, v in cfg["wall_colors"].items()}
    os.makedirs(OUT_DIR, exist_ok=True)
    masks = range(63)
    only = [a.split("=", 1)[1] for a in sys.argv if a.startswith("--only=")]
    if only:
        masks = [int(m) for m in only[0].split(",")]
    jobs = [(m, -1) for m in masks]
    if "estuary" in cfg and "--no-estuaries" not in sys.argv:
        jobs += [(m, r) for m in masks if m != 0 for r in range(6) if not m & (1 << r)]
    only_est = [a.split("=", 1)[1] for a in sys.argv if a.startswith("--estuaries=")]
    if only_est:
        jobs = [(int(a.split("r")[0]), int(a.split("r")[1])) for a in only_est[0].split(",")]
    for mask, river in jobs:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        ob = build(mask, cfg, cols, wall_cols, river, prefix)
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        path = os.path.join(OUT_DIR, ob.name + ".glb")
        bpy.ops.export_scene.gltf(
            filepath=path, export_format="GLB", use_selection=True,
            export_vertex_color="ACTIVE", export_all_vertex_colors=False,
            export_active_vertex_color_when_no_material=True,
            export_materials="NONE", export_normals=True, export_texcoords=False,
        )
        print("wrote", path)


if __name__ == "__main__":
    main()
