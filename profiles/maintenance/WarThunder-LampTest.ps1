$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TargetMaintenance.ps1')
Invoke-RampStartMaintenance -Simulator WarThunder -Action LampTest
