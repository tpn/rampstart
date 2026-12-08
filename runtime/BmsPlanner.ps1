# A Tactical Vector session temporarily suspends Companion's automatic EZBoards writer.
# The coordinator owns the session lock before calling either public function.
function Get-BmsPlannerBridgeStatus([int]$Port, [string]$Method = 'GET', [string]$Path = '/api/ezboards/status') {
    $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$Port$Path")
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    # A WinPS 5.1 loopback refusal can take two seconds per connection attempt.
    # Use a fresh connection, including the first probe after Companion has exited.
    $request.KeepAlive = $false
    $request.Timeout = 5000
    $request.ReadWriteTimeout = 5000
    $request.Method = $Method
    if ($Method -eq 'POST') { $request.ContentLength = 0 }
    try {
        $response = $request.GetResponse()
    } catch {
        # Only an explicit refusal means it is safe to consider the offline path.
        # A timeout or an error page can come from a running bridge.
        $cause = $_.Exception
        while ($cause) {
            if ($cause -is [Net.WebException] -and $cause.Response) { $cause.Response.Dispose() }
            if ($Method -eq 'GET' -and $cause -is [Net.Sockets.SocketException] -and
                $cause.SocketErrorCode -eq [Net.Sockets.SocketError]::ConnectionRefused) { return $null }
            $cause = $cause.InnerException
        }
        throw "Cannot verify BMS Companion on port $Port ($Method $Path): $($_.Exception.Message)"
    }
    try {
        if ([int]$response.StatusCode -ne 200) { throw "BMS Companion returned HTTP $([int]$response.StatusCode) on port $Port." }
        $reader = [IO.StreamReader]::new($response.GetResponseStream())
        try { $status = ConvertFrom-Json -InputObject $reader.ReadToEnd() -ErrorAction Stop } finally { $reader.Dispose() }
        if ($null -eq $status -or $status.autoOnPrint -isnot [bool] -or $status.running -isnot [bool]) {
            throw "The service on port $Port did not return BMS Companion's EZBoards status."
        }
        return $status
    } finally { $response.Dispose() }
}

function Write-BmsPlannerText([string]$Path, [string]$Text, [switch]$Replace) {
    $folder = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path)))
    $stage = [IO.Path]::Combine($folder.FullName, [IO.Path]::GetRandomFileName())
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($Text)
        $stream = [IO.File]::Open($stage, 'CreateNew', 'Write', 'None')
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        if ($Replace) { [IO.File]::Replace($stage, $Path, [Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($stage, $Path) }
    } finally { if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) } }
}

function Save-BmsPlannerJournal([string]$Path, [int]$Port) {
    $record = @{ Version = 1; Port = $Port; AutoEzBoardsOnPrint = $true }
    Write-BmsPlannerText -Path $Path -Text (ConvertTo-Json $record -Compress)
}

function Set-BmsPlannerBridgeAuto([int]$Port, [bool]$Enabled) {
    $flag = if ($Enabled) { '1' } else { '0' }
    $result = Get-BmsPlannerBridgeStatus $Port 'POST' "/api/ezboards/auto?on=$flag"
    if ($result.autoOnPrint -ne $Enabled) { throw 'BMS Companion did not acknowledge the EZBoards setting.' }
    if (!$Enabled -and $result.running) { throw 'EZBoards generation is in progress. Wait for it to finish and try again.' }
}

function Set-BmsPlannerOfflineAuto([string]$SettingsPath, [string]$JournalPath, [int]$Port, [bool]$Enabled) {
    # Companion's Windows single-instance process keeps app.lock open for its lifetime.
    # Hold exclusive access while editing so another instance cannot load or save a stale copy.
    $lockPath = Join-Path ([IO.Path]::GetDirectoryName($SettingsPath)) 'app.lock'
    try { $instanceLock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch { throw "Cannot confirm BMS Companion is offline. Check its bridge port before retrying. $($_.Exception.Message)" }
    try {
        $text = [IO.File]::ReadAllText($SettingsPath)
        $settings = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        if ($null -eq $settings -or $settings.AutoEzBoardsOnPrint -isnot [bool] -or
            !(($settings.SettingsVersion -is [int] -or $settings.SettingsVersion -is [long]) -and $settings.SettingsVersion -ge 1)) {
            throw 'BMS Companion settings do not contain an initialized automatic EZBoards preference. Start Companion once and retry.'
        }
        if ($settings.AutoEzBoardsOnPrint -eq $Enabled) { return }
        # Change only the literal of the verified property, preserving the rest of the file exactly.
        $property = [regex]'(?<!\\)("AutoEzBoardsOnPrint"\s*:\s*)(true|false)(?=\s*[,}])'
        if ($property.Matches($text).Count -ne 1) { throw 'Cannot identify a unique automatic EZBoards preference in Companion settings.' }
        $value = if ($Enabled) { 'true' } else { 'false' }
        $updated = $property.Replace($text, '${1}' + $value)
        if (!$Enabled) { Save-BmsPlannerJournal $JournalPath $Port }
        Write-BmsPlannerText -Path $SettingsPath -Text $updated -Replace
    } finally { $instanceLock.Dispose() }
}

function Start-BmsPlannerProtection {
    param([Parameter(Mandatory)][ValidateRange(1,65535)][int]$Port, [Parameter(Mandatory)][string]$JournalPath,
          [switch]$Offline, [switch]$CompanionInstalled)
    if ([IO.File]::Exists($JournalPath)) { throw 'Restore the previous BMS planner session before starting another.' }
    $status = Get-BmsPlannerBridgeStatus $Port
    if ($null -ne $status) {
        if ($status.running) { throw 'EZBoards generation is in progress. Wait for it to finish and try again.' }
        if ($status.autoOnPrint) {
            Save-BmsPlannerJournal $JournalPath $Port
            Set-BmsPlannerBridgeAuto $Port $false
        }
        return
    }
    if (!$Offline) { throw "BMS Companion is not ready on port $Port. Check its bridge settings and retry." }
    $settingsPath = Join-Path $env:APPDATA 'BMS Companion\bridge-settings.json'
    if (![IO.File]::Exists($settingsPath)) {
        if ($CompanionInstalled) { throw 'Initialize BMS Companion once so RampStart can verify its automatic EZBoards setting.' }
        return
    }
    Set-BmsPlannerOfflineAuto $settingsPath $JournalPath $Port $false
}

function Restore-BmsPlannerProtection {
    param([Parameter(Mandatory)][string]$JournalPath)
    if (![IO.File]::Exists($JournalPath)) { return }
    $record = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($JournalPath)) -ErrorAction Stop
    if ($record.Version -ne 1 -or ($record.Port -isnot [int] -and $record.Port -isnot [long]) -or
        $record.Port -lt 1 -or $record.Port -gt 65535 -or $record.AutoEzBoardsOnPrint -isnot [bool] -or !$record.AutoEzBoardsOnPrint) {
        throw 'The BMS planner recovery record is invalid. Its saved preference has been retained for inspection.'
    }
    $port = [int]$record.Port
    $settingsPath = Join-Path $env:APPDATA 'BMS Companion\bridge-settings.json'
    $status = Get-BmsPlannerBridgeStatus $port
    if ($null -eq $status -and [IO.File]::Exists($settingsPath)) {
        # The pilot may have moved the live bridge since the previous launch.
        $settings = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($settingsPath)) -ErrorAction Stop
        if (($settings.Port -is [int] -or $settings.Port -is [long]) -and $settings.Port -ge 1 -and
            $settings.Port -le 65535 -and $settings.Port -ne $port) {
            $port = [int]$settings.Port
            $status = Get-BmsPlannerBridgeStatus $port
        }
    }
    if ($null -ne $status) {
        # A previous disable request may have timed out after reaching the bridge.
        # Reassert the saved value and require its acknowledgement before clearing the record.
        Set-BmsPlannerBridgeAuto $port $true
    } else {
        if (![IO.File]::Exists($settingsPath)) { throw 'BMS Companion settings are unavailable. The planner recovery record has been retained.' }
        Set-BmsPlannerOfflineAuto $settingsPath $JournalPath $port $true
    }
    [IO.File]::Delete($JournalPath)
}
