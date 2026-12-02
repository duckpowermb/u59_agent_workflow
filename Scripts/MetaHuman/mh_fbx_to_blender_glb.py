"""
Headless: MetaHuman body-tracker FBX -> Blender-fixed rig -> "Blender" GLB.

What it does (one command, no UI):
  1. starts a temporary scene at the source frame rate (default 25)
  2. imports the FBX with automatic bone orientation (fixes the SMPL-FN +Y bone axes)
  3. tags the armature as Blender-targeted and exports <clip>_blender.glb
  4. writes <clip>_blender.json with the import recipe (Bone Dir = Temperance, 25 fps)

Import in Blender:
  File -> Import -> glTF 2.0, Bone Dir = "Temperance (average)".
  (Bone Dir = "Blender" guesses wrong bone lengths for this rig.)

Usage:
  blender -b --python mh_fbx_to_blender_glb.py -- <fbx-or-dir> [more...] [--fps 25]
"""

import bpy
import os
import sys
import json
import glob


def convert(fbx_path, fps=25):
    fbx_path = os.path.abspath(fbx_path)
    if not os.path.isfile(fbx_path):
        raise FileNotFoundError(fbx_path)
    out_dir = os.path.dirname(fbx_path)
    stem = os.path.splitext(os.path.basename(fbx_path))[0]
    glb_path = os.path.join(out_dir, stem + "_blender.glb")
    json_path = os.path.join(out_dir, stem + "_blender.json")

    base_scene = bpy.context.window.scene
    before_obj = set(bpy.data.objects)
    before_act = set(bpy.data.actions)
    before_mesh = set(bpy.data.meshes)
    before_arm = set(bpy.data.armatures)
    before_scenes = set(bpy.data.scenes)

    temp = bpy.data.scenes.new("MH_BLENDER_EXPORT")
    temp.render.fps = int(fps)
    temp.render.fps_base = 1.0
    bpy.context.window.scene = temp
    try:
        bpy.ops.import_scene.fbx(
            filepath=fbx_path,
            axis_forward='-Y',
            axis_up='Z',
            automatic_bone_orientation=True,
            use_anim=True,
        )
        arm = next((o for o in temp.objects if o.type == 'ARMATURE'), None)
        if arm is None:
            raise RuntimeError("No armature imported from " + fbx_path)
        arm_name = arm.name

        arm["blender_target"] = "blender"
        arm["blender_import_bone_dir"] = "TEMPERANCE"
        arm["source_fbx"] = os.path.basename(fbx_path)
        arm["source_fps"] = int(fps)

        for o in temp.objects:
            o.select_set(False)
        arm.select_set(True)
        bpy.context.view_layer.objects.active = arm
        bpy.ops.export_scene.gltf(
            filepath=glb_path,
            export_format='GLB',
            use_selection=True,
            export_animations=True,
            export_animation_mode='ACTIVE_ACTIONS',
            export_skins=True,
            use_active_scene=True,
            export_extras=True,
        )
    finally:
        bpy.context.window.scene = base_scene
        for o in [o for o in bpy.data.objects if o not in before_obj]:
            bpy.data.objects.remove(o, do_unlink=True)
        for a in [a for a in bpy.data.actions if a not in before_act]:
            bpy.data.actions.remove(a)
        for m in [m for m in bpy.data.meshes if m not in before_mesh]:
            bpy.data.meshes.remove(m)
        for a in [a for a in bpy.data.armatures if a not in before_arm]:
            bpy.data.armatures.remove(a)
        for s in [s for s in bpy.data.scenes if s not in before_scenes]:
            bpy.data.scenes.remove(s)

    if not os.path.isfile(glb_path):
        raise RuntimeError("GLB was not written: " + glb_path)

    manifest = {
        "target": "blender",
        "kind": "metahuman-body-animation",
        "source_fbx": os.path.basename(fbx_path),
        "glb": os.path.basename(glb_path),
        "fps": int(fps),
        "armature": arm_name,
        "import": {
            "operator": "bpy.ops.import_scene.gltf",
            "bone_heuristic": "TEMPERANCE",
            "note": "File > Import > glTF 2.0; set Bone Dir = Temperance (average) and scene FPS = source fps.",
        },
    }
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    return glb_path


def _collect_args(argv):
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    fps = 25
    paths = []
    i = 0
    while i < len(args):
        if args[i] == "--fps" and i + 1 < len(args):
            fps = int(args[i + 1])
            i += 2
            continue
        paths.append(args[i])
        i += 1
    files = []
    for p in paths:
        if os.path.isdir(p):
            files.extend(sorted(glob.glob(os.path.join(p, "*.fbx"))))
        else:
            files.append(p)
    return files, fps


if __name__ == "__main__":
    files, fps = _collect_args(sys.argv)
    if not files:
        print("usage: blender -b --python mh_fbx_to_blender_glb.py -- <fbx-or-dir> [...] [--fps 25]")
    else:
        for p in files:
            out = convert(p, fps)
            print("BLENDER_GLB " + out)
