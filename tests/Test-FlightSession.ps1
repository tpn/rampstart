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
    $Route | ConvertTo-Json | Set-Content -LiteralPath $settings -Encoding UTF8
}
function Check-Route { & $runner -Simulator DCS -SettingsPath $settings }
function Launch-Route { & $runner -Simulator DCS -Action Launch -SettingsPath $settings }
function Start-SessionFixture {
    $start = [Diagnostics.ProcessStartInfo]::new($windowsPowerShell)
    $start.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Simulator DCS -Action Launch -SettingsPath "{1}"' -f $runner, $settings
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
        if (args[0] == "record") {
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

    Save-Route @{ Target = (Join-Path $temp 'missing.exe') }
    Assert-Failure { Check-Route } 'Target was not found'
    Save-Route @{ Target = $settings }
    Assert-Failure { Check-Route } 'executable .*shortcut'
    Save-Route @{ Target = 'relative.exe' }
    Assert-Failure { Check-Route } 'full path'
    Save-Route @{ Target = $fixture; Arguments = @('a','b') }
    Assert-Failure { Check-Route } 'must be a string'
    Save-Route @{ Target = $fixture; WorkingDirectory = $record }
    Assert-Failure { Check-Route } 'WorkingDirectory was not found'
    Save-Route @{ Target = $fixture; ProcessName = 'wrong\path.exe' }
    Assert-Failure { Check-Route } 'ProcessName'
    Save-Route @{ Target = $shortcut }
    Assert-Failure { Check-Route } 'requires .*ProcessName'
    Save-Route @{ Target = $shortcut; Arguments = 'extra'; ProcessName = 'DCS' }
    Assert-Failure { Check-Route } 'in the shortcut itself'

    # The real active-simulator guard must apply to test launches too.
    if (Get-Process -Name 'Falcon BMS',DCS,aces,FlightSimulator2024 -ErrorAction SilentlyContinue) {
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
    }
    $session = Start-SessionFixture
    Wait-ForGame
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
    Write-Output 'PASS: read-only checks, validation, literal arguments, working directories, exit codes, active-game guard, session lock, storefront handoff and Windows shortcut.'
} finally {
    [IO.File]::WriteAllText($releaseGame, 'go')
    [IO.File]::WriteAllText($releaseStarter, 'go')
    if ($starterProcess) { $null = $starterProcess.WaitForExit(5000); $starterProcess.Dispose() }
    if ($session) { $null = $session.WaitForExit(5000); $session.Dispose() }
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    $expected = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) "RampStart test $id"))
    if ($resolved -eq $expected) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
