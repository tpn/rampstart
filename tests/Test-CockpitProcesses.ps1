param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$type = $assembly.GetType('RampStart.CockpitProcesses', $true)
$flags = [Reflection.BindingFlags]'Public,NonPublic,Static'
$scan = $type.GetMethods($flags) | Where-Object {
    $_.Name -eq 'Scan' -and $_.GetParameters().Length -eq 2 -and $_.GetParameters()[1].ParameterType -eq [bool]
}
$temp = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('RampStart-processes-' + [guid]::NewGuid().ToString('N')))).FullName
$fixtures = [Collections.Generic.List[Diagnostics.Process]]::new()
function Assert($condition, $message) { if (!$condition) { throw $message } }
function Start-Fixture($file, [string]$arguments = '') {
    $start = [Diagnostics.ProcessStartInfo]::new($file, $arguments)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.EnvironmentVariables['PSExecutionPolicyPreference'] = 'Bypass'
    $process = [Diagnostics.Process]::Start($start)
    $fixtures.Add($process)
    return $process
}
try {
    $app = Join-Path $temp 'RampStart fixture helper.exe'
    Add-Type -TypeDefinition 'using System.Threading; class Helper { static void Main() { Thread.Sleep(120000); } }' -OutputAssembly $app -OutputType WindowsApplication
    $other = [IO.Directory]::CreateDirectory((Join-Path $temp 'other')).FullName
    $unrelated = Join-Path $other ([IO.Path]::GetFileName($app))
    $store = Join-Path $temp 'steam.exe'
    $shell = Join-Path $temp 'powershell.exe'
    foreach ($file in $unrelated,$store,$shell) { [IO.File]::Copy($app, $file) }
    $one = Start-Fixture $app
    $two = Start-Fixture $app
    $bystander = Start-Fixture $unrelated
    $fakeStore = Start-Fixture $store
    $fakeShell = Start-Fixture $shell
    $script = Join-Path $temp 'cockpit tool.ps1'
    $otherScript = Join-Path $other 'cockpit tool.ps1'
    [IO.File]::WriteAllText($script, 'Start-Sleep -Seconds 120')
    [IO.File]::Copy($script, $otherScript)
    $hostPath = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $options = '-NoLogo -NoProfile -NonInteractive -File '
    $scriptHost = Start-Fixture $hostPath ($options + '"' + $script + '"')
    $otherHost = Start-Fixture $hostPath ($options + '"' + $otherScript + '" "' + $script + '"')
    $companion = [RampStart.Companion]::new()
    $companion.Path = $app
    $companion.Enabled = $false # It could have been started by hand.
    $route = [RampStart.Route]::new()
    $watcher = [RampStart.Companion]::new()
    $watcher.Path = $script
    $route.Companions = @($companion, $watcher)
    $route.Target = $store
    $route.ProcessName = 'powershell.exe'
    $route.LogitechExecutable = $app # The same PID may have several matches.
    $arguments = [object[]]::new(2)
    $arguments[0] = [RampStart.Route[]]@($route)
    $arguments[1] = $false # Discover configured paths only. Never include real cockpit apps.

    $portCheck = $assembly.GetType('RampStart.CockpitPorts').GetMethod('Listening',$flags)
    $portArguments = [object[]]::new(1)
    $portArguments[0] = $arguments[0]
    $server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $server.Start()
    try {
        $companion.Name = 'Fixture companion'
        $companion.Enabled = $true
        $companion.ReadyPort = $server.LocalEndpoint.Port
        $listeners = $portCheck.Invoke($null, $portArguments)
        Assert ($listeners -match "Fixture companion port $($companion.ReadyPort)/TCP") 'The occupied readiness port should be identified, even when another process owns it.'
    } finally { $server.Stop() }
    Assert (!$portCheck.Invoke($null, $portArguments)) 'The recovery report listed a closed port.'
    $companion.Enabled = $false

    $preview = $scan.Invoke($null, $arguments)
    $ids = @($preview | ForEach-Object Id)
    Assert ($ids.Count -eq 3 -and $one.Id -in $ids -and $two.Id -in $ids -and $scriptHost.Id -in $ids) 'Preview did not isolate the configured executable and script instances.'
    Assert (!($fixtures | Where-Object HasExited)) 'The preview stopped a process.'

    $late = Start-Fixture $app
    $one.Kill()
    Assert ($one.WaitForExit(5000)) 'The first fixture could not exit before confirmation.'
    foreach ($candidate in $preview) {
        Assert ($candidate.Id -in @($one.Id,$two.Id,$scriptHost.Id)) 'Unexpected stop target.'
        $line = $candidate.Stop()
        Assert (![string]::IsNullOrWhiteSpace($line)) 'Every previewed PID should have an outcome.'
    }
    Assert ($two.WaitForExit(5000)) 'Confirmed stop did not terminate the hidden helper.'
    Assert ($scriptHost.WaitForExit(5000)) 'Confirmed stop did not terminate the configured script.'
    Assert (!$late.HasExited -and !$bystander.HasExited -and !$fakeShell.HasExited -and !$fakeStore.HasExited -and !$otherHost.HasExited) 'Stopping the preview affected an unconfirmed instance, unrelated path or shared host.'
    $next = $scan.Invoke($null, $arguments)
    Assert ($next.Count -eq 1 -and $next[0].Id -eq $late.Id) 'A new preview should show the late arrival.'
    'PASS: preview, hidden apps, exact scripts and paths, protected hosts, occupied ports, exits during confirmation and later arrivals.'
} finally {
    foreach ($process in $fixtures) {
        try {
            if (!$process.HasExited) { $process.Kill(); [void]$process.WaitForExit(5000) }
        } finally { $process.Dispose() }
    }
    $scratch = (Resolve-Path -LiteralPath $temp).ProviderPath
    if ([IO.Path]::GetDirectoryName($scratch) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and
        [IO.Path]::GetFileName($scratch) -match '^RampStart-processes-[a-f0-9]{32}$') {
        [IO.Directory]::Delete($scratch, $true)
    }
}
