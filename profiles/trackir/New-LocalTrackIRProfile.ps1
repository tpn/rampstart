[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('F-16','Tornado')][string]$Preset,
    [string]$BaseProfile,
    [string]$OutputDirectory = (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'local\trackir')
)
$ErrorActionPreference='Stop'
if (!$BaseProfile) {
    $folders = @(${env:ProgramFiles(x86)},$env:ProgramFiles) | Where-Object { $_ }
    $BaseProfile = $folders | ForEach-Object { Join-Path $_ 'TrackIR5\Profiles\default.xml' } |
        Where-Object { [IO.File]::Exists($_) } | Select-Object -First 1
    if (!$BaseProfile) { throw 'Locate the factory Default XML from TrackIR 5 and supply -BaseProfile.' }
}
$base = (Get-Item -LiteralPath $BaseProfile).FullName
# Some TrackIR files contain ASCII XML with a UTF-16 declaration.
$text = [IO.StringReader]::new([IO.File]::ReadAllText($base))
$reader = [Xml.XmlReader]::Create($text,[Xml.XmlReaderSettings]@{DtdProcessing='Prohibit';XmlResolver=$null})
try {
    $xml = [xml]::new()
    $xml.Load($reader)
} finally { $reader.Dispose(); $text.Dispose() }
$root = $xml.DocumentElement
$axes = @($root.SelectNodes('Curve/Axis') | ForEach-Object InnerText | Sort-Object)
if ($root.LocalName -ne 'Profile' -or ($axes -join ',') -ne '0,1,2,3,4,5' -or !$root.SelectSingleNode('Name')) {
    throw 'Choose a six-axis TrackIR 5 Default profile.'
}
$name = "RampStart $Preset"
$root.SelectSingleNode('Name').InnerText = $name
if ($root.SelectSingleNode('Description')) { $root.Description = "$Preset cockpit view based on the local TrackIR Default." }
if ($Preset -eq 'Tornado') {
    foreach ($key in @($root.SelectNodes("Hotkey[ActionID='4']"))) { [void]$root.RemoveChild($key) }
} else {
    # Only the reference rig's custom yaw and pitch points are stored here.
    $points = @{
        '0'='-16.1929 24.7368 -12.6396 20.6579 -8.6802 17.0395 -5.02538 13.3882 -1 0 0 0 1 0 5.02538 13.3882 8.6802 17.0395 12.6396 20.6579 16.1929 24.7368'
        '1'='-48.4772 8.02632 -28.7817 7.33553 -22.2843 7.03947 -6.64975 4.76974 -2.99493 2.43421 0 0 2.79188 22.9605 4.82233 25.8882 6.4467 27.6645 9.18782 29.5395 15.0761 31.2171'
    }
    foreach ($curve in $root.SelectNodes('Curve')) {
        foreach ($setting in 'Limited','Limit') {
            $node = $curve.SelectSingleNode($setting)
            if (!$node) {
                $node = $xml.CreateElement($setting)
                [void]$curve.InsertBefore($node,$curve.SelectSingleNode('Type'))
            }
            $node.InnerText = if ($setting -eq 'Limited') {'0'} else {'180'}
        }
        $axis = [string]$curve.Axis
        if ($axis -eq '1') { $curve.Mirrored = '0' }
        if ($points.ContainsKey($axis)) {
            $curveValues = $curve.SelectNodes('Inputs/Val')
            $values = $points[$axis].Split(' ')
            if ($curveValues.Count -ne $values.Count) { throw 'This Default uses a different TrackIR curve format.' }
            for ($i=0; $i -lt $values.Count; $i++) { $curveValues[$i].InnerText=$values[$i] }
        }
    }
}
$dir=[IO.Directory]::CreateDirectory($OutputDirectory)
$dest=Join-Path $dir.FullName "$name.xml"
$tmp=Join-Path $dir.FullName ([guid]::NewGuid().ToString('N')+'.tmp')
try {
    $xml.Save($tmp)
    [IO.File]::Move($tmp,$dest)
} finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
Write-Output $dest
