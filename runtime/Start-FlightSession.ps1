# Run from Windows PowerShell 5.1 or later.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('BMS', 'DCS', 'WarThunder', 'MSFS2024')][string]$Simulator,
    [ValidateSet('Check', 'Launch', 'LampTest', 'Restore')][string]$Action = 'Check',
    [Parameter(Mandatory)][string]$SettingsPath
)

$ErrorActionPreference = 'Stop'
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }
$stockGames = @('Falcon BMS', 'DCS', 'aces', 'FlightSimulator2024')
$bmsLauncherNames = @('FalconBMS.Launcher', 'FalconBMS_Alternative_Launcher')

function Get-RouteString($Route, [string]$Name) {
    $field = $Route.PSObject.Properties[$Name]
    if ($null -eq $field -or $null -eq $field.Value) { return '' }
    if ($field.Value -isnot [string]) { throw "The route field '$Name' must be a string." }
    return $field.Value
}

function Test-ProcessRunning([string]$Name) {
    $matchesByName = @(Get-Process -Name $Name -ErrorAction SilentlyContinue)
    try { return $matchesByName.Length -gt 0 }
    finally { foreach ($process in $matchesByName) { $process.Dispose() } }
}

function Assert-FlightContinuing {
    if ($stopFlight -and $stopFlight.WaitOne(0)) {
        throw [OperationCanceledException]::new('Cockpit recovery requested.')
    }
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
    if ($Kind -eq 'TARGET') { $cwd = Get-TargetWorkingDirectory $Path $cwd }
    elseif ($cwd) { $cwd = Get-LocalPath $cwd 'WorkingDirectory' 'Container' }
    elseif ([IO.Path]::GetExtension($Path) -ne '.lnk') {
        $cwd = [IO.Path]::GetDirectoryName($Path)
    }
    return [pscustomobject]@{
        Kind = $Kind
        Label = [IO.Path]::GetFileName($Path)
        Path = $Path
        Arguments = (Get-RouteString $Options 'Arguments')
        WorkingDirectory = $cwd
        ReadyPort = 0
        LampPort = 0
        LampOwner = $null
        Profile = ''
        BmsRole = ''
        CloseWithSession = $false
        ReuseExisting = $false
    }
}

function Get-Helpers($Route, [string]$Simulator, $TacticalTool) {
    if (Get-RouteString $Route 'LogitechExecutable') {
        $exe = Get-FilePath $Route 'LogitechExecutable' '.exe'
        $spec = New-AppSpec 'Logitech' $exe ([pscustomobject]@{})
        $spec.ReuseExisting = $true
        $spec
    }
    $targetProfile = $Route.TargetProfile
    if ($null -ne $targetProfile) {
        if ($targetProfile -isnot [pscustomobject]) { throw 'TargetProfile must be a JSON object.' }
        $exe = Get-FilePath $targetProfile 'Executable' '.exe'
        $tmc = Get-FilePath $targetProfile 'Profile' '.tmc'
        $spec = New-AppSpec 'TARGET' $exe $targetProfile
        $spec.Arguments = '-r "' + $tmc + '"'
        $spec.Profile = $tmc
        $spec.ReadyPort = Get-ReadyPort $targetProfile
        $lampProfiles = @{ BMS = 'FalconBMS.tmc'; DCS = 'TMHotasLEDSync.tmc'; WarThunder = 'WarThunder.tmc' }
        if ([IO.Path]::GetFileName($exe) -eq 'TARGETGUI.exe' -and [IO.Path]::GetFileName($tmc) -eq $lampProfiles[$Simulator]) {
            $spec.LampPort = $spec.ReadyPort
        }
        $spec.CloseWithSession = $true
        $spec
    }
    if ($null -ne $Route.Companions -and $Route.Companions -isnot [array]) { throw 'Companions must be a JSON array.' }
    foreach ($entry in $Route.Companions) {
        if ($entry -isnot [pscustomobject]) { throw 'Each companion must be a JSON object.' }
        $enabled = Get-Boolean $entry 'Enabled' $true
        if (!$enabled -and $entry -ne $TacticalTool) { continue }
        if ($TacticalTool -and $entry.BmsRole -eq 'EZBoards' -and $entry.Arguments -match '(?:^|\s)-Watch(?:\s|$)') { continue }
        $path = Get-FilePath $entry 'Path' @('.exe','.ps1')
        $spec = New-AppSpec 'Companion' $path $entry
        $name = Get-RouteString $entry 'Name'
        if ($name) { $spec.Label = $name }
        $spec.ReadyPort = Get-ReadyPort $entry
        $spec.CloseWithSession = Get-Boolean $entry 'CloseWithSession' $false
        $spec.ReuseExisting = Get-Boolean $entry 'ReuseExisting' $false
        if ($Simulator -eq 'BMS' -and (Get-RouteString $entry 'BmsRole')) { Set-BmsToolSpec $spec $entry }
        if ($entry -eq $TacticalTool) { $spec.ReuseExisting = $true }
        if ($spec.ReuseExisting -and [IO.Path]::GetExtension($path) -ne '.exe') {
            throw 'ReuseExisting requires an executable. Multiple scripts can share one PowerShell process name.'
        }
        $spec
    }
}

function Start-LocalApp($Spec) {
    Assert-FlightContinuing
    if ($Spec.BmsRole -eq 'Control') { return Start-BmsControlProcess $Spec }
    $start = [Diagnostics.ProcessStartInfo]::new($Spec.Path)
    # A persistent storefront or companion must not inherit the UI's output pipes.
    $start.UseShellExecute = $true
    $start.WorkingDirectory = $Spec.WorkingDirectory
    $start.Arguments = $Spec.Arguments
    if ($Spec.Kind -in 'TARGET','Logitech' -or $Spec.BmsRole -in 'TrackIR','Bridge' -or
        ($Spec.BmsRole -eq 'Companion' -and $Spec.Arguments -match '(?:^|\s)--tray(?:\s|$)') -or
        ($Spec.Kind -eq 'Simulator' -and $Simulator -eq 'WarThunder' -and [IO.Path]::GetFileName($Spec.Path) -eq 'steam.exe') -or
        ($Spec.Kind -eq 'Companion' -and [IO.Path]::GetFileName($Spec.Path) -eq 'TrackIR5.exe')) {
        $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    }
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
            if ($Spec.BmsRole) { Assert-BmsToolCanStart $Spec }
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
            Assert-FlightContinuing
            if ($process.HasExited) {
                if ($Spec.Kind -eq 'TARGET' -or $Spec.ReadyPort -or $Spec.BmsRole -eq 'Control' -or $process.ExitCode -ne 0) {
                    throw "$($Spec.Label) exited with code $($process.ExitCode) before startup completed."
                }
                break
            }
            if ($Spec.BmsRole -in 'Companion','Briefing','Control') {
                if (Test-BmsToolReady $Spec $process.Id) { break }
            } elseif (-not $Spec.ReadyPort -or (Test-Listener $Spec.ReadyPort)) {
                if ($Spec.LampPort) {
                    $Spec.LampOwner = Get-LampListenerIdentity $Spec.LampPort $process $Spec.Profile -AllowOpaqueVendor
                }
                break
            }
            if ($clock.Elapsed.TotalSeconds -ge 40) { throw "$($Spec.Label) did not become ready within 40 seconds." }
            Start-Sleep -Milliseconds 200
        }
        if ($Spec.Kind -eq 'TARGET' -and $Transition.State) { Enable-HidHideFlight $Transition.State $Transition.Policy }
    } finally { foreach ($candidate in $old) { $candidate.Dispose() } }
}

function Close-Helpers($Started, $Transition, $Route) {
    for ($i = $Started.Count - 1; $i -ge 0; $i--) {
        $entry = $Started[$i]
        $p = $entry.Process
        try {
            if (-not $entry.Owned -or -not $entry.Spec.CloseWithSession -or $p.HasExited) { continue }
            if ($entry.Spec.LampOwner -and (Test-Listener $entry.Spec.LampPort)) {
                # A bridge may exit before its quit frame arrives. Clear only an owned stock receiver.
                $client = $null
                try {
                    $client = Connect-LampReceiver $entry.Spec.LampPort $p $entry.Spec.Profile $entry.Spec.LampOwner
                    Write-LampFrame ($client.GetStream()) 'q'
                    Start-Sleep -Milliseconds 250
                } catch { Write-Warning "Unable to clear the TARGET lamps: $($_.Exception.Message)" }
                finally { if ($client) { $client.Dispose() } }
            }
            if ($p.HasExited) { continue }
            if ($entry.Spec.Kind -eq 'TARGET' -and $Transition.State) { Suspend-TargetHidHide $Transition.State }
            if ($entry.Spec.Kind -eq 'TARGET') {
                if (!(Close-SessionTarget $p 20000)) { Write-Warning 'TARGET is still open. Select STOP PROFILE and close it before the next session.' }
            } elseif (-not ($p.CloseMainWindow() -and $p.WaitForExit(3000)) -and -not $p.HasExited) {
                $p.Kill()
                if (-not $p.WaitForExit(5000)) { Write-Warning "$($entry.Spec.Label) is still running." }
            }
        } catch { Write-Warning "Could not close $($entry.Spec.Label): $($_.Exception.Message)" }
        finally { $p.Dispose() }
    }
    if ($Transition.State -and [IO.File]::Exists($Transition.State.RecoveryPath)) {
        if (($Transition.ProcessName -and (Test-ProcessRunning $Transition.ProcessName)) -or (Test-ProcessRunning 'TARGETGUI') -or (Test-ProcessRunning 'TARGETScriptEditor')) {
            Write-Warning 'TARGET is still open. HidHide recovery was retained. Close TARGET before restoring the saved cloak state.'
            return
        }
        try { Assert-LampReceiversClosed $Route }
        catch { Write-Warning "$($_.Exception.Message) HidHide recovery was retained."; return }
        Complete-TargetHidHideTransition $Transition.State
    }
}

function Assert-NoGame([string]$Expected) {
    foreach ($name in (($stockGames + $Expected) | Where-Object { $_ } | Select-Object -Unique)) {
        if (Test-ProcessRunning $name) { throw "Close the running process '$name' before starting a session." }
    }
}

function Wait-RecoveryFlightExit($Starter, [string]$Extension, [string]$Game) {
    # A blocking wrapper may still be writing settings or starting its game.
    # Keep controller ownership until it and any remaining game have exited.
    if ($Extension -eq '.ps1' -and $Starter) { $Starter.WaitForExit() }
    $watch = ($stockGames + $bmsLauncherNames + $Game) | Where-Object { $_ } | Select-Object -Unique
    $quiet = [Diagnostics.Stopwatch]::StartNew()
    while ($quiet.Elapsed.TotalSeconds -lt 2) {
        foreach ($name in $watch) {
            if (Test-ProcessRunning $name) { $quiet.Restart(); break }
        }
        Start-Sleep -Milliseconds 250
    }
}

function Get-FlightVisibility($Policy) {
    if ($Policy -isnot [pscustomobject]) { throw 'HidHideFlight must be a JSON object.' }
    foreach ($key in 'Applications','Devices','Products') {
        if ($null -eq $Policy.$key) { continue }
        if ($Policy.$key -isnot [array]) { throw "HidHideFlight.$key must be an array of strings." }
        foreach ($value in $Policy.$key) {
            if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or $value -match '["\x00-\x1f]') {
                throw "Invalid entry in HidHideFlight.$key."
            }
        }
    }
    $store = Get-Boolean $Policy 'IncludeMsfsStore' $false
    if (!$Policy.Applications.Count -and !$store) { throw 'Choose flight applications or enable the MSFS Store application lookup.' }
    $apps = @(foreach ($app in $Policy.Applications) {
        if ([IO.Path]::GetExtension($app) -ne '.exe') { throw 'HidHide flight applications must be executable files.' }
        Get-LocalPath $app 'HidHide flight application' 'Leaf'
    })
    $products = @(foreach ($product in $Policy.Products) {
        if ($product -notmatch '^VID_[A-F0-9]{4}&PID_[A-F0-9]{4}$') { throw 'Use VID_1234&PID_ABCD format for each HidHide product.' }
        $product
    })
    $devices = @(foreach ($id in $Policy.Devices) {
        if ($id -notmatch '^[A-Z0-9_]+\\.+') { throw 'Invalid HidHide device instance path.' }
        $id
    })
    if (!$products.Count -and !$devices.Count) { throw 'Choose a device instance or gaming product to hide during flight.' }
    [pscustomobject]@{ Executable = Get-FilePath $Policy 'Executable' '.exe'; Inverse = Get-Boolean $Policy 'Inverse' $true
        Applications=$apps; Devices=$devices; Products=$products; IncludeMsfsStore=$store }
}

function Close-StaleFlightApp([string]$Name, [string]$Expected) {
    $processes = @(Get-Process -Name $Name -ErrorAction SilentlyContinue)
    $current = [Diagnostics.Process]::GetCurrentProcess()
    try { $desktopSession = $current.SessionId } finally { $current.Dispose() }
    try {
        foreach ($item in $processes) {
            Assert-NoGame $Expected
            if ($item.HasExited) { continue }
            if ($item.SessionId -ne $desktopSession) { throw "$Name belongs to another Windows session. It was left running." }
            Write-Output "Closing stale $Name."
            if ($item.CloseMainWindow() -and $item.WaitForExit(6000)) { continue }
            Assert-NoGame $Expected
            if (!$item.HasExited) {
                $item.Kill()
                if (!$item.WaitForExit(5000)) { throw "$Name is still running." }
            }
        }
    } finally { foreach ($item in $processes) { $item.Dispose() } }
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
        if ($name -in $bmsLauncherNames) { return $name }
    }
}

$json = Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8
if (-not $json -or -not $json.TrimStart().StartsWith('{')) { throw 'The route file must contain a JSON object.' }
$route = $json | ConvertFrom-Json
. (Get-FeatureScript 'TargetMaintenance.ps1')
$legacyNames = @(Get-LegacyFlightLockNames $route)
$game = (Get-RouteString $route 'ProcessName').Trim()
if ($game -eq '.exe' -or $game -match '[\x00-\x1f<>:"/\\|?*\[\]]' -or $game -in '.', '..' -or $game.EndsWith('.') -or $game.EndsWith(' ')) {
    throw 'ProcessName must be a process name such as DCS or Falcon BMS, optionally ending in .exe.'
}
if ($game.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $game = $game.Substring(0, $game.Length - 4) }
$maintenance = $Action -in 'LampTest','Restore'
$expected = $game
$transition = [pscustomobject]@{ Cli = ''; ProcessName = ''; State = $null; Policy = $null }
$closeStale = Get-Boolean $route 'CloseStaleLaunchers' $false
$closeEditor = Get-Boolean $route 'CloseTargetEditor' $false
$hidScript = $null
$bmsLauncher = $null
$tacviewScript = $null
$micScript = $null
$mic = $null
$tacticalTool = $null
$protectPlanner = $false
$plannerJournal = Join-Path $env:LOCALAPPDATA 'RampStart\bms-planner-restore.json'
$journal = Join-Path $env:LOCALAPPDATA 'RampStart\target-hidhide-restore.json'
$builtInRestore = $false
if ($maintenance) {
    $field = $Action + 'Script'
    if ($Action -eq 'Restore' -and @(Get-LegacyHidHideJournals).Count) {
        $builtInRestore = $true
        $hidScript = Get-FeatureScript 'TargetHidHide.ps1'
    } elseif (Get-RouteString $route $field) {
        $path = Get-FilePath $route $field '.ps1'
        $primary = New-AppSpec $Action $path ([pscustomobject]@{})
    } elseif ($Action -eq 'Restore' -and [IO.File]::Exists($journal)) {
        $builtInRestore = $true
        $hidScript = Get-FeatureScript 'TargetHidHide.ps1'
    } else { throw "Configure $field for $Simulator first." }
    if (-not $expected -and $route.Target -is [string] -and $route.Target.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
        $expected = [IO.Path]::GetFileNameWithoutExtension($route.Target)
    }
    $helpers = @()
    if ($closeStale) {
        $maintenanceCli = if ($route.HidHideFlight) { Get-RouteString $route.HidHideFlight 'Executable' }
        if (!$maintenanceCli -and $route.TargetProfile -and (Get-Boolean $route.TargetProfile 'SuspendHidHide' $false)) {
            $maintenanceCli = Get-RouteString $route.TargetProfile 'HidHideExecutable'
        }
        if ($maintenanceCli) {
            $transition.Cli = Get-LocalPath $maintenanceCli 'HidHideExecutable' 'Leaf'
            $hidScript = Get-FeatureScript 'TargetHidHide.ps1'
        }
    }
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
    if ($Simulator -eq 'BMS') {
        . (Get-FeatureScript 'BmsTools.ps1')
        $planner = Get-RouteString $route 'ActivePlanner'
        if ($planner -and $planner -notin 'Tactical','Companion') { throw "Unknown Falcon active planner: $planner" }
        if ($planner -eq 'Tactical') {
            $matchesPlanner = @($route.Companions | Where-Object { $_.BmsRole -eq 'Tactical' -or (!$_.BmsRole -and $_.Name -eq 'Tactical Vector') })
            if ($matchesPlanner.Count -ne 1) { throw 'Configure one Tactical Vector installation in Falcon BMS tools before selecting it as the active planner.' }
            $tacticalTool = $matchesPlanner[0]
            $companionTools = @($route.Companions | Where-Object { $_.BmsRole -eq 'Companion' -or (!$_.BmsRole -and $_.Name -eq 'BMS Companion') })
            if ($companionTools.Count -gt 1) { throw 'Configure a single BMS Companion bridge for the active planner.' }
            $tablet = $companionTools | Select-Object -First 1
            $tabletStarts = $tablet -and (Get-Boolean $tablet 'Enabled' $true)
            $tabletInstalled = $tablet -and [IO.File]::Exists($tablet.Path)
            $plannerPort = if ($tablet -and $tablet.ReadyPort -and !(Get-Boolean $tablet 'FollowCompanionPort' $false)) { Get-ReadyPort $tablet }
                          else { Get-BmsCompanionPort $tablet.ReadyPort }
        }
    }
    $helpers = @(Get-Helpers $route $Simulator $tacticalTool)
    if ($null -ne $route.HidHideFlight) {
        $transition.Policy = Get-FlightVisibility $route.HidHideFlight
        $transition.Cli = $transition.Policy.Executable
    } elseif ($route.TargetProfile -and (Get-Boolean $route.TargetProfile 'SuspendHidHide' $false)) {
        $transition.Cli = Get-FilePath $route.TargetProfile 'HidHideExecutable' '.exe'
    }
    if ($route.TargetProfile) {
        $transition.ProcessName = [IO.Path]::GetFileNameWithoutExtension($route.TargetProfile.Executable)
    }
    if ($transition.Cli) {
        $hidScript = Get-FeatureScript 'TargetHidHide.ps1'
    }
    if ($Simulator -eq 'BMS') {
        if ($Action -eq 'Launch') { $bmsLauncher = Get-BmsLauncherName $target }
        $micEnabled = Get-Boolean $route 'FoxVoxVrMic' $false
        if (Get-Boolean $route 'FoxVoxMicFollowsTool' $false) {
            $micEnabled = $micEnabled -and @($helpers | Where-Object BmsRole -eq 'FoxVox').Count -gt 0
        }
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
$hardwareMutex = $null
$hardwareLocked = $false
$legacyLocks = $null
$starter = $null
$launchIssued = $false
$stopFlight = $null
$activeLaunch = $null
$started = [Collections.Generic.List[object]]::new()
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another RampStart session is already running.' }
    if ($Action -eq 'Launch') {
        # The hangar can reopen after launch. Publish a fresh event for this flight;
        # an old preview can hold its event open without affecting the next flight.
        $id = [guid]::NewGuid()
        $discovery = 'Local\RampStart.ActiveLaunch'
        $stopFlight = [Threading.EventWaitHandle]::new($false, 'ManualReset', ($discovery + '.' + $id.ToString('N')))
        $activeLaunch = [IO.MemoryMappedFiles.MemoryMappedFile]::CreateOrOpen($discovery, 16)
        $view = $activeLaunch.CreateViewStream(0, 16)
        try { $view.Write($id.ToByteArray(), 0, 16) } finally { $view.Dispose() }
    }
    if ($closeStale -and $expected -in $bmsLauncherNames) { $expected = 'Falcon BMS' }
    Assert-NoGame $expected
    $hardwareMutex = [Threading.Mutex]::new($false,'Local\RampStart.TargetMaintenance')
    try { $hardwareLocked = $hardwareMutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $hardwareLocked=$true }
    if (!$hardwareLocked) { throw 'Another TARGET maintenance operation is running.' }
    $switchControllers = $closeStale -or $bmsLauncher -or $route.TargetProfile -or $transition.Policy -or $maintenance
    $closingPrevious = $false
    if ($switchControllers) {
        # Check before closing a launcher, suspending HidHide or touching any editor.
        if (($closeStale -or $transition.Cli -or $route.TargetProfile) -and (Test-ProcessRunning 'TARGETScriptEditor') -and !($closeStale -and $closeEditor)) {
            throw 'Close the existing TARGET editor first or explicitly enable closing the editor when switching.'
        }
        foreach ($launcherName in $bmsLauncherNames) {
            if (Test-ProcessRunning $launcherName) {
                if (!$closeStale) { throw 'Close BMS Launcher before changing its controller session.' }
                Close-StaleFlightApp $launcherName $expected
                $closingPrevious = $true
            }
        }
    }
    $legacyLocks = Enter-LegacyFlightLocks $legacyNames $closingPrevious { Assert-FlightContinuing; Assert-NoGame $expected }
    Assert-FlightContinuing
    Assert-NoGame $expected
    if ($Simulator -eq 'BMS' -and $Action -eq 'Launch' -and ($tacticalTool -or [IO.File]::Exists($plannerJournal))) {
        . (Get-FeatureScript 'BmsPlanner.ps1')
        if ([IO.File]::Exists($plannerJournal)) { Restore-BmsPlannerProtection -JournalPath $plannerJournal }
    }
    if ($switchControllers) {
        if ($transition.Cli -or $route.TargetProfile -or $closeStale -or $maintenance) {
            $legacy = @(Get-LegacyHidHideJournals)
            if ($legacy.Count) {
                if ($Action -ne 'Restore') { throw 'Flight Sim Launcher has an unfinished controller recovery. Close TARGET and choose Restore controllers before continuing.' }
                . (Get-FeatureScript 'TargetHidHide.ps1')
                Restore-LegacyHidHide $route $legacy $journal
                return
            }
        }
        $activeTarget = (Test-ProcessRunning 'TARGETGUI') -or (Test-ProcessRunning 'TARGETScriptEditor')
        if ($transition.ProcessName -and (Test-ProcessRunning $transition.ProcessName) -and $transition.ProcessName -ne 'TARGETGUI') {
            throw 'Close the existing TARGET profile before starting a session.'
        }
        if ($activeTarget -and !$closeStale -and ($transition.Cli -or $route.TargetProfile)) { throw 'Close the existing TARGET profile before starting a session.' }
        if ($transition.Cli -and $hidScript -and (!$maintenance -or $activeTarget)) {
            Assert-NoGame $expected
            . $hidScript
            $transition.State = Start-TargetHidHideTransition -Cli $transition.Cli -Full:($null -ne $transition.Policy) -Session $transition
        }
        if ($closeStale) {
            Close-StaleFlightApp 'TARGETGUI' $expected
            if ($closeEditor) { Close-StaleFlightApp 'TARGETScriptEditor' $expected }
        }
    }
    if ($maintenance) {
        if ($transition.State) {
            Assert-LampReceiversClosed $route
            Complete-TargetHidHideTransition $transition.State
            $transition.State = $null
        }
        if ($builtInRestore) {
            . $hidScript
            if ([IO.File]::Exists($journal)) { Restore-SavedCloak (Get-HidHideRecoveryCli $route $journal) $journal $route }
            Write-Output 'Controller recovery completed.'
            return
        }
        # The distributed maintenance script takes this same controller lock in
        # its child process. The parent retains the flight lock until it returns.
        $hardwareMutex.ReleaseMutex()
        $hardwareLocked = $false
        Exit-LegacyFlightLocks $legacyLocks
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
    if (@($helpers | Where-Object LampPort).Count) {
        $listeners = @(Get-ListeningPorts)
        foreach ($port in 2323,29914,29915) {
            if ($port -in $listeners) { throw "A flight-sim lamp receiver already uses port $port. Close its session before switching." }
        }
    }
    if ($transition.Policy -and !$route.TargetProfile) { Enable-HidHideFlight $transition.State $transition.Policy }
    foreach ($helper in $helpers) {
        Assert-FlightContinuing
        Start-Helper $helper $started $transition
    }
    Assert-FlightContinuing
    if ($helpers.Count) { Assert-NoGame $expected }
    if ($tacticalTool) {
        # The bridge is ready even when reused from the tray. Protect PRINT before opening BMS.
        $protectPlanner = $true
        Start-BmsPlannerProtection -Port $plannerPort -JournalPath $plannerJournal -Offline:(!$tabletStarts) -CompanionInstalled:$tabletInstalled
    }
    if ($micScript) {
        . $micScript
        $mic = Start-FoxVoxMicMonitor -FoxExecutable $foxExe -FalconRoot $falconRoot
    }
    if ($tacviewScript) {
        . $tacviewScript
        Set-BmsTacviewOutput -FalconRoot $falconRoot -Enabled $enableTacview
    }
    Write-Output "Launching $Simulator."
    if ($extension -eq '.ps1' -and !$route.TargetProfile -and !$transition.Policy) {
        # A blocking simulator wrapper can invoke the original coordinator itself.
        # Give it ownership of the legacy mutex while RampStart holds its own.
        Exit-LegacyFlightLocks $legacyLocks
    }
    $starter = Start-LocalApp $primary
    $launchIssued = $true
    # BMS Launcher V3 saves bindings on exit. Preserve TARGET for both processes,
    # even when the pilot closes one first or spends time editing a profile.
    if ($bmsLauncher) {
        $finalGame = if ($game -and $game -ne $bmsLauncher) { $game } else { 'Falcon BMS' }
        $followHandle = $starter -and ($extension -eq '.exe' -or $starter.HasExited -or $starter.ProcessName -eq $bmsLauncher)
        if ($followHandle) { $starter.WaitForExit() }
        else {
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-ProcessRunning $bmsLauncher) -and -not (Test-ProcessRunning $finalGame)) {
                Assert-FlightContinuing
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
            Assert-FlightContinuing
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
    while ($quiet.Elapsed.TotalSeconds -lt 3) {
        if (Test-ProcessRunning $game) { $quiet.Restart() }
        Start-Sleep -Milliseconds 250
    }
} catch [OperationCanceledException] {
    if (!$stopFlight -or !$stopFlight.WaitOne(0)) { throw }
    Write-Output 'Cockpit recovery requested. Ending the flight session.'
} finally {
    try {
        try {
            if ($launchIssued -and $stopFlight.WaitOne(0)) { Wait-RecoveryFlightExit $starter $extension $game }
        } finally {
            try {
                try { if ($protectPlanner -and [IO.File]::Exists($plannerJournal)) { Restore-BmsPlannerProtection -JournalPath $plannerJournal } }
                finally { if ($mic) { Stop-FoxVoxMicMonitor $mic } }
            }
            finally { Close-Helpers $started $transition $route }
        }
    }
    finally {
        if ($null -ne $starter) { $starter.Dispose() }
        if ($legacyLocks) { Exit-LegacyFlightLocks $legacyLocks }
        if ($hardwareLocked) { $hardwareMutex.ReleaseMutex() }
        if ($hardwareMutex) { $hardwareMutex.Dispose() }
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
        if ($activeLaunch) { $activeLaunch.Dispose() }
        if ($stopFlight) { $stopFlight.Dispose() }
    }
}
