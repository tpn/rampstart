param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
$repo = Split-Path $PSScriptRoot -Parent
$manifest = Join-Path $repo 'cockpits\reference\cockpit.json'
$tempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
$scratch = [IO.Directory]::CreateDirectory((Join-Path $tempRoot ('rampstart-reference-' + [guid]::NewGuid().ToString('N')))).FullName
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path $AssemblyPath).Path)
$stage = $assembly.GetType('RampStart.ReferenceCockpit',$true).GetMethod('Stage')
function Fixture([string]$name, [string]$body = 'fixture') {
    $file = Join-Path $scratch $name
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    [IO.File]::WriteAllText($file, $body)
    $file
}
function Stage-Routes([string]$output) {
    $overrides = Fixture 'overrides.json' ($paths | ConvertTo-Json)
    $stage.Invoke($null, [string[]]@($manifest, (Join-Path $scratch $output), $overrides))
}
function Route([string]$output, [string]$id) {
    Get-Content -Raw -LiteralPath (Join-Path $scratch "$output\routes\$id.json") | ConvertFrom-Json
}
function Assert([bool]$condition, [string]$message) { if (!$condition) { throw $message } }
try {
    $paths = @{
        LocalAppData        = Join-Path $scratch 'Local'
        SavedGames          = Join-Path $scratch 'Saved Games'
        SteamRoot           = Join-Path $scratch 'Steam'
        FalconRoot          = Join-Path $scratch 'Falcon'
        WarThunderSetup     = Join-Path $scratch 'WT Setup'
        MsfsRoot            = Join-Path $scratch 'Xbox'
        FoxVoxShortcut      = ''
        FoxVoxProfile       = Fixture 'voice\test profile.fvx'
        foxvox              = Fixture 'voice\FoxVox.exe'
        TargetGui           = Fixture 'TARGET\x64\TARGETGUI.exe'
        HidHideCli          = Fixture 'tools\HidHideCLI.exe'
        LogitechExecutable  = Fixture 'tools\LCore.exe'
        ExplorerExecutable  = Fixture 'Windows\explorer.exe'
        CompanionSettings   = Fixture 'roaming\bridge-settings.json' '{"Port":42042}'
        ToolsRoot           = Join-Path $scratch 'tools'
    }
    # Isolate detection from installed pilot tools. Use the Falcon folder to discover the bridge.
    foreach ($tool in 'companion','trackir','control','ezboards','cards','tactical','aerograph','html') {
        $paths[$tool] = Fixture "tools\$tool.exe"
    }
    $falconLauncher = Fixture 'Falcon\Launcher\FalconBMS.Launcher.exe'
    $null = Fixture 'Falcon\Bin\x64\Falcon BMS.exe'
    $null = Fixture 'Falcon\User\Config\Falcon BMS User.cfg'
    $installedTmc = Fixture 'Falcon\Hotas\TARGET\FalconBMS.tmc'
    $null = Fixture 'Falcon\Hotas\TARGET\BMS2Target.exe'
    $null = Fixture 'Saved Games\DCS\Config\Input\fixture'
    $null = Fixture 'WT Setup\fixture'
    $steam = Fixture 'Steam\steam.exe'
    $library = Join-Path $scratch 'Steam Library'
    $null = Fixture 'Steam\steamapps\libraryfolders.vdf' ('"path" "' + $library.Replace('\','\\') + '"')
    $null = Fixture 'Steam Library\steamapps\appmanifest_223750.acf' '"installdir" "DCS World"'
    $null = Fixture 'Steam Library\steamapps\common\DCS World\bin\DCS.exe'
    $null = Fixture 'Steam Library\steamapps\common\DCS World\bin-mt\DCS.exe'
    $null = Fixture 'Steam Library\steamapps\appmanifest_236390.acf' '"installdir" "War Thunder"'
    $null = Fixture 'Steam Library\steamapps\common\War Thunder\win64\aces.exe'
    $null = Fixture 'Local\Packages\Microsoft.Limitless_8wekyb3d8bbwe\fixture'
    $msfs = Fixture 'Xbox\Content\FlightSimulator2024.exe'
    $null = Fixture 'Xbox\Content\gamelaunchhelper.exe'
    $g13 = Fixture 'Local\Logitech\Logitech Gaming Software\profiles\dcs.xml' '<root><profile><target path="DCS.exe" /></profile></root>'

    $notices = @(Stage-Routes 'staged')
    $bms = Route 'staged' 'BMS'
    $dcs = Route 'staged' 'DCS'
    $wt = Route 'staged' 'WarThunder'
    $store = Route 'staged' 'MSFS2024'
    Assert ($bms.Target -eq $falconLauncher -and $bms.TargetProfile.Profile -eq $installedTmc) 'Installed Falcon route was lost.'
    Assert (($bms.Companions | Where-Object Enabled | ForEach-Object BmsRole) -join ',' -eq 'Companion,FoxVox,TrackIR,Bridge') 'BMS startup choices changed.'
    $voice = $bms.Companions | Where-Object BmsRole -eq 'FoxVox'
    Assert ($voice.Arguments -eq ('"' + $paths.FoxVoxProfile + '"') -and $bms.FoxVoxVrMic -and $bms.FoxVoxMicFollowsTool -and $bms.EnableBmsTacview) 'Voice/Tacview choices changed.'
    Assert (($bms.Companions | Where-Object BmsRole -eq 'Companion').ReadyPort -eq 42042) 'Local companion port was lost.'
    Assert ($bms.HidHideFlight.Applications.Count -eq 7 -and $bms.HidHideFlight.Devices.Count -eq 0 -and $bms.HidHideFlight.Products.Count -eq 3 -and $bms.HidHideFlight.Inverse) 'HidHide apps/products changed.'
    foreach ($card in $bms,$dcs,$wt,$store) {
        Assert ($card.LogitechExecutable -eq $paths.LogitechExecutable -and $card.CloseStaleLaunchers -and $card.CloseTargetEditor -and (Test-Path $card.RestoreScript)) 'Hardware settings changed.'
    }
    Assert ($dcs.Target -eq $steam -and $dcs.Arguments -eq '-applaunch 223750' -and $dcs.LogitechProfile -eq $g13) 'DCS Steam or installed G13 association was lost.'
    Assert ($dcs.TargetProfile.Profile -eq (Join-Path $repo 'profiles\target\DCS\TMHotasLEDSync.tmc') -and $dcs.TargetProfile.ReadyPort -eq 29914) 'Missing installed TARGET did not select portable DCS receiver.'
    Assert ($wt.Target -eq $steam -and $wt.Arguments -eq '-applaunch 236390' -and $wt.TargetProfile.ReadyPort -eq 29915 -and $wt.Companions.Count -eq 2) 'War Thunder route did not include tracking and its receiver.'
    Assert ($store.Target -eq $paths.ExplorerExecutable -and $store.Arguments -like 'shell:AppsFolder\*!App' -and !$store.TargetProfile) 'Store route is incorrect.'
    Assert (($notices -join ' ') -match 'distributed TARGET profile') 'Missing profile fallback was not reported.'
    Assert (!(Test-Path (Join-Path $paths.LocalAppData 'RampStart'))) 'Staging changed pilot state.'
    foreach ($id in 'BMS','DCS','WarThunder','MSFS2024') {
        $check = & (Join-Path $repo 'runtime\Start-FlightSession.ps1') -Simulator $id -Action Check -SettingsPath (Join-Path $scratch "staged\routes\$id.json") | ConvertFrom-Json
        Assert ($check.Status -eq 'Ready' -and !$check.Mutated) "$id failed the coordinator file check."
    }

    # A user-selected voice profile already saved by RampStart can be reused without the former launcher.
    $paths.RampStartData = Join-Path $scratch 'staged'
    $null = $paths.Remove('FoxVoxProfile')
    $paths.DcsRoot = Join-Path $scratch 'standalone'
    $standalone = Fixture 'standalone\bin\DCS.exe'
    $paths.MsfsExecutable = $msfs
    $null = Stage-Routes 'again'
    Assert ((Route 'again' 'DCS').Target -eq $standalone -and !(Route 'again' 'DCS').Arguments) 'Standalone DCS override chose Steam.'
    Assert ((Route 'again' 'MSFS2024').Target -eq $msfs) 'MSFS executable override was ignored.'
    $again = (Route 'again' 'BMS').Companions | Where-Object BmsRole -eq 'FoxVox'
    Assert ($again.Enabled -and $again.Arguments -eq $voice.Arguments) 'The selected local FoxVox profile was lost.'

    # An empty rig stages inspectable cards and names the dependencies for each missing startup choice.
    $uninstalled = Join-Path $scratch 'not installed'
    foreach ($key in @($paths.Keys)) { $paths[$key] = $uninstalled }
    $paths.DcsSavedGames = $uninstalled
    $paths.WarThunderRoot = $uninstalled
    $paths.bms2target = $uninstalled
    $issues = @(Stage-Routes 'incomplete')
    foreach ($id in 'BMS','DCS','WarThunder','MSFS2024') {
        $card = Route 'incomplete' $id
        Assert (!$card.Target -and !$card.HidHideFlight) "Empty rig unexpectedly configured $id."
    }
    $disabled = (Route 'incomplete' 'BMS').Companions | Where-Object BmsRole -eq 'FoxVox'
    Assert (!$disabled.Enabled -and ($issues -join ' ') -match 'FoxVoxProfile') 'Missing installed .fvx was not reported.'
    'PASS: restored four reference routes from synthetic installs, kept selected voice configuration, and reported missing hardware/software without writing pilot state.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq $tempRoot -and [IO.Path]::GetFileName($resolved) -match '^rampstart-reference-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
