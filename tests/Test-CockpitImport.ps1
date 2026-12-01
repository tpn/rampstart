param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path $AssemblyPath).Path)
$type = $assembly.GetType('RampStart.CockpitImport',$true)
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('rampstart-import-' + [guid]::NewGuid().ToString('N')))).FullName
function Fixture([string]$name,[string]$body='') {
    $file=Join-Path $scratch $name
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    [IO.File]::WriteAllText($file,$body)
    return $file
}
try {
    $target = Fixture 'apps\TARGETGUI.exe'
    $cli = Fixture 'apps\HidHideCLI.exe'
    $lgs = Fixture 'apps\LCore.exe'
    $fox = Fixture 'voice\FoxVox.exe'
    $null = Fixture 'voice\Radio config.fvx'
    $shortcut = Join-Path $scratch 'local radio.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($shortcut)
    $link.TargetPath = $fox
    $link.WorkingDirectory = Split-Path $fox -Parent
    $link.Arguments = '"Radio config.fvx"'
    $link.Save()
    $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($link)
    $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
    $null = Fixture 'BMS\Launcher\FalconBMS.Launcher.exe'
    $null = Fixture 'BMS\Bin\x64\Falcon BMS.exe'
    $null = Fixture 'BMS\Hotas\TARGET\FalconBMS.tmc'
    $null = Fixture 'BMS\Hotas\TARGET\BMS2Target.exe'
    $ruleText = @'
$devices.Add('HID\VID_1234&PID_5678\sample')
Write-HidHide ([pscustomobject]@{Cloak=$true;Inverse=$true;Apps=$apps;Devices=@($devices)})
'@
    $null = Fixture 'BMS\Hotas\ViperSetup\Falcon-Session.ps1' $ruleText
    $null = Fixture 'sim user\Scripts\TQS-LEDs\TMHotasLEDSync.tmc'
    $null = Fixture 'WT\target\WarThunder.tmc'
    $null = Fixture 'steam\steam.exe'
    $null = Fixture 'steam\steamapps\appmanifest_223750.acf' '"installdir" "DCS World"'
    $null = Fixture 'steam\steamapps\common\DCS World\bin\DCS.exe'
    $null = Fixture 'steam\steamapps\appmanifest_236390.acf' '"installdir" "War Thunder"'
    $null = Fixture 'steam\steamapps\common\War Thunder\win64\aces.exe'
    $null = Fixture 'home\Packages\Microsoft.Limitless_8wekyb3d8bbwe\fixture'
    $g13 = Fixture 'home\Logitech\Logitech Gaming Software\profiles\example.xml' '<root><profile><target path="DCS.exe"/></profile></root>'
    $tool = Fixture 'apps\companion.exe'
    $fallbacks = @{companion=$tool; trackir=$tool; control=$tool; ezboards=$tool; cards=$tool; tactical=$tool; aerograph=$tool; html=$tool}
    $null = Fixture 'bms-tools.json' ($fallbacks | ConvertTo-Json)
    $settings = Fixture 'settings.json' (@{
        FalconRoot=(Join-Path $scratch 'BMS');DcsSavedGames=(Join-Path $scratch 'sim user');WarThunderSetup=(Join-Path $scratch 'WT')
        TargetExecutable=$target;LogitechExecutable=$lgs;BmsFoxVoxShortcut=$shortcut;BmsCompanionPort=42123
        StartBmsKneeboards=$false;StartBmsControl=$false;EnableBmsTacview=$true
    } | ConvertTo-Json)
    $dest=Join-Path $scratch 'import'
    $read=$type.GetMethod('Read',[Reflection.BindingFlags]'Static,NonPublic')
    $companionSettings=Fixture 'roaming\BMS Companion\bridge-settings.json' '{"Port":42125}'
    $import=$read.Invoke($null,[string[]]@($settings,(Join-Path $scratch 'steam'),(Join-Path $scratch 'home'),$cli,$companionSettings))
    if(Test-Path $dest){throw 'Preview wrote a route.'}
    $save=$type.GetMethod('Save',[Reflection.BindingFlags]'Instance,NonPublic')
    $null=$save.Invoke($import,[string[]]@($dest))
    $directory=Join-Path $dest 'routes'
    if(@(Get-ChildItem $directory -Filter '*.json').Count -ne 4){throw 'Incomplete route import.'}
    $route=Get-Content (Join-Path $directory 'BMS.json') -Raw | ConvertFrom-Json
    $radio=$route.Companions | Where-Object BmsRole -eq 'FoxVox'
    if(!$radio.Enabled -or $radio.Path -ne $fox -or $radio.FoxVoxShortcut -ne $shortcut -or !$route.FoxVoxVrMic -or !$route.EnableBmsTacview){throw 'FoxVox or BMS settings missing.'}
    if (!$route.HidHideFlight.Inverse -or $route.HidHideFlight.Products -notcontains 'VID_1234&PID_5678' -or $route.HidHideFlight.Applications.Count -ne 4){throw 'Flight rules changed during migration.'}
    if (($route.Companions | Where-Object BmsRole -eq 'EZBoards').Enabled -or ($route.Companions | Where-Object BmsRole -eq 'Companion').ReadyPort -ne 42125){throw 'Tool settings changed.'}
    $path=Join-Path $directory 'DCS.json'
    $dcs=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if($dcs.LogitechProfile -ne $g13 -or $dcs.Arguments -ne '-applaunch 223750'){throw 'Game launch or LGS association differs.'}
    [IO.File]::WriteAllText($path,'{"Target":"pilot-customization"}')
    $null=$save.Invoke($import,[string[]]@($dest))
    if([IO.File]::ReadAllText($path) -cne '{"Target":"pilot-customization"}'){throw 'Reimport overwrote pilot settings.'}
    'PASS: four native routes, local FoxVox radio profile, startup choices, visibility rules, G13 association and non-overwriting import.'
} finally {
    $resolved=(Resolve-Path -LiteralPath $scratch).ProviderPath
    if([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -match '^rampstart-import-[0-9a-f]{32}$'){Remove-Item -LiteralPath $resolved -Recurse -Force}
}
