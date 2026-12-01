# Return the path to the prebuilt launcher for this checkout's application version.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$project = [xml](Get-Content -LiteralPath (Join-Path $repo 'src\RampStart\RampStart.csproj') -Raw)
$version = [string]$project.Project.PropertyGroup.Version
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Unrecognized RampStart project version: $version" }
$tag = "v$version"
$releases = [IO.Directory]::CreateDirectory((Join-Path $repo 'local\releases')).FullName
$install = Join-Path $releases $tag
$exe = Join-Path $install 'RampStart.exe'
if (Test-Path -LiteralPath $exe -PathType Leaf) {
    Write-Verbose "Using the existing release in $install."
    return $exe
}
if (Test-Path -LiteralPath $install) { throw "$install already exists and has no RampStart.exe. Move it aside before retrying." }

$baseUrl = "https://github.com/tpn/rampstart/releases/download/$tag"
$scratch = [IO.Directory]::CreateDirectory((Join-Path $releases ('.download-' + [guid]::NewGuid().ToString('N')))).FullName
try {
    $zipName = 'RampStart-windows.zip'
    $zip = Join-Path $scratch $zipName
    $sums = Join-Path $scratch 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$baseUrl/SHA256SUMS.txt" -OutFile $sums
    $entry = @(Select-String -LiteralPath $sums -Pattern '^([0-9a-fA-F]{64})\s+\*?RampStart-windows\.zip$')
    if ($entry.Count -ne 1) { throw "$tag has no unique checksum for $zipName." }
    Invoke-WebRequest -UseBasicParsing -Uri "$baseUrl/$zipName" -OutFile $zip
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $entry[0].Matches[0].Groups[1].Value) {
        throw "SHA256 verification failed for $zipName."
    }

    $unpacked = Join-Path $scratch 'unpacked'
    Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
    if (!(Test-Path -LiteralPath (Join-Path $unpacked 'RampStart.exe') -PathType Leaf)) {
        throw "Missing RampStart.exe in $zipName."
    }
    [IO.Directory]::Move($unpacked, $install)
    Write-Verbose "Verified and extracted $tag to $install."
    $exe
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq $releases -and [IO.Path]::GetFileName($resolved) -match '^\.download-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
