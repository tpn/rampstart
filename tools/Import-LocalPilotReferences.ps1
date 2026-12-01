[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ReferenceDirectory,
    [string]$TrackIRDirectory,
    [string]$CougarDirectory,
    [string]$DataDirectory = (Join-Path $env:LOCALAPPDATA 'RampStart')
)
$ErrorActionPreference = 'Stop'
$paths = [Collections.Generic.List[string]]::new()
if ($ReferenceDirectory) {
    $root = Get-Item -LiteralPath $ReferenceDirectory
    if (!$root.PSIsContainer) { throw 'Choose the docs folder from the existing launcher.' }
    $names = @('g13-reference.html','dcs-f16-controls.txt','dcs-naval-controls.html','war-thunder-controls.html',
        'bms-tools.txt','falcon-bms-radio-calls.pdf','layouts\index.html','layouts\WT-M1-M2-M3.png')
    foreach ($sim in 'BMS','DCS') {
        foreach ($bank in 1..3) { $names += "layouts\$sim-M$bank.png" }
    }
    foreach ($name in $names) {
        $path = Join-Path $root.FullName $name
        if ([IO.File]::Exists($path)) { $paths.Add($path) }
    }
}
if (!$TrackIRDirectory) {
    $standard = Join-Path $env:APPDATA 'NaturalPoint\TrackIR 5\Profiles'
    if (Test-Path -LiteralPath $standard -PathType Container) { $TrackIRDirectory = $standard }
}
foreach ($library in @(@{Folder=$TrackIRDirectory; Filter='*.xml'},@{Folder=$CougarDirectory; Filter='*.tmj'})) {
    if (!$library.Folder) { continue }
    $dir = Get-Item -LiteralPath $library.Folder
    if (!$dir.PSIsContainer) { throw 'Choose a profile directory.' }
    foreach ($item in (Get-ChildItem -LiteralPath $dir.FullName -Filter $library.Filter -File | Sort-Object Name)) {
        $paths.Add($item.FullName)
    }
}
if (!$paths.Count) { Write-Output 'No matching local guides or device profiles found.'; return }
$pathFile = [IO.Path]::GetFullPath((Join-Path $DataDirectory 'references.json'))
if (!$PSCmdlet.ShouldProcess($pathFile, "Add links for $($paths.Count) local documents and profiles")) { return }

$gate = New-Object Threading.Mutex($false,'Local\RampStart.PilotReferences')
try {
    try { $locked=$gate.WaitOne(5000) } catch [Threading.AbandonedMutexException] { $locked=$true }
    if (!$locked) { throw 'The reference library is busy. Try again.' }
    try {
        $entries = [Collections.Generic.List[string]]::new()
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ([IO.File]::Exists($pathFile)) {
            foreach ($saved in (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pathFile)))) {
                if ($saved -and $seen.Add($saved)) { $entries.Add($saved) }
            }
        }
        $old = $entries.Count
        foreach ($candidate in $paths) { if ($seen.Add($candidate)) { $entries.Add($candidate) } }
        if ($entries.Count -gt $old) {
            $dir = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($pathFile))
            $tmp = Join-Path $dir.FullName ([guid]::NewGuid().ToString('N') + '.tmp')
            try {
                $result = ConvertTo-Json -InputObject $entries.ToArray()
                [IO.File]::WriteAllText($tmp,$result,[Text.UTF8Encoding]::new($false))
                if ([IO.File]::Exists($pathFile)) {
                    [IO.File]::Replace($tmp,$pathFile,[Management.Automation.Language.NullString]::Value)
                } else { [IO.File]::Move($tmp,$pathFile) }
            } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
        }
        Write-Output ("Added {0} local links. The library contains {1}." -f ($entries.Count-$old),$entries.Count)
    } finally { $gate.ReleaseMutex() }
} finally { $gate.Dispose() }
