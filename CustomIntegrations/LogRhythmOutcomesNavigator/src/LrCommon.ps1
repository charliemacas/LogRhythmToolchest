# Helpers shared by the LogRhythm MITRE report scripts. Windows PowerShell 5.1, no modules needed.

Add-Type -AssemblyName System.Web.Extensions
$script:JsonSerializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$script:JsonSerializer.MaxJsonLength = [int]::MaxValue
$script:JsonSerializer.RecursionLimit = 200
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function ConvertFrom-JsonText([string]$Text) { return $script:JsonSerializer.DeserializeObject($Text) }

function Write-JsonValue($Value, [System.Text.StringBuilder]$Sb) {
    if ($null -eq $Value) { [void]$Sb.Append('null'); return }
    if ($Value -is [System.Management.Automation.PSObject] -and $Value.PSObject.BaseObject -isnot [System.Management.Automation.PSCustomObject]) {
        $Value = $Value.PSObject.BaseObject
    }
    if ($Value -is [string] -or $Value -is [char]) {
        # The serializer also escapes < > & ', so the text is safe to embed inside an HTML <script> block
        [void]$Sb.Append($script:JsonSerializer.Serialize([string]$Value)); return
    }
    if ($Value -is [bool]) { [void]$Sb.Append($(if ($Value) { 'true' } else { 'false' })); return }
    if ($Value -is [datetime]) { [void]$Sb.Append('"' + $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + '"'); return }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
        [void]$Sb.Append(([IFormattable]$Value).ToString($null, [Globalization.CultureInfo]::InvariantCulture)); return
    }
    if ($Value -is [System.Collections.IDictionary]) {
        [void]$Sb.Append('{')
        $first = $true
        foreach ($k in $Value.Keys) {
            if (-not $first) { [void]$Sb.Append(',') }
            $first = $false
            [void]$Sb.Append($script:JsonSerializer.Serialize([string]$k)).Append(':')
            Write-JsonValue $Value[$k] $Sb
        }
        [void]$Sb.Append('}')
        return
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        [void]$Sb.Append('[')
        $first = $true
        foreach ($item in $Value) {
            if (-not $first) { [void]$Sb.Append(',') }
            $first = $false
            Write-JsonValue $item $Sb
        }
        [void]$Sb.Append(']')
        return
    }
    if ($Value -is [System.Management.Automation.PSCustomObject] -or $Value -is [System.Management.Automation.PSObject]) {
        [void]$Sb.Append('{')
        $first = $true
        foreach ($p in $Value.PSObject.Properties) {
            if (-not $first) { [void]$Sb.Append(',') }
            $first = $false
            [void]$Sb.Append($script:JsonSerializer.Serialize([string]$p.Name)).Append(':')
            Write-JsonValue $p.Value $Sb
        }
        [void]$Sb.Append('}')
        return
    }
    [void]$Sb.Append($script:JsonSerializer.Serialize([string]$Value))
}

function ConvertTo-JsonText($Value) {
    $sb = New-Object System.Text.StringBuilder (1MB)
    Write-JsonValue $Value $sb
    return $sb.ToString()
}

# Assets come from the data embedded in the single-file script, or otherwise from the assets folder
function Get-AssetBytes([string]$Name) {
    if ($script:EmbeddedAssets -and $script:EmbeddedAssets.ContainsKey($Name)) {
        try {
            $in = New-Object IO.MemoryStream (, [Convert]::FromBase64String($script:EmbeddedAssets[$Name]))
            $gzip = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
            $out = New-Object IO.MemoryStream
            $gzip.CopyTo($out)
            return , $out.ToArray()
        }
        catch { throw "The data embedded in this script is damaged ($Name), so the paste may have changed it. Copy the whole file again." }
    }
    return , [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot "assets\$Name"))
}
function Get-AssetText([string]$Name) { return [Text.Encoding]::UTF8.GetString((Get-AssetBytes $Name)) }

function Read-TextFile([string]$Path) { return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) }
function Write-TextFile([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom) }

# SOC metrics formatting, shared by the Word briefing and the email
function Format-SocDuration($Seconds) {
    if ($null -eq $Seconds) { return '-' }
    $ts = [TimeSpan]::FromSeconds([math]::Round([double]$Seconds))
    $hms = '{0:00}:{1:00}:{2:00}' -f $ts.Hours, $ts.Minutes, $ts.Seconds
    if ($ts.Days -ge 1) { return "$($ts.Days)d $hms" }
    return $hms
}
function Format-SocShortDuration([double]$Seconds) {
    $ts = [TimeSpan]::FromSeconds([math]::Round([math]::Abs($Seconds)))
    if ($ts.TotalDays -ge 1) { return '{0}d {1}h' -f $ts.Days, $ts.Hours }
    if ($ts.TotalHours -ge 1) { return '{0}h {1:00}m' -f $ts.Hours, $ts.Minutes }
    if ($ts.TotalMinutes -ge 1) { return '{0}m {1:00}s' -f $ts.Minutes, $ts.Seconds }
    return '{0}s' -f $ts.Seconds
}
function Format-SocCount($N) {
    if ($null -eq $N) { return '-' }
    $n = [double]$N
    if ($n -ge 1e9) { return '{0:0.0} bn' -f ($n / 1e9) }
    if ($n -ge 1e6) { return '{0:0.0} M' -f ($n / 1e6) }
    if ($n -ge 1e5) { return '{0:0} k' -f ($n / 1e3) }
    return '{0:N0}' -f $n
}
# Change on the previous period of the same length. good: $true better, $false worse, $null no change, no data or neither
function Get-SocDelta($Cur, $Prev, [string]$Period, [switch]$Duration, [switch]$LowerIsBetter) {
    if ($null -eq $Cur -or $null -eq $Prev) { return @{ text = "no figure for the previous $Period"; good = $null } }
    $c = [double]$Cur
    $p = [double]$Prev
    if ($Duration) {
        $d = $c - $p
        if ([math]::Abs($d) -lt 1) { return @{ text = "same as the previous $Period"; good = $null } }
        $text = "$(if ($d -gt 0) { 'up' } else { 'down' }) $(Format-SocShortDuration $d) on the previous $Period"
    }
    else {
        if ($p -eq 0) {
            if ($c -eq 0) { return @{ text = "same as the previous $Period"; good = $null } }
            return @{ text = "none in the previous $Period"; good = $null }
        }
        $d = [math]::Round(($c - $p) / $p * 100)
        if ($d -eq 0) { return @{ text = "same as the previous $Period"; good = $null } }
        $text = "$(if ($d -gt 0) { 'up' } else { 'down' }) $([math]::Abs($d))% on the previous $Period"
    }
    $good = if ($LowerIsBetter) { $d -lt 0 } else { $null }
    return @{ text = $text; good = $good }
}
