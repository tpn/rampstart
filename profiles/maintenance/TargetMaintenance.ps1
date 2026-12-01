# Loaded by the per-card scripts. The RampStart coordinator serializes card actions.
function Get-LegacyFlightLockNames($Route) {
    $helpers = $Route.LegacyHelperLocks
    if ($null -ne $helpers -and ($helpers -isnot [array] -or $helpers.Count -gt 8)) {
        throw 'LegacyHelperLocks must be an array of up to eight local flight-helper mutex names.'
    }
    'Local\FlightSimLauncher.Session'
    foreach ($name in @($helpers | Sort-Object -Unique)) {
        if (!$name) { continue }
        if ($name -isnot [string] -or $name -notmatch '^Local\\[A-Z0-9_. -]{1,96}$' -or
            $name -notmatch '(Flight|Lamp|HidHide|Leds|Session)' -or $name -match '^Local\\(RampStart|FlightSimLauncher)\.') {
            throw 'Use only named Local flight, lamp or controller-session mutexes from your installed helpers.'
        }
        if ($name -ne 'Local\ViperFalconHidHideSession') { $name }
    }
    # The original per-simulator helpers take their own locks before this shared one.
    'Local\ViperFalconHidHideSession'
}

function Exit-LegacyFlightLocks($Locks) {
    for ($i=$Locks.Count-1; $i -ge 0; $i--) {
        try { $Locks[$i].ReleaseMutex() } finally { $Locks[$i].Dispose() }
    }
    $Locks.Clear()
}

function Enter-LegacyFlightLocks([string[]]$Names, [bool]$WaitForCleanup, [scriptblock]$RecheckGame) {
    $held = [Collections.Generic.List[Threading.Mutex]]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        foreach ($name in $Names) {
            $handle = [Threading.Mutex]::new($false,$name)
            $owned = $false
            try {
                do {
                    try { $owned = $handle.WaitOne(200) } catch [Threading.AbandonedMutexException] { $owned = $true }
                    if ($owned) { break }
                    if ($RecheckGame) { & $RecheckGame }
                } while ($WaitForCleanup -and $clock.Elapsed.TotalSeconds -lt 35)
                if (!$owned) { throw "The previous Flight Sim Launcher session or controller helper is still active ($name)." }
                $held.Add($handle)
            } finally { if (!$owned) { $handle.Dispose() } }
        }
        return ,$held
    } catch { Exit-LegacyFlightLocks $held; throw }
}

function Assert-MaintenanceIdle($Route) {
    $names = @('TARGETGUI','TARGETScriptEditor','DCS','Falcon BMS','FalconBMS.Launcher',
               'FalconBMS_Alternative_Launcher','aces','FlightSimulator2024','BMS2Target')
    if ($Route.ProcessName) { $names += [IO.Path]::GetFileNameWithoutExtension($Route.ProcessName) }
    $busy = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
    if ($busy.Count) { throw ('Close the active simulator, TARGET or bridge before maintenance: ' + (($busy.ProcessName | Sort-Object -Unique) -join ', ')) }
}

function Get-MaintenanceExe([string]$Path, [string]$Name) {
    if (!$Path -or $Path -notmatch '^[A-Za-z]:[\\/]' -or [IO.Path]::GetFileName($Path) -ne $Name -or
        -not [IO.File]::Exists($Path) -or ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))).DriveType -eq 'Network') {
        throw "Select your installed $Name in the simulator card's cockpit settings."
    }
    return [IO.Path]::GetFullPath($Path)
}

function Write-LampFrame([IO.Stream]$Stream, [string]$Payload) {
    $data = [Text.Encoding]::ASCII.GetBytes($Payload)
    $size = $data.Length + 2
    $packet = [byte[]]::new($size)
    $packet[0] = $size -band 255
    $packet[1] = ($size -shr 8) -band 255
    [Array]::Copy($data, 0, $packet, 2, $data.Length)
    $Stream.Write($packet, 0, $size)
}

function Invoke-LampSweep([IO.Stream]$Stream, [string]$Simulator) {
    try {
        if ($Simulator -eq 'BMS') {
            Start-Sleep -Milliseconds 2000
            $levels = 0,1,2,3,4,5,4,3,2,1
            for ($i = 0; $i -lt 90; $i++) {
                Write-LampFrame $Stream ('u1111211011' + $levels[$i % $levels.Count])
                Start-Sleep -Milliseconds 1000
            }
        } elseif ($Simulator -eq 'DCS') {
            Write-LampFrame $Stream 'vDLED-test'
            Write-LampFrame $Stream 'mF-16C_50'
            foreach ($percent in 0,20,40,60,80,100,80,60,40,20,0) {
                Write-LampFrame $Stream ('uN11L11R11W11Q11A11Z11J11E10V11B3{0:000}' -f $percent)
                Start-Sleep -Milliseconds 1000
            }
            Write-LampFrame $Stream 'uN10L10R10W10Q10A10Z10J10E11V10B3000'
            Start-Sleep -Milliseconds 2000
        } elseif ($Simulator -eq 'WarThunder') {
            Write-LampFrame $Stream 'vWLampTest'
            Write-LampFrame $Stream 'mF-16C_50'
            foreach ($percent in 0,25,50,75,100,75,50,25,0) {
                Write-LampFrame $Stream ('uN11L11R11W11B3{0:000}' -f $percent)
                Start-Sleep -Milliseconds 700
            }
        }
    } finally {
        Write-LampFrame $Stream 'q'
        Start-Sleep -Milliseconds 500
    }
}

function Get-ListeningPorts {
    return [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port
}

function Get-LampListenerIdentity([int]$Port, $Receiver, [string]$Profile, $Recorded, [switch]$AllowOpaqueVendor) {
    if ($Receiver.HasExited) { throw 'The TARGET instance started by this session has exited.' }
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction Stop |
        Where-Object { $_.LocalAddress -in '127.0.0.1','0.0.0.0','::' })
    if (!$listeners.Count) { throw "No loopback-capable TARGET listener on port $Port." }
    $owners = @($listeners | Select-Object -ExpandProperty OwningProcess -Unique)
    if ($owners.Count -ne 1) { throw "Multiple processes listen on port $Port." }
    $worker = Get-CimInstance Win32_Process -Filter ("ProcessId = " + [uint32]$owners[0]) -ErrorAction Stop
    if (!$worker -or !$worker.CreationDate) { throw "Cannot identify the process listening on port $Port." }
    $identity = [pscustomobject]@{ Port=$Port; Receiver=$Receiver.Id; Owner=$worker.ProcessId; Created=$worker.CreationDate }
    if ($Recorded) {
        if ($identity.Port -ne $Recorded.Port -or $identity.Receiver -ne $Recorded.Receiver -or
            $identity.Owner -ne $Recorded.Owner -or $identity.Created -ne $Recorded.Created) {
            throw "The listener on port $Port changed since TARGET startup."
        }
        return $identity
    }
    $earliest = $Receiver.StartTime.AddMilliseconds(-1) # CIM timestamps have microsecond precision.
    $process = $worker
    $visited = @{}
    while ($process -and $process.CreationDate -ge $earliest -and !$visited.ContainsKey($process.ProcessId)) {
        if ($process.ProcessId -eq $Receiver.Id -or $process.ParentProcessId -eq $Receiver.Id) { return $identity }
        $visited[$process.ProcessId] = $true
        $parent = Get-CimInstance Win32_Process -Filter ("ProcessId = " + [uint32]$process.ParentProcessId) -ErrorAction Stop
        if (!$parent -or $parent.CreationDate -gt $process.CreationDate) { break }
        $process = $parent
    }
    # Some installs broker the interpreter through the vendor service. Require the
    # specific installed binaries, service parent, profile argument and new worker.
    if ($worker.Name -in 'Interpreter.exe','TmService.exe' -and $Profile) {
        $gui = $Receiver.MainModule.FileName
        $root = [IO.Path]::GetDirectoryName($gui)
        if ([IO.Path]::GetFileName($root) -in 'x64','x86') { $root = [IO.Path]::GetDirectoryName($root) }
        if ([IO.Path]::GetFileName($gui) -eq 'TARGETGUI.exe' -and
            (!$worker.ExecutablePath -or $worker.ExecutablePath -eq (Join-Path $root $worker.Name))) {
            $service = Get-CimInstance Win32_Service -Filter "Name='TmWinService' AND State='Running'" -ErrorAction Stop
            if ($service -and $service.PathName.Trim('"') -eq (Join-Path $root 'TmService.exe')) {
                $serviceOwned = $worker.Name -eq 'TmService.exe' -and $service.ProcessId -eq $worker.ProcessId
                $missingParent = $false
                if ($worker.Name -eq 'Interpreter.exe' -and $worker.CreationDate -ge $earliest) {
                    $selectedProfile = $worker.CommandLine -match ('(?:^|[\s"])' + [regex]::Escape($Profile) + '(?=$|[\s"])')
                    $parentId = $worker.ParentProcessId
                    if ($parentId -ne $service.ProcessId) {
                        $parent = Get-CimInstance Win32_Process -Filter ("ProcessId = " + [uint32]$parentId) -ErrorAction Stop
                        $missingParent = !$parent -and $worker.ExecutablePath -eq (Join-Path $root 'Interpreter.exe')
                        if ($parent -and $parent.ExecutablePath -eq (Join-Path $root 'spawn.exe') -and $parent.CreationDate -ge $earliest -and
                            $parent.CreationDate -le $worker.CreationDate) { $parentId = $parent.ParentProcessId }
                    }
                    $serviceOwned = $parentId -eq $service.ProcessId
                    if ($serviceOwned -and $worker.ExecutablePath -and $selectedProfile) {
                        return $identity
                    }
                    if ($worker.CommandLine -match '\.tmc(?=["\s]|$)' -and !$selectedProfile) {
                        $serviceOwned = $false
                        $missingParent = $false
                    }
                }
                if ($serviceOwned -or $missingParent) {
                    $message = "Port $Port belongs to the installed TARGET service or interpreter (PID $($worker.ProcessId)); its link to the running profile could not be verified."
                    if ($AllowOpaqueVendor) {
                        Write-Warning "$message The simulator can use its usual bridge; RampStart will skip its own lamp-clear packet."
                        return
                    }
                    throw [UnauthorizedAccessException]::new($message)
                }
            }
        }
    }
    throw "The listener on port $Port ($($worker.Name), PID $($worker.ProcessId), parent $($worker.ParentProcessId)) does not belong to the verified TARGET session."
}

function Close-SessionTarget($Receiver, [int]$GraceMilliseconds) {
    if ($Receiver.HasExited) { return $true }
    $requested = $Receiver.CloseMainWindow()
    if (!$requested -and !$Receiver.HasExited -and $Receiver.MainWindowHandle -eq [IntPtr]::Zero) {
        if (!('RampStart.TargetGuiWindow' -as [type])) {
            $source = Join-Path $PSScriptRoot 'TargetGuiWindow.cs'
            if (![IO.File]::Exists($source)) { $source = Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'runtime\TargetGuiWindow.cs' }
            Add-Type -Path $source
        }
        $requested = [RampStart.TargetGuiWindow]::CloseHiddenMainWindow($Receiver.Id)
    }
    if (!$requested -and !$Receiver.HasExited) { Write-Verbose "TARGET PID $($Receiver.Id) has no eligible main window to close." }
    return $Receiver.WaitForExit($GraceMilliseconds)
}

function Assert-LampReceiversClosed($Route) {
    # The controller journal is shared by all four cards. A worker can outlive its GUI.
    $ports = @(2323, 29914, 29915)
    if ($Route.TargetProfile.ReadyPort) { $ports += $Route.TargetProfile.ReadyPort }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $busy = @(Get-ListeningPorts | Where-Object { $_ -in $ports } | Sort-Object -Unique)
        if (!$busy.Count) { return }
        if ($clock.Elapsed.TotalSeconds -ge 3) { throw "A TARGET receiver port ($($busy -join ', ')) is still listening. Stop the profile before restoring controllers." }
        Start-Sleep -Milliseconds 200
    }
}

function Get-LocalPath([string]$Value, [string]$Field, [string]$PathType) {
    if ($Value -notmatch '^[A-Za-z]:[\\/]' -or $Value.Substring(2).Contains(':')) { throw "$Field must be a full path on a local drive." }
    $path = [IO.Path]::GetFullPath($Value)
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
    if ($drive.DriveType -eq 'Network') { throw "$Field must be on a local drive." }
    if (-not (Test-Path -LiteralPath $path -PathType $PathType)) { throw "$Field was not found: $path" }
    return $path
}

function Get-TargetWorkingDirectory([string]$Executable, $Selected) {
    if ($null -ne $Selected -and $Selected -isnot [string]) { throw "The route field 'WorkingDirectory' must be a string." }
    if (![string]::IsNullOrWhiteSpace($Selected)) { return Get-LocalPath $Selected.Trim() 'WorkingDirectory' 'Container' }
    $directory = [IO.Path]::GetDirectoryName($Executable)
    if ([IO.Path]::GetFileName($directory) -in 'x64','x86') { $directory = [IO.Path]::GetDirectoryName($directory) }
    return $directory
}

function Start-LampReceiver([string]$Executable, [string]$Profile, [string]$WorkingDirectory) {
    return Start-Process -FilePath $Executable -ArgumentList ('-r "' + $Profile + '"') -WorkingDirectory $WorkingDirectory -WindowStyle Hidden -PassThru
}

function Connect-LampReceiver([int]$Port, $Receiver, [string]$Profile, $Recorded) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($Port -notin @(Get-ListeningPorts)) {
        if ($Receiver.HasExited -or $timer.Elapsed.TotalSeconds -ge 30) { throw "TARGET did not start the lamp receiver on port $Port." }
        Start-Sleep -Milliseconds 250
    }
    $verified = Get-LampListenerIdentity $Port $Receiver $Profile $Recorded
    $client = [Net.Sockets.TcpClient]::new()
    try {
        if (!$client.ConnectAsync([Net.IPAddress]::Loopback, $Port).Wait(2500)) { throw 'Timed out connecting to TARGET.' }
        $null = Get-LampListenerIdentity $Port $Receiver $Profile $verified
        $client.SendTimeout = 2000
        return $client
    } catch { $client.Dispose(); throw }
}

function Restore-SavedCloak([string]$Cli, [string]$Journal, $Route) {
    Assert-MaintenanceIdle $Route
    if (![IO.File]::Exists($Journal)) { Write-Output 'No pending RampStart HidHide recovery.'; return }
    Assert-LampReceiversClosed $Route
    Complete-TargetHidHideTransition ([pscustomobject]@{ Cli=$Cli; RecoveryPath=$Journal })
}

function Get-LegacyHidHideJournals {
    # The inner Falcon helper saved lists after the outer launcher suspended the cloak.
    foreach ($name in 'FalconBMS-HidHide\restore.json','FlightSimLauncher\target-hidhide-restore.json') {
        $path = Join-Path $env:LOCALAPPDATA $name
        if ([IO.File]::Exists($path)) { $path }
    }
}

function Restore-LegacyHidHide($Route, [string[]]$Journals, [string]$RampStartJournal) {
    Assert-MaintenanceIdle $Route
    if ([IO.File]::Exists($RampStartJournal)) { throw 'Both launchers have pending HidHide snapshots. Review their session logs to determine the recovery order.' }
    Assert-LampReceiversClosed $Route
    $cli = Get-HidHideRecoveryCli $Route ''
    $snapshots = foreach ($file in $Journals) {
        $full = [IO.Path]::GetFileName($file) -eq 'restore.json'
        $snapshot = Read-HidHideJournal $file -LegacyFull:$full
        if (!$full -and ($null -ne $snapshot.Inverse -or $snapshot.PSObject.Properties['Apps'])) { throw 'Unexpected launcher cloak recovery format.' }
        $snapshot
    }
    # Validate both before changing the driver. Each verified step is safe to retry.
    for ($i = 0; $i -lt $Journals.Count; $i++) {
        Set-HidHideConfiguration ([pscustomobject]@{Cli=$cli}) @($snapshots)[$i]
        [IO.File]::Delete($Journals[$i])
    }
    Write-Output 'Previous launcher controller configuration restored and verified.'
}

function Get-HidHideRecoveryCli($Route, [string]$Journal) {
    $recorded = if ([IO.File]::Exists($Journal)) { (Read-HidHideJournal $Journal).HidHideExecutable }
    $standard = Join-Path $env:ProgramFiles 'Nefarius Software Solutions\HidHide\x64\HidHideCLI.exe'
    foreach ($path in $recorded,$Route.HidHideFlight.Executable,$Route.TargetProfile.HidHideExecutable,$standard) {
        if ($path -and [IO.File]::Exists($path)) { return Get-MaintenanceExe $path 'HidHideCLI.exe' }
    }
    throw 'Select the installed HidHideCLI.exe in the cockpit settings to recover the saved controller configuration.'
}

function Invoke-RampStartMaintenance(
    [ValidateSet('BMS','DCS','WarThunder','MSFS2024')][string]$Simulator,
    [ValidateSet('LampTest','Restore')][string]$Action,
    [string]$DataRoot = (Join-Path $env:LOCALAPPDATA 'RampStart')
) {
    $ErrorActionPreference = 'Stop'
    $routeFile = if ($env:RAMPSTART_ROUTE_FILE) { $env:RAMPSTART_ROUTE_FILE } else { Join-Path $DataRoot "routes\$Simulator.json" }
    if (![IO.File]::Exists($routeFile)) { throw "Save the $Simulator card's cockpit settings before maintenance." }
    $route = Get-Content -LiteralPath $routeFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $mutex = [Threading.Mutex]::new($false, 'Local\RampStart.TargetMaintenance')
    $locked = $false
    $legacyLocks = $null
    try {
        try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { throw 'Another TARGET maintenance operation is running.' }
        $legacyLocks = Enter-LegacyFlightLocks @(Get-LegacyFlightLockNames $route) $false $null
        $legacy = @(Get-LegacyHidHideJournals)
        if ($legacy.Count) {
            if ($Action -ne 'Restore') { throw 'A previous launcher has an unfinished controller recovery. Close TARGET and choose Restore controllers first.' }
            . (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'examples\TargetHidHide.ps1')
            Restore-LegacyHidHide $route $legacy (Join-Path $DataRoot 'target-hidhide-restore.json')
            return
        }
        Assert-MaintenanceIdle $route
        $target = $route.TargetProfile
        $enabled = ($target.SuspendHidHide -is [bool] -and $target.SuspendHidHide) -or ($null -ne $route.HidHideFlight)
        $journal = Join-Path $DataRoot 'target-hidhide-restore.json'
        if ($enabled -or ($Action -eq 'Restore' -and [IO.File]::Exists($journal))) {
            . (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'examples\TargetHidHide.ps1')
            $cli = Get-HidHideRecoveryCli $route $journal
        }
        if ($Action -eq 'Restore') {
            if (!$enabled -and ![IO.File]::Exists($journal)) { Write-Output 'No pending RampStart HidHide recovery.'; return }
            Restore-SavedCloak $cli $journal $route
            return
        }
        if ($Simulator -eq 'MSFS2024') { throw 'MSFS 2024 has no included lamp receiver.' }
        $ports = @{ BMS=2323; DCS=29914; WarThunder=29915 }
        $entries = @{ BMS='FalconBMS.tmc'; DCS='TMHotasLEDSync.tmc'; WarThunder='WarThunder.tmc' }
        $port = $ports[$Simulator]
        if ($target.Profile -and $null -ne $target.ReadyPort) {
            if (($target.ReadyPort -isnot [int] -and $target.ReadyPort -isnot [long]) -or $target.ReadyPort -lt 1 -or $target.ReadyPort -gt 65535) {
                throw 'Select a TARGET profile with a lamp receiver and set its readiness port in the simulator card.'
            }
            $port = $target.ReadyPort
        }
        $activePorts = @(Get-ListeningPorts)
        foreach ($p in (@($ports.Values) + $port)) { if ($p -in $activePorts) { throw "A receiver is already listening on port $p. Close it before the lamp test." } }
        $exe = Get-MaintenanceExe $target.Executable 'TARGETGUI.exe'
        $directory = Get-TargetWorkingDirectory $exe $target.WorkingDirectory
        $profile = $target.Profile
        if (!$profile) { $profile = Join-Path (Split-Path $PSScriptRoot) ("target\$Simulator\" + $entries[$Simulator]) }
        if ($profile -notmatch '^[A-Za-z]:[\\/]' -or [IO.Path]::GetExtension($profile) -ne '.tmc' -or ![IO.File]::Exists($profile) -or
            ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($profile))).DriveType -eq 'Network') {
            throw "Select an existing local TARGET .tmc file for the lamp test: $profile"
        }
        $receiver = $null
        $client = $null
        try {
            if ($enabled) { $null = Start-TargetHidHideTransition -Cli $cli -RecoveryPath $journal }
            $receiver = Start-LampReceiver $exe $profile $directory
            if (!$receiver) { throw 'Windows did not supply a process handle for TARGET.' }
            $client = Connect-LampReceiver $port $receiver $profile
            Invoke-LampSweep ($client.GetStream()) $Simulator
            Write-Output 'Lamp sweep sent. Check the physical lamps for confirmation.'
        } finally {
            if ($client) { $client.Dispose() }
            try {
                if ($receiver -and !$receiver.HasExited) {
                    if (!(Close-SessionTarget $receiver 10000)) { throw 'TARGET is still open. Select STOP PROFILE and close TARGET, then use Restore if HidHide was enabled.' }
                }
            } finally {
                if ($receiver) { $receiver.Dispose() }
                if ($enabled -and [IO.File]::Exists($journal)) { Restore-SavedCloak $cli $journal $route }
            }
        }
    } finally {
        if ($legacyLocks) { Exit-LegacyFlightLocks $legacyLocks }
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
