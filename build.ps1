param([ValidateSet('Release','Debug')][string]$Configuration = 'Release')
$ErrorActionPreference = 'Stop'
$project = Join-Path $PSScriptRoot 'src\RampStart\RampStart.csproj'
dotnet build $project -c $Configuration --nologo
if ($LASTEXITCODE -ne 0) { throw 'RampStart build failed.' }

$dist = Join-Path $PSScriptRoot 'dist'
[void][IO.Directory]::CreateDirectory($dist)
$output = Join-Path $dist 'RampStart.exe'
$staged = Join-Path $dist ([IO.Path]::GetRandomFileName())
try {
    [IO.File]::Copy((Join-Path $PSScriptRoot "src\RampStart\bin\$Configuration\net48\RampStart.exe"), $staged)
    if ([IO.File]::Exists($output)) {
        [IO.File]::Replace($staged, $output, [Management.Automation.Language.NullString]::Value)
    } else {
        [IO.File]::Move($staged, $output)
    }
} finally {
    if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) }
}
Write-Output "Built $output"
