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

function Invoke-LampSweep([IO.Stream]$Stream, [string]$Simulator, [int]$StepMilliseconds = 650) {
    if ($Simulator -eq 'DCS') { Write-LampFrame $Stream 'vDRampStart' }
    if ($Simulator -eq 'WarThunder') { Write-LampFrame $Stream 'vWRampStart' }
    if ($Simulator -ne 'BMS') { Write-LampFrame $Stream 'mF-16C_50' }
    try {
        foreach ($level in 0,1,2,3,4,5,4,3,2,1,0) {
            $payload = switch ($Simulator) {
                'BMS' { 'u1111211011' + $level }
                'DCS' { 'uN11L11R11W11Q11A11Z11J11E10V11B3{0:000}' -f ($level * 20) }
                'WarThunder' { 'uN11L11R11W11B3{0:000}' -f ($level * 20) }
            }
            Write-LampFrame $Stream $payload
            if ($StepMilliseconds) { Start-Sleep -Milliseconds $StepMilliseconds }
        }
    } finally {
        Write-LampFrame $Stream 'q'
        if ($StepMilliseconds) { Start-Sleep -Milliseconds 250 }
    }
}

function Get-ListeningPorts {
    return [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port
}

function Assert-ReceiverOwner([int]$Port, $Receiver) {
    if ($Receiver.HasExited) { throw 'The TARGET instance started by this test has exited.' }
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction Stop |
        Where-Object { $_.LocalAddress -in '127.0.0.1','0.0.0.0','::' })
    if (!$listeners.Count) { throw "No loopback-capable TARGET listener on port $Port." }
    foreach ($listener in $listeners) {
        $owner = $listener.OwningProcess
        $visited = @{}
        while ($owner -and $owner -ne $Receiver.Id -and !$visited.ContainsKey($owner)) {
            $visited[$owner] = $true
            $process = Get-CimInstance Win32_Process -Filter ("ProcessId = " + [uint32]$owner) -ErrorAction Stop
            if (!$process -or $process.CreationDate -lt $Receiver.StartTime.AddSeconds(-1)) { break }
            $owner = $process.ParentProcessId
        }
        if ($owner -ne $Receiver.Id) { throw "The listener on port $Port does not belong to the TARGET process started by this lamp test." }
    }
}

function Start-LampReceiver([string]$Executable, [string]$Profile) {
    $directory = [IO.Path]::GetDirectoryName($Executable)
    if ([IO.Path]::GetFileName($directory) -in 'x64','x86') { $directory = [IO.Path]::GetDirectoryName($directory) }
    return Start-Process -FilePath $Executable -ArgumentList ('-r "' + $Profile + '"') -WorkingDirectory $directory -WindowStyle Hidden -PassThru
}

function Connect-LampReceiver([int]$Port, $Receiver) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($Port -notin @(Get-ListeningPorts)) {
        if ($Receiver.HasExited -or $timer.Elapsed.TotalSeconds -ge 30) { throw "TARGET did not start the lamp receiver on port $Port." }
        Start-Sleep -Milliseconds 250
    }
    Assert-ReceiverOwner $Port $Receiver
    $client = [Net.Sockets.TcpClient]::new()
    try {
        if (!$client.ConnectAsync([Net.IPAddress]::Loopback, $Port).Wait(2500)) { throw 'Timed out connecting to TARGET.' }
        Assert-ReceiverOwner $Port $Receiver
        $client.SendTimeout = 2000
        return $client
    } catch { $client.Dispose(); throw }
}

function Restore-SavedCloak([string]$Cli, [string]$Journal, $Route) {
    Assert-MaintenanceIdle $Route
    if (![IO.File]::Exists($Journal)) { Write-Output 'No pending RampStart HidHide recovery.'; return }
    Complete-TargetHidHideTransition ([pscustomobject]@{ Cli=$Cli; RecoveryPath=$Journal })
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
        foreach ($record in 'FlightSimLauncher\target-hidhide-restore.json','FalconBMS-HidHide\restore.json') {
            if ([IO.File]::Exists((Join-Path $env:LOCALAPPDATA $record))) {
                throw 'Complete the pending controller recovery in the original Flight Sim Launcher first.'
            }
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
        $activePorts = @(Get-ListeningPorts)
        foreach ($p in $ports.Values) { if ($p -in $activePorts) { throw "A receiver is already listening on port $p. Close it before the lamp test." } }
        $exe = Get-MaintenanceExe $target.Executable 'TARGETGUI.exe'
        $profile = Join-Path (Split-Path $PSScriptRoot) ("target\$Simulator\" + $entries[$Simulator])
        if (![IO.File]::Exists($profile)) { throw "The distributed TARGET entry point is missing: $profile" }
        $receiver = $null
        $client = $null
        try {
            if ($enabled) { $null = Start-TargetHidHideTransition -Cli $cli -RecoveryPath $journal }
            $receiver = Start-LampReceiver $exe $profile
            if (!$receiver) { throw 'Windows did not supply a process handle for TARGET.' }
            $client = Connect-LampReceiver $ports[$Simulator] $receiver
            Invoke-LampSweep ($client.GetStream()) $Simulator
            Write-Output 'Lamp sweep sent. Check the physical lamps for confirmation.'
        } finally {
            if ($client) { $client.Dispose() }
            try {
                if ($receiver -and !$receiver.HasExited) {
                    $null = $receiver.CloseMainWindow()
                    if (!$receiver.WaitForExit(5000)) { throw 'TARGET is still open. Select STOP PROFILE and close TARGET, then use Restore if HidHide was enabled.' }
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
