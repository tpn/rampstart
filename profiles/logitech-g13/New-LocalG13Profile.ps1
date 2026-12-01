[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('BMS','DCS','WarThunder')][string]$Simulator,
    [Parameter(Mandatory)][string]$GameExe,
    [string]$OutputDirectory = (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'local\logitech-g13')
)
$ErrorActionPreference = 'Stop'
$game = Get-Item -LiteralPath $GameExe
if ($game.PSIsContainer -or $game.Extension -ne '.exe') { throw 'Select the actual game executable for profile switching.' }

$xml = [xml]::new()
$xml.Load((Join-Path $PSScriptRoot "$Simulator.xml"))
$profile = $xml.DocumentElement.SelectSingleNode('*[local-name()="profile"]')
$target = $xml.CreateElement('target', $profile.NamespaceURI)
$target.SetAttribute('path', $game.FullName)
$description = $profile.SelectSingleNode('*[local-name()="description"]')
[void]$profile.InsertAfter($target, $description)
$profile.SetAttribute('launchable','1')

$directory = [IO.Directory]::CreateDirectory($OutputDirectory)
$path = Join-Path $directory.FullName "$Simulator.xml"
$template = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "$Simulator.xml"))
if ($path -eq $template) { throw 'Choose a different output directory from the distributed profiles.' }
$temporary = Join-Path $directory.FullName ([IO.Path]::GetRandomFileName())
try {
    $xml.Save($temporary)
    if ([IO.File]::Exists($path)) {
        [IO.File]::Replace($temporary, $path, [System.Management.Automation.Language.NullString]::Value)
    } else {
        [IO.File]::Move($temporary, $path)
    }
} finally {
    if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
}
Write-Output $path
