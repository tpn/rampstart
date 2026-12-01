# Keep HidHide out of TARGET's device creation/removal transitions. The normal
# flight helper can still enable its restricted device list while flying.
function Invoke-TargetHidHide($State, [string[]]$Commands) {
    $output = @(& $State.Cli @Commands 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "HidHide transition failed: $output" }
    return $output
}

function Suspend-TargetHidHide($State) {
    Invoke-TargetHidHide $State @('--cloak-off') | Out-Null
    $actual = @(Invoke-TargetHidHide $State @('--cloak-state'))
    if ($actual -notcontains '--cloak-off') { throw 'HidHide is still active; TARGET startup was stopped.' }
}

function Start-TargetHidHideTransition(
    [string]$Cli = 'C:\Program Files\Nefarius Software Solutions\HidHide\x64\HidHideCLI.exe',
    [string]$RecoveryPath = (Join-Path $env:LOCALAPPDATA 'RampStart\target-hidhide-restore.json')
) {
    if (-not (Test-Path -LiteralPath $Cli -PathType Leaf)) { throw "HidHide CLI not found: $Cli" }
    $state = [pscustomobject]@{ Cli=$Cli; RecoveryPath=$RecoveryPath; Cloak=$false }
    if (Test-Path -LiteralPath $RecoveryPath) {
        $saved = Get-Content -LiteralPath $RecoveryPath -Raw | ConvertFrom-Json
        if ($saved.Cloak -isnot [bool]) { throw "Invalid TARGET/HidHide recovery file: $RecoveryPath" }
        $state.Cloak = $saved.Cloak
    } else {
        $actual = @(Invoke-TargetHidHide $state @('--cloak-state'))
        if ($actual -notcontains '--cloak-on' -and $actual -notcontains '--cloak-off') { throw 'Cannot read HidHide state.' }
        $state.Cloak = $actual -contains '--cloak-on'
        New-Item -ItemType Directory -Path (Split-Path $RecoveryPath -Parent) -Force | Out-Null
        # Persist before disabling so a failed or interrupted launch is recoverable.
        @{Cloak=$state.Cloak} | ConvertTo-Json | Set-Content -LiteralPath $RecoveryPath -Encoding UTF8
    }
    Suspend-TargetHidHide $state
    Write-Host 'HidHide hiding suspended for TARGET initialization.'
    return $state
}

function Complete-TargetHidHideTransition($State) {
    $expected = if ($State.Cloak) { '--cloak-on' } else { '--cloak-off' }
    Invoke-TargetHidHide $State @($expected) | Out-Null
    $actual = @(Invoke-TargetHidHide $State @('--cloak-state'))
    if ($actual -notcontains $expected) { throw 'Original HidHide setting was not restored; recovery file retained.' }
    Remove-Item -LiteralPath $State.RecoveryPath
    Write-Host 'Original HidHide hiding setting restored after TARGET shutdown.'
}
