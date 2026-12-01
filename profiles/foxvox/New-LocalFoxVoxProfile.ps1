# Stage an existing FoxVox profile or build the bundled microphone-check example.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Destination,
    [string]$SourceProfile,
    [string]$SoundDirectory
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.Serialization
$utf8 = [Text.UTF8Encoding]::new($false, $true)

function Read-CompressedProfile([byte[]]$FileBytes) {
    # An FVX stores Base64 of a little-endian UTF-8 byte count followed by gzip.
    $packed = [Convert]::FromBase64String($utf8.GetString($FileBytes).TrimStart([char]0xfeff))
    if ($packed.Length -lt 22) { throw 'Incomplete FoxVox profile.' }
    $length = [BitConverter]::ToInt32($packed, 0)
    if ($length -le 0 -or $length -gt 64MB) { throw 'Invalid or unsupported FoxVox profile size.' }
    $compressed = [IO.MemoryStream]::new($packed, 4, $packed.Length - 4)
    $gzip = [IO.Compression.GZipStream]::new($compressed, [IO.Compression.CompressionMode]::Decompress)
    try {
        $json = [byte[]]::new($length)
        $offset = 0
        while ($offset -lt $length) {
            $count = $gzip.Read($json, $offset, $length - $offset)
            if (!$count) { throw 'Truncated FoxVox profile.' }
            $offset += $count
        }
        if ($gzip.ReadByte() -ne -1) { throw 'FoxVox profile length does not match its payload.' }
        return ,$json
    } finally { $gzip.Dispose(); $compressed.Dispose() }
}

function New-CompressedProfile([byte[]]$Json) {
    $stream = [IO.MemoryStream]::new()
    try {
        $stream.Write([BitConverter]::GetBytes($Json.Length), 0, 4)
        $gzip = [IO.Compression.GZipStream]::new($stream, [IO.Compression.CompressionMode]::Compress, $true)
        try { $gzip.Write($Json, 0, $Json.Length) } finally { $gzip.Dispose() }
        return ,$utf8.GetBytes([Convert]::ToBase64String($stream.ToArray()))
    } finally { $stream.Dispose() }
}

$target = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
if ([IO.Path]::GetExtension($target) -ne '.fvx') { throw 'Choose a destination with an .fvx extension.' }
$fileBytes = $null
if ($SourceProfile) {
    $source = Get-Item -LiteralPath $SourceProfile
    if ($source.PSIsContainer -or $source.Extension -ne '.fvx') { throw 'Choose a source .fvx file.' }
    if ($source.Length -gt 96MB) { throw 'Unsupported FoxVox file size.' }
    $fileBytes = [IO.File]::ReadAllBytes($source.FullName)
    $json = Read-CompressedProfile $fileBytes
} else {
    $json = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'Microphone-check.json'))
}

# The framework JSON reader preserves unknown fields and numeric values. The five
# named nodes are the app's built-in recognition feedback, separate from commands.
$reader = [Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader($json, [Xml.XmlDictionaryReaderQuotas]::Max)
$document = [xml]::new()
try { $document.Load($reader) } finally { $reader.Dispose() }
$root = $document.DocumentElement
if ($root.GetAttribute('type') -ne 'object' -or !$root.SelectSingleNode("Name[@type='string']") -or
    !$root.SelectSingleNode("CommandGroups[@type='array']")) { throw 'Expected a FoxVox profile with a name and command groups.' }

if ($SoundDirectory) {
    $directory = Get-Item -LiteralPath $SoundDirectory
    if (!$directory.PSIsContainer) { throw 'Choose a sound directory.' }
    $changed = $false
    foreach ($field in 'AliasSettings/Complete','AliasSettings/Failed','AliasSettings/Ready','NewAliasCommand/SoundFile','SpellCommand/SoundFile') {
        $node = $root.SelectSingleNode($field)
        if (!$node -or $node.GetAttribute('type') -ne 'string' -or [IO.Path]::GetExtension($node.InnerText) -ne '.wav') { continue }
        $name = [IO.Path]::GetFileName($node.InnerText)
        $path = Join-Path $directory.FullName $name
        if (![IO.File]::Exists($path)) { throw "Missing feedback sound for ${field}: $name" }
        if ($node.InnerText -ne $path) { $node.InnerText = $path; $changed = $true }
    }
    if ($changed) {
        $stream = [IO.MemoryStream]::new()
        try {
            $writer = [Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonWriter($stream, $utf8, $false)
            try { $document.DocumentElement.WriteTo($writer) } finally { $writer.Dispose() }
            $json = $stream.ToArray()
            $fileBytes = $null
        } finally { $stream.Dispose() }
    }
}

if (!$fileBytes) { $fileBytes = New-CompressedProfile $json }
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
$temp = Join-Path ([IO.Path]::GetDirectoryName($target)) ([IO.Path]::GetRandomFileName())
try {
    [IO.File]::WriteAllBytes($temp, $fileBytes)
    try { [IO.File]::Move($temp, $target) } catch [IO.IOException] {
        if (![IO.File]::Exists($target)) { throw }
        if ((Get-FileHash -LiteralPath $temp).Hash -ne (Get-FileHash -LiteralPath $target).Hash) {
            throw 'A different profile already exists at the destination. Choose a new .fvx filename.'
        }
    }
} finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
Write-Output $target
