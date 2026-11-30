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
