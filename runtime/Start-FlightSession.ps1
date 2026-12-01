# Run from Windows PowerShell 5.1 or later.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('BMS', 'DCS', 'WarThunder', 'MSFS2024')][string]$Simulator,
    [ValidateSet('Check', 'Launch', 'LampTest', 'Restore')][string]$Action = 'Check',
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

function Get-Boolean($Spec, [string]$Field, [bool]$Default) {
    $property = $Spec.PSObject.Properties[$Field]
    if (-not $property -or $null -eq $property.Value) { return $Default }
    if ($property.Value -isnot [bool]) { throw "$Field must be a JSON boolean." }
    return $property.Value
}

function Get-ReadyPort($Spec) {
    $port = $Spec.ReadyPort
    if ($null -eq $port) { return 0 }
    if (($port -isnot [int] -and $port -isnot [long]) -or $port -lt 0 -or $port -gt 65535) {
        throw 'ReadyPort must be an integer from 0 to 65535 (0 disables the readiness check).'
    }
    return [int]$port
}

function Get-FilePath($Spec, [string]$Field, [string[]]$Extensions) {
    $path = Get-LocalPath (Get-RouteString $Spec $Field) $Field 'Leaf'
    if ([IO.Path]::GetExtension($path) -notin $Extensions) { throw "$Field must use one of: $($Extensions -join ', ')." }
    return $path
}

function Get-FeatureScript([string]$Name) {
    $path = Join-Path $PSScriptRoot $Name
    if (-not [IO.File]::Exists($path) -and $Name -in 'BmsTacview.ps1','TargetHidHide.ps1') {
        $path = Join-Path (Split-Path $PSScriptRoot -Parent) ('examples\' + $Name)
    }
    if (-not [IO.File]::Exists($path) -and $Name -eq 'TargetMaintenance.ps1') {
        $path = Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\maintenance\TargetMaintenance.ps1'
    }
    if (-not [IO.File]::Exists($path)) { throw "Missing coordinator component: $Name." }
    return $path
}

function New-AppSpec([string]$Kind, [string]$Path, $Options) {
    $cwd = (Get-RouteString $Options 'WorkingDirectory').Trim()
    if ($cwd) { $cwd = Get-LocalPath $cwd 'WorkingDirectory' 'Container' }
    elseif ([IO.Path]::GetExtension($Path) -ne '.lnk') {
        $cwd = [IO.Path]::GetDirectoryName($Path)
        if ($Kind -eq 'TARGET' -and [IO.Path]::GetFileName($cwd) -in 'x64','x86') {
            $cwd = [IO.Path]::GetDirectoryName($cwd)
        }
    }
    return [pscustomobject]@{
        Kind = $Kind
        Label = [IO.Path]::GetFileName($Path)
        Path = $Path
        Arguments = (Get-RouteString $Options 'Arguments')
        WorkingDirectory = $cwd
        ReadyPort = 0
        LampPort = 0
        CloseWithSession = $false
        ReuseExisting = $false
    }
}

function Get-Helpers($Route, [string]$Simulator) {
    $targetProfile = $Route.TargetProfile
    if ($null -ne $targetProfile) {
        if ($targetProfile -isnot [pscustomobject]) { throw 'TargetProfile must be a JSON object.' }
        $exe = Get-FilePath $targetProfile 'Executable' '.exe'
        $tmc = Get-FilePath $targetProfile 'Profile' '.tmc'
        $spec = New-AppSpec 'TARGET' $exe $targetProfile
        $spec.Arguments = '-r "' + $tmc + '"'
        $spec.ReadyPort = Get-ReadyPort $targetProfile
        $lampProfiles = @{ BMS = 'FalconBMS.tmc'; DCS = 'TMHotasLEDSync.tmc'; WarThunder = 'WarThunder.tmc' }
        $lampPorts = @{ BMS = 2323; DCS = 29914; WarThunder = 29915 }
        if ([IO.Path]::GetFileName($exe) -eq 'TARGETGUI.exe' -and [IO.Path]::GetFileName($tmc) -eq $lampProfiles[$Simulator] -and
            $spec.ReadyPort -eq $lampPorts[$Simulator]) { $spec.LampPort = $spec.ReadyPort }
        $spec.CloseWithSession = $true
        $spec
    }
    if (Get-RouteString $Route 'LogitechExecutable') {
        $exe = Get-FilePath $Route 'LogitechExecutable' '.exe'
        $spec = New-AppSpec 'Logitech' $exe ([pscustomobject]@{})
        $spec.ReuseExisting = $true
        $spec
    }
    if ($null -ne $Route.Companions -and $Route.Companions -isnot [array]) { throw 'Companions must be a JSON array.' }
    foreach ($entry in $Route.Companions) {
        if ($entry -isnot [pscustomobject]) { throw 'Each companion must be a JSON object.' }
        if (-not (Get-Boolean $entry 'Enabled' $true)) { continue }
        $path = Get-FilePath $entry 'Path' @('.exe','.ps1')
        $spec = New-AppSpec 'Companion' $path $entry
        $name = Get-RouteString $entry 'Name'
        if ($name) { $spec.Label = $name }
        $spec.ReadyPort = Get-ReadyPort $entry
        $spec.CloseWithSession = Get-Boolean $entry 'CloseWithSession' $false
        $spec.ReuseExisting = Get-Boolean $entry 'ReuseExisting' $false
        if ($spec.ReuseExisting -and [IO.Path]::GetExtension($path) -ne '.exe') {
            throw 'ReuseExisting requires an executable. Multiple scripts can share one PowerShell process name.'
        }
        $spec
    }
}

function Start-LocalApp($Spec) {
    $start = [Diagnostics.ProcessStartInfo]::new($Spec.Path)
    # A persistent storefront or companion must not inherit the UI's output pipes.
    $start.UseShellExecute = $true
    $start.WorkingDirectory = $Spec.WorkingDirectory
    $start.Arguments = $Spec.Arguments
    if ([IO.Path]::GetExtension($Spec.Path) -eq '.ps1') {
        $start.FileName = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $start.Arguments = '-NoLogo -NoProfile -NonInteractive -File "' + $Spec.Path + '" ' + $Spec.Arguments
        $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    }
    return [Diagnostics.Process]::Start($start)
}

function Test-Listener([int]$Port) {
    $ends = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    foreach ($endpoint in $ends) {
        if ($endpoint.Port -eq $Port -and ([Net.IPAddress]::IsLoopback($endpoint.Address) -or
            $endpoint.Address.Equals([Net.IPAddress]::Any) -or $endpoint.Address.Equals([Net.IPAddress]::IPv6Any))) {
            return $true
        }
    }
    return $false
}

function Start-Helper($Spec, $Started, $Transition) {
    $processName = [IO.Path]::GetFileNameWithoutExtension($Spec.Path)
    if ([IO.Path]::GetExtension($Spec.Path) -eq '.ps1') { $processName = 'powershell' }
    # Snapshot process identities before activation. A single-instance app may return an existing handle.
    $old = [Diagnostics.Process]::GetProcessesByName($processName)
    $existing = $null
    $idsBefore = @($old | ForEach-Object { $_.Id })
    try {
        if ($Spec.Kind -eq 'TARGET' -and ($old.Length -gt 0 -or (Test-ProcessRunning 'TARGETGUI') -or (Test-ProcessRunning 'TARGETScriptEditor'))) {
            throw 'Close the existing TARGET profile or editor before starting this profile.'
        }
        if ($Spec.ReuseExisting) {
            foreach ($candidate in $old) {
                if (-not $candidate.HasExited -and $candidate.MainModule.FileName -eq $Spec.Path) {
                    $existing = $candidate
                    break
                }
            }
        }
        if ($existing) {
            $process = $existing
            Write-Output "Reusing $($Spec.Label)."
        } else {
            if ($Spec.ReadyPort -and (Test-Listener $Spec.ReadyPort)) {
                throw "Port $($Spec.ReadyPort) is already listening before starting $($Spec.Label)."
            }
            if ($Spec.Kind -eq 'TARGET' -and $Transition.Cli) {
                $Transition.State = Start-TargetHidHideTransition -Cli $Transition.Cli
            }
            Write-Output "Starting $($Spec.Label)."
            $process = Start-LocalApp $Spec
            if (-not $process) { throw "Windows supplied no handle for $($Spec.Label)." }
            # Shell activation can also return a broker. Only an expected new process is ours to close.
            try { $owned = $process.Id -notin $idsBefore -and -not $process.HasExited -and $process.ProcessName -eq $processName }
            catch [InvalidOperationException] { $owned = $false }
            $Started.Add([pscustomobject]@{ Spec = $Spec; Process = $process; Owned = $owned })
        }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        if ($Spec.Kind -eq 'TARGET' -and -not $Spec.ReadyPort) { Start-Sleep -Seconds 1 }
        while ($true) {
            if ($process.HasExited) {
                if ($Spec.Kind -eq 'TARGET' -or $Spec.ReadyPort -or $process.ExitCode -ne 0) {
                    throw "$($Spec.Label) exited with code $($process.ExitCode) before startup completed."
                }
                break
            }
            if (-not $Spec.ReadyPort -or (Test-Listener $Spec.ReadyPort)) { break }
            if ($clock.Elapsed.TotalSeconds -ge 40) { throw "$($Spec.Label) did not open port $($Spec.ReadyPort) within 40 seconds." }
            Start-Sleep -Milliseconds 200
        }
        if ($Spec.Kind -eq 'TARGET' -and $Transition.State -and $Transition.State.Cloak) {
            Invoke-TargetHidHide $Transition.State @('--cloak-on') | Out-Null
            if (@(Invoke-TargetHidHide $Transition.State @('--cloak-state')) -notcontains '--cloak-on') {
                throw 'HidHide did not return to the configured cloak state for flight.'
            }
        }
    } finally { foreach ($candidate in $old) { $candidate.Dispose() } }
}

function Close-Helpers($Started, $Transition) {
    for ($i = $Started.Count - 1; $i -ge 0; $i--) {
        $entry = $Started[$i]
        $p = $entry.Process
        try {
            if (-not $entry.Owned -or -not $entry.Spec.CloseWithSession -or $p.HasExited) { continue }
            if ($entry.Spec.LampPort -and (Test-Listener $entry.Spec.LampPort)) {
                # A bridge may exit before its quit frame arrives. Clear only an owned stock receiver.
                $client = $null
                try {
                    $client = Connect-LampReceiver $entry.Spec.LampPort $p
                    Write-LampFrame ($client.GetStream()) 'q'
                    Start-Sleep -Milliseconds 250
                } catch { Write-Warning "Unable to clear the TARGET lamps: $($_.Exception.Message)" }
                finally { if ($client) { $client.Dispose() } }
            }
            if ($p.HasExited) { continue }
            if ($entry.Spec.Kind -eq 'TARGET' -and $Transition.State) { Suspend-TargetHidHide $Transition.State }
            if ($p.CloseMainWindow() -and $p.WaitForExit(3000)) { continue }
            if ($entry.Spec.Kind -eq 'TARGET') {
                if (-not $p.HasExited) { Write-Warning 'TARGET is still open. Select STOP PROFILE and close it before the next session.' }
            } elseif (-not $p.HasExited) {
                $p.Kill()
                if (-not $p.WaitForExit(5000)) { Write-Warning "$($entry.Spec.Label) is still running." }
            }
        } catch { Write-Warning "Could not close $($entry.Spec.Label): $($_.Exception.Message)" }
        finally { $p.Dispose() }
    }
    if ($Transition.State) {
        if ((Test-ProcessRunning $Transition.ProcessName) -or (Test-ProcessRunning 'TARGETGUI') -or (Test-ProcessRunning 'TARGETScriptEditor')) {
            Write-Warning 'TARGET is still open. HidHide recovery was retained. Close TARGET before restoring the saved cloak state.'
        } else { Complete-TargetHidHideTransition $Transition.State }
    }
}

function Assert-NoGame([string]$Expected) {
    foreach ($name in (@('Falcon BMS', 'DCS', 'aces', 'FlightSimulator2024', $Expected) | Where-Object { $_ } | Select-Object -Unique)) {
        if (Test-ProcessRunning $name) { throw "Close the running process '$name' before starting a session." }
    }
}

function Get-BmsLauncherName([string]$Target) {
    $extension = [IO.Path]::GetExtension($Target)
    if ($extension -eq '.lnk') {
        $shell = New-Object -ComObject WScript.Shell
        $link = $null
        try {
            $link = $shell.CreateShortcut($Target)
            $Target = $link.TargetPath
        } finally {
            if ($link) { $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($link) }
            $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        }
    }
    if ([IO.Path]::GetExtension($Target) -eq '.exe') {
        $name = [IO.Path]::GetFileNameWithoutExtension($Target)
        if ($name -in 'FalconBMS.Launcher','FalconBMS_Alternative_Launcher') { return $name }
    }
}

$json = Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8
if (-not $json -or -not $json.TrimStart().StartsWith('{')) { throw 'The route file must contain a JSON object.' }
$route = $json | ConvertFrom-Json
$game = (Get-RouteString $route 'ProcessName').Trim()
if ($game -eq '.exe' -or $game -match '[\x00-\x1f<>:"/\\|?*\[\]]' -or $game -in '.', '..' -or $game.EndsWith('.') -or $game.EndsWith(' ')) {
    throw 'ProcessName must be a process name such as DCS or Falcon BMS, optionally ending in .exe.'
}
if ($game.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $game = $game.Substring(0, $game.Length - 4) }
$maintenance = $Action -in 'LampTest','Restore'
$expected = $game
$transition = [pscustomobject]@{ Cli = ''; ProcessName = ''; State = $null }
$hidScript = $null
$lampLibrary = $null
$bmsLauncher = $null
$tacviewScript = $null
$micScript = $null
$mic = $null
if ($maintenance) {
    $field = $Action + 'Script'
    if (-not (Get-RouteString $route $field)) { throw "Configure $field for $Simulator first." }
    $path = Get-FilePath $route $field '.ps1'
    $primary = New-AppSpec $Action $path ([pscustomobject]@{})
    if (-not $expected -and $route.Target -is [string] -and $route.Target.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
        $expected = [IO.Path]::GetFileNameWithoutExtension($route.Target)
    }
    $helpers = @()
} else {
    $target = Get-FilePath $route 'Target' @('.exe','.lnk','.ps1')
    $primary = New-AppSpec 'Simulator' $target $route
    $extension = [IO.Path]::GetExtension($target)
    $targetName = [IO.Path]::GetFileNameWithoutExtension($target)
    if ($extension -eq '.lnk') {
        if ($primary.Arguments -or $primary.WorkingDirectory) { throw 'Set arguments and working directory in the shortcut itself.' }
        if (-not $game) { throw 'A shortcut requires the final simulator ProcessName so RampStart can follow it.' }
    }
    if (-not $expected -and $extension -eq '.exe') { $expected = $targetName }
    $helpers = @(Get-Helpers $route $Simulator)
    if ($helpers | Where-Object LampPort -gt 0) { $lampLibrary = Get-FeatureScript 'TargetMaintenance.ps1' }
    if ($route.TargetProfile -and (Get-Boolean $route.TargetProfile 'SuspendHidHide' $false)) {
        $transition.Cli = Get-FilePath $route.TargetProfile 'HidHideExecutable' '.exe'
        $transition.ProcessName = [IO.Path]::GetFileNameWithoutExtension($route.TargetProfile.Executable)
        $hidScript = Get-FeatureScript 'TargetHidHide.ps1'
    }
    if ($Simulator -eq 'BMS') {
        if ($Action -eq 'Launch') { $bmsLauncher = Get-BmsLauncherName $target }
        $micEnabled = Get-Boolean $route 'FoxVoxVrMic' $false
        if ($null -ne $route.EnableBmsTacview -or $micEnabled) {
            $falconRoot = Get-LocalPath (Get-RouteString $route 'FalconRoot') 'FalconRoot' 'Container'
        }
        if ($null -ne $route.EnableBmsTacview) {
            $enableTacview = Get-Boolean $route 'EnableBmsTacview' $false
            $configPath = Join-Path $falconRoot 'User\Config\Falcon BMS User.cfg'
            if (-not [IO.File]::Exists($configPath)) { throw "BMS user configuration not found: $configPath" }
            $tacviewScript = Get-FeatureScript 'BmsTacview.ps1'
        }
        if ($micEnabled) {
            $foxExe = Get-FilePath $route 'FoxVoxExecutable' '.exe'
            $micScript = Get-FeatureScript 'FoxVoxVrMic.ps1'
        }
    }
    if ($Action -eq 'Check') {
        [pscustomobject]@{ Simulator = $Simulator; Status = 'Ready'; Mutated = $false; Target = $target;
            Helpers = @($helpers | ForEach-Object { $_.Label }) } | ConvertTo-Json -Compress
        return
    }
}

$mutex = [Threading.Mutex]::new($false, 'Local\RampStart.FlightSession')
$locked = $false
$starter = $null
$started = [Collections.Generic.List[object]]::new()
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another RampStart session is already running.' }
    Assert-NoGame $expected
    if ($bmsLauncher -or $route.TargetProfile -or $maintenance) {
        foreach ($launcherName in 'FalconBMS.Launcher','FalconBMS_Alternative_Launcher') {
            if (Test-ProcessRunning $launcherName) { throw 'Close BMS Launcher before changing its controller session.' }
        }
    }
    if ($maintenance) {
        Write-Output "Running $Action for $Simulator."
        $child = [Diagnostics.ProcessStartInfo]::new((Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'))
        $child.Arguments = '-NoProfile -NonInteractive -File "' + $primary.Path + '"'
        $child.WorkingDirectory = $primary.WorkingDirectory
        $child.UseShellExecute = $false; $child.CreateNoWindow = $true
        $child.RedirectStandardOutput = $true; $child.RedirectStandardError = $true
        $child.EnvironmentVariables['RAMPSTART_ROUTE_FILE'] = (Resolve-Path -LiteralPath $SettingsPath).ProviderPath
        $starter = [Diagnostics.Process]::Start($child)
        $output = $starter.StandardOutput.ReadToEndAsync(); $errors = $starter.StandardError.ReadToEndAsync()
        $starter.WaitForExit()
        if ($output.Result.Trim()) { Write-Output $output.Result.Trim() }
        if ($starter.ExitCode -ne 0) { throw "$Action script exited with code $($starter.ExitCode). $($errors.Result.Trim())" }
        if ($errors.Result.Trim()) { Write-Warning $errors.Result.Trim() }
        Write-Output "$Action completed."
        return
    }
    if ($lampLibrary) { . $lampLibrary }
    if ($hidScript) { . $hidScript }
    foreach ($helper in $helpers) { Start-Helper $helper $started $transition }
    if ($helpers.Count) { Assert-NoGame $expected }
    if ($micScript) {
        . $micScript
        $mic = Start-FoxVoxMicMonitor -FoxExecutable $foxExe -FalconRoot $falconRoot
    }
    if ($tacviewScript) {
        . $tacviewScript
        Set-BmsTacviewOutput -FalconRoot $falconRoot -Enabled $enableTacview
    }
    Write-Output "Launching $Simulator."
    $starter = Start-LocalApp $primary
    # BMS Launcher V3 saves bindings on exit. Preserve TARGET for both processes,
    # even when the pilot closes one first or spends time editing a profile.
    if ($bmsLauncher) {
        $finalGame = if ($game -and $game -ne $bmsLauncher) { $game } else { 'Falcon BMS' }
        $followHandle = $starter -and ($extension -eq '.exe' -or $starter.HasExited -or $starter.ProcessName -eq $bmsLauncher)
        if ($followHandle) { $starter.WaitForExit() }
        else {
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-ProcessRunning $bmsLauncher) -and -not (Test-ProcessRunning $finalGame)) {
                if ($clock.Elapsed.TotalMinutes -ge 5) { throw 'Timed out waiting for BMS Launcher to open.' }
                Start-Sleep -Milliseconds 250
            }
        }
        $quiet = [Diagnostics.Stopwatch]::StartNew()
        while ($quiet.Elapsed.TotalSeconds -lt 2) {
            if ((Test-ProcessRunning $finalGame) -or (Test-ProcessRunning $bmsLauncher)) { $quiet.Restart() }
            Start-Sleep -Milliseconds 250
        }
        if ($followHandle -and $starter.ExitCode -ne 0) { throw "BMS Launcher exited with code $($starter.ExitCode)." }
        return
    }
    if (-not $starter -and -not $game) {
        throw 'Windows returned no process to follow. Set ProcessName to the final simulator process for this launch command.'
    }
    if ($starter -and (-not $game -or ($extension -eq '.exe' -and $game -eq $targetName))) {
        $starter.WaitForExit()
        if ($starter.ExitCode -ne 0) { throw "$targetName exited with code $($starter.ExitCode)." }
        if (-not $game) { return }
    } else {
        # Shell activation can return no process or an existing store client. Follow the game by name.
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-ProcessRunning $game)) {
            if ($starter -and $extension -ne '.lnk' -and $starter.HasExited -and $starter.ExitCode -ne 0) {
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
    try {
        try { if ($mic) { Stop-FoxVoxMicMonitor $mic } }
        finally { Close-Helpers $started $transition }
    }
    finally {
        if ($null -ne $starter) { $starter.Dispose() }
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
