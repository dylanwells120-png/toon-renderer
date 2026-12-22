#!/usr/bin/env python3
"""Builds samples/sakerton_state_a_set01.glb without Blender.

The scene is SAKERTON State A (clean hero dog clay) on Set 01 (Attic Violin
Workshop), laid out from the film's preproduction notes: 24 fps, metric scale
(1 unit = 1 m), shoulder height 0.56 m, nose-to-rump 0.78 m, charcoal saddle,
silver-grey flanks, warm tan eyebrows/cheeks/lower legs, cream chest and
muzzle, heterochromatic eyes (right amber, left ice-blue), floppy right ear,
mustard scarf, leather collar with brass tag. Materials follow
MAT_Sakerton_Clay (roughness 0.62) and the warm practical lighting of the set.

Blender is not available on the Linux machine where this sample was made, so
this script writes the .glb directly. blender/make_sakerton_sample_scene.py
rebuilds the same scene inside Blender on a Mac.

Usage:
    python3 tools/generate_sakerton_sample_glb.py [--out samples/sakerton_state_a_set01.glb]

Only the Python standard library is used.
"""

import argparse
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from generate_sample_glb import (  # noqa: E402
    GLBWriter,
    cone,
    quat_axis_angle,
    srgb_to_linear,
    uv_sphere,
)


def box(sx=1.0, sy=1.0, sz=1.0):
    """Axis-aligned box centred at the origin with flat face normals."""
    hx, hy, hz = sx / 2.0, sy / 2.0, sz / 2.0
    faces = [
        ((0.0, 0.0, 1.0), [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)]),
        ((0.0, 0.0, -1.0), [(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)]),
        ((1.0, 0.0, 0.0), [(hx, -hy, hz), (hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz)]),
        ((-1.0, 0.0, 0.0), [(-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz)]),
        ((0.0, 1.0, 0.0), [(-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz), (-hx, hy, -hz)]),
        ((0.0, -1.0, 0.0), [(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)]),
    ]
    positions = []
    normals = []
    indices = []
    for normal, quad in faces:
        base = len(positions)
        positions.extend(quad)
        normals.extend([normal] * 4)
        indices.extend((base, base + 1, base + 2, base, base + 2, base + 3))
    return positions, normals, indices


def cylinder(radius=1.0, height=1.0, segments=12):
    """Cylinder along +Y with its base at y = 0, smooth sides, flat caps."""
    positions = []
    normals = []
    indices = []
    for s in range(segments):
        t0 = 2.0 * math.pi * s / segments
        t1 = 2.0 * math.pi * (s + 1) / segments
        x0, z0 = radius * math.sin(t0), radius * math.cos(t0)
        x1, z1 = radius * math.sin(t1), radius * math.cos(t1)
        n0 = (math.sin(t0), 0.0, math.cos(t0))
        n1 = (math.sin(t1), 0.0, math.cos(t1))
        base = len(positions)
        positions.extend([(x0, 0.0, z0), (x1, 0.0, z1), (x1, height, z1), (x0, height, z0)])
        normals.extend([n0, n1, n1, n0])
        indices.extend((base, base + 1, base + 2, base, base + 2, base + 3))
    # Top cap.
    center = len(positions)
    positions.append((0.0, height, 0.0))
    normals.append((0.0, 1.0, 0.0))
    ring = len(positions)
    for s in range(segments):
        t = 2.0 * math.pi * s / segments
        positions.append((radius * math.sin(t), height, radius * math.cos(t)))
        normals.append((0.0, 1.0, 0.0))
    for s in range(segments):
        i0 = ring + s
        i1 = ring + (s + 1) % segments
        indices.extend((center, i0, i1))
    # Bottom cap.
    center = len(positions)
    positions.append((0.0, 0.0, 0.0))
    normals.append((0.0, -1.0, 0.0))
    ring = len(positions)
    for s in range(segments):
        t = 2.0 * math.pi * s / segments
        positions.append((radius * math.sin(t), 0.0, radius * math.cos(t)))
        normals.append((0.0, -1.0, 0.0))
    for s in range(segments):
        i0 = ring + s
        i1 = ring + (s + 1) % segments
        indices.extend((center, i1, i0))
    return positions, normals, indices


class SakertonWriter(GLBWriter):
    """GLB writer that also stores clay roughness and emissive glow."""

    def add_material(self, name, srgb, roughness=0.62, emissive=None):
        linear = [srgb_to_linear(c) for c in srgb] + [1.0]
        material = {
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorFactor": linear,
                "metallicFactor": 0.0,
                "roughnessFactor": roughness,
            },
        }
        if emissive is not None:
            material["emissiveFactor"] = [srgb_to_linear(c) for c in emissive]
        self.materials.append(material)
        return len(self.materials) - 1


SHAPES = {
    "sphere": lambda: uv_sphere(segments=12, rings=6),
    "small": lambda: uv_sphere(segments=8, rings=4),
    "tiny": lambda: uv_sphere(segments=6, rings=3),
    "box": lambda: box(),
    "cyl": lambda: cylinder(segments=12),
    "cyl8": lambda: cylinder(segments=8),
    "cone": lambda: cone(segments=8),
}


def build_sample(path):
    w = SakertonWriter()

    # Materials: MAT_Sakerton_Clay is the charcoal clay of the film
    # (roughness 0.62). Eyes are glossy, lamps and windows glow.
    m_clay = w.add_material("MAT_Sakerton_Clay", (0.16, 0.16, 0.18), 0.62)
    m_silver = w.add_material("MAT_Clay_Silver", (0.55, 0.55, 0.58), 0.62)
    m_tan = w.add_material("MAT_Clay_Tan", (0.72, 0.52, 0.32), 0.62)
    m_cream = w.add_material("MAT_Clay_Cream", (0.86, 0.80, 0.68), 0.62)
    m_eye_ice = w.add_material("MAT_Clay_Eye_Ice", (0.62, 0.82, 0.92), 0.08)
    m_eye_amber = w.add_material("MAT_Clay_Eye_Amber", (0.72, 0.42, 0.12), 0.08)
    m_nose = w.add_material("MAT_Clay_Nose", (0.06, 0.06, 0.07), 0.35)
    m_mustard = w.add_material("MAT_Mustard_Knit", (0.71, 0.48, 0.17), 0.85)
    m_leather = w.add_material("MAT_Leather_Collar", (0.22, 0.13, 0.08), 0.50)
    m_brass = w.add_material("MAT_Brass_Tag", (0.80, 0.60, 0.25), 0.35)
    m_walnut = w.add_material("MAT_Wood_Walnut", (0.36, 0.24, 0.15), 0.70)
    m_spruce = w.add_material("MAT_Wood_Spruce", (0.62, 0.38, 0.18), 0.60)
    m_plaster = w.add_material("MAT_Plaster_Wall", (0.72, 0.66, 0.56), 0.85)
    m_timber = w.add_material("MAT_Timber_Dark", (0.25, 0.16, 0.10), 0.75)
    m_iron = w.add_material("MAT_Iron_Stove", (0.12, 0.12, 0.13), 0.55)
    m_rug = w.add_material("MAT_Rug_Woven", (0.45, 0.22, 0.18), 0.90)
    m_lamp = w.add_material("MAT_Lamp_Glow", (1.0, 0.85, 0.60), 0.40, emissive=(1.0, 0.72, 0.38))
    m_skylight = w.add_material("MAT_Skylight_Dusk", (0.55, 0.68, 0.85), 0.30, emissive=(0.55, 0.68, 0.85))
    m_stove_glow = w.add_material("MAT_Stove_Glow", (1.0, 0.45, 0.12), 0.40, emissive=(1.0, 0.45, 0.12))

    # One mesh per (shape, material) pair; nodes share meshes of the same pair.
    mesh_cache = {}

    def mesh_for(shape, material):
        key = (shape, material)
        if key not in mesh_cache:
            positions, normals, indices = SHAPES[shape]()
            mesh_cache[key] = w.add_mesh("%s_%s" % (shape, w.materials[material]["name"]), positions, normals, indices, material)
        return mesh_cache[key]

    def add(name, shape, material, translation=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0), rotation=None, children=None):
        return w.add_node(
            name,
            mesh=mesh_for(shape, material),
            translation=translation,
            rotation=rotation,
            scale=scale,
            children=children,
        )

    def rot(axis, angle):
        return quat_axis_angle(axis, angle)

    # ------------------------------------------------------------------
    # Set 01: Attic Violin Workshop (approx. 5.5 m x 4.5 m x 3.4 m)
    # ------------------------------------------------------------------
    set_parts = [
        add("Floor", "box", m_walnut, translation=(0.0, -0.04, 0.0), scale=(5.5, 0.08, 4.5)),
        add("Wall_Back", "box", m_plaster, translation=(0.0, 1.7, -2.25), scale=(5.5, 3.4, 0.12)),
        add("Wall_Left", "box", m_plaster, translation=(-2.75, 1.7, 0.0), scale=(0.12, 3.4, 4.5)),
        add("Roof_Rafter_1", "box", m_timber, translation=(0.0, 3.2, -1.5), scale=(5.5, 0.14, 0.18)),
        add("Roof_Rafter_2", "box", m_timber, translation=(0.0, 3.2, -0.3), scale=(5.5, 0.14, 0.18)),
        add("Roof_Rafter_3", "box", m_timber, translation=(0.0, 3.2, 0.9), scale=(5.5, 0.14, 0.18)),
        add("Skylight", "box", m_skylight, translation=(-0.9, 3.08, -0.9), scale=(1.4, 0.06, 0.9)),
        add("Workbench_Top", "box", m_walnut, translation=(-1.2, 0.86, -1.6), scale=(2.2, 0.10, 0.9)),
        add("Workbench_Leg_1", "box", m_timber, translation=(-2.2, 0.41, -1.95), scale=(0.10, 0.82, 0.10)),
        add("Workbench_Leg_2", "box", m_timber, translation=(-0.2, 0.41, -1.95), scale=(0.10, 0.82, 0.10)),
        add("Workbench_Leg_3", "box", m_timber, translation=(-2.2, 0.41, -1.25), scale=(0.10, 0.82, 0.10)),
        add("Workbench_Leg_4", "box", m_timber, translation=(-0.2, 0.41, -1.25), scale=(0.10, 0.82, 0.10)),
        add("Stool", "cyl8", m_walnut, translation=(0.55, 0.0, -1.1), scale=(0.22, 0.48, 0.22)),
        add("Violin_1", "box", m_spruce, translation=(-1.9, 1.55, -2.12), scale=(0.20, 0.58, 0.06), rotation=rot((0.0, 0.0, 1.0), 0.08)),
        add("Violin_2", "box", m_spruce, translation=(-1.45, 1.55, -2.12), scale=(0.20, 0.58, 0.06), rotation=rot((0.0, 0.0, 1.0), -0.06)),
        add("Stove", "box", m_iron, translation=(1.9, 0.35, -1.9), scale=(0.55, 0.70, 0.50)),
        add("Stove_Glow", "box", m_stove_glow, translation=(1.9, 0.42, -1.64), scale=(0.30, 0.12, 0.02)),
        add("Rug", "box", m_rug, translation=(0.1, 0.01, 0.1), scale=(1.8, 0.02, 1.2)),
        add("Lamp_Cord", "cyl8", m_iron, translation=(0.2, 2.65, -0.4), scale=(0.012, 0.75, 0.012)),
        add("Lamp_Glow", "small", m_lamp, translation=(0.2, 2.55, -0.4), scale=(0.09, 0.09, 0.09)),
    ]
    set_root = w.add_node("Set01_AtticWorkshop", children=set_parts)

    # ------------------------------------------------------------------
    # Sakerton State A: clean hero dog clay (facing +Z, paws on y = 0)
    # ------------------------------------------------------------------
    # Child nodes inherit their parent's scale, so the group nodes
    # (Sakerton_Group, Head_Group, Tail_Group) stay unscaled and carry no mesh.
    # The stretched body, skull and tail meshes are children that keep the
    # names Sakerton, Head and Tail: the stop-motion animator finds mesh
    # instances by those names. Part sizes are in meters.
    head_parts = [
        add("Muzzle", "small", m_cream, translation=(0.0, -0.02, 0.15), scale=(0.075, 0.065, 0.11)),
        add("Nose", "tiny", m_nose, translation=(0.0, 0.0, 0.255), scale=(0.035, 0.03, 0.03)),
        # Heterochromia: left eye pale ice-blue, right eye warm amber brown.
        add("Eye.L", "tiny", m_eye_ice, translation=(0.065, 0.05, 0.115), scale=(0.028, 0.032, 0.028)),
        add("Eye.R", "tiny", m_eye_amber, translation=(-0.065, 0.05, 0.115), scale=(0.028, 0.032, 0.028)),
        add("Brow.L", "box", m_tan, translation=(0.065, 0.095, 0.10), scale=(0.06, 0.018, 0.03)),
        add("Brow.R", "box", m_tan, translation=(-0.065, 0.095, 0.10), scale=(0.06, 0.018, 0.03)),
        add("Cheek.L", "small", m_tan, translation=(0.085, -0.01, 0.09), scale=(0.05, 0.045, 0.05)),
        add("Cheek.R", "small", m_tan, translation=(-0.085, -0.01, 0.09), scale=(0.05, 0.045, 0.05)),
        # Alert upright left ear; signature slightly floppy right ear.
        add("Ear.L", "cone", m_clay, translation=(0.085, 0.11, 0.0), scale=(0.055, 0.16, 0.055), rotation=rot((0.0, 0.0, 1.0), -0.15)),
        add("Ear.R", "cone", m_tan, translation=(-0.085, 0.10, 0.0), scale=(0.055, 0.15, 0.055), rotation=rot((0.0, 0.0, 1.0), 1.15)),
    ]
    # Head: face parts are placed relative to the skull centre.
    skull = add("Head", "sphere", m_clay, scale=(0.13, 0.12, 0.14))
    head = w.add_node("Head_Group", translation=(0.0, 0.66, 0.36), children=[skull] + head_parts)

    tail_parts = [
        add("Tail_Tip", "small", m_cream, translation=(0.0, 0.08, -0.10), scale=(0.035, 0.035, 0.06)),
    ]
    # Tail: the tip is placed relative to the centre of the tail base.
    tail_base = add("Tail", "small", m_clay, scale=(0.05, 0.05, 0.16))
    tail = w.add_node(
        "Tail_Group",
        translation=(0.0, 0.50, -0.40),
        rotation=rot((1.0, 0.0, 0.0), -0.5),
        children=[tail_base] + tail_parts,
    )

    sakerton_parts = [
        add("Chest", "small", m_cream, translation=(0.0, 0.40, 0.20), scale=(0.17, 0.18, 0.16)),
        add("Flank_L", "small", m_silver, translation=(0.17, 0.38, -0.05), scale=(0.06, 0.13, 0.22)),
        add("Flank_R", "small", m_silver, translation=(-0.17, 0.38, -0.05), scale=(0.06, 0.13, 0.22)),
        add("Neck", "cyl8", m_clay, translation=(0.0, 0.50, 0.22), scale=(0.11, 0.22, 0.11), rotation=rot((1.0, 0.0, 0.0), 0.5)),
        head,
        add("Scarf", "cyl", m_mustard, translation=(0.0, 0.50, 0.30), scale=(0.125, 0.09, 0.125), rotation=rot((1.0, 0.0, 0.0), 0.5)),
        add("Scarf_Tail", "box", m_mustard, translation=(0.10, 0.42, 0.36), scale=(0.09, 0.22, 0.03), rotation=rot((0.0, 0.0, 1.0), 0.15)),
        add("Collar", "cyl", m_leather, translation=(0.0, 0.48, 0.27), scale=(0.115, 0.035, 0.115), rotation=rot((1.0, 0.0, 0.0), 0.5)),
        add("Tag", "box", m_brass, translation=(0.0, 0.42, 0.36), scale=(0.035, 0.045, 0.012)),
        # Legs: warm tan lower legs, cream paws, charcoal upper legs.
        add("Leg_FL", "cyl8", m_tan, translation=(0.12, 0.0, 0.22), scale=(0.045, 0.30, 0.045)),
        add("Leg_FR", "cyl8", m_tan, translation=(-0.12, 0.0, 0.22), scale=(0.045, 0.30, 0.045)),
        add("Leg_BL", "cyl8", m_tan, translation=(0.13, 0.0, -0.28), scale=(0.045, 0.30, 0.045)),
        add("Leg_BR", "cyl8", m_tan, translation=(-0.13, 0.0, -0.28), scale=(0.045, 0.30, 0.045)),
        add("Paw_FL", "small", m_cream, translation=(0.12, 0.035, 0.24), scale=(0.06, 0.035, 0.075)),
        add("Paw_FR", "small", m_cream, translation=(-0.12, 0.035, 0.24), scale=(0.06, 0.035, 0.075)),
        add("Paw_BL", "small", m_cream, translation=(0.13, 0.035, -0.26), scale=(0.06, 0.035, 0.075)),
        add("Paw_BR", "small", m_cream, translation=(-0.13, 0.035, -0.26), scale=(0.06, 0.035, 0.075)),
        tail,
        # Hand-carved chunky clay fur clumps along neck and shoulders.
        add("Fur_Clump_1", "small", m_clay, translation=(0.10, 0.52, 0.12), scale=(0.07, 0.06, 0.08)),
        add("Fur_Clump_2", "small", m_clay, translation=(-0.10, 0.52, 0.12), scale=(0.07, 0.06, 0.08)),
        add("Fur_Clump_3", "small", m_silver, translation=(0.0, 0.54, -0.22), scale=(0.08, 0.06, 0.09)),
    ]
    # The dog's root sits on the floor at the origin, so the parts above are
    # placed at their real heights (paws on y = 0).
    body = add("Sakerton", "sphere", m_clay, translation=(0.0, 0.42, -0.05), scale=(0.20, 0.20, 0.36))
    sakerton = w.add_node("Sakerton_Group", children=[body] + sakerton_parts)

    # Camera: hero three-quarter view, 50 mm look (26 degree vertical FOV), 16:9.
    eye = (1.35, 0.95, 2.35)
    target = (0.0, 0.52, 0.15)
    camera_index = w.add_camera("CAM_Sakerton_Hero", eye, target, yfov_degrees=26.0, znear=0.05, zfar=50.0)
    camera = w.add_node(
        "CAM_Sakerton_Hero",
        camera=camera_index,
        translation=eye,
        rotation=look_at_quaternion(eye, target),
    )

    return w.write(path, "SakertonSet01", [set_root, sakerton, camera])


def look_at_quaternion(eye, target, up=(0.0, 1.0, 0.0)):
    from generate_sample_glb import look_at_quaternion as _look_at

    return _look_at(eye, target, up)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="samples/sakerton_state_a_set01.glb")
    args = parser.parse_args()
    size = build_sample(args.out)
    print("Wrote %s (%d bytes)" % (args.out, size))


if __name__ == "__main__":
    main()
