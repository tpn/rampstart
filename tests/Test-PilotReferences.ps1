param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$scratch = Join-Path $env:TEMP ('RampStart pilot references '+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$sim = Join-Path $scratch 'guides'
$track = Join-Path $scratch 'head tracking'
$foxy = Join-Path $scratch 'cougar'
$local = Join-Path $scratch 'local data'
foreach ($folder in $sim,$track,$foxy) { [void][IO.Directory]::CreateDirectory($folder) }
'fixture' | Set-Content -LiteralPath (Join-Path $sim 'g13-reference.html')
'ignore' | Set-Content -LiteralPath (Join-Path $sim 'unrelated-pilot-record.txt')
'<Profile/>' | Set-Content -LiteralPath (Join-Path $track 'My view.xml')
'Rem fixture' | Set-Content -LiteralPath (Join-Path $foxy 'My test.tmj')
$import = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Import-LocalPilotReferences.ps1'
$params = @{ReferenceDirectory=$sim;TrackIRDirectory=$track;CougarDirectory=$foxy;DataDirectory=$local}
& $import @params -WhatIf
if (Test-Path $local) { throw 'WhatIf wrote files.' }
& $import @params
& $import @params
$store = $assembly.GetType('RampStart.PilotReferences',$true)
$flags = [Reflection.BindingFlags]'NonPublic,Static'
$paths = $store.GetMethod('Load',$flags).Invoke($null,[object[]]@([string]$local))
if ($paths.Length -ne 3 -or ($paths -join ' ').Contains('unrelated')) { throw 'Import indexed unrelated or duplicate files.' }
$guide = Join-Path $sim 'g13-reference.html'
$result = $store.GetMethod('Update',$flags).Invoke($null,[object[]]@([string]$local,[string[]]@(),[string]$guide))
if ($result.Length -ne 2 -or !(Test-Path -LiteralPath $guide)) { throw 'Removing a link should preserve the original.' }

$trackirPack = Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\trackir'
$factory = [xml]::new()
$factory.Load((Join-Path $trackirPack 'RampStart Cockpit.xml'))
$factory.Profile.Name = 'Synthetic Default'
$switch = $factory.Profile.Hotkey[0].CloneNode($true)
$switch.ActionID = '4'
[void]$factory.Profile.AppendChild($switch)
$factoryPath = Join-Path $track 'fixture-default.xml'
$factory.Save($factoryPath)
$before = (Get-FileHash -LiteralPath $factoryPath).Hash
foreach ($preset in 'F-16','Tornado') {
    $staged = & (Join-Path $trackirPack 'New-LocalTrackIRProfile.ps1') -BaseProfile $factoryPath -Preset $preset -OutputDirectory $local
    $out = [xml]::new()
    $out.Load($staged)
    if ($out.Profile.Name -ne "RampStart $preset" -or $out.Profile.Curve[3].Inputs.InnerXml -cne $factory.Profile.Curve[3].Inputs.InnerXml) {
        throw 'Staging must preserve the base translational curve.'
    }
    if ($preset -eq 'F-16' -and ($out.Profile.Curve[0].Inputs.Val[0] -ne '-16.1929' -or $out.Profile.Curve[1].Mirrored -ne '0')) {
        throw 'Missing F-16 head movement adjustments.'
    }
    if ($preset -eq 'Tornado' -and $out.SelectSingleNode("//Hotkey[ActionID='4']")) { throw 'Unexpected Tornado profile hotkey.' }
}
if ($before -ne (Get-FileHash -LiteralPath $factoryPath).Hash) { throw 'TrackIR staging changed the source.' }

$g13 = $assembly.GetType('RampStart.G13Window',$true)
$library = $assembly.GetType('RampStart.ControlLibraryWindow',$true)
$launcher = $assembly.GetType('RampStart.Launcher',$true)
$launcher.GetField('DataDirectory',$flags).SetValue($null,[string]$local)
function Descendants($parent) {
    foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($parent)) {
        if ($child -is [Windows.DependencyObject]) { Write-Output -NoEnumerate $child; Descendants $child }
    }
}
$standalone = $library.GetConstructor([type[]]@()).Invoke(@())
try {
    $controls = @(Descendants $standalone.Content)
    $sheetPicker = @($controls | Where-Object { $_ -is [System.Windows.Controls.ComboBox] -and $_.Items.Count -eq 4 -and $_.Items[0].Path -like '*.pdf' })
    if ($sheetPicker.Count -ne 1) { throw 'Missing included sheet picker in the control library.' }
    $documents = Join-Path (Split-Path $PSScriptRoot -Parent) 'docs\pilot'
    foreach ($item in $sheetPicker[0].Items) {
        $file = Join-Path $documents $item.Path
        if (![IO.File]::Exists($file) -or [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($file),0,5) -cne '%PDF-') {
            throw "Missing or invalid included sheet: $($item.Path)"
        }
    }
    $internal = [Reflection.BindingFlags]'NonPublic,Instance'
    $reader = $library.GetField('reader',$internal).GetValue($standalone)
    foreach ($resource in 'Controls','BmsTools','FoxVox','Cockpit','Profiles','Bindings','Agents') {
        $library.GetMethod('ShowGuide',$internal).Invoke($standalone,[object[]]@('__missing_guide__.md',$resource))
        if (!$reader.Document.Blocks.FirstBlock -or $reader.Document.Blocks.Count -lt 3) { throw "No standalone guide $resource." }
    }
    foreach ($section in 'F-16C','Hornet and Tomcat','War Thunder','BMS upgrade checks','BMS speedbrake and feedback','Hardware and simulator support') {
        $library.GetMethod('ReadSection',$internal).Invoke($standalone,[object[]]@('__missing_guide__.md','Controls',$section))
        $title = $reader.Document.Blocks.FirstBlock.Inlines.FirstInline.Text
        if ($title -cne $section -or $reader.Document.Blocks.Count -lt 3) { throw "Missing focused library section $section." }
    }
} finally { $standalone.Close() }
$window = $g13.GetConstructor([type[]]@()).Invoke(@())
try {
    $ui = @(Descendants $window.Content)
    foreach ($name in 'BMS','DCS','War Thunder','M1','M2','M3') {
        $button = @($ui | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Content -ceq $name })
        if ($button.Count -ne 1) { throw "Missing one-click selector $name." }
        $button[0].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }
    $cells = @(Descendants $window.Content | Where-Object { $_ -is [Windows.Controls.Border] -and [Windows.Automation.AutomationProperties]::GetName($_) -match '^G\d+ ' })
    if ($cells.Count -ne 29) { throw 'Expected 22 keypad keys plus seven thumb controls.' }
    $thumb = $cells | Where-Object { [Windows.Automation.AutomationProperties]::GetName($_) -match '^G26 ' }
    if ([Windows.Controls.Grid]::GetRow($thumb) -ne 0 -or [Windows.Controls.Grid]::GetColumn($thumb) -ne 2) { throw 'Thumb up is out of position.' }
    $compare = $g13.GetMethod('CompareLayouts',$internal).Invoke($window,@())
    if (@($compare.Blocks | Where-Object { $_ -is [Windows.Documents.Table] -and $_.RowGroups[0].Rows.Count -eq 30 }).Count -ne 3) { throw 'Incomplete BMS/DCS comparison.' }
    $render = $g13.GetMethod('PrintableSheets',[Reflection.BindingFlags]'NonPublic,Instance')
    foreach ($id in 'BMS','DCS','WarThunder') {
        $pages = $render.Invoke($window,[object[]]@($id,''))
        if ([regex]::Matches($pages,'class="key"').Count -ne 87 -or [regex]::Matches($pages,'<section>').Count -ne 3) {
            throw "Missing bank or key in $id printable sheets."
        }
    }
    $sample = Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\logitech-g13\BMS.xml'
    $custom = Join-Path $scratch 'private filename.xml'
    $xml = [xml]::new()
    $xml.Load($sample)
    # Irrelevant profile metadata may change when LGS assigns the game executable.
    $xml.DocumentElement.FirstChild.SetAttribute('name','My cockpit')
    $xml.Save($custom)
    if ($render.Invoke($window,[object[]]@('BMS',[string]$custom)) -cne $render.Invoke($window,[object[]]@('BMS',''))) {
        throw 'A local copy of the reference layout lost its readable captions.'
    }
    $xml.SelectSingleNode('//*[local-name()="macro"]').SetAttribute('name','<view & center>')
    $xml.Save($custom)
    $pages = $render.Invoke($window,[object[]]@('BMS',[string]$custom))
    if (!$pages.Contains('&lt;view &amp; center&gt;') -or $pages.Contains($custom) -or $pages.Contains('<view & center>')) {
        throw 'Local printable sheets should encode user labels and omit source paths.'
    }
} finally { $window.Close() }
Write-Output 'PASS: local reference import, standalone guides, TrackIR staging and three printable G13 banks for every included game.'
