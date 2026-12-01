param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
$repo = Split-Path $PSScriptRoot -Parent
. (Join-Path $repo 'runtime\BmsTools.ps1')
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$catalog = $assembly.GetType('RampStart.BmsToolCatalog', $true)
$static = [Reflection.BindingFlags]'Static,NonPublic'
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('rampstart-bms-tools-' + [guid]::NewGuid().ToString('N')))).FullName
$previousLocal = $env:LOCALAPPDATA

function Assert($value, [string]$why) { if (!$value) { throw $why } }
function Must-Fail([scriptblock]$call, [string]$pattern) {
    try { & $call } catch { if ($_.Exception.Message -notmatch $pattern) { throw }; return }
    throw "Expected failure for $pattern."
}
function Fixture([string]$name, [string]$text = '') {
    $path = Join-Path $scratch $name
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    [IO.File]::WriteAllText($path, $text)
    return $path
}
try {
    $root = Join-Path $scratch 'apps\BMS-Tools'
    $null = Fixture 'apps\BMS-Tools\BMS-Companion-1.9\BMS Companion\BMS Companion.exe'
    $newest = Fixture 'apps\BMS-Tools\BMS-Companion-1.10\BMS Companion\BMS Companion.exe'
    $boards = Fixture 'apps\EZBoards\v23\Update-Kneeboards.ps1'
    $null = Fixture 'apps\EZBoards\v9\Update-Kneeboards.ps1'
    $control = Fixture 'apps\FalconBMSControl\1.2.3\falcon-bms-control-server.exe'
    $fx = Fixture 'radios folder\Fixture radio.exe'
    $fvx = Fixture 'radios folder\Cockpit voice.fvx'
    $shell = New-Object -ComObject WScript.Shell
    $lnk = Join-Path $scratch 'Local radio.lnk'
    $link = $shell.CreateShortcut($lnk)
    $link.TargetPath = $fx; $link.WorkingDirectory = Split-Path $fvx; $link.Arguments = '"Cockpit voice.fvx"'; $link.Save()
    $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($link)
    $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($shell)

    $route = [Activator]::CreateInstance($assembly.GetType('RampStart.Route'))
    $catalogTools = $catalog.GetMethod('Detect', $static).Invoke($null, @($route,$null,[string]$lnk,[string]$root))
    $fox = $catalogTools | Where-Object BmsRole -eq 'FoxVox'
    Assert ($catalogTools.Count -eq 10) 'Missing BMS tool presets.'
    Assert (!(($catalogTools | Where-Object Enabled))) 'Discovery enabled a tool automatically.'
    Assert (($catalogTools | Where-Object BmsRole -eq 'Companion').Path -eq $newest) 'Version discovery selected the wrong installation.'
    Assert (($catalogTools | Where-Object BmsRole -eq 'EZBoards').Path -eq $boards) 'Integer-version EZBoards discovery failed.'
    Assert (($catalogTools | Where-Object BmsRole -eq 'Control').Path -eq $control) 'BMS Control discovery failed.'
    Assert ($fox.Path -eq $fx -and $fox.Arguments -eq ('"' + $fvx + '"') -and $fox.FoxVoxShortcut -eq $lnk) 'Relative .fvx shortcut was not resolved.'
    $spec = [pscustomobject]@{ Path=$fox.Path; WorkingDirectory=$fox.WorkingDirectory; Arguments=$fox.Arguments; BmsRole=''; Label='radio'; ReadyPort=0 }
    $foxEntry = [pscustomobject]@{ BmsRole='FoxVox'; FoxVoxShortcut=$lnk }
    Set-BmsToolSpec $spec $foxEntry
    $fox.Enabled = $true
    $fixtureRoute = [ordered]@{ Target=$env:ComSpec; Companions=@($fox) }
    $routeFile = Fixture 'test-route.json' ($fixtureRoute | ConvertTo-Json -Depth 5)
    $runner = Join-Path $repo 'runtime\Start-FlightSession.ps1'
    $report = & $runner -Simulator BMS -Action Check -SettingsPath $routeFile | ConvertFrom-Json
    Assert ($report.Status -eq 'Ready' -and $report.Mutated -eq $false -and $report.Helpers -contains 'FoxVox') 'Falcon card failed to preflight the resolved profile.'
    $spec.Arguments = (Fixture 'radios folder\Other.fvx')
    Must-Fail { Set-BmsToolSpec $spec $foxEntry } 'shortcut has changed'
    $spec.Arguments = '"missing.fvx"'
    Must-Fail { Set-BmsToolSpec $spec $foxEntry } 'profile not found'
    $spec.Path = $boards; $spec.Arguments = '-Watch'; Set-BmsToolSpec $spec ([pscustomobject]@{BmsRole='EZBoards'})
    Assert ($spec.Arguments -eq "-Watch -ParentProcessId $PID") 'EZBoards did not receive the session owner.'

    $roaming = $env:APPDATA
    try {
        $env:APPDATA = Join-Path $scratch 'roaming'
        $settings = Fixture 'roaming\BMS Companion\bridge-settings.json' '{"Port":48500}'
        $portMethod = $catalog.GetMethod('CompanionPort', $static)
        $detected = $catalogTools | Where-Object BmsRole -eq 'Companion'
        Assert $detected.FollowCompanionPort 'A new detected Companion did not follow the local server.'
        $manual = [Activator]::CreateInstance($assembly.GetType('RampStart.Companion'))
        Assert (!$manual.FollowCompanionPort) 'Pre-existing routes lost their manual port behavior.'
        $manual.BmsRole = 'Companion'; $manual.ReadyPort = 47701
        Assert ($catalog.GetMethod('DashboardPort',$static).Invoke($null, @($manual)) -eq 47701) 'The dashboard ignored a manual port.'
        $entry = [pscustomobject]@{ BmsRole='Companion'; FollowCompanionPort=$true }
        foreach($portValue in 48500,48501) {
            [IO.File]::WriteAllText($settings,('{"Port":' + $portValue + '}'))
            Assert ($portMethod.Invoke($null, @([string]$settings,47701)) -eq $portValue) 'Dashboard bridge port went stale.'
            $spec.ReadyPort = 47701; Set-BmsToolSpec $spec $entry
            Assert ($spec.ReadyPort -eq $portValue) 'Flight startup missed a changed bridge port.'
        }
        foreach($settingsText in '{','{"Port":76000}','{}') {
            [IO.File]::WriteAllText($settings,$settingsText)
            Assert ($portMethod.Invoke($null, @([string]$settings,47701)) -eq 47701) 'Dashboard lost its configured fallback.'
            $spec.ReadyPort=47701; Set-BmsToolSpec $spec $entry
            Assert ($spec.ReadyPort -eq 47701) 'Flight startup lost its configured fallback.'
        }
        [IO.File]::WriteAllText($settings,'{"Port":48502}')
        foreach ($pinned in @([pscustomobject]@{BmsRole='Companion'},[pscustomobject]@{BmsRole='Companion';FollowCompanionPort=$false})) {
            $spec.ReadyPort=47701; Set-BmsToolSpec $spec $pinned
            Assert ($spec.ReadyPort -eq 47701) 'A manual port was unexpectedly replaced.'
        }
        [IO.File]::Delete($settings)
        Assert ($portMethod.Invoke($null, @([string]$settings,47701)) -eq 47701) 'Missing bridge settings lost the dashboard fallback.'
        $spec.ReadyPort=47701; Set-BmsToolSpec $spec $entry
        Assert ($spec.ReadyPort -eq 47701) 'Missing bridge settings lost the session fallback.'
    } finally { $env:APPDATA = $roaming }
    Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading.Tasks;
public static class RampStartTestHttp {
    public static int Once(int code) {
        var server = new TcpListener(IPAddress.Loopback, 0);
        server.Start(); int port = ((IPEndPoint)server.LocalEndpoint).Port;
        Task.Run(() => { try { using (var client = server.AcceptTcpClient())
        using (var stream = client.GetStream()) {
            stream.ReadTimeout = 3000; var buffer = new byte[2048]; stream.Read(buffer, 0, buffer.Length);
            var bytes = Encoding.ASCII.GetBytes("HTTP/1.1 " + code + " Fixture\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
            stream.Write(bytes, 0, bytes.Length);
        } } finally { server.Stop(); } }); return port;
    }
}
'@
    $spec.BmsRole = 'Companion'; $spec.ReadyPort = [RampStartTestHttp]::Once(503)
    Assert (!(Test-BmsToolReady $spec 123)) 'A failed HTTP response counted as ready.'
    $spec.ReadyPort = [RampStartTestHttp]::Once(200)
    Assert (Test-BmsToolReady $spec 123) 'A working dashboard did not count as ready.'
    $spec.BmsRole = 'Control'
    function Get-BmsControlPorts { [pscustomobject]@{ LocalPort=9020; OwningProcess=831 }; [pscustomobject]@{ LocalPort=9022; OwningProcess=832 } }
    Assert (!(Test-BmsToolReady $spec 831)) 'Sockets belonging to different processes counted as ready.'
    Must-Fail {Assert-BmsToolCanStart $spec} 'Another process'
    function Get-BmsControlPorts { [pscustomobject]@{ LocalPort=9020; OwningProcess=831 }; [pscustomobject]@{ LocalPort=9022; OwningProcess=831 } }
    Assert (Test-BmsToolReady $spec 831) 'The owner of both UDP sockets was not accepted.'
    $env:LOCALAPPDATA = Join-Path $scratch 'local'
    $prior = Fixture 'local\RampStart\logs\BMS-Control\stdout.log' 'old'
    $spec.Path = $env:ComSpec; $spec.Arguments = '/d /c echo Fixture'; $spec.WorkingDirectory = $scratch
    $process = Start-BmsControlProcess $spec
    try { Assert ($process.WaitForExit(5000)) 'Synthetic control process did not exit.' } finally { $process.Dispose() }
    Assert ((Get-Content -LiteralPath ($prior + '.previous') -Raw) -eq 'old') 'Prior server log was not retained.'
    Assert ((Get-Content -LiteralPath $prior -Raw) -match 'Fixture') 'Server output did not reach its local log.'
    Write-Output 'PASS: BMS tool discovery, shortcut/profile verification, EZBoards parent, HTTP dashboard, UDP socket ownership and server logs.'
} finally {
    $env:LOCALAPPDATA = $previousLocal
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -match '^rampstart-bms-tools-[0-9a-f]{32}$') { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
