$ErrorActionPreference = 'Stop'
$root = Join-Path (Split-Path $PSScriptRoot) 'profiles'

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Read-ProfileXml([string]$Path) {
    $document = [xml]::new()
    $document.Load($Path)
    return ,$document
}
function Get-Slots($Profile) {
    $slots = @{}
    foreach ($item in $Profile.SelectNodes('*[local-name()="assignments"]/*')) {
        $slot = $item.GetAttribute('shiftstate') + '/' + $item.GetAttribute('contextid')
        Assert (!$slots.ContainsKey($slot)) "Duplicate G13 slot: $slot"
        $slots[$slot] = $item.GetAttribute('macroguid')
    }
    return $slots
}

$temporary = Join-Path ([IO.Path]::GetTempPath()) ('RampStart-profiles-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temporary)
try {
    $game = Join-Path $temporary 'Fixture Game.exe'
    [IO.File]::WriteAllText($game, 'fixture for filename association')
    $expectedMacros = @{BMS=87; DCS=113; WarThunder=29}
    $allIds = @{}
    foreach ($sim in 'BMS','DCS','WarThunder') {
        $template = Join-Path $root "logitech-g13\$sim.xml"
        $p = (Read-ProfileXml $template).DocumentElement.FirstChild
        Assert ($p.GetAttribute('launchable') -eq '0' -and !$p.SelectSingleNode('*[local-name()="target"]')) "$sim has an installed game association"
        $macros = @{}
        $names = @{}
        foreach ($m in $p.SelectNodes('*[local-name()="macros"]/*')) {
            $id = $m.GetAttribute('guid')
            Assert (!$allIds.ContainsKey($id)) "$sim repeats a distributed macro GUID"
            $allIds[$id] = $true
            $macros[$id] = $m
            $names[$m.GetAttribute('name')] = $true
            $down = @{}
            foreach ($step in $m.SelectNodes('*[local-name()="multikey"]/*')) {
                if ($step.LocalName -eq 'delay') {
                    Assert ([int]$step.GetAttribute('milliseconds') -gt 0) "$sim macro has a nonpositive delay"
                    continue
                }
                Assert ($step.LocalName -eq 'key') "$sim macro has an unexpected step"
                $key = $step.GetAttribute('value')
                Assert ($key -ne '') "$sim macro has an empty key"
                if ($step.GetAttribute('direction') -eq 'down') {
                    Assert (!$down.ContainsKey($key)) "$sim presses the same key twice"
                    $down[$key] = $true
                } else {
                    Assert ($step.GetAttribute('direction') -eq 'up' -and $down.ContainsKey($key)) "$sim releases a key that is not down"
                    $down.Remove($key)
                }
            }
            Assert ($down.Count -eq 0) "$sim macro leaves keys held"
        }
        Assert ($macros.Count -eq $expectedMacros[$sim]) "$sim macro count changed"
        $slots = Get-Slots $p
        Assert ($slots.Count -eq 87) "$sim assignment count changed"
        foreach ($bank in 1..3) {
            foreach ($button in 1..29) {
                $slot = "$bank/G$button"
                Assert ($slots.ContainsKey($slot) -and $macros.ContainsKey($slots[$slot])) "$sim $slot has no macro"
                if ($sim -eq 'WarThunder') { Assert ($slots[$slot] -eq $slots["1/G$button"]) "$sim banks disagree on G$button" }
            }
        }
        if ($sim -eq 'DCS') {
            $script = $p.SelectSingleNode('*[local-name()="script"]').InnerText
            $references = [regex]::Matches($script, '"(Action: [^"]+)"')
            Assert ($references.Count -gt 20 -and $script.Contains('>= 400')) 'DCS scripted detents or tap/hold missing'
            foreach ($reference in $references) {
                Assert ($names.ContainsKey($reference.Groups[1].Value)) 'DCS script references a missing macro'
            }
        }
        $builder = Join-Path $root 'logitech-g13\New-LocalG13Profile.ps1'
        $outputDir = Join-Path $temporary 'out'
        $associated = & $builder -Simulator $sim -GameExe $game -OutputDirectory $outputDir
        $associated = & $builder -Simulator $sim -GameExe $game -OutputDirectory $outputDir
        $local = (Read-ProfileXml $associated).DocumentElement.FirstChild
        $target = $local.SelectSingleNode('*[local-name()="target"]')
        Assert ($target.GetAttribute('path') -ceq $game -and $local.GetAttribute('launchable') -eq '1') 'Game association is incorrect'
        foreach ($node in 'macros','assignments','backlight','script') {
            $query = "*[local-name()='$node']"
            Assert ($local.SelectSingleNode($query).OuterXml -ceq $p.SelectSingleNode($query).OuterXml) "G13 builder changed $node"
        }
    }
    foreach ($sim in 'BMS','DCS','WarThunder') {
        $folder = Join-Path $root "target\$sim"
        foreach ($source in Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -in '.tmc','.ttm','.tmh' }) {
            $body = [IO.File]::ReadAllText($source.FullName)
            foreach ($include in [regex]::Matches($body, '(?m)^\s*include\s+"([^"]+)"')) {
                $name = $include.Groups[1].Value
                if ($name -eq 'target.tmh') { continue }
                Assert ([IO.File]::Exists((Join-Path $folder $name))) "$sim missing TARGET include: $name"
            }
        }
    }
    $dcs = [IO.File]::ReadAllText((Join-Path $root 'target\DCS\TMHotasLEDSync.tmc'))
    $hook = [IO.File]::ReadAllText((Join-Path $root 'target\DCS\RampStart-TQS-LEDs.lua'))
    Assert ($dcs.Contains('RegisterGameCallback(29914') -and $hook -match '127\.0\.0\.1\D+29914') 'DCS exporter and receiver ports disagree'
    $wt = [IO.File]::ReadAllText((Join-Path $root 'target\WarThunder\WarThunder.tmc'))
    $bridge = [IO.File]::ReadAllText((Join-Path $root 'target\WarThunder\telemetry_bridge.py'))
    Assert ($wt.Contains('RegisterGameCallback(29915') -and $bridge.Contains('port=29915')) 'War Thunder exporter and receiver ports disagree'
    foreach ($receiver in @($dcs,$wt)) {
        Assert (!$receiver.Contains('Map(&packet_string, buf)')) 'A TARGET receiver uses the network buffer as a writable string'
        Assert ($receiver.Contains('size > 26') -and $receiver.Contains('size > 64') -and $receiver.Contains('valid_lamp_fields(&packet, size)')) 'TARGET receiver input checks missing'
    }
    $track = (Read-ProfileXml (Join-Path $root 'trackir\RampStart Cockpit.xml')).DocumentElement
    Assert ((@($track.Curve.Axis) -join ',') -eq '0,1,2,3,4,5') 'TrackIR axes are incomplete'
    foreach ($curve in $track.Curve) { Assert (@($curve.Inputs.Val).Count -eq 22) 'TrackIR curve has incomplete control points' }
    Assert (($track.Hotkey | Where-Object Name -eq 'Center').Key -eq '123') 'Missing TrackIR F12 center'
    Assert (($track.Hotkey | Where-Object Name -eq 'Pause').Key -eq '120') 'Missing TrackIR F9 pause'

    $foxy = Join-Path $root 'foxy'
    $builder = Join-Path $foxy 'New-LocalFoxyPack.ps1'
    $built = & $builder -JoystickFile (Join-Path $foxy 'RampStart-View.tmj') -OutputDirectory $temporary
    Assert ([IO.File]::Exists((Join-Path (Split-Path $built) 'RampStart-View.tmm'))) 'Foxy macro was not staged'
    $source = Join-Path $temporary 'Full profile.tmj'
    [IO.File]::WriteAllLines($source, @('USE MDEF Flight keys','USE PROFILE Setup.tmc (CUSTOM)'))
    $support = [IO.Directory]::CreateDirectory((Join-Path $temporary 'support'))
    [IO.File]::WriteAllText((Join-Path $support.FullName 'Flight keys.tmm'),'sample')
    $failed = $false
    try { & $builder -JoystickFile $source -SupportDirectory $support.FullName -OutputDirectory $temporary | Out-Null }
    catch { $failed = $_.Exception.Message -like 'Missing PROFILE*' }
    Assert $failed 'Foxy missing calibration was accepted'
    [IO.File]::WriteAllBytes((Join-Path $support.FullName 'Setup.tmc'), [byte[]](1,2,3))
    $built = & $builder -JoystickFile $source -SupportDirectory $support.FullName -OutputDirectory $temporary
    Assert ([IO.File]::ReadAllBytes((Join-Path (Split-Path $built) 'Setup.tmc')).Length -eq 3) 'Foxy calibration was not staged'
    Write-Output 'PASS: all 261 G13 slots, macro key lifetimes, DCS cycles, local game associations, TARGET dependencies and ports, TrackIR curves, and Foxy program dependencies.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $temporary).ProviderPath
    if ($resolved -eq $temporary -and (Split-Path -Leaf $resolved) -like 'RampStart-profiles-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
