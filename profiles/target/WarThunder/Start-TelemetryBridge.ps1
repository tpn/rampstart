# SPDX-License-Identifier: GPL-3.0-only
# Windows PowerShell implementation of the adjacent War Thunder lamp bridge.
param([ValidateRange(1,65535)][int]$ReceiverPort = 29915,
      [ValidateRange(1,65535)][int]$TelemetryPort = 8111, [string]$StopFile)
$ErrorActionPreference = 'Stop'
function Send-Frame($Stream, [string]$Text) {
    $bytes = [Text.Encoding]::ASCII.GetBytes($Text)
    $Stream.WriteByte(($bytes.Length + 2) -band 255)
    $Stream.WriteByte(($bytes.Length + 2) -shr 8)
    $Stream.Write($bytes,0,$bytes.Length)
}
function Read-State([string]$Path) {
    $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$TelemetryPort/$Path")
    $request.Proxy = $null
    $request.Timeout = 600
    $request.ReadWriteTimeout = 600
    $response = $request.GetResponse()
    try {
        $reader = [IO.StreamReader]::new($response.GetResponseStream())
        try { return ($reader.ReadToEnd() | ConvertFrom-Json) } finally { $reader.Dispose() }
    } finally { $response.Dispose() }
}
function Get-Percent($Value) {
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [string] -or $Value -isnot [ValueType]) { return }
    $number = [double]$Value
    if (![double]::IsNaN($number) -and ![double]::IsInfinity($number)) {
        return [int][Math]::Min(100,[Math]::Max(0,[Math]::Round($number)))
    }
}
$socket = $null
$last = $null
$elapsed = [Diagnostics.Stopwatch]::StartNew()
try {
    while (!$StopFile -or ![IO.File]::Exists($StopFile)) {
        try {
            if (!$socket) {
                $socket = [Net.Sockets.TcpClient]::new()
                if (!$socket.ConnectAsync('127.0.0.1',$ReceiverPort).Wait(1000)) { throw 'Receiver connection timed out.' }
                $stream = $socket.GetStream()
                $stream.WriteTimeout = 1000
                Send-Frame $stream 'vWWarThunder-1.0'
                Send-Frame $stream 'q'
                $last = $null
            }
            $frame = $null
            try {
                $map = Read-State 'map_info.json'
                if ($map.valid -is [bool] -and $map.valid) {
                    $state = Read-State 'state'
                    if ($state.valid -is [bool] -and $state.valid) {
                        $gear = Get-Percent $state.'gear, %'
                        $brake = Get-Percent $state.'airbrake, %'
                        $down = [int]($gear -ge 99)
                        $moving = [int]($gear -gt 1 -and $gear -lt 99)
                        $frame = 'uN1{0}L1{0}R1{0}W1{1}B3{2:D3}' -f $down,$moving,([int]$brake)
                    }
                }
            } catch [Net.WebException] { } catch [ArgumentException] { } catch [System.IO.IOException] { }
            if ($frame) {
                if (!$last) { Send-Frame $stream 'mF-16C_50' }
                if ($frame -ne $last -or $elapsed.ElapsedMilliseconds -ge 1000) {
                    Send-Frame $stream $frame
                    $last = $frame
                    $elapsed.Restart()
                }
            } elseif ($last) { Send-Frame $stream 'q'; $last = $null }
        } catch {
            if ($socket) { $socket.Dispose(); $socket = $null }
        }
        Start-Sleep -Milliseconds 200
    }
} finally {
    if ($socket) {
        try { Send-Frame $stream 'q' } catch [IO.IOException] { } finally { $socket.Dispose() }
    }
}
