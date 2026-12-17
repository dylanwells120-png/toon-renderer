#!/usr/bin/env python3
"""Builds samples/toon_sample.glb without Blender.

Blender is not available on the Linux machine where this sample was made, so
this script writes the .glb directly. It builds the same scene as
blender/make_sample_scene.py, which rebuilds it inside Blender on a Mac and
exports it with Blender's glTF exporter.

Usage:
    python3 tools/generate_sample_glb.py [--out samples/toon_sample.glb]

Only the Python standard library is used.
"""

import argparse
import json
import math
import os
import struct


def srgb_to_linear(c):
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


# ---------------------------------------------------------------------------
# Geometry helpers. All meshes are in their own local space:
# +Y up, +Z front, counter-clockwise triangles seen from outside.
# Each returns (positions, normals, indices) with flat lists of tuples.
# ---------------------------------------------------------------------------

def uv_sphere(radius=1.0, segments=32, rings=16):
    positions = []
    normals = []
    for r in range(rings + 1):
        phi = math.pi * r / rings
        y = math.cos(phi)
        sin_phi = math.sin(phi)
        for s in range(segments + 1):
            theta = 2 * math.pi * s / segments
            x = sin_phi * math.cos(theta)
            z = sin_phi * math.sin(theta)
            positions.append((radius * x, radius * y, radius * z))
            normals.append((x, y, z))
    indices = []
    row = segments + 1
    for r in range(rings):
        for s in range(segments):
            a = r * row + s
            b = a + 1
            c = a + row
            d = c + 1
            indices.extend((a, b, c))
            indices.extend((b, d, c))
    return positions, normals, indices


def cone(radius=1.0, height=1.0, segments=24):
    """Cone with base at y = 0 and apex at y = height. Sides + base cap."""
    positions = []
    normals = []
    indices = []
    # Side: one base vertex pair and one apex vertex per segment, so the apex
    # gets its own averaged normal and the seam stays smooth.
    for s in range(segments):
        t0 = 2 * math.pi * s / segments
        t1 = 2 * math.pi * (s + 1) / segments
        tm = (t0 + t1) * 0.5
        base0 = (radius * math.sin(t0), 0.0, radius * math.cos(t0))
        base1 = (radius * math.sin(t1), 0.0, radius * math.cos(t1))
        n0 = _normalize((math.sin(t0) * height, radius, math.cos(t0) * height))
        n1 = _normalize((math.sin(t1) * height, radius, math.cos(t1) * height))
        nm = _normalize((math.sin(tm) * height, radius, math.cos(tm) * height))
        start = len(positions)
        positions.extend((base0, base1, (0.0, height, 0.0)))
        normals.extend((n0, n1, nm))
        indices.extend((start, start + 1, start + 2))
    # Base cap, facing straight down.
    cap_center = len(positions)
    positions.append((0.0, 0.0, 0.0))
    normals.append((0.0, -1.0, 0.0))
    ring_start = len(positions)
    for s in range(segments):
        t = 2 * math.pi * s / segments
        positions.append((radius * math.sin(t), 0.0, radius * math.cos(t)))
        normals.append((0.0, -1.0, 0.0))
    for s in range(segments):
        i0 = ring_start + s
        i1 = ring_start + (s + 1) % segments
        indices.extend((cap_center, i1, i0))
    return positions, normals, indices


def plane(size=1.0):
    """Flat quad in the XZ plane facing +Y, from -size to +size."""
    s = size
    positions = [(-s, 0.0, -s), (-s, 0.0, s), (s, 0.0, s), (s, 0.0, -s)]
    normals = [(0.0, 1.0, 0.0)] * 4
    indices = [0, 1, 2, 0, 2, 3]
    return positions, normals, indices


def _normalize(v):
    length = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if length < 1e-12:
        return (0.0, 0.0, 0.0)
    return (v[0] / length, v[1] / length, v[2] / length)


def _cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def look_at_quaternion(eye, target, up=(0.0, 1.0, 0.0)):
    """Quaternion (x, y, z, w) that turns a glTF camera (looks down -Z) from
    `eye` toward `target`."""
    f = _normalize(_sub(target, eye))
    s = _normalize(_cross(f, up))
    u = _cross(s, f)
    # World rotation: columns are right (s), up (u), backward (-f).
    m = [
        [s[0], u[0], -f[0]],
        [s[1], u[1], -f[1]],
        [s[2], u[2], -f[2]],
    ]
    trace = m[0][0] + m[1][1] + m[2][2]
    if trace > 0.0:
        scale = math.sqrt(trace + 1.0) * 2.0
        w = 0.25 * scale
        x = (m[2][1] - m[1][2]) / scale
        y = (m[0][2] - m[2][0]) / scale
        z = (m[1][0] - m[0][1]) / scale
    elif m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        scale = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2.0
        w = (m[2][1] - m[1][2]) / scale
        x = 0.25 * scale
        y = (m[0][1] + m[1][0]) / scale
        z = (m[0][2] + m[2][0]) / scale
    elif m[1][1] > m[2][2]:
        scale = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2.0
        w = (m[0][2] - m[2][0]) / scale
        x = (m[0][1] + m[1][0]) / scale
        y = 0.25 * scale
        z = (m[1][2] + m[2][1]) / scale
    else:
        scale = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2.0
        w = (m[1][0] - m[0][1]) / scale
        x = (m[0][2] + m[2][0]) / scale
        y = (m[1][2] + m[2][1]) / scale
        z = 0.25 * scale
    return (x, y, z, w)


# ---------------------------------------------------------------------------
# Minimal GLB writer
# ---------------------------------------------------------------------------

class GLBWriter:
    def __init__(self):
        self.bin = bytearray()
        self.views = []
        self.accessors = []
        self.meshes = []
        self.nodes = []
        self.materials = []
        self.cameras = []

    def _add_view(self, data, target=None):
        while len(self.bin) % 4 != 0:
            self.bin.append(0)
        offset = len(self.bin)
        self.bin.extend(data)
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(data)}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        return len(self.views) - 1

    def _add_float_accessor(self, values, atype, with_bounds=False):
        count = len(values) // (3 if atype == "VEC3" else 1)
        data = struct.pack("<" + "f" * len(values), *values)
        view = self._add_view(data, target=34962)
        accessor = {
            "bufferView": view,
            "componentType": 5126,
            "count": count,
            "type": atype,
        }
        if with_bounds:
            triples = [values[i:i + 3] for i in range(0, len(values), 3)]
            accessor["min"] = [min(t[i] for t in triples) for i in range(3)]
            accessor["max"] = [max(t[i] for t in triples) for i in range(3)]
        self.accessors.append(accessor)
        return len(self.accessors) - 1

    def add_material(self, name, srgb):
        linear = [srgb_to_linear(c) for c in srgb] + [1.0]
        self.materials.append({
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorFactor": linear,
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
        })
        return len(self.materials) - 1

    def add_mesh(self, name, positions, normals, indices, material):
        pos_flat = [c for p in positions for c in p]
        nrm_flat = [c for n in normals for c in n]
        pos_acc = self._add_float_accessor(pos_flat, "VEC3", with_bounds=True)
        nrm_acc = self._add_float_accessor(nrm_flat, "VEC3")
        # 16-bit indices keep the file small; 32-bit only for huge meshes.
        if len(positions) <= 65535:
            idx_data = struct.pack("<" + "H" * len(indices), *indices)
            idx_component = 5123
        else:
            idx_data = struct.pack("<" + "I" * len(indices), *indices)
            idx_component = 5125
        idx_view = self._add_view(idx_data, target=34963)
        self.accessors.append({
            "bufferView": idx_view,
            "componentType": idx_component,
            "count": len(indices),
            "type": "SCALAR",
        })
        idx_acc = len(self.accessors) - 1
        self.meshes.append({
            "name": name,
            "primitives": [{
                "attributes": {"POSITION": pos_acc, "NORMAL": nrm_acc},
                "indices": idx_acc,
                "material": material,
                "mode": 4,
            }],
        })
        return len(self.meshes) - 1

    def add_node(self, name, mesh=None, camera=None, translation=None,
                 rotation=None, scale=None, children=None):
        node = {"name": name}
        if mesh is not None:
            node["mesh"] = mesh
        if camera is not None:
            node["camera"] = camera
        if translation is not None:
            node["translation"] = list(translation)
        if rotation is not None:
            node["rotation"] = list(rotation)
        if scale is not None:
            node["scale"] = list(scale)
        if children is not None:
            node["children"] = list(children)
        self.nodes.append(node)
        return len(self.nodes) - 1

    def add_camera(self, name, eye, target, yfov_degrees=38.0, aspect=16.0 / 9.0,
                   znear=0.1, zfar=100.0):
        self.cameras.append({
            "name": name,
            "type": "perspective",
            "perspective": {
                "aspectRatio": aspect,
                "yfov": math.radians(yfov_degrees),
                "znear": znear,
                "zfar": zfar,
            },
        })
        return len(self.cameras) - 1

    def write(self, path, scene_name, roots):
        while len(self.bin) % 4 != 0:
            self.bin.append(0)
        document = {
            "asset": {"version": "2.0", "generator": "ToonRenderer tools/generate_sample_glb.py"},
            "scene": 0,
            "scenes": [{"name": scene_name, "nodes": list(roots)}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "accessors": self.accessors,
            "bufferViews": self.views,
            "buffers": [{"byteLength": len(self.bin)}],
        }
        if self.cameras:
            document["cameras"] = self.cameras

        json_bytes = json.dumps(document, separators=(",", ":")).encode("utf-8")
        while len(json_bytes) % 4 != 0:
            json_bytes += b" "

        total = 12 + 8 + len(json_bytes) + 8 + len(self.bin)
        out = bytearray()
        out.extend(b"glTF")
        out.extend(struct.pack("<II", 2, total))
        out.extend(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        out.extend(json_bytes)
        out.extend(struct.pack("<II", len(self.bin), 0x004E4942))
        out.extend(self.bin)

        directory = os.path.dirname(os.path.abspath(path))
        os.makedirs(directory, exist_ok=True)
        with open(path, "wb") as f:
            f.write(out)
        return len(out)


def quat_axis_angle(axis, angle):
    ax, ay, az = _normalize(axis)
    s = math.sin(angle / 2.0)
    return (ax * s, ay * s, az * s, math.cos(angle / 2.0))


def build_sample(path):
    w = GLBWriter()

    # Materials (sRGB colors, converted to linear for glTF).
    m_ground = w.add_material("Ground", (0.46, 0.72, 0.42))
    m_body = w.add_material("Body", (0.93, 0.36, 0.28))
    m_head = w.add_material("Head", (0.98, 0.86, 0.66))
    m_hat = w.add_material("Hat", (0.20, 0.55, 0.72))
    m_eye = w.add_material("Eye", (0.09, 0.08, 0.12))
    m_rock = w.add_material("Rock", (0.55, 0.50, 0.68))

    # Meshes. The eye mesh is shared by both eyes (one mesh, two nodes).
    # Larger parts get more segments; small parts use fewer to keep the file light.
    m_mesh_sphere = w.add_mesh("Sphere", *uv_sphere(segments=24, rings=12), m_body)
    m_mesh_head = w.add_mesh("Head", *uv_sphere(segments=24, rings=12), m_head)
    m_mesh_eye = w.add_mesh("Eye", *uv_sphere(segments=12, rings=6), m_eye)
    m_mesh_ground = w.add_mesh("Ground", *plane(), m_ground)
    m_mesh_cone = w.add_mesh("Cone", *cone(segments=24), m_hat)
    m_mesh_rock = w.add_mesh("Rock", *uv_sphere(segments=16, rings=8), m_rock)

    # Ground.
    ground = w.add_node("Ground", mesh=m_mesh_ground, scale=(6.0, 1.0, 6.0))

    # Character parts (children of "Character").
    body = w.add_node("Body", mesh=m_mesh_sphere, translation=(0.0, 0.78, 0.0),
                      scale=(0.55, 0.68, 0.50))
    head = w.add_node("Head", mesh=m_mesh_head, translation=(0.0, 1.72, 0.0),
                      scale=(0.52, 0.48, 0.50))
    eye_left = w.add_node("Eye.L", mesh=m_mesh_eye, translation=(-0.17, 1.78, 0.455),
                          scale=(0.07, 0.11, 0.05))
    eye_right = w.add_node("Eye.R", mesh=m_mesh_eye, translation=(0.17, 1.78, 0.455),
                           scale=(0.07, 0.11, 0.05))
    hat = w.add_node("Hat", mesh=m_mesh_cone, translation=(0.0, 2.02, 0.0),
                     rotation=quat_axis_angle((0.0, 0.0, 1.0), -0.12),
                     scale=(0.52, 0.72, 0.52))
    arm_left = w.add_node("Arm.L", mesh=m_mesh_sphere, translation=(-0.64, 1.06, 0.06),
                          scale=(0.17, 0.30, 0.17))
    arm_right = w.add_node("Arm.R", mesh=m_mesh_sphere, translation=(0.64, 1.06, 0.06),
                           scale=(0.17, 0.30, 0.17))
    character = w.add_node(
        "Character",
        children=[body, head, eye_left, eye_right, hat, arm_left, arm_right],
    )

    # Rocks.
    rock1 = w.add_node("Rock.1", mesh=m_mesh_rock, translation=(-1.90, 0.14, 0.60),
                       rotation=quat_axis_angle((0.0, 1.0, 0.0), 0.5),
                       scale=(0.42, 0.28, 0.38))
    rock2 = w.add_node("Rock.2", mesh=m_mesh_rock, translation=(-2.45, 0.08, 0.15),
                       rotation=quat_axis_angle((0.0, 1.0, 0.0), 1.3),
                       scale=(0.28, 0.20, 0.26))
    rock3 = w.add_node("Rock.3", mesh=m_mesh_rock, translation=(1.75, 0.12, -0.90),
                       rotation=quat_axis_angle((0.0, 1.0, 0.0), 2.2),
                       scale=(0.34, 0.24, 0.36))

    # Camera: three-quarter front view, 16:9.
    eye = (2.5, 2.2, 5.6)
    target = (0.0, 1.25, 0.0)
    cam_index = w.add_camera("ShotCam", eye, target)
    camera = w.add_node("ShotCam", camera=cam_index, translation=eye,
                        rotation=look_at_quaternion(eye, target))

    return w.write(path, "ToonSample", [ground, character, rock1, rock2, rock3, camera])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="samples/toon_sample.glb")
    args = parser.parse_args()
    size = build_sample(args.out)
    print("Wrote %s (%d bytes)" % (args.out, size))


if __name__ == "__main__":
    main()
