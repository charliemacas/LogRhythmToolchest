<#
.SYNOPSIS
    End-to-end test of LogRhythmOutcomesNavigator.ps1 against a stand-in SQL connection. No SQL Server or LogRhythm needed.

.DESCRIPTION
    Copies the single-file script to a temporary folder and replaces only the SQL connection with one that returns real
    .NET data readers over made-up AI Engine rules and alarms. The script then runs as normal (with -NoSurface, so no
    API is used), and the test checks rule statuses, technique and sub-technique coverage, and the files written.
    Run it from any folder: .\Tests\Test-OutcomesNavigator.ps1   (add -KeepOutput to keep the reports it builds)
#>
[CmdletBinding()]
param([string]$Script = '', [switch]$KeepOutput)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Script) { $Script = Join-Path $root 'LogRhythmOutcomesNavigator.ps1' }
$work = Join-Path ([IO.Path]::GetTempPath()) ("lron-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null

# Rules: id, name, AlarmRuleID (empty = no alarm rule), RecordStatus, days since each alarm
$fake = @'
$script:FakeRules = @(
    , @(1, 'WIN_Credential dump from LSASS_T1003.001', 501, 1, @(2, 9))
    , @(2, 'NET_Internal port scan_T1046', 502, 1, @(75))
    , @(3, 'CLD_Cloud account sign-in from new country_T1078.004', 503, 1, @())
    , @(4, 'WIN_Scheduled task created_T1053.005', $null, 1, @())
    , @(5, 'WIN_Security tool stopped_T1562.001', 505, 1, @(4))
    , @(6, 'LIN_Unix shell abuse_T1059.004', 506, 2, @(3))
    , @(7, 'Untagged correlation rule', 507, 1, @(1))
    , @(8, 'WIN_Valid account misuse_T1078.00', 508, 1, @(5))
    , @(9, 'WIN_Remote services_T1021.001, T1021.002', 509, 1, @(6, 7, 8))
)
function New-FakeTable($Columns, $Rows) {
    $t = New-Object System.Data.DataTable
    foreach ($c in $Columns) { [void]$t.Columns.Add($c[0], $c[1]) }
    foreach ($r in $Rows) { [void]$t.Rows.Add($r) }
    return , $t
}
# SOC metrics, one stand-in result per tagged query
function New-FakeSocTable([string]$Name) {
    $today = (Get-Date).ToUniversalTime().Date
    $days = @(7..0 | ForEach-Object { $today.AddDays(-$_) })
    switch ($Name) {
        'totals' { return New-FakeTable @(@('Cur', [int]), @('Prev', [int]), @('OpenNow', [int])) @(, @(670, 640, 12)) }
        'mtt' { return New-FakeTable @(@('MttdCur', [double]), @('MttdPrev', [double]), @('MttdN', [int]), @('NotOpened', [int]), @('ClosedUnopened', [int]), @('MttrCur', [double]), @('MttrPrev', [double]), @('MttrN', [int])) @(, @(663.0, 720.0, 600, 3, 118, 1681.0, 1500.0, 500)) }
        'cases' { return New-FakeTable @(@('Cur', [int]), @('Prev', [int])) @(, @(63, 55)) }
        'logs' { return New-FakeTable @(@('Cur', [long]), @('Prev', [long])) @(, @([long]3400000000, [long]3600000000)) }
        'dailyAlarms' { $n = 118, 121, 125, 100, 123, 30, 20, 33; return New-FakeTable @(@('Day', [datetime]), @('N', [long])) @(for ($i = 0; $i -lt 8; $i++) { , @($days[$i], [long]$n[$i]) }) }
        'dailyCases' { $n = 3, 13, 13, 7, 10, 10, 4, 3; return New-FakeTable @(@('Day', [datetime]), @('N', [long])) @(for ($i = 0; $i -lt 8; $i++) { , @($days[$i], [long]$n[$i]) }) }
        'dailyLogs' { return New-FakeTable @(@('Day', [datetime]), @('N', [long])) @(for ($i = 0; $i -lt 8; $i++) { , @($days[$i], [long](400000000 + $i * 10000000)) }) }
        'priority' { return New-FakeTable @(@('Band', [string]), @('N', [long])) @(, @('Very High', [long]11); , @('High', [long]198); , @('Medium', [long]455); , @('Low', [long]6)) }
        'analysts' { return New-FakeTable @(@('Analyst', [string]), @('Closed', [int]), @('Opened', [int]), @('Working', [int]), @('Escalated', [int])) @(, @('Analyst One', 222, 52, 32, 0); , @('Analyst Two', 158, 38, 24, 1)) }
        'slowest' { return New-FakeTable @(@('Name', [string]), @('GeneratedOn', [datetime]), @('Response', [int]), @('Resolution', [int]), @('AlarmStatus', [int])) @(, @('AIE: MULTI_High number of failed logons_T1110.001', $today.AddHours(-30), 5400, 6100, 5); , @('AIE: WIN_Admin password changed_T1098', $today.AddHours(-50), 3700, $null, 1)) }
        default { throw "Unexpected SOC query: $Name" }
    }
}
function New-FakeConnection {
    $conn = New-Object psobject
    $conn | Add-Member ScriptMethod Dispose { }
    $conn | Add-Member ScriptMethod Open { }
    $conn | Add-Member ScriptMethod CreateCommand {
        $cmd = New-Object psobject
        $cmd | Add-Member NoteProperty CommandText ''
        $cmd | Add-Member NoteProperty CommandTimeout 0
        $cmd | Add-Member ScriptMethod ExecuteReader {
            $q = $this.CommandText
            if ($q -match '^/\* soc:(\w+) \*/') { return , (New-FakeSocTable $Matches[1]).CreateDataReader() }
            if ($q -match "TABLE_NAME = 'Alarm'") {
                return , (New-FakeTable @(@('COLUMN_NAME', [string]), @('DATA_TYPE', [string])) @(, @('AlarmID', 'bigint'); , @('AlarmRuleID', 'int'); , @('AlarmDate', 'datetime'))).CreateDataReader()
            }
            if ($q -match 'INFORMATION_SCHEMA') {
                $rows = @(foreach ($c in 'AIERuleID', 'Name', 'AlarmRuleID', 'RecordStatus', 'ExpirationDate', 'AIERuleGroup') { , @('dbo', 'AIERule', $c, 'x') })
                return , (New-FakeTable @(@('TABLE_SCHEMA', [string]), @('TABLE_NAME', [string]), @('COLUMN_NAME', [string]), @('DATA_TYPE', [string])) $rows).CreateDataReader()
            }
            if ($q -match 'MIN\(') {
                return , (New-FakeTable @(, @('OldestAlarm', [datetime])) @(, @(, (Get-Date).ToUniversalTime().AddDays(-80)))).CreateDataReader()
            }
            if ($q -match 'WITH \(NOLOCK\)') {
                $rows = @(foreach ($r in $script:FakeRules) {
                    if ($null -ne $r[2] -and @($r[4]).Count) { , @([int]$r[2], [long]@($r[4]).Count, (Get-Date).ToUniversalTime().AddDays(-[int](@($r[4]) | Measure-Object -Minimum).Minimum)) }
                })
                return , (New-FakeTable @(@('RuleKey', [int]), @('Alarms', [long]), @('LastAlarm', [datetime])) $rows).CreateDataReader()
            }
            if ($q -notmatch '^SELECT \[') { throw "Unexpected query: $q" }
            $all = 'AIERuleID', 'Name', 'AlarmRuleID', 'RecordStatus'
            $types = @{ AIERuleID = [int]; Name = [string]; AlarmRuleID = [int]; RecordStatus = [int] }
            $asked = @([regex]::Matches($q, '\[(\w+)\]') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $all -contains $_ })
            $rows = @(foreach ($r in $script:FakeRules) {
                $values = @{ AIERuleID = $r[0]; Name = $r[1]; AlarmRuleID = $(if ($null -eq $r[2]) { [DBNull]::Value } else { $r[2] }); RecordStatus = $r[3] }
                , @(foreach ($a in $asked) { $values[$a] })
            })
            return , (New-FakeTable @(foreach ($a in $asked) { , @($a, $types[$a]) }) $rows).CreateDataReader()
        }
        return $cmd
    }
    return $conn
}

'@

$text = [IO.File]::ReadAllText($Script)
$marker = '$connection = New-Object System.Data.SqlClient.SqlConnection $builder.ConnectionString'
if (-not $text.Contains($marker)) { throw 'The SQL connection line was not found in the script.' }
$text = $text.Replace($marker, '$connection = New-FakeConnection').Replace('function New-LrSqlConnection {', $fake + 'function New-LrSqlConnection {')
$copy = Join-Path $work 'LogRhythmOutcomesNavigator.ps1'
[IO.File]::WriteAllText($copy, $text, [Text.Encoding]::ASCII)

$failures = New-Object System.Collections.Generic.List[string]
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ne "$Actual") { $failures.Add("$Name : expected '$Expected', got '$Actual'"); Write-Host "  FAIL $Name : expected '$Expected', got '$Actual'" -ForegroundColor Red }
    else { Write-Host "  ok   $Name" -ForegroundColor Green }
}

Write-Host "Running the script against the stand-in database ..."
# A stand-in company logo: a 1x1 PNG
[IO.File]::WriteAllBytes((Join-Path $work 'logo.png'), [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='))
$out = Join-Path $work 'output'
$mail = Join-Path $work 'mail'
$log = & powershell -NoProfile -ExecutionPolicy Bypass -File $copy -NoSurface -Deployment 'Test' -Sector 'Financial services' -OutputRoot $out -NoOpen -LogoFile (Join-Path $work 'logo.png') -MailPickupFolder $mail -MailFrom 'siem@example.com' -MailTo 'soc@example.com, ciso@example.com' 2>&1 | ForEach-Object { "$_" }
$log | ForEach-Object { Write-Host "    $_" }
Assert-Equal 'script exit code' 0 $LASTEXITCODE
Assert-Equal 'alarm history shorter than 90 days is detected' $true (($log -join ' ') -match 'Alarm history only goes back 80 days')
Assert-Equal 'quiet window is 60-80 days' $true (($log -join ' ') -match 'Gone quiet: last alarm 60-80 days ago')
$run = Get-ChildItem (Join-Path $out 'Test') -Directory | Select-Object -First 1
$data = Join-Path $run.FullName 'data'
Assert-Equal 'run folder holds only the HTML report and Word briefing' '.docx .html' ((@(Get-ChildItem $run.FullName -File | ForEach-Object { $_.Extension }) | Sort-Object) -join ' ')

$rules = @{}
Import-Csv (Get-ChildItem $data -Filter 'rules_*.csv').FullName | ForEach-Object { $rules[$_.rule] = $_ }
Assert-Equal 'sub-technique rule with a recent alarm is Active' 'Active' $rules['WIN_Credential dump from LSASS_T1003.001'].status
Assert-Equal 'rule last alarmed 75 days ago is Quiet' 'Quiet' $rules['NET_Internal port scan_T1046'].status
Assert-Equal 'rule with alarming on and no alarm' 'NeverFired' $rules['CLD_Cloud account sign-in from new country_T1078.004'].status
Assert-Equal 'rule with no alarm rule is Alarming off' 'Unknown' $rules['WIN_Scheduled task created_T1053.005'].status
Assert-Equal 'retired technique ID moves to its replacement' 'T1685' $rules['WIN_Security tool stopped_T1562.001'].techniques
Assert-Equal 'RecordStatus 2 is Disabled' 'Disabled' $rules['LIN_Unix shell abuse_T1059.004'].status
Assert-Equal 'untagged rule is flagged' 'No technique ID' $rules['Untagged correlation rule'].issues
Assert-Equal 'incomplete sub-technique counts as the parent' 'T1078' $rules['WIN_Valid account misuse_T1078.00'].techniques
Assert-Equal 'two sub-technique tags in one name' 'T1021.001; T1021.002' $rules['WIN_Remote services_T1021.001, T1021.002'].techniques
Assert-Equal 'alarm count' 3 $rules['WIN_Remote services_T1021.001, T1021.002'].alarms

$matrix = @{}
Import-Csv (Get-ChildItem $data -Filter 'attack_matrix_*.csv').FullName | ForEach-Object { if (-not $matrix.ContainsKey($_.techniqueId)) { $matrix[$_.techniqueId] = $_ } }
Assert-Equal 'T1003.001 sub-technique validated' 'Validated' $matrix['T1003.001'].status
Assert-Equal 'T1003 parent has no direct rule' 'Not covered' $matrix['T1003'].status
Assert-Equal 'T1003 parent covered through its sub-technique' 'Validated' $matrix['T1003'].statusInclSubtechniques
Assert-Equal 'T1053.005 covered but unvalidated' 'Unvalidated' $matrix['T1053.005'].status
Assert-Equal 'T1059.004 not covered (rule disabled)' 'Not covered' $matrix['T1059.004'].status

$kpis = (Get-Content (Join-Path $data 'snapshot.json') -Raw | ConvertFrom-Json).kpis
Assert-Equal 'sub-techniques covered' 5 $kpis.subsCovered
Assert-Equal 'sub-techniques validated' 3 $kpis.subsValidated
Assert-Equal 'techniques covered only via a sub-technique' 3 $kpis.parentsViaSubOnly
Assert-Equal 'rules tagged at sub-technique level' 4 $kpis.subTechniqueTags
Assert-Equal 'validated-only score is above 0 and below the all-rules score' $true ($kpis.validatedScore -gt 0 -and $kpis.validatedScore -lt $kpis.coverageScore)
$socKpis = (Get-Content (Join-Path $data 'snapshot.json') -Raw | ConvertFrom-Json).soc.kpis
Assert-Equal 'SOC alarms in the snapshot' 670 $socKpis.alarms
Assert-Equal 'SOC alarms per day' 95.7 $socKpis.perDay

$html = Get-Content (Get-ChildItem $run.FullName -Filter '*.html').FullName -Raw
Assert-Equal 'no template placeholders left' 0 ([regex]::Matches($html, '%%[A-Z_]+%%').Count)
Assert-Equal 'HTML report shows the company logo' $true ($html.Contains('class="custlogo" src="data:image/png;base64,'))
Assert-Equal 'Focus tab has the sub-technique gaps panel' $true ($html.Contains('function deepenPanel'))
Assert-Equal 'matrix has the Include unvalidated coverage switch, off by default' $true ($html.Contains('<input type="checkbox" id="allCov" onchange'))

Add-Type -AssemblyName System.IO.Compression.FileSystem
$docx = (Get-ChildItem $run.FullName -Filter '*.docx').FullName
$zip = [IO.Compression.ZipFile]::OpenRead($docx)
try {
    $reader = New-Object IO.StreamReader(($zip.Entries | Where-Object { $_.FullName -eq 'word/document.xml' }).Open())
    $document = $reader.ReadToEnd(); $reader.Close()
    [xml]$document | Out-Null
    Assert-Equal 'Word document XML is well formed' $true $true
    Assert-Equal 'Word briefing has the sub-technique section' $true ($document.Contains('SUB-TECHNIQUE DEPTH'))
    $at = { param($text) $document.IndexOf($text) }
    Assert-Equal 'Word briefing opens with SOC performance, before the coverage sections' $true ((& $at 'SOC PERFORMANCE') -gt 0 -and (& $at 'SOC PERFORMANCE') -lt (& $at 'SITUATION REPORT'))
    Assert-Equal 'Word briefing has MTTD and MTTR' $true ($document.Contains('00:11:03') -and $document.Contains('00:28:01'))
    Assert-Equal 'Word briefing has the daily, priority, analyst and slowest tables' $true ($document.Contains('DAILY ACTIVITY') -and $document.Contains('ALARMS BY PRIORITY') -and $document.Contains('ANALYST ACTIONS') -and $document.Contains('SLOWEST FIRST RESPONSES'))
    Assert-Equal 'Word briefing lists the untagged rule' $true ($document.Contains('RULE WITH NO TECHNIQUE ID') -and $document.Contains('Untagged correlation rule'))
    Assert-Equal 'platform health sections come after the validation plan' $true ((& $at 'DETECTION HEALTH') -gt (& $at 'VALIDATION PLAN'))
}
finally { $zip.Dispose() }

$eml = @(Get-ChildItem $mail -Filter '*.eml')
Assert-Equal 'one email written to the pickup folder' 1 $eml.Count
if ($eml.Count) {
    $mailText = [IO.File]::ReadAllText($eml[0].FullName)
    Assert-Equal 'email has both recipients' $true ($mailText -match 'soc@example.com' -and $mailText -match 'ciso@example.com')
    Assert-Equal 'email attaches the HTML report' $true ($mailText -match 'Test_MITRE_Coverage_\d{4}-\d{2}-\d{2}\.html')
    Assert-Equal 'email attaches the Word briefing' $true ($mailText -match 'Test_SOC_Briefing_\d{4}-\d{2}-\d{2}\.docx')
    Assert-Equal 'email template has no tokens left' 0 ([regex]::Matches($mailText, '%%[A-Z_]+%%').Count)
    $decoded = [regex]::Replace(($mailText -replace "=`r?`n", ''), '=([0-9A-F]{2})', { param($m) [char][Convert]::ToInt32($m.Groups[1].Value, 16) })
    Assert-Equal 'email has the untagged rule count' $true ($decoded -match 'no technique ID \(not counted in coverage\)</td><td align="right"><b>1</b>')
    Assert-Equal 'email subject is the weekly report with its period' $true ($mailText -match 'Subject: Weekly SOC Report - \d{1,2} \w{3}( \d{4})? to \d{1,2} \w{3} \d{4}')
    Assert-Equal 'email embeds the company logo inline' $true ($mailText -match 'Content-ID: <companylogo>' -and $decoded.Contains('cid:companylogo'))
    Assert-Equal 'email counts alarms closed without being opened' $true ($decoded.Contains('118</b> closed without being opened'))
    Assert-Equal 'email has the SOC performance tiles' $true ($decoded.Contains('SOC PERFORMANCE') -and $decoded.Contains('00:11:03') -and $decoded.Contains('00:28:01'))
}

if ($KeepOutput) { Write-Host "Output kept in $work" } else { Remove-Item $work -Recurse -Force }
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'All checks passed.' -ForegroundColor Green
