# All executable and shortcut targets are generated in a temporary folder.
$ErrorActionPreference = 'Stop'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & $windowsPowerShell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    if ($LASTEXITCODE -ne 0) { throw 'Flight session tests failed.' }
    return
}
$runner = Join-Path (Split-Path $PSScriptRoot -Parent) 'runtime\Start-FlightSession.ps1'
$id = [guid]::NewGuid().ToString('N')
$temp = Join-Path ([IO.Path]::GetTempPath()) "RampStart test $id"
$fixture = Join-Path $temp ("Flight " + [char]0x00e9 + " $id.exe")
$game = Join-Path $temp "Game $id.exe"
$shortcut = Join-Path $temp 'Game shortcut.lnk'
$settings = Join-Path $temp 'fixture route.json'
$working = Join-Path $temp ('Working folder ' + [char]0x00f1)
$record = Join-Path $temp 'received arguments.txt'
$ready = Join-Path $temp 'game ready'
$releaseGame = Join-Path $temp 'release game'
$releaseStarter = Join-Path $temp 'release starter'
$storePid = Join-Path $temp 'store pid'
$session = $null
$starterProcess = $null
$localData = $env:LOCALAPPDATA
$releaseHelpers = Join-Path $temp 'release helpers'
$releaseTarget = Join-Path $temp 'release target'

function Get-FreePort {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try { return $listener.LocalEndpoint.Port } finally { $listener.Stop() }
}

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-Failure([scriptblock]$Run, [string]$MessagePattern) {
    try { & $Run | Out-Null }
    catch {
        if ($_.Exception.Message -notmatch $MessagePattern) { throw }
        return
    }
    throw "Expected an error matching '$MessagePattern'."
}
function Save-Route($Route) {
    $Route | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $settings -Encoding UTF8
}
function Check-Route { & $runner -Simulator DCS -SettingsPath $settings }
function Launch-Route { & $runner -Simulator DCS -Action Launch -SettingsPath $settings }
function Start-SessionFixture([string]$Simulator='DCS') {
    $start = [Diagnostics.ProcessStartInfo]::new($windowsPowerShell)
    $start.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Simulator {2} -Action Launch -SettingsPath "{1}"' -f $runner, $settings, $Simulator
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardError = $true
    $start.RedirectStandardOutput = $true
    return [Diagnostics.Process]::Start($start)
}
function Wait-ForGame {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists($ready)) {
        if ($session.HasExited) { throw "Session exited early: $($session.StandardError.ReadToEnd())" }
        if ($clock.Elapsed.TotalSeconds -gt 10) { throw 'The fixture game did not start.' }
        Start-Sleep -Milliseconds 100
    }
}
function Assert-SessionFinished {
    Assert ($session.WaitForExit(12000)) 'Session did not finish after the game exited.'
    Assert ($session.ExitCode -eq 0) $session.StandardError.ReadToEnd()
}

function Test-CockpitHelpers {
    $profileParent = Join-Path $temp 'Test TARGET'
    $bin = Join-Path $profileParent 'x64'
    New-Item -ItemType Directory -Path $bin | Out-Null
    $profile = Join-Path $temp 'fixture profile.tmc'
    $targetGui = Join-Path $bin "mock TARGET $id.exe"
    $lgs = Join-Path $temp "mock LCore $id.exe"
    $companion = Join-Path $temp "mock companion $id.exe"
    foreach ($path in $targetGui,$lgs,$companion) { Copy-Item -LiteralPath $fixture -Destination $path }
    $port1 = Get-FreePort
    do { $port2 = Get-FreePort } while ($port2 -eq $port1)
    $events = Join-Path $temp 'cockpit events.txt'
    $scriptPath = Join-Path $temp 'session helper.ps1'
    $sidecar = Join-Path $temp 'companion script.ps1'
    $bad = Join-Path $temp 'failed companion.ps1'
    $cli = Join-Path $temp 'HidHideCLI.exe'
    $configDir = Join-Path $temp 'User\Config'
    New-Item -ItemType Directory -Path $configDir | Out-Null
    $bmsConfig = Join-Path $configDir 'Falcon BMS User.cfg'
    [IO.File]::WriteAllText($bmsConfig,'set g_bTacviewRealTime 0')
    [IO.File]::WriteAllLines($profile, @("$port1", $events, $releaseTarget))
    [IO.File]::WriteAllText($bad, 'exit 19')
    [IO.File]::WriteAllText($scriptPath, @'
param([string]$Events,[string]$Label)
Add-Content -LiteralPath $Events -Value ('MAIN|' + $Label + '|' + (Get-Location).Path)
'@)
    [IO.File]::WriteAllText($sidecar, @'
param([int]$Port,[string]$Events)
$server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Port)
Add-Content -LiteralPath $Events -Value ("SIDE|" + $PID + "|" + (Get-Location).Path)
$server.Start()
try { Start-Sleep -Seconds 25 } finally { $server.Stop() }
'@)
    # This fake driver reads and writes state only in the fixture directory.
    $driver = @'
using System;
using System.IO;
using System.Collections.Generic;
class CloakFixture {
    static int Main(string[] args) {
        string root = AppDomain.CurrentDomain.BaseDirectory;
        for (int i=0; i<args.Length; i++) {
            string cmd = args[i];
            string group = cmd.Split('-')[2];
            string file = Path.Combine(root, "mock " + group);
            if (cmd == "--dev-gaming") { Console.WriteLine("[]"); continue; }
            if (cmd.EndsWith("-state")) { Console.WriteLine(File.ReadAllText(file)); continue; }
            if (group == "cloak" || group == "inv") { File.WriteAllText(file,cmd); continue; }
            var entries = new List<string>(File.Exists(file) ? File.ReadAllLines(file) : new string[0]);
            if (cmd.EndsWith("-list")) {
                foreach (string x in entries) Console.WriteLine((group == "app" ? "--app-reg" : "--dev-hide") + " \"" + x + "\"");
            } else {
                string x = args[++i];
                if (cmd.EndsWith("-reg") || cmd.EndsWith("-hide")) entries.Add(x); else entries.Remove(x);
                File.WriteAllLines(file,entries);
            }
        }
        return 0;
    }
}
'@
    Add-Type -TypeDefinition $driver -OutputAssembly $cli -OutputType ConsoleApplication
    $cloak = Join-Path $temp 'mock cloak'
    [IO.File]::WriteAllText($cloak, '--cloak-on')
    $env:LOCALAPPDATA = Join-Path $temp 'Local data'
    $recovery = Join-Path $env:LOCALAPPDATA 'RampStart\target-hidhide-restore.json'
    $cockpit = @{
        Target = $scriptPath; Arguments = ('"{0}" "{1}"' -f $events,$literalArgument); WorkingDirectory = $working
        TargetProfile = @{ Executable = $targetGui; Profile = $profile; ReadyPort = $port1; SuspendHidHide = $true; HidHideExecutable = $cli }
        LogitechExecutable = $lgs
        Companions = @(
            @{ Enabled = $false; Name = 'Uninstalled'; Path = 'unconfigured' },
            @{ Name = 'Bridge'; Path = $companion; Arguments = ('serve "{0}" "{1}"' -f $events,$releaseHelpers); ReuseExisting = $true; CloseWithSession = $true },
            @{ Name = 'Ordered script'; Path = $sidecar; Arguments = ('{0} "{1}"' -f $port2,$events); WorkingDirectory = $working; ReadyPort = $port2; CloseWithSession = $true }
        )
        FalconRoot = $temp; EnableBmsTacview = $true
    }
    Save-Route $cockpit
    $check = & $runner -Simulator BMS -SettingsPath $settings | ConvertFrom-Json
    Assert ($check.Mutated -eq $false -and $check.Helpers.Count -eq 4) 'Check did not report the enabled cockpit helpers.'
    Assert ($check.Helpers[0] -eq [IO.Path]::GetFileName($lgs) -and $check.Helpers[1] -eq [IO.Path]::GetFileName($targetGui)) 'LGS must start before the TARGET profile'
    Assert (-not [IO.File]::Exists($events) -and -not [IO.File]::Exists($recovery)) 'Check started a helper or suspended HidHide.'
    Assert ([IO.File]::ReadAllText($bmsConfig) -ceq 'set g_bTacviewRealTime 0') 'Check changed Tacview.'

    $existing = [Diagnostics.Process]::Start($companion,('serve "{0}" "{1}"' -f $events,$releaseHelpers))
    try {
        $output = & $runner -Simulator BMS -Action Launch -SettingsPath $settings
        $lines = @(Get-Content -LiteralPath $events)
        Assert (($output -join ' ') -match 'Reusing Bridge') 'A running companion was not reused.'
        Assert (-not $existing.HasExited) 'Cleanup stopped the pre-existing companion.'
        $targetEvent = @($lines | Where-Object { $_ -like 'TARGET|*' })[0]
        Assert ($targetEvent -eq "TARGET|$profileParent|$profile") 'TARGET arguments or default working directory were wrong.'
        Assert ($lines[-1] -eq "MAIN|$literalArgument|$working") 'The session script ran out of order or received incorrect arguments.'
        $side = @($lines | Where-Object { $_ -like 'SIDE|*' })[0] -split '\|'
        Assert ($side[2] -eq $working) 'The companion script working directory was ignored.'
        Assert (-not (Get-Process -Id ([int]$side[1]) -ErrorAction SilentlyContinue)) 'Owned companion was left running.'
        Assert ([IO.File]::ReadAllText($bmsConfig) -match 'g_bTacviewRealTime 1') 'BMS launch did not apply the selected Tacview setting.'
        Assert ([IO.File]::Exists($recovery) -and [IO.File]::ReadAllText($cloak) -eq '--cloak-off') 'An open TARGET lost its recovery snapshot.'
        # A second attempt must block before touching the existing profile.
        Assert-Failure { Launch-Route } 'existing TARGET'
        [IO.File]::WriteAllText($releaseTarget,'go')
        Wait-Process -Name ([IO.Path]::GetFileNameWithoutExtension($targetGui)) -Timeout 8 -ErrorAction SilentlyContinue

        # Let the next mock profile exit normally with the main script. The retained cloak must be restored.
        Remove-Item -LiteralPath $releaseTarget
        [IO.File]::AppendAllText($scriptPath, [Environment]::NewLine + @'
$stop = Join-Path $PSScriptRoot 'release target'
if ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'mock cloak')) -ne '--cloak-on') { exit 21 }
[IO.File]::WriteAllText($stop,'go')
Start-Sleep -Milliseconds 300
'@)
        $output = Launch-Route
        Assert (($output -join ' ') -match 'Reusing mock LCore') 'Logitech Gaming Software was launched twice.'
        Assert (-not [IO.File]::Exists($recovery) -and [IO.File]::ReadAllText($cloak) -eq '--cloak-on') 'Normal shutdown did not recover the saved cloak.'

        # A failed readiness check unwinds the earlier owned sidecar and skips the simulator.
        Remove-Item -LiteralPath $events
        $cockpit.TargetProfile = $null
        $cockpit.Companions += @{ Path = $bad; ReadyPort = (Get-FreePort); CloseWithSession = $true }
        Save-Route $cockpit
        Assert-Failure { Launch-Route } 'code 19'
        $lines = @(Get-Content -LiteralPath $events)
        $side = @($lines | Where-Object { $_ -like 'SIDE|*' })[0] -split '\|'
        Assert (-not (Get-Process -Id ([int]$side[1]) -ErrorAction SilentlyContinue)) 'Startup failure leaked an owned helper.'
        Assert (-not ($lines -like 'MAIN|*') -and -not $existing.HasExited) 'Failed startup launched the game or stopped an existing helper.'
    } finally {
        [IO.File]::WriteAllText($releaseTarget,'go')
        [IO.File]::WriteAllText($releaseHelpers,'go')
        $null = $existing.WaitForExit(5000)
        $existing.Dispose()
        foreach ($exe in $targetGui,$lgs) {
            Wait-Process -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -Timeout 5 -ErrorAction SilentlyContinue
        }
    }

    $lamp = Join-Path $temp 'lamp.ps1'
    $restore = Join-Path $temp 'restore.ps1'
    [IO.File]::WriteAllText($lamp, 'Set-Content (Join-Path $PSScriptRoot "lamp outcome") "ok"')
    [IO.File]::WriteAllText($restore, 'Set-Content (Join-Path $PSScriptRoot "restore outcome") $env:RAMPSTART_ROUTE_FILE; Write-Output "fixture restore complete"')
    Save-Route @{ Target = 'missing.exe'; Companions = @(@{ Path = 'missing.exe' }); LampTestScript = $lamp; RestoreScript = $restore }
    foreach ($act in 'LampTest','Restore') { $report = & $runner -Simulator BMS -Action $act -SettingsPath $settings }
    Assert ([IO.File]::Exists((Join-Path $temp 'lamp outcome')) -and [IO.File]::Exists((Join-Path $temp 'restore outcome'))) 'Maintenance routing used unrelated prerequisites.'
    Assert ((Get-Content -LiteralPath (Join-Path $temp 'restore outcome')) -eq $settings -and $report -contains 'fixture restore complete') 'Maintenance did not receive its route or return script output.'
    Save-Route @{ Target = $fixture }
    Assert-Failure { & $runner -Simulator DCS -Action Restore -SettingsPath $settings } 'Configure RestoreScript'

    # A native MSFS route can apply the full policy without starting TARGET.
    $probe = Join-Path $temp 'native visibility.ps1'
    [IO.File]::WriteAllText($probe, @'
if ((Get-Content (Join-Path $PSScriptRoot 'mock cloak')) -ne '--cloak-on') { exit 41 }
if ((Get-Content (Join-Path $PSScriptRoot 'mock inv')) -ne '--inv-on') { exit 42 }
if ((Get-Content (Join-Path $PSScriptRoot 'mock dev')) -ne 'HID\NATIVE') { exit 43 }
'@)
    [IO.File]::WriteAllText((Join-Path $temp 'mock inv'),'--inv-off')
    [IO.File]::WriteAllText((Join-Path $temp 'mock dev'),'HID\PRIOR')
    [IO.File]::WriteAllText($cloak,'--cloak-off')
    $policy = @{ Executable=$cli; Applications=@($fixture); Devices=@('HID\NATIVE'); Products=@() }
    Save-Route @{ Target=$probe; HidHideFlight=$policy }
    $result = & $runner -Simulator MSFS2024 -Action Check -SettingsPath $settings | ConvertFrom-Json
    Assert (!$result.Mutated -and ![IO.File]::Exists($recovery)) 'Checking a full policy wrote a journal'
    $legacyRecovery = Join-Path $env:LOCALAPPDATA 'FalconBMS-HidHide\restore.json'
    [void][IO.Directory]::CreateDirectory((Split-Path $legacyRecovery -Parent))
    [IO.File]::WriteAllText($legacyRecovery,'retained private recovery fixture')
    Assert-Failure { & $runner -Simulator MSFS2024 -Action Launch -SettingsPath $settings } 'unfinished controller recovery'
    Assert (![IO.File]::Exists($recovery) -and [IO.File]::ReadAllText($legacyRecovery) -ceq 'retained private recovery fixture') 'Overwrote an interrupted private session'
    $legacyCloak = Join-Path $env:LOCALAPPDATA 'FlightSimLauncher\target-hidhide-restore.json'
    [void][IO.Directory]::CreateDirectory((Split-Path $legacyCloak -Parent))
    [IO.File]::WriteAllText($legacyCloak,'{"Cloak":"invalid"}')
    @{Cloak=$false; Inverse=$true; Apps=@($probe); Devices=@('HID\LEGACY')} |
        ConvertTo-Json | Set-Content -LiteralPath $legacyRecovery -Encoding UTF8
    Assert-Failure { & $runner -Simulator MSFS2024 -Action Restore -SettingsPath $settings } 'Invalid HidHide recovery file'
    Assert ([IO.File]::Exists($legacyRecovery) -and [IO.File]::Exists($legacyCloak) -and
        (Get-Content (Join-Path $temp 'mock inv')) -eq '--inv-off') 'A malformed outer journal allowed a partial restore'
    [IO.File]::WriteAllText($legacyCloak,'{"Cloak":true}')
    & $runner -Simulator MSFS2024 -Action Restore -SettingsPath $settings | Out-Null
    Assert (![IO.File]::Exists($legacyRecovery) -and ![IO.File]::Exists($legacyCloak) -and (Get-Content $cloak) -eq '--cloak-on' -and
        (Get-Content (Join-Path $temp 'mock inv')) -eq '--inv-on' -and (Get-Content (Join-Path $temp 'mock app')) -eq $probe -and
        (Get-Content (Join-Path $temp 'mock dev')) -eq 'HID\LEGACY') 'Failed to restore the nested legacy journals in order'
    [IO.File]::WriteAllText($cloak,'--cloak-off')
    [IO.File]::WriteAllText((Join-Path $temp 'mock inv'),'--inv-off')
    [IO.File]::WriteAllText((Join-Path $temp 'mock dev'),'HID\PRIOR')
    & $runner -Simulator MSFS2024 -Action Launch -SettingsPath $settings | Out-Null
    Assert (![IO.File]::Exists($recovery) -and [IO.File]::ReadAllText($cloak) -eq '--cloak-off' -and
        (Get-Content (Join-Path $temp 'mock inv')) -eq '--inv-off' -and (Get-Content (Join-Path $temp 'mock dev')) -eq 'HID\PRIOR') 'Native MSFS failed to restore the original flight policy'
    # Recovery remains possible after the pilot turns the feature off, even from the executable alone.
    @{ Cloak=$true; Inverse=$true; Applications=@(); Devices=@('HID\PREVIOUS'); HidHideExecutable=$cli } |
        ConvertTo-Json | Set-Content -LiteralPath $recovery -Encoding UTF8
    Save-Route @{ Target=$probe }
    & $runner -Simulator MSFS2024 -Action Restore -SettingsPath $settings | Out-Null
    Assert (![IO.File]::Exists($recovery) -and (Get-Content (Join-Path $temp 'mock dev')) -eq 'HID\PREVIOUS' -and
        (Get-Content (Join-Path $temp 'mock inv')) -eq '--inv-on') 'Built-in full recovery after disabling the policy failed'

    # Substitute every process lookup for this test of switching. It must never close a desktop app.
    & {
        $processMap = @{}
        $closeLog = [Collections.Generic.List[string]]::new()
        function Get-Process { param($Name,$ErrorAction)
            if ($processMap.ContainsKey($Name) -and !$processMap[$Name].HasExited) { $processMap[$Name] }
        }
        foreach ($name in 'FalconBMS.Launcher','TARGETGUI','TARGETScriptEditor','DCS') {
            $fake = [pscustomobject]@{ Name=$name; HasExited=$false; SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId }
            $fake | Add-Member ScriptMethod CloseMainWindow { $closeLog.Add($this.Name); return $false }
            $fake | Add-Member ScriptMethod WaitForExit {param($ms) return $this.HasExited}
            $fake | Add-Member ScriptMethod Kill { $this.HasExited=$true }
            $fake | Add-Member ScriptMethod Dispose {}
            $processMap[$name] = $fake
        }
        $switch = @{Target=$fixture; Arguments=('record "{0}" "switch"' -f $record); CloseStaleLaunchers=$true}
        Save-Route $switch
        Assert-Failure { Launch-Route } 'Close the running process'
        Assert ($closeLog.Count -eq 0) 'Switch touched a process while a game was running'
        $processMap.DCS.HasExited=$true
        Assert-Failure { Launch-Route } 'existing TARGET editor'
        Assert ($closeLog.Count -eq 0) 'Switch did not preserve the open editor and launchers'
        $switch.CloseTargetEditor=$true
        Save-Route $switch
        Launch-Route | Out-Null
        Assert (($closeLog -join ',') -eq 'FalconBMS.Launcher,TARGETGUI,TARGETScriptEditor') 'Switch did not close the BMS window first or honor the editor preference'
    }

    # Script-only routes may call the original blocking coordinator in another process.
    $delegated = Join-Path $temp 'delegated legacy session.ps1'
    [IO.File]::WriteAllText($delegated, @'
$lock = [Threading.Mutex]::new($false,'Local\FlightSimLauncher.Session')
try { if (!$lock.WaitOne(0)) { exit 32 }; $lock.ReleaseMutex() } finally { $lock.Dispose() }
'@)
    Save-Route @{Target=$delegated}
    Launch-Route | Out-Null
    Save-Route @{Target=$fixture; FoxVoxVrMic=$true; FoxVoxMicFollowsTool=$true
        Companions=@(@{ BmsRole='FoxVox'; Name='FoxVox'; Enabled=$false; Path='' }) }
    Assert ((& $runner -Simulator BMS -SettingsPath $settings | ConvertFrom-Json).Status -eq 'Ready') 'Unchecked FoxVox still required a microphone target'
    Save-Route @{Target=$fixture; FoxVoxVrMic=$true; FoxVoxExecutable=$fixture; FalconRoot=$temp}
    Assert ((& $runner -Simulator BMS -SettingsPath $settings | ConvertFrom-Json).Status -eq 'Ready') 'Existing standalone microphone routes require a FoxVox tool'
}

New-Item -ItemType Directory -Path $working -Force | Out-Null
try {
    $source = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
class FlightFixture {
    static void WaitForFile(string path) {
        var clock = Stopwatch.StartNew();
        while (!File.Exists(path) && clock.Elapsed.TotalSeconds < 40) Thread.Sleep(50);
    }
    static int Main(string[] args) {
        if (args.Length == 0) {
            WaitForFile(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"release helpers"));
        } else if (args[0] == "-r") {
            var rows = File.ReadAllLines(args[1]);
            var listener = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, int.Parse(rows[0]));
            File.AppendAllText(rows[1], "TARGET|" + Environment.CurrentDirectory + "|" + args[1] + Environment.NewLine);
            listener.Start();
            if (rows.Length > 3) {
                var clock = Stopwatch.StartNew();
                while (!listener.Pending() && !File.Exists(rows[2]) && clock.Elapsed.TotalSeconds < 15) Thread.Sleep(25);
                if (listener.Pending()) using (var client = listener.AcceptTcpClient()) {
                    client.ReceiveTimeout = 3000;
                    var stream = client.GetStream();
                    File.WriteAllText(rows[3], stream.ReadByte() + "," + stream.ReadByte() + "," + stream.ReadByte());
                }
            } else WaitForFile(rows[2]);
            listener.Stop();
        } else if (args[0] == "serve") {
            File.AppendAllText(args[1], "BRIDGE" + Environment.NewLine);
            WaitForFile(args[2]);
        } else if (args[0] == "record") {
            File.WriteAllLines(args[1], new[] { Environment.CurrentDirectory, args[2] });
        } else if (args[0] == "wait") {
            File.WriteAllText(args[1], "ready");
            WaitForFile(args[2]);
        } else if (args[0] == "store") {
            File.WriteAllText(args[5], Process.GetCurrentProcess().Id.ToString());
            using (Process.Start(args[1], "wait \"" + args[2] + "\" \"" + args[3] + "\"")) {}
            WaitForFile(args[4]);
        } else {
            return 17;
        }
        return 0;
    }
}
'@
    Add-Type -TypeDefinition $source -OutputAssembly $fixture -OutputType WindowsApplication
    Copy-Item -LiteralPath $fixture -Destination $game
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($shortcut)
    $link.TargetPath = $game
    $link.Arguments = 'wait "{0}" "{1}"' -f $ready, $releaseGame
    $link.WorkingDirectory = $working
    $link.Save()

    $literalArgument = 'a space & $(example)'
    $route = @{ Target = $fixture; Arguments = ('record "{0}" "{1}"' -f $record, $literalArgument) }
    Save-Route $route
    $original = [IO.File]::ReadAllText($settings)
    foreach ($sim in 'BMS', 'DCS', 'WarThunder', 'MSFS2024') {
        $result = & $runner -Simulator $sim -SettingsPath $settings | ConvertFrom-Json
        Assert ($result.Status -eq 'Ready' -and $result.Mutated -eq $false -and $result.Simulator -eq $sim) 'Unexpected default Check result.'
    }
    Assert (-not [IO.File]::Exists($record)) 'Check started the executable.'
    Assert ($original -ceq [IO.File]::ReadAllText($settings)) 'Check changed the settings file.'

    # The original coordinator owns its mutex throughout a flight, even during
    # storefront handoff when its game process has not appeared yet.
    $legacyFlight = [Threading.Mutex]::new($false, 'Local\FlightSimLauncher.Session')
    if (!$legacyFlight.WaitOne(0)) { $legacyFlight.Dispose(); throw 'Close the active Flight Sim Launcher session before running these fixtures.' }
    try {
        $blocked = Start-SessionFixture
        try {
            Assert ($blocked.WaitForExit(5000) -and $blocked.ExitCode -ne 0 -and $blocked.StandardError.ReadToEnd() -match 'previous Flight Sim Launcher session') 'A private flight did not block the public launcher'
        } finally { $blocked.Dispose() }
    } finally { $legacyFlight.ReleaseMutex(); $legacyFlight.Dispose() }
    Assert (![IO.File]::Exists($record)) 'Private session guard started the simulator'

    Save-Route @{ Target = (Join-Path $temp 'missing.exe') }
    Assert-Failure { Check-Route } 'Target was not found'
    Save-Route @{ Target = $settings }
    Assert-Failure { Check-Route } 'Target must use'
    Save-Route @{ Target = 'relative.exe' }
    Assert-Failure { Check-Route } 'full path'
    Save-Route @{ Target = $fixture; Arguments = @('a','b') }
    Assert-Failure { Check-Route } 'must be a string'
    Save-Route @{ Target=$fixture; LegacyHelperLocks=@('Global\unrelated') }
    Assert-Failure { Check-Route } 'named Local'
    Save-Route @{ Target=$fixture; LegacyHelperLocks=@('Local\RampStart.FlightSession') }
    Assert-Failure { Check-Route } 'named Local'
    Save-Route @{ Target = $fixture; WorkingDirectory = $record }
    Assert-Failure { Check-Route } 'WorkingDirectory was not found'
    Save-Route @{ Target = $fixture; ProcessName = 'wrong\path.exe' }
    Assert-Failure { Check-Route } 'ProcessName'
    Save-Route @{ Target = $shortcut }
    Assert-Failure { Check-Route } 'requires .*ProcessName'
    Save-Route @{ Target = $shortcut; Arguments = 'extra'; ProcessName = 'DCS' }
    Assert-Failure { Check-Route } 'in the shortcut itself'

    # The real active-simulator guard must apply to test launches too.
    if (Get-Process -Name 'Falcon BMS',FalconBMS.Launcher,FalconBMS_Alternative_Launcher,DCS,aces,FlightSimulator2024 -ErrorAction SilentlyContinue) {
        throw 'File checks passed. Close the running simulator to exercise the fixture launches.'
    }
    Save-Route $route
    Launch-Route | Out-Null
    $lines = [IO.File]::ReadAllLines($record)
    Assert ($lines[0] -eq $temp -and $lines[1] -ceq $literalArgument) 'Lost the default directory or literal argument.'
    $route.WorkingDirectory = $working
    Save-Route $route
    Launch-Route | Out-Null
    Assert ([IO.File]::ReadAllLines($record)[0] -eq $working) 'Explicit working directory was ignored.'
    Save-Route @{ Target = $fixture; Arguments = 'fail' }
    Assert-Failure { Launch-Route } 'code 17'

    # Verify a pre-existing configured game blocks a fresh coordinator.
    $starterProcess = [Diagnostics.Process]::Start($game, ('wait "{0}" "{1}"' -f $ready, $releaseGame))
    Save-Route @{ Target = $fixture; Arguments = 'fail'; ProcessName = [IO.Path]::GetFileName($game) }
    Assert-Failure { Launch-Route } 'Close the running process'
    Assert (-not $starterProcess.HasExited) 'A running game was interrupted.'
    [IO.File]::WriteAllText($releaseGame, 'go')
    Assert ($starterProcess.WaitForExit(5000)) 'Fixture game failed to exit.'
    $starterProcess.Dispose()
    $starterProcess = $null
    Remove-Item -LiteralPath $ready, $releaseGame
    Assert-Failure { Launch-Route } 'starter exited with code 17'

    # Hold the lock across a store handoff, then release it while the store is still running.
    $gameName = [IO.Path]::GetFileNameWithoutExtension($game)
    Save-Route @{
        Target = $fixture
        Arguments = ('store "{0}" "{1}" "{2}" "{3}" "{4}"' -f $game, $ready, $releaseGame, $releaseStarter, $storePid)
        ProcessName = "$gameName.exe"
        LegacyHelperLocks = @("Local\FixtureFlight$id")
    }
    $session = Start-SessionFixture
    Wait-ForGame
    foreach ($name in 'Local\FlightSimLauncher.Session','Local\ViperFalconHidHideSession',"Local\FixtureFlight$id") {
        $legacyLock = [Threading.Mutex]::OpenExisting($name)
        try {
            if ($legacyLock.WaitOne(0)) { $legacyLock.ReleaseMutex(); throw 'A previous launcher or helper could start during this RampStart session.' }
        } finally { $legacyLock.Dispose() }
    }
    $starterProcess = [Diagnostics.Process]::GetProcessById([int][IO.File]::ReadAllText($storePid))
    Assert-Failure { Launch-Route } 'already running'
    Assert ((Check-Route | ConvertFrom-Json).Status -eq 'Ready') 'Check was blocked by a session.'
    Start-Sleep -Milliseconds 350
    [IO.File]::WriteAllText($releaseGame, 'go')
    Assert-SessionFinished
    Assert (-not $starterProcess.HasExited) 'Coordinator ended the storefront.'
    [IO.File]::WriteAllText($releaseStarter, 'go')
    Assert ($starterProcess.WaitForExit(5000)) 'Fixture store failed to exit.'
    $starterProcess.Dispose()
    $starterProcess = $null
    $session.Dispose()
    $session = $null
    Remove-Item -LiteralPath $ready, $releaseGame

    Save-Route @{ Target = $shortcut; ProcessName = $gameName }
    $session = Start-SessionFixture
    Wait-ForGame
    Start-Sleep -Milliseconds 350
    Assert (-not $session.HasExited) 'Coordinator did not follow the shortcut game.'
    [IO.File]::WriteAllText($releaseGame, 'go')
    Assert-SessionFinished
    Test-CockpitHelpers
    # BMS Launcher V3 can save bindings after the simulator closes. The
    # session must protect the controller profile in both exit orders.
    $bmsLauncher = Join-Path $temp 'FalconBMS.Launcher.exe'
    Copy-Item -LiteralPath $fixture -Destination $bmsLauncher
    $bmsLink = Join-Path $temp 'My BMS Launcher.lnk'
    $link = $shell.CreateShortcut($bmsLink)
    $link.TargetPath = $bmsLauncher
    $link.Arguments = 'store "{0}" "{1}" "{2}" "{3}" "{4}"' -f $game,$ready,$releaseGame,$releaseStarter,$storePid
    $link.Save()
    foreach ($launcherFirst in $false,$true) {
        foreach ($file in $ready,$releaseGame,$releaseStarter) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
        if ($launcherFirst) { Save-Route @{ Target = $bmsLauncher; Arguments = $link.Arguments; ProcessName = $gameName } }
        else { Save-Route @{ Target = $bmsLink; ProcessName = $gameName } }
        $session.Dispose()
        $session = Start-SessionFixture 'BMS'
        Wait-ForGame
        $first, $second = if ($launcherFirst) { $releaseStarter,$releaseGame } else { $releaseGame,$releaseStarter }
        [IO.File]::WriteAllText($first,'go')
        Assert (-not $session.WaitForExit(2500)) 'BMS controller session ended while its launcher or game was still open.'
        [IO.File]::WriteAllText($second,'go')
        Assert-SessionFinished
    }
    # Exercise the stock receiver cleanup using only an owned fixture listening on loopback.
    $fixtureGui = Join-Path $temp 'TARGETGUI.exe'
    $stockProfile = Join-Path $temp 'FalconBMS.tmc'
    $frame = Join-Path $temp 'quit frame'
    if (([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()).Port -contains 2323) {
        throw 'Port 2323 must be free for the owned LED receiver fixture.'
    }
    [IO.File]::Delete($releaseTarget)
    Copy-Item -LiteralPath $fixture -Destination $fixtureGui
    [IO.File]::WriteAllLines($stockProfile,@('2323',(Join-Path $temp 'stock events'),$releaseTarget,$frame))
    Save-Route @{ Target = $fixture; Arguments = ('record "{0}" "ok"' -f $record); TargetProfile = @{ Executable = $fixtureGui; Profile = $stockProfile; ReadyPort = 2323 } }
    try {
        $otherReceiver = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,29914)
        try {
            $otherReceiver.Start()
            Assert-Failure { & $runner -Simulator BMS -Action Launch -SettingsPath $settings } 'already uses port 29914'
            Assert (![IO.File]::Exists((Join-Path $temp 'stock events'))) 'A competing receiver still let TARGET launch'
        } finally { $otherReceiver.Stop() }
        & $runner -Simulator BMS -Action Launch -SettingsPath $settings | Out-Null
        Assert ([IO.File]::Exists($frame) -and [IO.File]::ReadAllText($frame) -eq '3,0,113') 'Normal flight shutdown missed the final LED clear frame.'
    } finally {
        [IO.File]::WriteAllText($releaseTarget,'go')
        Wait-Process -Name TARGETGUI -Timeout 5 -ErrorAction SilentlyContinue
    }
    Write-Output 'PASS: native launch, shortcuts and handoff; read-only preflight; helper ordering, readiness, ownership and failure cleanup; TARGET/HidHide recovery, Logitech reuse, Tacview and maintenance scripts.'
} finally {
    $env:LOCALAPPDATA = $localData
    [IO.File]::WriteAllText($releaseGame, 'go')
    [IO.File]::WriteAllText($releaseStarter, 'go')
    if ($starterProcess) { $null = $starterProcess.WaitForExit(5000); $starterProcess.Dispose() }
    if ($session) { $null = $session.WaitForExit(5000); $session.Dispose() }
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    $expected = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) "RampStart test $id"))
    if ($resolved -eq $expected) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
