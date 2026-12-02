# MetaHuman Video → Animation → FBX

Status: **verified end-to-end on UE 5.9** (face + body). Last run: 2026-11-30.

This document is the operator manual for turning a single-camera video into a skeletal animation
sequence and an FBX file, using MetaHuman Animator through Unreal MCP.

## 1. Prerequisites

| Item | Value |
|---|---|
| Engine | `E:\CACHE_DIR\epic_fab\UE_5.9` |
| Project | `E:\store\APP\u59_bp_agent_pg\u59_bp_agent_pg.uproject` |
| Editor MCP | `http://127.0.0.1:8010/mcp` (started with the editor) |
| Plugins | `MetaHuman`, `MetaHumanAnimatorToolset`, `CaptureManagerToolset`, `MetaHumanBodyTracker` |
| Body tracker | Fab plugin `MetaHuman Animator Markerless Motion Capture` (Epic, free), installed under `Plugins/Engine/Plugins/Marketplace/MetaHumanBodyTracker_5.9` (~5.3 GB models) |
| Scripts | `Scripts/MetaHuman/video_to_motion.ps1`, `Scripts/MetaHuman/mcp_client.ps1` |

The script only needs the editor running; it talks HTTP directly and does not require a Kilo restart.

## 2. Data flow

```mermaid
flowchart LR
  A[video file<br/>mp4/mov] --> B[IngestMonoVideo<br/>CaptureManager]
  B --> C[FootageCaptureData<br/>/Game/CaptureManager/Imports/...]
  C --> D[InspectFootageForPerformance<br/>views, fps, frame range, capability flags]
  D --> E[GenerateAnimationFromFootage<br/>MonoFootage + Face + BodyTracking]
  E --> F[UMetaHumanPerformance<br/>/Game/MetaHuman/Performances/PERF_*]
  F --> G[ExportPerformanceAnimationSequence<br/>UAnimSequence]
  G --> H[FBX<br/>AnimSequenceExporterFBX]
  G --> I[SK_ companion mesh<br/>body exports only]
  H --> J[Blender GLB<br/>headless + manifest]
```

## 3. One-command usage

```powershell
# face + body (requires MetaHumanBodyTracker)
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4"

# output names are derived from the file name; override when re-running
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4" `
  -Slate walk_02 -PerformanceName PERF_walk_02 -AnimName AS_walk_02

# retarget body onto a game rig
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4" `
  -TargetSkeletonOrMesh "/Game/Characters/Mannequins/Meshes/SKM_Manny" `
  -BodyRetargeter "/Game/Retarget/RTG_SMPLFN_to_Manny"

# reuse an already ingested footage asset (no re-import)
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4" `
  -FootageAsset "/Game/CaptureManager/Imports/walk_1/CD_walk_1.CD_walk_1"

# face-only fallback (skips body; FBX will fail without a compatible preview mesh)
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\face.mp4" -AllowFaceOnly -SkipFbx
```

Every run that produces an FBX also runs the headless Blender GLB step and writes
`<AnimName>_blender.glb` + `<AnimName>_blender.json` next to the FBX. Skip it with `-SkipBlenderGlb`
(e.g. Blender not installed); Blender is auto-detected, or pass `-BlenderExe`.

The script prints progress lines and ends with a JSON summary:

```json
{
  "source": "D:\\clips\\walk.mp4",
  "footage": "/Game/CaptureManager/Imports/walk_1/CD_walk_1.CD_walk_1",
  "performance": "/Game/MetaHuman/Performances/PERF_walk.PERF_walk",
  "animationSequence": "/Game/Animations/AS_walk.AS_walk",
  "fbx": "E:\\store\\APP\\u59_bp_agent_pg\\Saved\\MetaHumanExports\\AS_walk.fbx",
  "blenderGlb": "E:\\store\\APP\\u59_bp_agent_pg\\Saved\\MetaHumanExports\\AS_walk_blender.glb",
  "bodySolveAvailable": true,
  "bodyExported": true,
  "faceExported": true,
  "frames": 99,
  "solveSeconds": 714.2
}
```

## 4. Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `-VideoPath` | required | Video file (mp4/mov/…) or any file Capture Manager accepts. **Not** an image-sequence folder. |
| `-Slate` | file name | Take name; drives default asset names and the media folder name. |
| `-TakeNumber` | 1 | Take number used in the import folder. |
| `-FootageAsset` | empty | Reuse an existing `FootageCaptureData` instead of ingesting. |
| `-PerformanceFolder` | `/Game/MetaHuman/Performances` | Content folder for the `UMetaHumanPerformance`. |
| `-PerformanceName` | `PERF_<Slate>` | Performance asset name. Must not already exist. |
| `-AnimFolder` | `/Game/Animations` | Content folder for the `UAnimSequence`. |
| `-AnimName` | `AS_<Slate>` | AnimSequence name. Must not already exist. |
| `-TargetSkeletonOrMesh` | empty | Skeleton or SkeletalMesh to bind the sequence to (SkeletalMesh required with body export). |
| `-BodyRetargeter` | empty | IK Retargeter for body export onto the target. Empty = body tracker's standard retargeter. |
| `-FbxPath` | `Saved/MetaHumanExports/<AnimName>.fbx` | Output FBX path. |
| `-McpUrl` | `http://127.0.0.1:8010/mcp` | Editor MCP endpoint. |
| `-BlenderExe` | auto-detected | Blender executable for the GLB step. |
| `-SkipBlenderGlb` | off | Skip the headless Blender GLB conversion. |
| `-WaitSeconds` | 300 | Wait for the editor's MCP endpoint (and a responsive game thread) before starting. |
| `-AllowFaceOnly` | off | Continue when `bBodySolveAvailable=false` (body export disabled). |
| `-SkipFbx` | off | Stop after the AnimSequence export. |

## 5. What the MCP calls are

These are the exact toolset/tool names and argument shapes used by the script. Useful when driving the
pipeline manually or from Python (`PythonScriptingTools.execute_python` + `await call_tool(...)`).

1. `CaptureManagerToolset.CaptureManagerIngestTools.IngestMonoVideo`
   ```json
   { "videoFilePath": "D:/clips/walk.mp4", "audioFilePath": "", "slate": "walk", "takeNumber": 1 }
   ```
   Returns `captureDataAssetPath.refPath`. Import copies media to
   `%LOCALAPPDATA%\CaptureManager\Media\u59_bp_agent_pg\MonoVideo\<slate>_<take>\`.

2. `MetaHumanAnimatorToolset.MetaHumanAnimatorPerformanceTools.InspectFootageForPerformance`
   ```json
   { "footage": { "refPath": "/Game/CaptureManager/Imports/walk_1/CD_walk_1.CD_walk_1" } }
   ```
   Returns `views`, `frameRate`, `frameRange`, `frameCount`, and the capability flags
   `bFaceSolveAvailable` / `bBodySolveAvailable` / `bDepthSolveAvailable`.

3. `MetaHumanAnimatorToolset.MetaHumanAnimatorPerformanceTools.GenerateAnimationFromFootage`
   ```json
   {
     "footage": { "refPath": "..." },
     "params": {
       "inputType": "MonoFootage",
       "cameraIndex": 0,
       "processingFrameRange": { "startFrame": 0, "endFrame": 100 },
       "enableOptions": ["BodyTracking"]
     },
     "outputLocation": { "assetPath": "/Game/MetaHuman/Performances", "assetName": "PERF_walk" }
   }
   ```
   Returns `bSucceeded`, `performanceAssetPath.refPath`, `diagnostics.framesWithAnimationData`,
   `diagnostics.framesWithBodyAnimationData`, `totalDurationSeconds`. `FaceTracking` is on by default;
   `BodyTracking` must be requested explicitly.

4. `MetaHumanAnimatorToolset.MetaHumanAnimatorExportTools.ExportPerformanceAnimationSequence`
   ```json
   {
     "performance": { "refPath": "..." },
     "options": {
       "assetPath": "/Game/Animations",
       "assetName": "AS_walk",
       "exportRange": "ProcessingRange",
       "bExportFace": true,
       "bExportBody": true
     }
   }
   ```
   Returns `animationSequencePath`, `exportedFrameCount`, `bFaceExported`, `bBodyExported`.
   With `bExportBody`, a body export onto the performer skeleton also creates `SK_<AnimName>`.

5. FBX: Python (`editor_toolset.toolsets.python_scripting.PythonScriptingTools.execute_python`).
   The script loads the AnimSequence, resolves a **preview skeletal mesh** (explicit target, else a
   `SkeletalMesh` in the animation folder, else anywhere under `/Game` whose skeleton matches), assigns
   it with `set_preview_skeletal_mesh`, then runs `AssetExportTask` with `AnimSequenceExporterFBX` and
   waits for the file to appear.

## 6. Capability check (do this first)

```powershell
. .\Scripts\MetaHuman\mcp_client.ps1
$s = New-UeMcpSession
Invoke-UeMcp -Session $s `
  -Toolset "MetaHumanAnimatorToolset.MetaHumanAnimatorPerformanceTools" `
  -Tool "InspectFootageForPerformance" `
  -ToolArgs @{ footage = @{ refPath = "/Game/CaptureManager/Imports/mh_face_cli_1/CD_mh_face_cli_1.CD_mh_face_cli_1" } }
```

- `bBodySolveAvailable = false` → install/enable the MetaHuman Animator Markerless Motion Capture
  plugin, restart the editor, check again.
- `bFaceSolveAvailable = true` → face animation works without any extra plugin.

## 7. Outputs and validation

- AnimSequence: `/Game/Animations/AS_<slate>`.
- Body companion mesh: `/Game/Animations/SK_<slate>` (skeleton `SKEL_SMPLFN` by default).
- FBX: `Saved/MetaHumanExports/AS_<slate>.fbx`. A healthy file starts with `Kaydara FBX Binary` and
  contains `AnimStack`; the verified 100-frame example is 1.02 MB.
- Blender GLB: `Saved/MetaHumanExports/AS_<slate>_blender.glb` + `_blender.json` (import manifest).
- FBX export fails with `Cannot export animation sequence [...]: the preview mesh is not set` if no
  compatible mesh can be resolved — pass `-TargetSkeletonOrMesh`.

## 8. Cost / time expectations

Measured on this machine (Wi-Fi, ~4 MB/s WAN):

- Ingest: seconds for a 100-frame clip.
- Face solve: ~5–10 s for 100 frames.
- Body solve: ~7 s/frame → **~12 min for 100 frames**; a 10 s 30 fps clip takes ~35 min.
- FBX: < 1 s after the AnimSequence exists.
- Blender GLB: ~5–10 s headless (conversion of one 100-frame clip).
- Disk: body tracker models ~5.3 GB; Capture Manager media is copied under `%LOCALAPPDATA%`.

## 9. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Body tracking is not available (bBodySolveAvailable=false)` | Body tracker plugin missing/disabled. Install the Fab plugin, enable `MetaHumanBodyTracker`, restart. |
| `Tool error: ... running a slow task` | Asset import/validation holds the editor lock. The client retries 40× every 5 s; wait it out. |
| `AssetExists` on export | Names are never overwritten. Change `-Slate` / `-PerformanceName` / `-AnimName`. |
| Ingest rejects a folder | `IngestMonoVideo` takes a video file. Encode an image sequence first: `ffmpeg -framerate 30 -start_number 0 -i %04d.png -c:v libx264 -pix_fmt yuv420p out.mp4`. |
| FBX missing / preview mesh warning | No compatible SkeletalMesh. Body exports create `SK_*`; face-only has no face mesh in this install — pass a target mesh or skip FBX. |
| MCP connection refused | Editor not running, or port changed. Check `Get-NetTCPConnection -LocalPort 8010`; do not use 8000 (godot-ai). |
| Body animation looks wrong for a face close-up | Markerless body tracking expects the full body in frame. Use full-body footage. |
| `unreal_*` tools missing in Kilo | Kilo caches MCP clients per session; restart Kilo after port/config changes. |

## 10. Blender import (bone rotations look ~90° off)

The FBX is correct: it is Z-up and keeps the SMPL-FN skeleton's native bone axes (bones point
+Y in skeleton space). Blender's default FBX import preserves those axes, so every bone's
rest/local rotation looks ~90° off and the spine bones point forward instead of up — the
animation itself is fine (world-space joint positions are identical).

Import with automatic bone orientation instead, using
`Scripts/MetaHuman/blender_import_fbx.py`:

```python
exec(open(r"E:\store\APP\u59_bp_agent_pg\Scripts\MetaHuman\blender_import_fbx.py").read())
import_mh_fbx(r"E:\store\APP\u59_bp_agent_pg\Saved\MetaHumanExports\AS_dance_p1.fbx")
```

This rebuilds each bone so its Y axis follows the joint chain (pelvis → spine → neck,
thigh → calf → foot) without changing the animation. Verified: bone tails follow the joints
and the frame-1 pelvis world transform is unchanged. The armature keeps a 0.01 object scale
(FBX cm → m); that is normal, do not apply it to animated location keys.

### Option B: Blender-specific GLB (headless conversion)

`video_to_motion.ps1` runs this automatically after the FBX. To run it standalone, convert headlessly
(no interactive Blender; the bones are reoriented during export):

```powershell
& "C:\Program Files\Blender Foundation\Blender 5.3\blender.exe" -b `
  --python "E:\store\APP\u59_bp_agent_pg\Scripts\MetaHuman\mh_fbx_to_blender_glb.py" -- `
  "E:\store\APP\u59_bp_agent_pg\Saved\MetaHumanExports\AS_dance_p1.fbx" --fps 25
```

The script accepts several FBX files or a folder. Outputs next to each FBX:

- `<clip>_blender.glb` — skeleton + animation, tagged in glTF extras (`blender_target`,
  `blender_import_bone_dir=TEMPERANCE`, `source_fbx`, `source_fps`)
- `<clip>_blender.json` — import manifest

Import in Blender: **File → Import → glTF 2.0**, **Bone Dir = Temperance (average)**, scene FPS = 25.
(`Bone Dir = Blender` guesses wrong bone lengths for this rig; `Fortune` also works.)

Verified: 63-bone armature, normal bone chains, frame range 1–111, pelvis frame-1 world pose identical
to the FBX (`(0.006, -0.017, 0.815)`, quat `(0.476, 0.3597, 0.5855, 0.5489)`); frame 30 matches too.
Generated: `AS_dance_p1/2/3_blender.glb`.

Caveats: glTF keeps only TRS/morph animation, so MetaHuman face curves are not preserved — use the
FBX when face data matters. The GLBs contain the skeleton + animation (no mesh).

## 11. Verified example assets

- Source clip: `Saved/TestFootage/mh_face.mp4` (100 frames, 480×640, 30 fps, from MetaHuman
  `TestData/Color`).
- Footage: `/Game/CaptureManager/Imports/mh_face_cli_1/CD_mh_face_cli_1`.
- Performance: `/Game/MetaHuman/Performances/PERF_mh_body_test`.
- AnimSequence + mesh: `/Game/Animations/AS_mh_body_test`, `/Game/Animations/SK_mh_body_test`.
- FBX: `Saved/MetaHumanExports/AS_mh_body_test.fbx`.
- Face-only: `/Game/Animations/AS_mh_face`, `/Game/Animations/AS_mh_t2`.
