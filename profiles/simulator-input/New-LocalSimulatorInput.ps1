# Stage simulator bindings using identities from the pilot's existing exports.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('BMS','DCS')][string]$Simulator,
    [Parameter(Mandatory)][string]$SourceDirectory,
    [Parameter(Mandatory)][string]$Destination,
    [string[]]$Aircraft
)
$ErrorActionPreference = 'Stop'
$source = (Get-Item -LiteralPath $SourceDirectory).FullName
if (-not [IO.Directory]::Exists($source)) { throw 'SourceDirectory must be a directory.' }
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
$output = [IO.Path]::GetFullPath($output).TrimEnd('\','/')
if (Test-Path -LiteralPath $output) { throw 'Destination already exists. Choose a new staging directory.' }
$parent = [IO.Path]::GetDirectoryName($output)
if (-not [IO.Directory]::Exists($parent)) { throw 'The parent directory of Destination must already exist.' }
$protected = @($source, $PSScriptRoot)
if ($Simulator -eq 'BMS' -and $source -match '(?i)[\\/]User[\\/]Config[\\/]JSON[\\/]?$') {
    $protected += [IO.Directory]::GetParent($source).Parent.Parent.FullName
}
foreach ($root in $protected) {
    $prefix = $root.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
    if ($output.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose a staging directory outside the simulator, source export, and reference profiles.'
    }
}
$content = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
$utf8 = [Text.UTF8Encoding]::new($false)
function Read-Json([string]$Path) { return [IO.File]::ReadAllText($Path) | ConvertFrom-Json }
function Add-Json([string]$Relative, $Data) {
    $content.Add($Relative, (ConvertTo-Json -InputObject $Data -Depth 50) + [Environment]::NewLine)
}
function Resolve-DcsModifiers([string]$Path, $LocalNames) {
    $text = [IO.File]::ReadAllText($Path)
    # The template has one flat Lua table per named modifier. Never execute a Lua export.
    $blocks = '(?ms)^[ \t]*\["[^"\r\n]+"\]\s*=\s*\{[^{}]*?@@DEVICE:(?<product>[^@\r\n]+)@@[^{}]*?\},[ \t]*\r?\n'
    $text = [regex]::Replace($text,$blocks,[Text.RegularExpressions.MatchEvaluator]{
        param($match)
        $product = $match.Groups['product'].Value
        if (-not $LocalNames.ContainsKey($product)) { return '' }
        return $match.Value.Replace('@@DEVICE:' + $product + '@@',$LocalNames[$product])
    })
    if ($text.Contains('@@DEVICE:')) { throw "Unresolved device modifier in $Path." }
    return $text
}
function Add-DcsAircraft([string]$Plane) {
    $relative = "Config\Input\$Plane"
    $local = Join-Path $source $relative
    if (-not [IO.Directory]::Exists($local)) { return }
    $reference = Join-Path $PSScriptRoot "dcs\$Plane"
    $localNames = @{}
    $joysticks = Join-Path $local 'joystick'
    $files = if ([IO.Directory]::Exists($joysticks)) { Get-ChildItem -LiteralPath $joysticks -File -Filter '*.diff.lua' }
    foreach ($template in Get-ChildItem -LiteralPath (Join-Path $reference 'joystick') -File -Filter '*.diff.lua') {
        $product = $template.Name.Substring(0,$template.Name.Length - '.diff.lua'.Length)
        $pattern = '^' + [regex]::Escape($product) + ' \{[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\}\.diff\.lua$'
        $found = @($files | Where-Object { $_ -and $_.Name -match $pattern })
        if ($found.Count -gt 1) { throw "Ambiguous '$product' exports for $Plane. Supply a copy containing just the active device." }
        if ($found.Count -eq 0) { continue }
        $filename = $found[0].Name
        $localNames[$product] = $filename.Substring(0,$filename.Length - '.diff.lua'.Length)
        $content.Add("$relative\joystick\$filename",[IO.File]::ReadAllText($template.FullName))
    }
    $keyboard = 'keyboard\Keyboard.diff.lua'
    $hasKeyboard = [IO.File]::Exists((Join-Path $local $keyboard))
    if ($hasKeyboard) { $content.Add("$relative\$keyboard",[IO.File]::ReadAllText((Join-Path $reference $keyboard))) }
    if ($localNames.Count -or $hasKeyboard) {
        $content.Add("$relative\modifiers.lua",(Resolve-DcsModifiers (Join-Path $reference 'modifiers.lua') $localNames))
    }
}
function Add-BmsAircraft([string]$Plane) {
    $reference = Read-Json (Join-Path $PSScriptRoot "bms\$Plane.json")
    $relative = 'User\Config\JSON'
    $localDevices = @{}
    foreach ($file in Get-ChildItem -LiteralPath $source -File -Filter ('DeviceBindings_{0}_*.json' -f $Plane)) {
        $device = Read-Json $file.FullName
        $key = "$($device.pidvid)|$($device.product_name)"
        if (-not $localDevices.ContainsKey($key)) { $localDevices[$key] = @() }
        $localDevices[$key] += [pscustomobject]@{ File = $file; Data = $device }
    }
    foreach ($bindings in $reference.devices) {
        $key = "$($bindings.pidvid)|$($bindings.product_name)"
        if (-not $localDevices.ContainsKey($key)) { continue }
        $matchesForProduct = $localDevices[$key]
        if ($matchesForProduct.Count -ne 1) { throw "Ambiguous BMS exports for $Plane / $key. Supply only the active device in your source copy." }
        $entry = $matchesForProduct[0]
        $device = $entry.Data
        if ($device.schema_version -ne 2 -or $device.aircraft_profile -ne $Plane -or $device.binding_type -ne 'hotas') {
            throw "Incompatible BMS device export: $($entry.File.Name)"
        }
        foreach ($axis in $bindings.axes) {
            $existing = @($device.axis_bindings | Where-Object logical_axis_name -eq $axis.logical_axis_name)
            if ($existing.Count -ne 1) { throw "Expected one $($axis.logical_axis_name) axis in $($entry.File.Name)." }
            if ($null -eq $existing[0].physical_axis_index -and $null -ne $axis.physical_axis_index) { $existing[0].invert = $axis.invert }
            $existing[0].physical_axis_index = $axis.physical_axis_index
        }
        foreach ($button in $bindings.buttons) {
            if ($button.button_index -ge $device.button_count) { throw "$key reports too few buttons for the $Plane profile." }
        }
        foreach ($pov in $bindings.povs) {
            if ($pov.pov_index -ge $device.pov_count) { throw "$key reports too few POV hats for the $Plane profile." }
        }
        $device.button_bindings = @($bindings.buttons)
        $device.pov_bindings = @($bindings.povs)
        Add-Json "$relative\$($entry.File.Name)" $device
    }
    $name = "KeyboardBindings_$Plane.json"
    $path = Join-Path $source $name
    if (-not [IO.File]::Exists($path)) { return }
    $keyboard = Read-Json $path
    if ($keyboard.schema_version -ne 2 -or $keyboard.aircraft_profile -ne $Plane -or $keyboard.binding_type -ne 'keyboard') {
        throw "Incompatible BMS keyboard export: $name"
    }
    foreach ($assignment in $reference.keyboard) {
        $rows = @($keyboard.rows | Where-Object callback_name -eq $assignment.callback_name)
        if ($rows.Count -ne 1) { throw "Expected one keyboard callback '$($assignment.callback_name)' in $name." }
        foreach ($field in 'key_scancode','key_modifier_flags','chord_scancode','chord_modifier_flags') { $rows[0].$field = $assignment.$field }
        $rows[0].is_modified = $true
    }
    Add-Json "$relative\$name" $keyboard
}
$available = if ($Simulator -eq 'DCS') { 'F-16C_50','FA-18C_hornet','F-14','F-14BU' } else { 'F-16','F-15ABCD' }
if ($Simulator -eq 'DCS' -and -not [IO.Directory]::Exists((Join-Path $source 'Config\Input'))) {
    throw 'Provide the DCS Saved Games directory containing Config\Input.'
}
$requested = if ($Aircraft) { $Aircraft | Select-Object -Unique } else { $available }
foreach ($plane in $requested) {
    if ($plane -notin $available) { throw "Unsupported aircraft '$plane'. Available: $($available -join ', ')." }
    $before = $content.Count
    if ($Simulator -eq 'DCS') { Add-DcsAircraft $plane } else { Add-BmsAircraft $plane }
    if ($Aircraft -and $content.Count -eq $before) { throw "No matching pilot exports for $plane." }
}
if (-not $content.Count) { throw 'No matching pilot exports. Save bindings in the simulator, then select their source directory.' }
# Publish the complete tree with one rename. A concurrent run cannot replace an existing result.
$scratchName = '.rampstart-stage-' + [guid]::NewGuid().ToString('N')
$scratch = Join-Path $parent $scratchName
[IO.Directory]::CreateDirectory($scratch) | Out-Null
try {
    foreach ($item in $content.GetEnumerator()) {
        $path = Join-Path $scratch $item.Key
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
        [IO.File]::WriteAllText($path,$item.Value,$utf8)
    }
    [IO.Directory]::Move($scratch,$output)
} finally {
    if ([IO.Directory]::Exists($scratch)) {
        $absolute = (Resolve-Path -LiteralPath $scratch).ProviderPath
        if ([IO.Path]::GetDirectoryName($absolute) -eq $parent -and [IO.Path]::GetFileName($absolute) -eq $scratchName) {
            Remove-Item -LiteralPath $absolute -Recurse -Force
        }
    }
}
Write-Output "Staged $($content.Count) files in $output."
