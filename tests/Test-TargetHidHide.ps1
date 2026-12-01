$ErrorActionPreference='Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'examples\TargetHidHide.ps1')
$temp=Join-Path $env:TEMP ('target-hidhide-test-'+[guid]::NewGuid())
New-Item -ItemType Directory $temp | Out-Null
$cli=Join-Path $temp 'fake-cli.exe'
Set-Content $cli 'fixture'
$recovery=Join-Path $temp 'restore.json'
$script:cloak=$true
$script:failDisable=$false
$script:failRestore=$false
function Assert($condition,$message) {if(-not $condition){throw $message}}
# Exercise the real persistence/verification logic, replacing only the driver I/O.
function Invoke-TargetHidHide($State,[string[]]$Commands) {
    switch($Commands[0]) {
        '--cloak-state' {if($script:cloak){'--cloak-on'}else{'--cloak-off'}}
        '--cloak-off' {if($script:failDisable){throw 'simulated driver failure'};$script:cloak=$false}
        '--cloak-on' {if($script:failRestore){throw 'simulated restore failure'};$script:cloak=$true}
        default {throw "Unexpected driver command: $Commands"}
    }
}
foreach($initial in $true,$false) {
    $script:cloak=$initial
    $state=Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery
    Assert (-not $script:cloak) 'TARGET transition did not disable hiding'
    Assert ((Get-Content $recovery -Raw | ConvertFrom-Json).Cloak -eq $initial) 'Original setting was not saved'
    # Simulate flight rules being enabled, followed by shutdown.
    $script:cloak=$true
    Suspend-TargetHidHide $state
    Assert (-not $script:cloak) 'Shutdown did not suspend flight hiding'
    Complete-TargetHidHideTransition $state
    Assert ($script:cloak -eq $initial) 'Original on/off setting not restored'
    Assert (-not(Test-Path $recovery)) 'Successful recovery left a stale marker'
}
$script:cloak=$true
$state=Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery
# A new invocation must retain the original ON state after an interrupted run.
$state=Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery
Assert $state.Cloak 'Interrupted run lost its original setting'
$script:failRestore=$true
$failed=$false
try {Complete-TargetHidHideTransition $state} catch {$failed=$true}
Assert ($failed -and (Test-Path $recovery)) 'Failed restore did not retain recovery evidence'
$script:failRestore=$false
Complete-TargetHidHideTransition $state
$script:failDisable=$true
$failed=$false
try {Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery | Out-Null} catch {$failed=$true}
Assert ($failed -and (Test-Path $recovery)) 'Failed suspension did not stop startup with recovery retained'
$script:failDisable=$false
$state=Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery
Complete-TargetHidHideTransition $state
# Exercise the list/vs/cloak-only paths against a simulated CLI, including
# Unicode application paths, a moved controller and an unrelated HID interface.
$script:driver = @{Cloak=$false; Inverse=$false; Applications=@('C:\old app.exe'); Devices=@('HID\OLD')}
$script:failAfterRemoval = $false
function Invoke-TargetHidHide($State, [string[]]$Commands) {
    for ($i=0; $i -lt $Commands.Count; $i++) {
        switch ($Commands[$i]) {
            '--cloak-state' { if ($driver.Cloak) {'--cloak-on'}else{'--cloak-off'} }
            '--inv-state' { if ($driver.Inverse) {'--inv-on'}else{'--inv-off'} }
            '--dev-list' { foreach ($dev in $driver.Devices) { '--dev-hide "'+$dev+'"' } }
            '--app-list' { foreach ($app in $driver.Applications) { '--app-reg "'+$app+'"' } }
            '--dev-gaming' { '[{"devices":[{"gamingDevice":true,"deviceInstancePath":"HID\\VID_1234&PID_5555\\NEWPORT"},{"gamingDevice":false,"deviceInstancePath":"HID\\VID_1234&PID_5555\\KEYBOARD"},{"gamingDevice":true,"deviceInstancePath":"HID\\VID_4321&PID_9999\\OTHER"}]}]' }
            '--cloak-on' { $driver.Cloak=$true }
            '--cloak-off' { $driver.Cloak=$false }
            '--inv-on' { $driver.Inverse=$true }
            '--inv-off' { $driver.Inverse=$false }
            '--app-unreg' { $i++; $driver.Applications=@($driver.Applications | Where-Object { $_ -ne $Commands[$i] }) }
            '--dev-unhide' {
                $i++; $driver.Devices=@($driver.Devices | Where-Object { $_ -ne $Commands[$i] })
                if ($script:failAfterRemoval) { $script:failAfterRemoval = $false; throw 'simulated partial list failure' }
            }
            '--app-reg' { $i++; $driver.Applications+= $Commands[$i] }
            '--dev-hide' { $i++; $driver.Devices+= $Commands[$i] }
            default { throw "Unexpected command $($Commands[$i])" }
        }
    }
}
function Get-HidHideStoreApps { 'C:\package revision\FlightSimulator2024.exe' }
$unicodeApp = 'C:\sim '+[char]0x00e9+'.exe'
$policy = [pscustomobject]@{ Inverse=$true; Applications=@($unicodeApp); Devices=@('HID\UNPLUGGED')
    Products=@('VID_1234&PID_5555'); IncludeMsfsStore=$true }

$state = Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery -Full
Enable-HidHideFlight $state $policy
Assert ($driver.Cloak -and $driver.Inverse) 'Flight mode omitted cloak or inverse mode'
Assert ($driver.Applications.Count -eq 2 -and $unicodeApp -in $driver.Applications -and 'C:\package revision\FlightSimulator2024.exe' -in $driver.Applications) 'Application or Store discovery failed'
Assert ($driver.Devices.Count -eq 2 -and 'HID\UNPLUGGED' -in $driver.Devices -and 'HID\VID_1234&PID_5555\NEWPORT' -in $driver.Devices) 'Gaming product discovery selected the wrong interfaces'
# A cloak-only route following an interrupted full flight restores the original lists.
$other = Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery
Enable-HidHideFlight $other $null
Assert (!$driver.Cloak -and !$driver.Inverse -and $driver.Applications -ceq 'C:\old app.exe' -and $driver.Devices -ceq 'HID\OLD') 'Cloak-only route inherited the prior flight configuration'
Complete-TargetHidHideTransition $other

# Upgrade an interrupted v0.2.0 journal before mutating a single list.
[IO.File]::WriteAllText($recovery,'{"Cloak":true}')
$state = Start-TargetHidHideTransition -Cli $cli -RecoveryPath $recovery -Full
$saved = Read-HidHideJournal $recovery
Assert ($saved.Cloak -and !$saved.Inverse -and $saved.Devices -ceq 'HID\OLD') 'Legacy recovery was not upgraded'
$script:failAfterRemoval = $true
$failed = $false
try { Enable-HidHideFlight $state $policy } catch { $failed = $_.Exception.Message -match 'partial list' }
Assert ($failed -and (Test-Path $recovery)) 'An interrupted list write lost its original state'
Complete-TargetHidHideTransition $state
Assert ($driver.Cloak -and !$driver.Inverse -and $driver.Applications -ceq 'C:\old app.exe' -and $driver.Devices -ceq 'HID\OLD') 'Failed flight did not restore the complete original state'
[IO.File]::WriteAllText($recovery,'{"Cloak":true,"Inverse":false,"Applications":[]}')
$failed=$false
try { Read-HidHideJournal $recovery | Out-Null } catch { $failed=$true }
Assert $failed 'Incomplete full journal accepted'
Write-Output 'PASS: cloak-only and whole-flight visibility, USB and Store discovery, legacy journals, interrupted list writes and recovery (mock driver only).'
