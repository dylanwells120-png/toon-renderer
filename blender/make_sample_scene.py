"""Rebuilds the ToonRenderer sample scene inside Blender and exports a .glb.

Run this on the Mac (Blender is not needed on the renderer side):

    /Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \\
        --python blender/make_sample_scene.py -- --out samples/toon_sample_blender.glb

Then load the result in ToonRenderer:

    swift run ToonRenderer --glb samples/toon_sample_blender.glb

The scene has the same parts and layout as tools/generate_sample_glb.py
(which made the bundled samples/toon_sample.glb on a machine without
Blender). This script lets Blender's own glTF 2.0 exporter write the file,
so it also checks the Blender -> ToonRenderer bridge on this Mac.

Blender notes:
  * Coordinates are Blender's (Z up). Blender's glTF exporter converts to
    glTF's Y up, and ToonRenderer loads Y-up glTF, so no extra step is needed.
  * Materials are plain Principled BSDF base colors. Toon bands and outlines
    are added by ToonRenderer, not by Blender.
"""

import argparse
import math
import os
import sys

import bpy
from mathutils import Vector


def srgb_to_linear(c):
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    parser = argparse.ArgumentParser(description="Build and export the ToonRenderer sample scene.")
    parser.add_argument("--out", default="samples/toon_sample_blender.glb")
    return parser.parse_args(argv)


def make_material(name, srgb):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    linear = tuple(srgb_to_linear(c) for c in srgb) + (1.0,)
    principled = None
    for node in material.node_tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            principled = node
            break
    if principled is not None:
        principled.inputs["Base Color"].default_value = linear
        if "Metallic" in principled.inputs:
            principled.inputs["Metallic"].default_value = 0.0
        if "Roughness" in principled.inputs:
            principled.inputs["Roughness"].default_value = 1.0
    material.diffuse_color = linear
    return material


def link_object(obj):
    bpy.context.scene.collection.objects.link(obj)


def add_sphere(name, material, location, scale, rotation=(0.0, 0.0, 0.0), segments=24, rings=12):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=1.0, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    obj.scale = scale
    obj.rotation_euler = rotation
    for poly in obj.data.polygons:
        poly.use_smooth = True
    obj.data.materials.append(material)
    return obj


def add_linked_sphere(name, source, material, location, scale, rotation=(0.0, 0.0, 0.0)):
    obj = bpy.data.objects.new(name, source.data)
    link_object(obj)
    obj.location = location
    obj.scale = scale
    obj.rotation_euler = rotation
    return obj


def add_cone(name, material, base_location, radius, height, tilt_z, segments=24):
    # Create the cone along +Z with its base at the object origin, then lay it
    # along +Y and tilt it around Z. This matches the glTF sample layout.
    bpy.ops.mesh.primitive_cone_add(
        vertices=segments,
        radius1=radius,
        radius2=0.0,
        depth=height,
        location=(0.0, 0.0, 0.0),
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    for vertex in obj.data.vertices:
        vertex.co.z += height / 2.0
    for poly in obj.data.polygons:
        # Keep the flat base cap flat; smooth the side faces.
        poly.use_smooth = abs(poly.normal.z) < 0.99
    obj.rotation_euler = (-math.pi / 2.0, 0.0, tilt_z)
    obj.location = base_location
    obj.data.materials.append(material)
    return obj


def add_ground(name, material, half_size):
    # Plane in the XZ plane (Blender XY plane rotated to lie flat, facing +Y).
    bpy.ops.mesh.primitive_plane_add(size=2.0 * half_size, location=(0.0, 0.0, 0.0))
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    obj.rotation_euler = (math.pi / 2.0, 0.0, 0.0)
    for poly in obj.data.polygons:
        poly.use_smooth = False
    obj.data.materials.append(material)
    return obj


def add_empty(name):
    empty = bpy.data.objects.new(name, None)
    empty.empty_display_size = 0.2
    link_object(empty)
    return empty


def add_camera(name, eye, target, yfov_degrees, znear, zfar):
    camera_data = bpy.data.cameras.new(name)
    camera_data.sensor_fit = "VERTICAL"
    camera_data.angle_y = math.radians(yfov_degrees)
    camera_data.clip_start = znear
    camera_data.clip_end = zfar
    camera = bpy.data.objects.new(name, camera_data)
    link_object(camera)
    camera.location = eye
    direction = Vector(target) - Vector(eye)
    camera.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return camera


def build_scene():
    # Start from a clean scene.
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "ToonSample"
    scene.render.fps = 24
    scene.frame_start = 1
    scene.frame_end = 24
    scene.render.resolution_x = 1920
    scene.render.resolution_y = 1080
    scene.render.resolution_percentage = 100

    # Materials (sRGB colors; stored linear in the Principled BSDF).
    m_ground = make_material("Ground", (0.46, 0.72, 0.42))
    m_body = make_material("Body", (0.93, 0.36, 0.28))
    m_head = make_material("Head", (0.98, 0.86, 0.66))
    m_hat = make_material("Hat", (0.20, 0.55, 0.72))
    m_eye = make_material("Eye", (0.09, 0.08, 0.12))
    m_rock = make_material("Rock", (0.55, 0.50, 0.68))

    # Ground.
    add_ground("Ground", m_ground, half_size=6.0)

    # Character parts, parented to an empty named "Character".
    character = add_empty("Character")
    parts = []
    body = add_sphere("Body", m_body, location=(0.0, 0.78, 0.0), scale=(0.55, 0.68, 0.50))
    parts.append(body)
    parts.append(add_sphere("Head", m_head, location=(0.0, 1.72, 0.0), scale=(0.52, 0.48, 0.50)))
    arm_left = add_linked_sphere("Arm.L", body, m_body, location=(-0.64, 1.06, 0.06), scale=(0.17, 0.30, 0.17))
    arm_right = add_linked_sphere("Arm.R", body, m_body, location=(0.64, 1.06, 0.06), scale=(0.17, 0.30, 0.17))
    parts.extend([arm_left, arm_right])
    eye_left = add_sphere("Eye.L", m_eye, location=(-0.17, 1.78, 0.455), scale=(0.07, 0.11, 0.05), segments=12, rings=6)
    eye_right = add_linked_sphere("Eye.R", eye_left, m_eye, location=(0.17, 1.78, 0.455), scale=(0.07, 0.11, 0.05))
    parts.extend([eye_left, eye_right])
    parts.append(add_cone("Hat", m_hat, base_location=(0.0, 2.02, 0.0), radius=0.52, height=0.72, tilt_z=-0.12))
    for part in parts:
        part.parent = character

    # Rocks: one sphere mesh shared by three objects.
    rock1 = add_sphere(
        "Rock.1", m_rock,
        location=(-1.90, 0.14, 0.60),
        scale=(0.42, 0.28, 0.38),
        rotation=(0.0, 0.5, 0.0),
        segments=16,
        rings=8,
    )
    rock1.data.name = "Rock"
    add_linked_sphere("Rock.2", rock1, m_rock, location=(-2.45, 0.08, 0.15), scale=(0.28, 0.20, 0.26), rotation=(0.0, 1.3, 0.0))
    add_linked_sphere("Rock.3", rock1, m_rock, location=(1.75, 0.12, -0.90), scale=(0.34, 0.24, 0.36), rotation=(0.0, 2.2, 0.0))

    # Camera: three-quarter front view, 16:9.
    camera = add_camera("ShotCam", eye=(2.5, 2.2, 5.6), target=(0.0, 1.25, 0.0), yfov_degrees=38.0, znear=0.1, zfar=100.0)
    scene.camera = camera


def export_glb(out_path):
    directory = os.path.dirname(os.path.abspath(out_path))
    os.makedirs(directory, exist_ok=True)
    options = dict(
        filepath=out_path,
        export_format="GLB",
        export_apply=True,
        export_cameras=True,
        export_yup=True,
        export_materials="EXPORT",
    )
    try:
        bpy.ops.export_scene.gltf(**options)
    except TypeError:
        # Older or newer Blender builds may rename some options.
        bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB", export_cameras=True)
    return os.path.getsize(out_path)


def main():
    args = parse_args()
    build_scene()
    size = export_glb(args.out)
    print("Exported %s (%d bytes)" % (os.path.abspath(args.out), size))


if __name__ == "__main__":
    main()
