<#
.SYNOPSIS
    LogRhythm Outcomes Navigator: MITRE ATT&CK coverage for LogRhythm SIEM, from technique IDs in AI Engine rule names.

.DESCRIPTION
    Reads AI Engine rules and their alarm history from the LogRhythm databases (SELECT statements only), finds
    technique and sub-technique IDs such as T1078 and T1078.004 in the rule names, and writes an interactive HTML
    report, a Word briefing and CSV files. Log source health comes from the Admin API (GET requests only).
    Needs Windows PowerShell 5.1. Nothing needs installing, and Office is not needed.

    SQL uses your Windows login unless -SqlUser is given. The API token for log sources is read from the
    LR_API_TOKEN environment variable, or asked for when the script starts. Neither is written to disk.

.PARAMETER SqlServer
    SQL Server holding the LogRhythm databases. Default: localhost.

.PARAMETER SqlDatabase
    Database holding the AIERule table. Default: LogRhythmEMDB.

.PARAMETER SqlAlarmDatabase
    Database holding alarm history. Default: LogRhythm_Alarms.

.PARAMETER SqlUser
    SQL login to use, for example sa. The password is read from -SqlCredentialFile, then LR_SQL_PASSWORD, or asked
    for. Leave it out to use the Windows account running PowerShell. Domain accounts (DOMAIN\user) can't be given
    here: run PowerShell as that account instead, for example: runas /user:DOMAIN\user powershell

.PARAMETER SqlCredentialFile
    Encrypted file holding the SQL login and password, for scheduled runs. Create it with -SaveSqlCredential, as the
    same Windows account and on the same computer that will run the job. The login in the file is used unless
    -SqlUser is also given.

.PARAMETER SaveSqlCredential
    Ask for the SQL login and password, save them encrypted to -SqlCredentialFile, and exit.

.PARAMETER PMHost
    Host name or IP address of the Platform Manager, for the Admin API. Default: localhost.

.PARAMETER Port
    API gateway port. Default: 8501.

.PARAMETER BaseUrl
    Full base URL of the API gateway, for example https://pm.example.local:8501. Overrides -PMHost and -Port.

.PARAMETER ApiTokenFile
    Encrypted file holding the Admin API token, for scheduled runs. Create it with -SaveApiToken, as the same Windows
    account and on the same computer that will run the job. Used before LR_API_TOKEN.

.PARAMETER SaveApiToken
    Ask for the Admin API token, save it encrypted to -ApiTokenFile, and exit.

.PARAMETER SkipCertificateCheck
    Accept the Platform Manager's certificate even if it is self-signed (common on LogRhythm deployments).

.PARAMETER Deployment
    Name for this deployment, shown in the reports and used for the output folder. Default: the computer name.

.PARAMETER Sector
    Sector for threat prioritisation, for example "Financial services". Run with -ListSectors to see the options.

.PARAMETER StaleDays
    A rule counts as active (validated) if it raised an alarm in this many days. A rule whose last alarm is older
    counts as gone quiet. Default: 60.

.PARAMETER AlarmDays
    How far back to read alarms. A rule with no alarm in this period is shown as having no alarm on record. Default: 90,
    the usual LogRhythm alarm retention. If the alarm history doesn't go back this far, the history that exists is used.

.PARAMETER SilentDays
    A log source counts as stopped if its last log is older than this. Default: 7.

.PARAMETER SocDays
    Period for the SOC performance metrics (MTTD, MTTR, alarms, cases, logs processed, analyst actions), ending now.
    Each figure is compared with the period of the same length before it. Default: 7, the same as a Grafana dashboard
    set to "Last 7 days".

.PARAMETER NoSoc
    Skip the SOC performance metrics. The Word briefing and the email then cover MITRE ATT&CK coverage only.

.PARAMETER NoAnalystTable
    Leave the actions per analyst out of the Word briefing, for example when it goes to people outside the SOC.

.PARAMETER NoWord
    Skip the Word briefing.

.PARAMETER NoSurface
    Skip log sources (the Attack Surface tab). No API token is needed then.

.PARAMETER NoCompare
    Do not compare with the previous run.

.PARAMETER SaveRaw
    Also save the collected data in the run's data folder, for troubleshooting or for -FromRaw. Treat these files as confidential.

.PARAMETER FromRaw
    Rebuild the reports from a run folder saved with -SaveRaw, without connecting to SQL or the API.

.PARAMETER OutputRoot
    Folder for the reports. Default: an output folder next to this script.

.PARAMETER ListSectors
    List the sector names and exit.

.PARAMETER NoOpen
    Don't open File Explorer at the run folder when the reports are ready. Explorer only opens when the script is
    run by hand: never with -NonInteractive, as a service or scheduled task with no desktop, or when emailing.

.PARAMETER SmtpServer
    Email the HTML report and Word briefing through this SMTP server when the run finishes. Needs -MailFrom and -MailTo.

.PARAMETER SmtpPort
    SMTP port. Default: 25. Use 587 with -SmtpUseSsl for STARTTLS. Port 465 (implicit TLS) is not supported.

.PARAMETER SmtpUseSsl
    Use STARTTLS.

.PARAMETER SmtpCredentialFile
    Encrypted credential file for an SMTP server that needs a login. Create it with -SaveSmtpCredential, as the
    same Windows account and on the same computer that will run the job. Leave it out for an anonymous relay.

.PARAMETER SaveSmtpCredential
    Ask for the SMTP user name and password, save them encrypted to -SmtpCredentialFile, and exit.

.PARAMETER MailFrom
    Sender address.

.PARAMETER MailTo
    Recipients. Separate several with commas.

.PARAMETER MailCc
    Copy recipients. Separate several with commas.

.PARAMETER MailSubject
    Subject line. Template tokens such as %%DEPLOYMENT%% and %%VALIDATED_SCORE%% are filled in. Default: the
    deployment, the validated-only score and the date.

.PARAMETER MailTemplateFile
    HTML file to use as the email body instead of the built-in template. See the README for the tokens.

.PARAMETER LogoFile
    Company logo (PNG or JPG) to show in the email and at the top of the HTML report. In the email it is embedded
    in the message, so it shows in Outlook without downloading pictures. About 200 x 60 pixels works well.

.PARAMETER MailPickupFolder
    Write the email as an .eml file to this folder instead of sending it, to preview the template. Open the file in Outlook.

.EXAMPLE
    .\LogRhythmOutcomesNavigator.ps1 -SkipCertificateCheck -Deployment "Contoso" -Sector "Financial services"

.EXAMPLE
    .\LogRhythmOutcomesNavigator.ps1 -SqlUser sa -NoSurface -Deployment "Contoso"

.EXAMPLE
    .\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -SmtpServer smtp.contoso.com -MailFrom siem@contoso.com -MailTo "soc@contoso.com,ciso@contoso.com"

.EXAMPLE
    .\LogRhythmOutcomesNavigator.ps1 -SaveSqlCredential -SqlCredentialFile C:\LogRhythm\Scripts\sql.cred
    .\LogRhythmOutcomesNavigator.ps1 -SqlCredentialFile C:\LogRhythm\Scripts\sql.cred -NoSurface -NoOpen -Deployment "Contoso"
#>
[CmdletBinding()]
param(
    [string]$SqlServer = 'localhost',
    [string]$SqlDatabase = 'LogRhythmEMDB',
    [string]$SqlAlarmDatabase = 'LogRhythm_Alarms',
    [string]$SqlUser = '',
    [string]$SqlCredentialFile = '',
    [switch]$SaveSqlCredential,
    [string]$PMHost = 'localhost',
    [int]$Port = 8501,
    [string]$BaseUrl = '',
    [string]$ApiTokenFile = '',
    [switch]$SaveApiToken,
    [switch]$SkipCertificateCheck,
    [string]$Deployment = $env:COMPUTERNAME,
    [string]$Sector = '',
    [ValidateRange(1, 3650)][int]$StaleDays = 60,
    [ValidateRange(1, 3650)][int]$AlarmDays = 90,
    [ValidateRange(1, 3650)][int]$SilentDays = 7,
    [ValidateRange(1, 90)][int]$SocDays = 7,
    [switch]$NoSoc,
    [switch]$NoAnalystTable,
    [switch]$NoWord,
    [switch]$NoSurface,
    [switch]$NoCompare,
    [switch]$SaveRaw,
    [string]$FromRaw = '',
    [string]$OutputRoot = '',
    [switch]$ListSectors,
    [switch]$NoOpen,
    [string]$SmtpServer = '',
    [ValidateRange(1, 65535)][int]$SmtpPort = 25,
    [switch]$SmtpUseSsl,
    [string]$SmtpCredentialFile = '',
    [switch]$SaveSmtpCredential,
    [string]$MailFrom = '',
    [string[]]$MailTo = @(),
    [string[]]$MailCc = @(),
    [string]$MailSubject = '',
    [string]$MailTemplateFile = '',
    [string]$MailPickupFolder = '',
    [string]$LogoFile = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
trap {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
$script:Version = '1.1.0'
. (Join-Path $PSScriptRoot 'LrCommon.ps1')
. (Join-Path $PSScriptRoot 'LrWordReport.ps1')

function Write-Info([string]$Message) { Write-Host "[INFO] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
$script:DataNotes = New-Object System.Collections.Generic.List[string]
function Add-DataNote([string]$Message) { $script:DataNotes.Add($Message); Write-Warn $Message }

# =================================================================== Email
function Send-LrReportMail([string]$Subject, [string]$BodyHtml, [string[]]$Attachments, $Credential) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $message = New-Object System.Net.Mail.MailMessage
    $client = New-Object System.Net.Mail.SmtpClient
    try {
        $message.From = New-Object System.Net.Mail.MailAddress $MailFrom
        foreach ($a in $MailTo) { $message.To.Add($a) }
        foreach ($a in $MailCc) { $message.CC.Add($a) }
        $message.Subject = $Subject
        $message.SubjectEncoding = [Text.Encoding]::UTF8
        $message.IsBodyHtml = $true
        $message.Body = $BodyHtml
        $message.BodyEncoding = [Text.Encoding]::UTF8
        $message.BodyTransferEncoding = [Net.Mime.TransferEncoding]::QuotedPrintable
        if ($script:Logo) {
            # Embedded as an inline part referenced by cid:, because Outlook does not show data: images
            $view = [Net.Mail.AlternateView]::CreateAlternateViewFromString($BodyHtml, [Text.Encoding]::UTF8, 'text/html')
            $view.TransferEncoding = [Net.Mime.TransferEncoding]::QuotedPrintable
            $logoPart = New-Object Net.Mail.LinkedResource((New-Object IO.MemoryStream (, $script:Logo.bytes)), $script:Logo.mime)
            $logoPart.ContentId = 'companylogo'
            $view.LinkedResources.Add($logoPart)
            $message.AlternateViews.Add($view)
        }
        foreach ($f in $Attachments) { $message.Attachments.Add((New-Object System.Net.Mail.Attachment $f)) }
        if ($MailPickupFolder) {
            New-Item -ItemType Directory -Force -Path $MailPickupFolder | Out-Null
            $client.DeliveryMethod = [System.Net.Mail.SmtpDeliveryMethod]::SpecifiedPickupDirectory
            $client.PickupDirectoryLocation = (Resolve-Path $MailPickupFolder).Path
        }
        else {
            $client.Host = $SmtpServer
            $client.Port = $SmtpPort
            $client.EnableSsl = [bool]$SmtpUseSsl
            $client.Timeout = 120000
            if ($Credential) { $client.Credentials = $Credential.GetNetworkCredential() }
        }
        $client.Send($message)
    }
    finally { $message.Dispose(); $client.Dispose() }
}

# Built-in email body. Plain tables and inline styles, so it renders in Outlook. Tokens are listed in the README.
function Get-DefaultMailTemplate {
    return @'
<!DOCTYPE html>
<html><head><meta charset="utf-8"></head>
<body style="margin:0;padding:0;background:#f3f4f6;font-family:Segoe UI,Arial,sans-serif;color:#1f2937">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f3f4f6"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="640" cellpadding="0" cellspacing="0" style="max-width:640px;background:#ffffff;border:1px solid #e5e7eb">
%%LOGO_ROW%%
  <tr><td align="center" style="background:#0b1220;padding:28px 24px 24px 24px;border-bottom:4px solid #22c55e;text-align:center">
    <div style="font-size:12px;letter-spacing:2px;color:#22c55e;font-weight:bold">LOGRHYTHM OUTCOMES NAVIGATOR</div>
    <div style="font-size:28px;line-height:34px;color:#ffffff;font-weight:bold;margin-top:8px">%%REPORT_TITLE%%: %%DEPLOYMENT%%</div>
    <div style="font-size:15px;color:#d1d5db;margin-top:8px">%%REPORT_PERIOD%%</div>
    <div style="font-size:12px;color:#9ca3af;margin-top:6px">Generated %%GENERATED%% &bull; Sector: %%SECTOR%%</div>
  </td></tr>
%%SOC_SECTION%%
  <tr><td style="padding:20px 24px 4px 24px">
    <div style="font-size:11px;color:#6b7280;font-weight:bold;letter-spacing:1px;margin-bottom:8px">MITRE ATT&amp;CK DETECTION COVERAGE</div>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
      <td width="50%" style="padding:0 6px 0 0" valign="top">
        <div style="border:1px solid #e5e7eb;border-left:4px solid #22c55e;padding:12px 14px">
          <div style="font-size:11px;color:#6b7280;font-weight:bold">COVERAGE SCORE (VALIDATED)</div>
          <div style="font-size:30px;font-weight:bold;color:#111827">%%VALIDATED_SCORE%%<span style="font-size:13px;color:#6b7280"> / 100</span></div>
          <div style="font-size:12px;color:#6b7280">%%VALIDATED_SCORE_DELTA%%</div>
        </div>
      </td>
      <td width="50%" style="padding:0 0 0 6px" valign="top">
        <div style="border:1px solid #e5e7eb;border-left:4px solid #3b82f6;padding:12px 14px">
          <div style="font-size:11px;color:#6b7280;font-weight:bold">COVERAGE SCORE (ALL RULES)</div>
          <div style="font-size:30px;font-weight:bold;color:#111827">%%COVERAGE_SCORE%%<span style="font-size:13px;color:#6b7280"> / 100</span></div>
          <div style="font-size:12px;color:#6b7280">%%COVERAGE_SCORE_DELTA%%</div>
        </div>
      </td>
    </tr></table>
  </td></tr>
  <tr><td style="padding:12px 24px 0 24px">
    <table role="presentation" width="100%" cellpadding="6" cellspacing="0" style="font-size:13px;border-collapse:collapse">
      <tr style="border-bottom:1px solid #e5e7eb"><td>Techniques validated (a rule raised an alarm in the last %%STALE_DAYS%% days)</td><td align="right"><b>%%VALIDATED_TECHNIQUES%% / %%TOTAL_TECHNIQUES%%</b> (%%VALIDATED_PCT%%%)</td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>Techniques covered by any enabled rule</td><td align="right"><b>%%COVERED_TECHNIQUES%% / %%TOTAL_TECHNIQUES%%</b> (%%COVERED_PCT%%%)</td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>Sub-techniques validated / covered</td><td align="right"><b>%%SUBS_VALIDATED%% / %%SUBS_COVERED%%</b> of %%SUBS_TOTAL%%</td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>Enabled AI Engine rules</td><td align="right"><b>%%RULES_ENABLED%%</b></td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>&nbsp;&nbsp;Raised an alarm in the last %%STALE_DAYS%% days</td><td align="right"><b>%%RULES_ACTIVE%%</b></td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>&nbsp;&nbsp;Gone quiet</td><td align="right"><b>%%RULES_QUIET%%</b></td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>&nbsp;&nbsp;No alarm on record</td><td align="right"><b>%%RULES_NO_ALARM%%</b></td></tr>
      <tr style="border-bottom:1px solid #e5e7eb"><td>&nbsp;&nbsp;Alarming off</td><td align="right"><b>%%RULES_ALARMING_OFF%%</b></td></tr>
      <tr><td>Enabled rules with no technique ID (not counted in coverage)</td><td align="right"><b>%%RULES_UNTAGGED%%</b></td></tr>
    </table>
  </td></tr>
  <tr><td style="padding:16px 24px 0 24px;font-size:13px">
    <div style="font-size:11px;color:#6b7280;font-weight:bold;margin-bottom:6px">CHANGES</div>
    %%CHANGES%%
  </td></tr>
  <tr><td style="padding:16px 24px 20px 24px;font-size:13px">
    <p style="margin:0">Attached: the interactive HTML report (open it in a browser) and the Word briefing.</p>
    %%DATA_NOTES%%
  </td></tr>
  <tr><td style="padding:12px 24px;background:#f9fafb;border-top:1px solid #e5e7eb;font-size:11px;color:#9ca3af">
    Sent automatically by LogRhythm Outcomes Navigator v%%VERSION%%. The attachments list detection rules and gaps: treat them as confidential.
  </td></tr>
</table>
</td></tr></table>
</body></html>
'@
}

$attack = ConvertFrom-JsonText (Get-AssetText 'attack_data.json')

if ($ListSectors) { $attack['sectors']; return }

if ($SaveSmtpCredential) {
    if (-not $SmtpCredentialFile) { throw 'Give -SmtpCredentialFile with the path to save the credential to.' }
    $credential = Get-Credential -Message 'SMTP user name and password for the report email'
    if (-not $credential) { throw 'No credential entered.' }
    $credential | Export-Clixml -Path $SmtpCredentialFile
    Write-Info "Saved, encrypted for $([Environment]::UserDomainName)\$([Environment]::UserName) on $env:COMPUTERNAME only: $SmtpCredentialFile"
    return
}
if ($SaveSqlCredential) {
    if (-not $SqlCredentialFile) { throw 'Give -SqlCredentialFile with the path to save the SQL login to.' }
    $credential = if ($SqlUser) { Get-Credential -UserName $SqlUser -Message 'SQL login and password for the LogRhythm databases' }
                  else { Get-Credential -Message 'SQL login (for example sa) and password for the LogRhythm databases' }
    if (-not $credential) { throw 'No credential entered.' }
    if ($credential.UserName -match '\\') { throw "'$($credential.UserName)' is a Windows account. Only SQL logins such as sa can be saved: for a Windows account, run the job as that account and leave out -SqlUser." }
    $credential | Export-Clixml -Path $SqlCredentialFile
    Write-Info "Saved, encrypted for $([Environment]::UserDomainName)\$([Environment]::UserName) on $env:COMPUTERNAME only: $SqlCredentialFile"
    return
}
if ($SaveApiToken) {
    if (-not $ApiTokenFile) { throw 'Give -ApiTokenFile with the path to save the API token to.' }
    $secure = Read-Host 'LogRhythm API token' -AsSecureString
    if (-not $secure -or $secure.Length -eq 0) { throw 'No token entered.' }
    $secure | Export-Clixml -Path $ApiTokenFile
    Write-Info "Saved, encrypted for $([Environment]::UserDomainName)\$([Environment]::UserName) on $env:COMPUTERNAME only: $ApiTokenFile"
    return
}
function ConvertFrom-SecureText([Security.SecureString]$Secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}
$script:SqlPassword = $null
if ($SqlCredentialFile -and -not $FromRaw) {
    try { $sqlCredential = Import-Clixml -Path $SqlCredentialFile }
    catch { throw "Could not read $SqlCredentialFile. It can only be read by the Windows account that created it, on the same computer: run -SaveSqlCredential again as the account that runs this job. ($($_.Exception.Message))" }
    if (-not $SqlUser) { $SqlUser = $sqlCredential.UserName }
    $script:SqlPassword = ConvertFrom-SecureText $sqlCredential.Password
}
$script:Logo = $null
if ($LogoFile) {
    if (-not (Test-Path $LogoFile)) { throw "Logo file not found: $LogoFile" }
    $ext = [IO.Path]::GetExtension($LogoFile).ToLowerInvariant()
    $mime = @{ '.png' = 'image/png'; '.jpg' = 'image/jpeg'; '.jpeg' = 'image/jpeg' }[$ext]
    if (-not $mime) { throw "-LogoFile must be a PNG or JPG file: $LogoFile" }
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path $LogoFile).Path)
    $width = 0; $height = 0
    try {
        Add-Type -AssemblyName System.Drawing
        $ms = New-Object IO.MemoryStream (, $bytes)
        $img = [Drawing.Image]::FromStream($ms); $width = $img.Width; $height = $img.Height; $img.Dispose(); $ms.Dispose()
    }
    catch { }
    $script:Logo = @{ bytes = $bytes; mime = $mime; width = $width; height = $height }
}
$sendMail = [bool]($SmtpServer -or $MailPickupFolder)
$mailCredential = $null
if ($sendMail) {
    $MailTo = @($MailTo | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $MailCc = @($MailCc | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if (-not $MailFrom -or -not $MailTo.Count) { throw 'Emailing the reports needs -MailFrom and -MailTo.' }
    if ($MailTemplateFile -and -not (Test-Path $MailTemplateFile)) { throw "Mail template not found: $MailTemplateFile" }
    if ($SmtpCredentialFile) {
        try { $mailCredential = Import-Clixml -Path $SmtpCredentialFile }
        catch { throw "Could not read $SmtpCredentialFile. It can only be read by the Windows account that created it, on the same computer: run -SaveSmtpCredential again as the account that runs this job. ($($_.Exception.Message))" }
    }
}
$sectorName = ''
if ($Sector) {
    $sectorName = @($attack['sectors'] | Where-Object { $_ -ieq $Sector.Trim() }) | Select-Object -First 1
    if (-not $sectorName) { throw "Unknown sector '$Sector'. Options: $($attack['sectors'] -join ', ')" }
}
if ($AlarmDays -lt $StaleDays) { throw "-AlarmDays ($AlarmDays) must not be smaller than -StaleDays ($StaleDays)." }

$now = (Get-Date).ToUniversalTime()
$generated = $now.ToString('yyyy-MM-dd HH:mm:ssZ')
$stamp = $now.ToString('yyyyMMdd_HHmmss') + 'Z'
if (-not $OutputRoot) { $OutputRoot = Join-Path $(if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }) 'output' }
$safeDeployment = ($Deployment -replace '[^A-Za-z0-9._-]+', '_').Trim('_')
if (-not $safeDeployment) { $safeDeployment = 'LogRhythm' }
$deploymentRoot = Join-Path $OutputRoot $safeDeployment
$outDir = Join-Path $deploymentRoot $stamp
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
# Only the HTML report and the Word briefing sit in the run folder; everything else goes in data\
$dataDir = Join-Path $outDir 'data'
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null

function ConvertTo-UtcDate($Value) {
    if ($null -eq $Value -or "$Value" -eq '') { return $null }
    if ($Value -is [datetime]) { $d = $Value.ToUniversalTime() }
    else {
        $d = [datetime]::MinValue
        $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
        if (-not [datetime]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return $null }
    }
    if ($d.Year -lt 1990) { return $null }     # 0001-01-01 and similar mean "never"
    return $d
}
function Format-UtcDate($Date) { if ($Date) { return $Date.ToString('yyyy-MM-dd HH:mm:ssZ') } return '' }
function Get-DaysSince($Date) { if ($Date) { return [int][math]::Max(0, [math]::Floor(($now - $Date).TotalDays)) } return $null }

function Get-Field($Row, [string]$Name) {
    if ($Row -isnot [System.Collections.IDictionary]) { return $null }
    $value = $Row[$Name]
    if ($null -ne $value) { return $value }
    foreach ($k in $Row.Keys) { if ($k -ieq $Name) { return $Row[$k] } }
    return $null
}
function Get-Pct([double]$Part, [double]$Total) { if ($Total -gt 0) { return [math]::Round($Part / $Total * 100, 1) } return 0 }

$tagPattern = [regex]'(?i)(?<![A-Za-z0-9])T(\d{4,5})(?:\.(\d{1,3}))?(?![0-9])'

# =================================================================== Admin API, for log sources (GET only)
$script:ApiHeaders = $null
function Initialize-Api {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ($SkipCertificateCheck) {
        if (-not ('LrMitreTrustAllCerts' -as [type])) {
            Add-Type -TypeDefinition @"
using System.Net;
using System.Security.Cryptography.X509Certificates;
public class LrMitreTrustAllCerts : ICertificatePolicy {
    public bool CheckValidationResult(ServicePoint sp, X509Certificate cert, WebRequest req, int problem) { return true; }
}
"@
        }
        [Net.ServicePointManager]::CertificatePolicy = New-Object LrMitreTrustAllCerts
    }
    if (-not $script:BaseUrlValue) { $script:BaseUrlValue = "https://${PMHost}:$Port" }
    $token = $null
    if ($ApiTokenFile) {
        try { $token = ConvertFrom-SecureText (Import-Clixml -Path $ApiTokenFile) }
        catch { throw "Could not read $ApiTokenFile. It can only be read by the Windows account that created it, on the same computer: run -SaveApiToken again as the account that runs this job. ($($_.Exception.Message))" }
    }
    if (-not $token) { $token = $env:LR_API_TOKEN }
    if (-not $token) { $token = ConvertFrom-SecureText (Read-Host 'LogRhythm API token' -AsSecureString) }
    if (-not $token) { throw 'No API token provided. Use -ApiTokenFile, set LR_API_TOKEN or paste a token when asked, or use -NoSurface to skip log sources.' }
    $script:ApiHeaders = @{ Authorization = "Bearer $token"; Accept = 'application/json' }
}
$script:BaseUrlValue = $BaseUrl.TrimEnd('/')

function Invoke-LrGet([string]$Path) {
    $url = $script:BaseUrlValue + $Path
    for ($attempt = 1; ; $attempt++) {
        $status = 0
        $body = ''
        try {
            $resp = Invoke-WebRequest -Uri $url -Headers $script:ApiHeaders -Method Get -UseBasicParsing -TimeoutSec 180
            $status = [int]$resp.StatusCode
            # RawContentStream: Content decodes as ISO-8859-1 when the server names no charset, which mangles rule names
            $body = [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
        }
        catch {
            $body = $_.Exception.Message
            $r = $_.Exception.Response
            if ($r) {
                $status = [int]$r.StatusCode
                try {
                    $reader = New-Object IO.StreamReader($r.GetResponseStream())
                    $body = $reader.ReadToEnd()
                    $reader.Close()
                }
                catch { }
            }
        }
        if ($status -in 429, 502, 503, 504 -and $attempt -le 3) { Start-Sleep -Seconds ([math]::Pow(2, $attempt)); continue }
        if ($status -eq 401 -or $status -eq 403) {
            throw "The API refused the token (HTTP $status) for $Path. It must be valid and belong to a Global Admin or Restricted Admin. In the Client Console: Deployment Manager > Third Party Applications."
        }
        if ($status -eq 0) {
            throw "Could not reach $url : $body`nCheck the host and port (8501). If the certificate is self-signed, add -SkipCertificateCheck."
        }
        return @{ Status = $status; Ok = ($status -ge 200 -and $status -lt 300); Body = $body }
    }
}

function Get-RowsFromBody($Parsed) {
    if ($null -eq $Parsed) { return , @() }
    if ($Parsed -is [System.Collections.IDictionary]) {
        foreach ($key in 'data', 'alarmsSearchDetails', 'alarmSearchDetails', 'items') {
            $v = Get-Field $Parsed $key
            if ($null -ne $v) { return , @($v) }
        }
        return , @()
    }
    return , @($Parsed)
}

# Pages through a list endpoint and calls OnPage with each page's new rows; OnPage returns $false to stop.
# The offset parameter counts records on some LogRhythm endpoints and pages on others, and a server may return fewer
# rows than asked for. So paging ends on an empty page or a page with nothing new, and the first step works out which.
function Invoke-LrPaged([string]$Path, [int]$Count, [string]$IdField, [scriptblock]$OnPage) {
    $sep = if ($Path.Contains('?')) { '&' } else { '?' }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $offset = 0
    $byPage = $null
    $stopped = ''
    while ($true) {
        $r = Invoke-LrGet "$Path${sep}offset=$offset&count=$Count"
        if (-not $r.Ok) { return @{ Ok = $false; Status = $r.Status; Error = $r.Body; Offset = $offset } }
        $rows = Get-RowsFromBody (ConvertFrom-JsonText $r.Body)
        if ($rows.Count -eq 0) { break }
        $new = New-Object System.Collections.Generic.List[object]
        foreach ($row in $rows) { if ($seen.Add([string](Get-Field $row $IdField))) { $new.Add($row) } }
        if ($new.Count -eq 0) {
            if ($rows.Count -ge $Count) { $stopped = "offset $offset repeated rows already read" }
            break
        }
        if ((& $OnPage $new) -eq $false) { break }
        if ($null -eq $byPage) {
            if ($rows.Count -lt 2) { break }
            $second = Invoke-LrGet "$Path${sep}offset=1&count=$Count"
            if (-not $second.Ok) {
                if ($rows.Count -ge $Count) { $stopped = "offset=1 returned HTTP $($second.Status)" }
                break
            }
            $rows2 = Get-RowsFromBody (ConvertFrom-JsonText $second.Body)
            if ($rows2.Count -eq 0) {
                if ($rows.Count -ge $Count) { $stopped = 'offset=1 returned nothing after a full first page' }
                break
            }
            $overlap = 0
            foreach ($row in $rows2) { if ($seen.Contains([string](Get-Field $row $IdField))) { $overlap++ } }
            if ($overlap -eq $rows2.Count) {
                if ($rows.Count -ge $Count) { $stopped = 'offset=1 returned only rows already read' }
                break
            }
            # Counting records, offset=1 overlaps the first page almost entirely. Counting pages, it doesn't overlap at all.
            $byPage = $overlap -lt ($rows2.Count / 2)
        }
        if ($byPage) { $offset += 1 } else { $offset += $rows.Count }
    }
    return @{ Ok = $true; Stopped = $stopped }
}

# =================================================================== Collection
# =================================================================== SQL (SELECT statements only)
function Invoke-SqlRows($Connection, [string]$Query) {
    $command = $Connection.CreateCommand()
    $command.CommandText = $Query
    $command.CommandTimeout = 120
    $reader = $command.ExecuteReader()
    $result = New-Object System.Collections.Generic.List[object]
    try {
        while ($reader.Read()) {
            $row = @{}
            for ($i = 0; $i -lt $reader.FieldCount; $i++) { $row[$reader.GetName($i)] = $(if ($reader.IsDBNull($i)) { $null } else { $reader.GetValue($i) }) }
            $result.Add($row)
        }
    }
    finally { $reader.Dispose() }
    return , $result.ToArray()
}

function Find-SqlColumn($Columns, [string[]]$Names) {
    foreach ($n in $Names) { foreach ($c in $Columns) { if ($c -ieq $n) { return $c } } }
    return ''
}

# The meaning of a status value depends on its column. Anything not understood returns '' and counts as enabled.
function Convert-SqlRuleStatus([string]$Column, $Value) {
    if ($null -eq $Value -or -not $Column) { return '' }
    if ($Value -is [bool]) { return $(if ($Value) { 'enabled' } else { 'disabled' }) }
    if ($Value -is [string]) {
        $v = $Value.Trim().ToLowerInvariant()
        if ($v -in 'enabled', 'active', 'production', 'true', '1') { return 'enabled' }
        if ($v -in 'disabled', 'inactive', 'retired', 'deleted', 'false', '0') { return 'disabled' }
        if ($v -in 'learning', 'suspended', 'paused') { return $v }
        return ''
    }
    if ($Column -match 'Enabled') { return $(if ([int]$Value -ne 0) { 'enabled' } else { 'disabled' }) }
    if ($Column -match 'RecordStatus') { return $(if ([int]$Value -eq 1) { 'enabled' } else { 'disabled' }) }
    return ''
}

# Alarm counts per alarm rule, from the alarm database. The rule link makes this exact, and it needs no paging.
function Get-SqlAlarmSummary {
    $since = $now.AddDays(-$AlarmDays).ToString('yyyy-MM-ddTHH:mm:ss')
    $db = '[' + $SqlAlarmDatabase.Replace(']', ']]') + ']'
    $connection = New-LrSqlConnection
    try {
        $columns = Invoke-SqlRows $connection "SELECT COLUMN_NAME, DATA_TYPE FROM $db.INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = 'dbo' AND TABLE_NAME = 'Alarm' ORDER BY ORDINAL_POSITION"
        $names = @($columns | ForEach-Object { [string]$_['COLUMN_NAME'] })
        Add-Content -Path (Join-Path $dataDir 'sql_schema.txt') -Encoding UTF8 -Value @($columns | ForEach-Object { "$SqlAlarmDatabase.dbo.Alarm.$($_['COLUMN_NAME']) ($($_['DATA_TYPE']))" })
        $ruleColumn = Find-SqlColumn $names 'AlarmRuleID'
        $dateColumn = Find-SqlColumn $names 'AlarmDate', 'DateInserted', 'AlarmDateTime'
        if (-not $ruleColumn -or -not $dateColumn) { throw "dbo.Alarm in $SqlAlarmDatabase does not have the expected columns. Columns: $($names -join ', ')" }
        # NOLOCK, so that this read never blocks alarm processing
        $rows = Invoke-SqlRows $connection "SELECT [$ruleColumn] AS RuleKey, COUNT_BIG(*) AS Alarms, MAX([$dateColumn]) AS LastAlarm FROM $db.[dbo].[Alarm] WITH (NOLOCK) WHERE [$dateColumn] >= '$since' GROUP BY [$ruleColumn]"
        # How far back alarm history goes: LogRhythm deletes alarms after the alarm retention period (often 90 days)
        $oldestRows = Invoke-SqlRows $connection "SELECT MIN([$dateColumn]) AS OldestAlarm FROM $db.[dbo].[Alarm] WITH (NOLOCK)"
        $oldestRow = if ($oldestRows -and $oldestRows.Count) { $oldestRows[0] } else { $null }
        $oldest = if ($oldestRow) { ConvertTo-UtcDate $oldestRow['OldestAlarm'] } else { $null }
        $historyDays = if ($oldest) { [int][math]::Round(($now - $oldest).TotalDays) } else { $null }
    }
    finally { $connection.Dispose() }
    $total = [long]0
    $out = foreach ($row in $rows) {
        $name = $script:SqlAlarmRuleNames[[string]$row['RuleKey']]
        if (-not $name) { continue }
        $total += [long]$row['Alarms']
        @{ key = (Get-AlarmName $name); name = $name; count = [int]$row['Alarms']; last = (Format-UtcDate (ConvertTo-UtcDate $row['LastAlarm'])) }
    }
    return @{ source = 'SQL'; stopped = ''; ok = $true; error = ''; total = $total; capped = $false; days = $AlarmDays; historyDays = $historyDays; rows = @($out | Where-Object { $_ }); samples = @() }
}

# SOC performance metrics for the last -SocDays days and the period before it, using the same definitions as the
# LogRhythm Grafana "Alarming and KPI" dashboard. Each query is tagged /* soc:name */ and runs on its own, so a database
# that is missing or can't be read leaves out only its figures.
$script:SocStatusNames = @{ 0 = 'New'; 1 = 'Opened'; 2 = 'Working'; 3 = 'Escalated'; 4 = 'Auto-closed'; 5 = 'False positive'; 6 = 'Resolved'; 7 = 'Unresolved'; 8 = 'Reported'; 9 = 'Monitor' }
function Get-SqlSocMetrics {
    $fmt = 'yyyy-MM-ddTHH:mm:ss'
    $to = $now
    $from = $now.AddDays(-$SocDays)
    $prevFrom = $from.AddDays(-$SocDays)
    $t = $to.ToString($fmt); $f = $from.ToString($fmt); $pf = $prevFrom.ToString($fmt)
    $q = { param($name) '[' + $name.Replace(']', ']]') + ']' }
    $alarmDb = & $q $SqlAlarmDatabase
    $emdb = & $q $SqlDatabase
    $missing = New-Object System.Collections.Generic.List[string]
    $connection = New-LrSqlConnection
    $run = {
        param($name, $label, $sql)
        try { return , (Invoke-SqlRows $connection "/* soc:$name */ $sql") }
        catch {
            $missing.Add($label)
            Add-DataNote "SOC metrics: $label could not be read, so it is left out. $($_.Exception.Message)"
            return $null
        }
    }
    $num = { param($v) if ($null -eq $v) { $null } else { [double]$v } }
    $cur = "A.AlarmDate >= '$f'"
    $prv = "A.AlarmDate < '$f'"
    $both = "A.AlarmDate >= '$pf' AND A.AlarmDate < '$t'"
    $opened = 'AM.OpenedOn IS NOT NULL AND AM.OpenedOn >= AM.GeneratedOn'
    $closed = 'AM.ClosedOn IS NOT NULL AND AM.ClosedOn >= AM.GeneratedOn AND A.AlarmStatus <> 4'
    $k = [ordered]@{}
    try {
        $rows = & $run 'totals' 'alarm totals' "SELECT SUM(CASE WHEN $cur THEN 1 ELSE 0 END) AS Cur, SUM(CASE WHEN $prv THEN 1 ELSE 0 END) AS Prev, SUM(CASE WHEN $cur AND A.AlarmStatus IN (0, 1, 2, 3) THEN 1 ELSE 0 END) AS OpenNow FROM $alarmDb.[dbo].[Alarm] A WITH (NOLOCK) WHERE $both"
        if ($rows) {
            $k.alarms = [long](& $num $rows[0]['Cur']); $k.alarmsPrev = [long](& $num $rows[0]['Prev']); $k.openNow = [long](& $num $rows[0]['OpenNow'])
            $k.perDay = [math]::Round($k.alarms / $SocDays, 1); $k.perDayPrev = [math]::Round($k.alarmsPrev / $SocDays, 1)
        }
        # MTTD: alarm generated to first opened by an analyst. MTTR: generated to closed, leaving out auto-closed alarms. AI Engine alarms only.
        $rows = & $run 'mtt' 'MTTD and MTTR' ("SELECT AVG(CASE WHEN $cur AND $opened THEN CAST(DATEDIFF(SECOND, AM.GeneratedOn, AM.OpenedOn) AS float) END) AS MttdCur, " +
            "AVG(CASE WHEN $prv AND $opened THEN CAST(DATEDIFF(SECOND, AM.GeneratedOn, AM.OpenedOn) AS float) END) AS MttdPrev, " +
            "SUM(CASE WHEN $cur AND $opened THEN 1 ELSE 0 END) AS MttdN, SUM(CASE WHEN $cur AND AM.OpenedOn IS NULL AND A.AlarmStatus IN (0, 1, 2, 3) THEN 1 ELSE 0 END) AS NotOpened, " +
            "SUM(CASE WHEN $cur AND AM.OpenedOn IS NULL AND A.AlarmStatus NOT IN (0, 1, 2, 3) THEN 1 ELSE 0 END) AS ClosedUnopened, " +
            "AVG(CASE WHEN $cur AND $closed THEN CAST(DATEDIFF(SECOND, AM.GeneratedOn, AM.ClosedOn) AS float) END) AS MttrCur, " +
            "AVG(CASE WHEN $prv AND $closed THEN CAST(DATEDIFF(SECOND, AM.GeneratedOn, AM.ClosedOn) AS float) END) AS MttrPrev, " +
            "SUM(CASE WHEN $cur AND $closed THEN 1 ELSE 0 END) AS MttrN " +
            "FROM $alarmDb.[dbo].[AlarmMetrics] AM WITH (NOLOCK) JOIN $alarmDb.[dbo].[Alarm] A WITH (NOLOCK) ON A.AlarmID = AM.AlarmID " +
            "JOIN $emdb.[dbo].[AlarmRule] AR WITH (NOLOCK) ON AR.AlarmRuleID = A.AlarmRuleID WHERE $both AND AR.Name LIKE 'AIE%'")
        if ($rows) {
            $r = $rows[0]
            $k.mttd = & $num $r['MttdCur']; $k.mttdPrev = & $num $r['MttdPrev']; $k.mttdN = [long](& $num $r['MttdN']); $k.notOpened = [long](& $num $r['NotOpened']); $k.closedUnopened = [long](& $num $r['ClosedUnopened'])
            $k.mttr = & $num $r['MttrCur']; $k.mttrPrev = & $num $r['MttrPrev']; $k.mttrN = [long](& $num $r['MttrN'])
        }
        $rows = & $run 'cases' 'cases' "SELECT SUM(CASE WHEN C.DateCreated >= '$f' THEN 1 ELSE 0 END) AS Cur, SUM(CASE WHEN C.DateCreated < '$f' THEN 1 ELSE 0 END) AS Prev FROM [LogRhythm_CMDB].[dbo].[Case] C WITH (NOLOCK) WHERE C.DateCreated >= '$pf' AND C.DateCreated < '$t'"
        if ($rows) { $k.cases = [long](& $num $rows[0]['Cur']); $k.casesPrev = [long](& $num $rows[0]['Prev']) }
        $rows = & $run 'logs' 'logs processed' "SELECT SUM(CASE WHEN S.StatDate >= '$f' THEN CAST(S.CountProcessedLogs AS bigint) ELSE 0 END) AS Cur, SUM(CASE WHEN S.StatDate < '$f' THEN CAST(S.CountProcessedLogs AS bigint) ELSE 0 END) AS Prev FROM [LogRhythm_LogMart].[dbo].[StatsDeploymentCountsHour] S WITH (NOLOCK) WHERE S.StatDate >= '$pf' AND S.StatDate < '$t'"
        if ($rows) { $k.logs = & $num $rows[0]['Cur']; $k.logsPrev = & $num $rows[0]['Prev'] }

        # One row per calendar day (UTC) in the period, like the dashboard's daily bars
        $daily = [ordered]@{}
        for ($d = $from.Date; $d -le $to.Date; $d = $d.AddDays(1)) { $daily[$d.ToString('yyyy-MM-dd')] = [ordered]@{ day = $d.ToString('yyyy-MM-dd'); alarms = 0; cases = $null; logs = $null } }
        $fill = {
            param($rows, $field)
            foreach ($r in @($rows)) { $key = ([datetime]$r['Day']).ToString('yyyy-MM-dd'); if ($daily.Contains($key)) { $daily[$key][$field] = [double]$r['N'] } }
        }
        $rows = & $run 'dailyAlarms' 'alarms per day' "SELECT CAST(A.AlarmDate AS date) AS Day, COUNT_BIG(*) AS N FROM $alarmDb.[dbo].[Alarm] A WITH (NOLOCK) WHERE $cur AND A.AlarmDate < '$t' GROUP BY CAST(A.AlarmDate AS date)"
        if ($null -ne $rows) { & $fill $rows 'alarms' }
        if ($null -ne $k.cases) {
            foreach ($v in $daily.Values) { $v.cases = 0 }
            $rows = & $run 'dailyCases' 'cases per day' "SELECT CAST(C.DateCreated AS date) AS Day, COUNT_BIG(*) AS N FROM [LogRhythm_CMDB].[dbo].[Case] C WITH (NOLOCK) WHERE C.DateCreated >= '$f' AND C.DateCreated < '$t' GROUP BY CAST(C.DateCreated AS date)"
            if ($null -ne $rows) { & $fill $rows 'cases' }
        }
        if ($null -ne $k.logs) {
            foreach ($v in $daily.Values) { $v.logs = 0 }
            $rows = & $run 'dailyLogs' 'logs processed per day' "SELECT CAST(S.StatDate AS date) AS Day, SUM(CAST(S.CountProcessedLogs AS bigint)) AS N FROM [LogRhythm_LogMart].[dbo].[StatsDeploymentCountsHour] S WITH (NOLOCK) WHERE S.StatDate >= '$f' AND S.StatDate < '$t' GROUP BY CAST(S.StatDate AS date)"
            if ($null -ne $rows) { & $fill $rows 'logs' }
        }

        # Priority of the AI Engine event behind each alarm, in the dashboard's bands
        $priority = @()
        $rows = & $run 'priority' 'alarms by priority' ("SELECT P.Band, COUNT_BIG(DISTINCT A.AlarmID) AS N FROM $alarmDb.[dbo].[Alarm] A WITH (NOLOCK) " +
            "JOIN $alarmDb.[dbo].[AlarmToMARCMsg] ATM WITH (NOLOCK) ON ATM.AlarmID = A.AlarmID " +
            "JOIN (SELECT MsgID, CASE WHEN Priority >= 90 THEN 'Critical' WHEN Priority >= 75 THEN 'Very High' WHEN Priority >= 65 THEN 'High' WHEN Priority >= 50 THEN 'Medium' ELSE 'Low' END AS Band FROM [LogRhythm_Events].[dbo].[Msg] WITH (NOLOCK)) P ON P.MsgID = ATM.MARCMsgID " +
            "WHERE $cur AND A.AlarmDate < '$t' GROUP BY P.Band")
        if ($null -ne $rows) {
            $byBand = @{}
            foreach ($r in $rows) { $byBand[[string]$r['Band']] = [long]$r['N'] }
            $priority = @(foreach ($band in 'Critical', 'Very High', 'High', 'Medium', 'Low') { [ordered]@{ name = $band; count = $(if ($byBand.ContainsKey($band)) { $byBand[$band] } else { 0 }) } })
        }

        # Analyst actions, read from the wording of alarm history comments as the dashboard does
        $analysts = @()
        $rows = & $run 'analysts' 'analyst actions' ("SELECT P.[FullName] AS Analyst, SUM(CASE WHEN X.Action = 'Closed' THEN 1 ELSE 0 END) AS Closed, SUM(CASE WHEN X.Action = 'Opened' THEN 1 ELSE 0 END) AS Opened, " +
            "SUM(CASE WHEN X.Action = 'Working' THEN 1 ELSE 0 END) AS Working, SUM(CASE WHEN X.Action = 'Escalated' THEN 1 ELSE 0 END) AS Escalated " +
            "FROM $alarmDb.[dbo].[AlarmHistory] AH WITH (NOLOCK) JOIN $emdb.[dbo].[Person] P WITH (NOLOCK) ON AH.[PersonID] = P.[PersonID] " +
            "CROSS APPLY (SELECT CASE WHEN AH.[Comments] LIKE '%closed%' THEN 'Closed' WHEN AH.[Comments] LIKE '%escalat%' THEN 'Escalated' WHEN AH.[Comments] LIKE '%working%' THEN 'Working' WHEN AH.[Comments] LIKE '%open%' THEN 'Opened' ELSE 'Other' END AS Action) X " +
            "WHERE AH.[DateInserted] >= '$f' AND AH.[DateInserted] < '$t' GROUP BY P.[FullName] ORDER BY Closed DESC, P.[FullName]")
        if ($null -ne $rows) {
            $analysts = @(foreach ($r in $rows) { [ordered]@{ name = [string]$r['Analyst']; closed = [long]$r['Closed']; opened = [long]$r['Opened']; working = [long]$r['Working']; escalated = [long]$r['Escalated'] } })
        }

        # Slowest first responses (the dashboard's Alarm SLA list, sorted by response time)
        $slowest = @()
        $rows = & $run 'slowest' 'slowest responses' ("SELECT TOP 10 AR.Name, AM.GeneratedOn, DATEDIFF(SECOND, AM.GeneratedOn, AM.OpenedOn) AS Response, " +
            "CASE WHEN AM.ClosedOn >= AM.GeneratedOn THEN DATEDIFF(SECOND, AM.GeneratedOn, AM.ClosedOn) END AS Resolution, A.AlarmStatus " +
            "FROM $alarmDb.[dbo].[AlarmMetrics] AM WITH (NOLOCK) JOIN $alarmDb.[dbo].[Alarm] A WITH (NOLOCK) ON A.AlarmID = AM.AlarmID " +
            "JOIN $emdb.[dbo].[AlarmRule] AR WITH (NOLOCK) ON AR.AlarmRuleID = A.AlarmRuleID " +
            "WHERE $cur AND A.AlarmDate < '$t' AND AR.Name LIKE 'AIE%' AND $opened ORDER BY DATEDIFF(SECOND, AM.GeneratedOn, AM.OpenedOn) DESC")
        if ($null -ne $rows) {
            $slowest = @(foreach ($r in $rows) {
                $st = if ($null -ne $r['AlarmStatus']) { $script:SocStatusNames[[int]$r['AlarmStatus']] } else { '' }
                [ordered]@{ name = (Get-AlarmDisplayName ([string]$r['Name'])); generated = (Format-UtcDate (ConvertTo-UtcDate $r['GeneratedOn'])); response = (& $num $r['Response']); resolution = (& $num $r['Resolution']); status = [string]$st }
            })
        }
    }
    finally { $connection.Dispose() }
    return [ordered]@{
        ok = [bool]($k.Count); days = $SocDays; from = (Format-UtcDate $from); to = (Format-UtcDate $to); kpis = $k
        daily = @($daily.Values); priority = $priority; analysts = $analysts; slowest = $slowest; missing = $missing.ToArray()
    }
}
function Get-AlarmDisplayName([string]$Name) { return ([regex]::Replace($Name, '^\s*AIE\s*:\s*', '', 'IgnoreCase')).Trim() }

function ConvertTo-LrRuleRows($Rows, [hashtable]$Map) {
    $out = foreach ($row in $Rows) {
        $alarm = $null
        if ($Map.alarm -and $null -ne $row[$Map.alarm]) {
            $raw = $row[$Map.alarm]
            if ($raw -is [bool]) { $alarm = $raw }
            elseif ($raw -is [string]) {
                $text = $raw.Trim().ToLowerInvariant()
                if ($text -in 'true', '1', 'enabled', 'on') { $alarm = $true } elseif ($text -in 'false', '0', 'disabled', 'off') { $alarm = $false }
            }
            elseif ($raw -in 0, 1) { $alarm = [int]$raw -eq 1 }
        }
        # With no linked alarm rule, a rule has nothing to raise an alarm with
        if ($null -eq $alarm -and -not $Map.alarm -and $Map.alarmRule -and ($null -eq $row[$Map.alarmRule] -or $row[$Map.alarmRule] -eq 0)) { $alarm = $false }
        @{
            ruleName = [string]$row[$Map.name]; ruleId = $(if ($Map.id) { $row[$Map.id] } else { $null })
            ruleStatus = (Convert-SqlRuleStatus $Map.status $(if ($Map.status) { $row[$Map.status] } else { $null })); alarmStatus = $alarm
            ruleGroup = $(if ($Map.group) { [string]$row[$Map.group] } else { '' })
            activationDate = $(if ($Map.activation) { $row[$Map.activation] } else { $null }); expirationDate = $(if ($Map.expiration) { $row[$Map.expiration] } else { $null })
        }
    }
    return , @($out | Where-Object { $_ })
}

function New-LrSqlConnection {
    Add-Type -AssemblyName System.Data
    $builder = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $builder['Data Source'] = $SqlServer
    $builder['Initial Catalog'] = $SqlDatabase
    $builder['Application Name'] = 'LrMitreReport'
    $builder['Connect Timeout'] = 15
    $builder['TrustServerCertificate'] = $true
    if ($SqlUser -match '\\') { throw "-SqlUser only takes SQL logins such as sa. '$SqlUser' is a Windows account: leave out -SqlUser and run PowerShell as that account instead (runas /user:$SqlUser powershell)." }
    if ($SqlUser) {
        $password = $script:SqlPassword
        if (-not $password) { $password = $env:LR_SQL_PASSWORD }
        if (-not $password) {
            $script:SqlPassword = ConvertFrom-SecureText (Read-Host "SQL password for $SqlUser" -AsSecureString)
            $password = $script:SqlPassword
        }
        $builder['User ID'] = $SqlUser
        $builder['Password'] = $password
    }
    else { $builder['Integrated Security'] = $true }
    $connection = New-Object System.Data.SqlClient.SqlConnection $builder.ConnectionString
    try { $connection.Open() }
    catch { throw "Could not connect to SQL Server '$SqlServer', database '$SqlDatabase': $($_.Exception.Message) Without -SqlUser, the Windows account running PowerShell is used and needs read access to the database. With -SqlUser, give a SQL login such as sa." }
    return $connection
}

$script:SqlAlarmRuleNames = @{}

function Get-SqlAieRules {
    $connection = New-LrSqlConnection
    try {
        $schema = Invoke-SqlRows $connection "SELECT TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME LIKE '%AIE%' OR TABLE_NAME LIKE '%Alarm%' ORDER BY TABLE_NAME, ORDINAL_POSITION"
        # Names only, no rule content. Shows how AI Engine rules relate to servers and alarms on this version.
        Write-TextFile (Join-Path $dataDir 'sql_schema.txt') ((@($schema | ForEach-Object { "$($_['TABLE_SCHEMA']).$($_['TABLE_NAME']).$($_['COLUMN_NAME']) ($($_['DATA_TYPE']))" }) -join "`r`n") + "`r`n")
        $columns = @($schema | Where-Object { $_['TABLE_SCHEMA'] -ieq 'dbo' -and $_['TABLE_NAME'] -ieq 'AIERule' } | ForEach-Object { [string]$_['COLUMN_NAME'] })
        if (-not $columns.Count) { throw "Table dbo.AIERule was not found in database '$SqlDatabase', or this login cannot read it." }
        Write-Info "dbo.AIERule columns: $($columns -join ', ')"
        $map = @{
            name = (Find-SqlColumn $columns 'Name', 'RuleName', 'AIERuleName', 'FullName')
            id = (Find-SqlColumn $columns 'AIERuleID', 'RuleID', 'ID')
            status = (Find-SqlColumn $columns 'Enabled', 'IsEnabled', 'RuleStatus', 'Status', 'RecordStatus', 'RecordStatusCode')
            alarm = (Find-SqlColumn $columns 'AlarmEnabled', 'IsAlarmEnabled', 'AlarmStatus', 'IsAlarmOn', 'Alarming')
            group = (Find-SqlColumn $columns 'RuleGroup', 'RuleGroupName', 'GroupName')
            activation = (Find-SqlColumn $columns 'ActivationDate', 'DateActivated')
            expiration = (Find-SqlColumn $columns 'ExpirationDate', 'DateExpired')
            alarmRule = (Find-SqlColumn $columns 'AlarmRuleID')
        }
        if (-not $map.name) { throw "Could not tell which dbo.AIERule column holds the rule name. Columns: $($columns -join ', ')" }
        $wanted = @($map.Values | Where-Object { $_ } | Sort-Object -Unique | ForEach-Object { '[' + $_.Replace(']', ']]') + ']' })
        $rows = Invoke-SqlRows $connection "SELECT $($wanted -join ', ') FROM [dbo].[AIERule]"
    }
    finally { $connection.Dispose() }
    $converted = ConvertTo-LrRuleRows $rows $map
    if ($map.alarmRule) {
        foreach ($row in $rows) {
            $link = $row[$map.alarmRule]
            if ($null -ne $link -and $link -ne 0) { $script:SqlAlarmRuleNames[[string]$link] = [string]$row[$map.name] }
        }
    }
    $statusNote = if ($map.status) { "Status comes from the $($map.status) column." } else { 'No status column was recognised, so every rule counts as enabled.' }
    # Console only: worth knowing when running by hand, but not for every reader of the reports
    $tableNote = "AI Engine rules were read from the database table dbo.AIERule, which may include rules not deployed to an AI Engine server, so coverage could be overstated. $statusNote"
    if ($map.status) { Write-Warn $tableNote } else { Add-DataNote $tableNote }
    Write-Info "$($converted.Count) rules read from SQL. Column details saved to sql_schema.txt"
    if (-not $converted.Count) { Add-DataNote "The table dbo.AIERule returned no rules, so this report shows no coverage." }
    if (-not $map.alarmRule) { throw "dbo.AIERule has no AlarmRuleID column, so alarms cannot be linked to rules. Columns: $($columns -join ', ')" }
    return @{ rules = $converted; stats = @(); engines = @() }
}

function Get-AlarmName([string]$Name) { return ([regex]::Replace($Name, '^\s*AIE\s*:\s*', '', 'IgnoreCase') -replace '\s+', ' ').Trim().ToLowerInvariant() }

function Get-LogSources {
    $sourceList = New-Object System.Collections.Generic.List[object]
    $res = Invoke-LrPaged "/lr-admin-api/logsources/?recordStatus=active" 1000 'id' {
        param($page)
        foreach ($row in $page) {
            $sourceList.Add(@{
                name = [string](Get-Field $row 'name'); type = [string](Get-Field (Get-Field $row 'logSourceType') 'name')
                entity = [string](Get-Field (Get-Field $row 'entity') 'name'); host = [string](Get-Field (Get-Field $row 'host') 'name')
                status = [string](Get-Field $row 'status'); maxLogDate = [string](Get-Field $row 'maxLogDate')
            })
        }
        $true
    }
    if (-not $res.Ok) { return @{ ok = $false; error = "HTTP $($res.Status)"; rows = @() } }
    return @{ ok = $true; error = ''; rows = $sourceList.ToArray() }
}

if ($FromRaw -and -not (Test-Path (Join-Path $FromRaw 'raw_rules.json')) -and (Test-Path (Join-Path $FromRaw 'data\raw_rules.json'))) { $FromRaw = Join-Path $FromRaw 'data' }
$rawFile = { param($name) Join-Path $(if ($FromRaw) { $FromRaw } else { $dataDir }) "raw_$name.json" }
if ($FromRaw) {
    Write-Info "Rebuilding from saved data in $FromRaw"
    $collected = ConvertFrom-JsonText (Read-TextFile (& $rawFile 'rules'))
    $alarmData = ConvertFrom-JsonText (Read-TextFile (& $rawFile 'alarms'))
    $logSources = $null
    if (Test-Path (& $rawFile 'logsources')) { $logSources = ConvertFrom-JsonText (Read-TextFile (& $rawFile 'logsources')) }
    $soc = $null
    if (-not $NoSoc -and (Test-Path (& $rawFile 'soc'))) { $soc = ConvertFrom-JsonText (Read-TextFile (& $rawFile 'soc')) }
}
else {
    Write-Info "Reading AI Engine rules from SQL ($SqlServer, $SqlDatabase)"
    $collected = Get-SqlAieRules
    Write-Info "Reading alarm history for the last $AlarmDays days from SQL ($SqlAlarmDatabase) ..."
    try { $alarmData = Get-SqlAlarmSummary }
    catch { throw "Alarm history could not be read from $SqlAlarmDatabase. $($_.Exception.Message)" }
    Write-Info "$($alarmData.total) AI Engine alarms counted, across $(@($alarmData.rows).Count) rules"
    $logSources = $null
    if (-not $NoSurface) {
        Initialize-Api
        Write-Info "Reading log sources from $($script:BaseUrlValue) (GET requests only) ..."
        $logSources = Get-LogSources
        Write-Info "$($logSources.rows.Count) log sources"
    }
    $soc = $null
    if (-not $NoSoc) {
        Write-Info "Reading SOC performance metrics for the last $SocDays days from SQL ..."
        try {
            $soc = Get-SqlSocMetrics
            if ($soc.ok) { Write-Info ("SOC: {0} alarms, MTTD {1}, MTTR {2}, {3} cases" -f $soc.kpis['alarms'], (Format-SocDuration $soc.kpis['mttd']), (Format-SocDuration $soc.kpis['mttr']), $(if ($null -ne $soc.kpis['cases']) { $soc.kpis['cases'] } else { '-' })) }
        }
        catch { Add-DataNote "SOC performance metrics could not be read: $($_.Exception.Message)"; $soc = $null }
    }
    if ($SaveRaw) {
        if ($soc) { Write-TextFile (& $rawFile 'soc') (ConvertTo-JsonText $soc) }
        Write-TextFile (& $rawFile 'rules') (ConvertTo-JsonText $collected)
        Write-TextFile (& $rawFile 'alarms') (ConvertTo-JsonText $alarmData)
        if ($logSources) { Write-TextFile (& $rawFile 'logsources') (ConvertTo-JsonText $logSources) }
        Write-Warn 'Raw data saved in the data folder of this run. It holds details of this deployment - keep it private.'
    }
}

# Use the alarm history that actually exists (alarm retention), so 'No alarm on record' and 'Gone quiet' mean what they say
$historyDays = Get-Field $alarmData 'historyDays'
if ($historyDays -and [int]$historyDays -lt ($AlarmDays - 1)) {
    $AlarmDays = [math]::Max(1, [int]$historyDays)
    Add-DataNote "Alarm history only goes back $AlarmDays days (the alarm retention), so 'No alarm on record' means no alarm in those $AlarmDays days."
}
if ($AlarmDays -le $StaleDays) { Add-DataNote "Alarm history covers $AlarmDays days, no more than the $StaleDays-day active window, so no rule can show as gone quiet. Lower -StaleDays to measure it." }
else { Write-Info "Active: an alarm in the last $StaleDays days. Gone quiet: last alarm $StaleDays-$AlarmDays days ago. No alarm on record: none in $AlarmDays days." }

if (-not $alarmData.total -and -not @($alarmData.rows | Where-Object { $_ }).Count) { Add-DataNote "No AI Engine alarms were found for the last $AlarmDays days, so no rule can show as validated." }

# =================================================================== ATT&CK lookups
$techById = @{}
$subsByParent = @{}
foreach ($t in $attack['techniques']) {
    $techById[$t['id']] = $t
    if ($t['isSub']) {
        if (-not $subsByParent.ContainsKey($t['parent'])) { $subsByParent[$t['parent']] = New-Object System.Collections.Generic.List[object] }
        $subsByParent[$t['parent']].Add($t)
    }
}
$retiredIds = $attack['retired']
$deprecatedIds = @{}
foreach ($d in $attack['deprecated']) { $deprecatedIds[$d] = $true }
$groupIndexByTech = @{}
for ($g = 0; $g -lt $attack['groups'].Count; $g++) {
    foreach ($tid in $attack['groups'][$g]['techniques']) {
        if (-not $groupIndexByTech.ContainsKey($tid)) { $groupIndexByTech[$tid] = New-Object System.Collections.Generic.List[int] }
        $groupIndexByTech[$tid].Add($g)
    }
}
foreach ($tid in @($groupIndexByTech.Keys)) { $groupIndexByTech[$tid] = $groupIndexByTech[$tid].ToArray() }

# =================================================================== Rule name tags -> techniques
function Resolve-RuleTags([string]$Name) {
    $ids = New-Object System.Collections.Generic.List[string]
    $issues = New-Object System.Collections.Generic.List[string]
    foreach ($m in $tagPattern.Matches($Name)) {
        $raw = $m.Value.ToUpperInvariant()
        $parent = 'T' + $m.Groups[1].Value
        $sub = $m.Groups[2].Value
        if ($parent.Length -ne 5) { $issues.Add("Unreadable tag $raw"); continue }
        $id = $parent
        if ($sub.Length -eq 3) { $id = "$parent.$sub" }
        elseif ($sub) { $issues.Add("Incomplete tag $raw, counted as $parent") }
        if ($retiredIds.ContainsKey($id)) {
            $issues.Add("Retired tag $id, now $($retiredIds[$id])")
            $id = $retiredIds[$id]
        }
        elseif ($deprecatedIds.ContainsKey($id)) { $issues.Add("Deprecated tag $id, not counted"); continue }
        elseif (-not $techById.ContainsKey($id)) {
            if ($sub.Length -eq 3 -and $techById.ContainsKey($parent)) { $issues.Add("Unknown tag $id, counted as $parent"); $id = $parent }
            else { $issues.Add("Unknown tag $id, not counted"); continue }
        }
        if (-not $ids.Contains($id)) { $ids.Add($id) }
    }
    return @{ ids = $ids.ToArray(); issues = $issues.ToArray() }
}

# =================================================================== One record per rule
$statusRank = @{ enabled = 6; learning = 5; '_varies' = 4; suspended = 3; paused = 2; disabled = 1 }
$rulesByKey = [ordered]@{}   # one record per rule
foreach ($row in $collected.rules) {
    $name = [string](Get-Field $row 'ruleName')
    if (-not $name) { continue }
    $ruleId = Get-Field $row 'ruleId'
    $key = if ($null -ne $ruleId) { "id$ruleId" } else { 'name' + (Get-AlarmName $name) }
    $status = ([string](Get-Field $row 'ruleStatus')).ToLowerInvariant()
    if (-not $rulesByKey.Contains($key)) {
        $rulesByKey[$key] = @{
            key = $key; ruleId = $ruleId; name = $name; ruleStatus = $status; alarmOn = (Get-Field $row 'alarmStatus')
            group = [string](Get-Field $row 'ruleGroup'); priority = [string](Get-Field $row 'runtimePriority')
            activation = (ConvertTo-UtcDate (Get-Field $row 'activationDate')); expiration = (ConvertTo-UtcDate (Get-Field $row 'expirationDate'))

        }
    }
    $r = $rulesByKey[$key]
    if (($statusRank[$status] + 0) -gt ($statusRank[$r.ruleStatus] + 0)) { $r.ruleStatus = $status }
    if ((Get-Field $row 'alarmStatus') -eq $true) { $r.alarmOn = $true }
}
$alarmByKey = @{}
foreach ($a in $alarmData.rows) { $alarmByKey[$a.key] = $a }
$matchedAlarmKeys = @{}

$rules = New-Object System.Collections.Generic.List[object]
foreach ($r in $rulesByKey.Values) {
    $st = $r.ruleStatus
    $tags = Resolve-RuleTags $r.name
    $issues = New-Object System.Collections.Generic.List[string]
    foreach ($i in $tags.issues) { $issues.Add($i) }
    $enabled = $st -in '', 'enabled', 'learning', '_varies'
    if ($enabled -and $r.expiration -and $r.expiration -lt $now) { $enabled = $false; $issues.Add('Expired') }
    $alarmKey = Get-AlarmName $r.name
    $alarm = $alarmByKey[$alarmKey]
    if ($alarm) { $matchedAlarmKeys[$alarmKey] = $true }
    $last = if ($alarm) { ConvertTo-UtcDate $alarm.last } else { $null }
    $days = Get-DaysSince $last
    if (-not $enabled) { $status = if ($st -in 'suspended', 'paused') { 'Suspended' } else { 'Disabled' } }
    elseif ($last -and $days -le $StaleDays) { $status = 'Active' }
    elseif ($last) { $status = 'Quiet' }
    elseif ($r.alarmOn -eq $false) { $status = 'Unknown' }
    else { $status = 'NeverFired' }
    if ($enabled -and $tags.ids.Count -eq 0 -and $tags.issues.Count -eq 0) { $issues.Add('No technique ID') }
    $times = if ($alarm) { [int]$alarm.count } else { 0 }
    $rules.Add(@{
        key = $r.key; ruleId = $r.ruleId; name = $r.name; status = $status; enabled = $enabled; ruleStatus = $st
        learning = ($st -eq 'learning'); alarmOn = $r.alarmOn; last = (Format-UtcDate $last); days = $days; times = $times
        perDay = $(if ($times) { [math]::Round($times / $AlarmDays, 3) } else { $null })
        activation = (Format-UtcDate $r.activation); age = (Get-DaysSince $r.activation); expires = (Format-UtcDate $r.expiration)
        group = $r.group; priority = $r.priority
        techniques = $tags.ids; issues = $issues.ToArray()
    })
}
$enabledRules = @($rules | Where-Object { $_.enabled })
Write-Info "$($rules.Count) rules, $($enabledRules.Count) enabled, $(@($enabledRules | Where-Object { $_.techniques.Count }).Count) with a technique ID"

$unmatchedAie = @($alarmData.rows | Where-Object { -not $matchedAlarmKeys.ContainsKey($_.key) -and $_.name -match '^\s*AIE\s*:' })
if ($unmatchedAie.Count) {
    Add-DataNote ("AI Engine alarm names with no matching rule name: $($unmatchedAie.Count). Those alarms were not counted (often deleted or renamed rules). Examples: " + (@($unmatchedAie | Select-Object -First 3 | ForEach-Object { $_.name }) -join '; '))
}

# =================================================================== Technique status and score
$scoreBands = @{ validated = @(75, 100); quiet = @(50, 74); unvalidated = @(20, 49) }
$statusRankT = @{ none = 0; unvalidated = 1; quiet = 2; validated = 3 }
$ruleToTech = @{ Active = 'validated'; Quiet = 'quiet'; NeverFired = 'unvalidated'; Unknown = 'unvalidated' }
$statusLabel = @{ validated = 'Validated'; quiet = 'Quiet'; unvalidated = 'Unvalidated'; none = 'Not covered' }

function Get-TechScore([string]$Status, $RuleStatuses) {
    if (-not $scoreBands.ContainsKey($Status)) { return 0 }
    $band = $scoreBands[$Status]
    $n = @($RuleStatuses | Where-Object { $ruleToTech[$_] -eq $Status }).Count
    return [math]::Min($band[1], $band[0] + ([math]::Max($n, 1) - 1) * 5)
}

$rulesByTech = @{}
foreach ($r in $enabledRules) {
    foreach ($id in $r.techniques) {
        if (-not $rulesByTech.ContainsKey($id)) { $rulesByTech[$id] = New-Object System.Collections.Generic.List[object] }
        $rulesByTech[$id].Add($r)
    }
}
# Plain arrays from here on: in PowerShell 5.1, @($list) fails on a generic list that holds hashtables
foreach ($id in @($rulesByTech.Keys)) { $rulesByTech[$id] = $rulesByTech[$id].ToArray() }
function Get-RuleView($List) {
    $out = @(foreach ($x in @($List)) { if ($x) { [ordered]@{ name = $x.name; status = $x.status; last = $x.last } } })
    return , $out
}
function Get-BestStatus($List) {
    $best = 'none'
    foreach ($x in @($List)) {
        if (-not $x) { continue }
        $s = $ruleToTech[$x.status]
        if ($statusRankT[$s] -gt $statusRankT[$best]) { $best = $s }
    }
    return $best
}

$columns = [ordered]@{}
foreach ($t in $attack['tactics']) { $columns[$t['short']] = [ordered]@{ id = $t['id']; name = $t['name']; techs = New-Object System.Collections.Generic.List[object] } }
$parentRecords = [ordered]@{}
$techSnapshot = [ordered]@{}
foreach ($t in $attack['techniques']) {
    if ($t['isSub']) { continue }
    $id = $t['id']
    $direct = $rulesByTech[$id]
    $status = Get-BestStatus $direct
    $rolled = $status
    $viaSub = $false
    $subViews = New-Object System.Collections.Generic.List[object]
    $grp = New-Object 'System.Collections.Generic.HashSet[int]'
    if ($groupIndexByTech.ContainsKey($id)) { foreach ($g in $groupIndexByTech[$id]) { [void]$grp.Add($g) } }
    $allRolled = @{}
    foreach ($x in @($direct)) { if ($x) { $allRolled[$x.key] = $x.status } }
    $subList = if ($subsByParent.ContainsKey($id)) { @($subsByParent[$id] | Sort-Object { $_['id'] }) } else { @() }
    foreach ($s in $subList) {
        $sid = $s['id']
        $subRules = $rulesByTech[$sid]
        $subStatus = Get-BestStatus $subRules
        $subGroups = @(if ($groupIndexByTech.ContainsKey($sid)) { $groupIndexByTech[$sid] })
        foreach ($g in $subGroups) { [void]$grp.Add($g) }
        foreach ($x in @($subRules)) { if ($x) { $allRolled[$x.key] = $x.status } }
        if ($statusRankT[$subStatus] -gt $statusRankT[$rolled]) { $rolled = $subStatus; $viaSub = $status -eq 'none' }
        $subViews.Add([ordered]@{
            id = $sid; name = $s['name']; fullName = "$($t['name']): $($s['name'])"; link = $s['link']; desc = $s['desc']
            status = $subStatus; score = (Get-TechScore $subStatus @(@($subRules) | Where-Object { $_ } | ForEach-Object { $_.status }))
            rules = (Get-RuleView $subRules); plat = @($s['plat']); grp = $subGroups
        })
        $techSnapshot[$sid] = @{ name = "$($t['name']): $($s['name'])"; status = $subStatus }
    }
    $rec = [ordered]@{
        id = $id; name = $t['name']; link = $t['link']; desc = $t['desc']; status = $status; rolled = $rolled; viaSub = $viaSub
        score = (Get-TechScore $status @(@($direct) | Where-Object { $_ } | ForEach-Object { $_.status }))
        rolledScore = (Get-TechScore $rolled @($allRolled.Values))
        rules = (Get-RuleView $direct); subs = $subViews.ToArray(); plat = @($t['plat']); grp = @($grp | Sort-Object)
    }
    $parentRecords[$id] = $rec
    $techSnapshot[$id] = @{ name = $t['name']; status = $status }
    foreach ($short in $t['tactics']) { if ($columns.Contains($short)) { $columns[$short].techs.Add($rec) } }
}
$matrix = New-Object System.Collections.Generic.List[object]
foreach ($c in $columns.Values) {
    if ($c.techs.Count -eq 0) { continue }
    # Like the Outcomes Navigator: covered techniques first (highest score first), then the rest A-Z
    $sorted = @($c.techs | Sort-Object @{ Expression = { $_.rolledScore }; Descending = $true }, @{ Expression = { $_.name.ToLowerInvariant() } })
    $matrix.Add([ordered]@{ id = $c.id; name = $c.name; techs = $sorted })
}

# =================================================================== Attack surface
$surface = $null
$surfaceError = ''
if ($logSources -and $logSources.ok) {
    $types = @{}
    foreach ($ls in $logSources.rows) {
        $typeName = if ($ls.type) { $ls.type } else { '(no log source type)' }
        if (-not $types.ContainsKey($typeName)) {
            $types[$typeName] = @{ product = $typeName; total = 0; receiving = 0; silent = 0; never = 0; last = $null; entities = @{}; sources = New-Object System.Collections.Generic.List[object] }
        }
        $b = $types[$typeName]
        $last = ConvertTo-UtcDate $ls.maxLogDate
        $days = Get-DaysSince $last
        $state = if (-not $last) { 'Never logged' } elseif ($days -le $SilentDays) { 'Sending' } else { 'Stopped' }
        $b.total++
        if ($state -eq 'Sending') { $b.receiving++ } elseif ($state -eq 'Stopped') { $b.silent++ } else { $b.never++ }
        if ($last -and (-not $b.last -or $last -gt $b.last)) { $b.last = $last }
        if ($ls.entity) { $b.entities[$ls.entity] = $true }
        $b.sources.Add([ordered]@{ name = $ls.name; host = $ls.host; entity = $ls.entity; status = $ls.status; last = (Format-UtcDate $last); days = $days; state = $state })
    }
    $products = foreach ($b in $types.Values) {
        $state = if ($b.total -eq $b.never) { 'Never logged' } elseif ($b.receiving -eq 0) { 'Gone dark' } elseif ($b.silent -gt 0) { 'Partly silent' } else { 'Receiving' }
        [ordered]@{
            product = $b.product; status = $state; total = $b.total; receiving = $b.receiving; silent = $b.silent; never = $b.never
            lastLog = (Format-UtcDate $b.last); days = (Get-DaysSince $b.last); entities = @($b.entities.Keys | Sort-Object)
            sources = @($b.sources | Sort-Object @{ Expression = { $_.state -eq 'Sending' } }, @{ Expression = { $_.name } })
        }
    }
    $surface = [ordered]@{ silentDays = $SilentDays; collectedAt = $generated; products = @($products | Sort-Object { $_.product }); errors = @() }
}
elseif ($logSources) {
    $surfaceError = "Log sources could not be read from the Admin API ($($logSources.error))."
    Add-DataNote $surfaceError
}

# =================================================================== KPIs, snapshot, changes
$parents = @($parentRecords.Values)
$covered = @($parents | Where-Object { $_.status -ne 'none' }).Count
$coveredIncl = @($parents | Where-Object { $_.rolled -ne 'none' }).Count
$validated = @($parents | Where-Object { $_.rolled -eq 'validated' }).Count
$subTotal = 0; $subCovered = 0; $subValidated = 0
foreach ($p in $parents) {
    foreach ($s in $p.subs) {
        $subTotal++
        if ($s.status -ne 'none') { $subCovered++ }
        if ($s.status -eq 'validated') { $subValidated++ }
    }
}
$scoreSum = 0; $validatedScoreSum = 0
foreach ($p in $parents) { $scoreSum += $p.rolledScore; if ($p.rolled -eq 'validated') { $validatedScoreSum += $p.rolledScore } }
$countRules = { param($st) @($rules | Where-Object { $_.status -eq $st }).Count }
$issueCount = { param($pattern) @($rules | Where-Object { @($_.issues | Where-Object { $_ -match $pattern }).Count -gt 0 }).Count }
$tagged = @($enabledRules | Where-Object { $_.techniques.Count -gt 0 })
$kpis = [ordered]@{
    rulesReturned = $rules.Count; enabledRules = $enabledRules.Count
    testModeRules = @($enabledRules | Where-Object { $_.learning }).Count
    parentsTotal = $parents.Count; parentsCovered = $covered; parentsCoveredPct = (Get-Pct $coveredIncl $parents.Count)
    parentsCoveredInclSubs = $coveredIncl; parentsValidated = $validated; validatedPct = (Get-Pct $validated $parents.Count)
    subsTotal = $subTotal; subsCovered = $subCovered; subsCoveredPct = (Get-Pct $subCovered $subTotal)
    subsValidated = $subValidated; subsValidatedPct = (Get-Pct $subValidated $subTotal)
    parentsViaSubOnly = @($parents | Where-Object { $_.viaSub }).Count
    rulesActive = (& $countRules 'Active'); rulesQuiet = (& $countRules 'Quiet'); rulesNeverFired = (& $countRules 'NeverFired')
    rulesUnknown = (& $countRules 'Unknown'); rulesAutoDisabled = (& $countRules 'Suspended')
    noMitreTag = (& $issueCount '^No technique ID'); rulesTagged = $tagged.Count
    subTechniqueTags = @($tagged | Where-Object { @($_.techniques | Where-Object { $_ -match '\.' }).Count -gt 0 }).Count
    retiredTags = (& $issueCount '^Retired'); badTags = (& $issueCount '^(Unknown|Incomplete|Unreadable|Deprecated)')
    coverageScore = $(if ($parents.Count) { [int][math]::Round($scoreSum / $parents.Count) } else { 0 })
    coverageScoreSum = $scoreSum; coverageScoreTechniques = $parents.Count
    validatedScore = $(if ($parents.Count) { [int][math]::Round($validatedScoreSum / $parents.Count) } else { 0 })
    alarmsRead = $alarmData.total
}

$snapshotRules = [ordered]@{}
foreach ($r in $rules) { $snapshotRules[$r.key] = @{ name = $r.name; status = $r.status; enabled = $r.enabled; last = $r.last } }
$snapshotSurface = $null
if ($surface) {
    $snapshotSurface = [ordered]@{}
    foreach ($p in $surface.products) { $snapshotSurface[$p.product] = @{ status = $p.status; receiving = $p.receiving; total = $p.total } }
}
$snapshot = [ordered]@{
    version = 1; deployment = $Deployment; generatedAt = $generated; staleDays = $StaleDays; kpis = $kpis
    techniques = $techSnapshot; rules = $snapshotRules; surface = $snapshotSurface
    soc = $(if ($soc -and (Get-Field $soc 'ok')) { [ordered]@{ days = (Get-Field $soc 'days'); kpis = (Get-Field $soc 'kpis') } } else { $null })
}

function Compare-Snapshots($Prev, $Cur) {
    $changes = New-Object System.Collections.Generic.List[object]
    $add = { param($kind, $item, $from, $to) $changes.Add([ordered]@{ change = $kind; item = $item; from = $from; to = $to }) }
    $prevT = Get-Field $Prev 'techniques'
    $curT = $Cur.techniques
    foreach ($id in @(@($prevT.Keys) + @($curT.Keys) | Sort-Object -Unique)) {
        $a = if ($prevT.ContainsKey($id)) { $prevT[$id]['status'] } else { 'none' }
        $b = if ($curT.Contains($id)) { $curT[$id].status } else { 'none' }
        if ($a -eq $b) { continue }
        $kind = if ($a -eq 'none') { 'Coverage gained' } elseif ($b -eq 'none') { 'Coverage lost' } elseif ($statusRankT[$b] -gt $statusRankT[$a]) { 'Technique improved' } else { 'Technique degraded' }
        $name = if ($curT.Contains($id)) { $curT[$id].name } else { $prevT[$id]['name'] }
        & $add $kind "$id $name" $statusLabel[$a] $statusLabel[$b]
    }
    $prevR = Get-Field $Prev 'rules'
    $curR = $Cur.rules
    foreach ($key in @(@($prevR.Keys) + @($curR.Keys) | Sort-Object -Unique)) {
        $a = if ($prevR.ContainsKey($key)) { $prevR[$key] } else { $null }
        $b = if ($curR.Contains($key)) { $curR[$key] } else { $null }
        if (-not $a) { if ($b.enabled) { & $add 'Rule added' $b.name '' $b.status }; continue }
        if (-not $b) { & $add 'Rule removed' $a['name'] $a['status'] ''; continue }
        if ($a['status'] -eq $b.status) { continue }
        if ($b.status -eq 'Suspended') { $kind = 'Rule suspended' }
        elseif ($a['status'] -eq 'Active' -and $b.status -eq 'Quiet') { $kind = 'Rule stopped firing' }
        elseif ($b.status -eq 'Disabled') { $kind = 'Rule disabled' }
        elseif ($a['status'] -in 'Disabled', 'Suspended') { $kind = 'Rule enabled' }
        elseif ($b.status -eq 'Active') { $kind = 'Rule started firing' }
        else { $kind = 'Rule status changed' }
        & $add $kind $b.name $a['status'] $b.status
    }
    $prevS = Get-Field $Prev 'surface'
    if ($prevS -and $Cur.surface) {
        foreach ($type in $Cur.surface.Keys) {
            $b = $Cur.surface[$type]
            if (-not $prevS.ContainsKey($type)) { & $add 'New log source type' $type '' $b.status; continue }
            $a = $prevS[$type]
            if ($a['status'] -eq $b.status) { continue }
            $kind = if ($b.status -eq 'Gone dark') { 'Source stopped sending' } elseif ($a['status'] -eq 'Gone dark') { 'Source recovered' } else { 'Source status changed' }
            & $add $kind $type $a['status'] $b.status
        }
    }
    $order = 'Rule suspended', 'Source stopped sending', 'Rule stopped firing', 'Coverage lost', 'Technique degraded', 'Rule disabled', 'Rule removed',
        'Coverage gained', 'Technique improved', 'Source recovered', 'New log source type', 'Rule added', 'Rule enabled', 'Rule started firing', 'Source status changed', 'Rule status changed'
    return , @($changes | Sort-Object { [array]::IndexOf($order, $_.change) })
}

$prev = $null
$changes = @()
if (-not $NoCompare -and (Test-Path $deploymentRoot)) {
    $previousFile = Get-ChildItem -Path $deploymentRoot -Directory | Where-Object { $_.FullName -ne $outDir } | Sort-Object Name -Descending |
        ForEach-Object { foreach ($candidate in (Join-Path $_.FullName 'data\snapshot.json'), (Join-Path $_.FullName 'snapshot.json')) { if (Test-Path $candidate) { [pscustomobject]@{ Name = $_.Name; File = $candidate } } } } |
        Select-Object -First 1
    if ($previousFile) {
        try {
            $prev = ConvertFrom-JsonText (Read-TextFile $previousFile.File)
            $changes = Compare-Snapshots $prev $snapshot
            Write-Info "Compared with previous run $($previousFile.Name): $($changes.Count) changes"
        }
        catch {
            $prev = $null
            Write-Warn "Could not compare with the previous run: $($_.Exception.Message)"
        }
    }
}

# =================================================================== Output files
function ConvertTo-Html([string]$Text) { return [System.Net.WebUtility]::HtmlEncode($Text) }

$matrixColumns = 'tacticId', 'tactic', 'techniqueId', 'techniqueName', 'isSubtechnique', 'parentTechniqueId', 'status', 'score',
    'statusInclSubtechniques', 'scoreInclSubtechniques', 'ruleCount', 'activeRules', 'quietRules', 'noAlarmRules', 'lastAlarm', 'rules',
    'platforms', 'threatGroupCount', 'threatGroups', 'mitreUrl'
$groupNames = @($attack['groups'] | ForEach-Object { $_['name'] })
$matrixRows = New-Object System.Collections.Generic.List[object]
function Add-MatrixRow($Col, $T, [string]$Parent, [string]$RolledStatus, [int]$RolledScore) {
    $st = @($T.rules | ForEach-Object { $_.status })
    $lastDates = @($T.rules | ForEach-Object { $_.last } | Where-Object { $_ } | Sort-Object -Descending)
    $row = [ordered]@{
        tacticId = $Col.id; tactic = $Col.name; techniqueId = $T.id; techniqueName = $(if ($T.Contains('fullName')) { $T.fullName } else { $T.name })
        isSubtechnique = $(if ($Parent) { 'True' } else { 'False' }); parentTechniqueId = $Parent; status = $statusLabel[$T.status]; score = $T.score
        statusInclSubtechniques = $statusLabel[$RolledStatus]; scoreInclSubtechniques = $RolledScore; ruleCount = @($T.rules).Count
        activeRules = @($st | Where-Object { $_ -eq 'Active' }).Count; quietRules = @($st | Where-Object { $_ -eq 'Quiet' }).Count
        noAlarmRules = @($st | Where-Object { $_ -in 'NeverFired', 'Unknown' }).Count; lastAlarm = $(if ($lastDates.Count) { $lastDates[0] } else { '' })
        rules = (@($T.rules | ForEach-Object { $_.name } | Sort-Object) -join '; '); platforms = (@($T.plat) -join '; ')
        threatGroupCount = @($T.grp).Count; threatGroups = (@($T.grp | ForEach-Object { $groupNames[$_] } | Sort-Object) -join '; '); mitreUrl = $T.link
    }
    $matrixRows.Add($row)
}
foreach ($col in $matrix) {
    foreach ($t in @($col.techs | Sort-Object { $_.id })) {
        Add-MatrixRow $col $t '' $t.rolled $t.rolledScore
        foreach ($s in $t.subs) { Add-MatrixRow $col $s $t.id $s.status $s.score }
    }
}
$csvName = "attack_matrix_$stamp.csv"
$matrixRows | ForEach-Object { [pscustomobject]$_ } | Export-Csv -Path (Join-Path $dataDir $csvName) -NoTypeInformation -Encoding UTF8

# Rules tab view (field names shared with the report page)
$techNames = @{}
foreach ($t in $attack['techniques']) { $techNames[$t['id']] = $t['name'] }
$rulesView = foreach ($r in $rules) {
    [ordered]@{
        name = $r.name; ruleId = $r.ruleId; status = $r.status; enabled = $r.enabled; testMode = $r.learning; ruleStatus = $r.ruleStatus; severity = $r.priority
        alarmOn = $r.alarmOn; last = $r.last; days = $r.days; times = $r.times; perDay = $r.perDay
        created = $r.activation; age = $r.age; expires = $r.expires; sources = @(@($r.group) | Where-Object { $_ })
        techniques = @($r.techniques | ForEach-Object { [ordered]@{ id = $_; name = [string]$techNames[$_] } }); issues = @($r.issues)
    }
}
$rules | ForEach-Object {
    [pscustomobject][ordered]@{
        rule = $_.name; ruleId = $_.ruleId; status = $_.status; enabled = $_.enabled; ruleStatus = $_.ruleStatus; alarming = $_.alarmOn; lastAlarm = $_.last
        daysSinceLastAlarm = $_.days; alarms = $_.times; perDay = $_.perDay; techniques = ($_.techniques -join '; '); ruleGroup = $_.group; runtimePriority = $_.priority
        issues = ($_.issues -join '; ')
    }
} | Export-Csv -Path (Join-Path $dataDir "rules_$stamp.csv") -NoTypeInformation -Encoding UTF8

$gapRows = foreach ($p in $parents) {
    if ($p.rolled -eq 'none') {
        [pscustomobject][ordered]@{ techniqueId = $p.id; technique = $p.name; threatGroups = @($p.grp).Count; mitreUrl = $p.link }
    }
}
@($gapRows | Sort-Object threatGroups -Descending) | Export-Csv -Path (Join-Path $dataDir "gaps_$stamp.csv") -NoTypeInformation -Encoding UTF8
if ($surface) {
    $surface.products | ForEach-Object { $type = $_.product; $_.sources | ForEach-Object {
        [pscustomobject][ordered]@{ logSourceType = $type; logSource = $_.name; entity = $_.entity; host = $_.host; status = $_.status; lastLog = $_.last; daysSinceLastLog = $_.days; state = $_.state }
    } } | Export-Csv -Path (Join-Path $dataDir "log_sources_$stamp.csv") -NoTypeInformation -Encoding UTF8
}

# ATT&CK Navigator layer
$navColours = @{ validated = '#31a717'; quiet = '#1f72d0'; unvalidated = '#9b1fc0' }
$navTechniques = foreach ($id in $rulesByTech.Keys) {
    $s = Get-BestStatus $rulesByTech[$id]
    $names = @($rulesByTech[$id] | ForEach-Object { $_.name } | Sort-Object -Unique)
    if ($s -ne 'none') {
        [ordered]@{ techniqueID = $id; score = $names.Count; color = $navColours[$s]; enabled = $true; showSubtechniques = $false
            comment = "$($statusLabel[$s]) - $($names.Count) rule(s): " + (@($names | Select-Object -First 20) -join '; ') }
    }
}
Write-TextFile (Join-Path $dataDir 'attack_navigator_layer.json') (ConvertTo-JsonText ([ordered]@{
    name = "LogRhythm Outcomes Navigator ($Deployment)"; versions = [ordered]@{ attack = ($attack['version'] -split '\.')[0]; navigator = '5.1.0'; layer = '4.5' }
    domain = 'enterprise-attack'; description = "LogRhythm AI Engine rule coverage, generated $generated"; sorting = 3
    layout = [ordered]@{ layout = 'side'; showID = $true; showName = $true }; hideDisabled = $false; techniques = @($navTechniques)
    legendItems = @([ordered]@{ label = 'Validated (alarm recently)'; color = $navColours.validated }, [ordered]@{ label = 'Quiet (alarmed before, not recently)'; color = $navColours.quiet }, [ordered]@{ label = 'Unvalidated (no alarm on record)'; color = $navColours.unvalidated })
    showTacticRowBackground = $false; selectTechniquesAcrossTactics = $true; selectSubtechniquesWithParent = $false
}))
Write-TextFile (Join-Path $dataDir 'snapshot.json') (ConvertTo-JsonText $snapshot)

# Changes tab
if ($prev) {
    $prevWhen = ConvertTo-Html ([string](Get-Field $prev 'generatedAt'))
    $thresholdNote = ''
    $prevStale = Get-Field $prev 'staleDays'
    if ($prevStale -and $prevStale -ne $StaleDays) {
        $thresholdNote = "<p class=`"sub`" style=`"color:var(--warn)`"><strong>Note:</strong> the previous run counted a rule as active if it raised an alarm within $prevStale days; this run uses $StaleDays days. Some rules change status because of that.</p>"
    }
    if ($changes.Count) {
        $rowsHtml = @($changes | ForEach-Object { "<tr><td>$(ConvertTo-Html $_.change)</td><td>$(ConvertTo-Html $_.item)</td><td>$(ConvertTo-Html $_.from)</td><td>$(ConvertTo-Html $_.to)</td></tr>" }) -join ''
        $changesBody = "<div class=`"table-wrap`"><table class=`"data-table`" id=`"tblChanges`"><thead><tr><th>Change</th><th>Item</th><th>From</th><th>To</th></tr></thead><tbody>$rowsHtml</tbody></table></div>"
    }
    else { $changesBody = '<div class="footer-note">Nothing changed.</div>' }
    $changesHtml = "<div class=`"panel`"><h2>Changes since last run ($prevWhen)</h2>$thresholdNote<p class=`"sub`">Rules that were suspended or stopped firing, and log source types that stopped sending, are listed first. These are the most likely signs that something has broken.</p>$changesBody</div>"
    $compareMeta = "<div>Compared with run</div><div>$prevWhen</div>"
    $changeCount = [string]$changes.Count
}
else {
    $changesHtml = '<div class="panel"><h2>Changes since last run</h2><p class="sub">No previous run for this deployment was found. Run the report again later (for example weekly) to see rules that stopped firing, and coverage gained or lost.</p></div>'
    $compareMeta = '<div>No previous run to compare with</div>'
    $changeCount = ''
}

# HTML report
$plats = @{}
foreach ($t in $attack['techniques']) { foreach ($x in $t['plat']) { $plats[$x] = $true } }
$platformOrder = 'Windows', 'macOS', 'Linux', 'Identity Provider', 'Office Suite', 'SaaS', 'IaaS', 'Containers', 'Network Devices', 'ESXi', 'PRE'
$platformList = @($platformOrder | Where-Object { $plats.ContainsKey($_) }) + @($plats.Keys | Where-Object { $platformOrder -notcontains $_ } | Sort-Object)
$sectorCounts = foreach ($s in $attack['sectors']) {
    $n = @($attack['groups'] | Where-Object { $_['sectors'] -contains $s }).Count
    if ($n) { [ordered]@{ name = $s; groups = $n } }
}
$attackHtml = [ordered]@{
    version = $attack['version']; platforms = $platformList; sectors = @($sectorCounts)
    groups = @($attack['groups'] | ForEach-Object { [ordered]@{ id = $_['id']; name = $_['name']; url = $_['url']; sectors = @($_['sectors']); aliases = @($_['aliases']); desc = $_['description']; techniques = @($_['techniques']) } })
}
$csvEmbed = [ordered]@{ columns = $matrixColumns; rows = @($matrixRows | ForEach-Object { $row = $_; , @($matrixColumns | ForEach-Object { $row[$_] }) }) }
$logoBytes = Get-AssetBytes 'logo_mark.png'
$logoSrc = 'data:image/png;base64,' + [Convert]::ToBase64String($logoBytes)
$notesHtml = (@($script:DataNotes | ForEach-Object { "<div class=`"datanote`">$(ConvertTo-Html $_)</div>" }) -join '')

$html = Get-AssetText 'report_template.html'
$tokens = [ordered]@{
    '%%CUSTOMER_LOGO%%' = $(if ($script:Logo) { "<img class=`"custlogo`" src=`"data:$($script:Logo.mime);base64,$([Convert]::ToBase64String($script:Logo.bytes))`" alt=`"$(ConvertTo-Html $Deployment)`" />" } else { '' })
    '%%REGION%%' = (ConvertTo-Html $Deployment); '%%VERSION%%' = $script:Version; '%%DEFAULT_SECTOR%%' = (ConvertTo-JsonText ([string]$sectorName))
    '%%REPORT_ID%%' = (ConvertTo-JsonText "$safeDeployment-$generated"); '%%LOGO_SRC%%' = $logoSrc; '%%GENERATED%%' = (ConvertTo-Html $generated)
    '%%STALE%%' = [string]$StaleDays; '%%ALARM_DAYS%%' = [string]$AlarmDays; '%%COMPARE_META%%' = $compareMeta; '%%CHANGE_COUNT%%' = $changeCount
    '%%CHANGES%%' = $changesHtml; '%%PRIORITY_PANEL%%' = ''; '%%DATA_NOTES%%' = $notesHtml; '%%SURFACE_ERROR%%' = (ConvertTo-JsonText $surfaceError)
    '%%RULES_JSON%%' = (ConvertTo-JsonText @($rulesView)); '%%MATRIX_CSV_NAME%%' = (ConvertTo-JsonText $csvName)
    '%%PREV_KPIS%%' = (ConvertTo-JsonText $(if ($prev) { Get-Field $prev 'kpis' } else { $null })); '%%KPIS%%' = (ConvertTo-JsonText $kpis)
    '%%ATTACK_JSON%%' = (ConvertTo-JsonText $attackHtml); '%%SURFACE_JSON%%' = (ConvertTo-JsonText $surface)
    '%%MATRIX_CSV%%' = (ConvertTo-JsonText $csvEmbed); '%%MATRIX_JSON%%' = (ConvertTo-JsonText $matrix.ToArray())
}
foreach ($k in $tokens.Keys) { $html = $html.Replace($k, [string]$tokens[$k]) }
# Short names for the files people open; the run folder already carries the full time stamp
$day = $now.ToString('yyyy-MM-dd')
$htmlPath = Join-Path $outDir "${safeDeployment}_MITRE_Coverage_$day.html"
Write-TextFile $htmlPath $html

# Word briefing
$wordPath = ''
if (-not $NoWord) {
    try {
        $wordPath = Join-Path $outDir "${safeDeployment}_$(if ($soc -and (Get-Field $soc 'ok')) { 'SOC' } else { 'MITRE' })_Briefing_$day.docx"
        Build-LrWordReport -Path $wordPath -Ctx @{
            deployment = $Deployment; generated = $generated; staleDays = $StaleDays; alarmDays = $AlarmDays; silentDays = $SilentDays; version = $script:Version
            kpis = $kpis; matrix = $matrix.ToArray(); attack = $attack; sector = [string]$sectorName; rules = $rules.ToArray(); parents = $parents
            surface = $surface; prev = $prev; changes = $changes; logoBytes = $logoBytes; dataNotes = $script:DataNotes.ToArray()
            soc = $(if ($soc -and (Get-Field $soc 'ok')) { $soc } else { $null }); noAnalystTable = [bool]$NoAnalystTable
        }
    }
    catch {
        $wordPath = ''
        Write-Warn "The Word briefing could not be generated: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"
    }
}

Write-Host ''
Write-Info "HTML report:   $htmlPath"
if ($wordPath) { Write-Info "Word briefing: $wordPath" }
Write-Info "CSV files, the Navigator layer and run data: $dataDir"
Write-Host ''
Write-Host ("[SUMMARY] Enabled rules={0} | With technique ID={1} | Techniques covered={2}/{3} ({4}%) | Validated={5} ({6}%) | Sub-techniques covered={7}/{8} | Active={9} Quiet={10} NoAlarm={11} AlarmingOff={12} | Tag problems={13} Retired tags={14}" -f `
    $kpis.enabledRules, $kpis.rulesTagged, $coveredIncl, $parents.Count, $kpis.parentsCoveredPct, $validated, $kpis.validatedPct, $subCovered, $subTotal, $kpis.rulesActive, $kpis.rulesQuiet, $kpis.rulesNeverFired, $kpis.rulesUnknown, $kpis.badTags, $kpis.retiredTags) -ForegroundColor Green
if ($changes.Count) {
    Write-Host "[CHANGES] since $(Get-Field $prev 'generatedAt'):" -ForegroundColor Green
    $changes | Select-Object -First 15 | ForEach-Object { Write-Host " - $($_.change): $($_.item) ($($_.from) -> $($_.to))" }
    if ($changes.Count -gt 15) { Write-Host " ... and $($changes.Count - 15) more (see the HTML report)" }
}

# Open the run folder when someone ran this by hand (not for scheduled, non-interactive or emailed runs)
$byHand = [Environment]::UserInteractive -and -not @([Environment]::GetCommandLineArgs() | Where-Object { $_ -match '^-noni' }).Count
if (-not $NoOpen -and -not $sendMail -and $byHand) {
    try { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$outDir`"" } catch { Write-Warn "Could not open File Explorer: $($_.Exception.Message)" }
}

if ($sendMail) {
    $enc = { param($v) [Net.WebUtility]::HtmlEncode([string]$v) }
    $prevKpis = if ($prev) { Get-Field $prev 'kpis' } else { $null }
    $deltaOf = {
        param($key)
        if (-not $prevKpis) { return '' }
        $before = Get-Field $prevKpis $key
        if ($null -eq $before) { return '' }
        $d = [math]::Round([double]$kpis[$key] - [double]$before, 1)
        if ($d -gt 0) { return "+$d vs last run" } elseif ($d -lt 0) { return "$d vs last run" } else { return 'no change vs last run' }
    }
    $changeHtml = if (-not $prev) { 'This is the first run for this deployment, so there is nothing to compare with yet.' }
        elseif (-not @($changes).Count) { "No changes since the last run on $(& $enc (Get-Field $prev 'generatedAt'))." }
        else {
            $items = @($changes | Select-Object -First 10 | ForEach-Object { "<li>$(& $enc $_.change): $(& $enc $_.item) ($(& $enc $_.from) &rarr; $(& $enc $_.to))</li>" })
            $more = if (@($changes).Count -gt 10) { "<li>... and $(@($changes).Count - 10) more in the HTML report</li>" } else { '' }
            "$(@($changes).Count) changes since the last run on $(& $enc (Get-Field $prev 'generatedAt')):<ul style=`"margin:6px 0 0 0;padding-left:18px`">$($items -join '')$more</ul>"
        }
    $notesHtml = if ($script:DataNotes.Count) { '<p style="margin:16px 0 0 0;font-size:12px;color:#8a6d1a">' + ((@($script:DataNotes) | ForEach-Object { & $enc $_ }) -join '<br>') + '</p>' } else { '' }
    # SOC performance block and tokens. Colours: green better, red worse, grey no change or no comparison
    $socOk = [bool]($soc -and (Get-Field $soc 'ok'))
    $sk = if ($socOk) { Get-Field $soc 'kpis' } else { @{} }
    $period = "$SocDays days"
    $deltaColour = { param($d) if ($d.good -eq $true) { '#15803d' } elseif ($d.good -eq $false) { '#b91c1c' } else { '#6b7280' } }
    $dMttd = Get-SocDelta $sk['mttd'] $sk['mttdPrev'] $period -Duration -LowerIsBetter
    $dMttr = Get-SocDelta $sk['mttr'] $sk['mttrPrev'] $period -Duration -LowerIsBetter
    $dAlarms = Get-SocDelta $sk['alarms'] $sk['alarmsPrev'] $period
    $dCases = Get-SocDelta $sk['cases'] $sk['casesPrev'] $period
    $socHtml = ''
    if ($socOk) {
        $tile = {
            param($label, $value, $delta, $accent)
            "<td width=`"25%`" valign=`"top`" style=`"padding:0 4px`"><div style=`"border:1px solid #e5e7eb;border-top:3px solid $accent;padding:10px 10px 9px 10px`">" +
            "<div style=`"font-size:10px;color:#6b7280;font-weight:bold;letter-spacing:.5px`">$label</div>" +
            "<div style=`"font-size:20px;font-weight:bold;color:#111827;margin-top:2px;white-space:nowrap`">$(& $enc $value)</div>" +
            "<div style=`"font-size:11px;color:$(& $deltaColour $delta);margin-top:2px`">$(& $enc $delta.text)</div></div></td>"
        }
        $tiles = (& $tile 'MTTD' (Format-SocDuration $sk['mttd']) $dMttd '#f59e0b') + (& $tile 'MTTR' (Format-SocDuration $sk['mttr']) $dMttr '#ef4444') +
                 (& $tile 'ALARMS' (Format-SocCount $sk['alarms']) $dAlarms '#3b82f6') + (& $tile 'CASES' (Format-SocCount $sk['cases']) $dCases '#8b5cf6')
        $facts = @("<b>$($sk['perDay'])</b> alarms a day")
        if ($null -ne $sk['openNow']) { $facts += "<b>$($sk['openNow'])</b> still open" }
        if ($sk['notOpened']) { $facts += "<b>$($sk['notOpened'])</b> AI Engine alarms awaiting first response" }
        if ($sk['closedUnopened']) { $facts += "<b>$($sk['closedUnopened'])</b> closed without being opened" }
        if ($null -ne $sk['logs']) { $facts += "<b>$(& $enc (Format-SocCount $sk['logs']))</b> logs processed" }
        $socHtml = "  <tr><td style=`"padding:20px 20px 4px 20px`">`n" +
            "    <div style=`"font-size:11px;color:#6b7280;font-weight:bold;letter-spacing:1px;margin:0 4px 8px 4px`">SOC PERFORMANCE &bull; LAST $SocDays DAYS</div>`n" +
            "    <table role=`"presentation`" width=`"100%`" cellpadding=`"0`" cellspacing=`"0`"><tr>$tiles</tr></table>`n" +
            "    <div style=`"font-size:12px;color:#374151;margin:10px 4px 0 4px`">$($facts -join ' &bull; ')</div>`n" +
            "    <div style=`"font-size:11px;color:#9ca3af;margin:4px 4px 0 4px`">MTTD: AI Engine alarm generated to first opened by an analyst. MTTR: generated to closed, not counting auto-closed alarms.</div>`n" +
            "  </td></tr>"
    }
    # Reporting period, for example "30 Nov to 7 Dec 2026"
    $periodText = ''
    if ($socOk) {
        $pFrom = ConvertTo-UtcDate (Get-Field $soc 'from'); $pTo = ConvertTo-UtcDate (Get-Field $soc 'to')
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $periodText = if ($pFrom.Year -eq $pTo.Year) { "$($pFrom.ToString('d MMM', $inv)) to $($pTo.ToString('d MMM yyyy', $inv))" } else { "$($pFrom.ToString('d MMM yyyy', $inv)) to $($pTo.ToString('d MMM yyyy', $inv))" }
    }
    $reportName = if ($SocDays -eq 7) { 'Weekly SOC Report' } else { 'SOC Report' }
    $logoRow = ''
    if ($script:Logo) {
        $size = if ($script:Logo.height) { " height=`"40`" width=`"$([int][math]::Round(40 * $script:Logo.width / $script:Logo.height))`"" } else { ' height="40"' }
        $logoRow = "  <tr><td align=`"center`" style=`"background:#ffffff;padding:16px 24px;border-bottom:1px solid #e5e7eb;text-align:center`"><img src=`"cid:companylogo`"$size alt=`"$(& $enc $Deployment)`" style=`"display:block;margin:0 auto;border:0;height:40px`"></td></tr>"
    }
    $mailTokens = [ordered]@{
        '%%REPORT_TITLE%%' = $(if ($socOk) { $reportName } else { 'MITRE ATT&amp;CK coverage' }); '%%SOC_SECTION%%' = $socHtml; '%%SOC_DAYS%%' = $SocDays
        '%%REPORT_PERIOD%%' = $periodText; '%%REPORT_PERIOD_LINE%%' = $(if ($periodText) { "$periodText &bull; " } else { '' }); '%%LOGO_ROW%%' = $logoRow
        '%%ALARMS_CLOSED_UNOPENED%%' = $(if ($null -ne $sk['closedUnopened']) { $sk['closedUnopened'] } else { '-' })
        '%%MTTD%%' = (Format-SocDuration $sk['mttd']); '%%MTTD_DELTA%%' = (& $enc $dMttd.text); '%%MTTR%%' = (Format-SocDuration $sk['mttr']); '%%MTTR_DELTA%%' = (& $enc $dMttr.text)
        '%%ALARMS%%' = (Format-SocCount $sk['alarms']); '%%ALARMS_DELTA%%' = (& $enc $dAlarms.text); '%%ALARMS_PER_DAY%%' = $(if ($null -ne $sk['perDay']) { $sk['perDay'] } else { '-' })
        '%%ALARMS_OPEN%%' = $(if ($null -ne $sk['openNow']) { $sk['openNow'] } else { '-' }); '%%ALARMS_NOT_OPENED%%' = $(if ($null -ne $sk['notOpened']) { $sk['notOpened'] } else { '-' })
        '%%CASES%%' = (Format-SocCount $sk['cases']); '%%CASES_DELTA%%' = (& $enc $dCases.text); '%%LOGS%%' = (& $enc (Format-SocCount $sk['logs']))
        '%%DEPLOYMENT%%' = (& $enc $Deployment); '%%GENERATED%%' = (& $enc $generated); '%%VERSION%%' = $script:Version
        '%%SECTOR%%' = (& $enc $(if ($sectorName) { $sectorName } else { 'All sectors' }))
        '%%VALIDATED_SCORE%%' = $kpis.validatedScore; '%%VALIDATED_SCORE_DELTA%%' = (& $deltaOf 'validatedScore')
        '%%COVERAGE_SCORE%%' = $kpis.coverageScore; '%%COVERAGE_SCORE_DELTA%%' = (& $deltaOf 'coverageScore')
        '%%VALIDATED_PCT%%' = $kpis.validatedPct; '%%VALIDATED_TECHNIQUES%%' = $kpis.parentsValidated
        '%%COVERED_PCT%%' = $kpis.parentsCoveredPct; '%%COVERED_TECHNIQUES%%' = $kpis.parentsCoveredInclSubs; '%%TOTAL_TECHNIQUES%%' = $kpis.parentsTotal
        '%%SUBS_VALIDATED%%' = $kpis.subsValidated; '%%SUBS_COVERED%%' = $kpis.subsCovered; '%%SUBS_TOTAL%%' = $kpis.subsTotal
        '%%RULES_ENABLED%%' = $kpis.enabledRules; '%%RULES_ACTIVE%%' = $kpis.rulesActive; '%%RULES_QUIET%%' = $kpis.rulesQuiet
        '%%RULES_NO_ALARM%%' = $kpis.rulesNeverFired; '%%RULES_ALARMING_OFF%%' = $kpis.rulesUnknown; '%%RULES_UNTAGGED%%' = $kpis.noMitreTag; '%%STALE_DAYS%%' = $StaleDays
        '%%CHANGES%%' = $changeHtml; '%%DATA_NOTES%%' = $notesHtml
    }
    $template = if ($MailTemplateFile) { [IO.File]::ReadAllText((Resolve-Path $MailTemplateFile)) } else { Get-DefaultMailTemplate }
    $subjectText = if ($MailSubject) { $MailSubject }
        elseif ($socOk) { "$reportName - %%REPORT_PERIOD%%" }
        else { 'MITRE ATT&CK coverage: %%DEPLOYMENT%% - validated score %%VALIDATED_SCORE%%/100 - ' + $now.ToString('yyyy-MM-dd') }
    foreach ($k in $mailTokens.Keys) { $template = $template.Replace($k, [string]$mailTokens[$k]); $subjectText = $subjectText.Replace($k, [Net.WebUtility]::HtmlDecode([string]$mailTokens[$k])) }
    $attachments = @($htmlPath, $wordPath | Where-Object { $_ -and (Test-Path $_) })
    $sizeMb = [math]::Round((($attachments | ForEach-Object { (Get-Item $_).Length } | Measure-Object -Sum).Sum) / 1MB, 1)
    if ($sizeMb -gt 10) { Write-Warn "The attachments total $sizeMb MB. Some mail servers reject messages over 10 MB." }
    try {
        Send-LrReportMail -Subject $subjectText -BodyHtml $template -Attachments $attachments -Credential $mailCredential
        if ($MailPickupFolder) { Write-Info "Email written to $MailPickupFolder (not sent)" }
        else { Write-Info "Email sent to $($MailTo -join ', ')$(if ($MailCc.Count) { " (cc $($MailCc -join ', '))" }) with $($attachments.Count) attachments ($sizeMb MB)" }
    }
    catch {
        $inner = $_.Exception; while ($inner.InnerException) { $inner = $inner.InnerException }
        throw "The reports were written, but the email could not be sent through ${SmtpServer}:$SmtpPort. $($inner.Message)"
    }
}
