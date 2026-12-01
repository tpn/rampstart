[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$JoystickFile,
    [string]$SupportDirectory,
    [string]$OutputDirectory = (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'local\foxy')
)
$ErrorActionPreference = 'Stop'
$entry = Get-Item -LiteralPath $JoystickFile
if ($entry.PSIsContainer -or $entry.Extension -ne '.tmj') { throw 'Choose your local Foxy .tmj joystick program.' }
$sources = @($entry.DirectoryName)
if ($SupportDirectory) {
    $support = Get-Item -LiteralPath $SupportDirectory
    if (-not $support.PSIsContainer) { throw 'SupportDirectory must be a folder.' }
    $sources += $support.FullName
}

# Resolve the flat file references used by the recovered Cougar programs.
$files = @{$entry.Name = $entry.FullName}
foreach ($line in [IO.File]::ReadAllLines($entry.FullName)) {
    if ($line -notmatch '^\s*USE\s+(MDEF|PROFILE|FOXY\s+GRAPHIC|FOXY\s+README)\s+(.+?)\s*$') { continue }
    $kind = $Matches[1]
    $name = ($Matches[2] -replace '\s+Rem\s.*$','' -replace '\s+\(CUSTOM\)\s*$','').Trim().Trim('"')
    if ($kind -eq 'MDEF' -and -not [IO.Path]::GetExtension($name)) { $name += '.tmm' }
    if ([IO.Path]::GetFileName($name) -ne $name -or $name -in '.', '..' -or $name.Contains(':')) {
        throw "This pack builder requires sibling file references. Review the $kind line in the joystick file."
    }
    $found = $null
    foreach ($source in $sources) {
        $candidate = Join-Path $source $name
        if ([IO.File]::Exists($candidate)) { $found = $candidate; break }
    }
    if ($found) { $files[$name] = $found }
    elseif ($kind -like 'FOXY*') { Write-Warning "Optional Foxy reference unavailable: $name" }
    else { throw "Missing $kind file '$name'. Select the folder containing it with -SupportDirectory." }
}

$directory = [IO.Directory]::CreateDirectory($OutputDirectory)
$pack = Join-Path $directory.FullName ($entry.BaseName + '-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($pack)
try {
    foreach ($item in $files.GetEnumerator()) {
        [IO.File]::Copy($item.Value, (Join-Path $pack $item.Key))
    }
} catch {
    foreach ($item in $files.Keys) { [IO.File]::Delete((Join-Path $pack $item)) }
    [IO.Directory]::Delete($pack)
    throw
}
Write-Output (Join-Path $pack $entry.Name)
