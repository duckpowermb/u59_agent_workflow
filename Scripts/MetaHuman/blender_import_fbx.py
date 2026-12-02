"""
Blender import helper for MetaHuman body-tracker FBX exports (SMPL-FN skeleton).

Why this exists
---------------
Unreal exports the SMPL-FN skeleton with its native bone orientations (bones point +Y in
skeleton space). Blender's default FBX import keeps those axes, so every bone's rest/local
rotation looks ~90 deg off and the bone chains do not follow the joints (spine bones point
forward instead of up). The animation itself is correct; only the bone axes/display are odd.

Importing with `automatic_bone_orientation=True` rebuilds each bone so its Y axis follows
the joint chain (pelvis -> spine -> neck, thigh -> calf -> foot). World-space animation is
unchanged (same joint positions/quaternions), but the rig is editable/retargetable and the
local rotations look normal.

Usage
-----
Inside Blender's Text Editor (data is disposable):
    exec(open(r"E:\\store\\APP\\u59_bp_agent_pg\\Scripts\\MetaHuman\\blender_import_fbx.py").read())
    import_mh_fbx(r"E:\\store\\APP\\u59_bp_agent_pg\\Saved\\MetaHumanExports\\AS_dance_p1.fbx")

Or headless:
    blender --background --python blender_import_fbx.py -- <clip.fbx> [clip2.fbx ...]
"""

import bpy
import os


def import_mh_fbx(path, frame_start=None):
    """Import one MetaHuman body-tracker FBX with usable bone orientations.

    Returns the imported armature object (or None).
    """
    path = os.path.abspath(path)
    if not os.path.isfile(path):
        raise FileNotFoundError(path)

    before = set(bpy.data.objects)
    bpy.ops.import_scene.fbx(
        filepath=path,
        axis_forward='-Y',
        axis_up='Z',
        automatic_bone_orientation=True,
        use_anim=True,
    )
    new_objects = [o for o in bpy.data.objects if o not in before]
    arm = next((o for o in new_objects if o.type == 'ARMATURE'), None)

    for o in new_objects:
        o.select_set(False)
    if arm:
        arm.data.display_type = 'OCTAHEDRAL'
        arm.show_in_front = True
        for pb in arm.pose.bones:
            pb.rotation_mode = 'QUATERNION'
        if frame_start is not None and arm.animation_data and arm.animation_data.action:
            arm.animation_data.action.frame_start = frame_start
        bpy.context.view_layer.objects.active = arm
        arm.select_set(True)
    return arm


def import_mh_clips(paths):
    """Import several clips; each armature is named after its FBX file."""
    arms = []
    for p in paths:
        arm = import_mh_fbx(p)
        if arm:
            arm.name = os.path.splitext(os.path.basename(p))[0]
            arms.append(arm)
    return arms


if __name__ == "__main__":
    import sys
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for p in args:
        import_mh_fbx(p)
