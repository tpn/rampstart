# Run under Windows PowerShell. Use private kernel objects, simulated process
# discovery and disposable helper scripts even when a real cockpit is running.
$ErrorActionPreference = 'Stop'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & $windowsPowerShell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    if ($LASTEXITCODE -ne 0) { throw 'Flight recovery fixture failed.' }
    return
}
$root = Split-Path $PSScriptRoot -Parent
$id = [guid]::NewGuid().ToString('N')
$temp = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) "RampStart-stop-$id")).FullName
$isolated = "Local\RampStartFixture.$id."
$route = Join-Path $temp 'route.json'
$wrapper = Join-Path $temp 'flight.ps1'
$helper = Join-Path $temp 'helper.ps1'
$ready = Join-Path $temp 'wrapper-started'
$release = Join-Path $temp 'release-wrapper'
$game = Join-Path $temp 'game-running'
$session = $null
$old = $null
$current = $null

function Assert($Condition,[string]$Message) { if (!$Condition) { throw $Message } }
function Start-Fixture($Settings) {
    [IO.File]::WriteAllText($route, ($Settings | ConvertTo-Json -Depth 5))
    $start = [Diagnostics.ProcessStartInfo]::new($windowsPowerShell)
    $start.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $temp 'run.ps1') + '"'
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardError = $true
    $start.EnvironmentVariables['LOCALAPPDATA'] = $temp
    return [Diagnostics.Process]::Start($start)
}
function Wait-ForFile([string]$Path) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists($Path)) {
        if ($session.HasExited) { throw "Fixture exited early. $($session.StandardError.ReadToEnd())" }
        if ($clock.Elapsed.TotalSeconds -gt 15) { throw "Timed out waiting for $Path." }
        Start-Sleep -Milliseconds 100
    }
}
function Assert-Finished {
    Assert ($session.WaitForExit(12000)) 'Coordinator remained stuck.'
    Assert ($session.ExitCode -eq 0) ($session.StandardError.ReadToEnd())
}
try {
    foreach ($file in 'runtime\Start-FlightSession.ps1','profiles\maintenance\TargetMaintenance.ps1') {
        $source = [IO.File]::ReadAllText((Join-Path $root $file)).Replace('Local\', $isolated)
        [IO.File]::WriteAllText((Join-Path $temp (Split-Path $file -Leaf)), $source)
    }
    $client = [IO.File]::ReadAllText((Join-Path $root 'src\RampStart\FlightStopRequest.cs')).Replace('Local\', $isolated)
    $threads = @'
public static class FixtureLocks {
    public static bool TryCleanupOnWorker() {
        bool entered = false;
        var worker = new Thread(() => {
            using (var scope = RampStart.FlightStopRequest.TryBeginCleanup()) entered = scope != null;
        });
        worker.Start();
        worker.Join();
        return entered;
    }
    public static Mutex Abandon(string name) {
        Mutex result = null;
        var worker = new Thread(() => { result = new Mutex(true, name); });
        worker.Start();
        worker.Join();
        return result;
    }
}
'@
    Add-Type -TypeDefinition ($client.Replace('internal ', 'public ') + $threads)
    [IO.File]::WriteAllText((Join-Path $temp 'run.ps1'), @'
$ErrorActionPreference = 'Stop'
function Get-Process($Name, $ErrorAction) {
    if ($Name -eq 'Fixture Game' -and [IO.File]::Exists((Join-Path $PSScriptRoot 'game-running'))) {
        [Diagnostics.Process]::GetCurrentProcess()
    }
}
& (Join-Path $PSScriptRoot 'Start-FlightSession.ps1') -Simulator DCS -Action Launch -SettingsPath (Join-Path $PSScriptRoot 'route.json')
'@)
    [IO.File]::WriteAllText($wrapper, @'
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'wrapper-started'), 'started')
while (![IO.File]::Exists((Join-Path $PSScriptRoot 'release-wrapper'))) { Start-Sleep -Milliseconds 100 }
'@)
    $helperReady = Join-Path $temp 'helper-started'
    [IO.File]::WriteAllText($helper, @'
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'helper-started'), "$PID")
while (![IO.File]::Exists((Join-Path $PSScriptRoot 'release-helper'))) { Start-Sleep -Milliseconds 100 }
'@)
    Assert (![RampStart.FlightStopRequest]::SessionBusy()) 'Idle fixture was reported busy.'
    $scope = [RampStart.FlightStopRequest]::TryBeginCleanup()
    try {
        Assert ($null -ne $scope -and ![FixtureLocks]::TryCleanupOnWorker()) 'Cleanup did not take exclusive ownership.'
    } finally { if ($scope) { $scope.Dispose() } }
    $maintenance = [Threading.Mutex]::new($true, ($isolated + 'RampStart.TargetMaintenance'))
    try {
        Assert (![FixtureLocks]::TryCleanupOnWorker()) 'Cleanup entered while maintenance was active.'
        $leaked = $null
        Assert (![Threading.Mutex]::TryOpenExisting(($isolated + 'RampStart.FlightSession'), [ref]$leaked)) 'Busy maintenance leaked the flight lock.'
    } finally { $maintenance.ReleaseMutex(); $maintenance.Dispose() }
    $abandoned = [FixtureLocks]::Abandon($isolated + 'RampStart.FlightSession')
    try { Assert ([FixtureLocks]::TryCleanupOnWorker()) 'An abandoned mutex blocked cleanup.' }
    finally { $abandoned.Dispose() }
    Assert (![RampStart.FlightStopRequest]::SessionBusy()) 'Cleanup left a lock open.'
    $session = Start-Fixture @{Target=$wrapper; ProcessName='Fixture Game'}
    Wait-ForFile $ready
    $old = [RampStart.FlightStopRequest]::Find()
    Assert ($old -and !$old.IsFinished -and [RampStart.FlightStopRequest]::SessionBusy()) 'Could not discover a running launch.'
    Assert (![RampStart.FlightStopRequest]::TryBeginCleanup()) 'Cleanup entered while a flight was active.'
    $old.Request()
    Assert (!$session.WaitForExit(2600)) 'Released the controller session before the blocking wrapper exited.'
    [IO.File]::WriteAllText($game, 'active')
    [IO.File]::WriteAllText($release, 'release')
    Assert (!$session.WaitForExit(3000)) 'Released the controller session with a surviving game.'
    [IO.File]::Delete($game)
    Assert-Finished
    Assert ($old.IsFinished -and ![RampStart.FlightStopRequest]::Find()) 'Finished launch remained discoverable.'
    $session.Dispose()
    [IO.File]::Delete($ready)

    # A never-ready helper holds startup before the primary target. The prior
    # preview stays open across this launch and its request must be harmless.
    $port = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $port.Start()
    try { $number = $port.LocalEndpoint.Port } finally { $port.Stop() }
    $session = Start-Fixture @{Target=$wrapper; Companions=@(@{Path=$helper; ReadyPort=$number; CloseWithSession=$true})}
    Wait-ForFile $helperReady
    $current = [RampStart.FlightStopRequest]::Find()
    Assert ($current -and !$current.IsFinished -and $old.IsFinished) 'Second launch reused the first identity.'
    $old.Request()
    Assert (!$session.WaitForExit(750)) 'An old recovery request stopped a new flight.'
    $current.Request()
    Assert-Finished
    Assert ($current.IsFinished -and ![IO.File]::Exists($ready)) 'Started the simulator after a recovery request.'
    $helperPid = [int][IO.File]::ReadAllText($helperReady)
    Assert (!(Get-Process -Id $helperPid -ErrorAction SilentlyContinue)) 'Recovery bypassed owned helper cleanup.'
    Assert (![RampStart.FlightStopRequest]::SessionBusy()) 'Recovery left the fixture flight locked.'
    'PASS: cooperative recovery during startup and handoff, surviving game and wrapper, normal cleanup and stale preview isolation.'
} finally {
    [IO.File]::WriteAllText($release, 'release')
    [IO.File]::WriteAllText((Join-Path $temp 'release-helper'), 'release')
    [IO.File]::Delete($game)
    foreach ($request in $old,$current) { if ($request) { $request.Request(); $request.Dispose() } }
    if ($session) {
        try { if (!$session.HasExited -and !$session.WaitForExit(8000)) { $session.Kill(); $session.WaitForExit() } }
        finally { $session.Dispose() }
    }
    $scratch = (Resolve-Path -LiteralPath $temp).ProviderPath
    if ([IO.Path]::GetDirectoryName($scratch) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($scratch) -eq "RampStart-stop-$id") {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
