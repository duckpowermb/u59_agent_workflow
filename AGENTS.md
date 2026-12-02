# u59_bp_agent_pg — Project Playbook

UE 5.9 Blueprint-only prototype project: agent-driven gameplay greybox testing plus helper tooling
(Unreal MCP, MetaHuman video-to-animation). No C++ game module.

- Project: `E:\store\APP\u59_bp_agent_pg\u59_bp_agent_pg.uproject`
- Engine: `E:\CACHE_DIR\epic_fab\UE_5.9` (EngineAssociation `{D960F438-47FD-E62F-D32A-DBBD8C7DA626}`)
- Content roots: `TopDown` (default map `Lvl_TopDown`), `Characters` (Mannequins), `LevelPrototyping`,
  `Variant_Strategy`, plus generated `Animations`, `CaptureManager`, `MetaHuman`.
- Tooling scripts: `Scripts/MetaHuman/`.
- Workflow manual: `Docs/MetaHuman_VideoToMotion.md`.

## 1. Agent entry: Unreal MCP

- Plugin: `ModelContextProtocol` (explicitly enabled in the `.uproject`).
- Endpoint: **http://127.0.0.1:8010/mcp** (not 8000 — the godot-ai MCP server owns 8000).
- Server config: `Config/DefaultEditorPerProjectUserSettings.ini`
  `[/Script/ModelContextProtocol.ModelContextProtocolSettings] ServerPortNumber=8010`, `bAutoStartServer=True`.
- Kilo client: `C:\Users\wujinghui\.config\kilo\kilo.jsonc` → `mcp.unreal.url = http://127.0.0.1:8010/mcp`.
- MCP exposes 4 meta-tools (`list_toolsets`, `describe_toolsets`, `describe_tools`, `call_tool`) over
  ~130 toolsets. Useful ones: `EditorToolset.*`, `SlateInspectorToolset.*`, `PythonScriptingTools`
  (arbitrary `unreal` Python), `FabToolset.*`, `MetaHumanAnimatorToolset.*`, `CaptureManagerToolset.*`.
- Start the editor (MCP comes up on 8010 when ready):

```powershell
& "E:\CACHE_DIR\epic_fab\UE_5.9\Engine\Binaries\Win64\UnrealEditor.exe" "E:\store\APP\u59_bp_agent_pg\u59_bp_agent_pg.uproject"
```

- `Scripts/MetaHuman/mcp_client.ps1` is a dependency-free PowerShell MCP client
  (`New-UeMcpSession`, `Invoke-UeMcp`) used by the video workflow and any ad-hoc automation.
- After changing ports/config or restarting Kilo, restart the Kilo session before `unreal_*` tools appear;
  the PowerShell client works regardless.
- **Readiness check**: never use `Get-Process -Name UnrealEditor` or a port scan as the readiness signal.
  A launch creates a bootstrap process first, the real editor PID changes every run, and MCP binds only
  after engine init. Use `Wait-UeMcpReady` / `Get-UeEditorStatus` from `Scripts/MetaHuman/mcp_client.ps1`;
  the MCP initialize response's `_meta.com.epicgames.unrealengine/instance.processId` is the authoritative
  editor PID. `video_to_motion.ps1` already waits this way (`-WaitSeconds`, default 300).

## 2. Plugin policy (memory-oriented)

Explicitly enabled in the `.uproject`:

```
MetaHumanBodyTracker, ModelContextProtocol, MetaHuman, MetaHumanAnimatorToolset,
CaptureManagerToolset, ModelingToolsEditorMode, GameplayStateTree, ControlRig, FullBodyIK, ACLPlugin
```

68 engine plugins are disabled (platform/media/online, Perforce/Plastic/Subversion, insights/profilers,
Datasmith/Alembic, fracture/planar-cut/mesh-paint, TextureGraph, redundant source access):

```
AvfMedia, AndroidMedia, AndroidMoviePlayer, WebMMoviePlayer, MediaPlate, MediaPlayerEditor,
OnlineSubsystemGooglePlay, GooglePAD, GoogleCloudMessaging, IOSDeviceProfileSelector, AppleImageUtils,
AppleMoviePlayer, MacGraphicsSwitching, XCodeSourceCodeAccess, LinuxDeviceProfileSelector,
CLionSourceCodeAccess, KDevelopSourceCodeAccess, N10XSourceCodeAccess, RiderSourceCodeAccess,
VisualStudioCodeSourceCodeAccess, MobilePatchingUtils, LauncherChunkInstaller, ChunkDownloader,
ExampleDeviceProfileSelector, SubversionSourceControl, PerforceSourceControl, PlasticSourceControl,
Paper2D, SpeedTreeImporter, ResonanceAudio, SoundFields, ChaosInsights, ChaosVD, NiagaraInsights,
AudioInsights, AudioInsightsRuntime, AudioModulationInsights, RenderGraphInsights, RenderTraceInsights,
HttpInsights, IoStoreInsights, LowLevelNetTrace, TraceUtilities, AutomatedPerfTestTools, EditorPerformance,
AnimationSharing, BlendSpaceMotionAnalysis, AnimationModifierLibrary, SkeletalReduction, ChaosEditor,
GeometryFlow, MutableAssetUserData, SequenceValidator, SequencerAnimTools, LevelSequenceNavigatorBridge,
SequenceNavigator, CameraShakePreviewer, ActorSequence, DatasmithContent, AlembicImporter, TcpMessaging,
InterchangeTests, Fracture, GeometryCollectionPlugin, PlanarCut, MeshResizing, MeshPainting, TextureGraph
```

Rules learned the hard way:

- **Do not disable `AnimationData`** — Mannequin animation assets import from it; the editor crashes on load.
- **Do not disable `ACLPlugin`** — anim compression assets reference it; disabling produces missing objects.
- Keep `WmfMedia` enabled (mp4 decode for Capture Manager ingest).
- `TextureGraph`, `Fracture`, `PlanarCut`, `MeshResizing`, `GeometryFlow`, `MediaPlayerEditor` are
  force-re-mounted by dependencies even when listed as disabled; that is expected.
- Effect measured (before MetaHuman body tracker): mounted plugins 316 → 251, editor private memory
  ~6.36 GB → ~4.98 GB. MetaHuman + body tracker add load time and ~5.3 GB of content/models.

## 3. MetaHuman body tracker (video motion capture)

- Fab plugin (free, Epic Games): **MetaHuman Animator Markerless Motion Capture** (UE 5.9).
- Installed at `Plugins/Engine/Plugins/Marketplace/MetaHumanBodyTracker_5.9` (`MetaHumanBodyTracker`,
  precompiled binaries, ~5.3 GB `Content` ML models).
- **Not versioned in Git** (`Plugins/**/Marketplace/` is ignored). After a fresh clone, install it from
  Fab (free), restart the editor, and re-check `bBodySolveAvailable`.
- Capability is read from the editor, not assumed: `InspectFootageForPerformance` reports
  `bFaceSolveAvailable` / `bBodySolveAvailable`. Both are `true` in this project.
- Face-only works without it; **body tracking requires it** (`bBodySolveAvailable=false` otherwise).

## 4. Video → skeletal animation → FBX workflow

Manual: `Docs/MetaHuman_VideoToMotion.md`. Entry point:

```powershell
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4"
```

Optional retarget onto a game rig:

```powershell
.\Scripts\MetaHuman\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4" `
  -TargetSkeletonOrMesh "/Game/Characters/Mannequins/Meshes/SKM_Manny" `
  -BodyRetargeter "/Game/Retarget/RTG_SMPLFN_to_Manny"
```

Pipeline: `IngestMonoVideo` → `InspectFootageForPerformance` → `GenerateAnimationFromFootage`
(face + `BodyTracking`) → `ExportPerformanceAnimationSequence` → `AnimSequenceExporterFBX` →
**headless Blender GLB** (`convert_fbx_to_blender_glb.ps1` → `mh_fbx_to_blender_glb.py`).
Outputs: `/Game/MetaHuman/Performances/PERF_*`, `/Game/Animations/AS_*` (+ `SK_*` companion mesh),
`Saved/MetaHumanExports/<Anim>.fbx`, `Saved/MetaHumanExports/<Anim>_blender.glb` + `_blender.json`.

The Blender GLB step is **required** for every video conversion (Blender-importable rig, Bone Dir =
Temperance, 25 fps, tagged via glTF extras). Skip it only when Blender is unavailable
(`-SkipBlenderGlb`) or the FBX step is skipped. The runner auto-detects Blender; override with
`-BlenderExe "<path to blender.exe>"`.

## 5. Networking / Fab downloads

Measured on this machine: single-stream ~0.8 MB/s, 4–8 parallel streams ~4 MB/s (line cap ≈32 Mbps);
Fab 5.3 GB download averaged ~2 MB/s (~45 min). Fab is not rate-limiting — the WAN is.

Applied in `Config/DefaultEngine.ini` (restart required):

```ini
[HTTP]
HttpMaxConnectionsPerServer=32

[Portal.BuildPatch]
ChunkDownloads=32
ChunkDownloadsUpperLimit=32
```

- A proxy is configured at `127.0.0.1:7900` but nothing listens there; system proxy is off.
  For a working proxy use `-httpproxy=host:port` or `[HTTP] HttpProxyAddress=host:port`.
- Fab cache default: `%TEMP%\FabLibrary` (C: has ~26 GB free); move it in Fab settings if retries matter.

## 6. Pitfalls / troubleshooting

- **Port 8000 is taken by godot-ai.** Keep UE MCP on 8010; `Get-NetTCPConnection -LocalPort 8010`.
- **"Editor not detected" false negatives**: `Get-Process` and `Get-NetTCPConnection` race the launch.
  Poll the MCP endpoint (`Wait-UeMcpReady`) instead of waiting on process names or ports.
- **"slow task" tool errors** during ingest/solve are transient; `mcp_client.ps1` retries 40× (5 s).
- Ingest takes a **video file**, not an image-sequence folder; encode sequences first (`ffmpeg` is on PATH).
- Asset names are never overwritten: pick a new `-Slate` / `-AnimName` when re-running.
- FBX export needs a **preview skeletal mesh**. Body export creates `SK_<AnimName>` next to the sequence
  and the script binds it automatically; face-only sequences have no face mesh in this install, so
  face-only FBX fails by design.
- Default body output skeleton is `SKEL_SMPLFN`; use `-TargetSkeletonOrMesh` + `-BodyRetargeter` for the
  game rig.
- **Blender import**: the body FBX keeps the SMPL-FN bone axes, so a default import makes every local
  rotation look ~90° off (the animation is fine). Import with
  `Scripts/MetaHuman/blender_import_fbx.py` (`automatic_bone_orientation=True`). Alternatively run the
  headless converter `Scripts/MetaHuman/mh_fbx_to_blender_glb.py` (writes `<clip>_blender.glb` plus a
  manifest) and import the GLB with Bone Dir = Temperance at 25 fps; glTF loses custom face curves.
- Solve cost ≈ 7 s/frame for body (714 s for 100 frames); face-only is ~5 s for 100 frames.
- Editor logs `https://www.google.com/generate_204` timeouts every few seconds — connectivity probe, harmless.

## 7. Verified test artifacts

- Input clip: `Saved/TestFootage/mh_face.mp4` (100 frames, 480×640, 30 fps; encoded from
  MetaHuman `TestData/Color`).
- Footage: `/Game/CaptureManager/Imports/mh_face_cli_1/CD_mh_face_cli_1`.
- Performance: `/Game/MetaHuman/Performances/PERF_mh_body_test`.
- AnimSequence + mesh: `/Game/Animations/AS_mh_body_test`, `/Game/Animations/SK_mh_body_test`
  (skeleton `SKEL_SMPLFN`).
- FBX: `Saved/MetaHumanExports/AS_mh_body_test.fbx` (1.02 MB, binary FBX, AnimStack + 198 AnimCurveNode).
- Old face-only examples: `/Game/Animations/AS_mh_face`, `/Game/Animations/AS_mh_t2`.

## 8. Screenshot / visual-check rule (mandatory)

Never pass high-resolution or large screenshots into reasoning. Compress first:

- Downscale so the longest edge is **≤ 1280 px** (960 px is usually enough); crop to the relevant
  widget/window instead of capturing the whole desktop.
- Photographic / 3D viewport: save as **JPEG quality 65–75**.
- UI text that must stay readable: save as **PNG** at the reduced size (JPEG artifacts hurt OCR).
- Aim for **< 300 KB** per image. If it is larger, reduce dimensions first, then quality.
- Prefer `SlateInspectorToolset.Screenshot` (single widget/window) over full-screen captures.

PowerShell resize/compress helper:

```powershell
Add-Type -AssemblyName System.Drawing
$img = [System.Drawing.Image]::FromFile($src)
$scale = [Math]::Min(1.0, 1280.0 / [Math]::Max($img.Width, $img.Height))
$w = [int]($img.Width * $scale); $h = [int]($img.Height * $scale)
$bmp = New-Object System.Drawing.Bitmap $w, $h
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.InterpolationMode = 'HighQualityBicubic'
$g.DrawImage($img, 0, 0, $w, $h)
$codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$p = New-Object System.Drawing.Imaging.EncoderParameters 1
$p.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 70
$bmp.Save($dst, $codec, $p)
$g.Dispose(); $bmp.Dispose(); $img.Dispose()
```
