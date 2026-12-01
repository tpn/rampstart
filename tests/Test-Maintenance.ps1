$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -File $PSCommandPath
    if ($LASTEXITCODE) { throw 'Maintenance fixtures failed.' }
    return
}
$root = Split-Path $PSScriptRoot
$scripts = Join-Path $root 'profiles\maintenance'
. (Join-Path $scripts 'TargetMaintenance.ps1')
function Assert($Condition,[string]$Message) { if (!$Condition) { throw $Message } }
function Assert-Error([scriptblock]$Work, [string]$Pattern) {
    try { & $Work | Out-Null } catch {
        if ($_.Exception.Message -notlike $Pattern) { throw }
        return
    }
    throw "Expected failure: $Pattern"
}
function Read-Frames([byte[]]$Bytes) {
    for ($i=0; $i -lt $Bytes.Length;) {
        $size = [BitConverter]::ToUInt16($Bytes,$i)
        Assert ($size -gt 2 -and $i+$size -le $Bytes.Length) 'Bad frame boundary'
        [Text.Encoding]::ASCII.GetString($Bytes,$i+2,$size-2)
        $i += $size
    }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('RampStart-maintenance-' + [guid]::NewGuid().ToString('N'))
$previousRoute = $env:RAMPSTART_ROUTE_FILE
$env:RAMPSTART_ROUTE_FILE = $null
[void][IO.Directory]::CreateDirectory((Join-Path $temp 'routes'))
try {
    foreach ($sim in 'BMS','DCS','WarThunder') {
        $stream = [IO.MemoryStream]::new()
        try { Invoke-LampSweep $stream $sim 0; $frames = @(Read-Frames $stream.ToArray()) }
        finally { $stream.Dispose() }
        Assert ($frames[-1] -eq 'q') "$sim did not clear the lamps"
        $updates = @($frames | Where-Object { $_.StartsWith('u') })
        Assert ($updates.Count -eq 11) "$sim incomplete sweep"
        if ($sim -eq 'BMS') {
            Assert ($frames.Count -eq 12 -and $updates[5] -eq 'u11112110115') 'BMS legacy frame changed'
        } else {
            $header = if ($sim -eq 'DCS') { 'vDRampStart' } else { 'vWRampStart' }
            Assert ($frames[0] -eq $header -and $frames[1] -eq 'mF-16C_50' -and $updates[5].EndsWith('B3100')) "$sim v2 handshake or full bar changed"
        }
        foreach ($action in 'LampTest','Restore') {
            $wrapper = Get-Content -LiteralPath (Join-Path $scripts "$sim-$action.ps1") -Raw
            Assert ($wrapper.Contains("-Simulator $sim -Action $action")) "$sim wrapper points at wrong action"
        }
    }

    # Bind a fresh loopback port and prove the ownership check before transmitting.
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $listener.Start()
    $current = [Diagnostics.Process]::GetCurrentProcess()
    try {
        $port = $listener.LocalEndpoint.Port
        $accepted = $listener.AcceptTcpClientAsync()
        $client = Connect-LampReceiver $port $current
        $server = $accepted.Result
        try {
            Write-LampFrame $client.GetStream() 'q'
            $inputStream = $server.GetStream()
            $inputStream.ReadTimeout = 2000
            Assert ($inputStream.ReadByte() -eq 3 -and $inputStream.ReadByte() -eq 0 -and $inputStream.ReadByte() -eq 113) 'Loopback framing mismatch'
        } finally { $server.Dispose(); $client.Dispose() }
        $foreign = [pscustomobject]@{ HasExited=$false; Id=-1; StartTime=(Get-Date).AddMinutes(1) }
        Assert-Error { Assert-ReceiverOwner $port $foreign } '*does not belong*'
    } finally { $current.Dispose(); $listener.Stop() }

    $target = Join-Path $temp 'TARGETGUI.exe'
    [IO.File]::WriteAllText($target,'fixture')
    $cli = Join-Path $temp 'HidHideCLI.exe'
    $source = @'
using System;
using System.IO;
using System.Reflection;
static class FakeHidHide {
    static int Main(string[] args) {
        var dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        var state = Path.Combine(dir, "cloak-state.txt");
        if (args.Length != 1) return 1;
        if (args[0] == "--cloak-state") Console.WriteLine(File.ReadAllText(state));
        else if (args[0] == "--cloak-on" || args[0] == "--cloak-off") {
            if (File.Exists(Path.Combine(dir, "fail"))) return 5;
            File.WriteAllText(state,args[0]);
        } else return 2;
        return 0;
    }
}
'@
    Add-Type -TypeDefinition $source -OutputAssembly $cli -OutputType ConsoleApplication
    $journal = Join-Path $temp 'target-hidhide-restore.json'
    $stateFile = Join-Path $temp 'cloak-state.txt'
    $route = @{ TargetProfile=@{Executable=$target; SuspendHidHide=$true; HidHideExecutable=$cli} }
    $routePath = Join-Path $temp 'routes\BMS.json'
    $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
    $alternate = Join-Path $temp 'selected card.json'
    @{TargetProfile=@{SuspendHidHide=$false}} | ConvertTo-Json | Set-Content -LiteralPath $alternate
    $env:RAMPSTART_ROUTE_FILE = $alternate
    & {
        function Assert-MaintenanceIdle($Route) {}
        Assert ((Invoke-RampStartMaintenance BMS Restore $temp) -like 'No pending*') 'An empty recovery should be a no-op'
    }
    $env:RAMPSTART_ROUTE_FILE = $null
    [IO.File]::WriteAllText($stateFile,'--cloak-off')
    [IO.File]::WriteAllText($journal,'{"Cloak":true}')
    & {
        function Assert-MaintenanceIdle($Route) { throw 'fixture TARGET still running' }
        Assert-Error { Invoke-RampStartMaintenance BMS Restore $temp } '*TARGET still running*'
    }
    Assert ([IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-off') 'A busy system was modified'
    & {
        function Assert-MaintenanceIdle($Route) {}
        [IO.File]::WriteAllText((Join-Path $temp 'fail'),'')
        Assert-Error { Invoke-RampStartMaintenance BMS Restore $temp } '*HidHide transition failed*'
        Assert ([IO.File]::Exists($journal)) 'Failed driver restore discarded the journal'
        [IO.File]::Delete((Join-Path $temp 'fail'))
        Invoke-RampStartMaintenance BMS Restore $temp | Out-Null
        Assert (![IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-on') 'Saved cloak state did not recover'
        Invoke-RampStartMaintenance BMS Restore $temp | Out-Null
        $route.TargetProfile.SuspendHidHide = $false
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        Assert ((Invoke-RampStartMaintenance BMS Restore $temp) -like 'No pending*') 'Disabled card needs an existing journal to recover'
        function Get-ListeningPorts { return 2323 }
        Assert-Error { Invoke-RampStartMaintenance BMS LampTest $temp } '*already listening*'
    }
    & {
        function Assert-MaintenanceIdle($Route) {}
        function Get-ListeningPorts {}
        $fixture = [pscustomobject]@{HasExited=$false; Closed=$false; Disposed=$false}
        $fixture | Add-Member ScriptMethod CloseMainWindow { $this.Closed=$true; return $true }
        $fixture | Add-Member ScriptMethod WaitForExit {param($Timeout) return $true}
        $fixture | Add-Member ScriptMethod Dispose { $this.Disposed=$true }
        function Start-LampReceiver($Executable,$Profile) { return $fixture }
        function Connect-LampReceiver($Port,$Receiver) { throw 'fixture receiver failed' }
        Assert-Error { Invoke-RampStartMaintenance BMS LampTest $temp } '*fixture receiver failed*'
        Assert ($fixture.Closed -and $fixture.Disposed) 'Failure did not gracefully close the owned receiver'
        $route.TargetProfile.SuspendHidHide = $true
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        $fixture.Closed = $false
        $fixture.Disposed = $false
        $wire = [IO.MemoryStream]::new()
        $connection = [pscustomobject]@{Stream=$wire; Disposed=$false}
        $connection | Add-Member ScriptMethod GetStream { return $this.Stream }
        $connection | Add-Member ScriptMethod Dispose { $this.Disposed=$true }
        function Connect-LampReceiver($Port,$Receiver) {
            Assert ($Port -eq 2323 -and $Receiver -eq $fixture) 'Unexpected synthetic receiver'
            Assert ([IO.File]::ReadAllText($stateFile) -eq '--cloak-off') 'Cloak still active at startup'
            return $connection
        }
        function Start-Sleep { param($Milliseconds) }
        try {
            Invoke-RampStartMaintenance BMS LampTest $temp | Out-Null
            Assert ($fixture.Closed -and $fixture.Disposed -and $connection.Disposed) 'Successful test left an owned handle open'
            Assert ((@(Read-Frames $wire.ToArray()))[-1] -eq 'q') 'Successful test missed the clear frame'
            Assert (![IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-on') 'Lamp test did not restore the saved cloak state'
        } finally { $wire.Dispose() }
    }
    Write-Output 'PASS: three lamp protocols, loopback framing/ownership, busy receiver guard, graceful shutdown on failure, opt-in and journaled cloak recovery with a fake CLI.'
} finally {
    $env:RAMPSTART_ROUTE_FILE = $previousRoute
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    if ($resolved -eq $temp -and (Split-Path -Leaf $resolved) -like 'RampStart-maintenance-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
