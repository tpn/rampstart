param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$restore = Join-Path $root 'Restore-Cockpit.ps1'
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('RampStart-restore-test-' + [guid]::NewGuid().ToString('N')))).FullName
try {
    $data = Join-Path $scratch 'pilot data'
    $legacy = Join-Path $scratch 'earlier launcher'
    $former = Join-Path $scratch 'previous package'
    [void][IO.Directory]::CreateDirectory($legacy)
    $params = @{ DataDirectory = $data; LauncherPath = $AssemblyPath; LegacyLibraryRoot = $legacy; PreviousPackRoot = $former }
    & $restore @params | Out-Null
    if ([IO.Directory]::Exists($data)) { throw 'Preview created the pilot data folder.' }
    $routes = [IO.Directory]::CreateDirectory((Join-Path $data 'routes')).FullName
    $saved = Join-Path $routes 'DCS.json'
    $unrelated = Join-Path $scratch 'pilot reference.txt'
    [IO.File]::WriteAllText($unrelated,'pilot notes')
    $owned = Join-Path $former 'profiles\maintenance\DCS-Restore.ps1'
    $radio = Join-Path $legacy 'docs\falcon-bms-radio-calls.pdf'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($radio))
    [IO.File]::WriteAllBytes($radio,[byte[]](37,80,68,70))
    $pilotGuide = Join-Path $legacy 'docs\bms-feedback.txt'
    [IO.File]::WriteAllText($pilotGuide, 'custom pilot notes')
    $route = @{ Target = 'pilot selected.exe'; RestoreScript = $owned; RadioReference = $radio; Companions = @(); UnknownPilotSetting = $false }
    [IO.File]::WriteAllText($saved, (ConvertTo-Json $route))
    $oldHash = (Get-FileHash $saved).Hash
    $refs = Join-Path $data 'references.json'
    $cougar = Join-Path $legacy 'personal.tmj'
    [IO.File]::WriteAllText($cougar,'USE MDEF personal')
    [IO.File]::WriteAllText((Join-Path $legacy 'personal.tmm'),'Rem fixture')
    [IO.File]::WriteAllText($refs, (ConvertTo-Json -InputObject @((Join-Path $legacy 'docs\g13-reference.html'),$unrelated,$cougar,$radio)))
    & $restore @params -Apply | Out-Null
    if (@(Get-ChildItem $routes -Filter '*.json').Count -ne 4) { throw 'Restore did not supply four cards.' }
    $read = Get-Content $saved -Raw | ConvertFrom-Json
    if ($read.Target -ne $route.Target -or $null -eq $read.UnknownPilotSetting -or
        $read.RestoreScript -ne (Join-Path $root 'profiles\maintenance\DCS-Restore.ps1')) { throw 'Existing pilot choices or package path lost.' }
    $items = Get-Content $refs -Raw | ConvertFrom-Json
    $copy = @($items | Where-Object { [IO.Path]::GetFileName($_) -eq 'bms-feedback.txt' })
    if ($copy.Count -ne 1 -or !$copy[0].StartsWith($data) -or [IO.File]::ReadAllText($copy[0]) -cne 'custom pilot notes') {
        throw 'The historical guide was not restored to the local pilot library.'
    }
    if ($read.RadioReference -eq $radio -or $read.RadioReference -notin $items -or
        (Get-FileHash $radio).Hash -ne (Get-FileHash $read.RadioReference).Hash) { throw 'Local radio reference was not preserved.' }
    if ($unrelated -notin $items -or (Join-Path $root 'docs\pilot\Controls.md') -notin $items -or
        @($items | Where-Object { $_.StartsWith($legacy) }).Count) { throw 'Library migration lost or retained incorrect links.' }
    $program = @($items | Where-Object { $_ -like '*\personal.tmj' })
    if ($program.Count -ne 1 -or ![IO.File]::Exists((Join-Path (Split-Path $program[0]) 'personal.tmm'))) { throw 'Foxy program missing dependencies.' }
    $backup = @(Get-ChildItem (Join-Path $data 'backups') -Directory)
    if ($backup.Count -ne 1 -or (Get-FileHash (Join-Path $backup[0].FullName 'routes\DCS.json')).Hash -ne $oldHash) { throw 'Original route backup mismatch.' }
    $after = (Get-FileHash $refs).Hash
    & $restore @params -Apply | Out-Null
    if ((Get-FileHash $refs).Hash -ne $after -or @(Get-ChildItem (Join-Path $data 'backups') -Directory).Count -ne 1) {
        throw 'Repeated restore changed the already restored cockpit.'
    }
    Write-Output 'PASS: preview, four-card restore, package upgrade, reference migration, local Foxy pack, backup and repeated apply.'
} finally {
    $actual = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($actual) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and [IO.Path]::GetFileName($actual) -match '^RampStart-restore-test-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}
