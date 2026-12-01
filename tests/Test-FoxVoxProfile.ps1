$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'profiles\foxvox\New-LocalFoxVoxProfile.ps1'
$temp = Join-Path ([IO.Path]::GetTempPath()) ('RampStart FoxVox ' + [guid]::NewGuid().ToString('N'))
$utf8 = [Text.UTF8Encoding]::new($false, $true)
function Assert($Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Reject([scriptblock]$Action, [string]$Pattern) {
    try { & $Action | Out-Null } catch { if ($_.Exception.Message -notmatch $Pattern) { throw }; return }
    throw "Expected an error matching $Pattern."
}
function Read-Fvx([string]$Path) {
    $data = [Convert]::FromBase64String([IO.File]::ReadAllText($Path))
    $src = [IO.MemoryStream]::new($data,4,$data.Length-4)
    $gzip = [IO.Compression.GZipStream]::new($src, [IO.Compression.CompressionMode]::Decompress)
    $plain = [IO.MemoryStream]::new()
    try {
        $gzip.CopyTo($plain)
        Assert ($plain.Length -eq [BitConverter]::ToInt32($data,0)) 'Invalid uncompressed length.'
        $utf8.GetString($plain.ToArray())
    } finally { $gzip.Dispose(); $src.Dispose(); $plain.Dispose() }
}
function Write-Fixture([string]$Path, [string]$Json) {
    $bytes = $utf8.GetBytes($Json)
    $out = [IO.MemoryStream]::new()
    try {
        $out.Write([BitConverter]::GetBytes($bytes.Length),0,4)
        $zip = [IO.Compression.GZipStream]::new($out,[IO.Compression.CompressionMode]::Compress,$true)
        try { $zip.Write($bytes,0,$bytes.Length) } finally { $zip.Dispose() }
        [IO.File]::WriteAllText($Path,[Convert]::ToBase64String($out.ToArray()),$utf8)
    } finally { $out.Dispose() }
}

try {
    $output = Join-Path $temp 'sample.fvx'
    $returned = & $script -Destination $output
    Assert ($returned -eq $output) 'A successful stage must return its absolute path.'
    $sample = Read-Fvx $output | ConvertFrom-Json
    Assert ($sample.CommandGroups[0].Commands[0].VoiceCommandKeys[0].Keys[0].Key -eq 'ramp start microphone check') 'Sample phrase missing.'
    Assert (!$sample.Plugins.Count -and !$sample.StartKeyEnabled) 'The sample should work without a plugin or a keyboard.'
    $stamp = [IO.File]::GetLastWriteTimeUtc($output)
    & $script -Destination $output | Out-Null
    Assert ([IO.File]::GetLastWriteTimeUtc($output) -eq $stamp) 'An identical rerun rewrote the profile.'

    $source = Join-Path $temp 'personal.fvx'
    $raw = '{"Name":"Voice test","CommandGroups":[],"AliasSettings":{"Ready":"old/ready.wav","Failed":"old/failed.wav","Complete":"old/complete.wav"},"NewAliasCommand":{"SoundFile":"old/alias.wav"},"SpellCommand":{"SoundFile":"old/spell.wav"},"Extra":{"SoundFile":"old/unrelated.wav","Stamp":"2001-02-03T04:05:06Z","Counter":9007199254740993}}'
    Write-Fixture $source ($raw.Replace('Voice test', ('Vo' + [char]0xee + 'ce test')))
    $originalHash = (Get-FileHash -LiteralPath $source).Hash
    $copy = Join-Path $temp 'exact.fvx'
    & $script -SourceProfile $source -Destination $copy | Out-Null
    Assert ((Get-FileHash -LiteralPath $copy).Hash -eq $originalHash) 'Staging an existing file must preserve every byte.'
    Reject { & $script -SourceProfile $source -Destination $output } 'already exists'

    $sounds = Join-Path $temp 'Windows sounds'
    [void][IO.Directory]::CreateDirectory($sounds)
    foreach ($name in 'ready','failed','complete','alias') { [IO.File]::WriteAllBytes((Join-Path $sounds "$name.wav"),[byte[]]@()) }
    $rebased = Join-Path $temp 'restored.fvx'
    Reject { & $script -SourceProfile $source -SoundDirectory $sounds -Destination $rebased } 'spell.wav'
    Assert (![IO.File]::Exists($rebased)) 'A failed rebase created a partial file.'
    [IO.File]::WriteAllBytes((Join-Path $sounds 'spell.wav'),[byte[]]@())
    & $script -SourceProfile $source -SoundDirectory $sounds -Destination $rebased | Out-Null
    $json = Read-Fvx $rebased
    $restored = $json | ConvertFrom-Json
    Assert ($restored.Name -eq ('Vo' + [char]0xee + 'ce test')) 'Unicode profile name changed.'
    $feedback = $restored.AliasSettings.Ready,$restored.AliasSettings.Failed,$restored.AliasSettings.Complete,$restored.NewAliasCommand.SoundFile,$restored.SpellCommand.SoundFile
    $expected = 'ready','failed','complete','alias','spell' | ForEach-Object { Join-Path $sounds "$_.wav" }
    Assert (($feedback -join '|') -eq ($expected -join '|')) 'Incorrect feedback paths.'
    Assert ($restored.Extra.SoundFile -eq 'old/unrelated.wav' -and $json.Contains('2001-02-03T04:05:06Z') -and $json.Contains('9007199254740993')) 'Rebasing changed unrelated data.'
    Assert ((Get-FileHash -LiteralPath $source).Hash -eq $originalHash) 'Source was modified.'
    & $script -SourceProfile $rebased -SoundDirectory $sounds -Destination $rebased | Out-Null

    $bad = Join-Path $temp 'bad.fvx'
    $data = [Convert]::FromBase64String([IO.File]::ReadAllText($source))
    [Array]::Copy([BitConverter]::GetBytes([int]1),$data,4)
    [IO.File]::WriteAllText($bad,[Convert]::ToBase64String($data),$utf8)
    Reject { & $script -SourceProfile $bad -Destination $rebased } 'length'
    Write-Output 'PASS: FoxVox example, exact staging, feedback sound relocation, overwrite protection and format validation.'
} finally {
    if ([IO.Directory]::Exists($temp)) {
        $resolved = (Get-Item -LiteralPath $temp).FullName
        if ((Split-Path $resolved -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Split-Path $resolved -Leaf) -match '^RampStart FoxVox [0-9a-f]{32}$') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
