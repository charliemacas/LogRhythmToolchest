<#
.SYNOPSIS
    Builds LogRhythmOutcomesNavigator.ps1, the single-file script, from the sources in src.

.DESCRIPTION
    The single file holds the script, its two helper files and its assets (the MITRE ATT&CK data, the HTML report page
    and the logo, compressed), so it can be copied onto a Platform Manager by copy and paste alone. Run this after
    changing anything in src, or after Tools\Update-AttackData.ps1.

    To keep the file paste-sized, technique and group descriptions are shortened to about 300 characters (each links to
    the full page on attack.mitre.org) and the logo is scaled down.
#>
[CmdletBinding()]
param([string]$OutFile = '')

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root 'src'
if (-not $OutFile) { $OutFile = Join-Path $root 'LogRhythmOutcomesNavigator.ps1' }
. (Join-Path $src 'LrCommon.ps1')

function Get-ShortText([string]$Text, [int]$Limit = 300) {
    if ($Text.Length -le $Limit) { return $Text }
    $cut = $Text.Substring(0, $Limit)
    $space = $cut.LastIndexOf(' ')
    if ($space -gt 0) { $cut = $cut.Substring(0, $space) }
    return $cut.TrimEnd(' ', ',', ';', '.') + '...'
}

function ConvertTo-EmbeddedBlock([string]$Name, [byte[]]$Bytes) {
    $out = New-Object IO.MemoryStream
    $gzip = New-Object IO.Compression.GZipStream($out, [IO.Compression.CompressionLevel]::Optimal)
    $gzip.Write($Bytes, 0, $Bytes.Length)
    $gzip.Dispose()
    $text = [Convert]::ToBase64String($out.ToArray())
    $lines = for ($i = 0; $i -lt $text.Length; $i += 120) { $text.Substring($i, [math]::Min(120, $text.Length - $i)) }
    return "`$script:EmbeddedAssets['$Name'] = @'`n" + ($lines -join "`n") + "`n'@`n"
}

# ATT&CK data with shortened descriptions
$attack = ConvertFrom-JsonText (Read-TextFile (Join-Path $src 'assets\attack_data.json'))
foreach ($t in $attack['techniques']) { $t['desc'] = Get-ShortText ([string]$t['desc']) }
foreach ($g in $attack['groups']) { $g['description'] = Get-ShortText ([string]$g['description']) }
$attackBytes = $script:Utf8NoBom.GetBytes((ConvertTo-JsonText $attack))

# Logo scaled to 96 pixels wide
Add-Type -AssemblyName System.Drawing
$logo = [Drawing.Image]::FromFile((Join-Path $src 'assets\logo_mark.png'))
$height = [int][math]::Round(96 * $logo.Height / $logo.Width)
$small = New-Object Drawing.Bitmap 96, $height
$graphics = [Drawing.Graphics]::FromImage($small)
$graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$graphics.DrawImage($logo, 0, 0, 96, $height)
$graphics.Dispose()
$logo.Dispose()
$png = New-Object IO.MemoryStream
$small.Save($png, [Drawing.Imaging.ImageFormat]::Png)
$small.Dispose()

$payload = "# Data used by the report, compressed so the script stays one file: the MITRE ATT&CK dataset, the HTML report page and a logo.`n" +
    "# It is decoded in memory and is not executed. The script's code continues after this block.`n" +
    "`$script:EmbeddedAssets = @{}`n" +
    (ConvertTo-EmbeddedBlock 'attack_data.json' $attackBytes) +
    (ConvertTo-EmbeddedBlock 'report_template.html' ([IO.File]::ReadAllBytes((Join-Path $src 'assets\report_template.html')))) +
    (ConvertTo-EmbeddedBlock 'logo_mark.png' $png.ToArray())

$endMark = '# END OF SCRIPT'
$check = "# A partial paste would otherwise run part of the script`n" +
    "if (-not `$MyInvocation.MyCommand.ScriptBlock.ToString().TrimEnd().EndsWith('$endMark')) {`n" +
    "    Write-Host '[ERROR] This script is incomplete, so the paste was probably cut short. Copy the whole file again.' -ForegroundColor Red`n" +
    "    exit 1`n}`n"

$normalise = { param($path) (Read-TextFile $path).Replace("`r`n", "`n") }
$main = & $normalise (Join-Path $src 'LogRhythmOutcomesNavigator.ps1')
$includes = ". (Join-Path `$PSScriptRoot 'LrCommon.ps1')`n. (Join-Path `$PSScriptRoot 'LrWordReport.ps1')`n"
if (-not $main.Contains($includes)) { throw 'The include lines were not found in src\LogRhythmOutcomesNavigator.ps1.' }
$body = $check + "`n" + $payload + "`n" + (& $normalise (Join-Path $src 'LrCommon.ps1')) + "`n" + (& $normalise (Join-Path $src 'LrWordReport.ps1')) + "`n"
$out = $main.Replace($includes, $body).TrimEnd() + "`n`n$endMark`n"

$bad = [regex]::Match($out, '[^\x00-\x7F]')
if ($bad.Success) { throw "Non-ASCII character at offset $($bad.Index); the single file must be ASCII so any paste keeps it intact." }
[IO.File]::WriteAllText($OutFile, $out.Replace("`n", "`r`n"), [Text.Encoding]::ASCII)
$size = (Get-Item $OutFile).Length
Write-Host ("Built {0}: {1:N0} bytes, {2:N0} lines" -f $OutFile, $size, ($out.Split("`n").Count)) -ForegroundColor Green
