"""Rebuilds the SAKERTON State A / Set 01 sample inside Blender and exports a .glb.

Run this on the Mac (Blender is not needed on the renderer side):

    /Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \\
        --python blender/make_sakerton_sample_scene.py -- --out samples/sakerton_state_a_set01_blender.glb

Then load the result in ToonRenderer:

    swift run ToonRenderer --glb samples/sakerton_state_a_set01_blender.glb

The scene matches tools/generate_sakerton_sample_glb.py: SAKERTON State A
(clean hero dog clay) on Set 01 (Attic Violin Workshop), metric scale, 24 fps,
1920x1080. The clay material follows the film's MAT_Sakerton_Clay: Principled
BSDF with roughness 0.62, subsurface weight 0.12, subsurface scale 0.004,
specular IOR level 0.35, and a subtle fingerprint Wave + Noise bump.

Coordinates are glTF's (+Y up, the dog faces +Z), the same numbers as in the
Python generator, so the export must not convert the axes again.
"""

import argparse
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    parser = argparse.ArgumentParser(description="Build and export the SAKERTON sample scene.")
    parser.add_argument("--out", default="samples/sakerton_state_a_set01_blender.glb")
    return parser.parse_args(argv)


def srgb_to_linear(c):
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def make_material(name, srgb, roughness=0.62, emissive=None):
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
            principled.inputs["Roughness"].default_value = roughness
        if name == "MAT_Sakerton_Clay":
            # MAT_Sakerton_Clay from sakerton_blender_pipeline.py.
            if "Subsurface Weight" in principled.inputs:
                principled.inputs["Subsurface Weight"].default_value = 0.12
            if "Subsurface Scale" in principled.inputs:
                principled.inputs["Subsurface Scale"].default_value = 0.004
            if "Specular IOR Level" in principled.inputs:
                principled.inputs["Specular IOR Level"].default_value = 0.35
            nt = material.node_tree
            tex = nt.nodes.new("ShaderNodeTexCoord")
            wave = nt.nodes.new("ShaderNodeTexWave")
            wave.wave_type = "RINGS"
            wave.inputs["Scale"].default_value = 42.0
            wave.inputs["Distortion"].default_value = 6.5
            wave.inputs["Detail"].default_value = 3.0
            bump = nt.nodes.new("ShaderNodeBump")
            bump.inputs["Strength"].default_value = 0.14
            bump.inputs["Distance"].default_value = 0.002
            nt.links.new(tex.outputs["Object"], wave.inputs["Vector"])
            nt.links.new(wave.outputs["Fac"], bump.inputs["Height"])
            nt.links.new(bump.outputs["Normal"], principled.inputs["Normal"])
        if emissive is not None and "Emission Color" in principled.inputs:
            principled.inputs["Emission Color"].default_value = tuple(srgb_to_linear(c) for c in emissive) + (1.0,)
            if "Emission Strength" in principled.inputs:
                principled.inputs["Emission Strength"].default_value = 1.0
    material.diffuse_color = linear
    return material


def link(obj):
    bpy.context.scene.collection.objects.link(obj)


def add_box(name, material, location, scale, rotation=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    obj.scale = scale
    obj.rotation_euler = rotation
    obj.data.materials.append(material)
    return obj


def add_sphere(name, material, location, scale, rotation=(0.0, 0.0, 0.0), segments=12, rings=6):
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


def add_cylinder(name, material, location, scale, rotation=(0.0, 0.0, 0.0), segments=12):
    # Cylinder along +Y with its base at the object origin (matches the glTF sample).
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=1.0, depth=1.0, location=(0.0, 0.0, 0.0))
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    # Turn the mesh itself, so the object's scale and rotation act on +Y.
    obj.data.transform(Matrix.Rotation(-math.pi / 2.0, 4, "X") @ Matrix.Translation((0.0, 0.0, 0.5)))
    obj.scale = scale
    obj.location = location
    obj.rotation_euler = rotation
    obj.data.materials.append(material)
    return obj


def add_cone(name, material, location, scale, rotation=(0.0, 0.0, 0.0), segments=8):
    # Cone along +Y with its base at the object origin (matches the glTF sample).
    bpy.ops.mesh.primitive_cone_add(vertices=segments, radius1=1.0, radius2=0.0, depth=1.0, location=(0.0, 0.0, 0.0))
    obj = bpy.context.active_object
    obj.name = name
    obj.data.name = name
    # Turn the mesh itself, so the object's scale and rotation act on +Y.
    obj.data.transform(Matrix.Rotation(-math.pi / 2.0, 4, "X") @ Matrix.Translation((0.0, 0.0, 0.5)))
    obj.scale = scale
    obj.location = location
    obj.rotation_euler = rotation
    obj.data.materials.append(material)
    return obj


def add_group(name, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0)):
    # Unscaled parent: children inherit scale, so a stretched mesh must never
    # be the parent of other parts.
    group = bpy.data.objects.new(name, None)
    link(group)
    group.location = location
    group.rotation_euler = rotation
    return group


def add_camera(name, eye, target, yfov_degrees, znear, zfar):
    camera_data = bpy.data.cameras.new(name)
    camera_data.sensor_fit = "VERTICAL"
    camera_data.angle_y = math.radians(yfov_degrees)
    camera_data.clip_start = znear
    camera_data.clip_end = zfar
    camera = bpy.data.objects.new(name, camera_data)
    link(camera)
    camera.location = eye
    # Look at the target with +Y up.
    back = (Vector(eye) - Vector(target)).normalized()
    right = Vector((0.0, 1.0, 0.0)).cross(back).normalized()
    camera.rotation_euler = Matrix((right, back.cross(right), back)).transposed().to_euler()
    return camera


def build_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "SakertonSet01"
    scene.render.fps = 24
    scene.frame_start = 1
    scene.frame_end = 24
    scene.render.resolution_x = 1920
    scene.render.resolution_y = 1080
    scene.render.resolution_percentage = 100

    m_clay = make_material("MAT_Sakerton_Clay", (0.16, 0.16, 0.18), 0.62)
    m_silver = make_material("MAT_Clay_Silver", (0.55, 0.55, 0.58), 0.62)
    m_tan = make_material("MAT_Clay_Tan", (0.72, 0.52, 0.32), 0.62)
    m_cream = make_material("MAT_Clay_Cream", (0.86, 0.80, 0.68), 0.62)
    m_eye_ice = make_material("MAT_Clay_Eye_Ice", (0.62, 0.82, 0.92), 0.08)
    m_eye_amber = make_material("MAT_Clay_Eye_Amber", (0.72, 0.42, 0.12), 0.08)
    m_nose = make_material("MAT_Clay_Nose", (0.06, 0.06, 0.07), 0.35)
    m_mustard = make_material("MAT_Mustard_Knit", (0.71, 0.48, 0.17), 0.85)
    m_leather = make_material("MAT_Leather_Collar", (0.22, 0.13, 0.08), 0.50)
    m_brass = make_material("MAT_Brass_Tag", (0.80, 0.60, 0.25), 0.35)
    m_walnut = make_material("MAT_Wood_Walnut", (0.36, 0.24, 0.15), 0.70)
    m_spruce = make_material("MAT_Wood_Spruce", (0.62, 0.38, 0.18), 0.60)
    m_plaster = make_material("MAT_Plaster_Wall", (0.72, 0.66, 0.56), 0.85)
    m_timber = make_material("MAT_Timber_Dark", (0.25, 0.16, 0.10), 0.75)
    m_iron = make_material("MAT_Iron_Stove", (0.12, 0.12, 0.13), 0.55)
    m_rug = make_material("MAT_Rug_Woven", (0.45, 0.22, 0.18), 0.90)
    m_lamp = make_material("MAT_Lamp_Glow", (1.0, 0.85, 0.60), 0.40, emissive=(1.0, 0.72, 0.38))
    m_skylight = make_material("MAT_Skylight_Dusk", (0.55, 0.68, 0.85), 0.30, emissive=(0.55, 0.68, 0.85))
    m_stove_glow = make_material("MAT_Stove_Glow", (1.0, 0.45, 0.12), 0.40, emissive=(1.0, 0.45, 0.12))

    # Set 01: Attic Violin Workshop.
    set_root = bpy.data.objects.new("Set01_AtticWorkshop", None)
    link(set_root)
    set_parts = [
        add_box("Floor", m_walnut, (0.0, -0.04, 0.0), (5.5, 0.08, 4.5)),
        add_box("Wall_Back", m_plaster, (0.0, 1.7, -2.25), (5.5, 3.4, 0.12)),
        add_box("Wall_Left", m_plaster, (-2.75, 1.7, 0.0), (0.12, 3.4, 4.5)),
        add_box("Roof_Rafter_1", m_timber, (0.0, 3.2, -1.5), (5.5, 0.14, 0.18)),
        add_box("Roof_Rafter_2", m_timber, (0.0, 3.2, -0.3), (5.5, 0.14, 0.18)),
        add_box("Roof_Rafter_3", m_timber, (0.0, 3.2, 0.9), (5.5, 0.14, 0.18)),
        add_box("Skylight", m_skylight, (-0.9, 3.08, -0.9), (1.4, 0.06, 0.9)),
        add_box("Workbench_Top", m_walnut, (-1.2, 0.86, -1.6), (2.2, 0.10, 0.9)),
        add_box("Workbench_Leg_1", m_timber, (-2.2, 0.41, -1.95), (0.10, 0.82, 0.10)),
        add_box("Workbench_Leg_2", m_timber, (-0.2, 0.41, -1.95), (0.10, 0.82, 0.10)),
        add_box("Workbench_Leg_3", m_timber, (-2.2, 0.41, -1.25), (0.10, 0.82, 0.10)),
        add_box("Workbench_Leg_4", m_timber, (-0.2, 0.41, -1.25), (0.10, 0.82, 0.10)),
        add_cylinder("Stool", m_walnut, (0.55, 0.0, -1.1), (0.22, 0.48, 0.22), segments=8),
        add_box("Violin_1", m_spruce, (-1.9, 1.55, -2.12), (0.20, 0.58, 0.06), rotation=(0.0, 0.0, 0.08)),
        add_box("Violin_2", m_spruce, (-1.45, 1.55, -2.12), (0.20, 0.58, 0.06), rotation=(0.0, 0.0, -0.06)),
        add_box("Stove", m_iron, (1.9, 0.35, -1.9), (0.55, 0.70, 0.50)),
        add_box("Stove_Glow", m_stove_glow, (1.9, 0.42, -1.64), (0.30, 0.12, 0.02)),
        add_box("Rug", m_rug, (0.1, 0.01, 0.1), (1.8, 0.02, 1.2)),
        add_cylinder("Lamp_Cord", m_iron, (0.2, 2.65, -0.4), (0.012, 0.75, 0.012), segments=8),
        add_sphere("Lamp_Glow", m_lamp, (0.2, 2.55, -0.4), (0.09, 0.09, 0.09), segments=8, rings=4),
    ]
    for part in set_parts:
        part.parent = set_root

    # Sakerton State A. The group nodes are unscaled empties. The stretched
    # body, skull and tail meshes are children named Sakerton, Head and Tail:
    # the stop-motion animator finds mesh instances by those names.
    sakerton = add_group("Sakerton_Group")

    head = add_group("Head_Group", (0.0, 0.66, 0.36))
    head.parent = sakerton
    head_parts = [
        add_sphere("Head", m_clay, (0.0, 0.0, 0.0), (0.13, 0.12, 0.14)),
        add_sphere("Muzzle", m_cream, (0.0, -0.02, 0.15), (0.075, 0.065, 0.11), segments=8, rings=4),
        add_sphere("Nose", m_nose, (0.0, 0.0, 0.255), (0.035, 0.03, 0.03), segments=6, rings=3),
        add_sphere("Eye.L", m_eye_ice, (0.065, 0.05, 0.115), (0.028, 0.032, 0.028), segments=6, rings=3),
        add_sphere("Eye.R", m_eye_amber, (-0.065, 0.05, 0.115), (0.028, 0.032, 0.028), segments=6, rings=3),
        add_box("Brow.L", m_tan, (0.065, 0.095, 0.10), (0.06, 0.018, 0.03)),
        add_box("Brow.R", m_tan, (-0.065, 0.095, 0.10), (0.06, 0.018, 0.03)),
        add_sphere("Cheek.L", m_tan, (0.085, -0.01, 0.09), (0.05, 0.045, 0.05), segments=8, rings=4),
        add_sphere("Cheek.R", m_tan, (-0.085, -0.01, 0.09), (0.05, 0.045, 0.05), segments=8, rings=4),
        add_cone("Ear.L", m_clay, (0.085, 0.11, 0.0), (0.055, 0.16, 0.055), rotation=(0.0, 0.0, -0.15)),
        add_cone("Ear.R", m_tan, (-0.085, 0.10, 0.0), (0.055, 0.15, 0.055), rotation=(0.0, 0.0, 1.15)),
    ]
    for part in head_parts:
        part.parent = head

    tail = add_group("Tail_Group", (0.0, 0.50, -0.40), rotation=(-0.5, 0.0, 0.0))
    tail.parent = sakerton
    for part in [
        add_sphere("Tail", m_clay, (0.0, 0.0, 0.0), (0.05, 0.05, 0.16), segments=8, rings=4),
        add_sphere("Tail_Tip", m_cream, (0.0, 0.08, -0.10), (0.035, 0.035, 0.06), segments=8, rings=4),
    ]:
        part.parent = tail

    sakerton_parts = [
        add_sphere("Sakerton", m_clay, (0.0, 0.42, -0.05), (0.20, 0.20, 0.36)),
        add_sphere("Chest", m_cream, (0.0, 0.40, 0.20), (0.17, 0.18, 0.16), segments=8, rings=4),
        add_sphere("Flank_L", m_silver, (0.17, 0.38, -0.05), (0.06, 0.13, 0.22), segments=8, rings=4),
        add_sphere("Flank_R", m_silver, (-0.17, 0.38, -0.05), (0.06, 0.13, 0.22), segments=8, rings=4),
        add_cylinder("Neck", m_clay, (0.0, 0.50, 0.22), (0.11, 0.22, 0.11), rotation=(0.5, 0.0, 0.0), segments=8),
        add_cylinder("Scarf", m_mustard, (0.0, 0.50, 0.30), (0.125, 0.09, 0.125), rotation=(0.5, 0.0, 0.0)),
        add_box("Scarf_Tail", m_mustard, (0.10, 0.42, 0.36), (0.09, 0.22, 0.03), rotation=(0.0, 0.0, 0.15)),
        add_cylinder("Collar", m_leather, (0.0, 0.48, 0.27), (0.115, 0.035, 0.115), rotation=(0.5, 0.0, 0.0)),
        add_box("Tag", m_brass, (0.0, 0.42, 0.36), (0.035, 0.045, 0.012)),
        add_cylinder("Leg_FL", m_tan, (0.12, 0.0, 0.22), (0.045, 0.30, 0.045), segments=8),
        add_cylinder("Leg_FR", m_tan, (-0.12, 0.0, 0.22), (0.045, 0.30, 0.045), segments=8),
        add_cylinder("Leg_BL", m_tan, (0.13, 0.0, -0.28), (0.045, 0.30, 0.045), segments=8),
        add_cylinder("Leg_BR", m_tan, (-0.13, 0.0, -0.28), (0.045, 0.30, 0.045), segments=8),
        add_sphere("Paw_FL", m_cream, (0.12, 0.035, 0.24), (0.06, 0.035, 0.075), segments=8, rings=4),
        add_sphere("Paw_FR", m_cream, (-0.12, 0.035, 0.24), (0.06, 0.035, 0.075), segments=8, rings=4),
        add_sphere("Paw_BL", m_cream, (0.13, 0.035, -0.26), (0.06, 0.035, 0.075), segments=8, rings=4),
        add_sphere("Paw_BR", m_cream, (-0.13, 0.035, -0.26), (0.06, 0.035, 0.075), segments=8, rings=4),
        add_sphere("Fur_Clump_1", m_clay, (0.10, 0.52, 0.12), (0.07, 0.06, 0.08), segments=8, rings=4),
        add_sphere("Fur_Clump_2", m_clay, (-0.10, 0.52, 0.12), (0.07, 0.06, 0.08), segments=8, rings=4),
        add_sphere("Fur_Clump_3", m_silver, (0.0, 0.54, -0.22), (0.08, 0.06, 0.09), segments=8, rings=4),
    ]
    for part in sakerton_parts:
        part.parent = sakerton

    camera = add_camera("CAM_Sakerton_Hero", eye=(1.35, 0.95, 2.35), target=(0.0, 0.52, 0.15), yfov_degrees=26.0, znear=0.05, zfar=50.0)
    scene.camera = camera


def export_glb(out_path):
    directory = os.path.dirname(os.path.abspath(out_path))
    os.makedirs(directory, exist_ok=True)
    options = dict(
        filepath=out_path,
        export_format="GLB",
        export_apply=True,
        export_cameras=True,
        export_yup=False,  # the scene is already +Y up
        export_materials="EXPORT",
    )
    try:
        bpy.ops.export_scene.gltf(**options)
    except TypeError:
        bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB", export_cameras=True, export_yup=False)
    return os.path.getsize(out_path)


def main():
    args = parse_args()
    build_scene()
    size = export_glb(args.out)
    print("Exported %s (%d bytes)" % (os.path.abspath(args.out), size))


if __name__ == "__main__":
    main()
