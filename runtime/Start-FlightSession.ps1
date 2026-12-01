# Run from Windows PowerShell 5.1 or later.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('BMS', 'DCS', 'WarThunder', 'MSFS2024')][string]$Simulator,
    [ValidateSet('Check', 'Launch')][string]$Action = 'Check',
    [Parameter(Mandatory)][string]$SettingsPath
)

$ErrorActionPreference = 'Stop'
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }

function Get-RouteString($Route, [string]$Name) {
    $field = $Route.PSObject.Properties[$Name]
    if ($null -eq $field -or $null -eq $field.Value) { return '' }
    if ($field.Value -isnot [string]) { throw "The route field '$Name' must be a string." }
    return $field.Value
}

function Get-LocalPath([string]$Value, [string]$Field, [string]$PathType) {
    if ($Value -notmatch '^[A-Za-z]:[\\/]' -or $Value.Substring(2).Contains(':')) {
        throw "$Field must be a full path on a local drive."
    }
    $path = [IO.Path]::GetFullPath($Value)
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
    if ($drive.DriveType -eq 'Network') { throw "$Field must be on a local drive." }
    if (-not (Test-Path -LiteralPath $path -PathType $PathType)) { throw "$Field was not found: $path" }
    return $path
}

function Test-ProcessRunning([string]$Name) {
    $matchesByName = [Diagnostics.Process]::GetProcessesByName($Name)
    try { return $matchesByName.Length -gt 0 }
    finally { foreach ($process in $matchesByName) { $process.Dispose() } }
}

$json = Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8
if (-not $json -or -not $json.TrimStart().StartsWith('{')) { throw 'The route file must contain a JSON object.' }
$route = $json | ConvertFrom-Json
$target = Get-LocalPath (Get-RouteString $route 'Target') 'Target' 'Leaf'
$extension = [IO.Path]::GetExtension($target)
if ($extension -notin '.exe', '.lnk') { throw 'Target must be an executable (.exe) or Windows shortcut (.lnk).' }
$arguments = Get-RouteString $route 'Arguments'
$directory = (Get-RouteString $route 'WorkingDirectory').Trim()
$game = (Get-RouteString $route 'ProcessName').Trim()
if ($game -eq '.exe' -or $game -match '[\x00-\x1f<>:"/\\|?*\[\]]' -or $game -in '.', '..' -or $game.EndsWith('.') -or $game.EndsWith(' ')) {
    throw 'ProcessName must be a process name such as DCS or Falcon BMS, optionally ending in .exe.'
}
if ($game.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $game = $game.Substring(0, $game.Length - 4) }
if ($extension -eq '.lnk') {
    if ($arguments -or $directory) { throw 'Set arguments and working directory in the shortcut itself.' }
    if (-not $game) { throw 'A shortcut requires the final simulator ProcessName so RampStart can follow it.' }
} elseif ($directory) {
    $directory = Get-LocalPath $directory 'WorkingDirectory' 'Container'
} else {
    $directory = [IO.Path]::GetDirectoryName($target)
}

if ($Action -eq 'Check') {
    [pscustomobject]@{ Simulator = $Simulator; Status = 'Ready'; Mutated = $false; Target = $target } |
        ConvertTo-Json -Compress
    return
}

$mutex = [Threading.Mutex]::new($false, 'Local\RampStart.FlightSession')
$locked = $false
$starter = $null
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another RampStart session is already running.' }
    $targetName = [IO.Path]::GetFileNameWithoutExtension($target)
    $expected = if ($game) { $game } else { $targetName }
    foreach ($name in (@('Falcon BMS', 'DCS', 'aces', 'FlightSimulator2024', $expected) | Select-Object -Unique)) {
        if (Test-ProcessRunning $name) { throw "Close the running process '$name' before starting a session." }
    }

    $start = [Diagnostics.ProcessStartInfo]::new($target)
    # Launch through Windows so a persistent storefront does not inherit the UI's output pipes.
    $start.UseShellExecute = $true
    if ($extension -eq '.exe') {
        $start.WorkingDirectory = $directory
        $start.Arguments = $arguments
    }
    Write-Output "Launching $Simulator."
    $starter = [Diagnostics.Process]::Start($start)
    if (-not $starter -and -not $game) {
        throw 'Windows returned no process to follow. Set ProcessName to the final simulator process for this launch command.'
    }
    if ($starter -and $extension -eq '.exe' -and (-not $game -or $game -eq $targetName)) {
        $starter.WaitForExit()
        if ($starter.ExitCode -ne 0) { throw "$targetName exited with code $($starter.ExitCode)." }
        if (-not $game) { return }
    } else {
        # Shell activation can return no process or an existing store client. Follow the game by name.
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-ProcessRunning $game)) {
            if ($starter -and $extension -eq '.exe' -and $starter.HasExited -and $starter.ExitCode -ne 0) {
                throw "The starter exited with code $($starter.ExitCode) before '$game' appeared."
            }
            if ($clock.Elapsed.TotalMinutes -ge 5) {
                throw "Timed out waiting for '$game'. Check ProcessName and the usual launch command."
            }
            Start-Sleep -Milliseconds 250
        }
    }
    # Allow a short same-name process handoff during game startup or shutdown.
    $quiet = [Diagnostics.Stopwatch]::StartNew()
    while ($quiet.Elapsed.TotalSeconds -lt 2) {
        if (Test-ProcessRunning $game) { $quiet.Restart() }
        Start-Sleep -Milliseconds 250
    }
} finally {
    if ($null -ne $starter) { $starter.Dispose() }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
