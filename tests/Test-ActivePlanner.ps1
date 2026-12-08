# Exercise the source coordinator with a disposable Companion bridge and flight.
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    if ($LASTEXITCODE -ne 0) { throw 'Active planner tests failed.' }
    return
}
$repo = Split-Path $PSScriptRoot -Parent
$id = [guid]::NewGuid().ToString('N')
$temp = Join-Path ([IO.Path]::GetTempPath()) "RampStart-planner-$id"
$oldLocal = $env:LOCALAPPDATA
$oldRoaming = $env:APPDATA
$bridge = $null

function Assert($condition, [string]$message) {
    if (!$condition) { throw $message }
}
function Save-Route($route) {
    [IO.File]::WriteAllText($routeFile, ($route | ConvertTo-Json -Depth 8))
}
function Read-Events {
    if ([IO.File]::Exists($eventFile)) { [IO.File]::ReadAllLines($eventFile) }
}
function Invoke-Fixture([string]$action) {
    & $runner -Simulator BMS -Action $action -SettingsPath $routeFile
}
function Assert-Fails([scriptblock]$operation, [string]$pattern) {
    try { & $operation | Out-Null }
    catch {
        if ($_.Exception.Message -notmatch $pattern) { throw }
        return
    }
    throw "Expected a failure matching '$pattern'."
}

try {
    $env:LOCALAPPDATA = Join-Path $temp 'local'
    $env:APPDATA = Join-Path $temp 'roaming'
    $settingsFolder = Join-Path $env:APPDATA 'BMS Companion'
    $localFolder = Join-Path $env:LOCALAPPDATA 'RampStart'
    [IO.Directory]::CreateDirectory($settingsFolder) | Out-Null
    [IO.Directory]::CreateDirectory($localFolder) | Out-Null
    # Keep the fixture's locks and active-launch discovery separate from a real flight.
    $runner = Join-Path $temp 'Start-FlightSession.ps1'
    foreach ($source in 'runtime\Start-FlightSession.ps1','profiles\maintenance\TargetMaintenance.ps1') {
        $code = [IO.File]::ReadAllText((Join-Path $repo $source))
        foreach ($name in 'RampStart.FlightSession','RampStart.TargetMaintenance','RampStart.ActiveLaunch','FlightSimLauncher.Session','ViperFalconHidHideSession') {
            $code = $code.Replace("Local\$name", "Local\Test.$id.$name")
        }
        [IO.File]::WriteAllText((Join-Path $temp ([IO.Path]::GetFileName($source))), $code)
    }
    foreach ($component in 'BmsTools.ps1','BmsPlanner.ps1') {
        [IO.File]::Copy((Join-Path $repo "runtime\$component"), (Join-Path $temp $component))
    }
    $journal = Join-Path $localFolder 'bms-planner-restore.json'
    $bridgeSettings = Join-Path $settingsFolder 'bridge-settings.json'
    $flag = Join-Path $temp 'auto'
    $eventFile = Join-Path $temp 'http'
    $flightFile = Join-Path $temp 'in-flight'
    $plannerFile = Join-Path $temp 'planner-opened'
    $routeFile = Join-Path $temp 'route.json'
    $game = Join-Path $temp "flight-$id.exe"
    $tool = Join-Path $temp "planner-$id.exe"
    $server = Join-Path $temp "bridge-$id.exe"
    [IO.File]::WriteAllText($flag, '1')
    Add-Type -OutputAssembly $game -OutputType WindowsApplication -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
public static class PlannerFixture {
    static int Main(string[] args) {
        if (args[0] == "bridge") { RunBridge(); return 0; }
        if (args[0] == "planner") { File.AppendAllText("planner-opened", "1"); return 0; }
        if (args[0] != "flight") return 2;
        File.WriteAllText("in-flight", File.ReadAllText("auto"));
        return args.Length == 2 ? int.Parse(args[1]) : 0;
    }
    static void RunBridge() {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        File.WriteAllText("port", ((IPEndPoint)listener.LocalEndpoint).Port.ToString());
        while (true) {
            using (var client = listener.AcceptTcpClient())
            using (var stream = client.GetStream())
            using (var reader = new StreamReader(stream, Encoding.ASCII)) {
                string request = reader.ReadLine();
                if (String.IsNullOrEmpty(request)) continue;
                while (!String.IsNullOrEmpty(reader.ReadLine())) {}
                var parts = request.Split(' ');
                string verb = parts[0], path = parts[1];
                File.AppendAllText("http", verb + " " + path + Environment.NewLine);
                bool known = verb == "GET" && (path == "/" || path == "/api/ezboards/status");
                if (verb == "POST" && (path == "/api/ezboards/auto?on=0" || path == "/api/ezboards/auto?on=1")) {
                    File.WriteAllText("auto", path.EndsWith("=1") ? "1" : "0");
                    known = true;
                }
                bool enabled = File.ReadAllText("auto") == "1";
                string json = "{\"autoOnPrint\":" + (enabled ? "true" : "false") +
                    ",\"running\":" + (File.Exists("busy") ? "true" : "false") + "}";
                string reply = "HTTP/1.1 " + (known ? "200 OK" : "404 Not Found") +
                    "\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " +
                    json.Length + "\r\n\r\n" + json;
                var bytes = Encoding.ASCII.GetBytes(reply);
                stream.Write(bytes, 0, bytes.Length);
            }
        }
    }
}
'@
    [IO.File]::Copy($game, $tool)
    [IO.File]::Copy($game, $server)
    $bridge = Start-Process $server -ArgumentList bridge -WorkingDirectory $temp -PassThru -WindowStyle Hidden
    $portFile = Join-Path $temp 'port'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (!([IO.File]::Exists($portFile) -and [IO.File]::ReadAllText($portFile))) {
        if ($bridge.HasExited -or $clock.Elapsed.TotalSeconds -gt 10) { throw 'Fixture bridge failed to start.' }
        Start-Sleep -Milliseconds 50
    }
    $port = [int][IO.File]::ReadAllText($portFile)
    [IO.File]::WriteAllText($bridgeSettings, (@{Port=$port; SettingsVersion=6; AutoEzBoardsOnPrint=$true} | ConvertTo-Json))
    $tactical = @{Name='Tactical Vector'; BmsRole='Tactical'; Path=$tool; Arguments='planner'; Enabled=$false}
    $companion = @{Name='BMS Companion'; BmsRole='Companion'; Path=$server; Arguments='bridge'; ReadyPort=$port; Enabled=$true; ReuseExisting=$true}
    $watcher = @{Name='EZBoards'; BmsRole='EZBoards'; Path=(Join-Path $temp 'watch.ps1'); Arguments='-Watch'; Enabled=$true}
    [IO.File]::WriteAllText($watcher.Path, 'param([switch]$Watch, [int]$ParentProcessId)')
    $route = @{ Target=$game; Arguments='flight'; Companions=@($companion,$tactical,$watcher) }

    Save-Route $route
    $old = Invoke-Fixture Check | ConvertFrom-Json
    Assert ($old.Helpers -contains 'BMS Companion' -and $old.Helpers -contains 'EZBoards' -and $old.Helpers -notcontains 'Tactical Vector') 'Older routes must keep their saved startup list.'
    $route.ActivePlanner = 'Tactical'
    Save-Route $route
    $savedRoute = [IO.File]::ReadAllText($routeFile)
    $checked = Invoke-Fixture Check | ConvertFrom-Json
    Assert ($checked.Helpers -contains 'Tactical Vector' -and $checked.Helpers -contains 'BMS Companion' -and $checked.Helpers -notcontains 'EZBoards') 'Check did not describe the effective Tactical startup list.'
    Assert (!$checked.Mutated -and !(Test-Path $eventFile) -and !(Test-Path $plannerFile) -and !(Test-Path $journal)) 'Check changed state or contacted Companion.'
    $report = Invoke-Fixture Launch
    Assert ($report -contains 'Reusing BMS Companion.') 'Enabled Companion was not reused.'
    $clock.Restart()
    while (!([IO.File]::Exists($plannerFile)) -and $clock.Elapsed.TotalSeconds -lt 5) { Start-Sleep -Milliseconds 50 }
    Assert ((Get-Content $plannerFile -Raw) -eq '1') 'A configured Tactical planner with its ordinary startup box off did not start.'
    Assert ((Get-Content $flightFile -Raw) -eq '0' -and (Get-Content $flag -Raw) -eq '1') 'The flight did not see protection or the original flag was not restored.'
    Assert ((Read-Events) -contains 'GET /api/ezboards/status') 'Launch did not verify Companion EZBoards substatus.'
    Assert ((@(Read-Events | Where-Object { $_ -like 'POST *' }) -join ',') -eq 'POST /api/ezboards/auto?on=0,POST /api/ezboards/auto?on=1') 'Launch toggled an unexpected Companion preference.'
    Assert (!(Test-Path $journal) -and [IO.File]::ReadAllText($routeFile) -ceq $savedRoute) 'Launch left a journal or rewrote the saved tool entries.'

    $route.Arguments = 'flight 7'
    Save-Route $route
    Assert-Fails { Invoke-Fixture Launch } 'exited with code 7'
    Assert ((Get-Content $flag -Raw) -eq '1' -and !(Test-Path $journal)) 'A failed simulator launch left auto-generation disabled.'
    $busyFile = Join-Path $temp 'busy'
    [IO.File]::WriteAllText($busyFile, '1')
    [IO.File]::Delete($flightFile)
    Assert-Fails { Invoke-Fixture Launch } 'generation is in progress'
    Assert (!(Test-Path $flightFile) -and !(Test-Path $journal) -and (Get-Content $flag -Raw) -eq '1') 'A running EZBoards generation was interrupted or the flight proceeded.'
    [IO.File]::Delete($busyFile)

    $route.Arguments = 'flight'
    $companion.Enabled = $false
    $tactical.Remove('BmsRole')
    $companion.Remove('BmsRole')
    Save-Route $route
    $legacy = Invoke-Fixture Check | ConvertFrom-Json
    Assert ($legacy.Helpers -contains 'Tactical Vector' -and $legacy.Helpers -notcontains 'BMS Companion') 'Named legacy entries ignored the planner or started a disabled Companion.'
    $savedTool = $tactical.Path
    $tactical.Path = Join-Path $temp 'missing.exe'
    Save-Route $route
    Assert-Fails { Invoke-Fixture Check } 'Tactical|not found'
    $tactical.Path = $savedTool
    [IO.File]::WriteAllText($flag, '0')
    $savedPostCount = @(Read-Events | Where-Object { $_ -like 'POST *' }).Count
    Save-Route $route
    Invoke-Fixture Launch | Out-Null
    Assert ((Get-Content $flag -Raw) -eq '0' -and !(Test-Path $journal) -and @(Read-Events | Where-Object { $_ -like 'POST *' }).Count -eq $savedPostCount) 'An already-disabled Companion setting was toggled.'

    # An interrupted flight left its write-ahead journal. Check remains read-only;
    # the next flight, even with a different planner, restores it before handoff.
    [IO.File]::WriteAllText($journal, (@{Version=1; Port=$port; AutoEzBoardsOnPrint=$true} | ConvertTo-Json))
    $route.ActivePlanner = 'Companion'
    $watcher.Enabled = $false
    Save-Route $route
    $null = Invoke-Fixture Check
    Assert ((Test-Path $journal) -and (Get-Content $flag -Raw) -eq '0') 'Check consumed the recovery journal.'
    Invoke-Fixture Launch | Out-Null
    Assert ((Get-Content $flightFile -Raw) -eq '1' -and !(Test-Path $journal)) 'The next Companion flight started before stale protection was restored.'

    $bridge.Kill()
    $bridge.WaitForExit()
    . (Join-Path $temp 'BmsPlanner.ps1')
    $original = [IO.File]::ReadAllText($bridgeSettings)
    Start-BmsPlannerProtection -Port $port -JournalPath $journal -Offline -CompanionInstalled
    Assert (!(Get-Content $bridgeSettings -Raw | ConvertFrom-Json).AutoEzBoardsOnPrint -and (Test-Path $journal)) 'Offline protection did not journal and suspend the installed Companion.'
    Restore-BmsPlannerProtection -JournalPath $journal
    Assert ([IO.File]::ReadAllText($bridgeSettings) -ceq $original -and !(Test-Path $journal)) 'Offline recovery changed other Companion settings.'
    Write-Output 'PASS: active planner selection, legacy routes, read-only checks, live and offline Companion protection, failed-flight cleanup and interrupted-session recovery.'
} finally {
    if ($bridge) {
        if (!$bridge.HasExited) { $bridge.Kill(); $bridge.WaitForExit() }
        $bridge.Dispose()
    }
    $env:APPDATA = $oldRoaming
    $env:LOCALAPPDATA = $oldLocal
    $resolved = [IO.Path]::GetFullPath($temp)
    if ([IO.Directory]::Exists($resolved) -and [IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -eq "RampStart-planner-$id") {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
