param(
    [int]$WatchOwnerId,
    [long]$WatchOwnerTicks,
    [string]$WatchStopEvent,
    [string]$WatchFoxExecutable,
    [string]$WatchFalconRoot
)

function Start-FoxVoxMicMonitor([string]$FoxExecutable, [string]$FalconRoot) {
    $eventName = 'Local\RampStart.FoxVoxStop.' + [guid]::NewGuid().ToString('N')
    $stop = [Threading.EventWaitHandle]::new($false, 'ManualReset', $eventName)
    try {
        $ticks = [Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks
        $script = Join-Path $PSScriptRoot 'FoxVoxVrMic.ps1'
        $powerShell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -WatchOwnerId {1} -WatchOwnerTicks {2} -WatchStopEvent "{3}" -WatchFoxExecutable "{4}" -WatchFalconRoot "{5}"' -f $script,$PID,$ticks,$eventName,$FoxExecutable,$FalconRoot.TrimEnd('\')
        $start = [Diagnostics.ProcessStartInfo]::new($powerShell, $arguments)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($start)
        return [pscustomobject]@{ Stop = $stop; Process = $process }
    } catch {
        $stop.Dispose()
        Write-Warning "FoxVox VR microphone monitor could not start: $($_.Exception.Message)"
    }
}

function Stop-FoxVoxMicMonitor($Monitor) {
    if (!$Monitor) { return }
    try {
        $null = $Monitor.Stop.Set()
        $null = $Monitor.Process.WaitForExit(4000)
    } catch {
        Write-Warning "FoxVox VR microphone monitor shutdown: $($_.Exception.Message)"
    } finally {
        $Monitor.Stop.Dispose()
        $Monitor.Process.Dispose()
    }
}

function Get-FoxVoxMicProcess([string]$Executable) {
    Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Executable)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Executable } | Select-Object -First 1
}

function Get-FoxVoxMicRole([int]$ProcessId, [int]$Role) {
    [RampStart.FoxVoxAudio]::GetCaptureEndpoint($ProcessId, $Role)
}

function Set-FoxVoxMicRole([int]$ProcessId, [int]$Role, [string]$Endpoint) {
    [RampStart.FoxVoxAudio]::SetCaptureEndpoint($ProcessId, $Role, $Endpoint)
}

function Update-FoxVoxMicRecognition([int]$ProcessId) {
    if (!('RampStart.FoxVoxRecognition' -as [type])) {
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase
        $references = @('System.dll', [System.Windows.Automation.AutomationElement].Assembly.Location,
            [System.Windows.Automation.AutomationElementIdentifiers].Assembly.Location, [System.Windows.Threading.Dispatcher].Assembly.Location)
        Add-Type -Path (Join-Path $PSScriptRoot 'FoxVoxRecognition.cs') -ReferencedAssemblies $references -ErrorAction Stop
    }
    [RampStart.FoxVoxRecognition]::Refresh($ProcessId)
}

function Complete-FoxVoxMicRefresh($Monitor, $Fox, [bool]$RequestRefresh) {
    if ($RequestRefresh) {
        $Monitor.RefreshPid = $Fox.Id
        $Monitor.RefreshTries = 3
    }
    if ($Monitor.RefreshPid -ne $Fox.Id) { $Monitor.RefreshTries = 0 }
    if ($Monitor.RefreshTries -le 0) { return }
    $Monitor.RefreshTries--
    try {
        $message = Update-FoxVoxMicRecognition $Fox.Id
        $Monitor.RefreshTries = 0
    } catch { $message = "Recognition refresh: $($_.Exception.Message)" }
    if ($Monitor.Log) {
        $mode = if ($Monitor.Headset) { $Monitor.Headset } else { 'Previous capture preferences' }
        Add-Content -LiteralPath $Monitor.Log -Value "$(Get-Date -Format o) $mode. $message"
    }
}

# The journal is created atomically before the first policy change. Windows stores
# these preferences by application identity, so a new FoxVox PID can restore them.
function Sync-FoxVoxMicRoute($Monitor, $Fox, [string]$Flight, [string]$Target, [string]$Headset) {
    if (!$Fox) { return }
    if ($Target -and $Flight -and $Flight -eq $Monitor.Flight -and $Target -eq $Monitor.Target) {
        Complete-FoxVoxMicRefresh $Monitor $Fox $false
        return
    }
    $recovering = [IO.File]::Exists($Monitor.Journal)
    if ($recovering) {
        $saved = [IO.File]::ReadAllText($Monitor.Journal) | ConvertFrom-Json -ErrorAction Stop
        if ($saved.Version -ne 1 -or $saved.Executable -ne $Fox.Path -or @($saved.Before).Count -ne 3 -or !$saved.Target) {
            throw 'Unrecognized FoxVox microphone recovery record.'
        }
        foreach ($role in 0..2) {
            if ($saved.Before[$role] -ne $saved.Target -and (Get-FoxVoxMicRole $Fox.Id $role) -eq $saved.Target) {
                Set-FoxVoxMicRole $Fox.Id $role $saved.Before[$role]
            }
        }
    }
    $Monitor.Flight = ''
    $Monitor.Target = ''
    $Monitor.Headset = ''
    if (!$Flight -or !$Target) {
        # A previous process may have restored every role and exited before the
        # recognizer reopened its stream. Keep the journal through the refresh.
        Complete-FoxVoxMicRefresh $Monitor $Fox $recovering
        if ($recovering) { [IO.File]::Delete($Monitor.Journal) }
        return
    }
    if ($recovering) { [IO.File]::Delete($Monitor.Journal) }

    $before = [string[]]::new(3)
    foreach ($role in 0..2) { $before[$role] = [string](Get-FoxVoxMicRole $Fox.Id $role) }
    if (@($before | Where-Object { $_ -ne $Target }).Count) {
        $saved = [ordered]@{ Version=1; Executable=$Fox.Path; Target=$Target; Before=$before }
        $temp = $Monitor.Journal + '.tmp'
        try {
            [IO.File]::WriteAllText($temp, ($saved | ConvertTo-Json -Compress))
            [IO.File]::Move($temp, $Monitor.Journal)
        } finally { [IO.File]::Delete($temp) }
        foreach ($role in 0..2) {
            if ($before[$role] -ne $Target -and [string](Get-FoxVoxMicRole $Fox.Id $role) -eq $before[$role]) {
                Set-FoxVoxMicRole $Fox.Id $role $Target
            }
        }
    }
    $Monitor.Flight = $Flight
    $Monitor.Target = $Target
    $Monitor.Headset = $Headset
    # Matching stored preferences do not establish which endpoint an existing
    # speech stream is using. Refresh when entering VR or switching headsets.
    Complete-FoxVoxMicRefresh $Monitor $Fox $true
}

function Get-FalconMicGame([string]$FalconRoot, $Cache) {
    $game = Get-Process -Name 'Falcon BMS' -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and ([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($_.Path)) -eq (Join-Path $FalconRoot 'Bin'))
    } | Select-Object -First 1
    if (!$game) { $Cache.Game = ''; return }
    $key = '{0}:{1}' -f $game.Id,$game.StartTime.Ticks
    if ($Cache.Game -ne $key) {
        $info = Get-CimInstance Win32_Process -Filter "ProcessId=$($game.Id)" -ErrorAction Stop
        if (!$info.CommandLine) { return }
        $Cache.Vr = $info.CommandLine -match '(?i)(?:^|\s)"?-(?:vr|xr)"?(?=\s|$)'
        $Cache.Game = $key
    }
    if ($Cache.Vr) { return $game }
}

function Restore-PreviousFoxVoxJournal($Current, $Previous, $Fox) {
    if (!$Fox) { return }
    if (![IO.File]::Exists($Previous.Journal)) {
        if ($Previous.RefreshTries -gt 0) { Complete-FoxVoxMicRefresh $Previous $Fox $false }
        return
    }
    if ([IO.File]::Exists($Current.Journal) -and
        [IO.File]::GetLastWriteTimeUtc($Current.Journal) -ge [IO.File]::GetLastWriteTimeUtc($Previous.Journal)) {
        Sync-FoxVoxMicRoute $Current $Fox '' ''
    }
    # The legacy file contains the same versioned, executable-specific record.
    # Sync verifies the original executable and preserves a pilot's manual change.
    Sync-FoxVoxMicRoute $Previous $Fox '' ''
}

function Invoke-FoxVoxMicMonitor {
    $ErrorActionPreference = 'Stop'
    $data = Join-Path $env:LOCALAPPDATA 'RampStart'
    [IO.Directory]::CreateDirectory($data) | Out-Null
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $appKey = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($WatchFoxExecutable.ToUpperInvariant()))).Replace('-','') }
    finally { $hash.Dispose() }
    $route = @{ Journal=(Join-Path $data "foxvox-mic-$appKey.json"); Log=(Join-Path $data 'foxvox-mic.log'); Flight=''; Target='' }
    $previousRoute = @{ Journal=(Join-Path $env:LOCALAPPDATA "FlightSimLauncher\foxvox-mic-$appKey.json"); Log=$route.Log; Flight=''; Target='' }
    $mutex = [Threading.Mutex]::new($false, "Local\RampStart.FoxVoxMic.$appKey")
    $previousMutex = [Threading.Mutex]::new($false, "Local\FlightSimLauncher.FoxVoxMic.$appKey")
    $locked = $false
    $previousLocked = $false
    $stop = $null
    $owner = $null
    try {
        $stop = [Threading.EventWaitHandle]::OpenExisting($WatchStopEvent)
        $owner = Get-Process -Id $WatchOwnerId -ErrorAction Stop
        if ($owner.StartTime.ToUniversalTime().Ticks -ne $WatchOwnerTicks) { return }
        while (!$locked -and !$owner.HasExited -and !$stop.WaitOne(0)) {
            try { $locked = $mutex.WaitOne(500) } catch [Threading.AbandonedMutexException] { $locked = $true }
        }
        if (!$locked) { return }
        while (!$previousLocked -and !$owner.HasExited -and !$stop.WaitOne(0)) {
            try { $previousLocked = $previousMutex.WaitOne(500) } catch [Threading.AbandonedMutexException] { $previousLocked = $true }
        }
        if (!$previousLocked) { return }
        Add-Type -Path (Join-Path $PSScriptRoot 'FoxVoxAudio.cs')
        . (Join-Path $PSScriptRoot 'SteamVrHeadset.ps1')
        $cache = @{}
        $lastError = ''
        $missingSamples = 0
        while (!$owner.HasExited -and !$stop.WaitOne(0)) {
            try {
                $fox = Get-FoxVoxMicProcess $WatchFoxExecutable
                Restore-PreviousFoxVoxJournal $route $previousRoute $fox
                $game = Get-FalconMicGame $WatchFalconRoot $cache
                $target = ''
                $headset = ''
                if ($fox -and $game) {
                    $headset = Get-FalconVrHeadset -GameProcess $game
                    if ($headset) {
                        $target = [RampStart.FoxVoxAudio]::ResolveHeadsetCaptureEndpoint($headset)
                    }
                } else { Close-SteamVrHeadsetProbe }
                # Scene focus can briefly disappear during loading. A confirmed flat
                # game or game exit still restores on the first poll.
                if ($game -and !$target -and $route.Flight -and $route.Flight -eq $cache.Game) { $missingSamples++ }
                else { $missingSamples = 0 }
                if ($missingSamples -eq 0 -or $missingSamples -ge 3) {
                    Sync-FoxVoxMicRoute $route $fox $cache.Game $target $headset
                }
                $lastError = ''
            } catch {
                if ($_.Exception.Message -ne $lastError) {
                    $lastError = $_.Exception.Message
                    Add-Content -LiteralPath $route.Log -Value "$(Get-Date -Format o) $lastError"
                }
            }
            $null = $stop.WaitOne(2000)
        }
    } finally {
        if (Get-Command Close-SteamVrHeadsetProbe -ErrorAction SilentlyContinue) {
            try { Close-SteamVrHeadsetProbe } catch {}
        }
        if ($locked -and $previousLocked) {
            try {
                # The policy API needs a PID. If FoxVox closed first, restore as soon
                # as that executable reopens, even outside the launcher. A machine
                # shutdown leaves the journal for the next launch.
                while ([IO.File]::Exists($route.Journal) -or [IO.File]::Exists($previousRoute.Journal) -or $route.RefreshTries -gt 0 -or $previousRoute.RefreshTries -gt 0) {
                    $fox = Get-FoxVoxMicProcess $WatchFoxExecutable
                    if ($fox) {
                        Restore-PreviousFoxVoxJournal $route $previousRoute $fox
                        Sync-FoxVoxMicRoute $route $fox '' ''
                        if ($route.RefreshTries -le 0 -and $previousRoute.RefreshTries -le 0) { break }
                    } elseif (![IO.File]::Exists($route.Journal) -and ![IO.File]::Exists($previousRoute.Journal)) { break }
                    Start-Sleep -Seconds 2
                }
            } finally { $previousMutex.ReleaseMutex(); $mutex.ReleaseMutex() }
        }
        elseif ($locked) { $mutex.ReleaseMutex() }
        if ($owner) { $owner.Dispose() }
        if ($stop) { $stop.Dispose() }
        $mutex.Dispose()
        $previousMutex.Dispose()
    }
}

if ($WatchOwnerId) { Invoke-FoxVoxMicMonitor }
