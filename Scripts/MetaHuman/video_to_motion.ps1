<#
.SYNOPSIS
  Video -> MetaHuman Animator performance -> AnimSequence -> FBX, driven through Unreal MCP.

.DESCRIPTION
  End-to-end automation for the UE 5.9 MetaHuman Animator video pipeline:
    1. IngestMonoVideo      : video/image-sequence -> UFootageCaptureData
    2. InspectFootageForPerformance : reads views, fps, frame range, capability flags
    3. GenerateAnimationFromFootage : mono face (+ body when the body tracker is available)
    4. ExportPerformanceAnimationSequence : UAnimSequence (face and/or body)
    5. FBX export of the AnimSequence (needs a compatible preview skeletal mesh)

  Body animation requires the free Fab plugin
  "MetaHuman Animator Markerless Motion Capture Plugin" (Epic Games, UE 5.8/5.9).
  Without it the inspection reports bBodySolveAvailable=false and this script
  refuses to run unless -AllowFaceOnly is passed.

.PARAMETER VideoPath
  Absolute path to the source video (.mp4/.mov/...) or image-sequence folder.

.EXAMPLE
  .\video_to_motion.ps1 -VideoPath "D:\clips\walk.mp4" -AllowFaceOnly -SkipFbx
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$VideoPath,
    [string]$Slate = "",
    [int]$TakeNumber = 1,
    [string]$FootageAsset = "",
    [string]$PerformanceFolder = "/Game/MetaHuman/Performances",
    [string]$AnimFolder = "/Game/Animations",
    [string]$PerformanceName = "",
    [string]$AnimName = "",
    [string]$TargetSkeletonOrMesh = "",
    [string]$BodyRetargeter = "",
    [string]$FbxPath = "",
    [int]$SolveTimeoutSec = 7200,
    [int]$StartFrame = -1,
    [int]$EndFrame = -1,
    [int]$WaitSeconds = 300,
    [string]$McpUrl = "http://127.0.0.1:8010/mcp",
    [string]$BlenderExe = "",
    [switch]$AllowFaceOnly,
    [switch]$SkipFbx,
    [switch]$SkipBlenderGlb
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "mcp_client.ps1")

function Write-Step([string]$Text) { Write-Host "[video->motion] $Text" }

if (-not (Test-Path -LiteralPath $VideoPath)) { throw "Source not found: $VideoPath" }
$videoFull = (Resolve-Path -LiteralPath $VideoPath).Path
if (-not $Slate) { $Slate = [IO.Path]::GetFileNameWithoutExtension($videoFull) }
if (-not $PerformanceName) { $PerformanceName = "PERF_$Slate" }
if (-not $AnimName) { $AnimName = "AS_$Slate" }
if (-not $FbxPath) {
    $FbxPath = Join-Path (Join-Path $PSScriptRoot "..\..\Saved\MetaHumanExports") "$AnimName.fbx"
}
$FbxPath = [IO.Path]::GetFullPath($FbxPath)

$session = Wait-UeMcpReady -Base $McpUrl -TimeoutSec $WaitSeconds -RequireTools
Write-Step "connected: $($session.ServerInfo.name) $($session.ServerInfo.version) (pid $($session.Pid))"

# 1) Ingest (or reuse an already-ingested footage asset)
if ($FootageAsset) {
    $footagePath = $FootageAsset
    Write-Step "reusing footage asset: $footagePath"
} else {
    Write-Step "ingest: $videoFull"
    $ingest = Invoke-UeMcp -Session $session -Toolset "CaptureManagerToolset.CaptureManagerIngestTools" -Tool "IngestMonoVideo" -ToolArgs @{
        videoFilePath = $videoFull
        audioFilePath = ""
        slate         = $Slate
        takeNumber    = $TakeNumber
    }
    $footagePath = $ingest.captureDataAssetPath.refPath
    if (-not $footagePath) { throw "Ingest failed: $($ingest | ConvertTo-Json -Depth 8 -Compress)" }
    Write-Step "footage asset: $footagePath"
}

# 2) Inspect
$inspect = Invoke-UeMcp -Session $session -Toolset "MetaHumanAnimatorToolset.MetaHumanAnimatorPerformanceTools" -Tool "InspectFootageForPerformance" -ToolArgs @{
    footage = @{ refPath = $footagePath }
}
if ($inspect.errorCode -and $inspect.errorCode -ne "None") {
    throw "Inspection failed: [$($inspect.errorCode)] $($inspect.errorMessage) $($inspect.nextAction)"
}
$viewIndex = 0
if ($inspect.views -and $inspect.views.Count -gt 0) { $viewIndex = [int]$inspect.views[0].index }
$frameRange = @{ startFrame = [int]$inspect.frameRange.startFrame; endFrame = [int]$inspect.frameRange.endFrame }
if ($StartFrame -ge 0) { $frameRange.startFrame = $StartFrame }
if ($EndFrame -gt 0) { $frameRange.endFrame = [Math]::Min($EndFrame, [int]$inspect.frameRange.endFrame) }
Write-Step ("views={0} frames={1} fps={2}/{3} bodySolve={4} faceSolve={5} depthSolve={6}" -f `
        $inspect.views.Count, $inspect.frameCount, $inspect.views[0].frameRate.numerator, $inspect.views[0].frameRate.denominator, `
        $inspect.bBodySolveAvailable, $inspect.bFaceSolveAvailable, $inspect.bDepthSolveAvailable)

$bodyAvailable = [bool]$inspect.bBodySolveAvailable
if (-not $bodyAvailable -and -not $AllowFaceOnly) {
    throw @"
Body tracking is not available in this editor session (bBodySolveAvailable=false).
Install the free Epic Games Fab plugin "MetaHuman Animator Markerless Motion Capture Plugin"
(UE 5.8/5.9), enable it, restart the editor, and rerun. Pass -AllowFaceOnly to skip body.
"@
}

# 3) Generate performance
$params = @{
    inputType            = "MonoFootage"
    cameraIndex          = $viewIndex
    processingFrameRange = $frameRange
}
if ($bodyAvailable) { $params.enableOptions = @("BodyTracking") }
Write-Step ("solve: mono view {0}, frames {1}..{2}, body={3}" -f $viewIndex, $frameRange.startFrame, $frameRange.endFrame, $bodyAvailable)
$gen = Invoke-UeMcp -Session $session -Toolset "MetaHumanAnimatorToolset.MetaHumanAnimatorPerformanceTools" -Tool "GenerateAnimationFromFootage" -ToolArgs @{
    footage        = @{ refPath = $footagePath }
    params         = $params
    outputLocation = @{ assetPath = $PerformanceFolder; assetName = $PerformanceName }
} -TimeoutSec $SolveTimeoutSec
if (-not $gen.bSucceeded) {
    throw "Solve failed: [$($gen.errorCode)] $($gen.errorMessage) $($gen.nextAction)"
}
if ($gen.animationDataStatus -ne "Produced") {
    $faceFrames = [int]$gen.diagnostics.framesWithAnimationData
    $bodyFrames = [int]$gen.diagnostics.framesWithBodyAnimationData
    if ($bodyFrames -le 0 -and $faceFrames -le 0) {
        throw "Solve returned animationDataStatus=$($gen.animationDataStatus) with no usable animation data. Diagnostics: $($gen.diagnostics.summary)"
    }
    Write-Warning "Solve status $($gen.animationDataStatus): face frames=$faceFrames, body frames=$bodyFrames - exporting the available data."
}
$perfPath = $gen.performanceAssetPath.refPath
$faceFrames = [int]$gen.diagnostics.framesWithAnimationData
$bodyFrames = [int]$gen.diagnostics.framesWithBodyAnimationData
Write-Step ("performance: {0} (frames with face data: {1}, with body data: {2}, {3:N1}s)" -f `
        $perfPath, $faceFrames, $bodyFrames, $gen.totalDurationSeconds)

# 4) Export AnimSequence
$exportOptions = @{
    assetPath   = $AnimFolder
    assetName   = $AnimName
    exportRange = "ProcessingRange"
    bExportFace = ($faceFrames -gt 0)
    bExportBody = ($bodyFrames -gt 0)
}
if ($TargetSkeletonOrMesh) { $exportOptions.targetSkeletonOrSkeletalMesh = @{ refPath = $TargetSkeletonOrMesh } }
if ($BodyRetargeter) { $exportOptions.bodyRetargeter = @{ refPath = $BodyRetargeter } }
$export = Invoke-UeMcp -Session $session -Toolset "MetaHumanAnimatorToolset.MetaHumanAnimatorExportTools" -Tool "ExportPerformanceAnimationSequence" -ToolArgs @{
    performance = @{ refPath = $perfPath }
    options     = $exportOptions
}
if (-not $export.bCompleted) {
    throw "Anim export failed: [$($export.errorCode)] $($export.errorMessage) $($export.nextAction)"
}
$animPath = $export.animationSequencePath
Write-Step ("anim sequence: {0} ({1} frames, face={2}, body={3})" -f $animPath, $export.exportedFrameCount, $export.bFaceExported, $export.bBodyExported)

# 5) FBX
$fbxResult = $null
if (-not $SkipFbx) {
    Write-Step "fbx: $FbxPath"
    $py = @'
import unreal, os, asyncio
anim_path = "__ANIM__"
mesh_path = "__MESH__"
out_path = "__OUT__"
anim = unreal.load_asset(anim_path)
if not anim:
    raise Exception("AnimSequence not found: " + anim_path)
skel = anim.get_skeleton()
mesh = unreal.load_asset(mesh_path) if mesh_path else None
if mesh is None and skel:
    ar = unreal.AssetRegistryHelpers.get_asset_registry()
    folder = anim_path.split(".")[0].rsplit("/", 1)[0]
    for root in (folder, "/Game"):
        for a in ar.get_assets_by_path(root, recursive=True):
            if str(a.asset_class_path.asset_name) != "SkeletalMesh":
                continue
            m = a.get_asset()
            if m and m.skeleton == skel:
                mesh = m
                break
        if mesh:
            break
if mesh is None:
    raise Exception("No SkeletalMesh compatible with skeleton %s; pass -TargetSkeletonOrMesh" % (skel.get_path_name() if skel else "None"))
anim.set_preview_skeletal_mesh(mesh)
os.makedirs(os.path.dirname(out_path), exist_ok=True)
task = unreal.AssetExportTask()
task.object = anim
task.filename = out_path
task.exporter = unreal.AnimSequenceExporterFBX()
task.automated = True
task.replace_identical = True
ok = unreal.Exporter.run_asset_export_task(task)
for _ in range(120):
    if os.path.exists(out_path) and os.path.getsize(out_path) > 0:
        break
    await asyncio.sleep(0.5)
{"ok": bool(ok), "exists": os.path.exists(out_path), "size": (os.path.getsize(out_path) if os.path.exists(out_path) else 0), "previewMesh": mesh.get_path_name()}
'@
    $py = $py.Replace("__ANIM__", $animPath).Replace("__MESH__", $TargetSkeletonOrMesh).Replace("__OUT__", ($FbxPath -replace '\\', '/'))
    $raw = Invoke-UeMcp -Session $session -Toolset "editor_toolset.toolsets.python_scripting.PythonScriptingTools" -Tool "execute_python" -ToolArgs @{ script = @{ content = $py; language = "Python" } } -TimeoutSec 600
    $fbxResult = $raw | ConvertFrom-Json
    if (-not $fbxResult.exists) { throw "FBX was not written. Python result: $($fbxResult | ConvertTo-Json -Compress)" }
    Write-Step ("fbx written: {0} ({1:N0} KB)" -f $FbxPath, ($fbxResult.size / 1KB))
}

# 6) Blender-specific GLB (required workflow step; headless Blender)
$blenderGlb = $null
if (-not $SkipFbx -and -not $SkipBlenderGlb) {
    Write-Step "blender glb: converting $FbxPath"
    $glbInfo = & (Join-Path $PSScriptRoot "convert_fbx_to_blender_glb.ps1") -FbxPath $FbxPath -BlenderExe $BlenderExe -Fps 25
    if (-not $glbInfo -or -not (Test-Path -LiteralPath $glbInfo.Glb)) { throw "Blender GLB step did not produce an output file." }
    $blenderGlb = $glbInfo.Glb
    Write-Step ("blender glb written: {0} ({1:N0} KB)" -f $blenderGlb, ($glbInfo.SizeBytes / 1KB))
}

$summary = [pscustomobject]@{
    source              = $videoFull
    footage             = $footagePath
    performance         = $perfPath
    animationSequence   = $animPath
    fbx                 = $(if ($fbxResult) { $FbxPath } else { $null })
    blenderGlb          = $blenderGlb
    bodySolveAvailable  = $bodyAvailable
    bodyExported        = [bool]$export.bBodyExported
    faceExported        = [bool]$export.bFaceExported
    frames              = $export.exportedFrameCount
    solveSeconds        = $gen.totalDurationSeconds
}
$summary | ConvertTo-Json -Depth 8

