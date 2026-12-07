# Word briefing for the LogRhythm Outcomes Navigator. Writes the .docx file format directly, so Office is not needed.

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:W = @{
    Bg = 'FFFFFF'; Panel = 'F6F7F9'; Panel2 = 'EDEFF2'; Line = 'DDE1E6'; Text = '2B2F36'; Strong = '111418'; Muted = '6B7280'
    Green = '1F8A0E'; Accent = '0B6BCB'; Track = 'E3E7ED'; High = '2E8B23'; Mid = '2F6FBF'; Low = '8A4FB0'; Red = 'B42318'; Amber = 'B45309'
    Sans = 'Segoe UI'; SansBold = 'Segoe UI Semibold'; Mono = 'Consolas'; Width = 7.07
}
$script:StatusColour = @{ validated = $script:W.High; quiet = $script:W.Mid; unvalidated = $script:W.Low; none = $script:W.Muted }
$script:StatusWord = @{ validated = 'VALIDATED'; quiet = 'QUIET'; unvalidated = 'UNVALIDATED'; none = 'NOT COVERED' }
$script:MitreNotice = 'ATT&CK is subject to the license at https://attack.mitre.org/resources/terms-of-use/ and the following copyright: (c) 2023 The MITRE Corporation. This work is reproduced and distributed with the permission of The MITRE Corporation. MITRE ATT&CK and ATT&CK are trademarks of The MITRE Corporation. Exabeam and LogRhythm are not affiliated with, sponsored, or endorsed by The MITRE Corporation.'

function ConvertTo-Dxa([double]$Inches) { return [int][math]::Round($Inches * 1440) }
function ConvertTo-XmlText([string]$Text) { return [Security.SecurityElement]::Escape($Text) }

# A run of text. Options: size, colour, bold, font, italic, spacing (points)
function New-Run([string]$Text, [hashtable]$O = @{}) {
    $font = if ($O.font) { $O.font } else { $script:W.Sans }
    $size = if ($O.size) { $O.size } else { 10 }
    $colour = if ($O.colour) { $O.colour } else { $script:W.Text }
    $rpr = "<w:rFonts w:ascii=`"$font`" w:hAnsi=`"$font`" w:cs=`"$font`" w:eastAsia=`"$font`"/>"
    if ($O.bold) { $rpr += '<w:b/>' }
    if ($O.italic) { $rpr += '<w:i/>' }
    $rpr += "<w:color w:val=`"$colour`"/>"
    if ($O.spacing) { $rpr += "<w:spacing w:val=`"$([int]($O.spacing * 20))`"/>" }
    $half = [int][math]::Round($size * 2)
    $rpr += "<w:sz w:val=`"$half`"/><w:szCs w:val=`"$half`"/>"
    return "<w:r><w:rPr>$rpr</w:rPr><w:t xml:space=`"preserve`">$(ConvertTo-XmlText $Text)</w:t></w:r>"
}

# A paragraph. Options: after, before, line (multiple), exact (points), keep, rule (bottom border colour), align
function New-Para([string]$Runs = '', [hashtable]$O = @{}) {
    $ppr = ''
    if ($O.keep) { $ppr += '<w:keepNext/>' }
    if ($O.rule) { $ppr += "<w:pBdr><w:bottom w:val=`"single`" w:sz=`"4`" w:space=`"6`" w:color=`"$($O.rule)`"/></w:pBdr>" }
    $after = if ($null -ne $O.after) { $O.after } else { 6 }
    $before = if ($null -ne $O.before) { $O.before } else { 0 }
    $lineAttr = if ($O.exact) { "w:line=`"$([int]($O.exact * 20))`" w:lineRule=`"exact`"" } else { "w:line=`"$([int](($(if ($O.line) { $O.line } else { 1.3 })) * 240))`" w:lineRule=`"auto`"" }
    $ppr += "<w:spacing w:before=`"$([int]($before * 20))`" w:after=`"$([int]($after * 20))`" $lineAttr/>"
    if ($O.align) { $ppr += "<w:jc w:val=`"$($O.align)`"/>" }
    return "<w:p><w:pPr>$ppr</w:pPr>$Runs</w:p>"
}
function New-TextPara([string]$Text, [hashtable]$Run = @{}, [hashtable]$Para = @{}) { return New-Para (New-Run $Text $Run) $Para }
function New-TinyPara { return New-Para '' @{ after = 0; exact = 1 } }

# Bold-marked text: segments wrapped in ** are emphasised
function New-RichPara([string]$Text, [hashtable]$Para = @{}, [double]$Size = 10) {
    $runs = ''
    $parts = $Text -split '\*\*'
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($parts[$i] -eq '') { continue }
        if ($i % 2) { $runs += New-Run $parts[$i] @{ size = $Size; bold = $true; colour = $script:W.Strong } }
        else { $runs += New-Run $parts[$i] @{ size = $Size } }
    }
    return New-Para $runs $Para
}

# A table cell. Options: fill, borders (hashtable side -> @(colour, size)), margins (top,bottom,left,right in dxa), valign
function New-Cell([double]$Width, [string]$Content = '', [hashtable]$O = @{}) {
    $tc = "<w:tcW w:w=`"$(ConvertTo-Dxa $Width)`" w:type=`"dxa`"/>"
    if ($O.borders) {
        $tc += '<w:tcBorders>'
        foreach ($side in 'top', 'left', 'bottom', 'right') {
            if ($O.borders.ContainsKey($side)) { $tc += "<w:$side w:val=`"single`" w:sz=`"$($O.borders[$side][1])`" w:space=`"0`" w:color=`"$($O.borders[$side][0])`"/>" }
        }
        $tc += '</w:tcBorders>'
    }
    if ($O.fill) { $tc += "<w:shd w:val=`"clear`" w:color=`"auto`" w:fill=`"$($O.fill)`"/>" }
    $m = if ($O.margins) { $O.margins } else { @(0, 0, 0, 0) }
    $tc += "<w:tcMar><w:top w:w=`"$($m[0])`" w:type=`"dxa`"/><w:left w:w=`"$($m[2])`" w:type=`"dxa`"/><w:bottom w:w=`"$($m[1])`" w:type=`"dxa`"/><w:right w:w=`"$($m[3])`" w:type=`"dxa`"/></w:tcMar>"
    if ($O.valign) { $tc += "<w:vAlign w:val=`"$($O.valign)`"/>" }
    if (-not $Content) { $Content = New-TinyPara }
    return "<w:tc><w:tcPr>$tc</w:tcPr>$Content</w:tc>"
}
function New-Row([string[]]$Cells, [hashtable]$O = @{}) {
    $tr = ''
    if ($O.noSplit) { $tr += '<w:cantSplit/>' }
    if ($O.height) { $tr += "<w:trHeight w:val=`"$(ConvertTo-Dxa $O.height)`" w:hRule=`"exact`"/>" }
    if ($O.header) { $tr += '<w:tblHeader/>' }
    return "<w:tr><w:trPr>$tr</w:trPr>$($Cells -join '')</w:tr>"
}
function New-Table([double[]]$Widths, [string[]]$Rows) {
    $total = 0.0
    foreach ($w in $Widths) { $total += $w }
    $grid = ($Widths | ForEach-Object { "<w:gridCol w:w=`"$(ConvertTo-Dxa $_)`"/>" }) -join ''
    return "<w:tbl><w:tblPr><w:tblW w:w=`"$(ConvertTo-Dxa $total)`" w:type=`"dxa`"/><w:tblLayout w:type=`"fixed`"/><w:tblCellMar><w:left w:w=`"0`" w:type=`"dxa`"/><w:right w:w=`"0`" w:type=`"dxa`"/></w:tblCellMar></w:tblPr><w:tblGrid>$grid</w:tblGrid>$($Rows -join '')</w:tbl>"
}

# Horizontal bar from consecutive (pct, colour) segments on a track. Followed by the paragraph Word needs after a nested table.
function New-Bar($Segments, [double]$Width, [double]$Height = 0.07) {
    $widths = New-Object System.Collections.Generic.List[double]
    $colours = New-Object System.Collections.Generic.List[string]
    $used = 0.0
    foreach ($s in $Segments) {
        $w = [math]::Round($Width * [math]::Max(0.0, [math]::Min(100.0, [double]$s[0])) / 100, 3)
        if ($w -gt 0.01) { $widths.Add($w); $colours.Add($s[1]); $used += $w }
    }
    if (($Width - $used) -gt 0.01) { $widths.Add([math]::Round($Width - $used, 3)); $colours.Add($script:W.Track) }
    $cells = for ($i = 0; $i -lt $widths.Count; $i++) { New-Cell $widths[$i] '' @{ fill = $colours[$i] } }
    return (New-Table $widths.ToArray() @(New-Row @($cells) @{ height = $Height })) + (New-TinyPara)
}

function New-Gauge([int]$Score, [double]$Width) {
    $colour = if ($Score -ge 75) { $script:W.High } elseif ($Score -ge 50) { $script:W.Mid } elseif ($Score -gt 0) { $script:W.Low } else { $script:W.Muted }
    $segments = 40
    $lit = [int][math]::Round($segments * $Score / 100)
    $w = $Width / $segments
    $widths = New-Object 'double[]' $segments
    $cells = for ($i = 0; $i -lt $segments; $i++) {
        $widths[$i] = $w
        New-Cell $w '' @{ fill = $(if ($i -lt $lit) { $colour } else { $script:W.Panel2 }); borders = @{ left = @($script:W.Panel, 16); right = @($script:W.Panel, 16) } }
    }
    return (New-Table $widths @(New-Row @($cells) @{ height = 0.16 })) + (New-TinyPara)
}

function New-SectionHeading([string]$Number, [string]$Title, [string]$Kicker) {
    $runs = (New-Run "$Number   " @{ size = 8; colour = $script:W.Green; bold = $true; font = $script:W.SansBold; spacing = 0.5 }) +
            (New-Run $Title.ToUpperInvariant() @{ size = 8; colour = $script:W.Muted; bold = $true; font = $script:W.SansBold; spacing = 1 })
    return (New-Para $runs @{ before = 16; after = 2; keep = $true }) +
           (New-TextPara $Kicker @{ size = 15; colour = $script:W.Strong; font = $script:W.SansBold } @{ after = 8; keep = $true; rule = $script:W.Line })
}

# Tiles: array of @(label, value, sub, accent, pct or $null)
function New-KpiTiles($Tiles) {
    $n = @($Tiles).Count
    $gap = 0.12
    $w = ($script:W.Width - $gap * ($n - 1)) / $n
    $widths = New-Object System.Collections.Generic.List[double]
    $cells = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $n; $i++) {
        $t = $Tiles[$i]
        $body = (New-TextPara ([string]$t[0]).ToUpperInvariant() @{ size = 7; colour = $script:W.Muted; bold = $true; font = $script:W.SansBold; spacing = 0.6 } @{ after = 4 }) +
                (New-TextPara ([string]$t[1]) @{ size = 20; colour = $script:W.Strong; font = $script:W.SansBold } @{ after = 2; line = 1.0 })
        if ($null -ne $t[4]) { $body += New-Bar @(, @($t[4], $(if ($t[3] -eq $script:W.Line) { $script:W.Accent } else { $t[3] }))) ($w - 0.22) }
        $body += New-TextPara ([string]$t[2]) @{ size = 7.5; colour = $script:W.Muted } @{ after = 0; before = 4; line = 1.15 }
        $widths.Add($w)
        $cells.Add((New-Cell $w $body @{ fill = $script:W.Panel; borders = @{ top = @($t[3], 12) }; margins = @(140, 120, 160, 140) }))
        if ($i -lt $n - 1) { $widths.Add($gap); $cells.Add((New-Cell $gap '')) }
    }
    return (New-Table $widths.ToArray() @(New-Row $cells.ToArray() @{ noSplit = $true })) + (New-Para '' @{ after = 4 })
}

# Headers + rows of text. Options: mono (column indexes), colour (hashtable column -> scriptblock(value) -> colour)
function New-DataTable([string[]]$Headers, $Rows, [double[]]$Widths, [int[]]$Mono = @(), [hashtable]$ColourCols = @{}) {
    $out = New-Object System.Collections.Generic.List[string]
    $headCells = for ($i = 0; $i -lt $Headers.Count; $i++) {
        New-Cell $Widths[$i] (New-TextPara $Headers[$i].ToUpperInvariant() @{ size = 7; colour = $script:W.Muted; bold = $true; font = $script:W.SansBold; spacing = 0.5 } @{ after = 0; keep = $true }) @{
            fill = $script:W.Panel2; borders = @{ bottom = @($script:W.Line, 8) }; margins = @(70, 70, 100, 100) }
    }
    $out.Add((New-Row @($headCells) @{ header = $true; noSplit = $true }))
    $r = 0
    foreach ($row in $Rows) {
        $r++
        $fill = if ($r % 2) { $script:W.Bg } else { 'F9FAFB' }
        $cells = for ($i = 0; $i -lt $Headers.Count; $i++) {
            $val = [string]$row[$i]
            $o = @{ size = 8; font = $(if ($Mono -contains $i) { $script:W.Mono } else { $script:W.Sans }) }
            if ($ColourCols.ContainsKey($i)) { $o.colour = & $ColourCols[$i] $val; $o.bold = $true }
            New-Cell $Widths[$i] (New-TextPara $val $o @{ after = 0; line = 1.15 }) @{ fill = $fill; borders = @{ bottom = @($script:W.Line, 4) }; margins = @(60, 60, 100, 100) }
        }
        $out.Add((New-Row @($cells) @{ noSplit = $true }))
    }
    return (New-Table $Widths $out.ToArray()) + (New-Para '' @{ after = 6 })
}

function New-Callout([string]$Label, [string]$Text) {
    $body = (New-TextPara $Label.ToUpperInvariant() @{ size = 7.5; colour = $script:W.Green; bold = $true; font = $script:W.SansBold; spacing = 0.8 } @{ after = 4 }) +
            (New-TextPara $Text @{ size = 10; colour = $script:W.Strong } @{ after = 0; line = 1.35 })
    $cell = New-Cell $script:W.Width $body @{ fill = $script:W.Panel; borders = @{ left = @($script:W.Green, 18) }; margins = @(140, 140, 220, 180) }
    return (New-Table @($script:W.Width) @(New-Row @($cell) @{ noSplit = $true })) + (New-Para '' @{ after = 6 })
}

function Join-Names($Items) {
    $a = @($Items)
    if ($a.Count -le 1) { return ($a -join '') }
    return (($a[0..($a.Count - 2)]) -join ', ') + ' and ' + $a[-1]
}
function Get-Plural([int]$N, [string]$Word, [string]$PluralWord = '') {
    if ($N -eq 1) { return "$N $Word" }
    return "$N $(if ($PluralWord) { $PluralWord } else { $Word + 's' })"
}


# ---------------- SOC performance (the first section when SOC metrics were read)
function New-SmallLabel([string]$Text) {
    return New-TextPara $Text.ToUpperInvariant() @{ size = 7.5; colour = $script:W.Muted; bold = $true; font = $script:W.SansBold; spacing = 0.8 } @{ before = 8; after = 4; keep = $true }
}
function New-HeadCell([double]$Width, [string]$Text, [string]$Align = '') {
    $o = @{ after = 0; keep = $true }
    if ($Align) { $o.align = $Align }
    return New-Cell $Width (New-TextPara $Text.ToUpperInvariant() @{ size = 7; colour = $script:W.Muted; bold = $true; font = $script:W.SansBold; spacing = 0.5 } $o) @{
        fill = $script:W.Panel2; borders = @{ bottom = @($script:W.Line, 8) }; margins = @(70, 70, 100, 100) }
}
function New-BodyCell([double]$Width, [string]$Text, [hashtable]$Run = @{}, [string]$Align = '', [string]$Fill = 'FFFFFF') {
    $o = @{ after = 0; line = 1.15 }
    if ($Align) { $o.align = $Align }
    $r = @{ size = 8 }
    foreach ($key in $Run.Keys) { $r[$key] = $Run[$key] }
    return New-Cell $Width (New-TextPara $Text $r $o) @{ fill = $Fill; borders = @{ bottom = @($script:W.Line, 4) }; margins = @(60, 60, 100, 100); valign = 'center' }
}
function New-BarCell([double]$Width, [double]$Pct, [string]$Colour, [string]$Fill = 'FFFFFF') {
    return New-Cell $Width (New-Bar @(, @($Pct, $Colour)) ($Width - 0.2) 0.11) @{ fill = $Fill; borders = @{ bottom = @($script:W.Line, 4) }; margins = @(60, 30, 100, 100); valign = 'center' }
}

function New-LrSocSection([hashtable]$Ctx, [scriptblock]$Add, [scriptblock]$Next) {
    $soc = $Ctx.soc
    $k = $soc['kpis']
    $days = [int]$soc['days']
    $period = "$days days"
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $toDay = ([string]$soc['to']).Substring(0, 10)
    $dMttd = Get-SocDelta $k['mttd'] $k['mttdPrev'] $period -Duration -LowerIsBetter
    $dMttr = Get-SocDelta $k['mttr'] $k['mttrPrev'] $period -Duration -LowerIsBetter
    $dAlarms = Get-SocDelta $k['alarms'] $k['alarmsPrev'] $period
    $dCases = Get-SocDelta $k['cases'] $k['casesPrev'] $period
    $cap = { param($t) if ($t) { $t.Substring(0, 1).ToUpperInvariant() + $t.Substring(1) } else { $t } }
    $accentOf = { param($d, $neutral) if ($d.good -eq $true) { $script:W.High } elseif ($d.good -eq $false) { $script:W.Red } else { $neutral } }

    & $Add (New-SectionHeading (& $Next) 'SOC performance' "The last $days days at a glance")
    $text = ''
    if ($null -ne $k['alarms']) { $text += "In the $days days to $toDay, **$(Format-SocCount $k['alarms']) alarms** were raised, about $($k['perDay']) a day ($($dAlarms.text)). " }
    if ($null -ne $k['mttd']) { $text += "Analysts opened AI Engine alarms **$(Format-SocDuration $k['mttd'])** after they were raised, on average (MTTD), " }
    if ($null -ne $k['mttr']) { $text += "and closed them after **$(Format-SocDuration $k['mttr'])** (MTTR, not counting auto-closed alarms). " }
    elseif ($null -ne $k['mttd']) { $text = $text.TrimEnd(', ') + '. ' }
    if ($k['openNow']) { $text += "**$(Get-Plural ([int]$k['openNow']) 'alarm' 'alarms')** from this period $(if ([int]$k['openNow'] -eq 1) { 'is' } else { 'are' }) still open" + $(if ($k['notOpened']) { ", and **$(Get-Plural ([int]$k['notOpened']) 'AI Engine alarm has' 'AI Engine alarms have')** not been opened yet. " } else { '. ' }) }
    if ($k['closedUnopened']) { $text += "$(Get-Plural ([int]$k['closedUnopened']) 'AI Engine alarm was' 'AI Engine alarms were') closed without being opened (auto-closed, or closed straight from the alarm list), so $(if ([int]$k['closedUnopened'] -eq 1) { 'it is' } else { 'they are' }) not in MTTD. " }
    if ($null -ne $k['cases']) { $text += "**$(Get-Plural ([int]$k['cases']) 'case was' 'cases were')** created." }
    if ($text) { & $Add (New-RichPara $text.Trim()) }
    & $Add (New-KpiTiles @(
        @('MTTD', (Format-SocDuration $k['mttd']), "Raised to first opened. $(& $cap $dMttd.text).", (& $accentOf $dMttd $script:W.Accent), $null),
        @('MTTR', (Format-SocDuration $k['mttr']), "Raised to closed. $(& $cap $dMttr.text).", (& $accentOf $dMttr $script:W.Accent), $null),
        @('Alarms', (Format-SocCount $k['alarms']), "$($k['perDay']) a day. $(& $cap $dAlarms.text).", $script:W.Accent, $null),
        @('Cases', (Format-SocCount $k['cases']), "Created. $(& $cap $dCases.text).", $script:W.Low, $null)
    ))

    # Daily activity
    $daily = @($soc['daily'])
    if ($daily.Count) {
        $hasCases = @($daily | Where-Object { $null -ne $_['cases'] }).Count -gt 0
        $hasLogs = @($daily | Where-Object { $null -ne $_['logs'] }).Count -gt 0
        $maxAlarms = [math]::Max(1, [double](@($daily | ForEach-Object { [double]$_['alarms'] }) | Measure-Object -Maximum).Maximum)
        $maxLogs = if ($hasLogs) { [math]::Max(1, [double](@($daily | ForEach-Object { [double]$_['logs'] }) | Measure-Object -Maximum).Maximum) } else { 1 }
        $wDay = 1.05; $wNum = 0.65; $wCases = $(if ($hasCases) { 0.65 } else { 0 }); $wLogs = $(if ($hasLogs) { 0.85 } else { 0 })
        $free = $script:W.Width - $wDay - $wNum - $wCases - $wLogs
        $wABar = if ($hasLogs) { [math]::Round($free * 0.55, 3) } else { $free }
        $wLBar = if ($hasLogs) { [math]::Round($free - $wABar, 3) } else { 0 }
        $widths = @($wDay, $wNum, $wABar)
        $head = @((New-HeadCell $wDay 'Day'), (New-HeadCell $wNum 'Alarms' 'right'), (New-HeadCell $wABar ''))
        if ($hasCases) { $widths += $wCases; $head += New-HeadCell $wCases 'Cases' 'right' }
        if ($hasLogs) { $widths += $wLogs, $wLBar; $head += (New-HeadCell $wLogs 'Logs' 'right'), (New-HeadCell $wLBar '') }
        $rows = New-Object System.Collections.Generic.List[string]
        $rows.Add((New-Row $head @{ header = $true; noSplit = $true }))
        $i = 0
        foreach ($d in $daily) {
            $i++
            $fill = if ($i % 2) { $script:W.Bg } else { 'F9FAFB' }
            $label = [datetime]::ParseExact([string]$d['day'], 'yyyy-MM-dd', $inv).ToString('ddd dd MMM', $inv)
            $cells = @((New-BodyCell $wDay $label @{} '' $fill), (New-BodyCell $wNum (Format-SocCount $d['alarms']) @{ font = $script:W.Mono } 'right' $fill),
                       (New-BarCell $wABar ([double]$d['alarms'] / $maxAlarms * 100) $script:W.Accent $fill))
            if ($hasCases) { $cells += New-BodyCell $wCases (Format-SocCount $d['cases']) @{ font = $script:W.Mono } 'right' $fill }
            if ($hasLogs) { $cells += (New-BodyCell $wLogs (Format-SocCount $d['logs']) @{ font = $script:W.Mono } 'right' $fill), (New-BarCell $wLBar ([double]$d['logs'] / $maxLogs * 100) $script:W.Amber $fill) }
            $rows.Add((New-Row $cells @{ noSplit = $true }))
        }
        & $Add (New-SmallLabel 'Daily activity')
        & $Add ((New-Table $widths $rows.ToArray()) + (New-Para '' @{ after = 2 }))
        $logsText = if ($null -ne $k['logs']) { " $(Format-SocCount $k['logs']) logs were processed in the period ($((Get-SocDelta $k['logs'] $k['logsPrev'] $period).text))." } else { '' }
        & $Add (New-TextPara "Days are UTC. The first and last days are part days, because the period is the last $days x 24 hours.$logsText" @{ size = 7.5; colour = $script:W.Muted } @{ after = 6 })
    }

    # Priority
    $priority = @($soc['priority'])
    $pTotal = 0.0
    foreach ($p in $priority) { $pTotal += [double]$p['count'] }
    if ($pTotal -gt 0) {
        $colours = @{ 'Critical' = $script:W.Red; 'Very High' = $script:W.Amber; 'High' = 'D97706'; 'Medium' = $script:W.Accent; 'Low' = $script:W.Muted }
        $widths = @(1.25, 0.8, 4.22, 0.8)
        $rows = New-Object System.Collections.Generic.List[string]
        $rows.Add((New-Row @((New-HeadCell 1.25 'Priority'), (New-HeadCell 0.8 'Alarms' 'right'), (New-HeadCell 4.22 ''), (New-HeadCell 0.8 'Share' 'right')) @{ header = $true; noSplit = $true }))
        foreach ($p in $priority) {
            $pct = [double]$p['count'] / $pTotal * 100
            $rows.Add((New-Row @((New-BodyCell 1.25 ([string]$p['name']) @{ bold = $true; colour = $colours[[string]$p['name']] }), (New-BodyCell 0.8 (Format-SocCount $p['count']) @{ font = $script:W.Mono } 'right'),
                (New-BarCell 4.22 $pct $colours[[string]$p['name']]), (New-BodyCell 0.8 ('{0:0}%' -f $pct) @{ font = $script:W.Mono } 'right')) @{ noSplit = $true }))
        }
        & $Add (New-SmallLabel 'Alarms by priority')
        & $Add ((New-Table $widths $rows.ToArray()) + (New-Para '' @{ after = 6 }))
    }

    # Analysts
    $analysts = @($soc['analysts'])
    if ($analysts.Count -and -not $Ctx.noAnalystTable) {
        & $Add (New-SmallLabel 'Analyst actions')
        $rows = @($analysts | ForEach-Object { , @([string]$_['name'], $_['closed'], $_['opened'], $_['working'], $_['escalated']) })
        & $Add (New-DataTable @('Analyst', 'Closed', 'Opened', 'Working', 'Escalated') $rows @(3.07, 1.0, 1.0, 1.0, 1.0) @(1, 2, 3, 4))
    }

    # Slowest responses
    $slowest = @($soc['slowest'])
    if ($slowest.Count) {
        & $Add (New-SmallLabel 'Slowest first responses')
        $rows = @($slowest | ForEach-Object { , @([string]$_['name'], ([string]$_['generated']).Substring(0, 16).Replace('T', ' '), (Format-SocDuration $_['response']), (Format-SocDuration $_['resolution']), [string]$_['status']) })
        & $Add (New-DataTable @('AI Engine alarm', 'Raised (UTC)', 'Response', 'Resolution', 'Status') $rows @(3.07, 1.15, 0.85, 0.85, 1.15) @(1, 2, 3))
    }
    if (@($soc['missing']).Count) {
        & $Add (New-TextPara "Not available for this deployment: $(Join-Names @($soc['missing'])). See the data notes in the methodology." @{ size = 7.5; colour = $script:W.Amber } @{ after = 6 })
    }
}

function Build-LrWordReport([string]$Path, [hashtable]$Ctx) {
    $k = $Ctx.kpis
    $stale = $Ctx.staleDays
    $sector = $Ctx.sector
    $parents = @($Ctx.parents)
    $attack = $Ctx.attack
    $groups = @($attack['groups'])
    $inSector = New-Object 'System.Collections.Generic.HashSet[int]'
    for ($i = 0; $i -lt $groups.Count; $i++) { if (-not $sector -or @($groups[$i]['sectors']) -contains $sector) { [void]$inSector.Add($i) } }
    $threatCount = {
        param($t)
        $n = 0
        foreach ($g in @($t.grp)) { if ($inSector.Contains([int]$g)) { $n++ } }
        $n
    }
    $n = $parents.Count
    $covered = $k.parentsCoveredInclSubs
    $validated = $k.parentsValidated
    $unproven = $covered - $validated
    $score = [int]$k.coverageScore
    $covPct = $k.parentsCoveredPct
    $valPct = $k.validatedPct
    if ($score -ge 75) { $rating = 'Advanced'; $ratingColour = $script:W.High }
    elseif ($score -ge 50) { $rating = 'Established'; $ratingColour = $script:W.Mid }
    elseif ($score -ge 25) { $rating = 'Developing'; $ratingColour = $script:W.Amber }
    else { $rating = 'Limited'; $ratingColour = $script:W.Red }

    $tactics = foreach ($col in $Ctx.matrix) {
        $total = @($col.techs).Count
        $c = @($col.techs | Where-Object { $_.rolled -ne 'none' }).Count
        $v = @($col.techs | Where-Object { $_.rolled -eq 'validated' }).Count
        [pscustomobject]@{ id = $col.id; name = $col.name; total = $total; covered = $c; validated = $v
            coveredPct = $(if ($total) { [math]::Round($c / $total * 100, 1) } else { 0 }); validatedPct = $(if ($total) { [math]::Round($v / $total * 100, 1) } else { 0 }) }
    }
    $sized = @($tactics | Where-Object { $_.total -ge 5 })
    $strongest = @($sized | Sort-Object @{ Expression = { $_.coveredPct }; Descending = $true }, name | Select-Object -First 2)
    $weakest = @($sized | Sort-Object coveredPct, name | Select-Object -First 2)
    $enabled = @($Ctx.rules | Where-Object { $_.enabled })
    $quiet = @($enabled | Where-Object { $_.status -eq 'Quiet' } | Sort-Object { $_.days })
    $noAlarm = @($enabled | Where-Object { $_.status -eq 'NeverFired' })
    $alarmOff = @($enabled | Where-Object { $_.status -eq 'Unknown' })
    $retiredRules = @($Ctx.rules | Where-Object { @($_.issues | Where-Object { $_ -match '^Retired' }).Count })
    $badRules = @($Ctx.rules | Where-Object { @($_.issues | Where-Object { $_ -match '^(Unknown|Incomplete|Unreadable|Deprecated)' }).Count })
    $threatGaps = @($parents | Where-Object { $_.rolled -ne 'validated' -and (& $threatCount $_) -gt 0 } |
        Sort-Object @{ Expression = { & $threatCount $_ }; Descending = $true }, @{ Expression = { $_.rolledScore } }, @{ Expression = { $_.name } })

    $wordToStatus = @{}
    foreach ($s in $script:StatusWord.Keys) { $wordToStatus[$script:StatusWord[$s]] = $s }
    $b = New-Object System.Text.StringBuilder
    $nxt = { $script:WordSection++; '{0:00}' -f $script:WordSection }
    $script:WordSection = 0
    $add = { param($x) [void]$b.Append($x) }
    $strong = $script:W.Strong
    $muted = $script:W.Muted

    # ---------------- Cover block
    & $add (New-TextPara 'EXECUTIVE BRIEFING' @{ size = 8; colour = $script:W.Green; bold = $true; font = $script:W.SansBold; spacing = 1.2 } @{ before = 6; after = 0 })
    $title = if ($Ctx.soc) { 'SOC Performance and Detection Coverage' } else { 'MITRE ATT&CK Detection Coverage' }
    & $add (New-TextPara $title @{ size = 24; colour = $strong; font = $script:W.SansBold } @{ after = 2; line = 1.05 })
    $meta = ''
    foreach ($pair in @(@('Deployment ', $Ctx.deployment), @('     Generated ', $Ctx.generated), @('     ATT&CK ', "v$($attack['version'])"), @('     Sector ', $(if ($sector) { $sector } else { 'All' })))) {
        $meta += (New-Run $pair[0] @{ size = 9; colour = $muted }) + (New-Run ([string]$pair[1]) @{ size = 9; bold = $true })
    }
    & $add (New-Para $meta @{ after = 14; rule = $script:W.Line })

    if ($Ctx.soc) {
        New-LrSocSection $Ctx $add $nxt
        & $add (New-SectionHeading (& $nxt) 'Detection coverage' 'MITRE ATT&CK at a glance')
    }

    $scoreRuns = (New-Run ([string]$score) @{ size = 38; colour = $strong; font = $script:W.SansBold }) + (New-Run ' / 100' @{ size = 11; colour = $muted })
    $left = (New-TextPara 'COVERAGE SCORE' @{ size = 7; colour = $muted; bold = $true; font = $script:W.SansBold; spacing = 0.6 } @{ after = 0 }) + (New-Para $scoreRuns @{ after = 0; line = 1.0 })
    $right = (New-TextPara 'POSTURE' @{ size = 7; colour = $muted; bold = $true; font = $script:W.SansBold; spacing = 0.6 } @{ after = 2 }) +
             (New-TextPara $rating @{ size = 16; colour = $ratingColour; font = $script:W.SansBold } @{ after = 6; line = 1.0 }) +
             (New-Gauge $score 4.35) +
             (New-TextPara 'Average technique score across all ATT&CK techniques. Scores reward detections with evidence that they fire, not just a mapping.' @{ size = 7.5; colour = $muted } @{ after = 0; before = 6 }) +
             (New-Para ((New-Run 'Counting validated detections only: ' @{ size = 7.5; colour = $muted }) + (New-Run "$([int]$k.validatedScore) / 100" @{ size = 7.5; bold = $true })) @{ after = 0; before = 2 })
    & $add (New-Table @(2.3, 4.77) @(New-Row @(
        (New-Cell 2.3 $left @{ fill = $script:W.Panel; borders = @{ left = @($script:W.Green, 18) }; margins = @(160, 160, 200, 200) }),
        (New-Cell 4.77 $right @{ fill = $script:W.Panel; margins = @(160, 160, 200, 200) })
    ) @{ noSplit = $true }))
    & $add (New-Para '' @{ after = 6 })
    & $add (New-KpiTiles @(
        @('Techniques covered', "$covPct%", "$covered/$n parent techniques have an enabled rule", $script:W.Accent, $covPct),
        @('Validated', "$valPct%", "$validated techniques have a rule that raised an alarm in the last $stale days", $script:W.Green, $valPct),
        @('Rules alarming', "$($k.rulesActive)/$($k.enabledRules)", "enabled rules raised an alarm in the last $stale days", $script:W.Accent, $(if ($k.enabledRules) { [math]::Round($k.rulesActive / $k.enabledRules * 100, 1) } else { 0 })),
        @('Unproven coverage', [string]$unproven, 'covered techniques relying on quiet rules or rules with no alarm on record', $script:W.Low, $null)
    ))

    # ---------------- Situation
    & $add (New-SectionHeading (& $nxt) 'Situation report' 'Where we stand')
    & $add (New-RichPara "LogRhythm AI Engine rules map to **$covered of $n** MITRE ATT&CK techniques ($covPct%), based on the technique IDs in their names. Only **$validated ($valPct%)** are backed by a rule that has raised an alarm in the last $stale days; the remaining **$unproven** covered techniques depend on detections that are unproven or have gone quiet. The overall MITRE ATT&CK Coverage Score is **$score/100**, a posture of **$($rating.ToLowerInvariant())**.")
    $alarmOffText = if ($alarmOff.Count) { ", and **$(Get-Plural $alarmOff.Count 'rule has' 'rules have')** alarming switched off, so their firing cannot be checked" } else { '' }
    & $add (New-RichPara "Of $($k.enabledRules) enabled AI Engine rules, **$($k.rulesActive) raised alarms** in the last $stale days, **$($k.rulesQuiet) have gone quiet** and **$($k.rulesNeverFired) have no alarm on record** in the last $($Ctx.alarmDays) days$alarmOffText. Quiet rules are the priority signal for the SOC: a detection that used to fire and has stopped usually means a log source has dropped, an MPE rule has changed, or the rule logic has drifted away from the environment.")
    if ($k.rulesAutoDisabled) { & $add (New-RichPara "**$(Get-Plural $k.rulesAutoDisabled 'rule is' 'rules are')** suspended or paused, with no coverage until restored.") }
    if ($strongest.Count -and $weakest.Count) {
        $st = Join-Names @($strongest | ForEach-Object { "$($_.name) ($([math]::Round($_.coveredPct))%)" })
        $we = Join-Names @($weakest | ForEach-Object { "$($_.name) ($([math]::Round($_.coveredPct))%)" })
        & $add (New-RichPara "Coverage is strongest in **$st** and weakest in **$we**. Gaps in early-stage tactics give attackers room to establish themselves before anything alerts; gaps late in the chain mean the first signal may be the impact itself.")
    }
    if ($threatGaps.Count) {
        $who = if ($sector) { "$($inSector.Count) threat groups MITRE associates with $sector" } else { "$($groups.Count) threat groups tracked by MITRE ATT&CK" }
        $top = Join-Names @($threatGaps | Select-Object -First 3 | ForEach-Object { "$($_.name) ($($_.id))" })
        & $add (New-RichPara "Against the $who, the most widely used techniques without validated coverage are **$top**. These are where an intrusion is most likely to go unseen.")
    }
    $hygiene = @()
    if ($k.noMitreTag) { $hygiene += "$(Get-Plural $k.noMitreTag 'enabled rule has' 'enabled rules have') no technique ID in the name" }
    if ($badRules.Count) { $hygiene += "$(Get-Plural $badRules.Count 'rule has' 'rules have') a technique ID that could not be fully read" }
    if ($hygiene.Count) { & $add (New-RichPara ("**" + (Join-Names $hygiene) + ".** These detections may work, but they count only partly, or not at all, until the names are corrected.")) }
    if ($retiredRules.Count) { & $add (New-RichPara "**$(Get-Plural $retiredRules.Count 'rule uses' 'rules use') technique IDs that ATT&CK has retired.** These are counted under the replacement ID in this report, and the rule names should be updated.") }
    if ($Ctx.prev) {
        $prevWhen = $Ctx.prev['generatedAt']
        $prevScore = $Ctx.prev['kpis']['coverageScore']
        $delta = if ($null -ne $prevScore) { " (score $prevScore to $score)" } else { '' }
        if (@($Ctx.changes).Count) {
            $counts = @($Ctx.changes | Group-Object { $_.change } | ForEach-Object { "$($_.Count) x $($_.Name.ToLowerInvariant())" })
            & $add (New-RichPara "**Since the last run on $prevWhen$delta**: $(Join-Names $counts).")
        }
        else { & $add (New-TextPara "No changes since the last run on $prevWhen$delta." @{ colour = $muted }) }
    }
    if ($k.rulesNeverFired -or $k.rulesQuiet) {
        & $add (New-Callout 'Bottom line' "Breadth is $covPct%, proof is $valPct%. The fastest, cheapest gain is not new content: it is proving the rules with no alarm on record ($($k.rulesNeverFired)) using Echo, and restoring the rules that have gone quiet ($($k.rulesQuiet)). That alone could lift validated coverage towards $covPct%.")
    }
    else { & $add (New-Callout 'Bottom line' 'Every mapped detection with alarming on is firing. The next gains come from new content for the uncovered techniques.') }

    # ---------------- Tactics
    & $add (New-SectionHeading (& $nxt) 'Coverage by tactic' 'Kill-chain coverage')
    $tw = @(0.7, 1.75, 0.75, 0.75, 3.12)
    $tRows = New-Object System.Collections.Generic.List[string]
    $tHead = 'ID', 'Tactic', 'Covered', 'Valid.', 'Validated (green) + unproven (blue)'
    $headCells = for ($i = 0; $i -lt 5; $i++) {
        New-Cell $tw[$i] (New-TextPara $tHead[$i].ToUpperInvariant() @{ size = 7; colour = $muted; bold = $true; font = $script:W.SansBold; spacing = 0.5 } @{ after = 0; keep = $true }) @{ fill = $script:W.Panel2; borders = @{ bottom = @($script:W.Line, 8) }; margins = @(70, 70, 100, 100) }
    }
    $tRows.Add((New-Row @($headCells) @{ header = $true; noSplit = $true }))
    foreach ($tac in $tactics) {
        $o = @{ fill = $script:W.Bg; borders = @{ bottom = @($script:W.Line, 4) }; margins = @(60, 60, 100, 100); valign = 'center' }
        $tRows.Add((New-Row @(
            (New-Cell $tw[0] (New-TextPara $tac.id @{ size = 8; colour = $muted; font = $script:W.Mono } @{ after = 0 }) $o),
            (New-Cell $tw[1] (New-TextPara $tac.name @{ size = 8.5 } @{ after = 0 }) $o),
            (New-Cell $tw[2] (New-TextPara "$($tac.covered)/$($tac.total)" @{ size = 8; font = $script:W.Mono } @{ after = 0 }) $o),
            (New-Cell $tw[3] (New-TextPara "$($tac.validated)" @{ size = 8; colour = $script:W.High; font = $script:W.Mono } @{ after = 0 }) $o),
            (New-Cell $tw[4] (New-Bar @(@($tac.validatedPct, $script:W.High), @(($tac.coveredPct - $tac.validatedPct), $script:W.Accent)) 2.9 0.09) $o)
        ) @{ noSplit = $true }))
    }
    & $add (New-Table $tw $tRows.ToArray())
    & $add (New-Para '' @{ after = 6 })

    # ---------------- Sub-techniques
    $subsAll = @(foreach ($p in $parents) { foreach ($s in @($p.subs)) { [pscustomobject]@{ s = $s; p = $p } } })
    if ($subsAll.Count) {
        & $add (New-SectionHeading (& $nxt) 'Sub-technique depth' 'How deep does the coverage go?')
        & $add (New-RichPara "LogRhythm rule names can carry sub-technique IDs, so coverage can be measured below the technique level. **$($k.subsCovered) of $($k.subsTotal)** sub-techniques ($($k.subsCoveredPct)%) have a rule tagged with their ID, and **$($k.subsValidated)** of them have raised an alarm in the last $stale days. $(if ($k.parentsViaSubOnly) { "**$(Get-Plural $k.parentsViaSubOnly 'technique is' 'techniques are')** covered only through a sub-technique rule. " })A technique counts as covered when any of its sub-techniques is, so the sub-technique view shows which variants of an attack would still go unseen.")
        & $add (New-KpiTiles @(
            @('Sub-techniques covered', "$($k.subsCoveredPct)%", "$($k.subsCovered)/$($k.subsTotal) have a rule tagged with their ID", $script:W.Accent, $k.subsCoveredPct),
            @('Validated', "$($k.subsValidatedPct)%", "$($k.subsValidated) sub-techniques have a rule that raised an alarm in the last $stale days", $script:W.Green, $k.subsValidatedPct),
            @('Rules tagged by sub-technique', [string]$k.subTechniqueTags, "of $($k.rulesTagged) rules with a technique ID", $script:W.Mid, $null),
            @('Covered via sub-technique', [string]$k.parentsViaSubOnly, 'techniques covered only through a sub-technique rule', $script:W.Low, $null)
        ))
        $deepen = @($subsAll | Where-Object { $_.s.status -eq 'none' -and $_.p.rolled -ne 'none' -and (& $threatCount $_.s) -gt 0 } |
            Sort-Object @{ Expression = { & $threatCount $_.s }; Descending = $true }, @{ Expression = { $_.s.id } } | Select-Object -First 12)
        if ($deepen.Count) {
            & $add (New-TextPara 'Sub-technique gaps under techniques that are already covered, ranked by threat-group use. These are the variants of a covered attack that would still go unseen:' @{ size = 9; colour = $muted } @{ after = 4; keep = $true })
            $rows = @($deepen | ForEach-Object { , @($_.s.id, $_.s.fullName, "$(& $threatCount $_.s)/$($inSector.Count)", $script:StatusWord[$_.p.rolled]) })
            & $add (New-DataTable @('ID', 'Sub-technique', 'Groups', 'Technique status') $rows @(0.95, 4.02, 0.75, 1.35) @(0, 2) @{ 3 = { param($v) $script:StatusColour[$wordToStatus[$v]] } })
        }
    }

    # ---------------- Threat exposure
    $thTitle = if ($sector) { "What attackers targeting $sector use" } else { 'What attackers use most' }
    & $add (New-SectionHeading (& $nxt) 'Threat exposure' $thTitle)
    $intro = if ($sector) { "$($inSector.Count) threat groups in MITRE ATT&CK v$($attack['version']) have descriptions associating them with $sector. " } else { "MITRE ATT&CK v$($attack['version']) documents technique use by $($groups.Count) threat groups. " }
    & $add (New-TextPara ($intro + 'The techniques below are used by the most of those groups and do not yet have validated coverage.') @{ size = 9.5 })
    $rows = @($threatGaps | Select-Object -First 12 | ForEach-Object { , @($_.id, $_.name, "$(& $threatCount $_)/$($inSector.Count)", $script:StatusWord[$_.rolled], $_.rolledScore) })
    & $add (New-DataTable @('ID', 'Technique', 'Groups', 'Status', 'Score') $rows @(0.75, 3.47, 0.8, 1.35, 0.7) @(0, 2, 4) @{ 3 = { param($v) $script:StatusColour[$wordToStatus[$v]] } })
    if ($sector) {
        $topGroups = @($inSector | Sort-Object { -@($groups[$_]['techniques']).Count } | Select-Object -First 8 | ForEach-Object { $groups[$_]['name'] })
        & $add (New-TextPara ('Most active groups associated with the sector: ' + ($topGroups -join ', ') + '.') @{ size = 8.5; colour = $muted })
    }
    & $add (New-TextPara "Sector association is matched from keywords in MITRE's group descriptions; MITRE does not tag groups by sector." @{ size = 7.5; colour = $muted; italic = $true })

    # ---------------- Validation plan
    & $add (New-SectionHeading (& $nxt) 'Validation plan' 'Prove it fires - with Echo')
    & $add (New-RichPara '**A rule with no alarm on record is a hypothesis, not a detection.** Use **Echo** to replay representative logs for each technique into the pipeline and confirm the full chain end to end: log source, Data Processor, MPE rule, AI Engine rule, alarm. Every rule proven this way moves its techniques from unvalidated to validated, and repeating the same use cases after changes gives the SOC a regression test for its detection content.')
    $weightOf = {
        param($r)
        $best = 0
        foreach ($id in $r.techniques) {
            $pid2 = $id.Split('.')[0]
            $rec = $parents | Where-Object { $_.id -eq $pid2 } | Select-Object -First 1
            if ($rec) { $c = & $threatCount $rec; if ($c -gt $best) { $best = $c } }
        }
        $best
    }
    $tagged = @($noAlarm | Where-Object { $_.techniques.Count })
    if ($tagged.Count) {
        $ranked = @($tagged | ForEach-Object { [pscustomobject]@{ r = $_; w = (& $weightOf $_) } } | Sort-Object @{ Expression = { $_.w }; Descending = $true }, @{ Expression = { $_.r.name } } | Select-Object -First 12)
        & $add (New-TextPara 'Recommended Echo replay order (rules with no alarm on record, ranked by the threat activity of the techniques they detect):' @{ size = 9; colour = $muted } @{ after = 4; keep = $true })
        $techNames = @{}
        foreach ($t in $attack['techniques']) { $techNames[$t['id']] = $t['name'] }
        $rows = @($ranked | ForEach-Object { , @($_.r.name, (@($_.r.techniques | Select-Object -First 3) -join ', '), $_.w, "Emulate $($_.r.techniques[0]) $($techNames[$_.r.techniques[0]])") })
        & $add (New-DataTable @('Rule', 'Techniques', 'Groups', 'Echo action') $rows @(3.0, 1.25, 0.62, 2.2) @(1, 2))
    }
    else { & $add (New-TextPara 'Every enabled rule with alarming on has raised an alarm. Schedule Echo regression runs to keep it that way.' @{ size = 9.5 }) }

    # ---------------- Rule health
    & $add (New-SectionHeading (& $nxt) 'Detection health' 'Are the detections alive?')
    & $add (New-KpiTiles @(
        @('Active', [string]$k.rulesActive, "raised an alarm in the last $stale days", $script:W.High, $null),
        @('Gone quiet', [string]$k.rulesQuiet, 'alarmed before, silent now - check log sources', $script:W.Mid, $null),
        @('No alarm on record', [string]$k.rulesNeverFired, "alarming on, nothing in $($Ctx.alarmDays) days", $script:W.Low, $null),
        @('Alarming off', [string]$k.rulesUnknown, 'firing cannot be checked', $(if ($k.rulesUnknown) { $script:W.Amber } else { $script:W.Line }), $null)
    ))
    if ($quiet.Count) {
        & $add (New-TextPara 'Most recently gone quiet - most likely to be a broken pipeline rather than a rare behaviour:' @{ size = 9; colour = $muted } @{ after = 4; keep = $true })
        $rows = @($quiet | Select-Object -First 10 | ForEach-Object { , @($_.name, $_.last.Substring(0, 10), "$($_.days)d", $_.times, ($_.techniques -join ', ')) })
        & $add (New-DataTable @('Rule', 'Last alarm', 'Silent', 'Alarms', 'Techniques') $rows @(3.2, 0.9, 0.55, 0.62, 1.8) @(1, 2, 3, 4))
    }
    # Enabled rules with no technique ID: a work list for tagging. Rules that raise alarms come first, as they are proven detections the score leaves out.
    $untagged = @($enabled | Where-Object { @($_.issues | Where-Object { $_ -match '^No technique ID' }).Count } |
        Sort-Object @{ Expression = { [int]$_.times }; Descending = $true }, @{ Expression = { $_.name } })
    if ($untagged.Count) {
        $statusText = @{ Active = 'Active'; Quiet = 'Gone quiet'; NeverFired = 'No alarm on record'; Unknown = 'Alarming off'; Suspended = 'Suspended' }
        $firing = @($untagged | Where-Object { $_.status -eq 'Active' }).Count
        $lead = "**$(Get-Plural $untagged.Count 'enabled rule has' 'enabled rules have') no technique ID in the name**, so $(if ($untagged.Count -eq 1) { 'it does' } else { 'they do' }) not count towards coverage."
        if ($firing) { $lead += " $(Get-Plural $firing 'of them is' 'of them are') raising alarms: proven detections that the Coverage Score leaves out until $(if ($firing -eq 1) { 'it is' } else { 'they are' }) tagged." }
        & $add (New-RichPara $lead @{ before = 6; keep = $true })
        $rows = @($untagged | Select-Object -First 15 | ForEach-Object { , @($_.name, $(if ($statusText.ContainsKey([string]$_.status)) { $statusText[[string]$_.status] } else { [string]$_.status }), $_.times, $(if ($_.last) { ([string]$_.last).Substring(0, 10) } else { '-' })) })
        & $add (New-DataTable @('Rule with no technique ID', 'Status', 'Alarms', 'Last alarm') $rows @(4.2, 1.27, 0.7, 0.9) @(2, 3))
        if ($untagged.Count -gt 15) { & $add (New-TextPara "... and $($untagged.Count - 15) more. The Rules tab of the HTML report lists them all (filter: No technique ID)." @{ size = 8.5; colour = $muted } @{ after = 6 }) }
    }

    # ---------------- Log sources
    $dark = @()
    if ($Ctx.surface) {
        $products = @($Ctx.surface.products)
        $sum = { param($list, $field) $t = 0; foreach ($x in $list) { $t += $x[$field] }; $t }
        $dark = @($products | Where-Object { $_.status -eq 'Gone dark' } | Sort-Object @{ Expression = { $_.total }; Descending = $true }, @{ Expression = { $_.product } })
        $partial = @($products | Where-Object { $_.status -eq 'Partly silent' } | Sort-Object @{ Expression = { $_.silent }; Descending = $true }, @{ Expression = { $_.product } })
        $never = @($products | Where-Object { $_.status -eq 'Never logged' })
        $working = @($products | Where-Object { $_.status -eq 'Receiving' })
        $days = $Ctx.silentDays
        & $add (New-SectionHeading (& $nxt) 'Log sources' 'Is the data reaching the detections?')
        $text = "**$(& $sum $products 'receiving') of $(& $sum $products 'total') active log sources** sent logs in the last $days days, across $($products.Count) log source types. "
        if ($dark.Count) { $text += "**$(Get-Plural $dark.Count 'type has' 'types have') gone dark**, so any rules reading that data cannot fire. " }
        if ($partial.Count) { $text += "$(Get-Plural $partial.Count 'more type is' 'more types are') partly silent. " }
        & $add (New-RichPara $text)
        & $add (New-KpiTiles @(
            @('Gone dark', [string]$dark.Count, "log source types with nothing in $days days", $(if ($dark.Count) { $script:W.Red } else { $script:W.Line }), $null),
            @('Partly silent', [string]$partial.Count, "$(& $sum $partial 'silent') log sources stopped", $(if ($partial.Count) { $script:W.Mid } else { $script:W.Line }), $null),
            @('Never logged', [string]$never.Count, "$(& $sum $never 'total') log sources have never sent a log", $(if ($never.Count) { $script:W.Low } else { $script:W.Line }), $null),
            @('Receiving', [string]$working.Count, 'log source types all sending', $script:W.High, $null)
        ))
        if ($dark.Count) {
            & $add (New-TextPara 'Log source types that have gone dark:' @{ size = 9; colour = $muted } @{ after = 4; keep = $true })
            & $add (New-DataTable @('Log source type', 'Log sources', 'Last log', 'Silent') @($dark | Select-Object -First 10 | ForEach-Object { , @($_.product, $_.total, $(if ($_.lastLog) { $_.lastLog.Substring(0, 10) } else { '-' }), "$($_.days)d") }) @(3.9, 1.0, 1.2, 0.97) @(1, 2, 3))
        }
        if ($partial.Count) {
            & $add (New-TextPara 'Log source types with some log sources stopped:' @{ size = 9; colour = $muted } @{ after = 4; keep = $true })
            & $add (New-DataTable @('Log source type', 'Sending', 'Stopped') @($partial | Select-Object -First 8 | ForEach-Object { , @($_.product, $_.receiving, $_.silent) }) @(5.07, 1.0, 1.0) @(1, 2))
        }
    }

    # ---------------- Actions
    & $add (New-SectionHeading (& $nxt) 'Recommended actions' 'Next 30 days')
    $actions = New-Object System.Collections.Generic.List[object]
    if ($Ctx.soc -and $Ctx.soc['kpis']['notOpened']) { $actions.Add(@('Clear the alarm backlog', "$(Get-Plural ([int]$Ctx.soc['kpis']['notOpened']) 'AI Engine alarm' 'AI Engine alarms') from the last $($Ctx.soc['days']) days $(if ([int]$Ctx.soc['kpis']['notOpened'] -eq 1) { 'is' } else { 'are' }) still open and $(if ([int]$Ctx.soc['kpis']['notOpened'] -eq 1) { 'has' } else { 'have' }) not been looked at by an analyst. Triage these first: an alarm nobody has looked at gives no protection.")) }
    if ($dark.Count) { $actions.Add(@('Restore log sources', "Log source types gone dark: $(Join-Names @($dark | Select-Object -First 3 | ForEach-Object { $_.product })). Check the agent, collection and log forwarding for each, or retire the log sources and rules if the system is gone.")) }
    if ($quiet.Count) { $actions.Add(@('Restore quiet detections', "Investigate the rules that have stopped firing ($($quiet.Count)), starting with $(Join-Names @($quiet | Select-Object -First 3 | ForEach-Object { $_.name })). Confirm the log sources are still sending and parsing.")) }
    if ($noAlarm.Count) { $actions.Add(@('Validate with Echo', "Run Echo replays for the rules with no alarm on record ($($noAlarm.Count)), in the order above. Target: validated coverage from $valPct% towards $covPct%.")) }
    if ($alarmOff.Count) { $actions.Add(@('Turn on alarming', "Enable alarming on the rules where it is off ($($alarmOff.Count)), or accept that this report cannot confirm they fire.")) }
    $uncovered = @($threatGaps | Where-Object { $_.rolled -eq 'none' } | Select-Object -First 3)
    if ($uncovered.Count) {
        $target = if ($sector) { " - used by the most groups targeting $sector" } else { '' }
        $actions.Add(@('Close the highest-threat gaps', "Build or enable content for $(Join-Names @($uncovered | ForEach-Object { "$($_.name) ($($_.id))" }))$target."))
    }
    if ($retiredRules.Count -or $badRules.Count) { $actions.Add(@('Correct rule names', "Update the rule names with retired, incomplete or unknown technique IDs ($($retiredRules.Count + $badRules.Count)). The Rules tab of the HTML report lists each one.")) }
    if ($k.noMitreTag) { $actions.Add(@('Tag untagged rules', "Add a technique ID to the names of the enabled rules that have none ($($k.noMitreTag)), listed under Detection health. Start with the ones raising alarms: they are working detections the score does not count yet.")) }
    $actions.Add(@('Track it', 'Re-run this report on a schedule (for example weekly) so rules that stop firing are caught within days, not discovered during an incident.'))
    $i = 0
    foreach ($a in $actions) {
        $i++
        $runs = (New-Run "$i.  " @{ font = $script:W.SansBold; colour = $script:W.Green; bold = $true }) + (New-Run "$($a[0]).  " @{ font = $script:W.SansBold; colour = $strong; bold = $true }) + (New-Run $a[1])
        & $add (New-Para $runs @{ after = 6 })
    }

    # ---------------- Methodology
    & $add (New-SectionHeading (& $nxt) 'Methodology' 'How to read this briefing')
    $method = @(
        "Technique score (0-100): Validated (a mapped rule raised an alarm in the last $stale days) 75-100; Quiet (alarmed before, not recently) 50-74; Unvalidated (no alarm on record, or alarming off) 20-49; Not covered 0. Each additional rule in the same state adds 5 points within its band. A parent technique takes the best score of its own and its sub-techniques' rules.",
        'Coverage Score: the average technique score across all ATT&CK parent techniques. It measures proven detection, so it is deliberately lower than raw mapping coverage.',
        "Mapping: a rule maps to a technique or sub-technique when its name contains the ID (for example _T1078 or _T1078.004); a sub-technique also counts towards its parent. Rules without an ID are not counted, so coverage depends on naming discipline. Firing evidence comes from alarms in the last $($Ctx.alarmDays) days, so a rule that fires without raising an alarm cannot be validated here.",
        'Sources: AI Engine rules and alarm history from the LogRhythm databases, log source health from the Admin API, and the MITRE ATT&CK Enterprise dataset for techniques and threat groups. Only enabled AI Engine rules are counted.',
        $(if ($Ctx.soc) { "SOC performance covers the last $($Ctx.soc['days']) days, compared with the $($Ctx.soc['days']) days before, using the same definitions as the LogRhythm Grafana alarming dashboard. MTTD is the average time from an AI Engine alarm being raised to an analyst first opening it; MTTR is the average time from raised to closed, not counting auto-closed alarms. Alarms are counted from the alarm database, cases from Case Management, logs processed from the LogMart statistics, priority from the AI Engine event behind each alarm, and analyst actions from the wording of alarm history comments." } else { '' }),
        'The interactive HTML report produced alongside this document contains the full matrix, every rule and technique, and lets each reader tailor the view to their sector and platforms.',
        "Generated by LogRhythm Outcomes Navigator v$($Ctx.version)."
    )
    foreach ($m in @($method | Where-Object { $_ })) { & $add (New-TextPara $m @{ size = 8.5; colour = $muted } @{ after = 5 }) }
    foreach ($note in $Ctx.dataNotes) { & $add (New-TextPara "Data note: $note" @{ size = 8.5; colour = $script:W.Amber } @{ after = 5 }) }
    & $add (New-TextPara $script:MitreNotice @{ size = 6.5; colour = '9AA1AC' } @{ after = 0; before = 10; line = 1.2 })

    # ---------------- Package
    $ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"'
    $head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    $sectPr = "<w:sectPr><w:headerReference w:type=`"default`" r:id=`"rIdH`"/><w:footerReference w:type=`"default`" r:id=`"rIdF`"/><w:pgSz w:w=`"$(ConvertTo-Dxa 8.27)`" w:h=`"$(ConvertTo-Dxa 11.69)`"/><w:pgMar w:top=`"$(ConvertTo-Dxa 0.75)`" w:right=`"$(ConvertTo-Dxa 0.6)`" w:bottom=`"$(ConvertTo-Dxa 0.6)`" w:left=`"$(ConvertTo-Dxa 0.6)`" w:header=`"$(ConvertTo-Dxa 0.3)`" w:footer=`"$(ConvertTo-Dxa 0.3)`" w:gutter=`"0`"/></w:sectPr>"
    $document = "$head<w:document $ns><w:body>$($b.ToString())$sectPr</w:body></w:document>"

    $hasLogo = $null -ne $Ctx.logoBytes
    $picture = ''
    if ($hasLogo) {
        Add-Type -AssemblyName System.Drawing
        $logoStream = New-Object IO.MemoryStream (, [byte[]]$Ctx.logoBytes)
        $img = [Drawing.Image]::FromStream($logoStream)
        $ratio = $img.Width / $img.Height
        $img.Dispose()
        $logoStream.Dispose()
        $cy = [int](0.16 * 914400)
        $cx = [int]($cy * $ratio)
        $picture = "<w:r><w:drawing><wp:inline distT=`"0`" distB=`"0`" distL=`"0`" distR=`"0`"><wp:extent cx=`"$cx`" cy=`"$cy`"/><wp:docPr id=`"1`" name=`"Logo`" descr=`"Logo`"/><a:graphic><a:graphicData uri=`"http://schemas.openxmlformats.org/drawingml/2006/picture`"><pic:pic><pic:nvPicPr><pic:cNvPr id=`"1`" name=`"logo.png`"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=`"rIdLogo`"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=`"0`" y=`"0`"/><a:ext cx=`"$cx`" cy=`"$cy`"/></a:xfrm><a:prstGeom prst=`"rect`"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>" + (New-Run '  ' @{ size = 8.5 })
    }
    $headerRuns = $picture + (New-Run 'LOGRHYTHM SIEM' @{ size = 8.5; colour = $strong; bold = $true; font = $script:W.SansBold; spacing = 1.2 }) +
        (New-Run $(if ($Ctx.soc) { '   |   SOC and MITRE ATT&CK Briefing' } else { '   |   MITRE ATT&CK Coverage Briefing' }) @{ size = 8.5; colour = $muted }) + (New-Run "   |   $($Ctx.deployment)  -  $($Ctx.generated.Substring(0, 10))" @{ size = 8; colour = $muted })
    $header = "$head<w:hdr $ns>$(New-Para $headerRuns @{ after = 0; rule = $script:W.Line })</w:hdr>"
    $pageField = '<w:r><w:rPr><w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/><w:color w:val="6B7280"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:rPr><w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/><w:color w:val="6B7280"/><w:sz w:val="15"/></w:rPr><w:instrText xml:space="preserve">PAGE</w:instrText></w:r><w:r><w:rPr><w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/><w:color w:val="6B7280"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/><w:color w:val="6B7280"/><w:sz w:val="15"/></w:rPr><w:t>1</w:t></w:r><w:r><w:rPr><w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/><w:color w:val="6B7280"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r>'
    $footer = "$head<w:ftr $ns>$(New-Para ((New-Run 'Confidential  -  Internal security use  -  Page ' @{ size = 7.5; colour = $muted }) + $pageField) @{ after = 0 })</w:ftr>"
    $styles = "$head<w:styles xmlns:w=`"http://schemas.openxmlformats.org/wordprocessingml/2006/main`"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=`"Segoe UI`" w:hAnsi=`"Segoe UI`" w:cs=`"Segoe UI`" w:eastAsia=`"Segoe UI`"/><w:color w:val=`"2B2F36`"/><w:sz w:val=`"20`"/><w:szCs w:val=`"20`"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type=`"paragraph`" w:default=`"1`" w:styleId=`"Normal`"><w:name w:val=`"Normal`"/><w:qFormat/></w:style><w:style w:type=`"table`" w:default=`"1`" w:styleId=`"TableNormal`"><w:name w:val=`"Normal Table`"/><w:tblPr><w:tblInd w:w=`"0`" w:type=`"dxa`"/><w:tblCellMar><w:top w:w=`"0`" w:type=`"dxa`"/><w:left w:w=`"0`" w:type=`"dxa`"/><w:bottom w:w=`"0`" w:type=`"dxa`"/><w:right w:w=`"0`" w:type=`"dxa`"/></w:tblCellMar></w:tblPr></w:style></w:styles>"
    $types = "$head<Types xmlns=`"http://schemas.openxmlformats.org/package/2006/content-types`"><Default Extension=`"rels`" ContentType=`"application/vnd.openxmlformats-package.relationships+xml`"/><Default Extension=`"xml`" ContentType=`"application/xml`"/><Default Extension=`"png`" ContentType=`"image/png`"/><Override PartName=`"/word/document.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml`"/><Override PartName=`"/word/styles.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml`"/><Override PartName=`"/word/header1.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml`"/><Override PartName=`"/word/footer1.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml`"/><Override PartName=`"/docProps/core.xml`" ContentType=`"application/vnd.openxmlformats-package.core-properties+xml`"/></Types>"
    $rootRels = "$head<Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`"><Relationship Id=`"rId1`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument`" Target=`"word/document.xml`"/><Relationship Id=`"rId2`" Type=`"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties`" Target=`"docProps/core.xml`"/></Relationships>"
    $docRels = "$head<Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`"><Relationship Id=`"rIdS`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles`" Target=`"styles.xml`"/><Relationship Id=`"rIdH`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header`" Target=`"header1.xml`"/><Relationship Id=`"rIdF`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer`" Target=`"footer1.xml`"/></Relationships>"
    $headerRels = "$head<Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`">$(if ($hasLogo) { '<Relationship Id="rIdLogo" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/logo.png"/>' })</Relationships>"
    $created = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $core = "$head<cp:coreProperties xmlns:cp=`"http://schemas.openxmlformats.org/package/2006/metadata/core-properties`" xmlns:dc=`"http://purl.org/dc/elements/1.1/`" xmlns:dcterms=`"http://purl.org/dc/terms/`" xmlns:xsi=`"http://www.w3.org/2001/XMLSchema-instance`"><dc:title>MITRE ATT&amp;CK Coverage - Executive Briefing</dc:title><dc:subject>LogRhythm detection coverage</dc:subject><dc:creator>LogRhythm Outcomes Navigator</dc:creator><dcterms:created xsi:type=`"dcterms:W3CDTF`">$created</dcterms:created></cp:coreProperties>"

    if (Test-Path $Path) { Remove-Item $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $parts = [ordered]@{
            '[Content_Types].xml' = $types; '_rels/.rels' = $rootRels; 'word/document.xml' = $document; 'word/styles.xml' = $styles
            'word/header1.xml' = $header; 'word/footer1.xml' = $footer; 'word/_rels/document.xml.rels' = $docRels
            'word/_rels/header1.xml.rels' = $headerRels; 'docProps/core.xml' = $core
        }
        foreach ($name in $parts.Keys) {
            $entry = $zip.CreateEntry($name)
            $stream = $entry.Open()
            $bytes = $script:Utf8NoBom.GetBytes($parts[$name])
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Dispose()
        }
        if ($hasLogo) {
            $stream = $zip.CreateEntry('word/media/logo.png').Open()
            $stream.Write($Ctx.logoBytes, 0, $Ctx.logoBytes.Length)
            $stream.Dispose()
        }
    }
    finally { $zip.Dispose() }
}
