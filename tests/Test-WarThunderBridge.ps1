$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('rampstart-lamps-' + [guid]::NewGuid().ToString('N')))).FullName
$reader = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$reader.Start()
$game = $null
$bridge = $null
$peer = $null
try {
    $stop = Join-Path $scratch 'stop'
    $map = Join-Path $scratch 'map'
    $state = Join-Path $scratch 'state'
    [IO.File]::WriteAllText($map,'{"valid":false}')
    [IO.File]::WriteAllText($state,'{"valid":true,"gear, %":100,"airbrake, %":75}')
    # Only the disposable listeners in this fixture are used.
    $game = Start-Job -ArgumentList $scratch -ScriptBlock {
        param($dir)
        $server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
        $server.Start()
        try {
            [IO.File]::WriteAllText((Join-Path $dir 'port'),[string]$server.LocalEndpoint.Port)
            while (![IO.File]::Exists((Join-Path $dir 'end-fixture'))) {
                if (!$server.Pending()) { Start-Sleep -Milliseconds 20; continue }
                $client = $server.AcceptTcpClient()
                try {
                    $stream = $client.GetStream()
                    $inputReader = [IO.StreamReader]::new($stream)
                    $line = $inputReader.ReadLine()
                    while ($inputReader.ReadLine()) {}
                    $file = if ($line -match '^GET /state ') { 'state' } else { 'map' }
                    $content = [IO.File]::ReadAllText((Join-Path $dir $file))
                    $bytes = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK"+[Environment]::NewLine+"Content-Length: "+$content.Length+[Environment]::NewLine+"Connection: close"+[Environment]::NewLine+[Environment]::NewLine+$content)
                    $stream.Write($bytes,0,$bytes.Length)
                } finally { $client.Dispose() }
            }
        } finally { $server.Stop() }
    }
    $portFile = Join-Path $scratch 'port'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists($portFile)) {
        if ($watch.Elapsed.TotalSeconds -gt 15) { throw 'Fixture HTTP listener did not start.' }
        Start-Sleep -Milliseconds 50
    }
    $http = [IO.File]::ReadAllText($portFile)
    $script = Join-Path $root 'profiles\target\WarThunder\Start-TelemetryBridge.ps1'
    $arguments = '-NoProfile -File "' + $script + '" -ReceiverPort ' + $reader.LocalEndpoint.Port + ' -TelemetryPort ' + $http + ' -StopFile "' + $stop + '"'
    $bridge = Start-Process powershell.exe -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $connection = $reader.AcceptTcpClientAsync()
    if (!$connection.Wait(10000)) { throw 'Bridge did not connect.' }
    $peer = $connection.Result
    $stream = $peer.GetStream()
    $stream.ReadTimeout = 5000
    function Expect-Frame([string]$Expected) {
        $lo = $stream.ReadByte()
        $hi = $stream.ReadByte()
        if ($lo -lt 0 -or $hi -lt 0) { throw 'Unexpected end of lamp stream.' }
        $length = $lo + 256*$hi - 2
        $payload = for ($i=0; $i -lt $length; $i++) {
            $byte = $stream.ReadByte()
            if ($byte -lt 0) { throw 'Truncated lamp frame.' }
            [byte]$byte
        }
        $value = [Text.Encoding]::ASCII.GetString([byte[]]$payload)
        if ($value -cne $Expected) { throw "Expected $Expected, received $value." }
    }
    Expect-Frame 'vWWarThunder-1.0'
    Expect-Frame 'q'
    Start-Sleep -Milliseconds 400
    if ($stream.DataAvailable) { throw 'An inactive map lit the lamps.' }
    [IO.File]::WriteAllText($map,'{"valid":true}')
    Expect-Frame 'mF-16C_50'
    Expect-Frame 'uN11L11R11W10B3075'
    [IO.File]::WriteAllText($state,'{"valid":true,"gear, %":42}')
    Expect-Frame 'uN10L10R10W11B3000'
    [IO.File]::WriteAllText($map,'{"valid":false}')
    Expect-Frame 'q'
    [IO.File]::WriteAllText($stop,'')
    Expect-Frame 'q'
    if (!$bridge.WaitForExit(5000) -or $bridge.ExitCode -ne 0) { throw 'The bridge did not exit normally.' }
    'PASS: native War Thunder bridge startup, hangar, gear and airbrake lamps, map exit and shutdown.'
} finally {
    if ($bridge) { if (!$bridge.HasExited) { $bridge.Kill(); $bridge.WaitForExit() }; $bridge.Dispose() }
    if ($peer) { $peer.Dispose() }
    $reader.Stop()
    if ($game) {
        [IO.File]::WriteAllText((Join-Path $scratch 'end-fixture'),'')
        $null = Wait-Job $game -Timeout 5
        Remove-Job -Job $game -Force
    }
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -match '^rampstart-lamps-[0-9a-f]{32}$') { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
