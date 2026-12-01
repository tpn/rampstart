$ErrorActionPreference='Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'examples\BmsTacview.ps1')
function Assert($condition,[string]$message){if(-not $condition){throw $message}}
$temp=Join-Path $env:TEMP ('bms-tacview-test-'+[guid]::NewGuid())
$configDir=Join-Path $temp 'User\Config'
New-Item -ItemType Directory -Path $configDir -Force | Out-Null
$path=Join-Path $configDir 'Falcon BMS User.cfg'
$marker='// LAUNCHER OVERRIDES BEGIN HERE - DO NOT EDIT OR ADD BELOW THIS LINE'
$original='// Caf'+[char]0xE9+"`r`nset g_bTacviewRealTime 0 // keep comment`r`nset g_nTacviewPort 42674`r`nset g_bEnableVRR 1`r`nset g_bTacviewRealTime 0`r`n"+$marker+"`r`nset g_bExportRTTTextures 0 // LAUNCHER OVERRIDE`r`n"
[IO.File]::WriteAllText($path,$original,[Text.UTF8Encoding]::new($true))
$before=[IO.File]::ReadAllBytes($path)
Set-BmsTacviewOutput $temp $true
$expected=$original.Replace('set g_bTacviewRealTime 0','set g_bTacviewRealTime 1')
Assert ([IO.File]::ReadAllText($path) -ceq $expected) 'Enable changed unrelated configuration or missed a duplicate'
$after=[IO.File]::ReadAllBytes($path)
Assert ($after[0] -eq 239 -and $after[1] -eq 187 -and $after[2] -eq 191) 'UTF-8 BOM was not preserved'
$backup=@(Get-ChildItem (Join-Path $configDir 'BackUp\RampStart') -Filter '*.cfg')
Assert ($backup.Count -eq 1) 'Expected one backup'
Assert ([Convert]::ToBase64String([IO.File]::ReadAllBytes($backup[0].FullName)) -ceq [Convert]::ToBase64String($before)) 'Backup differs from original bytes'
Set-BmsTacviewOutput $temp $true
Assert (@(Get-ChildItem (Join-Path $configDir 'BackUp\RampStart') -Filter '*.cfg').Count -eq 1) 'Unchanged setting created another backup'
Set-BmsTacviewOutput $temp $false
Assert ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) -ceq [Convert]::ToBase64String($before)) 'Disable did not preserve original file bytes'
$missing="// Settings`nset g_nTacviewPort 42674`n"+$marker+"`nset g_bExportRTTTextures 0"
[IO.File]::WriteAllText($path,$missing,[Text.UTF8Encoding]::new($false))
Set-BmsTacviewOutput $temp $true
Assert ([IO.File]::ReadAllText($path) -ceq $missing.Replace($marker,"set g_bTacviewRealTime 1`n"+$marker)) 'Missing setting was not inserted above owned section'
[IO.File]::WriteAllText($path,'set g_bEnableVRR 1',[Text.UTF8Encoding]::new($false))
Set-BmsTacviewOutput $temp $false
Assert ([IO.File]::ReadAllText($path) -ceq "set g_bEnableVRR 1`nset g_bTacviewRealTime 0`n") 'Missing marker or final newline was mishandled'
foreach($conflict in @($marker+"`nset g_bTacviewRealTime 0",'set g_bTacviewRealTime invalid')) {
 [IO.File]::WriteAllText($path,$conflict,[Text.UTF8Encoding]::new($false))
 $caught=$false
 try {Set-BmsTacviewOutput $temp $true} catch {$caught=$true}
 Assert $caught 'Conflicting configuration was accepted'
 Assert ([IO.File]::ReadAllText($path) -ceq $conflict) 'Rejected configuration was modified'
}
Write-Output 'PASS: enable/disable, duplicate settings, comments and unrelated options, UTF-8 BOM, exact backup, idempotence, missing setting/marker, conflicting configuration rejection.'
Write-Output "Test evidence retained: $temp"
