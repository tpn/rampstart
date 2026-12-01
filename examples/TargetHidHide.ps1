# TARGET must see the real devices while it creates or removes its virtual controller.
function Invoke-TargetHidHide($State, [string[]]$Commands) {
    $output = @(& $State.Cli @Commands 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "HidHide transition failed: $output" }
    return $output
}

function Read-HidHideConfiguration($State, [switch]$Full) {
    $commands = if ($Full) { '--cloak-state','--inv-state','--app-list','--dev-list' } else { '--cloak-state' }
    $lines = @(Invoke-TargetHidHide $State $commands)
    if (($lines -contains '--cloak-on') -eq ($lines -contains '--cloak-off')) { throw 'Cannot read HidHide cloak state.' }
    $snapshot = [ordered]@{ Cloak = $lines -contains '--cloak-on' }
    if ($Full) {
        if (($lines -contains '--inv-on') -eq ($lines -contains '--inv-off')) { throw 'Cannot read HidHide inverse mode.' }
        $snapshot.Inverse = $lines -contains '--inv-on'
        $snapshot.Applications = @($lines | ForEach-Object { if ($_ -match '^--app-reg "(.*)"$') { $Matches[1] } })
        $snapshot.Devices = @($lines | ForEach-Object { if ($_ -match '^--dev-hide "(.*)"$') { $Matches[1] } })
        foreach ($line in $lines) {
            if ($line -match '^--(app-reg|dev-hide)\b' -and $line -notmatch '^--(app-reg|dev-hide) "[^"]+"$') {
                throw 'HidHide returned an unreadable application or device entry.'
            }
        }
    }
    [pscustomobject]$snapshot
}

function Suspend-TargetHidHide($State) {
    Invoke-TargetHidHide $State @('--cloak-off') | Out-Null
    if ((Read-HidHideConfiguration $State).Cloak) { throw 'HidHide is still active. Controller switching was stopped.' }
}

function Set-HidHideConfiguration($State, $Desired) {
    $full = $null -ne $Desired.Inverse
    $commands = [Collections.Generic.List[string]]::new()
    if ($full) {
        $current = Read-HidHideConfiguration $State -Full
        $commands.Add('--cloak-off')
        foreach ($app in $current.Applications) {
            if ($app -notin $Desired.Applications) { $commands.Add('--app-unreg'); $commands.Add($app) }
        }
        foreach ($device in $current.Devices) {
            if ($device -notin $Desired.Devices) { $commands.Add('--dev-unhide'); $commands.Add($device) }
        }
        foreach ($app in $Desired.Applications) {
            if ($app -notin $current.Applications) { $commands.Add('--app-reg'); $commands.Add($app) }
        }
        foreach ($device in $Desired.Devices) {
            if ($device -notin $current.Devices) { $commands.Add('--dev-hide'); $commands.Add($device) }
        }
        $commands.Add($(if ($Desired.Inverse) { '--inv-on' } else { '--inv-off' }))
    }
    $commands.Add($(if ($Desired.Cloak) { '--cloak-on' } else { '--cloak-off' }))
    Invoke-TargetHidHide $State $commands.ToArray() | Out-Null
    $actual = Read-HidHideConfiguration $State -Full:$full
    if ($actual.Cloak -ne $Desired.Cloak) { throw 'HidHide cloak verification failed. The recovery file was retained.' }
    if ($full -and (($actual.Inverse -ne $Desired.Inverse) -or
        (Compare-Object @($actual.Applications | Sort-Object -Unique) @($Desired.Applications | Sort-Object -Unique)) -or
        (Compare-Object @($actual.Devices | Sort-Object -Unique) @($Desired.Devices | Sort-Object -Unique)))) {
        throw 'HidHide application list, device list or inverse mode verification failed. The recovery file was retained.'
    }
}

function Read-HidHideJournal([string]$RecoveryPath, [switch]$LegacyFull) {
    $saved = Get-Content -LiteralPath $RecoveryPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($saved.Cloak -isnot [bool]) { throw "Invalid HidHide recovery file: $RecoveryPath" }
    if ($LegacyFull) {
        if ($saved.Apps -isnot [array] -or $saved.PSObject.Properties['Applications']) { throw 'Invalid Falcon HidHide application list.' }
        $saved | Add-Member -NotePropertyName Applications -NotePropertyValue $saved.Apps
    }
    $fullKeys = @('Inverse','Applications','Devices' | Where-Object { $saved.PSObject.Properties[$_] })
    if ($fullKeys.Count) {
        if ($saved.Inverse -isnot [bool] -or $saved.Applications -isnot [array] -or $saved.Devices -isnot [array]) {
            throw 'The saved HidHide configuration is incomplete.'
        }
        foreach ($item in @($saved.Applications) + @($saved.Devices)) {
            if ($item -isnot [string] -or !$item -or $item -match '^--|["\x00-\x1f]') { throw 'Invalid HidHide journal entry.' }
        }
    }
    return $saved
}

function Save-HidHideJournal([string]$Path, $Snapshot, [string]$Cli) {
    $folder = (New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force).FullName
    $temp = Join-Path $folder ([IO.Path]::GetRandomFileName())
    $snapshot | Add-Member -NotePropertyName HidHideExecutable -NotePropertyValue $Cli -Force
    try {
        [IO.File]::WriteAllText($temp, ($Snapshot | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,[Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($temp,$Path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Start-TargetHidHideTransition(
    [string]$Cli = (Join-Path $env:ProgramFiles 'Nefarius Software Solutions\HidHide\x64\HidHideCLI.exe'),
    [string]$RecoveryPath = (Join-Path $env:LOCALAPPDATA 'RampStart\target-hidhide-restore.json'),
    [switch]$Full,
    $Session = $null
) {
    if (-not (Test-Path -LiteralPath $Cli -PathType Leaf)) { throw "HidHide CLI not found: $Cli" }
    $state = [pscustomobject]@{ Cli=$Cli; RecoveryPath=$RecoveryPath; Snapshot=$null; Cloak=$false }
    if (Test-Path -LiteralPath $RecoveryPath) {
        $saved = Read-HidHideJournal $RecoveryPath
        if ($Full -and $null -eq $saved.Inverse) {
            # Older journals changed only the cloak switch. Keep its original
            # value while capturing the lists before the first full-policy write.
            $snapshot = Read-HidHideConfiguration $state -Full
            $snapshot.Cloak = $saved.Cloak
            Save-HidHideJournal $RecoveryPath $snapshot $Cli
        } else { $snapshot = $saved }
    } else {
        $snapshot = Read-HidHideConfiguration $state -Full:$Full
        Save-HidHideJournal $RecoveryPath $snapshot $Cli
    }
    $state.Snapshot = $snapshot
    $state.Cloak = $snapshot.Cloak
    if ($Session) { $Session.State = $state }
    Suspend-TargetHidHide $state
    Write-Host 'HidHide hiding suspended for controller switching.'
    return $state
}

function Get-HidHideStoreApps {
    foreach ($package in @(Get-AppxPackage -Name Microsoft.Limitless -ErrorAction Stop)) {
        if (!$package.InstallLocation) { continue }
        foreach ($name in 'FlightSimulator2024.exe','gamelaunchhelper.exe','Content\FlightSimulator2024.exe','Content\gamelaunchhelper.exe') {
            $path = Join-Path $package.InstallLocation $name
            if (Test-Path -LiteralPath $path -PathType Leaf) { $path }
        }
    }
}

function Enable-HidHideFlight($State, $Policy) {
    if (!$Policy) {
        Set-HidHideConfiguration $State $State.Snapshot
        return
    }
    $apps = @($Policy.Applications)
    if ($Policy.IncludeMsfsStore) { $apps += @(Get-HidHideStoreApps) }
    if (!$apps.Count) { throw 'No configured flight applications were found.' }
    $devices = @($Policy.Devices)
    if ($Policy.Products.Count) {
        $raw = @(Invoke-TargetHidHide $State @('--dev-gaming')) -join [Environment]::NewLine
        if ([string]::IsNullOrWhiteSpace($raw)) { throw 'HidHide did not return a gaming-device inventory.' }
        foreach ($group in ($raw | ConvertFrom-Json)) {
            foreach ($dev in $group.devices) {
                if ($dev.gamingDevice -ne $true -or !$dev.deviceInstancePath) { continue }
                # Bluetooth and USB have different spellings for the same VID/PID.
                $id = $dev.deviceInstancePath -replace 'VID&(?:[A-F0-9]{2})?([A-F0-9]{4})_PID&([A-F0-9]{4})','VID_$1&PID_$2'
                if ($id -match 'VID_[A-F0-9]{4}&PID_[A-F0-9]{4}' -and $Matches[0] -in $Policy.Products) { $devices += $dev.deviceInstancePath }
            }
        }
    }
    Set-HidHideConfiguration $State ([pscustomobject]@{ Cloak=$true; Inverse=$Policy.Inverse
        Applications=@($apps | Sort-Object -Unique); Devices=@($devices | Sort-Object -Unique) })
}

function Complete-TargetHidHideTransition($State) {
    $original = Read-HidHideJournal $State.RecoveryPath
    Set-HidHideConfiguration $State $original
    Remove-Item -LiteralPath $State.RecoveryPath
    Write-Host 'Original HidHide configuration restored and verified.'
}
