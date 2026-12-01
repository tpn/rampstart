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
Write-Output 'PASS: TARGET/HidHide on/off restoration, flight transitions, interrupted launch recovery, and driver failures (mock driver only).'
