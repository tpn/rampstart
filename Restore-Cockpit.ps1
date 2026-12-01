# Preview the reference cockpit. Use -Apply to save it to RampStart's local settings.
[CmdletBinding()]
param(
    [switch]$Apply,
    [string]$DataDirectory = (Join-Path $env:LOCALAPPDATA 'RampStart'),
    [string]$OverridesPath,
    [string]$LauncherPath,
    [string]$PreviousPackRoot,
    [string]$LegacyLibraryRoot,
    [string]$FoxySupportDirectory
)
$ErrorActionPreference = 'Stop'
$pack = $PSScriptRoot
$manifestPath = Join-Path $pack 'cockpits\reference\cockpit.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$library = Get-Content -LiteralPath (Join-Path $pack 'cockpits\reference\library.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$project = [xml](Get-Content -LiteralPath (Join-Path $pack 'src\RampStart\RampStart.csproj') -Raw)
$version = $project.Project.PropertyGroup.Version

function Full-Path([string]$Path) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) }
function Read-Json([string]$Path) { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }
function Pack-File([string]$Relative) {
    $path = [IO.Path]::GetFullPath((Join-Path $pack $Relative))
    if (!$path.StartsWith(($pack.TrimEnd('\') + '\'),[StringComparison]::OrdinalIgnoreCase) -or ![IO.File]::Exists($path)) {
        throw "Missing file in the reference cockpit: $Relative"
    }
    return $path
}

# Only retarget published asset names inside an earlier RampStart binary package.
function Update-PackagePath([string]$Path) {
    if (!$Path -or $Path -notmatch '^(?<dir>.+)\\(?<asset>(?:docs|profiles)\\.+)$') { return $Path }
    $dir = $Matches.dir
    $relative = $Matches.asset.Replace('\','/')
    if ($relative -notin $packAssets) { return $Path }
    $known = $dir -eq $PreviousPackRoot -or [IO.File]::Exists((Join-Path $dir 'RampStart.exe')) -or
        [IO.File]::Exists((Join-Path $dir 'src\RampStart\RampStart.csproj'))
    if (!$known) { return $Path }
    return Pack-File $relative
}

# Preserve the pilot's selected document when leaving the old bundle or checkout.
function Local-Document([string]$Source) {
    if (![IO.File]::Exists($Source)) { return Pack-File $manifest.RadioReference }
    $hash = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash.ToLowerInvariant()
    $relative = Join-Path "personal\documents\$hash" ([IO.Path]::GetFileName($Source))
    $destination = Join-Path $DataDirectory $relative
    if ([IO.File]::Exists($destination)) {
        if ((Get-FileHash -LiteralPath $destination).Hash -ne $hash) { throw "Local reference has been modified: $destination" }
    } else {
        $sourceFiles[$relative] = $Source
        $pending[$relative] = $null
    }
    return $destination
}

function Update-SavedRoute($Route) {
    $changed = $false
    foreach ($name in 'LampTestScript','RestoreScript','RadioReference','LogitechProfile') {
        if (!$Route.$name) { continue }
        $next = Update-PackagePath $Route.$name
        if ($name -eq 'RadioReference' -and $LegacyLibraryRoot) {
            $oldBundle = Join-Path $env:LOCALAPPDATA 'FlightSimLauncher\bundles\'
            if (($Route.$name.StartsWith($oldBundle,[StringComparison]::OrdinalIgnoreCase) -and
                 $Route.$name -match '\\docs\\falcon-bms-radio-calls\.pdf$') -or
                 $Route.$name -eq (Join-Path $LegacyLibraryRoot 'docs\falcon-bms-radio-calls.pdf')) {
                $next = Local-Document $Route.$name
            }
        }
        if ($next -ne $Route.$name) { $Route.$name = $next; $changed = $true }
    }
    if ($Route.TargetProfile.Profile) {
        $next = Update-PackagePath $Route.TargetProfile.Profile
        if ($next -ne $Route.TargetProfile.Profile) { $Route.TargetProfile.Profile = $next; $changed = $true }
    }
    foreach ($tool in $Route.Companions) {
        $next = Update-PackagePath $tool.Path
        if ($next -ne $tool.Path) { $tool.Path = $next; $changed = $true }
    }
    return $changed
}

$DataDirectory = Full-Path $DataDirectory
if ($PreviousPackRoot) { $PreviousPackRoot = (Full-Path $PreviousPackRoot).TrimEnd('\') }
if ($LegacyLibraryRoot) { $LegacyLibraryRoot = (Get-Item -LiteralPath $LegacyLibraryRoot).FullName.TrimEnd('\') }
if ($FoxySupportDirectory) { $FoxySupportDirectory = (Get-Item -LiteralPath $FoxySupportDirectory).FullName }
if ($OverridesPath) { $OverridesPath = (Get-Item -LiteralPath $OverridesPath).FullName }
if (!$LauncherPath) {
    $LauncherPath = Join-Path $pack 'RampStart.exe'
    if (![IO.File]::Exists($LauncherPath)) { $LauncherPath = & (Join-Path $pack 'tools\Get-RampStartRelease.ps1') }
}
$exe = Get-Item -LiteralPath $LauncherPath
$info = $exe.VersionInfo
if ("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -ne $version) {
    throw "This cockpit needs RampStart $version. Check LauncherPath."
}
$packAssets = @($library.References) + @($manifest.Routes | ForEach-Object {
    if ($_.TargetProfile) { $_.TargetProfile }
    if ($_.LogitechProfile) { $_.LogitechProfile }
    "profiles/maintenance/$($_.Id)-Restore.ps1"
    if ($_.Id -ne 'MSFS2024') { "profiles/maintenance/$($_.Id)-LampTest.ps1" }
}) + @('profiles/target/WarThunder/Start-TelemetryBridge.ps1')
$stage = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('RampStart-plan-' + [guid]::NewGuid().ToString('N')))).FullName
$locks = @()
$acquired = @()
$privatePacks = @()
$written = @()
$completed = $false
try {
    $arguments = @('--stage-reference', ('"' + $manifestPath + '"'), ('"' + $stage + '"'))
    if ($OverridesPath) { $arguments += '"' + $OverridesPath + '"' }
    $notes = Join-Path $stage 'discovery.txt'
    $errors = Join-Path $stage 'error.txt'
    $process = Start-Process -FilePath $exe.FullName -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden -RedirectStandardOutput $notes -RedirectStandardError $errors
    if ($process.ExitCode -ne 0) { throw ("Reference cockpit discovery failed. " + [IO.File]::ReadAllText($errors)) }
    Get-Content -LiteralPath $notes | ForEach-Object { Write-Output $_ }
    if ($Apply) {
        $gates = @('UI','FlightSession','TargetMaintenance','PilotReferences')
        if ($DataDirectory.TrimEnd('\') -ne [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'RampStart')).TrimEnd('\')) {
            # A disposable or second data directory has its own settings and reference files.
            $hasher = [Security.Cryptography.SHA256]::Create()
            try { $hash = $hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($DataDirectory.TrimEnd('\').ToUpperInvariant())) }
            finally { $hasher.Dispose() }
            $gates = @('Restore.' + [BitConverter]::ToString($hash).Replace('-',''))
        }
        foreach ($gate in $gates) {
            $lock = [Threading.Mutex]::new($false, "Local\RampStart.$gate")
            $locks += $lock
            try { $ready = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ready = $true }
            if (!$ready) { throw "RampStart $gate is active. Close the launcher or finish the session, then retry." }
            $acquired += $lock
        }
    }
    $pending = [ordered]@{}
    $sourceFiles = @{}
    foreach ($definition in $manifest.Routes) {
        $relative = 'routes\' + $definition.Id + '.json'
        $saved = Join-Path $DataDirectory $relative
        $new = Join-Path $stage $relative
        if (![IO.File]::Exists($new)) { throw "Discovery did not create $relative." }
        if ([IO.File]::Exists($saved)) {
            $route = Read-Json $saved
            if (Update-SavedRoute $route) {
                $pending[$relative] = ConvertTo-Json -InputObject $route -Depth 30
                Write-Output "$($definition.Id)  Update packaged file locations and keep saved choices."
            } else { Write-Output "$($definition.Id)  Keep saved card." }
        } else {
            $pending[$relative] = [IO.File]::ReadAllText($new)
            Write-Output "$($definition.Id)  Add reference card."
        }
    }

    $refFile = Join-Path $DataDirectory 'references.json'
    [string[]]$before = @()
    if ([IO.File]::Exists($refFile)) { $before = Read-Json $refFile }
    if ($null -eq $before) { $before = @() }
    $after = [Collections.Generic.List[string]]::new()
    foreach ($item in $before) {
        $next = Update-PackagePath $item
        if ($LegacyLibraryRoot -and $item.StartsWith(($LegacyLibraryRoot + '\'),[StringComparison]::OrdinalIgnoreCase)) {
            $relative = $item.Substring($LegacyLibraryRoot.Length + 1).Replace('\','/')
            $alias = $library.PreviousDocuments.PSObject.Properties[$relative]
            if ($relative -eq 'docs/falcon-bms-radio-calls.pdf') { $next = Local-Document $item }
            elseif ($relative -in $library.LegacyGuides -and [IO.File]::Exists($item)) { $next = Local-Document $item }
            elseif ($alias) { $next = Pack-File $alias.Value }
            elseif ($relative.EndsWith('.tmj',[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($item)) {
                Write-Output ("Keep a local copy of the Foxy program and its dependencies: " + [IO.Path]::GetFileName($item))
                if ($Apply) {
                    $params = @{ JoystickFile = $item; OutputDirectory = (Join-Path $DataDirectory 'personal\foxy') }
                    if ($FoxySupportDirectory) { $params.SupportDirectory = $FoxySupportDirectory }
                    $next = & (Join-Path $pack 'profiles\foxy\New-LocalFoxyPack.ps1') @params
                    $privatePacks += [IO.Path]::GetDirectoryName($next)
                }
            }
        }
        if ($next -and $next -notin $after) { $after.Add($next) }
    }
    foreach ($entry in $library.References) {
        $path = Pack-File $entry
        if ($path -notin $after) { $after.Add($path) }
    }
    if ($LegacyLibraryRoot) {
        foreach ($entry in $library.LegacyGuides) {
            $localGuide = Join-Path $LegacyLibraryRoot $entry
            if ([IO.File]::Exists($localGuide)) {
                $path = Local-Document $localGuide
                if ($path -notin $after) { $after.Add($path) }
            }
        }
    }
    $trackProfiles = Join-Path $env:APPDATA 'NaturalPoint\TrackIR 5\Profiles'
    if ([IO.Directory]::Exists($trackProfiles)) {
        foreach ($profile in @(Get-ChildItem -LiteralPath $trackProfiles -Filter '*.xml' -File | Sort-Object Name)) {
            if ($profile.FullName -notin $after) { $after.Add($profile.FullName) }
        }
    }
    if ([string]::Join("|", $before) -cne [string]::Join("|", $after.ToArray())) {
        $pending['references.json'] = ConvertTo-Json -InputObject $after.ToArray()
        Write-Output "Update the reference library ($($after.Count) entries)."
    }
    if (!$Apply) { Write-Output "Preview only. Use -Apply to save in $DataDirectory."; return }
    if (!$pending.Count) { Write-Output 'Cockpit already up to date.'; $completed = $true; return }

    $backup = Join-Path $DataDirectory ('backups\cockpit-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
    $created = @()
    foreach ($relative in $pending.Keys) {
        $target = Join-Path $DataDirectory $relative
        if ([IO.File]::Exists($target)) {
            $copy = Join-Path $backup $relative
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($copy))
            [IO.File]::Copy($target,$copy)
        } else { $created += $relative }
    }
    [void][IO.Directory]::CreateDirectory($backup)
    [IO.File]::WriteAllText((Join-Path $backup 'created.json'), (ConvertTo-Json -InputObject $created))
    foreach ($relative in $pending.Keys) {
        $target = Join-Path $DataDirectory $relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        $temp = $target + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        try {
            if ($sourceFiles.ContainsKey($relative)) {
                [IO.File]::Copy($sourceFiles[$relative], $temp)
                $expected = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($target))
                if ((Get-FileHash -LiteralPath $temp).Hash -ne $expected) { throw 'The source document changed during the restore.' }
            } else { [IO.File]::WriteAllText($temp, $pending[$relative]) }
            if ([IO.File]::Exists($target)) { [IO.File]::Replace($temp,$target,[Management.Automation.Language.NullString]::Value) }
            else { [IO.File]::Move($temp,$target) }
            $written += $relative
        } finally { [IO.File]::Delete($temp) }
    }
    $completed = $true
    Write-Output "Saved to $DataDirectory. Previous configuration and list of newly created files: $backup"
} catch {
    foreach ($relative in $written) {
        $target = Join-Path $DataDirectory $relative
        $copy = Join-Path $backup $relative
        if ([IO.File]::Exists($copy)) { [IO.File]::Copy($copy,$target,$true) } else { [IO.File]::Delete($target) }
    }
    throw
} finally {
    if (!$completed -and $privatePacks.Count) {
        $personal = [IO.Path]::GetFullPath((Join-Path $DataDirectory 'personal\foxy'))
        foreach ($dir in $privatePacks) {
            $actual = [IO.Path]::GetFullPath($dir)
            if ([IO.Path]::GetDirectoryName($actual) -eq $personal -and [IO.Path]::GetFileName($actual) -match '-[0-9a-f]{32}$') {
                Remove-Item -LiteralPath $actual -Recurse -Force
            }
        }
    }
    foreach ($lock in $acquired) { $lock.ReleaseMutex() }
    foreach ($lock in $locks) { $lock.Dispose() }
    $scratch = [IO.Path]::GetFullPath($stage)
    if ([IO.Path]::GetDirectoryName($scratch) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and [IO.Path]::GetFileName($scratch) -match '^RampStart-plan-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
