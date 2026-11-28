#!/usr/bin/env python3
"""Builds usb.glb: USB, a flash-drive character with eight clips (idle,
dance, run, sleep, wave, charge, dance-charging, happy) for the status-pet
example. Run: python3 make_usb.py"""
import json, math, struct

bin_ = bytearray()
views, accessors = [], []


def add(data, fmt, count, type_, ctype, minmax=None, target=None):
    while len(bin_) % 4:
        bin_.append(0)
    off = len(bin_)
    bin_.extend(struct.pack("<" + fmt * len(data), *data))
    v = {"buffer": 0, "byteOffset": off, "byteLength": len(bin_) - off}
    if target:
        v["target"] = target
    views.append(v)
    a = {"bufferView": len(views) - 1, "componentType": ctype, "count": count, "type": type_}
    if minmax:
        a["min"], a["max"] = minmax
    accessors.append(a)
    return len(accessors) - 1


def box(sx, sy, sz, dy=0.0):
    """A box centred on the origin, moved down by -dy (so a limb can hang
    from its joint at the origin)."""
    hx, hy, hz = sx / 2, sy / 2, sz / 2
    faces = [((1, 0, 0), [(hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz), (hx, -hy, hz)]),
             ((-1, 0, 0), [(-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz), (-hx, -hy, -hz)]),
             ((0, 1, 0), [(-hx, hy, -hz), (-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz)]),
             ((0, -1, 0), [(-hx, -hy, hz), (-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz)]),
             ((0, 0, 1), [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)]),
             ((0, 0, -1), [(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)])]
    pos, nor, idx = [], [], []
    for n, quad in faces:
        b = len(pos) // 3
        for p in quad:
            pos += (p[0], p[1] + dy, p[2])
            nor += n
        idx += [b, b + 1, b + 2, b, b + 2, b + 3]
    p = add(pos, "f", 24, "VEC3", 5126, ([-hx, -hy + dy, -hz], [hx, hy + dy, hz]), 34962)
    n = add(nor, "f", 24, "VEC3", 5126, target=34962)
    i = add(idx, "H", 36, "SCALAR", 5123, target=34963)
    return p, n, i


# Material names are the theme roles the plugin recolors at run time
# (see index.ts); these base colors only show where no theme applies.
materials = [
    {"name": "Shell", "pbrMetallicRoughness": {"baseColorFactor": [0.43, 0.54, 1.0, 1], "metallicFactor": 0.1, "roughnessFactor": 0.5}},
    {"name": "Screen", "pbrMetallicRoughness": {"baseColorFactor": [0.06, 0.06, 0.1, 1], "metallicFactor": 0, "roughnessFactor": 0.3}},
    {"name": "Ink", "pbrMetallicRoughness": {"baseColorFactor": [0.05, 0.02, 0.2, 1], "metallicFactor": 0, "roughnessFactor": 0.4}},
    {"name": "Glow", "pbrMetallicRoughness": {"baseColorFactor": [0.8, 0.95, 1.0, 1], "metallicFactor": 0}, "emissiveFactor": [0.5, 0.6, 0.7]},
    {"name": "Charge", "pbrMetallicRoughness": {"baseColorFactor": [0.65, 0.89, 0.63, 1], "metallicFactor": 0}, "emissiveFactor": [0.3, 0.7, 0.3]},
    {"name": "Cord", "pbrMetallicRoughness": {"baseColorFactor": [0.42, 0.44, 0.53, 1], "metallicFactor": 0.2, "roughnessFactor": 0.6}},
    {"name": "Metal", "pbrMetallicRoughness": {"baseColorFactor": [0.82, 0.84, 0.88, 1], "metallicFactor": 0.6, "roughnessFactor": 0.3}},
    {"name": "Label", "pbrMetallicRoughness": {"baseColorFactor": [0.9, 0.92, 0.96, 1], "metallicFactor": 0, "roughnessFactor": 0.7}},
    {"name": "Feet", "pbrMetallicRoughness": {"baseColorFactor": [0.98, 0.7, 0.45, 1], "metallicFactor": 0, "roughnessFactor": 0.6}},
]
SHELL, SCREEN, INK, GLOW, CHARGE, CORD, METAL, LABEL, FEET = range(len(materials))
meshes = []


def mesh(name, size, mat, dy=0.0):
    p, n, i = box(*size, dy)
    meshes.append({"name": name, "primitives": [{"attributes": {"POSITION": p, "NORMAL": n}, "indices": i, "material": mat}]})
    return len(meshes) - 1


# USB is a flash drive: the stick is two parts so he can nod (Body below,
# Head above, joined at the seam), with the metal connector on top. Arms
# hang from the shoulder and legs from the hip, so rotations swing them.
# Plug, Cable and ChestLight rest at zero scale and show only while charging.
nodes = [{"name": "Root", "children": []}]


def node(name, parent, m=None, t=(0, 0, 0), **extra):
    n = {"name": name, "translation": list(t), **extra}
    if m is not None:
        n["mesh"] = m
    nodes.append(n)
    i = len(nodes) - 1
    p = nodes[0] if parent is None else nodes[N[parent]]
    p.setdefault("children", []).append(i)
    N[name] = i


N = {"Root": 0}
node("Body", "Root", mesh("Body", (0.4, 0.28, 0.22), SHELL), (0, 0.25, 0))
node("Head", "Body", mesh("Head", (0.4, 0.34, 0.22), SHELL, 0.17), (0, 0.14, 0))
node("Connector", "Head", mesh("Connector", (0.28, 0.16, 0.12), METAL), (0, 0.42, 0))
node("PinL", "Connector", mesh("Pin", (0.05, 0.05, 0.02), INK), (-0.06, 0.02, 0.062))
node("PinR", "Connector", mesh("Pin", (0.05, 0.05, 0.02), INK), (0.06, 0.02, 0.062))
node("Face", "Head", mesh("Face", (0.3, 0.18, 0.012), SCREEN), (0, 0.19, 0.115))
node("EyeL", "Head", mesh("Eye", (0.05, 0.06, 0.012), GLOW), (-0.07, 0.21, 0.122))
node("EyeR", "Head", mesh("Eye", (0.05, 0.06, 0.012), GLOW), (0.07, 0.21, 0.122))
node("Mouth", "Head", mesh("Mouth", (0.08, 0.016, 0.012), GLOW), (0, 0.145, 0.122))
node("Antenna", "Head", mesh("Led", (0.04, 0.04, 0.012), CHARGE), (0.14, 0.3, 0.115))
node("Label", "Body", mesh("Label", (0.3, 0.17, 0.012), LABEL), (0, -0.01, 0.115))
node("Stripe", "Label", mesh("Stripe", (0.3, 0.03, 0.014), SHELL), (0, 0.05, 0.001))
node("ChestLight", "Body", mesh("ChestLight", (0.18, 0.035, 0.014), CHARGE), (0, -0.06, 0.124), scale=[0, 0, 0])
node("ArmL", "Body", mesh("Arm", (0.07, 0.22, 0.07), INK, -0.1), (-0.235, 0.1, 0))
node("ArmR", "Body", mesh("Arm", (0.07, 0.22, 0.07), INK, -0.1), (0.235, 0.1, 0))
node("HandL", "ArmL", mesh("Hand", (0.09, 0.07, 0.09), METAL), (0, -0.22, 0))
node("HandR", "ArmR", mesh("Hand", (0.09, 0.07, 0.09), METAL), (0, -0.22, 0))
node("LegL", "Body", mesh("Leg", (0.08, 0.12, 0.08), INK, -0.06), (-0.1, -0.14, 0))
node("LegR", "Body", mesh("Leg", (0.08, 0.12, 0.08), INK, -0.06), (0.1, -0.14, 0))
node("FootL", "LegL", mesh("Foot", (0.12, 0.05, 0.16), FEET), (0, -0.13, 0.03))
node("FootR", "LegR", mesh("Foot", (0.12, 0.05, 0.16), FEET), (0, -0.13, 0.03))
# Charging: a cable plugs onto his connector and trails off to the side.
node("Plug", "Connector", mesh("Plug", (0.34, 0.12, 0.18), CORD), (0, 0.13, 0), scale=[0, 0, 0])
node("Cable", "Connector", mesh("Cable", (0.55, 0.04, 0.04), CORD), (0.3, -0.08, 0), rotation=[0, 0, -0.4226, 0.9063], scale=[0, 0, 0])



def q(axis, deg):
    s = math.sin(math.radians(deg) / 2)
    return [axis[0] * s, axis[1] * s, axis[2] * s, math.cos(math.radians(deg) / 2)]


animations = []


def clip(name, tracks):
    samplers, channels = [], []
    for node, path, times, values in tracks:
        t = add(times, "f", len(times), "SCALAR", 5126, ([min(times)], [max(times)]))
        flat = [x for v in values for x in v]
        o = add(flat, "f", len(values), "VEC4" if path == "rotation" else "VEC3", 5126)
        samplers.append({"input": t, "output": o, "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": N[node], "path": path}})
    animations.append({"name": name, "samplers": samplers, "channels": channels})


def wave(times, f):
    return times, [f(t) for t in times]


def T(d, n):
    return [d * i / n for i in range(n + 1)]


S = math.sin
P = math.pi
clip("idle", [
    ("Body", "translation", *wave(T(2, 8), lambda t: [0, 0.25 + 0.02 * S(t * P), 0])),
    ("Head", "rotation", *wave(T(2, 8), lambda t: q((0, 1, 0), 8 * S(t * P)))),
])
# Two beats a second: both feet hop, the arms pump overhead in turn
# (left on one beat, right on the next), the head bobs and the body twists.
B = 0.9  # seconds for a left-right pair of beats


def beat(t):
    return S(t / B * 2 * P)


def pump(x):
    return 25 + 135 * max(0.0, x)


dance = [
    ("Body", "translation", *wave(T(B, 16), lambda t: [0, 0.25 + 0.06 * abs(beat(t)), 0])),
    ("Body", "rotation", *wave(T(B, 16), lambda t: q((0, 1, 0), 14 * beat(t)))),
    ("Head", "rotation", *wave(T(B, 16), lambda t: q((1, 0, 0), 12 * abs(beat(t)) - 4))),
    ("ArmL", "rotation", *wave(T(B, 16), lambda t: q((0, 0, 1), -pump(beat(t))))),
    ("ArmR", "rotation", *wave(T(B, 16), lambda t: q((0, 0, 1), pump(-beat(t))))),
    ("LegL", "rotation", *wave(T(B, 16), lambda t: q((1, 0, 0), -25 * max(0.0, beat(t))))),
    ("LegR", "rotation", *wave(T(B, 16), lambda t: q((1, 0, 0), -25 * max(0.0, -beat(t))))),
]
clip("dance", dance)
clip("run", [
    ("Body", "translation", *wave(T(0.4, 8), lambda t: [0, 0.25 + 0.05 * abs(S(t / 0.4 * 2 * P)), 0])),
    ("Body", "rotation", *wave(T(0.4, 8), lambda t: q((1, 0, 0), 12))),
    ("ArmL", "rotation", *wave(T(0.4, 8), lambda t: q((1, 0, 0), 45 * S(t / 0.4 * 2 * P)))),
    ("ArmR", "rotation", *wave(T(0.4, 8), lambda t: q((1, 0, 0), -45 * S(t / 0.4 * 2 * P)))),
    ("LegL", "rotation", *wave(T(0.4, 8), lambda t: q((1, 0, 0), -35 * S(t / 0.4 * 2 * P)))),
    ("LegR", "rotation", *wave(T(0.4, 8), lambda t: q((1, 0, 0), 35 * S(t / 0.4 * 2 * P)))),
])
clip("sleep", [
    ("Head", "rotation", *wave(T(3, 6), lambda t: q((1, 0, 0), 22 + 3 * S(t / 3 * 2 * P)))),
    ("Body", "translation", *wave(T(3, 6), lambda t: [0, 0.24 + 0.012 * S(t / 3 * 2 * P), 0])),
    ("Antenna", "scale", *wave(T(3, 6), lambda t: [0.6, 0.6, 0.6])),
    ("EyeL", "scale", *wave(T(3, 2), lambda t: [1, 0.2, 1])),
    ("EyeR", "scale", *wave(T(3, 2), lambda t: [1, 0.2, 1])),
])
clip("wave", [
    ("ArmR", "rotation", *wave(T(1.2, 12), lambda t: q((0, 0, 1), min(1, t / 0.25) * 150 + 20 * S(t * 4 * P)))),
    ("Head", "rotation", *wave(T(1.2, 12), lambda t: q((0, 0, 1), -8 * min(1, t / 0.25)))),
])
clip("charge", [
    # Sits down with the cable in its back; the chest light breathes.
    ("Body", "translation", *wave(T(2.4, 12), lambda t: [0, 0.2 + 0.008 * S(t / 2.4 * 2 * P), 0])),
    ("Body", "rotation", *wave(T(2.4, 2), lambda t: q((1, 0, 0), -8))),
    ("LegL", "rotation", *wave(T(2.4, 2), lambda t: q((1, 0, 0), -80))),
    ("LegR", "rotation", *wave(T(2.4, 2), lambda t: q((1, 0, 0), -80))),
    ("ArmL", "rotation", *wave(T(2.4, 2), lambda t: q((0, 0, 1), -12))),
    ("ArmR", "rotation", *wave(T(2.4, 2), lambda t: q((0, 0, 1), 12))),
    ("Head", "rotation", *wave(T(2.4, 12), lambda t: q((1, 0, 0), -6 + 3 * S(t / 2.4 * 2 * P)))),
    ("EyeL", "scale", *wave(T(2.4, 2), lambda t: [1, 0.45, 1])),
    ("EyeR", "scale", *wave(T(2.4, 2), lambda t: [1, 0.45, 1])),
    ("ChestLight", "scale", *wave(T(2.4, 12), lambda t: [0.8 + 0.25 * S(t / 2.4 * 2 * P)] * 3)),
    ("Plug", "scale", *wave(T(2.4, 2), lambda t: [1, 1, 1])),
    ("Cable", "scale", *wave(T(2.4, 2), lambda t: [1, 1, 1])),
])
# Dancing while plugged in: same moves, cable and chest light still on.
clip("dance-charging", dance + [
    ("ChestLight", "scale", *wave(T(B, 16), lambda t: [0.9 + 0.2 * abs(beat(t))] * 3)),
    ("Plug", "scale", *wave(T(B, 2), lambda t: [1, 1, 1])),
    ("Cable", "scale", *wave(T(B, 2), lambda t: [1, 1, 1])),
])
clip("happy", [
    # Full and still plugged in: small hops with the arms up.
    ("Body", "translation", *wave(T(0.8, 8), lambda t: [0, 0.25 + 0.06 * abs(S(t / 0.8 * 2 * P)), 0])),
    ("ArmL", "rotation", *wave(T(0.8, 8), lambda t: q((0, 0, 1), -120 - 15 * S(t / 0.8 * 2 * P)))),
    ("ArmR", "rotation", *wave(T(0.8, 8), lambda t: q((0, 0, 1), 120 + 15 * S(t / 0.8 * 2 * P)))),
    ("EyeL", "scale", *wave(T(0.8, 2), lambda t: [1, 0.45, 1])),
    ("EyeR", "scale", *wave(T(0.8, 2), lambda t: [1, 0.45, 1])),
])

doc = {"asset": {"version": "2.0", "generator": "gizmobar make_usb.py"}, "scene": 0, "scenes": [{"nodes": [0]}],
       "nodes": nodes, "meshes": meshes, "materials": materials, "animations": animations,
       "buffers": [{"byteLength": 0}], "bufferViews": views, "accessors": accessors}
while len(bin_) % 4:
    bin_.append(0)
doc["buffers"][0]["byteLength"] = len(bin_)
j = json.dumps(doc, separators=(",", ":")).encode()
j += b" " * ((4 - len(j) % 4) % 4)
out = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(j) + 8 + len(bin_))
out += struct.pack("<II", len(j), 0x4E4F534A) + j + struct.pack("<II", len(bin_), 0x004E4942) + bytes(bin_)
open("usb.glb", "wb").write(out)
print(f"usb.glb: {len(out)} bytes, {len(meshes)} meshes, clips {[a['name'] for a in animations]}")
