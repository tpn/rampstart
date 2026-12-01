function Close-SteamVrHeadsetProbe {
    if ('RampStart.SteamVrHeadset' -as [type]) {
        [RampStart.SteamVrHeadset]::Close()
    }
}

function Get-FoxVoxHeadsetName([string]$Model, [string]$Driver) {
    if ($Model -eq 'PS VR2') { return 'PS VR2' }
    if ($Model -match '^HP Reverb (?:Virtual Reality Headset )?G2\b') { return 'Reverb G2' }
    if ($Driver -eq 'vrlink' -and $Model -in 'Deckard MP','Steam Frame') { return 'Steam Frame' }
}

function Get-FalconVrHeadset {
    param([Parameter(Mandatory=$true)]$GameProcess)
    $gameId = if ($GameProcess.PSObject.Properties['Id']) { $GameProcess.Id } else { $GameProcess.ProcessId }
    if (-not $gameId) { return }

    $server = Get-Process -Name vrserver -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $server) {
        Close-SteamVrHeadsetProbe
        return
    }
    try {
        if (-not ('RampStart.SteamVrHeadset' -as [type])) {
            Add-Type -Path (Join-Path $PSScriptRoot 'SteamVrHeadset.cs') -ErrorAction Stop
        }
        $bin = Split-Path (Split-Path $server.Path)
        $platform = if ([Environment]::Is64BitProcess) { 'win64' } else { 'win32' }
        $library = Join-Path $bin "$platform\openvr_api.dll"
        [string]$driver = ''
        $model = [RampStart.SteamVrHeadset]::GetSceneHeadset($library, $server.Id, $gameId, [ref]$driver)
        Get-FoxVoxHeadsetName -Model $model -Driver $driver
    } catch {
        Close-SteamVrHeadsetProbe
    } finally {
        $server.Dispose()
    }
}
