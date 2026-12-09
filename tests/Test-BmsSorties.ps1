param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$type = $assembly.GetType('RampStart.BmsSortieTracker', $true)
$instance = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$static = [Reflection.BindingFlags]'Public,NonPublic,Static'
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('RampStart-sorties-' + [guid]::NewGuid().ToString('N')))).FullName
$pilot = 'Kestrel'
$root = Join-Path $scratch 'sim'
$config = [IO.Directory]::CreateDirectory((Join-Path $root 'User\Config')).FullName
$briefings = [IO.Directory]::CreateDirectory((Join-Path $root 'User\Briefings')).FullName
$book = Join-Path $config "$pilot.lbk"
$debrief = Join-Path $briefings 'debrief.txt'
$history = Join-Path $scratch 'history'
$clock = [datetime]::UtcNow
$key = [Text.Encoding]::ASCII.GetBytes('Falcon is your Master')
function Assert($condition, $message) { if (!$condition) { throw $message } }
function Write-Book([int16]$missions, [int]$score) {
    $plain = [byte[]]::new(372)
    [Text.Encoding]::ASCII.GetBytes($pilot).CopyTo($plain, 21)
    [BitConverter]::GetBytes($missions).CopyTo($plain, 106)
    [BitConverter]::GetBytes($score).CopyTo($plain, 108)
    # Keep total_mission_score distinct so a regression reading the adjacent field fails.
    [BitConverter]::GetBytes([int]($missions * 50)).CopyTo($plain, 112)
    $cipher = [byte[]]::new($plain.Length)
    $previous = 0x58
    for ($i = 0; $i -lt $plain.Length; $i++) {
        $cipher[$i] = $plain[$i] -bxor $previous -bxor $key[$i % $key.Length]
        $previous = $cipher[$i]
    }
    [IO.File]::WriteAllBytes($book, $cipher)
}
function Record([int]$n, [string]$mode = 'Campaign', [string]$callsign = $pilot) {
    $stamp = ([datetime]'2025-01-01').AddMinutes($n).ToString('M/d/yyyy HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture)
    [string]::Join("`r`n", @('', '--------------------------------------------------------',
        "RECORD BEGIN TIMESTAMP $stamp.", "Game is $mode type Local`r", '',
        'Mission Type: BARCAP ', "Flight Unique Id: Falcon$n", '2 Ship Flight', '',
        'FLIGHT EVENTS', '', '-------------', 'PILOT SLOT 1:', '',
        'Human Player: Capt. Pilot', "Callsign: $callsign ", 'Pilot status  - OK ', ''))
}
function Append([string]$record) { [IO.File]::AppendAllText($debrief, $record, [Text.Encoding]::ASCII) }
function Start-Tracker { $script:tracker = $type.GetConstructor($instance,$null,[type[]]@([string]),$null).Invoke(@([string]$history)) }
function Sample {
    $script:clock = $clock.AddSeconds(1)
    $type.GetMethod('PollAt',$instance).Invoke($tracker,@([string]$root,[datetime]$clock))
}
function Poll { Sample; Sample }
function Session-Poll([Nullable[bool]]$running) {
    foreach ($sampleNumber in 1..2) {
        $script:clock = $clock.AddSeconds(1)
        $type.GetMethod('SampleSessionAt',$instance).Invoke($tracker,@([string]$root,[datetime]$clock,$running))
    }
}
function Saved-Balance { (Get-Content -LiteralPath (Join-Path $history 'bms-sorties.json') -Raw | ConvertFrom-Json).Sources[0].Balance }
function Rows { $type.GetProperty('Rows',$instance).GetValue($tracker) }
function Row([int]$n) {
    $matching = @(Rows | Where-Object FlightId -eq "Falcon$n")
    Assert ($matching.Count -eq 1) "Expected exactly one history row for Falcon$n. Found $($matching.Count)."
    $matching[0]
}
function Score([int]$n,[int]$before,[int]$after) {
    $row = Row $n
    Assert ($row.Callsign -ceq $pilot -and $row.MissionType -ceq 'BARCAP' -and $row.Timestamp) "Wrong debrief identity for Falcon$n."
    Assert ($null -ne $row.Delta -and $row.Delta -eq ($after - $before) -and $row.TotalScoreBefore -eq $before -and $row.TotalScoreAfter -eq $after) "Expected $before to $after for Falcon$n, got $($row | ConvertTo-Json -Compress)."
}
function Unknown([int]$n) { Assert ($null -eq (Row $n).Delta) "Falcon$n was assigned an unverified delta." }
function Grade($id, $grade) { $type.GetMethod('SetGrade',$instance).Invoke($tracker,@($id,$grade)) }
try {
    Write-Book 10 140
    Append (Record 0)
    Start-Tracker
    Poll
    Assert (@(Rows).Count -eq 0) 'Existing debrief history acquired a score at first startup.'

    # Debrief first. A second read of an unchanged logbook does not prove a zero.
    Append (Record 1)
    Poll
    Poll
    Unknown 1
    # An in-place encrypted write through byte 107 has the correct length,
    # identity and sentinel, but decodes to 141 career points instead of 157.
    $mixed = [IO.File]::ReadAllBytes($book)
    Write-Book 11 157
    $complete = [IO.File]::ReadAllBytes($book)
    [Array]::Copy($complete,$mixed,108)
    [IO.File]::WriteAllBytes($book,$mixed)
    Sample
    Unknown 1
    [IO.File]::WriteAllBytes($book,$complete)
    Poll
    Score 1 140 157
    Assert (!(Row 1).Grade) 'BMS text debrief was given an automatic grade.'
    Grade (Row 1).Id 'Good'
    Grade (Row 1).Id 'Excellent'

    Append (Record 2 'Instant Action')
    Poll
    Append (Record 3 'Campaign' 'AnotherPilot')
    Poll
    # Logbook first. The next local campaign debrief completes a verified zero.
    Write-Book 12 157
    Poll
    Append (Record 4)
    Poll
    Score 4 157 157
    Assert (@(Rows).Count -eq 2) 'A non-campaign or other pilot flight appeared in history.'

    # Delay the second half of a callsign line and truncate the logbook during a write.
    $record = Record 5
    $cut = $record.LastIndexOf("Callsign: $pilot") + 12
    Append ($record.Substring(0,$cut))
    [IO.File]::WriteAllBytes($book, [byte[]]::new(104))
    Poll
    Assert (@(Rows).Count -eq 2) 'Incomplete inputs produced a sortie.'
    Write-Book 13 150
    Poll
    Append ($record.Substring($cut))
    Poll
    Score 5 157 150
    Poll
    Start-Tracker
    Poll
    Score 1 140 157
    Score 4 157 157
    Score 5 157 150
    Assert ((Row 1).Grade -ceq 'Excellent' -and @(Rows).Count -eq 3) 'Restart lost the corrected tag or duplicated a sortie.'

    # Two sorties arrived in one sample. Their combined points cannot be split.
    Append ((Record 6) + (Record 7))
    Write-Book 15 197
    Poll
    Unknown 6
    Unknown 7
    Assert ($tracker.Status -match 'Last gap') 'The ambiguous batch did not report a gap.'
    Append (Record 8)
    Write-Book 16 199
    Poll
    Score 8 197 199
    Assert ($tracker.Status -notmatch 'Last gap') 'A clean measurement did not clear the earlier gap in the same session.'

    # Closed during this flight. The next launch baselines both sources anew.
    Append (Record 9)
    Write-Book 17 205
    Start-Tracker
    Poll
    Unknown 9
    Poll
    Assert (@(Rows).Count -eq 7) 'Restart with an offline flight duplicated or lost history.'
    Append (Record 10)
    Poll
    $script:clock = $clock.AddMinutes(4)
    Write-Book 18 215
    Poll
    Unknown 10

    # The counter can be saved after RampStart restarts. It belongs to the
    # outstanding pre-restart row, even if the next debrief arrives shortly after.
    $history = Join-Path $scratch 'restart-between-writes'
    Start-Tracker
    Poll
    Append (Record 12)
    Poll
    Start-Tracker
    Poll
    Write-Book 19 251
    Poll
    Append (Record 13)
    Poll
    Unknown 12
    Unknown 13
    Write-Book 20 254
    Poll
    $observed = (Row 13).Delta
    Assert ($null -eq $observed -or $observed -eq 3) "Paired a pre-restart change with a later flight ($observed)."

    # Likewise, the score may precede restart and its own debrief may follow it.
    $history = Join-Path $scratch 'restart-after-score'
    Start-Tracker
    Poll
    Write-Book 21 300
    Poll
    Start-Tracker
    Poll
    Append (Record 14)
    Poll
    Write-Book 22 306
    Poll
    Unknown 14
    Append (Record 15)
    Poll
    $observed = (Row 15).Delta
    Assert ($null -eq $observed -or $observed -eq 6) 'Pre-restart debrief consumed a later mission.'

    # A flight whose debrief was partially written when tracking began cannot
    # join a later logbook change merely because its callsign finished writing.
    $history = Join-Path $scratch 'partial-startup'
    $record = Record 16
    $cut = $record.LastIndexOf("Callsign: $pilot") + 12
    Append ($record.Substring(0,$cut))
    Start-Tracker
    Poll
    Append ($record.Substring($cut))
    Write-Book 23 312
    Poll
    Unknown 16

    $history = Join-Path $scratch 'late-writes'
    Start-Tracker
    Poll
    Append (Record 17)
    Poll
    foreach ($minute in 1..3) { $script:clock = $clock.AddMinutes(1); Poll }
    Write-Book 24 400
    Poll
    Append (Record 18)
    Poll
    Unknown 17
    Unknown 18
    Write-Book 25 403
    Poll
    $observed = (Row 18).Delta
    Assert ($null -eq $observed -or $observed -eq 3) 'An expired score was credited to a later sortie.'

    # Invalidate a seemingly stable score if the writer later contradicts it
    # at the same mission count. A manual grade stays attached to the debrief.
    $history = Join-Path $scratch 'corrected-score'
    Start-Tracker
    Poll
    Append ((Record 20) + (Record 18))
    Write-Book 26 410
    Poll
    Score 20 403 410
    Assert (@(Rows).Count -eq 1) 'A replayed debrief hid the intervening sortie or produced a duplicate.'
    Grade (Row 20).Id 'Excellent'
    Write-Book 26 412
    Poll
    Unknown 20
    Assert ((Row 20).Grade -ceq 'Excellent') 'Invalidating a torn score dropped the grade.'

    # A permanently missing debrief leaves an unmatched campaign mission. A
    # confirmed quiet period can recover even when Falcon's process was unreadable.
    foreach ($unknownProcess in $false,$true) {
        $history = Join-Path $scratch "session-boundary-$unknownProcess"
        [IO.File]::WriteAllText($debrief,'')
        Write-Book 26 412
        Start-Tracker
        $running = if ($unknownProcess) { $null } else { $true }
        Session-Poll $running
        Append (Record 21)
        Write-Book 28 441
        Session-Poll $running
        Unknown 21
        Assert ((Saved-Balance) -eq 1) 'Missing campaign debrief did not retain its unmatched mission.'
        if ($unknownProcess) {
            foreach ($pair in 1..4) { Session-Poll $null }
            Assert ((Saved-Balance) -eq 1) 'An unidentified Falcon process was treated as an exit.'
            Start-Tracker
            Session-Poll $null
            Assert ((Saved-Balance) -eq 1) 'Restart cleared the unmatched mission before a safe boundary.'
            Session-Poll $false
            Session-Poll $null
        }
        # Each pair advances two seconds. An unknown observation interrupts the
        # absence interval, so four fresh absent samples still cannot clear it.
        Session-Poll $false
        Session-Poll $false
        Assert ((Saved-Balance) -eq 1) 'A short or interrupted absence cleared the unmatched mission.'
        Session-Poll $false
        Assert ((Saved-Balance) -eq 0) 'Five seconds of confirmed absence and stable files did not reset the baseline.'
        Session-Poll $true
        Append (Record 22)
        Write-Book 29 445
        Session-Poll $true
        Score 22 441 445
        Unknown 21
        Assert ($tracker.Status -notmatch 'Last gap') 'A recovered source still reports a gap after a verified sortie.'
    }

    # The application sampler runs with no dashboard or simulator process. A manual
    # analysis goes through the same sampler and is safe to repeat.
    $launcher = $assembly.GetType('RampStart.Launcher',$true)
    $launcher.GetField('DataDirectory',$static).SetValue($null,(Join-Path $scratch 'monitor'))
    $route = [Activator]::CreateInstance($assembly.GetType('RampStart.Route',$true))
    $route.FalconRoot = $root
    $launcher.GetMethod('Save',[Reflection.BindingFlags]'Public,Static').Invoke($null,@('BMS',$route))
    $monitorType = $assembly.GetType('RampStart.BmsSortieMonitor',$true)
    $monitor = [Activator]::CreateInstance($monitorType,$true)
    try {
        $analyze = $monitorType.GetMethod('AnalyzeAsync',$instance)
        [void]$analyze.Invoke($monitor,@()).GetAwaiter().GetResult()
        $tracker = $monitorType.GetProperty('Tracker',$instance).GetValue($monitor)
        Append (Record 23)
        Write-Book 30 447
        $hashes = (Get-FileHash -LiteralPath @($book,$debrief)).Hash
        $until = [datetime]::UtcNow.AddSeconds(10)
        while ($null -eq (Rows | Select-Object -First 1).Delta -and [datetime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 100 }
        Score 23 445 447
        foreach ($click in 1..2) {
            $id = $analyze.Invoke($monitor,@()).GetAwaiter().GetResult()
            Assert ($id -eq (Row 23).Id) 'Manual analysis returned the wrong sortie.'
        }
        Assert (@(Rows).Count -eq 1) 'Manual analysis duplicated an automatically observed flight.'
        Assert (!(Compare-Object $hashes (Get-FileHash -LiteralPath @($book,$debrief)).Hash)) 'Tracking changed simulator files.'
    } finally { $monitor.Dispose() }
    foreach ($restart in $false,$true) {
        $history = Join-Path $scratch "score-first-$restart"
        Write-Book 40 700
        [IO.File]::WriteAllText($debrief,'')
        Start-Tracker
        Poll
        Append (Record 40)
        Write-Book 41 710
        Poll
        Score 40 700 710
        # The changed points could correct flight 40 or belong to the next
        # flight. An unchanged total when its counter arrives cannot prove zero.
        Write-Book 41 713
        Poll
        Unknown 40
        if ($restart) { Start-Tracker; Poll }
        Write-Book 42 713
        Poll
        Append (Record 41)
        Poll
        Unknown 41
        Append (Record 42)
        Write-Book 43 718
        Poll
        Score 42 713 718
    }
    # A long, unchanged prefix stays locked through the next append. Reading
    # it would fail even on this machine, so this also verifies bounded IO.
    $history = Join-Path $scratch 'append-only'
    $oldRecords = foreach ($n in 100..699) { Record $n }
    [IO.File]::WriteAllText($debrief, ($oldRecords -join ''))
    Write-Book 75 700
    Start-Tracker
    Poll
    $fixtureStream = [IO.File]::Open($debrief,'Open','Read','ReadWrite')
    try {
        $fixtureStream.Lock(65536,4096)
        $script:clock = $clock.AddSeconds(40)
        Poll
        Assert ($tracker.Status -notmatch 'Waiting for a readable debrief') 'A quiet debrief triggered a full scan.'
        $record = Record 700
        $cut = $record.LastIndexOf("Callsign: $pilot") + 11
        Append ($record.Substring(0,$cut))
        Write-Book 76 711
        Poll
        Assert (@(Rows).Count -eq 0) 'A partially appended pilot was counted early.'
        Append ($record.Substring($cut))
        Poll
        Score 700 700 711
    } finally { $fixtureStream.Dispose() }
    # A newly written file can be longer than the file it replaced. Its
    # records have to be parsed against the new headers, including future appends.
    $otherRecords = foreach ($n in 800..1450) { Record $n 'Tactical Engagement' }
    [IO.File]::WriteAllText($debrief, ($otherRecords -join '') + (Record 1451))
    Write-Book 77 716
    Poll
    Unknown 1451
    Append (Record 1452)
    Write-Book 78 721
    Poll
    Score 1452 716 721

    # A tool restoring a debrief in place can preserve both length and mtime.
    # The periodic identity check should notice it without a manual analysis.
    $stamp = [IO.File]::GetLastWriteTimeUtc($debrief)
    $length = (Get-Item -LiteralPath $debrief).Length
    $replacement = [IO.File]::ReadAllText($debrief).Replace((Record 1452),(Record 1453))
    [IO.File]::WriteAllText($debrief,$replacement)
    [IO.File]::SetLastWriteTimeUtc($debrief,$stamp)
    Assert ((Get-Item -LiteralPath $debrief).Length -eq $length) 'Same-length replacement fixture changed length.'
    Write-Book 79 725
    $script:clock = $clock.AddSeconds(40)
    Poll
    Unknown 1453

    # A truncated body line can look like the beginning of RECORD. Resume at
    # the confirmed header until the following bytes identify the line.
    $record = (Record 1454).Replace('FLIGHT EVENTS',"FLIGHT EVENTS`r`nRadar contact")
    $cut = $record.IndexOf('Radar contact') + 1
    Append ($record.Substring(0,$cut))
    Poll
    Append ($record.Substring($cut))
    Write-Book 80 729
    Poll
    Score 1454 725 729
    'PASS: campaign score attribution in either write order, zero, losses, partial writes, interleaved modes and pilots, gaps, restart, tags, append and rotation, and automatic/manual sampling.'
} finally {
    $path = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($path) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and [IO.Path]::GetFileName($path) -match '^RampStart-sorties-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $path -Recurse -Force
    }
}
