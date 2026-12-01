# Build only the committed source and add its tested executable to the same archive.
param([string]$Revision = 'HEAD')
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$commit = git -C $repo rev-parse --verify --end-of-options "$Revision^{commit}"
if ($LASTEXITCODE -ne 0) { throw 'Choose a commit or release tag.' }
$dist = [IO.Directory]::CreateDirectory((Join-Path $repo 'dist')).FullName
$work = Join-Path $dist ('package-' + [guid]::NewGuid().ToString('N'))
$source = Join-Path $work 'source'
$archive = Join-Path $work 'RampStart-windows.zip'
[void][IO.Directory]::CreateDirectory($work)
try {
    git -C $repo archive --format=zip "--output=$archive" $commit
    if ($LASTEXITCODE -ne 0) { throw 'Could not export the release source.' }
    Expand-Archive -LiteralPath $archive -DestinationPath $source
    & (Join-Path $source 'build.ps1')
    $exe = Join-Path $source 'dist\RampStart.exe'
    $errors = Join-Path $work 'self-test-errors.txt'
    $p = Start-Process -FilePath $exe -ArgumentList '--self-test' -Wait -PassThru -RedirectStandardError $errors
    if ($p.ExitCode -ne 0) { throw ("Packaged executable failed self-test: " + (Get-Content -Raw $errors)) }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Update)
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$exe,'RampStart.exe',[IO.Compression.CompressionLevel]::Optimal)
    } finally { $zip.Dispose() }
    $out = Join-Path $dist 'RampStart-windows.zip'
    if ([IO.File]::Exists($out)) { [IO.File]::Replace($archive,$out,[Management.Automation.Language.NullString]::Value) }
    else { [IO.File]::Move($archive,$out) }
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $out).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path $dist 'SHA256SUMS.txt'), "$hash  RampStart-windows.zip" + [Environment]::NewLine, [Text.Encoding]::ASCII)
    Write-Output "Packaged $commit as $out"
} finally {
    $resolved = (Resolve-Path -LiteralPath $work).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq $dist -and [IO.Path]::GetFileName($resolved) -match '^package-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
