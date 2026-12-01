# Rebuild the stock PDFs after changing the G13 profiles, print layout or audio sheet.
param([string]$BrowserPath, [string]$AssemblyPath)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $options = @()
    if ($BrowserPath) { $options += '-BrowserPath', $BrowserPath }
    if ($AssemblyPath) { $options += '-AssemblyPath', $AssemblyPath }
    & powershell.exe -NoProfile -STA -File $PSCommandPath @options
    exit $LASTEXITCODE
}
$repo = Split-Path $PSScriptRoot -Parent
if (!$AssemblyPath) {
    $AssemblyPath = @('dist\RampStart.exe','RampStart.exe') | ForEach-Object { Join-Path $repo $_ } |
        Where-Object { [IO.File]::Exists($_) } | Select-Object -First 1
}
if (!$AssemblyPath) { throw 'Build RampStart or extract the complete Windows release first.' }
if (!$BrowserPath) {
    $browsers = foreach ($base in ${env:ProgramFiles(x86)}, $env:ProgramFiles) {
        foreach ($exe in 'Microsoft\Edge\Application\msedge.exe', 'Google\Chrome\Application\chrome.exe') {
            $candidate = Join-Path $base $exe
            if ([IO.File]::Exists($candidate)) { $candidate }
        }
    }
    $BrowserPath = $browsers | Select-Object -First 1
}
if (!$BrowserPath) { throw 'Supply -BrowserPath with an installed Edge or Chrome executable.' }
$docs = Join-Path $repo 'docs\pilot'
$tempRoot = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName.TrimEnd('\')
$scratch = Join-Path $tempRoot ('RampStart-print-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
try {
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    $asm = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
    $view = $asm.GetType('RampStart.G13Window', $true)
    $window = $view.GetConstructor([type[]]@()).Invoke(@())
    $sims = 'BMS', 'DCS', 'WarThunder'
    try {
        $print = $view.GetMethod('PrintableSheets', [Reflection.BindingFlags]'NonPublic,Instance')
        foreach ($sim in $sims) {
            $html = $print.Invoke($window, [object[]]@($sim,''))
            [IO.File]::WriteAllText((Join-Path $scratch "$sim.html"), $html, [Text.UTF8Encoding]::new($false))
        }
    } finally { $window.Close() }
    Copy-Item -LiteralPath (Join-Path $docs 'Radio-setup.html') -Destination $scratch
    foreach ($sheet in ($sims + 'Radio-setup')) {
        $inputUri = [uri]::new((Join-Path $scratch "$sheet.html")).AbsoluteUri
        $pdf = Join-Path $scratch "$sheet.pdf"
        $flags = @('--headless','--disable-gpu','--no-first-run','--no-pdf-header-footer','--disable-background-networking',
            ('"--user-data-dir=' + (Join-Path $scratch 'browser') + '"'), ('"--print-to-pdf=' + $pdf + '"'), $inputUri)
        $process = Start-Process -FilePath $BrowserPath -ArgumentList $flags -WindowStyle Hidden -Wait -PassThru
        if ($process.ExitCode -ne 0 -or ![IO.File]::Exists($pdf)) { throw "Browser failed to print $sheet." }
    }
    $g13 = [IO.Directory]::CreateDirectory((Join-Path $docs 'g13')).FullName
    foreach ($sim in $sims) { Copy-Item -LiteralPath (Join-Path $scratch "$sim.pdf") -Destination $g13 -Force }
    Copy-Item -LiteralPath (Join-Path $scratch 'Radio-setup.pdf') -Destination $docs -Force
    Write-Output "Created the G13 and FoxVox PDFs under $docs."
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq $tempRoot -and [IO.Path]::GetFileName($resolved) -match '^RampStart-print-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
