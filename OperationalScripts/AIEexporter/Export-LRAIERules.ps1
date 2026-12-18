<#
.SYNOPSIS
    Exports LogRhythm AI Engine (AIE) rules from the EMDB to CSV, decoding the stored rule logic.

.DESCRIPTION
    Pure PowerShell - no SqlServer module, no LogRhythm assemblies, no external tools.
    Uses System.Data.SqlClient for the query and System.IO.Compression for decoding.

    Produces, in -OutputFolder (customer-facing, default):
      AIERules_Summary.html          searchable report, laid out like the Client Console "Rule Block Summary"
      AIERules_Summary_Enabled.csv   enabled rules: ID, name, status, group, description, readable rule logic
      AIERules_Summary_All.csv       same, every rule incl. disabled / retired
    With -Detailed (technical), additionally:
      AIERules_Detailed_All.csv / _Enabled.csv   every EMDB column + decoded JSON
      RuleLogic\<ID>_<Name>.json     full decoded logic per rule
      AIERule_Schema.csv, FieldEnum_Usage.csv

    "Enabled" = not retired (RecordStatus=1) and Enabled on at least one AI Engine (AIERuleToEngine).
    Group By / threshold field names are read from the LogRhythm console DLL that defines FieldEnum
    (metadata only). If it is not on this server, point -LogRhythmPath at a folder that has it, or
    supply names with -FieldMapFile.

    The logic column is not documented by LogRhythm, so the script discovers it: every
    blob / large-text column on dbo.AIERule is run through a decoder that detects and
    unwraps, in any combination: Base64, GZip, zlib, raw Deflate, .NET BinaryFormatter
    (byte[] and string payloads are extracted without deserialising - safe, no types
    needed), UTF-8 / UTF-16 text and XML. Run with -Probe first to see what was found.

.PARAMETER SqlServer
    EMDB SQL instance. Default: localhost (run on the Platform Manager).

.PARAMETER Credential
    SQL authentication (e.g. LogRhythmAdmin). Omit to use Windows integrated auth.

.PARAMETER LogicColumn
    Force the column(s) treated as rule logic instead of auto-detecting.

.PARAMETER EnabledColumn / EnabledValue
    Override how "enabled" is read if your EMDB version uses a different column.

.PARAMETER IgnoreEngineAssignment
    Don't require a rule to be assigned to an AIE engine to count as enabled/active.

.PARAMETER FieldMapFile
    CSV with columns Id,Name mapping LogRhythm FieldEnum numbers (group-by, threshold, unique-value and
    join fields) to names. Start from the FieldEnum_Usage.csv that every run writes; fill in Name.

.PARAMETER Detailed
    Also write the technical CSVs (all EMDB columns + decoded JSON) and per-rule JSON files.

.PARAMETER MaxValues
    Max values listed per filter in the customer view before "... (+N more)". 0 = no limit. Default 10.

.PARAMETER LogRhythmPath
    Folder(s) searched for the LogRhythm DLL that defines the field names. Default: Program Files\LogRhythm.

.PARAMETER Probe
    Print the schema and the detected encoding for a few rules, then stop. No files written.

.EXAMPLE
    .\Export-LRAIERules.ps1 -Probe
.EXAMPLE
    .\Export-LRAIERules.ps1 -OutputFolder D:\Exports
.EXAMPLE
    .\Export-LRAIERules.ps1 -SqlServer PM01 -Credential (Get-Credential LogRhythmAdmin)

.NOTES
    Read-only: the script only runs SELECT statements. Works on Windows PowerShell 5.1 and PowerShell 7.
#>
[CmdletBinding()]
param(
    [string]$SqlServer = 'localhost',
    [string]$Database = 'LogRhythmEMDB',
    [pscredential]$Credential,
    [string]$OutputFolder = (Join-Path (Get-Location) ("AIERuleExport_{0:yyyyMMdd_HHmmss}" -f (Get-Date))),
    [string[]]$LogicColumn,
    [string]$EnabledColumn,
    [string]$EnabledValue = '1',
    [switch]$IgnoreEngineAssignment,
    [switch]$NoLogicFiles,
    [int]$MaxCellLength = 32000,
    [string]$FieldMapFile,
    [string[]]$LogRhythmPath = @('C:\Program Files\LogRhythm', 'C:\Program Files (x86)\LogRhythm'),
    [int]$MaxValues = 10,
    [switch]$Detailed,
    [switch]$Probe,
    [int]$ProbeCount = 3
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue

#region ---------- SQL helpers ----------
function New-EmdbConnection {
    $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $b['Data Source']             = $SqlServer
    $b['Initial Catalog']         = $Database
    $b['Application Name']        = 'Export-LRAIERules'
    $b['TrustServerCertificate']  = $true
    $b['Connect Timeout']         = 30
    if ($Credential) {
        $b['User ID']  = $Credential.UserName
        $b['Password'] = $Credential.GetNetworkCredential().Password
    } else {
        $b['Integrated Security'] = $true
    }
    $c = New-Object System.Data.SqlClient.SqlConnection $b.ConnectionString
    $c.Open()
    $c
}

function Invoke-EmdbQuery {
    param([System.Data.SqlClient.SqlConnection]$Connection, [string]$Query)
    $cmd = $Connection.CreateCommand()
    $cmd.CommandText = $Query
    $cmd.CommandTimeout = 300
    $da = New-Object System.Data.SqlClient.SqlDataAdapter $cmd
    $dt = New-Object System.Data.DataTable
    [void]$da.Fill($dt)
    , $dt
}

function Get-TableColumns {
    param($Connection, [string]$Table)
    $q = @"
SELECT c.name AS ColumnName, t.name AS DataType, c.max_length AS MaxLength, c.column_id AS Ordinal
FROM sys.columns c
JOIN sys.types  t ON t.user_type_id = c.user_type_id
WHERE c.object_id = OBJECT_ID(N'dbo.$Table')
ORDER BY c.column_id
"@
    $dt = Invoke-EmdbQuery $Connection $q
    @($dt.Rows | ForEach-Object {
        [pscustomobject]@{ Table = $Table; ColumnName = $_.ColumnName; DataType = $_.DataType; MaxLength = [int]$_.MaxLength }
    })
}
#endregion

#region ---------- MS-NRBF (BinaryFormatter) reader - parses records, never deserialises ----------
function Read-NrbfPrimitive {
    param([int]$Type)
    $r = $script:nrR
    switch ($Type) {
        1  { return $r.ReadBoolean() }
        2  { return $r.ReadByte() }
        3  { return [string]$r.ReadChar() }
        5  { return $r.ReadString() }            # Decimal is written as a string
        6  { return $r.ReadDouble() }
        7  { return $r.ReadInt16() }
        8  { return $r.ReadInt32() }
        9  { return $r.ReadInt64() }
        10 { return $r.ReadSByte() }
        11 { return $r.ReadSingle() }
        12 { return ([TimeSpan]::FromTicks($r.ReadInt64())).ToString() }
        13 {
            $ticks = $r.ReadInt64() -band 0x3FFFFFFFFFFFFFFF
            if ($ticks -le [DateTime]::MaxValue.Ticks) { return (New-Object DateTime $ticks).ToString('yyyy-MM-dd HH:mm:ss') }
            return $ticks
        }
        14 { return $r.ReadUInt16() }
        15 { return $r.ReadUInt32() }
        16 { return $r.ReadUInt64() }
        17 { return $null }
        18 { return $r.ReadString() }
        default { throw "Unsupported primitive type $Type at offset $($r.BaseStream.Position)" }
    }
}

function Read-NrbfClassInfo {
    $r = $script:nrR
    $id = $r.ReadInt32(); $name = $r.ReadString(); $n = $r.ReadInt32()
    $members = @(); for ($i = 0; $i -lt $n; $i++) { $members += $r.ReadString() }
    @{ Id = $id; Name = $name; Members = $members }
}

function Read-NrbfMemberTypeInfo {
    param([int]$Count)
    $r = $script:nrR
    $bt = @(); for ($i = 0; $i -lt $Count; $i++) { $bt += [int]$r.ReadByte() }
    $extra = @()
    foreach ($t in $bt) {
        switch ($t) {
            0 { $extra += [int]$r.ReadByte() }                       # Primitive
            3 { $extra += $r.ReadString() }                          # SystemClass
            4 { $extra += $r.ReadString(); [void]$r.ReadInt32() }    # Class + libraryId
            7 { $extra += [int]$r.ReadByte() }                       # PrimitiveArray
            default { $extra += $null }
        }
    }
    @{ Types = $bt; Extra = $extra }
}

function Read-NrbfClassValues {
    param($ClassInfo, $TypeInfo, [int]$ObjectId)
    $obj = [ordered]@{ '$type' = $ClassInfo.Name }
    $script:nrObjs[$ObjectId] = $obj
    for ($i = 0; $i -lt $ClassInfo.Members.Count; $i++) {
        if ($TypeInfo -and $TypeInfo.Types[$i] -eq 0) {
            $v = Read-NrbfPrimitive $TypeInfo.Extra[$i]
        } else {
            $v = Read-NrbfRecord
        }
        $obj[$ClassInfo.Members[$i]] = $v
    }
    $obj
}

function Read-NrbfElements {
    param([int]$Count, [int]$PrimitiveType = -1)
    $items = New-Object System.Collections.Generic.List[object]
    if ($PrimitiveType -ge 0) {
        if ($PrimitiveType -eq 2) { return , $script:nrR.ReadBytes($Count) }
        for ($i = 0; $i -lt $Count; $i++) { $items.Add((Read-NrbfPrimitive $PrimitiveType)) }
        return , $items.ToArray()
    }
    while ($items.Count -lt $Count) {
        $v = Read-NrbfRecord
        if ($v -is [hashtable] -and $v.ContainsKey('__nulls')) { for ($k = 0; $k -lt $v.__nulls; $k++) { $items.Add($null) } }
        else { $items.Add($v) }
    }
    , $items.ToArray()
}

function Read-NrbfRecord {
    $r = $script:nrR
    while ($true) {
        $rt = [int]$r.ReadByte()
        switch ($rt) {
            0  { $script:nrRoot = $r.ReadInt32(); [void]$r.ReadInt32(); [void]$r.ReadInt32(); [void]$r.ReadInt32(); continue }
            12 { $lid = $r.ReadInt32(); $script:nrLibs[$lid] = $r.ReadString(); continue }   # BinaryLibrary - precedes the real record
        }
        if ($rt -eq 0 -or $rt -eq 12) { continue }
        switch ($rt) {
            1 {
                $id = $r.ReadInt32(); $meta = $script:nrMeta[$r.ReadInt32()]
                return Read-NrbfClassValues $meta.CI $meta.TI $id
            }
            { $_ -in 2, 3, 4, 5 } {
                $ci = Read-NrbfClassInfo
                $ti = $null
                if ($rt -eq 4 -or $rt -eq 5) { $ti = Read-NrbfMemberTypeInfo $ci.Members.Count }
                if ($rt -eq 3 -or $rt -eq 5) {   # libraryId - remember which assembly each type lives in
                    $lib = $r.ReadInt32()
                    if ($script:nrLibs.ContainsKey($lib)) { $script:SeenTypes[$ci.Name] = $script:nrLibs[$lib] }
                }
                $script:nrMeta[$ci.Id] = @{ CI = $ci; TI = $ti }
                return Read-NrbfClassValues $ci $ti $ci.Id
            }
            6 { $id = $r.ReadInt32(); $s = $r.ReadString(); $script:nrObjs[$id] = $s; return $s }
            7 {
                $id = $r.ReadInt32(); $at = [int]$r.ReadByte(); $rank = $r.ReadInt32()
                $total = 1; for ($i = 0; $i -lt $rank; $i++) { $total *= $r.ReadInt32() }
                if ($at -in 3, 4, 5) { for ($i = 0; $i -lt $rank; $i++) { [void]$r.ReadInt32() } }
                $bt = [int]$r.ReadByte(); $prim = -1
                switch ($bt) { 0 { $prim = [int]$r.ReadByte() } 3 { [void]$r.ReadString() } 4 { [void]$r.ReadString(); [void]$r.ReadInt32() } 7 { [void]$r.ReadByte() } }
                $arr = @{ '__array' = (Read-NrbfElements $total $prim) }
                $script:nrObjs[$id] = $arr; return $arr
            }
            8  { return Read-NrbfPrimitive ([int]$r.ReadByte()) }
            9  { return @{ '__ref' = $r.ReadInt32() } }
            10 { return $null }
            11 { return @{ '__end' = $true } }
            13 { return @{ '__nulls' = [int]$r.ReadByte() } }
            14 { return @{ '__nulls' = $r.ReadInt32() } }
            15 {
                $id = $r.ReadInt32(); $len = $r.ReadInt32(); $pt = [int]$r.ReadByte()
                $arr = @{ '__array' = (Read-NrbfElements $len $pt) }
                $script:nrObjs[$id] = $arr; return $arr
            }
            { $_ -in 16, 17 } {
                $id = $r.ReadInt32(); $len = $r.ReadInt32()
                $arr = @{ '__array' = (Read-NrbfElements $len) }
                $script:nrObjs[$id] = $arr; return $arr
            }
            default { throw "Unsupported NRBF record type $rt at offset $($r.BaseStream.Position - 1)" }
        }
    }
}

function Get-NrbfShortType {
    param([string]$Name)
    if (-not $Name) { return '' }
    $n = $Name -replace ',\s*[^\[\],]+,\s*Version=[^\]]+', '' -replace '\[\[', '<' -replace '\]\]', '>' -replace '\],\[', ', '
    $n = $n -replace '`\d+', '' -replace '(?<![\w])(System\.Collections\.Generic\.|System\.Collections\.|System\.)', ''
    ($n -split '<')[0].Split('.')[-1] + $(if ($n -match '<') { '<' + (($n.Substring($n.IndexOf('<') + 1) -split ',\s*' | ForEach-Object { $_.Split('.')[-1] }) -join ', ') } else { '' })
}

function Convert-NrbfNode {
    param($Node, [System.Collections.Generic.HashSet[int]]$Path, [int]$Depth = 0)
    if ($Depth -gt 80) { return '(max depth)' }
    if ($null -eq $Node) { return $null }
    if ($Node -is [hashtable] -and $Node.ContainsKey('__ref')) {
        $id = $Node.__ref
        if (-not $script:nrObjs.ContainsKey($id)) { return "(unresolved ref #$id)" }
        if ($Path.Contains($id)) { return "(cycle ref #$id)" }
        [void]$Path.Add($id)
        try { return Convert-NrbfNode $script:nrObjs[$id] $Path ($Depth + 1) } finally { [void]$Path.Remove($id) }
    }
    if ($Node -is [hashtable] -and $Node.ContainsKey('__array')) {
        $a = $Node.__array
        if ($a -is [byte[]]) {
            $nested = Read-LRContainer $a 'Nested'
            if ($nested -and (Test-NrbfHeader $nested[0].Payload)) {
                $vals = @(foreach ($it in $nested) { , (ConvertFrom-Nrbf $it.Payload -AsObject) })
                if ($vals.Count -eq 1) { return $vals[0] } else { return , $vals }
            }
            $dayTime = ConvertFrom-LRDayTime $a
            if ($dayTime) { return $dayTime }
            if ($a.Length -ge 16) {
                $inner = ConvertFrom-AIEBytes $a 'embedded' 3
                if ($inner.Format -match '(Xml|Json)$') {
                    if ($inner.Format -match 'Json$') { try { return (ConvertFrom-Json $inner.Text) } catch { } }
                    return $inner.Text
                }
            }
            return [Convert]::ToBase64String($a)
        }
        return , @($a | ForEach-Object { Convert-NrbfNode $_ $Path ($Depth + 1) })
    }
    if ($Node -is [System.Collections.Specialized.OrderedDictionary]) {
        $type = [string]$Node['$type']
        $short = Get-NrbfShortType $type
        # Well-known framework shapes -> natural values
        if ($type -match '^System\.Collections\.Generic\.List`1' -and $Node.Contains('_items')) {
            $items = Convert-NrbfNode $Node['_items'] $Path ($Depth + 1)
            $size = [int]$Node['_size']
            if ($size -le 0) { return , @() }
            return , @($items[0..($size - 1)])
        }
        if ($type -match '^System\.Collections\.Generic\.(Dictionary|SortedDictionary)`2' -and $Node.Contains('KeyValuePairs')) {
            $d = [ordered]@{}
            $kvs = Convert-NrbfNode $Node['KeyValuePairs'] $Path ($Depth + 1)
            foreach ($kv in $kvs) { if ($kv) { $d[[string]$kv['key']] = $kv['value'] } }
            return $d
        }
        if ($type -eq 'System.Collections.Hashtable' -and $Node.Contains('Keys')) {
            $k = Convert-NrbfNode $Node['Keys'] $Path ($Depth + 1); $v = Convert-NrbfNode $Node['Values'] $Path ($Depth + 1)
            $d = [ordered]@{}; for ($i = 0; $i -lt $k.Count; $i++) { $d[[string]$k[$i]] = $v[$i] }
            return $d
        }
        if ($type -eq 'System.Guid') {
            $g = New-Object Guid ([int]$Node['_a']), ([int16]$Node['_b']), ([int16]$Node['_c']), ([byte]$Node['_d']), ([byte]$Node['_e']), ([byte]$Node['_f']), ([byte]$Node['_g']), ([byte]$Node['_h']), ([byte]$Node['_i']), ([byte]$Node['_j']), ([byte]$Node['_k'])
            return $g.ToString()
        }
        if ($Node.Count -eq 2 -and $Node.Contains('value__')) { return '{0}({1})' -f $short, $Node['value__'] }   # enum
        if ($type -match '^System\.Nullable`1') { return Convert-NrbfNode $Node['value'] $Path ($Depth + 1) }
        if ($type -match '^System\.Collections\.Generic\.HashSet`1') {
            if (-not $Node.Contains('Elements')) { return , @() }
            $elems = Convert-NrbfNode $Node['Elements'] $Path ($Depth + 1)
            return , @($elems | Where-Object { $null -ne $_ })
        }
        if ($type -match '^System\.Collections\.Generic\.(Dictionary|SortedDictionary)`2' -and -not $Node.Contains('KeyValuePairs')) { return [ordered]@{} }
        if ($type -match 'EqualityComparer|Comparer`|^System\.Collections\.(Comparer|CaseInsensitive)') { return $null }
        $o = [ordered]@{ '_type' = $short }
        foreach ($k in $Node.Keys) {
            if ($k -eq '$type') { continue }
            if ($k -in 'Comparer', 'HashCodeProvider') { continue }
            $clean = $k -replace '^<(.+)>k__BackingField$', '$1' -replace '^.*\+', ''
            $o[$clean] = Convert-NrbfNode $Node[$k] $Path ($Depth + 1)
        }
        return $o
    }
    if ($Node -is [hashtable] -and $Node.ContainsKey('__end')) { return $null }
    $Node
}

function ConvertFrom-Nrbf {
    <# Returns the object graph of a BinaryFormatter stream as JSON. Pure record parsing. #>
    param([byte[]]$Bytes, [int]$Offset = 0, [switch]$AsObject)
    $ms = New-Object System.IO.MemoryStream (, $Bytes)
    [void]$ms.Seek($Offset, 'Begin')
    if (-not (Test-Path variable:script:SeenTypes)) { $script:SeenTypes = @{} }
    $saved = if (Test-Path variable:script:nrR) { @($script:nrR, $script:nrObjs, $script:nrMeta, $script:nrRoot, $script:nrLibs) } else { $null }
    $script:nrR = New-Object System.IO.BinaryReader ($ms, [System.Text.Encoding]::UTF8)
    $script:nrObjs = @{}; $script:nrMeta = @{}; $script:nrRoot = $null; $script:nrLibs = @{}
    try {
        do { $rec = Read-NrbfRecord } until ($rec -is [hashtable] -and $rec.ContainsKey('__end'))
        if (-not $script:nrObjs.ContainsKey($script:nrRoot)) { throw "root object #$($script:nrRoot) not found" }
        $rootObj = $script:nrObjs[$script:nrRoot]
        $objs = $script:nrObjs
        $tree = Convert-NrbfNode $rootObj (New-Object 'System.Collections.Generic.HashSet[int]')
        if ($AsObject) { , $tree } else { ConvertTo-Json -InputObject $tree -Depth 100 }
    } finally {
        $script:nrR.Dispose(); $ms.Dispose()
        if ($saved) { $script:nrR, $script:nrObjs, $script:nrMeta, $script:nrRoot, $script:nrLibs = $saved }
    }
}
#endregion

#region ---------- LogRhythm containers ----------
function Read-LRContainer {
    <# LogRhythm wraps BinaryFormatter streams in a small container:
         Rule (AIERule.RuleBlocks): int32 count, then per block: int32 blockType | byte flag | int32 length | stream
         Nested (filters etc.):     int32 count, then per item:  int32 length | stream
       Returns the items only if the layout consumes the buffer exactly. #>
    param([byte[]]$Bytes, [ValidateSet('Rule', 'Nested')][string]$Layout)
    if ($null -eq $Bytes -or $Bytes.Length -lt 8) { return $null }
    $count = [BitConverter]::ToInt32($Bytes, 0)
    if ($count -lt 1 -or $count -gt 64) { return $null }
    $pos = 4; $items = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $count; $i++) {
        $type = $null; $flag = $null
        if ($Layout -eq 'Rule') {
            if ($pos + 9 -gt $Bytes.Length) { return $null }
            $type = [BitConverter]::ToInt32($Bytes, $pos); $flag = $Bytes[$pos + 4]; $pos += 5
        }
        if ($pos + 4 -gt $Bytes.Length) { return $null }
        $len = [BitConverter]::ToInt32($Bytes, $pos); $pos += 4
        if ($len -lt 0 -or $pos + $len -gt $Bytes.Length) { return $null }
        $payload = New-Object byte[] $len
        [Array]::Copy($Bytes, $pos, $payload, 0, $len); $pos += $len
        $items.Add([pscustomobject]@{ Type = $type; Flag = $flag; Payload = $payload })
    }
    if ($pos -ne $Bytes.Length) { return $null }
    , $items.ToArray()
}

function ConvertFrom-LRDayTime {
    <# Day & Time filter: container of entries [byte kind][int64 start ticks][int64 end ticks][string TimeZoneInfo].
       Ticks count from 01/01/0001 (a Monday) and are stored in UTC; the console shows them shifted into the
       rule's time zone (base offset, field 2 of the serialised TimeZoneInfo). #>
    param([byte[]]$Bytes)
    $items = Read-LRContainer $Bytes 'Nested'
    if (-not $items) { return $null }
    $tz = $null; $offMin = 0; $wins = @()
    $limit = [TimeSpan]::FromDays(15).Ticks
    $week = [TimeSpan]::FromDays(7).Ticks; $day = [TimeSpan]::FromDays(1).Ticks
    $days = 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
    foreach ($it in $items) {
        $p = $it.Payload
        if ($p.Length -lt 19) { return $null }
        $st = [BitConverter]::ToInt64($p, 1); $en = [BitConverter]::ToInt64($p, 9)
        if ($st -lt 0 -or $en -lt 0 -or $st -gt $limit -or $en -gt $limit) { return $null }
        $pos = 17; $len = Read-7BitInt $p ([ref]$pos)
        if ($len -lt 0 -or ($pos + $len) -ne $p.Length) { return $null }
        $tzs = [System.Text.Encoding]::UTF8.GetString($p, $pos, $len)
        if (-not $tz) {
            $f = $tzs -split ';'
            $tz = $f[0]
            if ($f.Count -gt 1) { [void][int]::TryParse($f[1], [ref]$offMin) }
        }
        $shift = [long]$offMin * [TimeSpan]::TicksPerMinute
        $fmt = {
            param([long]$t)
            $t = (($t + $shift) % $week + $week) % $week
            $ts = [TimeSpan]::FromTicks($t % $day)
            '{0} {1}:{2:00}' -f $days[[int][Math]::Floor($t / $day)], $ts.Hours, $ts.Minutes
        }
        $sortKey = (((($st + $shift) % $week + $week) % $week) + $day) % $week   # Sunday first, as the console lists them
        $wins += , @($sortKey, ('{0} To {1}' -f (& $fmt $st), (& $fmt $en)))
    }
    [ordered]@{ '_type' = 'DayAndTimeFilter'; TimeZone = $tz; UtcOffsetMinutes = $offMin; Windows = @($wins | Sort-Object { $_[0] } | ForEach-Object { $_[1] }) }
}

function Test-NrbfHeader { param([byte[]]$B) $B.Length -gt 17 -and $B[0] -eq 0 -and $B[1] -eq 1 -and $B[5] -eq 0xFF -and $B[8] -eq 0xFF }

function ConvertFrom-LRRuleBlocks {
    param([byte[]]$Bytes)
    $items = Read-LRContainer $Bytes 'Rule'
    if (-not $items) { return $null }
    $blocks = @()
    $n = 0
    foreach ($it in $items) {
        $n++
        $o = [ordered]@{ BlockNumber = $n; BlockTypeCode = $it.Type }
        if (Test-NrbfHeader $it.Payload) {
            $tree = ConvertFrom-Nrbf $it.Payload -AsObject
            if ($tree -is [System.Collections.IDictionary]) { foreach ($k in $tree.Keys) { $o[$k] = $tree[$k] } } else { $o['Value'] = $tree }
        } else {
            $d = ConvertFrom-AIEBytes $it.Payload 'block' 3
            $o['Format'] = $d.Format; $o['Value'] = $d.Text
        }
        $blocks += , $o
    }
    [ordered]@{ '_type' = 'AIERuleBlocks'; BlockCount = $n; Blocks = $blocks }
}

function Get-LRFilterText {
    <# Flattens decoded MsgFilter / FieldFilter objects to "Field = v1, v2" strings #>
    param($Node, [System.Collections.Generic.List[string]]$Out)
    if ($null -eq $Node) { return }
    if ($Node -is [System.Collections.IDictionary]) {
        if ($Node['_type'] -eq 'FieldFilter') {
            $vals = New-Object System.Collections.Generic.List[string]
            foreach ($src in @($Node['FiltersHashSet'], $Node['FilterItems'])) {
                $elems = if ($src -is [System.Collections.IDictionary] -and $src.Contains('Elements')) { $src['Elements'] } else { $src }
                foreach ($v in @($elems)) {
                    if ($v -is [System.Collections.IDictionary]) {
                        $t = if ([string]$v['DisplayValue']) { [string]$v['DisplayValue'] } elseif ([string]$v['Name']) { [string]$v['Name'] } else { [string]$v['Value'] }
                        if ($t) { $vals.Add($t) }
                    } elseif ($null -ne $v -and [string]$v) { $vals.Add([string]$v) }
                }
            }
            $name = if ([string]$Node['Name']) { [string]$Node['Name'] } else { [string]$Node['DisplayValue'] }
            $txt = if ($vals.Count) { $vals -join ', ' } else { '(no value)' }
            $tags = @()
            if ($Node.Contains('FilterMode') -and [string]$Node['FilterMode'] -notin '', '1') { $tags += "mode $($Node['FilterMode'])" }
            if ($Node.Contains('Operator') -and [string]$Node['Operator'] -notin '', '1') { $tags += "op $($Node['Operator'])" }
            if ($tags) { $txt += ' [' + ($tags -join ', ') + ']' }
            $Out.Add(('{0} = {1}' -f $name, $txt))
            return
        }
        foreach ($k in @($Node.Keys)) { Get-LRFilterText $Node[$k] $Out }
    } elseif ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [string]) {
        foreach ($x in $Node) { Get-LRFilterText $x $Out }
    }
}

function Get-LRRuleSummary {
    param($Rule)
    $parts = foreach ($b in $Rule.Blocks) {
        $type = ([string]$b['_type']) -replace 'RuleBlock$', ''
        if ($b.Contains('intNOTMode') -and [string]$b['intNOTMode'] -notin '', '0' -and $type -notmatch 'Not') { $type = "NOT $type" }
        $seg = New-Object System.Collections.Generic.List[string]
        foreach ($k in @($b.Keys)) {
            if ($k -notmatch '^hshFilter_(.+)$') { continue }
            $v = $b[$k]
            if ($v -is [System.Collections.IDictionary] -and $v['_type'] -eq 'DayAndTimeFilter') {
                $seg.Add(('When ({0}): {1}' -f $v['TimeZone'], (@($v['Windows']) -join ', ')))
                continue
            }
            $label = switch ($Matches[1]) { 'MsgFilters' { 'Primary' } 'MsgFiltersIn' { 'Include' } 'MsgFiltersOut' { 'Exclude' } default { $Matches[1] } }
            $f = New-Object System.Collections.Generic.List[string]
            Get-LRFilterText $v $f
            if ($f.Count) { $seg.Add(('{0}: {1}' -f $label, ($f -join ' AND '))) }
        }
        if ($b['hshGroupByFields'] -is [System.Collections.IDictionary] -and $b['hshGroupByFields'].Count) {
            $seg.Add('GroupBy: ' + ((@($b['hshGroupByFields'].Keys) | Where-Object { $_ -ne '_type' }) -join ', '))
        }
        if ($b['hshThresholds'] -is [System.Collections.IDictionary]) {
            foreach ($t in $b['hshThresholds'].Values) { if ($t -is [System.Collections.IDictionary]) { $seg.Add(('Threshold: FieldEnum({0}) >= {1}' -f $t['intField'], $t['dblValue'])) } }
        }
        if ($b['hshUniqueValues'] -is [System.Collections.IDictionary]) {
            foreach ($u in $b['hshUniqueValues'].Values) { if ($u -is [System.Collections.IDictionary]) { $seg.Add(('Unique: FieldEnum({0}) count >= {1}' -f $u['intField'], $u['intCount'])) } }
        }
        if ($b['BlockCriteria'] -is [System.Collections.IDictionary]) {
            $critArgs = New-Object System.Collections.Generic.List[string]
            $stack = New-Object System.Collections.Stack; $stack.Push($b['BlockCriteria'])
            while ($stack.Count) {
                $x = $stack.Pop()
                if ($x -is [System.Collections.IDictionary]) {
                    if ($x['_type'] -eq 'AIEFieldArg') { $critArgs.Add([string]$x['AIEFieldName']) }
                    elseif ($x['_type'] -eq 'AIECompareArg') { $critArgs.Add("op$($x['CompareOp'])") }
                    else { $vs = @($x.Values); [array]::Reverse($vs); foreach ($y in $vs) { $stack.Push($y) } }
                } elseif ($x -is [System.Collections.IEnumerable] -and $x -isnot [string]) { $vs = @($x); [array]::Reverse($vs); foreach ($y in $vs) { $stack.Push($y) } }
            }
            if ($critArgs.Count) { $seg.Add('Criteria: ' + ($critArgs -join ' ')) }
        }
        if ($b['oSchedule'] -is [System.Collections.IDictionary] -and $b['oSchedule']['tspFrequency']) { $seg.Add("Every=$($b['oSchedule']['tspFrequency'])") }
        $rel = $b['oRuleBlockRelationship']
        if ($rel -is [System.Collections.IDictionary]) {
            if ([int]$b['BlockNumber'] -gt 1) {
                $joins = @($rel['lstFieldRelationships']) | Where-Object { $_ -is [System.Collections.IDictionary] } | ForEach-Object {
                    $op = if ([string]$_['intFieldOperator'] -in '', '0') { '=' } else { " op$($_['intFieldOperator']) " }
                    'FieldEnum({0}){1}FieldEnum({2})' -f $_['intRuleBlockA_Field'], $op, $_['intRuleBlockB_Field'] }
                if ($joins) { $seg.Add('Join prev: ' + ($joins -join ', ')) }
            }
            if ($rel['tspDuration']) {
                $w = "Window=$($rel['tspDuration'])"
                if ($rel['tspDurationOffset'] -and $rel['tspDurationOffset'] -ne '00:00:00') { $w += " (offset $($rel['tspDurationOffset']))" }
                $seg.Add($w)
            }
        }
        'B{0} {1} [{2}]' -f $b['BlockNumber'], $type, ($seg -join '; ')
    }
    $text = ($parts -join ' || ') -replace '\s*\r?\n\s*', ' '
    foreach ($m in [regex]::Matches($text, 'FieldEnum\((\d+)\)')) { $script:FieldUse[$m.Groups[1].Value] = 1 + [int]$script:FieldUse[$m.Groups[1].Value] }
    if ($script:FieldMap.Count) {
        $text = [regex]::Replace($text, 'FieldEnum\((\d+)\)', { param($m) if ($script:FieldMap.ContainsKey($m.Groups[1].Value)) { $script:FieldMap[$m.Groups[1].Value] } else { $m.Value } })
    }
    $text
}
#endregion

#region ---------- Field names (FieldEnum) ----------
$script:LRFieldAliases = @{
    # LogRhythm schema names -> Client Console labels (only where they differ)
    'Login' = 'User (Origin)'; 'Account' = 'User (Impacted)'; 'LoginOrAccount' = 'User (Origin or Impacted)'
    'SIP' = 'IP Address (Origin)'; 'DIP' = 'IP Address (Impacted)'; 'SName' = 'HostName (Origin)'; 'DName' = 'HostName (Impacted)'
    'SPort' = 'TCP/UDP Port (Origin)'; 'DPort' = 'TCP/UDP Port (Impacted)'; 'SMAC' = 'MAC Address (Origin)'; 'DMAC' = 'MAC Address (Impacted)'
    'Process' = 'Process Name'; 'ParentProcess' = 'Parent Process Name'; 'VendorMsgID' = 'Vendor Message ID'; 'VMID' = 'Vendor Message ID'
    'MsgClass' = 'Classification'; 'CommonEvent' = 'Common Event'; 'Entity' = 'Log Source Entity'; 'MsgSource' = 'Log Source'
    'MsgSourceType' = 'Log Source Type'; 'MPERule' = 'MPE Rule Name'; 'Domain' = 'Domain Impacted'; 'DomainOrigin' = 'Domain Origin'
}

function ConvertTo-LRFieldLabel {
    param([string]$Name)
    if ($script:LRFieldAliases.ContainsKey($Name)) { return $script:LRFieldAliases[$Name] }
    $t = $Name -replace '_', ' '
    $t = $t -creplace '([a-z0-9])([A-Z])', '$1 $2' -creplace '([A-Z]+)([A-Z][a-z])', '$1 $2'
    $t = $t -replace '\s+(Origin|Impacted)$', ' ($1)'
    $t.Trim()
}

function Resolve-LRFieldEnumNames {
    <# Group-by / threshold / unique / join fields are stored as numbers from LogRhythm's FieldEnum.
       The serialised blobs record which assembly that enum lives in; this finds that DLL in the
       LogRhythm install folders and reads the enum's names from its metadata (nothing is executed). #>
    param([string[]]$SearchRoots)
    $map = @{}
    if (-not (Test-Path variable:script:SeenTypes)) { return $map }
    $typeName = @($script:SeenTypes.Keys | Where-Object { $_ -match '(^|\.)FieldEnum$' }) | Select-Object -First 1
    if (-not $typeName) { Write-Verbose 'No FieldEnum type seen in the rule blobs.'; return $map }
    $asmName = ($script:SeenTypes[$typeName] -split ',')[0].Trim()
    $dlls = @()
    foreach ($root in $SearchRoots) {
        if (-not $root -or -not (Test-Path $root)) { continue }
        $dlls += @(Get-ChildItem -Path $root -Recurse -Filter "$asmName.dll" -ErrorAction SilentlyContinue)
    }
    if (-not $dlls) {
        Write-Warning "Field names: '$asmName.dll' (defines $typeName) not found under $($SearchRoots -join '; '). Group By fields will show as numbers - use -LogRhythmPath or -FieldMapFile."
        return $map
    }
    $reader = {
        param($Path, $TypeName)
        # Returns field rows, or rows with an Error property. Tries metadata-only load first
        # (works for 32-bit-only assemblies and without dependencies), then normal loads.
        $errors = @()
        $t = $null
        $loaders = @(
            @{ N = 'ReflectionOnlyLoadFrom'; S = {
                [AppDomain]::CurrentDomain.add_ReflectionOnlyAssemblyResolve({ param($s, $e) try { [System.Reflection.Assembly]::ReflectionOnlyLoad($e.Name) } catch { $null } })
                [System.Reflection.Assembly]::ReflectionOnlyLoadFrom($Path) } },
            @{ N = 'LoadFile'; S = { [System.Reflection.Assembly]::LoadFile($Path) } },
            @{ N = 'Load(bytes)'; S = { [System.Reflection.Assembly]::Load([System.IO.File]::ReadAllBytes($Path)) } }
        )
        foreach ($l in $loaders) {
            try {
                $asm = & $l.S
                $t = $asm.GetType($TypeName, $false)
                if (-not $t) {
                    # nested or differently-cased: search the exported types
                    $types = try { $asm.GetTypes() } catch [System.Reflection.ReflectionTypeLoadException] { $_.Exception.Types | Where-Object { $_ } }
                    $t = $types | Where-Object { $_.FullName -eq $TypeName -or $_.FullName -replace '\+', '.' -eq $TypeName } | Select-Object -First 1
                }
                if ($t) { break }
                $errors += "$($l.N): type not found"
            } catch {
                $errors += "$($l.N): $($_.Exception.GetBaseException().Message)"
            }
        }
        if (-not $t) { return [pscustomobject]@{ Error = ($errors -join ' | ') } }
        foreach ($f in $t.GetFields([System.Reflection.BindingFlags]'Public,Static')) {
            $desc = $null
            try {
                foreach ($ca in $f.GetCustomAttributesData()) {
                    if ($ca.Constructor.DeclaringType.Name -in 'DescriptionAttribute', 'DisplayNameAttribute' -and $ca.ConstructorArguments.Count) { $desc = [string]$ca.ConstructorArguments[0].Value }
                }
            } catch { }
            $val = try { $f.GetRawConstantValue() } catch { $f.GetValue($null) }
            [pscustomobject]@{ Id = [string][long]$val; Name = $f.Name; Description = $desc; Error = $null }
        }
    }
    $lastError = $null
    foreach ($dll in $dlls) {
        Write-Host "Field names: reading $typeName from $($dll.FullName)"
        $rows = $null
        try {
            # Separate process so the DLL is not left loaded / locked in this session
            $job = Start-Job -ScriptBlock $reader -ArgumentList $dll.FullName, $typeName
            $rows = $job | Wait-Job -Timeout 120 | Receive-Job -ErrorAction SilentlyContinue -ErrorVariable jobErr
            if (-not $rows -and $jobErr) { $lastError = "job: $($jobErr[0])" }
            $job | Remove-Job -Force -ErrorAction SilentlyContinue
        } catch { $lastError = "job: $($_.Exception.Message)" }
        if (-not @($rows | Where-Object { $_ -and -not $_.Error }).Count) {
            # In-process as a fallback (e.g. jobs blocked by policy)
            try { $rows = & $reader $dll.FullName $typeName } catch { $lastError = "inline: $($_.Exception.Message)" }
        }
        foreach ($r in @($rows)) {
            if (-not $r) { continue }
            if ($r.Error) { $lastError = $r.Error; continue }
            $map[[string]$r.Id] = $(if ($r.Description) { $r.Description } else { ConvertTo-LRFieldLabel $r.Name })
        }
        if ($map.Count) { break }
    }
    if (-not $map.Count -and $lastError) { Write-Warning "Field names: could not read $typeName - $lastError" }
    if ($map.Count) { Write-Host "Field names: $($map.Count) loaded" }
    $map
}

function Get-LRFieldName {
    param($Id)
    $k = [string]$Id
    if ($script:FieldMap.ContainsKey($k)) { return $script:FieldMap[$k] }
    "Field $k"
}
#endregion

#region ---------- Customer-facing rule summary (Rule Block Summary style) ----------
function Get-LRFieldFilterList {
    param($Node, [System.Collections.Generic.List[object]]$Out)
    if ($null -eq $Node) { return }
    if ($Node -is [System.Collections.IDictionary]) {
        if ($Node['_type'] -eq 'FieldFilter') {
            $vals = New-Object System.Collections.Generic.List[string]
            foreach ($src in @($Node['FiltersHashSet'], $Node['FilterItems'])) {
                $elems = if ($src -is [System.Collections.IDictionary] -and $src.Contains('Elements')) { $src['Elements'] } else { $src }
                foreach ($v in @($elems)) {
                    if ($v -is [System.Collections.IDictionary]) {
                        $t = if ([string]$v['DisplayValue']) { [string]$v['DisplayValue'] } elseif ([string]$v['Name']) { [string]$v['Name'] } else { [string]$v['Value'] }
                        if ($t) { $vals.Add(($t -replace '\s*\r?\n\s*', ' ')) }
                    } elseif ($null -ne $v -and [string]$v) { $vals.Add([string]$v) }
                }
            }
            $name = if ([string]$Node['Name']) { [string]$Node['Name'] } else { [string]$Node['DisplayValue'] }
            $Out.Add([pscustomobject]@{ Field = $name; Not = ([string]$Node['FilterMode'] -eq '2'); Values = $vals.ToArray() })
            return
        }
        foreach ($k in @($Node.Keys)) { Get-LRFieldFilterList $Node[$k] $Out }
    } elseif ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [string]) {
        foreach ($x in $Node) { Get-LRFieldFilterList $x $Out }
    }
}

function Format-LRFilterLines {
    param($Node, [int]$MaxValues)
    $list = New-Object System.Collections.Generic.List[object]
    Get-LRFieldFilterList $Node $list
    foreach ($f in $list) {
        $vals = @($f.Values)
        $txt = if ($vals.Count -eq 0) { '(empty)' }
               elseif ($MaxValues -gt 0 -and $vals.Count -gt $MaxValues) { (($vals[0..($MaxValues - 1)]) -join ', ') + " ... (+$($vals.Count - $MaxValues) more)" }
               else { $vals -join ', ' }
        '{0} {1} : {2}' -f $f.Field, $(if ($f.Not) { 'Is Not' } else { 'Is' }), $txt
    }
}

function Get-LRBlockTypeLabel {
    param([string]$Type)
    $t = $Type -replace 'RuleBlock$', ''
    switch ($t) {
        'LogObserved'            { 'Log Observed' }
        'LogNotObservedCompound' { 'Log Not Observed Compound' }
        'LogNotObservedScheduled' { 'Log Not Observed Scheduled' }
        'ThresholdObserved'      { 'Threshold Observed' }
        'UniqueValuesObserved'   { 'Unique Values Observed' }
        default                  { ConvertTo-LRFieldLabel $t }
    }
}

function Get-LRReadableRule {
    <# Returns blocks with the same sections as the Rule Block Summary panel in the Client Console #>
    param($Rule, [int]$MaxValues = 10)
    foreach ($b in $Rule.Blocks) {
        $title = Get-LRBlockTypeLabel ([string]$b['_type'])
        if ([string]$b['intNOTMode'] -notin '', '0' -and $title -notmatch 'Not') { $title += ' (Not Observed)' }
        $sec = New-Object System.Collections.Generic.List[object]
        $add = { param($h, $lines) $l = @($lines | Where-Object { $_ }); if ($l.Count) { $sec.Add([pscustomobject]@{ Header = $h; Lines = $l }) } }

        & $add 'Primary Criteria' (Format-LRFilterLines $b['hshFilter_MsgFilters'] $MaxValues)
        & $add 'Include Filters'  (Format-LRFilterLines $b['hshFilter_MsgFiltersIn'] $MaxValues)
        & $add 'Exclude Filters'  (Format-LRFilterLines $b['hshFilter_MsgFiltersOut'] $MaxValues)

        $dt = $b['hshFilter_DayAndTime']
        if ($dt -is [System.Collections.IDictionary] -and $dt['_type'] -eq 'DayAndTimeFilter') {
            $h = 'Day and Time Criteria'
            if ($dt['TimeZone']) { $h += " ($($dt['TimeZone']))" }
            & $add $h @($dt['Windows'])
        }

        $ls = @(Format-LRFilterLines $b['hshFilter_LogSources'] $MaxValues) + @(Format-LRFilterLines $b['hshFilter_LogSourceLists'] $MaxValues)
        if (-not ($ls | Where-Object { $_ })) {
            $raw = @($b['hshFilter_LogSources'], $b['hshFilter_LogSourceLists']) | Where-Object { $_ -and [string]$_ -ne '' }
            $ls = if ($raw) { @('Specific log sources (see detailed export)') } else { @('All Log Sources') }
        }
        & $add 'Log Sources' $ls

        if ($b['hshGroupByFields'] -is [System.Collections.IDictionary] -and $b['hshGroupByFields'].Count) {
            & $add 'Group By' @(@($b['hshGroupByFields'].Keys) | Where-Object { $_ -ne '_type' } | ForEach-Object { if ($_ -match '\((\d+)\)$') { Get-LRFieldName $Matches[1] } else { $_ } })
        }

        $rel = $b['oRuleBlockRelationship']
        $dur = if ($rel -is [System.Collections.IDictionary]) { [string]$rel['tspDuration'] } else { '' }
        if ($b['hshThresholds'] -is [System.Collections.IDictionary]) {
            & $add 'Threshold' @($b['hshThresholds'].Values | Where-Object { $_ -is [System.Collections.IDictionary] } | ForEach-Object {
                '{0} >= {1}{2}' -f (Get-LRFieldName $_['intField']), $_['dblValue'], $(if ($dur) { " within $dur" } else { '' }) })
        }
        if ($b['hshUniqueValues'] -is [System.Collections.IDictionary]) {
            & $add 'Unique Values' @($b['hshUniqueValues'].Values | Where-Object { $_ -is [System.Collections.IDictionary] } | ForEach-Object {
                '{0} : {1} or more distinct values{2}' -f (Get-LRFieldName $_['intField']), $_['intCount'], $(if ($dur) { " within $dur" } else { '' }) })
        }
        if ($b['BlockCriteria'] -is [System.Collections.IDictionary]) {
            $crit = New-Object System.Collections.Generic.List[string]
            $stack = New-Object System.Collections.Stack; $stack.Push($b['BlockCriteria'])
            while ($stack.Count) {
                $x = $stack.Pop()
                if ($x -is [System.Collections.IDictionary]) {
                    if ($x['_type'] -eq 'AIEFieldArg') { $crit.Add(([string]$x['UIFieldName'] -replace '^live:', '')) }
                    elseif ($x['_type'] -eq 'AIECompareArg') { $crit.Add(("[compare op {0}]" -f $x['CompareOp'])) }
                    else { $vs = @($x.Values); [array]::Reverse($vs); foreach ($y in $vs) { $stack.Push($y) } }
                } elseif ($x -is [System.Collections.IEnumerable] -and $x -isnot [string]) { $vs = @($x); [array]::Reverse($vs); foreach ($y in $vs) { $stack.Push($y) } }
            }
            & $add 'Statistical Criteria' @($crit -join ' ')
            if ($b['oSchedule'] -is [System.Collections.IDictionary] -and $b['oSchedule']['tspFrequency']) { & $add 'Schedule' @("Evaluated every $($b['oSchedule']['tspFrequency'])") }
        }
        if ([int]$b['BlockNumber'] -gt 1 -and $rel -is [System.Collections.IDictionary]) {
            $lines = @()
            $joins = @($rel['lstFieldRelationships']) | Where-Object { $_ -is [System.Collections.IDictionary] }
            foreach ($j in $joins) { $lines += ('Block {0} {1} = Block {2} {3}' -f ([int]$b['BlockNumber'] - 1), (Get-LRFieldName $j['intRuleBlockA_Field']), $b['BlockNumber'], (Get-LRFieldName $j['intRuleBlockB_Field'])) }
            if ($dur) { $lines += "Occurs within $dur of Block $([int]$b['BlockNumber'] - 1)" }
            & $add 'Relationship' $lines
        }
        [pscustomobject]@{ Number = [int]$b['BlockNumber']; Title = $title; Sections = $sec.ToArray() }
    }
}

function Format-LRReadableText {
    param($Blocks)
    $multi = @($Blocks).Count -gt 1
    $out = foreach ($blk in $Blocks) {
        $head = if ($multi) { "Block $($blk.Number): $($blk.Title)" } else { $blk.Title }
        $head
        foreach ($s in $blk.Sections) {
            "  $($s.Header):"
            foreach ($l in $s.Lines) { "      $l" }
        }
    }
    $out -join "`r`n"
}

function Export-LRRuleHtml {
    param($Items, [string]$Path, [string]$Title)
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $sb = New-Object System.Text.StringBuilder
    $enabled = @($Items | Where-Object { $_.Status -eq 'Enabled' }).Count
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>$(& $enc $Title)</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;margin:0;background:#f3f5f8;color:#1d2733}
header{background:#1d2733;color:#fff;padding:18px 28px}header h1{margin:0;font-size:20px}header p{margin:4px 0 0;color:#b8c2cf;font-size:13px}
.bar{position:sticky;top:0;background:#fff;border-bottom:1px solid #d9dee5;padding:10px 28px;display:flex;gap:16px;align-items:center;z-index:2}
.bar input[type=search]{flex:1;max-width:520px;padding:7px 10px;border:1px solid #c3cad3;border-radius:4px;font-size:14px}
.bar label{font-size:13px}.count{font-size:13px;color:#5b6775;margin-left:auto}
main{padding:18px 28px;max-width:1100px}
.rule{background:#fff;border:1px solid #d9dee5;border-radius:6px;margin:0 0 14px;padding:14px 18px;break-inside:avoid}
.rule h2{font-size:15px;margin:0 0 4px}.meta{font-size:12px;color:#5b6775;margin-bottom:6px}
.badge{display:inline-block;font-size:11px;padding:1px 7px;border-radius:9px;margin-right:6px;font-weight:600}
.Enabled{background:#dff3e4;color:#1d6b35}.Disabled{background:#f1f1f1;color:#666}.Retired{background:#fbe3e3;color:#9a2b2b}
.desc{font-size:13px;margin:4px 0 8px;white-space:pre-wrap}
.blocks{display:flex;flex-wrap:wrap;gap:12px}
.block{flex:1 1 320px;border:1px solid #b9d3ea;border-top:4px solid #2a7fc1;border-radius:4px;padding:8px 12px;background:#fbfdff}
.block h3{font-size:13px;margin:0 0 6px}
.sec{margin:6px 0 0}.sec b{display:block;font-size:12px;border-bottom:1px solid #c9d6e3;margin-bottom:2px}
.sec div{font-size:12px;padding-left:10px;word-break:break-word}
.hidden{display:none}
@media print{.bar{display:none}body{background:#fff}.rule{border-color:#bbb}}
</style></head><body>
<header><h1>$(& $enc $Title)</h1><p>$($Items.Count) rules ($enabled enabled) &middot; generated $(Get-Date -Format 'yyyy-MM-dd HH:mm')</p></header>
<div class="bar"><input type="search" id="q" placeholder="Search rules, fields, values..."><label><input type="checkbox" id="all"> Show disabled / retired</label><span class="count" id="c"></span></div>
<main id="list">
"@)
    foreach ($it in $Items) {
        $hide = if ($it.Status -ne 'Enabled') { ' hidden' } else { '' }
        [void]$sb.Append("<section class=""rule$hide"" data-s=""$($it.Status)""><h2>$(& $enc $it.RuleName)</h2>")
        [void]$sb.Append("<div class=""meta""><span class=""badge $($it.Status)"">$($it.Status)</span>ID $($it.RuleID)")
        if ($it.RuleGroup) { [void]$sb.Append(" &middot; $(& $enc $it.RuleGroup)") }
        [void]$sb.Append('</div>')
        if ($it.Description) { [void]$sb.Append("<div class=""desc"">$(& $enc $it.Description)</div>") }
        [void]$sb.Append('<div class="blocks">')
        $multi = @($it.Blocks).Count -gt 1
        foreach ($blk in $it.Blocks) {
            $t = if ($multi) { "Block $($blk.Number): $($blk.Title)" } else { $blk.Title }
            [void]$sb.Append("<div class=""block""><h3>$(& $enc $t)</h3>")
            foreach ($s in $blk.Sections) {
                [void]$sb.Append("<div class=""sec""><b>$(& $enc $s.Header)</b>")
                foreach ($l in $s.Lines) { [void]$sb.Append("<div>$(& $enc $l)</div>") }
                [void]$sb.Append('</div>')
            }
            [void]$sb.Append('</div>')
        }
        if (-not @($it.Blocks).Count) { [void]$sb.Append('<div class="block"><h3>Rule logic could not be decoded</h3></div>') }
        [void]$sb.Append('</div></section>')
    }
    [void]$sb.Append(@"
</main>
<script>
var q=document.getElementById('q'),all=document.getElementById('all'),c=document.getElementById('c'),rules=[].slice.call(document.querySelectorAll('.rule'));
rules.forEach(function(r){r._t=r.textContent.toLowerCase();});
function f(){var w=q.value.toLowerCase().split(/\s+/).filter(Boolean),n=0;rules.forEach(function(r){var ok=(all.checked||r.getAttribute('data-s')==='Enabled')&&w.every(function(x){return r._t.indexOf(x)>=0;});r.classList.toggle('hidden',!ok);if(ok)n++;});c.textContent=n+' shown';}
q.addEventListener('input',f);all.addEventListener('change',f);f();
</script></body></html>
"@)
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding $false))
}
#endregion

#region ---------- Decoder ----------
function Test-MostlyPrintable {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $false }
    $sample = if ($Text.Length -gt 4000) { $Text.Substring(0, 4000) } else { $Text }
    $bad = 0
    foreach ($ch in $sample.ToCharArray()) {
        $i = [int]$ch
        if (($i -lt 32 -and $i -ne 9 -and $i -ne 10 -and $i -ne 13) -or $i -eq 0xFFFD) { $bad++ }
    }
    ($bad / $sample.Length) -lt 0.05
}

function Test-LooksBase64 {
    param([string]$Text)
    $t = $Text -replace '\s', ''
    ($t.Length -ge 16) -and ($t.Length % 4 -eq 0) -and ($t -match '^[A-Za-z0-9+/]+={0,2}$')
}

function Expand-Stream {
    param([byte[]]$Bytes, [int]$Offset, [ValidateSet('GZip', 'Deflate')][string]$Kind)
    $in  = New-Object System.IO.MemoryStream (, $Bytes)
    [void]$in.Seek($Offset, 'Begin')
    $out = New-Object System.IO.MemoryStream
    try {
        $z = if ($Kind -eq 'GZip') {
            New-Object System.IO.Compression.GZipStream ($in, [System.IO.Compression.CompressionMode]::Decompress)
        } else {
            New-Object System.IO.Compression.DeflateStream ($in, [System.IO.Compression.CompressionMode]::Decompress)
        }
        $z.CopyTo($out); $z.Dispose()
        , $out.ToArray()
    } catch { $null } finally { $in.Dispose(); $out.Dispose() }
}

function Read-7BitInt {
    # .NET BinaryWriter length prefix
    param([byte[]]$B, [ref]$Pos)
    $result = 0; $shift = 0
    for ($n = 0; $n -lt 5; $n++) {
        if ($Pos.Value -ge $B.Length) { return -1 }
        $byte = [int]$B[$Pos.Value]; $Pos.Value++
        $result = $result -bor (($byte -band 0x7F) -shl $shift)
        if (($byte -band 0x80) -eq 0) { return $result }
        $shift += 7
    }
    -1
}

function Get-BinaryFormatterPayload {
    <# Scans a BinaryFormatter stream for BinaryObjectString (0x06) and byte[] (0x0F, type 2)
       records. Does NOT deserialise - no LogRhythm types required, no code execution risk. #>
    param([byte[]]$B)
    $strings = New-Object System.Collections.Generic.List[string]
    $arrays  = New-Object System.Collections.Generic.List[object]
    $i = 0
    while ($i -lt $B.Length - 6) {
        $rec = $B[$i]
        if ($rec -eq 0x06) {
            $p = $i + 5
            $len = Read-7BitInt $B ([ref]$p)
            if ($len -gt 0 -and ($p + $len) -le $B.Length) {
                $s = [System.Text.Encoding]::UTF8.GetString($B, $p, $len)
                if (Test-MostlyPrintable $s) { $strings.Add($s); $i = $p + $len; continue }
            }
        }
        elseif ($rec -eq 0x0F -and ($i + 10) -lt $B.Length -and $B[$i + 9] -eq 0x02) {
            $len = [BitConverter]::ToInt32($B, $i + 5)
            $start = $i + 10
            if ($len -gt 0 -and ($start + $len) -le $B.Length) {
                $arr = New-Object byte[] $len
                [Array]::Copy($B, $start, $arr, 0, $len)
                $arrays.Add($arr); $i = $start + $len; continue
            }
        }
        $i++
    }
    [pscustomobject]@{ Strings = $strings; ByteArrays = $arrays }
}

function ConvertFrom-AIEBytes {
    param([byte[]]$Bytes, [string]$Chain = '', [int]$Depth = 0)
    $fail = { param($why) [pscustomobject]@{ Format = ($Chain + $why); Text = $null } }
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return & $fail 'Empty' }
    if ($Depth -gt 6) { return & $fail 'MaxDepth' }
    $pfx = if ($Chain) { "$Chain>" } else { '' }

    # GZip
    if ($Bytes.Length -gt 2 -and $Bytes[0] -eq 0x1F -and $Bytes[1] -eq 0x8B) {
        $x = Expand-Stream $Bytes 0 'GZip'
        if ($x) { return ConvertFrom-AIEBytes $x "${pfx}GZip" ($Depth + 1) }
    }
    # zlib (78 01 / 78 5E / 78 9C / 78 DA)
    if ($Bytes.Length -gt 2 -and $Bytes[0] -eq 0x78 -and (@(0x01, 0x5E, 0x9C, 0xDA) -contains $Bytes[1])) {
        $x = Expand-Stream $Bytes 2 'Deflate'
        if ($x) { return ConvertFrom-AIEBytes $x "${pfx}Zlib" ($Depth + 1) }
    }
    # LogRhythm rule container (all blocks)
    if ($Depth -eq 0) {
        try {
            $rule = ConvertFrom-LRRuleBlocks $Bytes
            if ($rule) {
                return [pscustomobject]@{ Format = "${pfx}LRRule(blocks=$($rule.BlockCount))>NRBF>Json"; Text = (ConvertTo-Json -InputObject $rule -Depth 100); Tree = $rule }
            }
        } catch {
            Write-Verbose "LR rule container parse failed: $($_.Exception.Message)"
        }
    }
    # LogRhythm wrapper, single payload (fallback): int32 | int32 | byte | int32 length | payload
    $lrLen = if ($Bytes.Length -gt 13) { [BitConverter]::ToInt32($Bytes, 9) } else { -1 }
    if ($lrLen -gt 0 -and $lrLen -le ($Bytes.Length - 13) -and [BitConverter]::ToInt32($Bytes, 0) -in 1..16) {
        $payload = New-Object byte[] $lrLen
        [Array]::Copy($Bytes, 13, $payload, 0, $payload.Length)
        $tag = 'LRBlob(v{0},n{1},f{2}{3})' -f [BitConverter]::ToInt32($Bytes, 0), [BitConverter]::ToInt32($Bytes, 4), $Bytes[8], $(if ($lrLen -lt $Bytes.Length - 13) { ",+$($Bytes.Length - 13 - $lrLen) trailing" } else { '' })
        $r = ConvertFrom-AIEBytes $payload "$pfx$tag" ($Depth + 1)
        if ($r.Text -or $Bytes[8] -eq 0) { return $r }
        $x = Expand-Stream $payload 0 'Deflate'
        if ($x) { return ConvertFrom-AIEBytes $x "$pfx$tag>Deflate" ($Depth + 1) }
        return $r
    }
    # .NET BinaryFormatter (SerializedStreamHeader record)
    if ($Bytes.Length -gt 17 -and $Bytes[0] -eq 0x00 -and $Bytes[1] -eq 0x01 -and $Bytes[5] -eq 0xFF -and $Bytes[8] -eq 0xFF) {
        try {
            return [pscustomobject]@{ Format = "${pfx}NRBF>Json"; Text = (ConvertFrom-Nrbf $Bytes) }
        } catch {
            $nrbfError = $_.Exception.Message
            Write-Verbose "NRBF parse failed: $nrbfError"
        }
        $bf = Get-BinaryFormatterPayload $Bytes
        foreach ($arr in $bf.ByteArrays) {
            $r = ConvertFrom-AIEBytes $arr "${pfx}BinaryFormatter[byte[]]" ($Depth + 1)
            if ($r.Text) { return $r }
        }
        # Prefer an XML / base64 string payload; otherwise return all strings
        foreach ($s in ($bf.Strings | Sort-Object Length -Descending)) {
            $r = ConvertFrom-AIEString $s "${pfx}BinaryFormatter[string]" ($Depth + 1)
            if ($r.Format -match 'Xml|Json|GZip|Zlib|Deflate') { return $r }
        }
        if ($bf.Strings.Count) {
            return [pscustomobject]@{ Format = "${pfx}BinaryFormatter[strings only; parse error: $nrbfError]"; Text = ($bf.Strings -join "`r`n") }
        }
    }
    # UTF-16 text
    if ($Bytes.Length -gt 3 -and (($Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) -or ($Bytes[1] -eq 0x00 -and $Bytes[3] -eq 0x00 -and $Bytes[0] -ne 0x00))) {
        $t = [System.Text.Encoding]::Unicode.GetString($Bytes).TrimStart([char]0xFEFF)
        if (Test-MostlyPrintable $t) { return ConvertFrom-AIEString $t "${pfx}UTF16" ($Depth + 1) }
    }
    # UTF-8 text
    $u = [System.Text.Encoding]::UTF8.GetString($Bytes).TrimStart([char]0xFEFF)
    if (Test-MostlyPrintable $u) { return ConvertFrom-AIEString $u "${pfx}UTF8" ($Depth + 1) }
    # Raw deflate (no header) as a last resort
    $x = Expand-Stream $Bytes 0 'Deflate'
    if ($x -and $x.Length -gt 0) {
        $r = ConvertFrom-AIEBytes $x "${pfx}Deflate" ($Depth + 1)
        if ($r.Text) { return $r }
    }
    # Compressed stream embedded part-way in (e.g. after a custom header)
    for ($i = 1; $i -lt [Math]::Min($Bytes.Length - 2, 512); $i++) {
        if ($Bytes[$i] -eq 0x1F -and $Bytes[$i + 1] -eq 0x8B -and $Bytes[$i + 2] -eq 0x08) {
            $x = Expand-Stream $Bytes $i 'GZip'
            if ($x) { return ConvertFrom-AIEBytes $x "${pfx}GZip@$i" ($Depth + 1) }
        }
    }
    # BinaryFormatter stream starting part-way in (different / longer wrapper)
    $bfSig = [byte[]](0x00, 0x01, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
    for ($i = 1; $i -lt [Math]::Min($Bytes.Length - 17, 512); $i++) {
        if ($Bytes[$i] -ne 0x00 -or $Bytes[$i + 1] -ne 0x01 -or $Bytes[$i + 5] -ne 0xFF) { continue }
        $hit = $true; for ($k = 0; $k -lt 17; $k++) { if ($Bytes[$i + $k] -ne $bfSig[$k]) { $hit = $false; break } }
        if (-not $hit) { continue }
        try { return [pscustomobject]@{ Format = "${pfx}NRBF@$i>Json"; Text = (ConvertFrom-Nrbf $Bytes $i) } }
        catch { return [pscustomobject]@{ Format = "${pfx}NRBF@$i(parse error: $($_.Exception.Message))"; Text = $null } }
    }
    $hex = ($Bytes[0..([Math]::Min(31, $Bytes.Length - 1))] | ForEach-Object { $_.ToString('X2') }) -join ' '
    & $fail "${pfx}Unknown($($Bytes.Length) bytes; first bytes: $hex)"
}

function ConvertFrom-AIEString {
    param([string]$Text, [string]$Chain = '', [int]$Depth = 0)
    $pfx = if ($Chain) { "$Chain>" } else { '' }
    $t = $Text.Trim([char]0, [char]0xFEFF, ' ', "`r", "`n", "`t")
    if ($t.StartsWith('<')) {
        try {
            $doc = New-Object System.Xml.XmlDocument
            $doc.LoadXml($t)
            $sw = New-Object System.IO.StringWriter
            $xs = New-Object System.Xml.XmlWriterSettings
            $xs.Indent = $true; $xs.OmitXmlDeclaration = $true
            $xw = [System.Xml.XmlWriter]::Create($sw, $xs)
            $doc.Save($xw); $xw.Dispose()
            return [pscustomobject]@{ Format = "${pfx}Xml"; Text = $sw.ToString() }
        } catch {
            return [pscustomobject]@{ Format = "${pfx}Xml(unparsed)"; Text = $t }
        }
    }
    if ($t.StartsWith('{') -or $t.StartsWith('[')) {
        return [pscustomobject]@{ Format = "${pfx}Json"; Text = $t }
    }
    if ($Depth -lt 6 -and (Test-LooksBase64 $t)) {
        try {
            $b = [Convert]::FromBase64String(($t -replace '\s', ''))
            $r = ConvertFrom-AIEBytes $b "${pfx}Base64" ($Depth + 1)
            if ($r.Text) { return $r }
        } catch { }
    }
    [pscustomobject]@{ Format = "${pfx}Text"; Text = $t }
}

function ConvertFrom-AIELogic {
    param($Value)
    if ($null -eq $Value -or $Value -is [System.DBNull]) { return [pscustomobject]@{ Format = 'Null'; Text = $null } }
    if ($Value -is [byte[]]) { return ConvertFrom-AIEBytes $Value }
    ConvertFrom-AIEString ([string]$Value)
}
#endregion

#region ---------- Helpers ----------
function Get-Col { param($Row, [string]$Name) if ($Row.Table.Columns.Contains($Name)) { $Row[$Name] } else { $null } }

function Test-Truthy {
    param($v, [string]$Match = '1')
    if ($null -eq $v -or $v -is [System.DBNull]) { return $false }
    $norm = { param($x) $t = ([string]$x).Trim(); if ($t -eq 'True') { '1' } elseif ($t -eq 'False') { '0' } else { $t } }
    (& $norm $v) -eq (& $norm $Match)
}

function Get-SafeFileName {
    param([string]$s)
    $s = $s -replace '[^\w\s\.\-]', '_' -replace '\s+', ' '
    if ($s.Length -gt 80) { $s = $s.Substring(0, 80) }
    $s.Trim()
}

function Get-FirstMatch { param([string[]]$Names, [string[]]$Patterns)
    foreach ($p in $Patterns) { $m = $Names | Where-Object { $_ -match $p } | Select-Object -First 1; if ($m) { return $m } }
    $null
}
#endregion

$script:FieldMap = @{}
$script:FieldUse = @{}
$script:FieldExample = @{}
if ($FieldMapFile) {
    foreach ($row in (Import-Csv $FieldMapFile)) { if ($row.Id -and $row.Name) { $script:FieldMap[[string]$row.Id] = $row.Name } }
    Write-Host "Field map loaded: $($script:FieldMap.Count) names"
}

# ================== Main ==================
Write-Host "Connecting to $SqlServer / $Database ..." -ForegroundColor Cyan
$conn = New-EmdbConnection
try {
    $ruleCols = Get-TableColumns $conn 'AIERule'
    if (-not $ruleCols) { throw "dbo.AIERule not found in $Database." }
    $linkCols   = Get-TableColumns $conn 'AIERuleToEngine'
    $engineCols = Get-TableColumns $conn 'AIEEngine'
    $colNames = $ruleCols.ColumnName

    # ---- Work out the key / status / logic columns ----
    $idCol   = Get-FirstMatch $colNames '^AIERuleID$', '^RuleID$', 'ID$'
    $nameCol = Get-FirstMatch $colNames '^Name$', '^RuleName$', 'Name'
    if (-not $EnabledColumn) { $EnabledColumn = Get-FirstMatch $colNames '^Enabled$', '^IsEnabled$' }
    $recStatusCol = Get-FirstMatch $colNames '^RecordStatus$'

    if ($LogicColumn) {
        $logicCols = $LogicColumn
    } else {
        $descPattern = '(?i)desc|name|details|comment|note|guid|user|reference|url|tag'
        $logicCols = @($ruleCols | Where-Object {
            ($_.DataType -in 'varbinary', 'image', 'binary', 'xml', 'text', 'ntext') -or
            ($_.DataType -in 'varchar', 'nvarchar' -and $_.MaxLength -eq -1)
        } | Where-Object { $_.ColumnName -notmatch $descPattern -or $_.DataType -in 'varbinary', 'image', 'binary', 'xml' } |
            Select-Object -ExpandProperty ColumnName)
    }

    Write-Host ("AIERule: {0} columns. ID='{1}' Name='{2}' Enabled='{3}' RecordStatus='{4}'" -f $colNames.Count, $idCol, $nameCol, $EnabledColumn, $recStatusCol)
    Write-Host ("Logic column candidate(s): {0}" -f ($(if ($logicCols) { $logicCols -join ', ' } else { '<none found>' })))
    $linkEnabledCol = if ($linkCols) { Get-FirstMatch $linkCols.ColumnName '^Enabled$', '^IsEnabled$' } else { $null }
    if (-not $EnabledColumn) {
        if ($linkEnabledCol -and -not $IgnoreEngineAssignment) { Write-Host "Enabled state: read per engine from AIERuleToEngine.$linkEnabledCol" }
        else { Write-Warning "No Enabled column found - use -EnabledColumn to override." }
    }

    # ---- Pull data ----
    $rules = Invoke-EmdbQuery $conn "SELECT * FROM dbo.AIERule"
    Write-Host ("Rules read: {0}" -f $rules.Rows.Count)

    # ---- Engine assignment ----
    $engineMap = @{}
    if ($linkCols -and -not $IgnoreEngineAssignment) {
        $engineNames = @{}
        if ($engineCols) {
            $eId   = Get-FirstMatch $engineCols.ColumnName '^AIEEngineID$', 'ID$'
            $eName = Get-FirstMatch $engineCols.ColumnName '^Name$', 'Name$'
            $eSrv  = Get-FirstMatch $engineCols.ColumnName '^AIEServerID$'
            $srvNames = @{}
            if (-not $eName -and $eSrv) {
                $srvCols = Get-TableColumns $conn 'AIEServer'
                $sId   = if ($srvCols) { Get-FirstMatch $srvCols.ColumnName '^AIEServerID$' } else { $null }
                $sName = if ($srvCols) { Get-FirstMatch $srvCols.ColumnName '^Name$', 'Name$' } else { $null }
                if ($sId -and $sName) { foreach ($x in (Invoke-EmdbQuery $conn "SELECT * FROM dbo.AIEServer").Rows) { $srvNames[[string]$x[$sId]] = [string]$x[$sName] } }
            }
            foreach ($e in (Invoke-EmdbQuery $conn "SELECT * FROM dbo.AIEEngine").Rows) {
                if (-not $eId) { continue }
                $label = if ($eName) { [string]$e[$eName] } elseif ($eSrv -and $srvNames.ContainsKey([string]$e[$eSrv])) { $srvNames[[string]$e[$eSrv]] } else { "Engine $($e[$eId])" }
                $engineNames[[string]$e[$eId]] = $label
            }
        }
        $lRule = Get-FirstMatch $linkCols.ColumnName '^AIERuleID$', 'RuleID'
        $lEng  = Get-FirstMatch $linkCols.ColumnName '^AIEEngineID$', 'EngineID'
        $lRec  = Get-FirstMatch $linkCols.ColumnName '^RecordStatus$'
        $lSusp = Get-FirstMatch $linkCols.ColumnName '^SuspendReason$'
        foreach ($l in (Invoke-EmdbQuery $conn "SELECT * FROM dbo.AIERuleToEngine").Rows) {
            if ($lRec -and -not (Test-Truthy $l[$lRec])) { continue }
            $rid = [string]$l[$lRule]
            $en  = if ($lEng -and $engineNames.ContainsKey([string]$l[$lEng])) { $engineNames[[string]$l[$lEng]] } elseif ($lEng) { "Engine $($l[$lEng])" } else { 'Engine' }
            $on  = if ($linkEnabledCol) { Test-Truthy $l[$linkEnabledCol] } else { $true }
            $susp = if ($lSusp -and -not ($l[$lSusp] -is [System.DBNull]) -and [string]$l[$lSusp] -notin '', '0') { [string]$l[$lSusp] } else { '' }
            if (-not $engineMap.ContainsKey($rid)) { $engineMap[$rid] = New-Object System.Collections.Generic.List[object] }
            $engineMap[$rid].Add([pscustomobject]@{ Name = $en; Enabled = $on; Suspend = $susp })
        }
    }

    # ---- Friendly names for Common Event / Alarm Rule ----
    $lookups = @{}
    foreach ($lk in @(@{ Col = 'CommonEventID'; Table = 'CommonEvent' }, @{ Col = 'AlarmRuleID'; Table = 'AlarmRule' })) {
        if ($colNames -notcontains $lk.Col) { continue }
        try {
            $tc = Get-TableColumns $conn $lk.Table
            if ($tc -and ($tc.ColumnName -contains $lk.Col) -and ($tc.ColumnName -contains 'Name')) {
                $m = @{}
                foreach ($x in (Invoke-EmdbQuery $conn "SELECT [$($lk.Col)], [Name] FROM dbo.[$($lk.Table)]").Rows) { $m[[string]$x[0]] = [string]$x[1] }
                $lookups[$lk.Col] = $m
            }
        } catch { Write-Verbose "Lookup $($lk.Table) skipped: $($_.Exception.Message)" }
    }

    # ---- Probe mode ----
    if ($Probe) {
        Write-Host "`n=== dbo.AIERule schema ===" -ForegroundColor Yellow
        $ruleCols | Format-Table ColumnName, DataType, MaxLength -AutoSize | Out-Host
        if ($linkCols)   { Write-Host "AIERuleToEngine: $($linkCols.ColumnName -join ', ')" }
        if ($engineCols) { Write-Host "AIEEngine:       $($engineCols.ColumnName -join ', ')" }
        $probeTrees = @()
        $sample = @($rules.Rows | Where-Object { $_[$idCol] -ge 1000000000 -and (-not $recStatusCol -or (Test-Truthy $_[$recStatusCol])) -and $engineMap.ContainsKey([string]$_[$idCol]) } | Select-Object -First $ProbeCount)
        if (-not $sample) { $sample = @($rules.Rows | Where-Object { $_[$idCol] -ge 1000000000 } | Select-Object -First $ProbeCount) }
        if (-not $sample) { $sample = @($rules.Rows | Select-Object -First $ProbeCount) }
        foreach ($r in $sample) {
            Write-Host ("`n--- Rule {0}: {1}" -f $r[$idCol], $r[$nameCol]) -ForegroundColor Yellow
            foreach ($lc in $logicCols) {
                $raw = $r[$lc]
                $len = if ($raw -is [byte[]]) { "$($raw.Length) bytes" } elseif ($raw -is [System.DBNull]) { 'NULL' } else { "$(([string]$raw).Length) chars" }
                $d = ConvertFrom-AIELogic $raw
                Write-Host ("  [{0}] {1} -> {2}" -f $lc, $len, $d.Format)
                if ($d.PSObject.Properties['Tree'] -and $d.Tree) { $probeTrees += , @(("{0}: {1}" -f $r[$idCol], $r[$nameCol]), $d.Tree) }
                if ($d.Text) { Write-Host ('  ' + ($d.Text.Substring(0, [Math]::Min(2500, $d.Text.Length)) -replace "`n", "`n  ")) -ForegroundColor DarkGray }
            }
        }
        if ($probeTrees.Count) {
            $auto = Resolve-LRFieldEnumNames $LogRhythmPath
            foreach ($k in $auto.Keys) { if (-not $script:FieldMap.ContainsKey($k)) { $script:FieldMap[$k] = $auto[$k] } }
            foreach ($pt in $probeTrees) {
                Write-Host "`n=== Customer view - $($pt[0])" -ForegroundColor Green
                Write-Host (Format-LRReadableText @(Get-LRReadableRule $pt[1] $MaxValues))
            }
        }
        Write-Host "`nProbe complete - no files written." -ForegroundColor Cyan
        return
    }

    # ---- Build output ----
    New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
    $logicDir = Join-Path $OutputFolder 'RuleLogic'
    if ($Detailed -and -not $NoLogicFiles) { New-Item -ItemType Directory -Path $logicDir -Force | Out-Null }
    if ($Detailed) { $ruleCols | Select-Object ColumnName, DataType, MaxLength | Export-Csv (Join-Path $OutputFolder 'AIERule_Schema.csv') -NoTypeInformation -Encoding UTF8 }

    $scalarCols = @($colNames | Where-Object { $logicCols -notcontains $_ })
    $trees = @{}
    $meta  = @{}
    $all = New-Object System.Collections.Generic.List[object]
    $formats = @{}
    $undecoded = New-Object System.Collections.Generic.List[object]
    $n = 0

    foreach ($r in $rules.Rows) {
        $n++
        if ($n % 50 -eq 0) { Write-Progress -Activity 'Decoding AIE rules' -Status "$n / $($rules.Rows.Count)" -PercentComplete (100 * $n / $rules.Rows.Count) }

        $rid = [string]$r[$idCol]
        $assign    = if ($engineMap.ContainsKey($rid)) { $engineMap[$rid].ToArray() } else { [object[]]@() }
        $ruleLevel = if ($EnabledColumn) { Test-Truthy (Get-Col $r $EnabledColumn) $EnabledValue } else { $true }
        $engineOn  = if ($IgnoreEngineAssignment -or -not $linkCols) { $true } else { [bool]@($assign | Where-Object Enabled).Count }
        $isEnabled = $ruleLevel -and $engineOn
        $isActive  = if ($recStatusCol)  { Test-Truthy $r[$recStatusCol] '1' } else { $true }
        $engines   = ($assign | ForEach-Object { '{0}: {1}{2}' -f $_.Name, $(if ($_.Enabled) { 'Enabled' } else { 'Disabled' }), $(if ($_.Suspend) { " (SuspendReason $($_.Suspend))" } else { '' }) }) -join '; '
        $haveEnabledSignal = [bool]$EnabledColumn -or ([bool]$linkCols -and -not $IgnoreEngineAssignment)

        $o = [ordered]@{
            RuleID           = $rid
            RuleName         = [string]$r[$nameCol]
            RuleType         = $(if ([long]$rid -ge 1000000000) { 'Custom' } else { 'System/KB' })
            EnabledAndActive = ($haveEnabledSignal -and $isEnabled -and $isActive)
            Enabled          = $isEnabled
            Active           = $isActive
            AIEEngines       = $engines
        }
        $status = if (-not $isActive) { 'Retired' } elseif ($o.EnabledAndActive) { 'Enabled' } else { 'Disabled' }
        foreach ($lc in $lookups.Keys) {
            $key = [string]$r[$lc]
            $o[($lc -replace 'ID$', 'Name')] = $(if ($lookups[$lc].ContainsKey($key)) { $lookups[$lc][$key] } else { '' })
        }
        foreach ($c in $scalarCols) {
            if ($o.Contains($c) -or $c -eq $idCol -or $c -eq $nameCol) { continue }
            $v = $r[$c]
            $o[$c] = if ($v -is [System.DBNull]) { '' } elseif ($v -is [datetime]) { $v.ToString('yyyy-MM-dd HH:mm:ss') } else { $v }
        }

        $fileText = New-Object System.Text.StringBuilder
        foreach ($lc in $logicCols) {
            $d = ConvertFrom-AIELogic $r[$lc]
            $fmtKey = '{0} : {1}' -f $lc, ($d.Format -replace '\(\d+ bytes; first bytes.*', '(...)' -replace '\(parse error.*', '(parse error)')
            $formats[$fmtKey] = 1 + [int]$formats[$fmtKey]
            $flat = if ($d.Text) { ($d.Text -replace '>\s+<', '><' -replace '\s*\r?\n\s*', ' ').Trim() } else { '' }
            if ($flat.Length -gt $MaxCellLength) { $flat = $flat.Substring(0, $MaxCellLength) + ' ...[TRUNCATED - see RuleLogic file]' }
            $o["${lc}_Format"]  = $d.Format
            if (-not $o.Contains('LogicSummary')) {
                $o['LogicSummary'] = ''      # filled in after field names are resolved
                if ($d.PSObject.Properties['Tree'] -and $d.Tree) { $trees[$rid] = $d.Tree }
            }
            if (-not $d.Text -and $d.Format -notmatch '^(Null|Empty)$') {
                $raw = $r[$lc]
                $hex64 = if ($raw -is [byte[]]) { ($raw[0..([Math]::Min(63, $raw.Length - 1))] | ForEach-Object { $_.ToString('X2') }) -join ' ' } else { '' }
                $undecoded.Add([pscustomobject]@{ RuleID = $rid; RuleName = $o.RuleName; Column = $lc; Bytes = $(if ($raw -is [byte[]]) { $raw.Length } else { '' }); Format = $d.Format; First64Bytes = $hex64 })
            }
            $o["${lc}_Decoded"] = $flat
            if ($d.Text) {
                if ($d.Format -notmatch 'Json$') { [void]$fileText.AppendLine("<!-- Column: $lc | Format: $($d.Format) -->") }
                [void]$fileText.AppendLine($d.Text)
            }
        }
        if ($Detailed -and -not $NoLogicFiles -and $fileText.Length) {
            $ext = if ($o.Values -match 'Json$') { 'json' } elseif ($fileText.ToString() -match '(?s)^<!--[^>]*-->\s*<') { 'xml' } else { 'txt' }
            $fn = '{0}_{1}.{2}' -f $rid, (Get-SafeFileName $o.RuleName), $ext
            [System.IO.File]::WriteAllText((Join-Path $logicDir $fn), $fileText.ToString(), (New-Object System.Text.UTF8Encoding $false))
        }
        $all.Add([pscustomobject]$o)
        $meta[$rid] = [pscustomobject]@{
            Status      = $status
            RuleGroup   = $(if ($colNames -contains 'AIERuleGroup') { [string](Get-Col $r 'AIERuleGroup') } else { '' })
            Description = $(if ($colNames -contains 'ShortDesc') { ([string](Get-Col $r 'ShortDesc')).Trim() } else { '' })
        }
    }
    Write-Progress -Activity 'Decoding AIE rules' -Completed

    # ---- Field names, then summaries ----
    $auto = Resolve-LRFieldEnumNames $LogRhythmPath
    foreach ($k in $auto.Keys) { if (-not $script:FieldMap.ContainsKey($k)) { $script:FieldMap[$k] = $auto[$k] } }

    $readable = New-Object System.Collections.Generic.List[object]
    foreach ($row in $all) {
        $rid = $row.RuleID
        $blocks = @()
        if ($trees.ContainsKey($rid)) {
            try { $row.LogicSummary = Get-LRRuleSummary $trees[$rid] } catch { $row.LogicSummary = "(summary failed: $($_.Exception.Message))" }
            foreach ($fk in @($script:FieldUse.Keys)) { if (-not $script:FieldExample.ContainsKey($fk)) { $script:FieldExample[$fk] = '{0} - {1}' -f $rid, $row.RuleName } }
            try { $blocks = @(Get-LRReadableRule $trees[$rid] $MaxValues) } catch { Write-Verbose "Readable summary failed for $rid : $($_.Exception.Message)" }
        }
        $m = $meta[$rid]
        $readable.Add([pscustomobject]@{
            RuleID = $rid; RuleName = $row.RuleName; Status = $m.Status; RuleGroup = $m.RuleGroup; Description = $m.Description
            Blocks = $blocks
            Logic  = $(if ($blocks.Count) { Format-LRReadableText $blocks } else { '(rule logic could not be decoded)' })
        })
    }

    # ---- Customer-facing outputs (default) ----
    $sorted = @($readable | Sort-Object { [long]$_.RuleID })
    $toCsv = { param($items) $items | Select-Object @{ n = 'Rule ID'; e = { $_.RuleID } }, @{ n = 'Rule Name'; e = { $_.RuleName } }, Status,
        @{ n = 'Rule Group'; e = { $_.RuleGroup } }, Description, @{ n = 'Rule Logic'; e = { $_.Logic } } }
    $sumAll = Join-Path $OutputFolder 'AIERules_Summary_All.csv'
    $sumEn  = Join-Path $OutputFolder 'AIERules_Summary_Enabled.csv'
    $html   = Join-Path $OutputFolder 'AIERules_Summary.html'
    & $toCsv $sorted | Export-Csv $sumAll -NoTypeInformation -Encoding UTF8
    $enabledItems = @($sorted | Where-Object { $_.Status -eq 'Enabled' })
    & $toCsv $enabledItems | Export-Csv $sumEn -NoTypeInformation -Encoding UTF8
    Export-LRRuleHtml -Items $sorted -Path $html -Title "AI Engine Rules - $SqlServer"

    Write-Host "`nDecode results by column / format:" -ForegroundColor Cyan
    $formats.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Host ("  {0,-70} {1,5}" -f $_.Name, $_.Value) }
    Write-Host ("`nRule summary report:    {0,5}  -> {1}" -f $sorted.Count, $html) -ForegroundColor Green
    Write-Host ("Enabled rules (CSV):    {0,5}  -> {1}" -f $enabledItems.Count, $sumEn) -ForegroundColor Green
    Write-Host ("All rules (CSV):        {0,5}  -> {1}" -f $sorted.Count, $sumAll) -ForegroundColor Green

    # ---- Technical outputs (-Detailed) ----
    $unmapped = @($script:FieldUse.Keys | Where-Object { -not $script:FieldMap.ContainsKey($_) })
    if ($Detailed) {
        $allCsv = Join-Path $OutputFolder 'AIERules_Detailed_All.csv'
        $enCsv  = Join-Path $OutputFolder 'AIERules_Detailed_Enabled.csv'
        $all | Sort-Object { [long]$_.RuleID } | Export-Csv $allCsv -NoTypeInformation -Encoding UTF8
        @($all | Where-Object EnabledAndActive) | Sort-Object { [long]$_.RuleID } | Export-Csv $enCsv -NoTypeInformation -Encoding UTF8
        Write-Host "Detailed CSVs          -> $allCsv, $enCsv" -ForegroundColor Green
        if (-not $NoLogicFiles) { Write-Host "Full decoded logic per rule -> $logicDir" -ForegroundColor Green }
    }
    if ($script:FieldUse.Count -and ($Detailed -or $unmapped.Count)) {
        $fu = Join-Path $OutputFolder 'FieldEnum_Usage.csv'
        $script:FieldUse.GetEnumerator() | Sort-Object { [int]$_.Key } | ForEach-Object {
            [pscustomobject]@{ Id = $_.Key; Name = $(if ($script:FieldMap.ContainsKey($_.Key)) { $script:FieldMap[$_.Key] } else { '' }); TimesUsed = $_.Value; ExampleRule = $script:FieldExample[$_.Key] }
        } | Export-Csv $fu -NoTypeInformation -Encoding UTF8
        if ($unmapped.Count) { Write-Warning "$($unmapped.Count) field number(s) have no name and show as 'Field N'. Fill in Name in $fu and re-run with -FieldMapFile `"$fu`"" }
    }
    if ($undecoded.Count) {
        $uf = Join-Path $OutputFolder 'Undecoded.csv'
        $undecoded | Export-Csv $uf -NoTypeInformation -Encoding UTF8
        Write-Warning "$($undecoded.Count) value(s) could not be decoded - details (first 64 bytes each) in $uf"
    }
}
finally {
    $conn.Close()
}
