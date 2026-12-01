$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -File $PSCommandPath
    if ($LASTEXITCODE) { throw 'Maintenance fixtures failed.' }
    return
}
$root = Split-Path $PSScriptRoot
$scripts = Join-Path $root 'profiles\maintenance'
. (Join-Path $scripts 'TargetMaintenance.ps1')
function Assert($Condition,[string]$Message) { if (!$Condition) { throw $Message } }
function Assert-Error([scriptblock]$Work, [string]$Pattern) {
    try { & $Work | Out-Null } catch {
        if ($_.Exception.Message -notlike $Pattern) { throw }
        return
    }
    throw "Expected failure: $Pattern"
}
function Read-Frames([byte[]]$Bytes) {
    for ($i=0; $i -lt $Bytes.Length;) {
        $size = [BitConverter]::ToUInt16($Bytes,$i)
        Assert ($size -gt 2 -and $i+$size -le $Bytes.Length) 'Bad frame boundary'
        [Text.Encoding]::ASCII.GetString($Bytes,$i+2,$size-2)
        $i += $size
    }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('RampStart-maintenance-' + [guid]::NewGuid().ToString('N'))
$previousRoute = $env:RAMPSTART_ROUTE_FILE
$env:RAMPSTART_ROUTE_FILE = $null
[void][IO.Directory]::CreateDirectory((Join-Path $temp 'routes'))
try {
    foreach ($sim in 'BMS','DCS','WarThunder') {
        $stream = [IO.MemoryStream]::new()
        $delays = [Collections.Generic.List[int]]::new()
        try {
            & {
                function Start-Sleep { param($Milliseconds) $delays.Add($Milliseconds) }
                Invoke-LampSweep $stream $sim
            }
            $frames = @(Read-Frames $stream.ToArray())
        }
        finally { $stream.Dispose() }
        Assert ($frames[-1] -eq 'q') "$sim did not clear the lamps"
        $updates = @($frames | Where-Object { $_.StartsWith('u') })
        if ($sim -eq 'BMS') {
            Assert ($updates.Count -eq 90 -and $updates[5] -eq 'u11112110115' -and $updates[85] -eq $updates[5]) 'BMS 90-second sweep changed'
            Assert (@($delays | Where-Object { $_ -eq 1000 }).Count -eq 90) 'BMS sweep timing changed'
        } elseif ($sim -eq 'DCS') {
            Assert ($frames[0] -eq 'vDLED-test' -and $frames[1] -eq 'mF-16C_50' -and $updates.Count -eq 12 -and
                $updates[5].EndsWith('B3100') -and $updates[-1] -eq 'uN10L10R10W10Q10A10Z10J10E11V10B3000' -and $delays[-2] -eq 2000) 'DCS sweep or final indicator phase changed'
        } else {
            Assert ($frames[0] -eq 'vWLampTest' -and $frames[1] -eq 'mF-16C_50' -and $updates.Count -eq 9 -and
                $updates[1].EndsWith('B3025') -and $updates[4].EndsWith('B3100') -and $delays[0] -eq 700) 'War Thunder sweep changed'
        }
        foreach ($action in 'LampTest','Restore') {
            $wrapper = Get-Content -LiteralPath (Join-Path $scripts "$sim-$action.ps1") -Raw
            Assert ($wrapper.Contains("-Simulator $sim -Action $action")) "$sim wrapper points at wrong action"
        }
    }

    # Bind a fresh loopback port and prove the ownership check before transmitting.
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $listener.Start()
    $current = [Diagnostics.Process]::GetCurrentProcess()
    try {
        $port = $listener.LocalEndpoint.Port
        $accepted = $listener.AcceptTcpClientAsync()
        $client = Connect-LampReceiver $port $current
        $server = $accepted.Result
        try {
            Write-LampFrame $client.GetStream() 'q'
            $inputStream = $server.GetStream()
            $inputStream.ReadTimeout = 2000
            Assert ($inputStream.ReadByte() -eq 3 -and $inputStream.ReadByte() -eq 0 -and $inputStream.ReadByte() -eq 113) 'Loopback framing mismatch'
        } finally { $server.Dispose(); $client.Dispose() }
        $foreign = [pscustomobject]@{ HasExited=$false; Id=-1; StartTime=(Get-Date).AddMinutes(1) }
        Assert-Error { Get-LampListenerIdentity $port $foreign } '*does not belong*'
    } finally { $current.Dispose(); $listener.Stop() }

    # A short-lived launcher can exit while its interpreter continues listening.
    # Keep the verified birth time, so a replacement with the same PID is rejected.
    & {
        $born = Get-Date
        $gui = [pscustomobject]@{Id=21; StartTime=$born; HasExited=$false; MainModule=@{FileName='C:\Fixture\TARGET\x64\TARGETGUI.exe'}}
        $worker = [pscustomobject]@{ProcessId=24; ParentProcessId=23; CreationDate=$born.AddSeconds(1)
            Name='Interpreter.exe'; ExecutablePath='C:\Fixture\TARGET\Interpreter.exe'; CommandLine='"C:\Fixture\pilot.tmc"'}
        $parents = @{23=@{ProcessId=23; ParentProcessId=21; CreationDate=$born; ExecutablePath='C:\Fixture\TARGET\spawn.exe'}}
        function Get-NetTCPConnection { param($State,$LocalPort,$ErrorAction) [pscustomobject]@{LocalAddress='127.0.0.1';OwningProcess=24} }
        function Get-CimInstance {
            param($ClassName,$Filter,$ErrorAction)
            if ($ClassName -eq 'Win32_Service') { return @{ProcessId=99;PathName='"C:\Fixture\TARGET\TmService.exe"'} }
            $id = [int]($Filter -replace '^ProcessId = ','')
            if ($id -eq 24) { return $worker }
            return $parents[$id]
        }
        $identity = Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc'
        $parents.Remove(23)
        $same = Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' $identity
        Assert ($same.Owner -eq 24) 'Losing the exited intermediate launcher lost a verified listener'
        $worker.CreationDate = $born.AddSeconds(3)
        Assert-Error { Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' $identity } '*changed since*'
        $worker.ParentProcessId = 99
        Assert ((Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc').Owner -eq 24) 'Exact installed service, interpreter and profile were not recognized'
        $worker.CommandLine = '"C:\Fixture\different.tmc"'
        Assert-Error { Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' } '*does not belong*'
        $worker.CommandLine = ''
        try {
            $null = Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc'
            throw 'Service with no visible profile was authorized for a lamp write'
        } catch [UnauthorizedAccessException] { }
        Assert ($null -eq (Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' -AllowOpaqueVendor 3>$null)) 'Flight readiness authorized writing to a service without an identified profile'
        $worker.ParentProcessId = 404
        Assert ($null -eq (Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' -AllowOpaqueVendor 3>$null)) 'An exited broker prevented the flight or authorized a lamp write'
        $worker.ExecutablePath = 'C:\Fixture\Other\Interpreter.exe'
        Assert-Error { Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' -AllowOpaqueVendor } '*does not belong*'
        function Get-CimInstance { throw [UnauthorizedAccessException]::new('Access denied querying the process') }
        Assert-Error { Get-LampListenerIdentity 2323 $gui 'C:\Fixture\pilot.tmc' -AllowOpaqueVendor } '*Access denied querying the process*'
    }

    # The BCL main-window lookup can omit hidden forms. Test graceful WM_CLOSE
    # in a real message loop without opening TARGET or showing a window.
    $hiddenExe = Join-Path $temp 'HiddenGuiFixture.exe'
    $ready = Join-Path $temp 'hidden-ready'
    $hiddenSource = @'
using System;
using System.IO;
using System.Windows.Forms;
class HiddenGuiFixture {
    [STAThread] static void Main(string[] args) {
        using (var form = new Form()) {
            form.Text = "RampStart hidden GUI fixture";
            var handle = form.Handle;
            form.FormClosed += delegate { Application.ExitThread(); };
            File.WriteAllText(args[0], "ready");
            Application.Run();
        }
    }
}
'@
    Add-Type -TypeDefinition $hiddenSource -ReferencedAssemblies System.Windows.Forms -OutputAssembly $hiddenExe -OutputType WindowsApplication
    $hidden = Start-Process -FilePath $hiddenExe -ArgumentList ('"' + $ready + '"') -WindowStyle Hidden -PassThru
    try {
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (![IO.File]::Exists($ready) -and !$hidden.HasExited -and $wait.Elapsed.TotalSeconds -lt 5) { Start-Sleep -Milliseconds 50 }
        Assert ([IO.File]::Exists($ready) -and $hidden.MainWindowHandle -eq [IntPtr]::Zero) 'Hidden fixture did not initialize'
        Assert (Close-SessionTarget $hidden 5000) 'Target shutdown did not reach the owned hidden main window'
    } finally {
        if (!$hidden.HasExited) { $hidden.Kill(); $null=$hidden.WaitForExit(3000) }
        $hidden.Dispose()
    }

    $target = Join-Path $temp 'TARGETGUI.exe'
    [IO.File]::WriteAllText($target,'fixture')
    $cli = Join-Path $temp 'HidHideCLI.exe'
    $source = @'
using System;
using System.IO;
using System.Reflection;
static class FakeHidHide {
    static int Main(string[] args) {
        var dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        var state = Path.Combine(dir, "cloak-state.txt");
        if (args.Length != 1) return 1;
        if (args[0] == "--cloak-state") Console.WriteLine(File.ReadAllText(state));
        else if (args[0] == "--cloak-on" || args[0] == "--cloak-off") {
            if (File.Exists(Path.Combine(dir, "fail"))) return 5;
            File.WriteAllText(state,args[0]);
        } else return 2;
        return 0;
    }
}
'@
    Add-Type -TypeDefinition $source -OutputAssembly $cli -OutputType ConsoleApplication
    $journal = Join-Path $temp 'target-hidhide-restore.json'
    $stateFile = Join-Path $temp 'cloak-state.txt'
    $route = @{ TargetProfile=@{Executable=$target; SuspendHidHide=$true; HidHideExecutable=$cli} }
    $routePath = Join-Path $temp 'routes\BMS.json'
    $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
    $alternate = Join-Path $temp 'selected card.json'
    @{TargetProfile=@{SuspendHidHide=$false}} | ConvertTo-Json | Set-Content -LiteralPath $alternate
    $env:RAMPSTART_ROUTE_FILE = $alternate
    & {
        function Assert-MaintenanceIdle($Route) {}
        Assert ((Invoke-RampStartMaintenance BMS Restore $temp) -like 'No pending*') 'An empty recovery should be a no-op'
    }
    $env:RAMPSTART_ROUTE_FILE = $null
    [IO.File]::WriteAllText($stateFile,'--cloak-off')
    [IO.File]::WriteAllText($journal,'{"Cloak":true}')
    & {
        function Assert-MaintenanceIdle($Route) { throw 'fixture TARGET still running' }
        Assert-Error { Invoke-RampStartMaintenance BMS Restore $temp } '*TARGET still running*'
    }
    Assert ([IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-off') 'A busy system was modified'
    & {
        function Assert-MaintenanceIdle($Route) {}
        function Get-ListeningPorts { 29914 }
        Assert-Error { Invoke-RampStartMaintenance BMS Restore $temp } '*29914*still listening*'
        Assert ([IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-off') 'A different card restored while a receiver still held its port'
    }
    & {
        function Assert-MaintenanceIdle($Route) {}
        [IO.File]::WriteAllText((Join-Path $temp 'fail'),'')
        Assert-Error { Invoke-RampStartMaintenance BMS Restore $temp } '*HidHide transition failed*'
        Assert ([IO.File]::Exists($journal)) 'Failed driver restore discarded the journal'
        [IO.File]::Delete((Join-Path $temp 'fail'))
        Invoke-RampStartMaintenance BMS Restore $temp | Out-Null
        Assert (![IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-on') 'Saved cloak state did not recover'
        Invoke-RampStartMaintenance BMS Restore $temp | Out-Null
        $route.TargetProfile.SuspendHidHide = $false
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        Assert ((Invoke-RampStartMaintenance BMS Restore $temp) -like 'No pending*') 'Disabled card needs an existing journal to recover'
        function Get-ListeningPorts { return 2323 }
        Assert-Error { Invoke-RampStartMaintenance BMS LampTest $temp } '*already listening*'
    }
    & {
        function Assert-MaintenanceIdle($Route) {}
        function Get-ListeningPorts {}
        $customProfile = Join-Path $temp 'local receiver.tmc'
        [IO.File]::WriteAllText($customProfile,'fixture')
        $route.TargetProfile.Profile = $customProfile
        $route.TargetProfile.ReadyPort = 30230
        $route.TargetProfile.WorkingDirectory = $customProfile
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        Assert-Error { Invoke-RampStartMaintenance BMS LampTest $temp } '*WorkingDirectory was not found*'
        Assert ((Get-TargetWorkingDirectory (Join-Path $temp 'x64\TARGETGUI.exe') ' ') -eq $temp) 'Default TARGET working directory changed'
        $selectedDirectory = [IO.Directory]::CreateDirectory((Join-Path $temp 'selected runtime')).FullName
        $route.TargetProfile.WorkingDirectory = $selectedDirectory
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        $fixture = [pscustomobject]@{HasExited=$false; Closed=$false; Disposed=$false}
        $fixture | Add-Member ScriptMethod CloseMainWindow { $this.Closed=$true; return $true }
        $fixture | Add-Member ScriptMethod WaitForExit {param($Timeout) return $true}
        $fixture | Add-Member ScriptMethod Dispose { $this.Disposed=$true }
        function Start-LampReceiver($Executable,$Profile,$WorkingDirectory) {
            Assert ($Executable -eq $route.TargetProfile.Executable -and $Profile -eq $customProfile -and $WorkingDirectory -eq $selectedDirectory) 'Lamp test ignored the selected receiver, profile or working directory'
            return $fixture
        }
        function Connect-LampReceiver($Port,$Receiver) { throw 'fixture receiver failed' }
        Assert-Error { Invoke-RampStartMaintenance BMS LampTest $temp } '*fixture receiver failed*'
        Assert ($fixture.Closed -and $fixture.Disposed) 'Failure did not gracefully close the owned receiver'
        $route.TargetProfile.SuspendHidHide = $true
        $route | ConvertTo-Json | Set-Content -LiteralPath $routePath
        $fixture.Closed = $false
        $fixture.Disposed = $false
        $wire = [IO.MemoryStream]::new()
        $connection = [pscustomobject]@{Stream=$wire; Disposed=$false}
        $connection | Add-Member ScriptMethod GetStream { return $this.Stream }
        $connection | Add-Member ScriptMethod Dispose { $this.Disposed=$true }
        function Connect-LampReceiver($Port,$Receiver) {
            Assert ($Port -eq 30230 -and $Receiver -eq $fixture) 'Unexpected synthetic receiver'
            Assert ([IO.File]::ReadAllText($stateFile) -eq '--cloak-off') 'Cloak still active at startup'
            return $connection
        }
        function Start-Sleep { param($Milliseconds) }
        try {
            Invoke-RampStartMaintenance BMS LampTest $temp | Out-Null
            Assert ($fixture.Closed -and $fixture.Disposed -and $connection.Disposed) 'Successful test left an owned handle open'
            Assert ((@(Read-Frames $wire.ToArray()))[-1] -eq 'q') 'Successful test missed the clear frame'
            Assert (![IO.File]::Exists($journal) -and [IO.File]::ReadAllText($stateFile) -eq '--cloak-on') 'Lamp test did not restore the saved cloak state'
        } finally { $wire.Dispose() }
    }
    Write-Output 'PASS: three lamp protocols, loopback framing/ownership, busy receiver guard, graceful shutdown on failure, opt-in and journaled cloak recovery with a fake CLI.'
} finally {
    $env:RAMPSTART_ROUTE_FILE = $previousRoute
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    if ($resolved -eq $temp -and (Split-Path -Leaf $resolved) -like 'RampStart-maintenance-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
