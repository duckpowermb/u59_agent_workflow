# Minimal MCP client for the Unreal Editor "Unreal MCP" plugin (HTTP, loopback).
#
# Readiness rules (learned the hard way):
#  - `Get-Process -Name UnrealEditor` can return the bootstrap process, not the real editor, and the
#    real editor PID changes between launches. Do not use it as the readiness signal.
#  - The MCP listener binds only after engine init (tens of seconds). Poll the HTTP handshake instead.
#  - The initialize response carries `_meta.com.epicgames.unrealengine/instance.processId`; that is the
#    authoritative editor PID. Use Wait-UeMcpReady / Get-UeEditorStatus below.

$ErrorActionPreference = 'Stop'

function Get-UeEditorProcesses {
    Get-CimInstance Win32_Process -Filter "Name='UnrealEditor.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
        $p = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
        [pscustomobject]@{
            Pid           = [int]$_.ProcessId
            ParentPid     = [int]$_.ParentProcessId
            WorkingSetMB  = if ($p) { [int]($p.WorkingSet64 / 1MB) } else { 0 }
            StartTime     = if ($p) { $p.StartTime } else { $null }
            CommandLine   = $_.CommandLine
        }
    }
}

function New-UeMcpSession {
    param([string]$Base = "http://127.0.0.1:8010/mcp", [int]$TimeoutSec = 10)
    $body = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mh-video-to-motion","version":"1.0"}}}'
    $r = Invoke-WebRequest -Uri $Base -Method Post -ContentType "application/json" -Headers @{Accept="application/json, text/event-stream"} -Body $body -UseBasicParsing -TimeoutSec $TimeoutSec
    $j = $r.Content | ConvertFrom-Json
    $inst = $j.result._meta.'com.epicgames.unrealengine/instance'
    return [pscustomobject]@{
        Base       = $Base
        SessionId  = $r.Headers["Mcp-Session-Id"]
        ServerInfo = $j.result.serverInfo
        Instance   = $inst
        Pid        = if ($inst -and $inst.processId) { [int]$inst.processId } else { 0 }
    }
}

function Invoke-UeMcp {
    param(
        [Parameter(Mandatory=$true)]$Session,
        [string]$Toolset = "",
        [Parameter(Mandatory=$true)][string]$Tool,
        [hashtable]$ToolArgs = @{},
        [int]$TimeoutSec = 1800,
        [int]$MaxRetries = 120
    )
    $headers = @{Accept="application/json, text/event-stream"; "Mcp-Session-Id"=$Session.SessionId}
    if ($Toolset) {
        $callArgs = @{ toolset_name = $Toolset; tool_name = $Tool; arguments = $ToolArgs }
        $name = "call_tool"
    } else {
        $callArgs = $ToolArgs
        $name = $Tool
    }
    $obj = @{ jsonrpc="2.0"; id=[int](Get-Random -Maximum 100000); method="tools/call"; params=@{ name=$name; arguments=$callArgs } } | ConvertTo-Json -Depth 25 -Compress

    for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
        $r = Invoke-WebRequest -Uri $Session.Base -Method Post -ContentType "application/json" -Headers $headers -Body $obj -UseBasicParsing -TimeoutSec $TimeoutSec
        $j = $r.Content | ConvertFrom-Json
        if ($j.error) { throw ("MCP error: " + ($j.error | ConvertTo-Json -Compress)) }
        if ($j.result.isError) {
            $msg = [string]$j.result.content[0].text
            # Asset import / solve can hold the editor's slow-task lock; wait it out.
            if ($msg -match "slow task|Not run" -and $attempt -lt $MaxRetries) {
                Start-Sleep -Seconds 5
                continue
            }
            throw ("Tool error: " + $msg)
        }
        if ($j.result.structuredContent) { return $j.result.structuredContent.returnValue }
        return ($j.result.content[0].text | ConvertFrom-Json).returnValue
    }
}

function Wait-UeMcpReady {
    <#
      Waits for the editor's MCP HTTP server and (optionally) for the game thread to accept tool calls.
      Returns the session object. Throws with process diagnostics on timeout.
    #>
    param(
        [string]$Base = "http://127.0.0.1:8010/mcp",
        [int]$TimeoutSec = 300,
        [switch]$RequireTools,
        [int]$PollSeconds = 2
    )
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $last = ""
    $nextReport = 10
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        try {
            $s = New-UeMcpSession -Base $Base -TimeoutSec 3
            if ($RequireTools) {
                [void](Invoke-UeMcp -Session $s -Toolset "PluginToolset.PluginToolset" -Tool "IsEnabled" `
                        -ToolArgs @{ pluginName = "ModelContextProtocol" } -TimeoutSec 30 -MaxRetries 20)
            }
            return $s
        } catch {
            $last = $_.Exception.Message
            $elapsed = [int]$sw.Elapsed.TotalSeconds
            if ($elapsed -ge $nextReport) {
                $procs = @(Get-UeEditorProcesses)
                $desc = if ($procs.Count -gt 0) { ($procs | ForEach-Object { "pid=$($_.Pid) ws=$($_.WorkingSetMB)MB" }) -join ', ' } else { 'none' }
                Write-Host "[ue] waiting for MCP at $Base (${elapsed}s). UnrealEditor processes: $desc"
                $nextReport += 15
            }
            Start-Sleep -Seconds $PollSeconds
        }
    }
    $procs = @(Get-UeEditorProcesses)
    $desc = if ($procs.Count -gt 0) { ($procs | ForEach-Object { "pid=$($_.Pid) ws=$($_.WorkingSetMB)MB started=$($_.StartTime)" }) -join '; ' } else { 'none' }
    throw "Unreal MCP not ready at $Base after ${TimeoutSec}s. UnrealEditor processes: $desc. Last error: $last"
}

function Get-UeEditorStatus {
    <# Compact status for diagnostics: real editor PID (from MCP), WS, project, MCP readiness. #>
    param([string]$Base = "http://127.0.0.1:8010/mcp")
    $procs = @(Get-UeEditorProcesses)
    $s = $null
    try { $s = New-UeMcpSession -Base $Base -TimeoutSec 2 } catch { }
    $pidFromMcp = if ($s) { $s.Pid } else { 0 }
    $proc = if ($pidFromMcp -gt 0) { $procs | Where-Object { $_.Pid -eq $pidFromMcp } | Select-Object -First 1 }
            else { $procs | Sort-Object WorkingSetMB -Descending | Select-Object -First 1 }
    [pscustomobject]@{
        McpReady          = [bool]$s
        EditorPid         = if ($proc) { $proc.Pid } else { 0 }
        WorkingSetMB      = if ($proc) { $proc.WorkingSetMB } else { 0 }
        ProcessCount      = $procs.Count
        Project           = if ($s -and $s.Instance) { $s.Instance.projectName } else { $null }
        EngineVersion     = if ($s -and $s.Instance) { $s.Instance.engineVersion } else { $null }
        Processes         = $procs
    }
}
