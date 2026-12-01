#!/usr/bin/env python3
"""Writes models/battery.glb: the battery widget's 3D model, for the toon
look (flat colour, outlined edges, a see-through body).

Parts (node names the app drives):
  body      the box's inner walls (only the far walls draw)
  edges     the box's 12 edges as thin lines
  cap       terminal on the right end
  liquid    the charge: its mesh starts at the inner left wall, so the app
            sets its x scale to the charge (0...1) and tints it
  top       a lighter strip on the liquid's top (child of liquid)
  front     the liquid's wavy front; the app moves it to the level
  dash0-7   streaks that travel along the tank while charging
Clips: "idle" (still) first, then "charging" (streaks travel, the front
sways; 2 s loop).
"""
import json, math, struct, sys
from pathlib import Path

W, H, D = 2.0, 0.86, 0.86        # outer box
T = 0.03                          # wall
IW, IH, ID = W - 2 * T, H - 2 * T, D - 2 * T

def rounded_box(w, h, d, r, n=6):
    """A subdivided cube pushed out to a box with rounded edges."""
    hx, hy, hz = w / 2 - r, h / 2 - r, d / 2 - r
    pos, nor, idx = [], [], []
    faces = [((1, 0, 0), (0, 1, 0), (0, 0, 1)), ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
             ((0, 1, 0), (0, 0, 1), (1, 0, 0)), ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
             ((0, 0, 1), (1, 0, 0), (0, 1, 0)), ((0, 0, -1), (0, 1, 0), (1, 0, 0))]
    seg = 2 * n
    for nrm, u, v in faces:
        base = len(pos)
        for i in range(seg + 1):
            for j in range(seg + 1):
                a, b = -1 + 2 * i / seg, -1 + 2 * j / seg
                c = [nrm[k] + a * u[k] + b * v[k] for k in range(3)]
                # point on a unit cube -> rounded box
                inner = [max(-1, min(1, c[0])) * hx, max(-1, min(1, c[1])) * hy, max(-1, min(1, c[2])) * hz]
                dirv = [c[0], c[1], c[2]]
                l = math.sqrt(sum(x * x for x in dirv)) or 1
                dirv = [x / l for x in dirv]
                p = [inner[k] + dirv[k] * r for k in range(3)]
                pos.append(p)
                nor.append(dirv)
        for i in range(seg):
            for j in range(seg):
                a = base + i * (seg + 1) + j
                b, c_, d_ = a + seg + 1, a + 1, a + seg + 2
                idx += [a, b, d_, a, d_, c_]
    # orient triangles outward
    out = []
    for t in range(0, len(idx), 3):
        a, b, c = idx[t:t + 3]
        pa, pb, pc = pos[a], pos[b], pos[c]
        e1 = [pb[k] - pa[k] for k in range(3)]
        e2 = [pc[k] - pa[k] for k in range(3)]
        cr = [e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0]]
        if sum(cr[k] * nor[a][k] for k in range(3)) < 0:
            b, c = c, b
        out += [a, b, c]
    return pos, nor, out

def cylinder_x(r, length, seg=32):
    pos, nor, idx = [], [], []
    for i in range(seg + 1):
        a = 2 * math.pi * i / seg
        y, z = math.cos(a), math.sin(a)
        for x in (-length / 2, length / 2):
            pos.append([x, y * r, z * r]); nor.append([0, y, z])
    for i in range(seg):
        a, b, c, d = 2 * i, 2 * i + 1, 2 * i + 2, 2 * i + 3
        idx += [a, c, b, b, c, d]
    for sign in (-1, 1):
        center = len(pos)
        pos.append([sign * length / 2, 0, 0]); nor.append([sign, 0, 0])
        for i in range(seg + 1):
            a = 2 * math.pi * i / seg
            pos.append([sign * length / 2, math.cos(a) * r, math.sin(a) * r]); nor.append([sign, 0, 0])
        for i in range(seg):
            a, b = center + 1 + i, center + 2 + i
            idx += [center, b, a] if sign > 0 else [center, a, b]
    # orient outward
    out = []
    for t in range(0, len(idx), 3):
        a, b, c = idx[t:t + 3]
        pa, pb, pc = pos[a], pos[b], pos[c]
        e1 = [pb[k] - pa[k] for k in range(3)]; e2 = [pc[k] - pa[k] for k in range(3)]
        cr = [e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0]]
        if sum(cr[k] * nor[a][k] for k in range(3)) < 0: b, c = c, b
        out += [a, b, c]
    return pos, nor, out

def sphere(r, seg=10):
    pos, nor, idx = [], [], []
    for i in range(seg + 1):
        th = math.pi * i / seg
        for j in range(seg + 1):
            ph = 2 * math.pi * j / seg
            n = [math.sin(th) * math.cos(ph), math.cos(th), math.sin(th) * math.sin(ph)]
            pos.append([x * r for x in n]); nor.append(n)
    for i in range(seg):
        for j in range(seg):
            a = i * (seg + 1) + j; b = a + seg + 1
            idx += [a, a + 1, b, b, a + 1, b + 1]
    return pos, nor, idx

def shift(mesh, dx=0, dy=0, dz=0):
    p, n, i = mesh
    return [[x + dx, y + dy, z + dz] for x, y, z in p], n, i

def box(x0, x1, y0, y1, z0, z1):
    """Axis-aligned box with flat normals."""
    pos, nor, idx = [], [], []
    faces = [((1, 0, 0), [(x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)]),
             ((-1, 0, 0), [(x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (x0, y0, z0)]),
             ((0, 1, 0), [(x0, y1, z0), (x0, y1, z1), (x1, y1, z1), (x1, y1, z0)]),
             ((0, -1, 0), [(x0, y0, z1), (x0, y0, z0), (x1, y0, z0), (x1, y0, z1)]),
             ((0, 0, 1), [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]),
             ((0, 0, -1), [(x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0)])]
    for n, quad in faces:
        b = len(pos)
        pos += [list(q) for q in quad]; nor += [list(n)] * 4
        idx += [b, b + 1, b + 2, b, b + 2, b + 3]
    return pos, nor, idx

def merge(*meshes):
    pos, nor, idx = [], [], []
    for p, n, i in meshes:
        b = len(pos); pos += p; nor += n; idx += [x + b for x in i]
    return pos, nor, idx

def wavy_front(back, amp, depth, height, steps=24):
    """A slab from x = back to a wavy face x = wave(y), as deep as the tank."""
    def wave(y):
        return amp * (math.sin(y * 7.5 + 1.0) * 0.7 + math.sin(y * 13.0 + 0.4) * 0.3)
    pos, nor, idx = [], [], []
    ys = [-height / 2 + height * k / steps for k in range(steps + 1)]
    z0, z1 = -depth / 2, depth / 2
    # front and back faces (z), as strips
    for z, nz in ((z1, 1), (z0, -1)):
        b = len(pos)
        for y in ys:
            pos += [[back, y, z], [wave(y), y, z]]; nor += [[0, 0, nz]] * 2
        for k in range(steps):
            a = b + 2 * k
            idx += [a, a + 1, a + 3, a, a + 3, a + 2] if nz > 0 else [a, a + 3, a + 1, a, a + 2, a + 3]
    # wavy face
    b = len(pos)
    for k, y in enumerate(ys):
        dy = ys[1] - ys[0]
        slope = (wave(y + 1e-3) - wave(y - 1e-3)) / 2e-3
        l = math.hypot(1, slope); n = [1 / l, -slope / l, 0]
        pos += [[wave(y), y, z0], [wave(y), y, z1]]; nor += [n, n]
    for k in range(steps):
        a = b + 2 * k
        idx += [a, a + 2, a + 3, a, a + 3, a + 1]
    # top, bottom, back
    for y, ny in ((ys[-1], 1), (ys[0], -1)):
        b = len(pos); x1 = wave(y)
        pos += [[back, y, z0], [x1, y, z0], [x1, y, z1], [back, y, z1]]; nor += [[0, ny, 0]] * 4
        idx += [b, b + 2, b + 1, b, b + 3, b + 2] if ny > 0 else [b, b + 1, b + 2, b, b + 2, b + 3]
    b = len(pos)
    pos += [[back, ys[0], z0], [back, ys[0], z1], [back, ys[-1], z1], [back, ys[-1], z0]]; nor += [[-1, 0, 0]] * 4
    idx += [b, b + 1, b + 2, b, b + 2, b + 3]
    return pos, nor, idx

blob = bytearray()
views, accessors, meshes = [], [], []

def add_view(data, target=None):
    while len(blob) % 4: blob.append(0)
    off = len(blob); blob.extend(data)
    v = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
    if target: v["target"] = target
    views.append(v); return len(views) - 1

def add_accessor(values, kind, comp=5126):
    flat = [x for v in values for x in (v if isinstance(v, (list, tuple)) else [v])]
    fmt = "f" if comp == 5126 else "I"
    view = add_view(struct.pack("<%d%s" % (len(flat), fmt), *flat), 34963 if comp == 5125 else (34962 if kind != "SCALAR" or comp != 5126 else None))
    acc = {"bufferView": view, "componentType": comp, "count": len(values), "type": kind}
    if kind == "VEC3" and comp == 5126:
        acc["min"] = [min(v[k] for v in values) for k in range(3)]
        acc["max"] = [max(v[k] for v in values) for k in range(3)]
    if kind == "SCALAR" and comp == 5126:
        acc["min"] = [min(values)]; acc["max"] = [max(values)]
    accessors.append(acc); return len(accessors) - 1

def add_mesh(mesh, material):
    p, n, i = mesh
    meshes.append({"primitives": [{"attributes": {"POSITION": add_accessor(p, "VEC3"), "NORMAL": add_accessor(n, "VEC3")},
                                   "indices": add_accessor(i, "SCALAR", 5125), "material": material}]})
    return len(meshes) - 1

def unlit(name, rgba, **gizmo):
    m = {"name": name, "pbrMetallicRoughness": {"baseColorFactor": rgba, "metallicFactor": 0.0, "roughnessFactor": 1.0},
         "extensions": {"KHR_materials_unlit": {}}}
    if rgba[3] < 1: m["alphaMode"] = "BLEND"
    if gizmo: m["extras"] = {"gizmo": gizmo}
    return m

materials = [
    unlit("walls", [0.075, 0.078, 0.085, 1], faces="inside"),
    unlit("edges", [0.70, 0.71, 0.74, 1], outline=False),
    unlit("cap", [0.62, 0.63, 0.66, 1]),
    unlit("liquid", [1, 1, 1, 1], outline=False),
    unlit("top", [1, 1, 1, 1], outline=False),
    unlit("dash", [1, 1, 1, 1], outline=False),
]

nodes = []
def node(name, mesh=None, t=(0, 0, 0), children=()):
    n = {"name": name, "translation": list(t)}
    if mesh is not None: n["mesh"] = mesh
    if children: n["children"] = list(children)
    nodes.append(n); return len(nodes) - 1

hw, hh, hd = W / 2, H / 2, D / 2
body = node("body", add_mesh(box(-hw, hw, -hh, hh, -hd, hd), 0))
e = 0.011  # half the line width
lines = []
for y in (-hh, hh):
    for z in (-hd, hd):
        lines.append(box(-hw - e, hw + e, y - e, y + e, z - e, z + e))
for x in (-hw, hw):
    for z in (-hd, hd):
        lines.append(box(x - e, x + e, -hh - e, hh + e, z - e, z + e))
    for y in (-hh, hh):
        lines.append(box(x - e, x + e, y - e, y + e, -hd - e, hd + e))
edges = node("edges", add_mesh(merge(*lines), 1))
cap = node("cap", add_mesh(box(0, 0.07, -0.17, 0.17, -0.11, 0.11), 2), (hw + 0.012, 0, 0))

# Liquid spans x 0...IW from the inner left wall; the front covers its end.
top = node("top", add_mesh(box(0, IW, IH / 2 - 0.004, IH / 2 + 0.006, -ID / 2, ID / 2), 4))
liquid = node("liquid", add_mesh(box(0, IW, -IH / 2, IH / 2 - 0.004, -ID / 2, ID / 2), 3), (-IW / 2, 0, 0), [top])
front = node("front", add_mesh(wavy_front(-0.14, 0.045, ID, IH), 3), (-IW / 2 + IW * 0.6, 0, 0))

dash_mesh = add_mesh(box(-0.05, 0.05, -0.007, 0.007, -0.007, 0.007), 5)
dashes = []
for k in range(8):
    y = -IH / 2 + 0.1 + (IH - 0.2) * k / 7
    z = ID / 2 - 0.06 - (k % 3) * 0.12
    dashes.append((node("dash%d" % k, dash_mesh, (IW / 2 - 0.08, y, z)), y, z, (k * 0.37) % 1))

roots = [body, edges, cap, liquid, front] + [d[0] for d in dashes]

anims = []
X0, X1 = IW / 2 - 0.08, -IW / 2 + 0.08     # streaks run right to left
idle_t = add_accessor([0.0, 0.05], "SCALAR")
ch, sm = [], []
for (n, y, z, _) in dashes:
    sm.append({"input": idle_t, "output": add_accessor([[X0, y, z], [X0, y, z]], "VEC3"), "interpolation": "LINEAR"})
    ch.append({"sampler": len(sm) - 1, "target": {"node": n, "path": "translation"}})
anims.append({"name": "idle", "samplers": sm, "channels": ch})

DUR = 2.0
ch, sm = [], []
for (n, y, z, phase) in dashes:
    wrap = (1 - phase) * DUR
    times = sorted(set([0.0, DUR] + ([wrap - 0.001, wrap] if 0.001 < wrap < DUR else [])))
    def x_at(t):
        f = phase + t / DUR
        f = f if t < wrap else f - 1
        return X0 + (X1 - X0) * f
    sm.append({"input": add_accessor(times, "SCALAR"), "output": add_accessor([[x_at(t), y, z] for t in times], "VEC3"), "interpolation": "LINEAR"})
    ch.append({"sampler": len(sm) - 1, "target": {"node": n, "path": "translation"}})
# The front sways a little about its vertical axis.
sway_t = [k * DUR / 8 for k in range(9)]
def quat_y(a): return [0, math.sin(a / 2), 0, math.cos(a / 2)]
def quat_z(a): return [0, 0, math.sin(a / 2), math.cos(a / 2)]
sm.append({"input": add_accessor(sway_t, "SCALAR"),
           "output": add_accessor([quat_z(0.06 * math.sin(2 * math.pi * t / DUR)) for t in sway_t], "VEC4"), "interpolation": "LINEAR"})
ch.append({"sampler": len(sm) - 1, "target": {"node": front, "path": "rotation"}})
anims.append({"name": "charging", "samplers": sm, "channels": ch})

while len(blob) % 4: blob.append(0)
gltf = {"asset": {"version": "2.0", "generator": "scripts/make-battery-model.py"}, "scene": 0,
        "extensionsUsed": ["KHR_materials_unlit"],
        "scenes": [{"nodes": roots}], "nodes": nodes, "meshes": meshes, "materials": materials,
        "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}], "animations": anims}
js = json.dumps(gltf, separators=(",", ":")).encode()
while len(js) % 4: js += b" "
glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob))
glb += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob)
out = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "models" / "battery.glb")
out.write_bytes(glb)
print(out, len(glb), "bytes")
