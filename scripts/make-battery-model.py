#!/usr/bin/env python3
"""Writes models/battery.glb: the battery widget's 3D model, an AA cell
lying on its side, for the toon look (flat colour, outlined edges, a
see-through body).

Parts (node names the app drives):
  body      the tube's inner walls (only the far walls draw)
  rim       the tube's outline: a slightly bigger tube whose far walls show
            only around the edge
  rings     lines around the tube at both ends
  cap       the raised plus terminal on the right end
  liquid    the charge: its mesh starts at the inner left end, so the app
            sets its x scale to the charge (0...1) and tints it
  front     the liquid's wavy front while charging; the app moves it to
            the level and shows it only while charging
  flat      the liquid's flat end at rest (on battery), likewise
  wave      the front's wavy face, shaded darker (child of front)
  dash0-7   streaks that travel along the tank while charging
Clips: "idle" (still) first, then "charging" (streaks travel, the front
sways; 2 s loop).
"""
import json, math, struct, sys
from pathlib import Path

L, R = 2.0, 0.42                  # outer tube
T = 0.03                          # wall
IW, IR = L - 2 * T, R - T         # inside length and radius

def orient(pos, nor, idx):
    """Flips triangles whose winding disagrees with their normals."""
    out = []
    for t in range(0, len(idx), 3):
        a, b, c = idx[t:t + 3]
        pa, pb, pc = pos[a], pos[b], pos[c]
        e1 = [pb[k] - pa[k] for k in range(3)]; e2 = [pc[k] - pa[k] for k in range(3)]
        cr = [e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0]]
        n = [nor[a][k] + nor[b][k] + nor[c][k] for k in range(3)]
        if sum(cr[k] * n[k] for k in range(3)) < 0: b, c = c, b
        out += [a, b, c]
    return pos, nor, out

def tube_x(r, length, seg=48):
    """A tube's side only, no ends, normals outward."""
    pos, nor, idx = [], [], []
    for j in range(seg + 1):
        a = 2 * math.pi * j / seg
        for x in (-length / 2, length / 2):
            pos.append([x, r * math.cos(a), r * math.sin(a)]); nor.append([0, math.cos(a), math.sin(a)])
    for j in range(seg):
        a = 2 * j
        idx += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
    return orient(pos, nor, idx)

def ring_x(r, width, seg=48):
    """An open band around x, seen from both sides (a line around the tube)."""
    pos, nor, idx = [], [], []
    for side in (1, -1):
        b = len(pos)
        for j in range(seg + 1):
            a = 2 * math.pi * j / seg
            for x in (-width / 2, width / 2):
                pos.append([x, r * math.cos(a), r * math.sin(a)]); nor.append([0, side * math.cos(a), side * math.sin(a)])
        for j in range(seg):
            a = b + 2 * j
            idx += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
    return orient(pos, nor, idx)

def wave_y(y, amp):
    return amp * (math.sin(y * 9.0 + 1.0) * 0.7 + math.sin(y * 16.0 + 0.4) * 0.3)

def round_front(back, amp, r, rings=8, seg=40, face_only=False):
    """The liquid's end in a tube: a disc slab from x = back to a wavy face."""
    pos, nor, idx = [], [], []
    def grid(rows, cols, at, normal):
        b = len(pos)
        for i in range(rows + 1):
            for j in range(cols + 1):
                q = at(i, j); pos.append(q); nor.append(normal(q, i, j))
        for i in range(rows):
            for j in range(cols):
                a = b + i * (cols + 1) + j
                idx.extend([a, a + cols + 1, a + cols + 2, a, a + cols + 2, a + 1])
    ang = lambda j: 2 * math.pi * j / seg
    def face(i, j):
        rr = r * i / rings; y, z = rr * math.cos(ang(j)), rr * math.sin(ang(j))
        return [wave_y(y, amp), y, z]
    def face_n(q, i, j):
        d = (wave_y(q[1] + 1e-3, amp) - wave_y(q[1] - 1e-3, amp)) / 2e-3
        l = math.hypot(1, d); return [1 / l, -d / l, 0]
    grid(rings, seg, face, face_n)
    if not face_only:
        grid(1, seg, lambda i, j: [back if i == 0 else wave_y(r * math.cos(ang(j)), amp), r * math.cos(ang(j)), r * math.sin(ang(j))],
             lambda q, i, j: [0, math.cos(ang(j)), math.sin(ang(j))])
        grid(1, seg, lambda i, j: [back, r * i * math.cos(ang(j)), r * i * math.sin(ang(j))], lambda q, i, j: [-1, 0, 0])
    return orient(pos, nor, idx)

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

def wave_face(amp, depth, height, steps=24):
    """Only the wavy face of the front, a hair proud of it, for its own shade."""
    p, n, i = wavy_front(-0.14, amp, depth, height, steps, only_face=True)
    return [[x + 0.002, y, z] for x, y, z in p], n, i

def wavy_front(back, amp, depth, height, steps=24, only_face=False):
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
    if only_face:
        pos, nor, idx = [], [], []
    b = len(pos)
    for k, y in enumerate(ys):
        dy = ys[1] - ys[0]
        slope = (wave(y + 1e-3) - wave(y - 1e-3)) / 2e-3
        l = math.hypot(1, slope); n = [1 / l, -slope / l, 0]
        pos += [[wave(y), y, z0], [wave(y), y, z1]]; nor += [n, n]
    for k in range(steps):
        a = b + 2 * k
        idx += [a, a + 2, a + 3, a, a + 3, a + 1]
    if only_face:
        return pos, nor, idx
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

def add_mesh(mesh, material, uv=None):
    """`uv`: a function of a position giving its texture coordinate."""
    p, n, i = mesh
    attrs = {"POSITION": add_accessor(p, "VEC3"), "NORMAL": add_accessor(n, "VEC3")}
    if uv: attrs["TEXCOORD_0"] = add_accessor([uv(q) for q in p], "VEC2")
    meshes.append({"primitives": [{"attributes": attrs, "indices": add_accessor(i, "SCALAR", 5125), "material": material}]})
    return len(meshes) - 1

def png_gradient(top, bottom, h=64, w=4):
    """A vertical grey gradient as a PNG (top row first)."""
    import zlib
    rows = b""
    for y in range(h):
        v = round(255 * (top + (bottom - top) * y / (h - 1)))
        rows += b"\0" + bytes([v, v, v, 255]) * w
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))

def unlit(name, rgba, texture=None, **gizmo):
    m = {"name": name, "pbrMetallicRoughness": {"baseColorFactor": rgba, "metallicFactor": 0.0, "roughnessFactor": 1.0},
         "extensions": {"KHR_materials_unlit": {}}}
    if texture is not None: m["pbrMetallicRoughness"]["baseColorTexture"] = {"index": texture}
    if rgba[3] < 1: m["alphaMode"] = "BLEND"
    if gizmo: m["extras"] = {"gizmo": gizmo}
    return m

materials = [
    unlit("walls", [0.075, 0.078, 0.085, 1], faces="inside"),
    unlit("rings", [0.70, 0.71, 0.74, 1], outline=False),
    unlit("cap", [0.62, 0.63, 0.66, 1]),
    # The liquid shades from light at its surface to deep at the bottom:
    # a grey gradient the app's level colour tints.
    unlit("liquid", [1, 1, 1, 1], texture=0, outline=False),
    unlit("top", [1, 1, 1, 1], outline=False),
    unlit("dash", [1, 1, 1, 1], outline=False),
    unlit("wave", [1, 1, 1, 1], texture=0, outline=False),
    unlit("rim", [0.70, 0.71, 0.74, 1], faces="inside"),
]

nodes = []
def node(name, mesh=None, t=(0, 0, 0), children=()):
    n = {"name": name, "translation": list(t)}
    if mesh is not None: n["mesh"] = mesh
    if children: n["children"] = list(children)
    nodes.append(n); return len(nodes) - 1

# v runs down the image: the liquid's top (y = IR) is the image's top.
depth_uv = lambda q: [0.5, min(max(0.5 - q[1] / (2 * IR), 0), 1)]
images = [{"bufferView": add_view(png_gradient(1.0, 0.5)), "mimeType": "image/png"}]

body = node("body", add_mesh(cylinder_x(R, L, 48), 0))
# Side only: end walls would show as grey slabs when the cell is turned.
rim = node("rim", add_mesh(tube_x(R + 0.016, L, 64), 7))
rings = merge(*[shift(ring_x(R + 0.004, 0.016), dx=x) for x in (-L / 2 + 0.008, L / 2 - 0.008)])
ring_node = node("rings", add_mesh(rings, 1))
# Shoulder and nub overlap, so no two faces share a plane (no flicker).
cap = node("cap", add_mesh(merge(shift(cylinder_x(0.24, 0.03, 48), dx=0.015), shift(cylinder_x(0.12, 0.11, 48), dx=0.065)), 2), (L / 2 + 0.001, 0, 0))

# Liquid spans x 0...IW from the inner left end; the front covers its end.
liquid = node("liquid", add_mesh(shift(cylinder_x(IR, IW, 48), dx=IW / 2), 3, depth_uv), (-IW / 2, 0, 0))
wave = node("wave", add_mesh(shift(round_front(-0.14, 0.04, IR - 0.002, face_only=True), dx=0.002), 6, depth_uv))
front = node("front", add_mesh(round_front(-0.14, 0.04, IR - 0.002), 3, depth_uv), (-IW / 2 + IW * 0.6, 0, 0), [wave])
# On battery the liquid rests: a flat end instead of the wave.
flatface = node("flatface", add_mesh(shift(round_front(-0.14, 0.0, IR - 0.002, face_only=True), dx=0.002), 6, depth_uv))
flat = node("flat", add_mesh(round_front(-0.14, 0.0, IR - 0.002), 3, depth_uv), (-IW / 2 + IW * 0.6, 0, 0), [flatface])

dash_mesh = add_mesh(box(-0.05, 0.05, -0.007, 0.007, -0.007, 0.007), 5)
dashes = []
for k in range(8):
    y = -IR * 0.6 + IR * 1.2 * k / 7
    z = math.sqrt(IR * IR - y * y) * (0.75 - (k % 3) * 0.3)
    dashes.append((node("dash%d" % k, dash_mesh, (IW / 2 - 0.08, y, z)), y, z, (k * 0.37) % 1))

roots = [body, rim, ring_node, cap, liquid, front, flat] + [d[0] for d in dashes]

anims = []
X0, X1 = IW / 2 - 0.08, -IW / 2 + 0.08     # streaks run right to left
idle_t = add_accessor([0.0, 0.05], "SCALAR")
ch, sm = [], []
for (n, y, z, _) in dashes:
    sm.append({"input": idle_t, "output": add_accessor([[X0, y, z], [X0, y, z]], "VEC3"), "interpolation": "LINEAR"})
    ch.append({"sampler": len(sm) - 1, "target": {"node": n, "path": "translation"}})
# Idle also puts the front back level, so on battery nothing is mid-sway.
sm.append({"input": idle_t, "output": add_accessor([[0, 0, 0, 1], [0, 0, 0, 1]], "VEC4"), "interpolation": "LINEAR"})
ch.append({"sampler": len(sm) - 1, "target": {"node": front, "path": "rotation"}})
anims.append({"name": "idle", "samplers": sm, "channels": ch})

DUR = 2.0
ch, sm = [], []
for (n, y, z, phase) in dashes:
    wrap = (1 - phase) * DUR
    times = sorted(set([0.0, DUR] + ([wrap - 0.001, wrap] if 0.001 < wrap < DUR else [])))
    def x_at(t):
        f = phase + t / DUR
        # A streak that starts at the right end (phase 0) wraps at the
        # loop's end, so its last key is the left end, not the start.
        f = f if (t < wrap or wrap >= DUR) else f - 1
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
        "accessors": accessors, "bufferViews": views,
        "images": images, "textures": [{"source": 0, "sampler": 0}],
        "samplers": [{"magFilter": 9729, "minFilter": 9729, "wrapS": 33071, "wrapT": 33071}], "buffers": [{"byteLength": len(blob)}], "animations": anims}
js = json.dumps(gltf, separators=(",", ":")).encode()
while len(js) % 4: js += b" "
glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob))
glb += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob)
out = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "models" / "battery.glb")
out.write_bytes(glb)
print(out, len(glb), "bytes")
