#!/usr/bin/env python3
"""Writes models/battery.glb: the battery widget's 3D model.

Parts (node names the app drives):
  shell     rounded glass body
  cap       metal terminal on the right end
  liquid    the charge; its mesh starts at the inner left wall, so the app
            sets its x scale to the charge (0...1) and tints it
  shine     a lighter strip on the liquid's top (child of liquid)
  bubble0-7 rise while charging; the app hides those past the liquid
Clips: "idle" (still) first, then "charging" (bubbles rise, 2 s loop).
"""
import json, math, struct, sys
from pathlib import Path

INNER_W, INNER = 1.80, 0.72
WALL = 0.07
OUT_W, OUT = INNER_W + 2 * WALL, INNER + 2 * WALL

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

materials = [
    {"name": "glass", "pbrMetallicRoughness": {"baseColorFactor": [0.92, 0.96, 1.0, 0.22], "metallicFactor": 0.0, "roughnessFactor": 0.08}, "alphaMode": "BLEND"},
    {"name": "metal", "pbrMetallicRoughness": {"baseColorFactor": [0.78, 0.78, 0.8, 1], "metallicFactor": 1.0, "roughnessFactor": 0.3}},
    {"name": "liquid", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0.0, "roughnessFactor": 0.2}},
    {"name": "shine", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 0.45], "metallicFactor": 0.0, "roughnessFactor": 0.1}, "alphaMode": "BLEND"},
    {"name": "bubble", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 0.7], "metallicFactor": 0.0, "roughnessFactor": 0.1}, "alphaMode": "BLEND"},
]

nodes = []
def node(name, mesh=None, t=(0, 0, 0), children=()):
    n = {"name": name, "translation": list(t)}
    if mesh is not None: n["mesh"] = mesh
    if children: n["children"] = list(children)
    nodes.append(n); return len(nodes) - 1

shell = node("shell", add_mesh(rounded_box(OUT_W, OUT, OUT, 0.16), 0))
cap = node("cap", add_mesh(cylinder_x(0.17, 0.16), 1), (OUT_W / 2 + 0.05, 0, 0))
# Liquid mesh spans x 0...INNER_W from the inner left wall.
liquid_mesh = shift(rounded_box(INNER_W, INNER, INNER, 0.08), dx=INNER_W / 2)
shine_mesh = shift(rounded_box(INNER_W - 0.06, 0.02, INNER - 0.16, 0.009), dx=INNER_W / 2, dy=INNER / 2 + 0.006)
shine = node("shine", add_mesh(shine_mesh, 3))
liquid = node("liquid", add_mesh(liquid_mesh, 2), (-INNER_W / 2, 0, 0), [shine])

bubble_mesh = add_mesh(sphere(0.035), 4)
LOW, HIGH = -INNER / 2 + 0.08, INNER / 2 - 0.06
bubbles = []
for k in range(8):
    x = -INNER_W / 2 + INNER_W * (0.07 + 0.86 * k / 7)
    z = [0.15, -0.12, 0.05, -0.2, 0.2, -0.05, 0.12, -0.16][k]
    bubbles.append((node("bubble%d" % k, bubble_mesh, (x, LOW, z)), x, z, k * 0.37 % 1))

roots = [shell, cap, liquid] + [b[0] for b in bubbles]

anims = []
# idle: one still key, everything at rest.
idle_t = add_accessor([0.0, 0.05], "SCALAR")
ch, sm = [], []
for (n, x, z, _) in bubbles:
    out = add_accessor([[x, LOW, z], [x, LOW, z]], "VEC3")
    sm.append({"input": idle_t, "output": out, "interpolation": "LINEAR"})
    ch.append({"sampler": len(sm) - 1, "target": {"node": n, "path": "translation"}})
anims.append({"name": "idle", "samplers": sm, "channels": ch})

DUR = 2.0
ch, sm = [], []
for (n, x, z, phase) in bubbles:
    # Rise from the bottom to the top, then jump back: keys just before
    # and at the wrap keep the jump instant.
    wrap = (1 - phase) * DUR
    times = sorted(set([0.0, DUR] + ([wrap - 0.001, wrap] if 0.001 < wrap < DUR else [])))
    def y_at(t):
        f = phase + t / DUR
        return LOW + (HIGH - LOW) * (f if t < wrap else f - 1)
    vals = [[x, y_at(t), z] for t in times]
    sm.append({"input": add_accessor(times, "SCALAR"), "output": add_accessor(vals, "VEC3"), "interpolation": "LINEAR"})
    ch.append({"sampler": len(sm) - 1, "target": {"node": n, "path": "translation"}})
anims.append({"name": "charging", "samplers": sm, "channels": ch})

while len(blob) % 4: blob.append(0)
gltf = {"asset": {"version": "2.0", "generator": "scripts/make-battery-model.py"}, "scene": 0,
        "scenes": [{"nodes": roots}], "nodes": nodes, "meshes": meshes, "materials": materials,
        "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}], "animations": anims}
js = json.dumps(gltf, separators=(",", ":")).encode()
while len(js) % 4: js += b" "
glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob))
glb += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob)
out = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "models" / "battery.glb")
out.write_bytes(glb)
print(out, len(glb), "bytes")
