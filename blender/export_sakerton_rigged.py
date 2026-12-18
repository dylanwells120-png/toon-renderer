"""Export the rigged Sakerton dog from CHR_Sakerton_StateA.blend as a .glb.

Usage:
  /Applications/Blender.app/Contents/MacOS/Blender --background \
      --factory-startup <path/to/CHR_Sakerton_StateA.blend> \
      --python blender/export_sakerton_rigged.py -- <out.glb> [decimate_ratio]

This only reads the .blend file; it never saves it. The character meshes are
joined into one skinned mesh and lightly decimated so CPU skinning stays fast
in ToonRenderer. The armature and skin weights are kept.
"""

import os
import sys

import bpy

argv = sys.argv
if "--" in argv:
    argv = argv[argv.index("--") + 1:]
else:
    argv = []

if not argv:
    raise SystemExit("usage: ... -- <out.glb> [decimate_ratio]")

out_path = os.path.abspath(argv[0])
ratio = float(argv[1]) if len(argv) > 1 else 0.12

armature = bpy.data.objects.get("RIG_Sakerton")
if armature is None:
    for obj in bpy.data.objects:
        if obj.type == "ARMATURE":
            armature = obj
            break
if armature is None:
    raise SystemExit("no armature found")

meshes = [o for o in bpy.data.objects if o.type == "MESH" and o.parent == armature]
if not meshes:
    raise SystemExit("no character meshes found under the armature")
print("CHAR_MESHES", len(meshes), "VERTS", sum(len(o.data.vertices) for o in meshes))

# Join all character meshes into one skinned object.
bpy.ops.object.select_all(action="DESELECT")
for obj in meshes:
    obj.select_set(True)
body = bpy.data.objects.get("Sakerton_Body")
if body is not None and body in meshes:
    bpy.context.view_layer.objects.active = body
else:
    bpy.context.view_layer.objects.active = meshes[0]
bpy.ops.object.join()
joined = bpy.context.active_object
joined.name = "Sakerton_Rigged"
joined.data.name = "Sakerton_Rigged"

# Remove any shape keys so the decimate modifier can apply.
if joined.data.shape_keys is not None:
    bpy.context.view_layer.objects.active = joined
    bpy.ops.object.shape_key_remove(all=True)

if ratio < 0.999:
    decimate = joined.modifiers.new(name="LibraryDecimate", type="DECIMATE")
    decimate.ratio = ratio
    bpy.ops.object.modifier_move_to_index(modifier=decimate.name, index=0)
    bpy.ops.object.modifier_apply(modifier=decimate.name)

print(
    "JOINED",
    joined.name,
    "verts",
    len(joined.data.vertices),
    "polys",
    len(joined.data.polygons),
    "vgroups",
    len(joined.vertex_groups),
    "materials",
    len(joined.data.materials),
)

# Make sure the armature is in its rest position for the export.
armature.data.pose_position = "REST"

bpy.ops.object.select_all(action="DESELECT")
armature.select_set(True)
joined.select_set(True)
bpy.context.view_layer.objects.active = armature

os.makedirs(os.path.dirname(out_path), exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=out_path,
    export_format="GLB",
    use_selection=True,
    export_animations=False,
    export_skins=True,
    export_def_bones=True,
    export_yup=True,
    export_apply=False,
    export_materials="EXPORT",
    export_image_format="NONE",
    export_rest_position_armature=True,
)
print("EXPORTED", out_path, os.path.getsize(out_path))
