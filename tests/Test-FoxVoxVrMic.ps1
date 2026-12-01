# These fixtures replace the OS audio policy and never touch a live microphone.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'runtime\FoxVoxVrMic.ps1')
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'runtime\SteamVrHeadset.ps1')
function Assert($Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Get-FoxVoxMicRole([int]$ProcessId, [int]$Role) { $script:preferences[$Role] }
function Set-FoxVoxMicRole([int]$ProcessId, [int]$Role, [string]$Endpoint) {
    if ($script:failRole -eq $Role) { throw 'Fixture policy write failed' }
    $script:preferences[$Role] = $Endpoint
    $script:writes++
}
function Update-FoxVoxMicRecognition([int]$ProcessId) {
    $script:refreshes++
    if ($script:failRefresh) { throw 'Fixture recognizer is starting' }
    return 'Fixture recognition refreshed'
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('foxvox-mic-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($temp)
try {
    $journal = Join-Path $temp 'recovery.json'
    $log = Join-Path $temp 'headset-switch.log'
    $monitor = @{ Journal=$journal; Flight=''; Target='' }
    $fox = [pscustomobject]@{ Id=123; Path='C:\Fixtures\FoxVox.exe' }
    $script:preferences = [object[]]@('mpow', $null, 'comms')
    $script:failRole = -1
    $script:writes = 0
    $script:refreshes = 0
    Sync-FoxVoxMicRoute $monitor $fox 'flat' ''
    Assert ($writes -eq 0 -and !(Test-Path $journal)) 'Flat flight changed microphone'
    Sync-FoxVoxMicRoute $monitor $null 'vr' 'g2'
    Assert ($writes -eq 0) 'Tried to configure a missing FoxVox process'
    Sync-FoxVoxMicRoute $monitor $fox 'vr' 'g2'
    Assert ($writes -eq 3 -and ($preferences -join ',') -eq 'g2,g2,g2') 'VR did not route all three roles'
    Assert ($refreshes -eq 1) 'Expected one recognition refresh for the batch'
    $script:preferences[0] = 'manual'
    $fox.Id = 124
    Sync-FoxVoxMicRoute $monitor $fox 'vr' 'g2'
    Assert ($writes -eq 3) 'An active flight overwrote a manual preference when FoxVox restarted'
    Sync-FoxVoxMicRoute $monitor $fox '' ''
    Assert ($refreshes -eq 2) 'Restore should refresh recognition once'
    Assert (($preferences -join ',') -eq 'manual,,comms' -and !(Test-Path $journal)) 'Did not restore the exact defaults and preserve the manual change'
    $script:failRole = 1
    try { Sync-FoxVoxMicRoute $monitor $fox 'next-vr' 'g2' } catch {}
    Assert ((Test-Path $journal) -and $preferences[0] -eq 'g2' -and $preferences[2] -eq 'comms') 'Partial policy write did not leave a recoverable transaction'
    $script:failRole = -1
    $restarted = @{ Journal=$journal; Flight=''; Target='' }
    Sync-FoxVoxMicRoute $restarted $fox '' ''
    Assert (($preferences -join ',') -eq 'manual,,comms' -and !(Test-Path $journal)) 'Crash recovery failed'
    $script:preferences = @('g2','g2','g2')
    $before = $writes
    $initialRefreshes = $refreshes
    Sync-FoxVoxMicRoute $restarted $fox 'vr' 'g2'
    Sync-FoxVoxMicRoute $restarted $fox 'vr' 'g2'
    Sync-FoxVoxMicRoute $restarted $fox '' ''
    Assert ($writes -eq $before -and !(Test-Path $journal)) 'Existing G2 preference was rewritten'
    Assert ($refreshes -eq $initialRefreshes+1) 'A new G2 flight with matching stored preferences must refresh exactly once'
    $script:preferences = @('mpow','comms','personal')
    Sync-FoxVoxMicRoute $restarted $fox 'vr-interrupted' 'g2'
    $script:failRole = 1
    try { Sync-FoxVoxMicRoute $restarted $fox '' '' } catch {}
    Assert ((Test-Path $journal) -and $preferences[0] -eq 'mpow') 'Partial restoration lost the journal'
    $script:failRole = -1
    # Simulate a prior monitor reaching the last policy write just before exiting.
    $script:preferences = @('mpow','comms','personal')
    $initialRefreshes = $refreshes
    $writesBeforeRecovery = $writes
    Sync-FoxVoxMicRoute $restarted $fox '' ''
    Assert ($refreshes -eq $initialRefreshes+1 -and $writes -eq $writesBeforeRecovery -and !(Test-Path $journal)) 'Completed policy restoration left the recognizer on a stale stream'
    $script:preferences[0] = 'mpow'
    $script:failRefresh = $true
    $before = $refreshes
    foreach ($i in 1..5) { Sync-FoxVoxMicRoute $restarted $fox 'vr-late' 'g2' }
    Assert ($refreshes -eq ($before + 3)) 'Recognition refresh retries were not bounded'
    $script:failRefresh = $false
    Sync-FoxVoxMicRoute $restarted $fox '' ''
    Assert ($preferences[0] -eq 'mpow') 'Could not restore after recognition refresh failed'

    $g2 = Get-FoxVoxHeadsetName -Model 'HP Reverb Virtual Reality Headset G2'
    $psvr2 = Get-FoxVoxHeadsetName -Model 'PS VR2'
    $frame = Get-FoxVoxHeadsetName -Model 'Deckard MP' -Driver 'vrlink'
    Assert ($g2 -eq 'Reverb G2' -and $psvr2 -eq 'PS VR2') 'SteamVR headset models did not resolve to their microphone profiles'
    Assert ($frame -eq 'Steam Frame' -and (Get-FoxVoxHeadsetName 'Steam Frame' 'vrlink') -eq $frame) 'Steam Frame model names failed to resolve'
    Assert (!(Get-FoxVoxHeadsetName 'Oculus Quest3' 'vrlink')) 'A Quest stream matched the Steam Frame microphone profile'
    Assert (!(Get-FoxVoxHeadsetName 'Deckard MP' 'VirtualDesktop')) 'An unrelated streaming driver matched the Steam Frame microphone profile'
    Assert (!(Get-FoxVoxHeadsetName -Model 'Quest 3')) 'An unsupported headset matched a microphone profile'
    Assert (!(Get-FoxVoxHeadsetName -Model 'PS VR2 Sense Controller')) 'A controller model matched the headset microphone profile'
    Assert (!(Get-FoxVoxHeadsetName -Model '')) 'Loss of the Falcon VR scene matched a microphone profile'

    $script:preferences = [object[]]@('desktop', $null, 'chat')
    $restarted.Log = $log
    $beforeRefreshes = $refreshes
    $before = $writes
    Sync-FoxVoxMicRoute $restarted $fox 'same-flight' '' $psvr2
    Assert ($writes -eq $before -and $refreshes -eq $beforeRefreshes) 'A PS VR2 scene with no microphone changed the desktop route'
    Sync-FoxVoxMicRoute $restarted $fox 'same-flight' 'g2-endpoint' $g2
    Assert (($preferences -join ',') -eq 'g2-endpoint,g2-endpoint,g2-endpoint') 'G2 entry did not set its microphone'
    Sync-FoxVoxMicRoute $restarted $fox 'same-flight' 'sony-endpoint' $psvr2
    Assert (($preferences -join ',') -eq 'sony-endpoint,sony-endpoint,sony-endpoint') 'Headset change in the same BMS process left FoxVox on the G2'
    $before = $writes
    Sync-FoxVoxMicRoute $restarted $fox 'same-flight' 'sony-endpoint' $psvr2
    Assert ($writes -eq $before -and $refreshes -eq $beforeRefreshes + 2) 'An unchanged PS VR2 route was applied more than once'
    Sync-FoxVoxMicRoute $restarted $fox '' ''
    Assert (($preferences -join ',') -eq 'desktop,,chat' -and !(Test-Path $journal)) 'Switching headsets lost the previous desktop capture preferences'
    Assert ($refreshes -eq $beforeRefreshes + 3) 'Leaving a PS VR2 flight did not refresh FoxVox'
    Assert (Select-String -LiteralPath $log -SimpleMatch 'PS VR2' -Quiet) 'The route log did not identify the PS VR2'

    Sync-FoxVoxMicRoute $restarted $fox 'frame-flight' '' $frame
    Assert (($preferences -join ',') -eq 'desktop,,chat' -and !(Test-Path $journal)) 'The missing Steam microphone changed a capture preference'
    Sync-FoxVoxMicRoute $restarted $fox 'frame-flight' 'steam-mic' $frame
    Assert (($preferences -join ',') -eq 'steam-mic,steam-mic,steam-mic') 'Steam Frame did not route all FoxVox roles'
    $before = $writes
    $beforeRefreshes = $refreshes
    Sync-FoxVoxMicRoute $restarted $fox 'frame-flight' 'steam-mic' $frame
    Assert ($writes -eq $before -and $refreshes -eq $beforeRefreshes) 'An unchanged Steam Frame route was reapplied'
    Sync-FoxVoxMicRoute $restarted $fox 'frame-flight' '' ''
    Assert (($preferences -join ',') -eq 'desktop,,chat' -and !(Test-Path $journal)) 'Leaving Steam Frame for an unsupported stream did not restore the desktop capture preferences'

    # The launcher opens V3 before a renderer has been chosen. Discover mode from
    # the actual configured installation, caching only for that one process.
    $root = 'C:\Fixture Falcon'
    $script:game = [pscustomobject]@{ Id=300; StartTime=[datetime]::UtcNow; Path="$root\Bin\x64\Falcon BMS.exe" }
    function Get-Process { param($Name,$ErrorAction) $script:game }
    function Get-CimInstance { param($ClassName,$Filter,$ErrorAction) [pscustomobject]@{ CommandLine=$script:commandLine } }
    $cache = @{}
    $script:commandLine = '"C:\Fixture Falcon\Bin\x64\Falcon BMS.exe" -nomovie'
    Assert (!(Get-FalconMicGame $root $cache)) 'A flat launch looked like VR'
    $script:game.Id++
    $script:commandLine += ' -xr'
    Assert ((Get-FalconMicGame $root $cache).Id -eq 301) 'OpenXR process was not recognized'
    $script:game.Id++
    $script:commandLine = '"C:\Fixture Falcon\Bin\x64\Falcon BMS.exe" -vr'
    Assert ((Get-FalconMicGame $root $cache).Id -eq 302) 'OpenVR process was not recognized'
    Assert (!(Get-FalconMicGame 'C:\Different Installation' $cache)) 'Another Falcon installation was mistaken for the configured one'

    $legacyJournal = Join-Path $temp 'previous-journal.json'
    $legacy = @{ Journal=$legacyJournal; Flight=''; Target='' }
    $current = @{ Journal=$journal; Flight=''; Target='' }
    foreach ($newest in 'current','legacy') {
        $script:preferences = @('desktop','','radio')
        $older,$newer = if ($newest -eq 'current') { $legacy,$current } else { $current,$legacy }
        Sync-FoxVoxMicRoute $older $fox 'older flight' 'old endpoint'
        Sync-FoxVoxMicRoute $newer $fox 'newer flight' 'new endpoint'
        [IO.File]::SetLastWriteTimeUtc($older.Journal,[DateTime]::UtcNow.AddMinutes(-1))
        $script:preferences[2]='user override'
        Restore-PreviousFoxVoxJournal $current $legacy $fox
        Sync-FoxVoxMicRoute $current $fox '' ''
        Assert (($preferences -join ',') -eq 'desktop,,user override' -and !(Test-Path $legacyJournal) -and !(Test-Path $journal)) 'Legacy and current recovery records did not unwind in reverse order'
    }
    $realLocalData = $env:LOCALAPPDATA
    $worker = $null
    try {
        $env:LOCALAPPDATA = $temp
        $absent = Join-Path $temp 'Absent FoxVox Fixture.exe'
        $worker = Start-FoxVoxMicMonitor $absent $root
        Start-Sleep -Milliseconds 1800
        Assert ($worker -and !$worker.Process.HasExited) 'Isolated monitor exited during startup'
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $key=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($absent.ToUpperInvariant()))).Replace('-','') }
        finally { $sha.Dispose() }
        foreach ($prefix in 'RampStart','FlightSimLauncher') {
            $check=[Threading.Mutex]::OpenExisting("Local\$prefix.FoxVoxMic.$key")
            try {
                if ($check.WaitOne(0)) { $check.ReleaseMutex(); throw "The $prefix microphone monitor mutex was not held." }
            } finally { $check.Dispose() }
        }
        $workerId = $worker.Process.Id
        Stop-FoxVoxMicMonitor $worker
        $worker = $null
        Assert (![Diagnostics.Process]::GetProcesses().Where({$_.Id -eq $workerId})) 'Isolated monitor did not exit on signal'
    } finally {
        $env:LOCALAPPDATA = $realLocalData
        if ($worker) { Stop-FoxVoxMicMonitor $worker }
        if ([IO.Directory]::Exists((Join-Path $temp 'RampStart'))) { [IO.Directory]::Delete((Join-Path $temp 'RampStart')) }
    }
    Write-Output 'PASS: headset selection, switching, flat flights, manual role changes, both launcher locks, exact recovery and cross-version journals.'
} finally {
    [IO.File]::Delete($journal)
    [IO.File]::Delete($log)
    [IO.Directory]::Delete($temp)
}
