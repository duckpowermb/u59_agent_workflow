# Convert one MetaHuman body FBX to a Blender-tagged GLB using headless Blender.
# Output: <fbx-dir>\<name>_blender.glb + <name>_blender.json (import manifest).
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$FbxPath,
    [string]$BlenderExe = "",
    [int]$Fps = 25
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $FbxPath)) { throw "FBX not found: $FbxPath" }
$FbxPath = (Resolve-Path -LiteralPath $FbxPath).Path

if (-not $BlenderExe) {
    $cmd = Get-Command blender -ErrorAction SilentlyContinue
    if ($cmd) { $BlenderExe = $cmd.Source }
    elseif (Test-Path "C:\Program Files\Blender Foundation\Blender 5.3\blender.exe") {
        $BlenderExe = "C:\Program Files\Blender Foundation\Blender 5.3\blender.exe"
    }
    else { throw "Blender not found. Pass -BlenderExe <path>." }
}

$converter = Join-Path $PSScriptRoot "mh_fbx_to_blender_glb.py"
$log = & $BlenderExe -b --python $converter -- $FbxPath --fps $Fps 2>&1
$exit = $LASTEXITCODE

$stem = [IO.Path]::GetFileNameWithoutExtension($FbxPath)
$dir = Split-Path -Parent $FbxPath
$glb = Join-Path $dir ($stem + "_blender.glb")
$manifest = Join-Path $dir ($stem + "_blender.json")

if ($exit -ne 0 -or -not (Test-Path -LiteralPath $glb)) {
    $tail = ($log | Select-Object -Last 25) -join "`n"
    throw "Blender GLB conversion failed (exit $exit).`n$tail"
}

[pscustomobject]@{
    Fbx       = $FbxPath
    Glb       = $glb
    Manifest  = $manifest
    SizeBytes = (Get-Item -LiteralPath $glb).Length
    Fps       = $Fps
}
