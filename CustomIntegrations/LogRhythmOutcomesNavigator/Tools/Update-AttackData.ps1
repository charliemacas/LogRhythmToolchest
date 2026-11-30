<#
.SYNOPSIS
    Refreshes src\assets\attack_data.json from the public MITRE ATT&CK Enterprise dataset.

.DESCRIPTION
    The report ships with a copy of this file, so it can run on a Platform Manager with no internet access.
    Run this only when you want a newer ATT&CK release, on any Windows machine with internet access, then run
    Tools\Build-SingleFile.ps1 to rebuild the single-file script. It needs about 1 GB of free memory and a few minutes.

.PARAMETER StixFile
    Use an enterprise-attack.json you have already downloaded instead of downloading it.
#>
[CmdletBinding()]
param([string]$StixFile = '')

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
. (Join-Path $PSScriptRoot '..\src\LrCommon.ps1')

$url = 'https://raw.githubusercontent.com/mitre-attack/attack-stix-data/master/enterprise-attack/enterprise-attack.json'
$target = Join-Path $PSScriptRoot '..\src\assets\attack_data.json'

if ($StixFile) {
    $text = [IO.File]::ReadAllText((Resolve-Path $StixFile).Path, [Text.Encoding]::UTF8)
}
else {
    Write-Host "Downloading $url ..."
    $client = New-Object Net.WebClient
    $client.Encoding = [Text.Encoding]::UTF8
    $text = $client.DownloadString($url)
}
Write-Host "Reading $([math]::Round($text.Length / 1MB)) MB of ATT&CK data ..."
$objects = (ConvertFrom-JsonText $text)['objects']
$text = $null

$sectorPatterns = [ordered]@{
    'Healthcare'                     = '\b(health ?care|hospitals?|medical|pharmaceuticals?|health sector|health organi[sz]ations?|social care)\b'
    'Financial services'             = '\b(financial|finance|banks?|banking|insurance|cryptocurrenc(y|ies)|fintech)\b'
    'Government'                     = '\b(government|governmental|diplomatic|ministr(y|ies)|embass(y|ies)|public sector)\b'
    'Energy & utilities'             = '\b(energy|oil and gas|petroleum|utilit(y|ies)|electric|power grid|nuclear)\b'
    'Manufacturing & industrial'     = '\b(manufacturing|industrial|automotive|engineering|chemicals?)\b'
    'Technology & IT services'       = '\b(technology|software|IT services?|managed service providers?|MSPs?|cloud service providers?)\b'
    'Telecommunications'             = '\b(telecommunications?|telecoms?|telcos?)\b'
    'Defense & aerospace'            = '\b(defen[cs]e (industry|industrial|contractors?|sector)|military|aerospace)\b'
    'Education & research'           = '\b(education(al)?|universit(y|ies)|academi[ac]|think tanks?|research institut\w*)\b'
    'Retail & hospitality'           = '\b(retail|hospitality|restaurants?|point[- ]of[- ]sale|e-?commerce|casinos?)\b'
    'Media & entertainment'          = '\b(media organi[sz]ations?|news|journalists?|broadcast\w*|entertainment)\b'
    'Legal & professional services'  = '\b(legal|law firms?|consulting|accounting)\b'
    'Transportation & logistics'     = '\b(transportation|aviation|airlines?|maritime|logistics|shipping)\b'
    'Non-profit & NGOs'              = '\b(non-?profits?|NGOs?|non-governmental|human rights)\b'
}

function Get-AttackId($o) {
    foreach ($r in @($o['external_references'])) {
        if ($r -and $r['source_name'] -eq 'mitre-attack') { return $r['external_id'] }
    }
    return ''
}
function Get-AttackUrl($o) {
    foreach ($r in @($o['external_references'])) {
        if ($r -and $r['source_name'] -eq 'mitre-attack') { return $r['url'] }
    }
    return ''
}
function Get-CleanText([string]$s, [int]$Max) {
    # Markdown links -> their text, (Citation: x) removed, code tags dropped, whitespace collapsed
    $s = [regex]::Replace($s, '\[([^\]]+)\]\([^)]*\)', '$1')
    $s = [regex]::Replace($s, '\(Citation:[^)]*\)', '')
    $s = [regex]::Replace($s, '</?code>', '')
    $s = [regex]::Replace($s, '\s+', ' ').Trim()
    if ($s.Length -gt $Max) { $s = $s.Substring(0, $Max).TrimEnd() + '...' }
    return $s
}

$version = ''
$tacticOrder = @()
$tacticById = @{}
$matrix = $null
$patterns = @{}
$groupObjs = @{}
$relationships = New-Object System.Collections.Generic.List[object]

foreach ($o in $objects) {
    switch ($o['type']) {
        'x-mitre-collection' { $version = [string]$o['x_mitre_version'] }
        'x-mitre-matrix'     { $matrix = $o }
        'x-mitre-tactic'     { $tacticById[$o['id']] = $o }
        'attack-pattern'     { $patterns[$o['id']] = $o }
        'intrusion-set'      { $groupObjs[$o['id']] = $o }
        'relationship'       { $relationships.Add($o) }
    }
}
$isLive = { param($x) -not $x['revoked'] -and -not $x['x_mitre_deprecated'] }

foreach ($ref in $matrix['tactic_refs']) {
    $t = $tacticById[$ref]
    $tacticOrder += ,([ordered]@{ id = (Get-AttackId $t); name = $t['name']; short = $t['x_mitre_shortname'] })
}

# Retired IDs: a revoked technique usually names its replacement through a revoked-by relationship
$revokedBy = @{}
$uses = @{}
foreach ($r in $relationships) {
    if ($r['relationship_type'] -eq 'revoked-by') {
        $from = $patterns[$r['source_ref']]; $to = $patterns[$r['target_ref']]
        if ($from -and $to) { $revokedBy[$from['id']] = $to['id'] }
    }
    elseif ($r['relationship_type'] -eq 'uses' -and -not $r['revoked'] -and -not $r['x_mitre_deprecated']) {
        $g = $groupObjs[$r['source_ref']]; $p = $patterns[$r['target_ref']]
        if ($g -and $p -and (& $isLive $p) -and (& $isLive $g)) {
            if (-not $uses.ContainsKey($g['id'])) { $uses[$g['id']] = New-Object 'System.Collections.Generic.HashSet[string]' }
            [void]$uses[$g['id']].Add((Get-AttackId $p))
        }
    }
}

$techniques = New-Object System.Collections.Generic.List[object]
$retired = [ordered]@{}
$deprecated = New-Object System.Collections.Generic.List[string]
foreach ($o in $patterns.Values) {
    $id = Get-AttackId $o
    if (-not $id) { continue }
    if (& $isLive $o) {
        $tactics = @()
        foreach ($k in @($o['kill_chain_phases'])) { if ($k -and $k['kill_chain_name'] -eq 'mitre-attack') { $tactics += $k['phase_name'] } }
        $techniques.Add([ordered]@{
            id = $id; name = $o['name']; isSub = [bool]$o['x_mitre_is_subtechnique']
            parent = $(if ($id -match '\.') { $id.Split('.')[0] } else { '' })
            tactics = $tactics; link = (Get-AttackUrl $o); desc = (Get-CleanText $o['description'] 1500)
            plat = @(@($o['x_mitre_platforms']) | Where-Object { $_ } | Sort-Object)
        })
    }
    else {
        $next = $o['id']
        $hops = 0
        while ($revokedBy.ContainsKey($next) -and $hops -lt 5) { $next = $revokedBy[$next]; $hops++ }
        $replacement = $patterns[$next]
        if ($hops -gt 0 -and (& $isLive $replacement)) { $retired[$id] = (Get-AttackId $replacement) } else { $deprecated.Add($id) }
    }
}

$groups = New-Object System.Collections.Generic.List[object]
foreach ($gid in $groupObjs.Keys) {
    $g = $groupObjs[$gid]
    if (-not (& $isLive $g) -or -not $uses.ContainsKey($gid)) { continue }
    $desc = [string]$g['description']
    $sectors = @(foreach ($s in $sectorPatterns.Keys) { if ($desc -match $sectorPatterns[$s]) { $s } })
    $aliases = @(@($g['aliases']) | Where-Object { $_ -and $_ -ne $g['name'] } | Select-Object -First 10)
    $groups.Add([ordered]@{
        id = (Get-AttackId $g); name = $g['name']; url = (Get-AttackUrl $g); aliases = $aliases
        description = (Get-CleanText $desc 900); sectors = $sectors; techniques = @($uses[$gid] | Sort-Object)
    })
}

$out = [ordered]@{
    schema = 1; version = $version; fetchedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ssZ')
    tactics = $tacticOrder
    techniques = @($techniques | Sort-Object { $_.id })
    retired = $retired; deprecated = @($deprecated | Sort-Object)
    groups = @($groups | Sort-Object { $_.name })
    sectors = @($sectorPatterns.Keys)
}
Write-TextFile $target (ConvertTo-JsonText $out)
Write-Host ("ATT&CK v{0}: {1} techniques, {2} tactics, {3} groups, {4} retired IDs with a replacement, {5} deprecated. Saved to {6}" -f `
    $version, $techniques.Count, $tacticOrder.Count, $groups.Count, $retired.Count, $deprecated.Count, $target) -ForegroundColor Green
