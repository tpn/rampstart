function Set-BmsTacviewOutput([string]$FalconRoot,[bool]$Enabled) {
    $path=Join-Path $FalconRoot 'User\Config\Falcon BMS User.cfg'
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "BMS user configuration not found: $path"}
    $bytes=[IO.File]::ReadAllBytes($path)
    # Edit ASCII configuration tokens without transcoding other bytes or comments.
    if($bytes.Length -ge 2 -and (($bytes[0] -eq 255 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 254 -and $bytes[1] -eq 255))) {
        throw 'BMS user configuration is UTF-16; convert it to UTF-8 before changing Tacview output.'
    }
    $encoding=[Text.Encoding]::GetEncoding(28591)
    $text=$encoding.GetString($bytes)
    $bom='';$body=$text
    if($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191){$bom=$text.Substring(0,3);$body=$text.Substring(3)}
    $marker='// LAUNCHER OVERRIDES BEGIN HERE - DO NOT EDIT OR ADD BELOW THIS LINE'
    $split=$body.IndexOf($marker,[StringComparison]::Ordinal)
    $editable=if($split -ge 0){$body.Substring(0,$split)}else{$body}
    $owned=if($split -ge 0){$body.Substring($split)}else{''}
    $setting='(?im)^[ \t]*set[ \t]+g_bTacviewRealTime\b[^\r\n]*'
    if($owned -match $setting){throw 'Tacview is defined in the BMS launcher-owned section. Resolve that override before changing it here.'}
    $valid='(?im)^([ \t]*set[ \t]+g_bTacviewRealTime[ \t]+)[01](?=[ \t]*(?://[^\r\n]*)?\r?$)'
    if([regex]::Matches($editable,$setting).Count -ne [regex]::Matches($editable,$valid).Count){throw 'Unrecognized Tacview configuration value; the file was not changed.'}
    $value=if($Enabled){'1'}else{'0'}
    if($editable -match $setting){
        $editable=[regex]::Replace($editable,$valid,[Text.RegularExpressions.MatchEvaluator]{param($m) $m.Groups[1].Value+$value})
    } else {
        $newline=if($body.Contains("`r`n")){"`r`n"}else{"`n"}
        if($editable.Length -gt 0 -and -not $editable.EndsWith("`n")){$editable+=$newline}
        $editable+='set g_bTacviewRealTime '+$value+$newline
    }
    $updated=$bom+$editable+$owned
    if($updated -ceq $text){Write-Output "Tacview real-time output already $value.";return}
    $backupDir=Join-Path (Split-Path $path) 'BackUp\RampStart'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    $backup=Join-Path $backupDir ('Tacview-'+(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N')+'.cfg')
    $pending=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::WriteAllBytes($pending,$encoding.GetBytes($updated))
        [IO.File]::Replace($pending,$path,$backup)
        if($encoding.GetString([IO.File]::ReadAllBytes($path)) -cne $updated){throw "Tacview configuration verification failed. Backup: $backup"}
    } finally {if(Test-Path -LiteralPath $pending){Remove-Item -LiteralPath $pending}}
    Write-Output "Tacview real-time output set to $value. Backup: $backup"
}
