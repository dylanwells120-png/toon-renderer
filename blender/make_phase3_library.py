"""Build the Phase 3 sample prop library with Blender.

Run with:
  /Applications/Blender.app/Contents/MacOS/Blender --background \
      --python blender/make_phase3_library.py

Creates:
  library/clay_lamp.glb    - a small clay lamp prop
  library/wooden_crate.glb - a small wooden crate prop
  library/paint_tin.glb    - a small paint tin prop
  library/clay_apple.glb   - a small clay apple prop

All geometry is made in Blender and exported as .glb; ToonRenderer only
imports and animates these files.
"""

import math
import os

import bpy

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIBRARY = os.path.join(ROOT, "library")
os.makedirs(LIBRARY, exist_ok=True)


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name, color, roughness=0.7):
    material = bpy.data.materials.new(name=name)
    material.use_nodes = True
    bsdf = material.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
        bsdf.inputs["Roughness"].default_value = roughness
    return material


def assign_material(obj, material):
    obj.data.materials.clear()
    obj.data.materials.append(material)


def apply_transform(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def smooth(obj):
    for polygon in obj.data.polygons:
        polygon.use_smooth = True


def export_glb(filename, objects):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objects:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    path = os.path.join(LIBRARY, filename)
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        use_selection=True,
        export_animations=False,
        export_skins=True,
        export_yup=True,
        export_apply=False,
    )
    print("EXPORTED", path)


def make_lamp():
    reset_scene()
    clay = make_material("ClayLampTeal", (0.16, 0.34, 0.36), 0.62)
    shade = make_material("ClayLampShade", (0.78, 0.52, 0.24), 0.6)

    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.18, depth=0.06, location=(0, 0, 0.03))
    base = bpy.context.active_object
    base.name = "LampBase"

    bpy.ops.mesh.primitive_cylinder_add(vertices=14, radius=0.035, depth=0.55, location=(0, 0, 0.33))
    stem = bpy.context.active_object
    stem.name = "LampStem"

    bpy.ops.mesh.primitive_cone_add(vertices=20, radius1=0.26, radius2=0.12, depth=0.24, location=(0, 0, 0.68))
    top = bpy.context.active_object
    top.name = "LampShade"

    assign_material(base, clay)
    assign_material(stem, clay)
    assign_material(top, shade)

    for obj in (base, stem, top):
        apply_transform(obj)
        smooth(obj)

    bpy.ops.object.select_all(action="DESELECT")
    for obj in (base, stem, top):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = base
    bpy.ops.object.join()
    lamp = bpy.context.active_object
    lamp.name = "ClayLamp"
    export_glb("clay_lamp.glb", [lamp])


def make_crate():
    reset_scene()
    wood = make_material("WoodCrate", (0.36, 0.22, 0.12), 0.68)

    bpy.ops.mesh.primitive_cube_add(size=0.5, location=(0, 0, 0.25))
    body = bpy.context.active_object
    body.name = "WoodenCrate"
    body.scale = (1.0, 1.0, 0.9)
    apply_transform(body)
    assign_material(body, wood)

    rails = []
    for z in (0.06, 0.44):
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, z))
        rail = bpy.context.active_object
        rail.name = "Rail"
        rail.scale = (0.54, 0.54, 0.06)
        apply_transform(rail)
        assign_material(rail, wood)
        rails.append(rail)

    bpy.ops.object.select_all(action="DESELECT")
    for obj in [body] + rails:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    crate = bpy.context.active_object
    crate.name = "WoodenCrate"
    export_glb("wooden_crate.glb", [crate])


def make_paint_tin():
    reset_scene()
    tin = make_material("PaintTinRed", (0.55, 0.12, 0.10), 0.6)
    lid = make_material("PaintTinLid", (0.72, 0.68, 0.60), 0.55)

    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.18, depth=0.26, location=(0, 0, 0.13))
    body = bpy.context.active_object
    body.name = "PaintTin"
    assign_material(body, tin)

    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.19, depth=0.04, location=(0, 0, 0.28))
    top = bpy.context.active_object
    top.name = "PaintTinLid"
    assign_material(top, lid)

    for obj in (body, top):
        apply_transform(obj)
        smooth(obj)

    bpy.ops.object.select_all(action="DESELECT")
    for obj in (body, top):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    result = bpy.context.active_object
    result.name = "PaintTin"
    export_glb("paint_tin.glb", [result])


def make_apple():
    reset_scene()
    red = make_material("ClayAppleRed", (0.62, 0.13, 0.10), 0.58)
    stem_mat = make_material("ClayAppleStem", (0.24, 0.16, 0.09), 0.7)

    bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=14, radius=0.17, location=(0, 0, 0.16))
    apple = bpy.context.active_object
    apple.name = "ClayApple"
    apple.scale = (1.0, 1.0, 0.9)
    apply_transform(apple)
    assign_material(apple, red)
    smooth(apple)

    bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=0.014, depth=0.11, location=(0, 0, 0.33))
    stem = bpy.context.active_object
    stem.name = "Stem"
    stem.rotation_euler = (0.25, 0.1, 0)
    apply_transform(stem)
    assign_material(stem, stem_mat)

    bpy.ops.object.select_all(action="DESELECT")
    for obj in (apple, stem):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = apple
    bpy.ops.object.join()
    result = bpy.context.active_object
    result.name = "ClayApple"
    export_glb("clay_apple.glb", [result])


if __name__ == "__main__":
    make_lamp()
    make_crate()
    make_paint_tin()
    make_apple()
    print("DONE library at", LIBRARY)
