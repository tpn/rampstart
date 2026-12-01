# BMS-specific startup checks. Dot-sourced by the coordinator and by the mission dashboard.
function Get-BmsRadioProfile([string]$Arguments, [string]$Directory) {
    $file = $Arguments.Trim()
    if ($file.StartsWith('"') -and $file.EndsWith('"') -and $file.Length -ge 2) {
        $file = $file.Substring(1, $file.Length - 2)
    }
    if (!$file -or $file.Contains('"') -or [IO.Path]::GetExtension($file) -ne '.fvx') {
        throw 'Select one FoxVox .fvx radio profile in the tool settings.'
    }
    if (![IO.Path]::IsPathRooted($file)) { $file = Join-Path $Directory $file }
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "FoxVox radio profile not found: $file" }
    return (Resolve-Path -LiteralPath $file).ProviderPath
}

function Get-BmsCompanionPort([int]$Fallback, [string]$SettingsPath) {
    if ($Fallback -lt 1 -or $Fallback -gt 65535) { $Fallback = 47474 }
    if (!$SettingsPath) { $SettingsPath = Join-Path $env:APPDATA 'BMS Companion\bridge-settings.json' }
    try {
        $bridge = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($SettingsPath)) -ErrorAction Stop
        [int]$port = 0
        if ($bridge -and [int]::TryParse([string]$bridge.Port, [ref]$port) -and $port -ge 1 -and $port -le 65535) { return $port }
    } catch { Write-Verbose 'Companion bridge settings unavailable. Using the configured fallback port.' }
    return $Fallback
}

function Set-BmsToolSpec($Spec, $Entry) {
    $role = [string]$Entry.BmsRole
    if ($role -notin 'Companion','FoxVox','TrackIR','Bridge','Control','EZBoards','Cards','Tactical','AeroGraph','Briefing') {
        throw "Unknown BMS tool role: $role"
    }
    $Spec.BmsRole = $role
    if ($role -eq 'Companion') {
        $follow = $Entry.PSObject.Properties['FollowCompanionPort']
        if ($follow -and $follow.Value -isnot [bool]) { throw 'FollowCompanionPort must be a boolean.' }
        if ($follow -and $follow.Value) { $Spec.ReadyPort = Get-BmsCompanionPort $Spec.ReadyPort }
    }
    if ($role -in 'Companion','Briefing' -and $Spec.ReadyPort -le 0) {
        throw "Set the dashboard HTTP port for $($Spec.Label)."
    }
    if ($role -eq 'Control' -and [IO.Path]::GetExtension($Spec.Path) -ne '.exe') {
        throw 'Choose the installed BMS Control server executable.'
    }
    if ($role -eq 'EZBoards' -and [IO.Path]::GetExtension($Spec.Path) -eq '.ps1' -and
        $Spec.Arguments -match '(?:^|\s)-Watch(?:$|\s)' -and $Spec.Arguments -notmatch '(?:^|\s)-ParentProcessId(?:$|\s)') {
        $Spec.Arguments += " -ParentProcessId $PID"
    }
    if ($role -ne 'FoxVox') { return }
    if ([IO.Path]::GetExtension($Spec.Path) -ne '.exe') { throw 'Choose the installed FoxVox executable.' }
    $profile = Get-BmsRadioProfile $Spec.Arguments $Spec.WorkingDirectory
    $shortcut = $Entry.PSObject.Properties['FoxVoxShortcut']
    if ($shortcut -and $shortcut.Value) {
        $file = [string]$shortcut.Value
        if ([IO.Path]::GetExtension($file) -ne '.lnk' -or !(Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "FoxVox radio shortcut not found: $file"
        }
        $shell = New-Object -ComObject WScript.Shell
        $link = $null
        try {
            $link = $shell.CreateShortcut((Resolve-Path -LiteralPath $file).ProviderPath)
            $directory = $link.WorkingDirectory
            if (!$directory) { $directory = Split-Path $link.TargetPath -Parent }
            $linkedProfile = Get-BmsRadioProfile $link.Arguments $directory
            if ($link.TargetPath -ne $Spec.Path -or $directory -ne $Spec.WorkingDirectory -or $linkedProfile -ne $profile) {
                throw 'The FoxVox radio shortcut has changed. Select it again in Falcon BMS tools and save the tool.'
            }
        } finally {
            if ($link) { $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($link) }
            $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        }
    }
    $Spec.Arguments = '"' + $profile + '"'
}

function Get-BmsControlPorts {
    # An unowned UDP socket cannot be used as proof that the selected BMS server is ready.
    Get-NetUDPEndpoint -ErrorAction Stop | Where-Object { $_.LocalPort -in 9020,9022 }
}

function Assert-BmsToolCanStart($Spec) {
    if ($Spec.BmsRole -eq 'Control' -and @(Get-BmsControlPorts).Count) {
        throw 'BMS Control needs its two UDP ports (9020 and 9022). Another process has one open.'
    }
}

function Test-BmsToolReady($Spec, [int]$ProcessId) {
    if ($Spec.BmsRole -eq 'Control') {
        $ports = @(Get-BmsControlPorts | Where-Object OwningProcess -eq $ProcessId | ForEach-Object LocalPort)
        return ($ports -contains 9020 -and $ports -contains 9022)
    }
    $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$($Spec.ReadyPort)/")
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    $request.Timeout = 800
    try {
        $response = $request.GetResponse()
        try { return ([int]$response.StatusCode -eq 200) } finally { $response.Dispose() }
    } catch [Net.WebException] {
        if ($_.Exception.Response) { $_.Exception.Response.Dispose() }
        return $false
    }
}

function Start-BmsControlProcess($Spec) {
    $folder = [IO.Directory]::CreateDirectory((Join-Path $env:LOCALAPPDATA 'RampStart\logs\BMS-Control')).FullName
    $output = Join-Path $folder 'stdout.log'
    $errors = Join-Path $folder 'server.log'
    foreach ($file in $output,$errors) {
        if ([IO.File]::Exists($file)) { [IO.File]::Copy($file, $file + '.previous', $true) }
    }
    $options = @{ FilePath = $Spec.Path; WorkingDirectory = $Spec.WorkingDirectory; WindowStyle = 'Hidden'; PassThru = $true
        RedirectStandardOutput = $output; RedirectStandardError = $errors }
    if ($Spec.Arguments) { $options.ArgumentList = $Spec.Arguments }
    Start-Process @options
}

function Start-ManualBmsControl($Tool) {
    $Tool.WorkingDirectory = if ($Tool.WorkingDirectory) { $Tool.WorkingDirectory } else { Split-Path $Tool.Path -Parent }
    $existing = @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Tool.Path)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Tool.Path })
    if ($existing.Count -gt 1) { throw 'More than one matching BMS Control server is running.' }
    $owned = !$existing.Count
    if ($owned) { Assert-BmsToolCanStart $Tool; $process = Start-BmsControlProcess $Tool }
    else { $process = $existing[0] }
    try {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($process.HasExited) { throw 'BMS Control exited. Check its server log in RampStart session logs.' }
            if (Test-BmsToolReady $Tool $process.Id) { return }
            Start-Sleep -Milliseconds 200
        } while ($clock.Elapsed.TotalSeconds -lt 15)
        throw 'BMS Control did not open both UDP ports. Check its server log in RampStart session logs.'
    } catch {
        if ($owned -and !$process.HasExited) { $process.Kill(); $null = $process.WaitForExit(3000) }
        throw
    } finally { $process.Dispose() }
}
