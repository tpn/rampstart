param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$viewer = $assembly.GetType('RampStart.HotasWindow', $true)
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$constructor = $viewer.GetConstructor([type[]]@([string], [string], [string], [bool]))
$scratch = Join-Path $env:TEMP ('rampstart-hotas-' + [guid]::NewGuid().ToString('N'))
$models = Join-Path $scratch 'models'
$bms = Join-Path $scratch 'BMS'
$json = Join-Path $bms 'User\Config\JSON'
$dcs = Join-Path $scratch 'DCS'
$joystick = Join-Path $dcs 'Config\Input\Training\joystick'
New-Item -ItemType Directory -Path $models,$json,$joystick -Force | Out-Null

# A single original triangle exercises the geometry path without vendor assets.
$diagram = Join-Path $models 'Fixture_PID_0402.xaml'
@'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Viewport3D><ModelVisual3D x:Name="Game"><ModelVisual3D x:Name="Btn3"><ModelVisual3D.Content>
    <GeometryModel3D><GeometryModel3D.Geometry><MeshGeometry3D Positions="0,0,0 1,0,0 0,1,0" TriangleIndices="0 1 2"/></GeometryModel3D.Geometry>
    <GeometryModel3D.Material><DiffuseMaterial Brush="#4488AA"/></GeometryModel3D.Material></GeometryModel3D>
  </ModelVisual3D.Content></ModelVisual3D></ModelVisual3D></Viewport3D>
</Grid>
'@ | Set-Content -LiteralPath $diagram
'{"button_bindings":[{"button_index":2,"callback_name":"FixtureCamera","shift_state":"Unshifted"}]}' |
    Set-Content -LiteralPath (Join-Path $json 'DeviceBindings_F-16_00000000_Joystick - HOTAS Warthog.json')
@'
return {["keyDiffs"]={["demo"]={["name"]="Local camera",["added"]={[1]={["key"]="JOY_BTN1"}}}}}
'@ | Set-Content -LiteralPath (Join-Path $joystick 'Joystick - HOTAS Warthog {fixture}.diff.lua')

function Check-Window([bool]$IsDcs, [string]$Folder, [bool]$ExpectModel, [string]$ExpectedBinding) {
    $window = $constructor.Invoke([object[]]@([string]$bms, [string]$dcs, $Folder, $IsDcs))
    try {
        $window.Content.Measure([Windows.Size]::new(1080, 780))
        $window.Content.Arrange([Windows.Rect]::new(0, 0, 1080, 780))
        $window.Content.UpdateLayout()
        $viewer.GetMethod('UpdateCamera', $flags).Invoke($window, $null)
        $detail = $viewer.GetField('detail', $flags).GetValue($window)
        if (!$detail.Text.Contains($ExpectedBinding)) { throw "Missing local binding $ExpectedBinding." }
        $model = $viewer.GetField('model', $flags).GetValue($window)
        if (($null -ne $model) -ne $ExpectModel) { throw 'Unexpected model availability.' }
        if ($ExpectModel) {
            $target = $model.Find('Btn3')
            if ($null -eq $target -or $model.Viewport.Camera -isnot [Windows.Media.Media3D.OrthographicCamera]) {
                throw 'Named geometry or camera is missing.'
            }
            $camera = $model.Viewport.Camera.Position
            $viewer.GetMethod('Rotate', $flags).Invoke($window, [object[]]@([double]45))
            if ($model.Viewport.Camera.Position -eq $camera) { throw 'Camera failed to rotate.' }
        }
    } finally { $window.Close() }
}
Check-Window $false $models $true 'FixtureCamera'
Check-Window $true '' $false 'Local camera'
'<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><Button/></Grid>' |
    Set-Content -LiteralPath $diagram
Check-Window $false $models $false 'FixtureCamera'

# The route's selected script can live outside either simulator tree.
$selected = Join-Path $scratch 'external profile'
[void][IO.Directory]::CreateDirectory($selected)
$tmc = Join-Path $selected 'My controller.tmc'
'{}' | Set-Content -LiteralPath (Join-Path $json 'DeviceBindings_F-16_00000001_Thrustmaster Combined.json')
@'
include "native_coordinator.tmh"
MapAxis(&ViperTQS, VQ1_AXIS, DX_XROT_AXIS, AXIS_REVERSED, MAP_ABSOLUTE);
'@ | Set-Content -LiteralPath $tmc
'if (button == Q_BTN16) { coordinator_shift = pressed; KeyD(F13); }' |
    Set-Content -LiteralPath (Join-Path $selected 'native_coordinator.tmh')
'return {["Local paddle"]={["key"]="F13",["device"]="Keyboard"}}' |
    Set-Content -LiteralPath (Join-Path (Split-Path $joystick) 'modifiers.lua')
$constructorWithProfile = $viewer.GetConstructor([type[]]@([string],[string],[string],[bool],[string]))
foreach ($isDcs in $false,$true) {
    $window = $constructorWithProfile.Invoke([object[]]@([string]$bms,[string]$dcs,'',$isDcs,[string]$tmc))
    try {
        $devices = $viewer.GetField('devices',$flags).GetValue($window)
        $expected = if ($isDcs) { 'Hold for Local paddle' } else { 'TARGET axis direction' }
        if (!(($devices[1] | ForEach-Object Description) -join ' ').Contains($expected)) {
            throw 'Missing annotation from externally located TARGET profile.'
        }
    } finally { $window.Close() }
}
Write-Output 'PASS: HOTAS models, rotation, bindings, fallback and selecting a TARGET profile outside the simulator tree.'
