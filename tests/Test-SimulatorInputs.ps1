$ErrorActionPreference = 'Stop'
$reference = Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\simulator-input'
$builder = Join-Path $reference 'New-LocalSimulatorInput.ps1'
$id = [guid]::NewGuid().ToString('N')
$temp = Join-Path ([IO.Path]::GetTempPath()) "RampStart inputs $id"
$source = Join-Path $temp 'Exports'
$dcs = Join-Path $source 'Saved Games\DCS'
$bms = Join-Path $source 'Falcon\User\Config\JSON'
$dcsStage = Join-Path $temp 'DCS stage'
$bmsStage = Join-Path $temp 'BMS stage'
$rejected = Join-Path $temp 'rejected stage'
$utf8 = [Text.UTF8Encoding]::new($false)
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Reject([scriptblock]$Command, [string]$Pattern) {
    try { & $Command | Out-Null } catch { if ($_.Exception.Message -notmatch $Pattern) { throw }; return }
    throw "Expected rejection matching '$Pattern'."
}
function Write-File([string]$Path, [string]$Value) {
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)) | Out-Null
    [IO.File]::WriteAllText($Path,$Value,$utf8)
}
function Tree-Digest([string]$Root) {
    return (@(Get-ChildItem -LiteralPath $Root -File -Recurse | Sort-Object FullName |
        ForEach-Object { $_.FullName.Substring($Root.Length) + '=' + (Get-FileHash -LiteralPath $_.FullName).Hash }) -join '|')
}
function Read-Json([string]$Path) { return [IO.File]::ReadAllText($Path) | ConvertFrom-Json }
$products = 'Joystick - HOTAS Warthog','Viper TQS','Saitek Pro Flight Rudder Pedals','F16 MFD 1','F16 MFD 2'
$identities = @{}
foreach ($product in $products) { $identities[$product] = [guid]::NewGuid().ToString('B') }
[IO.Directory]::CreateDirectory($bms) | Out-Null
try {
    $guidPattern = '(?i)[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}'
    $files = @(Get-ChildItem -LiteralPath $reference -File -Recurse | Where-Object Extension -in '.json','.lua','.blk')
    Assert ($files.Count -eq 32) 'Reference inventory must have 28 DCS files, two aircraft binding maps and two War Thunder presets.'
    foreach ($file in $files) {
        $text = [IO.File]::ReadAllText($file.FullName)
        Assert ($file.Name -notmatch $guidPattern -and $text -notmatch $guidPattern) "Instance GUID leaked into $($file.Name)."
        Assert ($text -notmatch '(?i)[a-z]:[\\/]|last_seen_instance_guid|source_catalog_path') "Local metadata in $($file.Name)."
    }
    foreach ($mode in 'Full-real','Realistic-autotrim') {
        $preset = [IO.File]::ReadAllText((Join-Path $reference "war-thunder\$mode.blk"))
        Assert ([regex]::Matches($preset,'devId:t="[0-9A-F]{4}:[0-9A-F]{4}"').Count -eq 5) 'War Thunder product mappings missing.'
        $expected = if ($mode -eq 'Full-real') { 'no' } else { 'yes' }
        Assert ($preset.Contains("USEROPT_AUTOTRIM:b=$expected")) "Wrong auto-trim mode in $mode."
    }
    foreach ($plane in 'F-16C_50','F-14','F-14BU','FA-18C_hornet') {
        foreach ($product in $products) {
            Write-File (Join-Path $dcs "Config\Input\$plane\joystick\$product $($identities[$product]).diff.lua") '-- original binding'
        }
        Write-File (Join-Path $dcs "Config\Input\$plane\keyboard\Keyboard.diff.lua") '-- original keyboard'
    }
    foreach ($plane in 'F-16','F-15ABCD') {
        $map = Read-Json (Join-Path $reference "bms\$plane.json")
        Assert ($map.devices.Count -eq 6 -and $map.keyboard.Count -gt 0) 'BMS reference is incomplete.'
        foreach ($device in $map.devices) {
            $axes = @($device.axes | ForEach-Object {
                @{ logical_axis_name = $_.logical_axis_name; physical_axis_index = 0; curve = 3; invert = $true; idle_detent = 1234 }
            })
            $baseline = @{
                schema_version = 2; binding_type = 'hotas'; aircraft_profile = $plane
                product_name = $device.product_name; pidvid = $device.pidvid; instance_name = 'Pilot local'
                durable_device_key = ('pilot-' + $device.pidvid); last_seen_instance_guid = [guid]::NewGuid().ToString('B')
                axis_count = 8; button_count = 120; pov_count = 1; capabilities_read_successfully = $true
                axis_bindings = $axes; button_bindings = @(); pov_bindings = @(); extension_field = 'keep'
            }
            $name = 'DeviceBindings_{0}_pilot_{1}.json' -f $plane,$device.pidvid
            Write-File (Join-Path $bms $name) ($baseline | ConvertTo-Json -Depth 8)
        }
        $keyboard = @{
            schema_version = 2; binding_type = 'keyboard'; aircraft_profile = $plane; source_catalog_path = (Join-Path $temp 'pilot.key')
            rows = @(@{ callback_name = 'LocalExtra'; key_scancode = 123 }) + @($map.keyboard | ForEach-Object {
                @{ callback_name = $_.callback_name; key_scancode = 999; key_modifier_flags = 0; chord_scancode = 0; chord_modifier_flags = 0; is_modified = $false }
            })
        }
        Write-File (Join-Path $bms "KeyboardBindings_$plane.json") ($keyboard | ConvertTo-Json -Depth 8)
    }
    $before = Tree-Digest $source
    & $builder -Simulator DCS -SourceDirectory $dcs -Destination $dcsStage
    & $builder -Simulator BMS -SourceDirectory $bms -Destination $bmsStage
    Assert ((Tree-Digest $source) -ceq $before) 'A source export changed.'
    Assert (@(Get-ChildItem -LiteralPath $dcsStage -File -Recurse).Count -eq 28) 'Incomplete DCS staging tree.'
    $modifier = [IO.File]::ReadAllText((Join-Path $dcsStage 'Config\Input\F-16C_50\modifiers.lua'))
    Assert ($modifier.Contains('Viper TQS ' + $identities['Viper TQS']) -and -not $modifier.Contains('@@DEVICE:')) 'Unmapped DCS modifier.'
    foreach ($plane in 'F-16C_50','F-14','F-14BU','FA-18C_hornet') {
        foreach ($product in $products) {
            $dest = Join-Path $dcsStage "Config\Input\$plane\joystick\$product $($identities[$product]).diff.lua"
            Assert ([IO.File]::ReadAllText($dest) -eq [IO.File]::ReadAllText((Join-Path $reference "dcs\$plane\joystick\$product.diff.lua"))) 'Joystick binding or filename differs.'
        }
    }
    $staged = Join-Path $bmsStage 'User\Config\JSON'
    Assert (@(Get-ChildItem -LiteralPath $staged -File).Count -eq 14) 'Incomplete BMS staging tree.'
    foreach ($file in Get-ChildItem -LiteralPath $staged -Filter 'DeviceBindings*.json') {
        $pilot = Read-Json (Join-Path $bms $file.Name)
        $result = Read-Json $file.FullName
        Assert ($result.last_seen_instance_guid -ceq $pilot.last_seen_instance_guid -and $result.durable_device_key -ceq $pilot.durable_device_key -and $result.extension_field -eq 'keep' -and $result.capabilities_read_successfully -and $result.button_count -eq 120) 'BMS local device identity or capabilities changed.'
        Assert ($result.axis_bindings[0].curve -eq 3 -and $result.axis_bindings[0].idle_detent -eq 1234) 'Pilot calibration was lost.'
        $map = Read-Json (Join-Path $reference "bms\$($result.aircraft_profile).json")
        $ref = $map.devices | Where-Object pidvid -eq $result.pidvid
        Assert ($result.button_bindings.Count -eq $ref.buttons.Count -and $result.pov_bindings.Count -eq $ref.povs.Count) 'Button or POV assignments missing.'
        foreach ($axis in $ref.axes) {
            $row = $result.axis_bindings | Where-Object logical_axis_name -eq $axis.logical_axis_name
            Assert ($row.physical_axis_index -eq $axis.physical_axis_index) 'Axis assignment changed.'
        }
    }
    foreach ($plane in 'F-16','F-15ABCD') {
        $keyboard = Read-Json (Join-Path $staged "KeyboardBindings_$plane.json")
        Assert ($keyboard.source_catalog_path -eq (Join-Path $temp 'pilot.key') -and $keyboard.rows[0].key_scancode -eq 123) 'Local keyboard catalog or extra row changed.'
        Assert ($keyboard.rows[1].is_modified -and $keyboard.rows[1].key_scancode -ne 999) 'Keyboard hotkeys were not applied.'
    }
    $unchanged = Tree-Digest $dcsStage
    Reject { & $builder -Simulator DCS -SourceDirectory $dcs -Destination $dcsStage } 'already exists'
    Assert ((Tree-Digest $dcsStage) -ceq $unchanged) 'Existing staging tree was overwritten.'
    Reject { & $builder -Simulator BMS -SourceDirectory $bms -Destination (Join-Path $bms 'live') } 'outside'
    $localJoy = Join-Path $dcs 'Config\Input\F-16C_50\joystick'
    $duplicate = Join-Path $localJoy ('Viper TQS ' + [guid]::NewGuid().ToString('B') + '.diff.lua')
    Write-File $duplicate 'duplicate'
    Reject { & $builder -Simulator DCS -SourceDirectory $dcs -Destination $rejected } 'Ambiguous'
    Assert (-not (Test-Path -LiteralPath $rejected)) 'Failed DCS staging left an incomplete tree.'
    Remove-Item -LiteralPath $duplicate,(Join-Path $localJoy "Viper TQS $($identities['Viper TQS']).diff.lua")
    $partial = Join-Path $temp 'partial DCS'
    & $builder -Simulator DCS -Aircraft F-16C_50 -SourceDirectory $dcs -Destination $partial
    $text = [IO.File]::ReadAllText((Join-Path $partial 'Config\Input\F-16C_50\modifiers.lua'))
    Assert (-not $text.Contains('TQS Encoder Press') -and $text.Contains('TQS Paddle Shift')) 'Missing controller left a dangling modifier.'
    $one = Get-ChildItem -LiteralPath $bms -Filter 'DeviceBindings_F-16_*.json' | Select-Object -First 1
    Copy-Item -LiteralPath $one.FullName -Destination (Join-Path $bms 'DeviceBindings_F-16_duplicate.json')
    Reject { & $builder -Simulator BMS -SourceDirectory $bms -Destination $rejected } 'Ambiguous'
    Assert (-not (Test-Path -LiteralPath $rejected)) 'Failed BMS staging left an incomplete tree.'
    Write-Output 'PASS: reference inventory, neutral identities, DCS remapping, BMS identity/calibration, both keyboard catalogs, partial rigs, ambiguous exports and write isolation.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    if ($resolved -eq [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) "RampStart inputs $id"))) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
