$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TargetMaintenance.ps1')
Invoke-RampStartMaintenance -Simulator MSFS2024 -Action Restore
