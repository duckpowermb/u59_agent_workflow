# Minimal MCP client for the Unreal Editor "Unreal MCP" plugin (HTTP, loopback).
# Requires the editor to be running with the server on $Base (default 8010).
$ErrorActionPreference = 'Stop'

function New-UeMcpSession {
    param([string]$Base = "http://127.0.0.1:8010/mcp")
    $body = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mh-video-to-motion","version":"1.0"}}}'
    $r = Invoke-WebRequest -Uri $Base -Method Post -ContentType "application/json" -Headers @{Accept="application/json, text/event-stream"} -Body $body -UseBasicParsing -TimeoutSec 30
    return [pscustomobject]@{
        Base = $Base
        SessionId = $r.Headers["Mcp-Session-Id"]
        ServerInfo = ($r.Content | ConvertFrom-Json).result.serverInfo
    }
}

function Invoke-UeMcp {
    param(
        [Parameter(Mandatory=$true)]$Session,
        [string]$Toolset = "",
        [Parameter(Mandatory=$true)][string]$Tool,
        [hashtable]$ToolArgs = @{},
        [int]$TimeoutSec = 1800,
        [int]$MaxRetries = 40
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
            # Asset import/solve can hold the editor's slow-task lock briefly; wait it out.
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
