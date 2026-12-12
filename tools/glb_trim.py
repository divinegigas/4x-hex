"""Keep only the named animations in a KayKit character .glb and repack its binary
buffer, so tools/kaykit_source/characters stays small (the free packs ship 90+
animations per figure; the bake only needs a pose or two). Lossless for what it keeps.
usage: python3 tools/glb_trim.py in.glb out.glb Idle,Interact,...
import json, struct, sys

src, dst, keep = sys.argv[1], sys.argv[2], set(sys.argv[3].split(","))
data = open(src, "rb").read()
magic, ver, total = struct.unpack_from("<III", data, 0)
assert magic == 0x46546C67
off = 12
chunks = []
while off < total:
    ln, typ = struct.unpack_from("<II", data, off)
    chunks.append((typ, data[off + 8: off + 8 + ln]))
    off += 8 + ln
js = json.loads(chunks[0][1].decode("utf-8"))
binc = chunks[1][1]
js["animations"] = [a for a in js.get("animations", []) if a.get("name") in keep]
used_acc = set()
for m in js.get("meshes", []):
    for p in m["primitives"]:
        used_acc.update(p.get("attributes", {}).values())
        if "indices" in p:
            used_acc.add(p["indices"])
        for t in p.get("targets", []):
            used_acc.update(t.values())
for s in js.get("skins", []):
    if "inverseBindMatrices" in s:
        used_acc.add(s["inverseBindMatrices"])
for a in js["animations"]:
    for s in a["samplers"]:
        used_acc.add(s["input"]); used_acc.add(s["output"])
acc_map = {}
new_acc = []
for i, a in enumerate(js.get("accessors", [])):
    if i in used_acc:
        acc_map[i] = len(new_acc); new_acc.append(a)
used_bv = set()
for a in new_acc:
    if "bufferView" in a: used_bv.add(a["bufferView"])
    if "sparse" in a:
        used_bv.add(a["sparse"]["indices"]["bufferView"]); used_bv.add(a["sparse"]["values"]["bufferView"])
for im in js.get("images", []):
    if "bufferView" in im: used_bv.add(im["bufferView"])
bv_map = {}
new_bv = []
out = bytearray()
for i, bv in enumerate(js.get("bufferViews", [])):
    if i not in used_bv: continue
    while len(out) % 8: out.append(0)
    start = bv.get("byteOffset", 0)
    chunk = binc[start:start + bv["byteLength"]]
    nb = dict(bv); nb["byteOffset"] = len(out); nb["buffer"] = 0
    out += chunk
    bv_map[i] = len(new_bv); new_bv.append(nb)
while len(out) % 4: out.append(0)
for a in new_acc:
    if "bufferView" in a: a["bufferView"] = bv_map[a["bufferView"]]
    if "sparse" in a:
        a["sparse"]["indices"]["bufferView"] = bv_map[a["sparse"]["indices"]["bufferView"]]
        a["sparse"]["values"]["bufferView"] = bv_map[a["sparse"]["values"]["bufferView"]]
for im in js.get("images", []):
    if "bufferView" in im: im["bufferView"] = bv_map[im["bufferView"]]
def remap(d, key):
    if key in d: d[key] = acc_map[d[key]]
for m in js.get("meshes", []):
    for p in m["primitives"]:
        p["attributes"] = {k: acc_map[v] for k, v in p["attributes"].items()}
        remap(p, "indices")
        if "targets" in p: p["targets"] = [{k: acc_map[v] for k, v in t.items()} for t in p["targets"]]
for s in js.get("skins", []): remap(s, "inverseBindMatrices")
for a in js["animations"]:
    for s in a["samplers"]:
        s["input"] = acc_map[s["input"]]; s["output"] = acc_map[s["output"]]
js["accessors"] = new_acc
js["bufferViews"] = new_bv
js["buffers"] = [{"byteLength": len(out)}]
jb = json.dumps(js, separators=(",", ":")).encode("utf-8")
while len(jb) % 4: jb += b" "
glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(jb) + 8 + len(out))
glb += struct.pack("<II", len(jb), 0x4E4F534A) + jb + struct.pack("<II", len(out), 0x004E4942) + bytes(out)
open(dst, "wb").write(glb)
print(dst, len(glb), [a["name"] for a in js["animations"]])
