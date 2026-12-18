"""Builds the desert dune and swamp tiles (tools/terrain_source/*.glb) with Blender.

Run with Blender 4.2 or newer (or the `bpy` module from PyPI):
    blender -b -P tools/make_terrain_tiles.py
    python3.11 tools/make_terrain_tiles.py       # with `pip install bpy`

Both are hex slabs named hex_* so the bake squashes them (base_y_scale) like
the KayKit tiles; the rim sits at the KayKit grass height (top 0, bottom -1), so they meet the grass,
plains and forest tiles around them with no step (Arlo, Dec 14: swamp tiles
should at least match the height of the tile next to them).

dunes_*: sand dunes. Each dune is a ridge with a long gentle windward slope
and a short steep lee face, the ridges bent by noise so they curve; the dunes
die down toward the rim so neighbouring desert tiles join on flat sand.
Shading is baked into the vertex colours: crests lighter, troughs darker.

swamp_*: boggy ground. Moss hummocks and mud around pools of dark water a
little below the ground. The water is blue enough that the winter bake
freezes it to ice; the rest takes snow. Reeds, lilies and dead trees are
KayKit props placed in tools/kaykit_bake.json, on the pools listed here.

Settings are in tools/kaykit_bake.json "terrain_tiles". tools/bake_tiles.gd
renders these into the atlas like the other tiles.
"""
import json
import math
import os
import sys

import bpy
import bmesh

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from make_shores import R, hex_color, vcol, lerp, smooth  # noqa: E402

CONFIG = os.path.join(HERE, "kaykit_bake.json")
OUT_DIR = os.path.join(HERE, "terrain_source")


def hash2(ix, iz, seed):
    h = (ix * 374761393 + iz * 668265263 + seed * 144665) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0


def value_noise(x, z, seed):
    ix, iz = math.floor(x), math.floor(z)
    fx, fz = x - ix, z - iz
    sx, sz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
    a = hash2(ix, iz, seed)
    b = hash2(ix + 1, iz, seed)
    c = hash2(ix, iz + 1, seed)
    d = hash2(ix + 1, iz + 1, seed)
    return (a + (b - a) * sx) * (1 - sz) + (c + (d - c) * sx) * sz


def fbm(x, z, seed, octaves=3):
    total, amp, freq, norm = 0.0, 1.0, 1.0, 0.0
    for o in range(octaves):
        total += amp * value_noise(x * freq, z * freq, seed + o * 17)
        norm += amp
        amp *= 0.5
        freq *= 2.0
    return total / norm


def edge_distance(x, z):
    """Distance from a point to the hex rim (0 on the rim, 1.0 at the centre)."""
    best = 99.0
    for k in range(6):
        a = math.radians(60.0 * k)  # side normals of a pointy-top hex
        best = min(best, 1.0 - (x * math.cos(a) + z * math.sin(a)))
    return best


def dune_height(x, z, v, rim):
    """Ridges across the wind: a slow rise to the crest, a steep drop behind it."""
    ang = math.radians(v["wind_deg"])
    t = (x * math.cos(ang) + z * math.sin(ang)) * v["frequency"]
    t += v["bend"] * (fbm(x * 1.3 + 5.0, z * 1.3, v["seed"]) - 0.5)
    f = t - math.floor(t)
    crest = v["crest"]
    if f < crest:
        h = smooth(0.0, crest, f)
    else:
        h = 1.0 - smooth(crest, 1.0, f) ** 0.6
    h *= 0.75 + 0.5 * fbm(x * 2.0, z * 2.0, v["seed"] + 3)
    fade = smooth(0.0, rim, edge_distance(x, z))
    return v["height"] * h * fade, h


def swell_height(x, z, v):
    """Broad, soft dunes under the ripples (0..1). A cosine along a lattice
    direction with a whole-number frequency, so it runs on from tile to tile."""
    s = v.get("swell")
    if not s:
        return 0.0
    ang = math.radians(s["wind_deg"])
    t = (x * math.cos(ang) + z * math.sin(ang)) * s["frequency"]
    return 0.5 - 0.5 * math.cos(2.0 * math.pi * t)


def swamp_height(x, z, v, cfg):
    """Ground with hummocks; returns (height, colour, wet)."""
    cols = cfg["_cols"]
    e = edge_distance(x, z)
    n = fbm(x * 2.2, z * 2.2, v["seed"])
    pool = 99.0
    for px, pz, pr in v["pools"]:
        wobble = 0.18 * (fbm(x * 4.0 + px, z * 4.0 + pz, v["seed"] + 9) - 0.5)
        pool = min(pool, math.hypot(x - px, z - pz) / pr + wobble)
    rim = smooth(0.0, cfg["rim"], e)
    hummock = cfg["hummock"] * max(0.0, n - 0.45) * rim
    if pool < 1.0:
        depth = cfg["pool_depth"] * smooth(1.0, 0.75, pool) * rim
        h = -depth
        if pool < 0.82:
            return cfg["water_height"] * rim, cols["water"], True
        return h, cols["mud"], False
    c = lerp(cols["mud"], cols["moss"], smooth(1.0, 1.35, pool))
    c = lerp(c, cols["moss_light"], smooth(0.5, 0.8, n) * rim)
    return hummock, c, False


def build(name, top_fn, cfg, n_sub):
    bottom = float(cfg.get("bottom", -0.3))
    corners = []
    for k in range(6):
        a = math.radians(30.0 + 60.0 * k)
        corners.append((R * math.cos(a), R * math.sin(a)))
    bm = bmesh.new()
    col_layer = bm.loops.layers.float_color.new("Col")
    index = {}
    info = {}

    def vert(x, z):
        key = (round(x, 5), round(z, 5))
        v = index.get(key)
        if v is None:
            h, c, wet = top_fn(x, z)
            v = bm.verts.new((x, -z, h))
            index[key] = v
            info[v] = vcol(c)
        return v

    for k in range(6):
        a, b = corners[k], corners[(k + 1) % 6]
        grid = {}
        for i in range(n_sub + 1):
            for j in range(i + 1):
                x = a[0] * i / n_sub + (b[0] - a[0]) * j / n_sub
                z = a[1] * i / n_sub + (b[1] - a[1]) * j / n_sub
                grid[(i, j)] = vert(x, z)
        for i in range(n_sub):
            for j in range(i + 1):
                tris = [(grid[(i, j)], grid[(i + 1, j + 1)], grid[(i + 1, j)])]
                if j < i:
                    tris.append((grid[(i, j)], grid[(i, j + 1)], grid[(i + 1, j + 1)]))
                for t in tris:
                    f = bm.faces.new(t)
                    f.smooth = True
                    for loop in f.loops:
                        loop[col_layer] = info[loop.vert]
    wall = vcol(hex_color(cfg["wall_color"]))
    ring = []
    for k in range(6):
        a, b = corners[k], corners[(k + 1) % 6]
        for j in range(n_sub):
            ring.append(vert(a[0] + (b[0] - a[0]) * j / n_sub, a[1] + (b[1] - a[1]) * j / n_sub))
    for idx in range(len(ring)):
        v0, v1 = ring[idx], ring[(idx + 1) % len(ring)]
        b0 = bm.verts.new((v0.co.x, v0.co.y, bottom))
        b1 = bm.verts.new((v1.co.x, v1.co.y, bottom))
        f = bm.faces.new((v0, b0, b1, v1))
        f.smooth = False
        for loop in f.loops:
            loop[col_layer] = wall
    bm.normal_update()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.color_attributes.active_color = me.color_attributes["Col"]
    me.color_attributes.render_color_index = me.color_attributes.active_color_index
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def export(ob):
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


def main():
    cfg_all = json.load(open(CONFIG))
    tt = cfg_all["terrain_tiles"]
    os.makedirs(OUT_DIR, exist_ok=True)
    n_sub = int(tt.get("subdiv", 36))

    dunes = tt["dunes"]
    dcols = {k: hex_color(v) for k, v in dunes["colors"].items()}
    for v in dunes["variants"]:
        def top(x, z, v=v):
            h, ridge = dune_height(x, z, v, float(dunes["rim"]))
            sw = swell_height(x, z, v)
            if v.get("swell"):
                h += v["swell"]["height"] * sw * smooth(0.0, float(dunes["rim"]), edge_distance(x, z))
            # Light on the crests and windward faces, shade in the troughs;
            # the broad swells lighter on top and darker between.
            c = lerp(dcols["trough"], dcols["sand"], smooth(0.0, 0.35, ridge))
            c = lerp(c, dcols["crest"], smooth(0.7, 1.0, ridge) * smooth(0.0, 0.3, edge_distance(x, z)))
            if v.get("swell"):
                c = lerp(dcols["trough"], c, 0.55 + 0.45 * sw)
                c = lerp(c, dcols["crest"], 0.5 * smooth(0.6, 1.0, sw))
            return h, c, False
        bpy.ops.wm.read_factory_settings(use_empty=True)
        export(build(v["name"], top, dunes, n_sub))

    swamp = tt["swamp"]
    swamp["_cols"] = {k: hex_color(c) for k, c in swamp["colors"].items()}
    for v in swamp["variants"]:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        export(build(v["name"], lambda x, z, v=v: swamp_height(x, z, v, swamp), swamp, n_sub))


if __name__ == "__main__":
    main()
