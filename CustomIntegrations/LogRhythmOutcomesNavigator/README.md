# LogRhythm Outcomes Navigator

**See how well your LogRhythm AI Engine rules cover MITRE ATT&CK, down to sub-technique level, and which of those detections have actually fired.**

The tool reads the technique and sub-technique IDs in your AI Engine rule names, such as `Cloud_Atypical travel_T1078.004`. It checks each rule's alarm history and scores every ATT&CK technique on whether it is covered and proven to fire. The results come as:

- **An interactive HTML report:** an ATT&CK matrix in the style of the Exabeam Outcomes Navigator, with tabs for what to work on next, log source health, threat groups, every rule, and changes since the last run
- **A Word briefing** for management, written without needing Office
- **CSV files** and an ATT&CK Navigator layer

> [!NOTE]
> Community tool. **Not an official LogRhythm or Exabeam product**, and not supported by them. LogRhythm, Exabeam and related names are trademarks of their respective owners. MITRE ATT&CK and ATT&CK are trademarks of The MITRE Corporation.

---

## How it works

```
AIERule table ─► Technique IDs in rule names ─► Alarm history per rule ─► Score each technique ─► HTML, Word, CSV
```

1. **Read the AI Engine rules** from `LogRhythmEMDB.dbo.AIERule`, with their status and linked alarm rule.
2. **Find technique and sub-technique IDs** in each rule name. Retired ATT&CK IDs are moved to their replacements, and malformed ones are flagged.
3. **Count each rule's alarms** in `LogRhythm_Alarms.dbo.Alarm`, through the rule's `AlarmRuleID`.
4. **Read log source health** from the Admin API (optional).
5. **Read SOC performance** for the last 7 days: MTTD, MTTR, alarms, cases, logs processed, alarm priority, analyst actions and the slowest responses (optional, see [SOC performance](#soc-performance)).
6. **Score and report** on every ATT&CK technique and sub-technique.

The script only sends SQL `SELECT` statements and API `GET` requests, so it changes nothing in LogRhythm. Alarm queries use `NOLOCK` so they never block alarm processing.

---

## What you need

- **Windows PowerShell 5.1**, which is already on the Platform Manager. Nothing else needs installing, and Office isn't needed.
- **Read access to `LogRhythmEMDB` and `LogRhythm_Alarms`**, plus `LogRhythm_CMDB`, `LogRhythm_LogMart` and `LogRhythm_Events` for the SOC performance figures, through one of these:
  - **A Windows or domain account:** leave out `-SqlUser`. The script signs in as the account running PowerShell, with no password prompt. To use a different domain account, start PowerShell as it with `runas /user:DOMAIN\user powershell`.
  - **A SQL login, such as `sa`:** add `-SqlUser sa`. `-SqlUser` only takes SQL logins, so `DOMAIN\user` doesn't work there.
- **For log source health only:** a LogRhythm API token, created in the Client Console by registering a third-party application. Leave it out with `-NoSurface`.

---

## Quick start

There are two ways to get the script onto the Platform Manager:

- **Copy and paste.** `LogRhythmOutcomesNavigator.ps1` is a single file, about 300 KB of plain text, with everything it needs inside it. Open it, select all, copy, paste into Notepad on the Platform Manager, and save it as `LogRhythmOutcomesNavigator.ps1`. The last line should be `# END OF SCRIPT`. If it isn't, the paste was cut short.
- **Download the repository:**

  ```powershell
  Invoke-WebRequest https://github.com/charliemacas/LogRhythmToolchest/archive/refs/heads/main.zip -OutFile LogRhythmToolchest.zip
  Expand-Archive LogRhythmToolchest.zip C:\Tools
  cd C:\Tools\LogRhythmToolchest-main\CustomIntegrations\LogRhythmOutcomesNavigator
  Get-ChildItem -Recurse | Unblock-File
  ```

Then, in PowerShell in that folder:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# Windows login for SQL, plus log source health (asks for the API token)
.\LogRhythmOutcomesNavigator.ps1 -SkipCertificateCheck -Deployment "Contoso" -Sector "Financial services"

# SQL login, without log source health (no API token needed)
.\LogRhythmOutcomesNavigator.ps1 -SqlUser sa -NoSurface -Deployment "Contoso" -Sector "Financial services"
```

- **`-Deployment`** names the reports and keeps each deployment's runs in their own folder.
- **`-Sector`** ranks threats by the groups that target that sector, in both the HTML report and the Word briefing. Run `-ListSectors` to see the options.
- **`-SqlUser`** asks for the password once per run. To avoid the prompt, set `$env:LR_SQL_PASSWORD` first, or save the login to an encrypted file with `-SaveSqlCredential` (see [Run it as a scheduled task](#run-it-as-a-scheduled-task)). Nothing is written to disk unless you save it that way.

The reports are written to `output\<deployment>\<date and time>\` next to the script. That folder holds just the two files people read: the HTML report and the Word briefing. The HTML file is self-contained, so you can copy it to any computer and open it in a browser. Everything else (CSV files, the ATT&CK Navigator layer, `snapshot.json` for the **Changes** tab, `sql_schema.txt` and any `-SaveRaw` files) goes in a `data` subfolder. Leave `data` in place if you want the next run to show changes.

More ways to run it, including emailing the reports to several people, are in [Examples](#examples).

When you run the script by hand, File Explorer opens at the run folder when it finishes. It doesn't open for scheduled, non-interactive or emailed runs, and `-NoOpen` turns it off.

---

## Examples

Run these in PowerShell in the script's folder, after `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`. A backtick (`` ` ``) at the end of a line carries the command on to the next line, or you can type the whole command on one line.

### Run as yourself

The simplest run. It signs in to SQL as the Windows account you're logged in with, so there's no password prompt. `-NoSurface` skips log source health, so no API token is needed either:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface
```

Your account needs read access to the LogRhythm databases (see [What you need](#what-you-need)). Without `-Deployment`, the reports are named after this computer. To name them after the customer, and rank threats for their sector:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -Sector "Financial services"
```

To include log source health, leave out `-NoSurface`. The script then asks for the API token. `-SkipCertificateCheck` accepts the Platform Manager's self-signed certificate:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -SkipCertificateCheck -Deployment "Contoso" -Sector "Financial services"
```

### Sign in as someone else

```powershell
# A SQL login: you're asked for its password
.\LogRhythmOutcomesNavigator.ps1 -SqlUser sa -NoSurface -Deployment "Contoso"

# A different Windows or domain account: open PowerShell as that account,
# then run the script in the new window without -SqlUser
runas /user:CONTOSO\svc-lrreports powershell
```

### Databases or API on another server

The script looks for SQL Server and the Admin API on the computer it runs on. If they're elsewhere, name the server, and the instance if it has one:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -SqlServer LRSQL01 -NoSurface -Deployment "Contoso"

.\LogRhythmOutcomesNavigator.ps1 -SqlServer "LRSQL01\LOGRHYTHM" -PMHost lrpm01 -SkipCertificateCheck -Deployment "Contoso"
```

### Email the reports

**Preview the email first.** With `-MailPickupFolder`, the email is saved as an `.eml` file instead of being sent, so no SMTP server is needed. Open the file in Outlook to see exactly what the recipients will get:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" `
    -MailFrom siem@contoso.com -MailTo soc@contoso.com -MailPickupFolder C:\Temp\mail
```

**Send it through an internal mail relay** that needs no login. Port 25 is the default:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" `
    -SmtpServer smtp.contoso.com -MailFrom siem@contoso.com -MailTo soc@contoso.com
```

The relay must allow this server to send through it. Ask the mail team to add it, and check whether the relay delivers to outside addresses if any recipients are external.

**Send it through an SMTP server that needs a login.** Save the login once, as the account that will run the script, then use port 587 with `-SmtpUseSsl` (STARTTLS):

```powershell
.\LogRhythmOutcomesNavigator.ps1 -SaveSmtpCredential -SmtpCredentialFile "C:\LogRhythm\Scripts\Outcomes Navigator\smtp.cred"

.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" `
    -SmtpServer smtp.contoso.com -SmtpPort 587 -SmtpUseSsl `
    -SmtpCredentialFile "C:\LogRhythm\Scripts\Outcomes Navigator\smtp.cred" `
    -MailFrom siem@contoso.com -MailTo soc@contoso.com
```

**Send it to several people.** Put the addresses in one pair of quotes, separated by commas or semicolons. `-MailCc` works the same way:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" `
    -SmtpServer smtp.contoso.com -MailFrom siem@contoso.com `
    -MailTo "soc@contoso.com,secops@contoso.com" -MailCc "ciso@contoso.com;it.manager@contoso.com"
```

Use that quoted form in scheduled tasks. When typing by hand you can also give a PowerShell list: `-MailTo "soc@contoso.com", "secops@contoso.com"`.

**The full weekly email**, with the company logo, your own subject line, and no analyst names in the Word briefing because it goes beyond the SOC:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -Sector "Financial services" `
    -SmtpServer smtp.contoso.com -MailFrom siem@contoso.com `
    -MailTo "soc@contoso.com,secops@contoso.com" -MailCc "ciso@contoso.com" `
    -LogoFile "C:\LogRhythm\Scripts\Outcomes Navigator\logo.png" `
    -MailSubject "Contoso SOC Report - %%REPORT_PERIOD%%" -NoAnalystTable
```

The subject can use any of the tokens listed under [Email the reports](#email-the-reports). To run it every week without anyone logged in, see [Run it as a scheduled task](#run-it-as-a-scheduled-task).

### Other useful options

```powershell
# Write the reports to another folder, and don't open File Explorer at the end
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -OutputRoot D:\Reports\OutcomesNavigator -NoOpen

# SOC performance for the last 30 days instead of 7
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -SocDays 30

# MITRE ATT&CK coverage only, with no SOC performance section
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -NoSoc

# List the sectors -Sector accepts
.\LogRhythmOutcomesNavigator.ps1 -ListSectors
```

---

## Naming rules for coverage

A rule counts towards a technique when its name contains the ID:

| In the rule name | What the report does |
|---|---|
| `..._T1078.004` | Counts towards sub-technique T1078.004 and its parent T1078 |
| `..._T1213` | Counts towards technique T1213 |
| `..._T1021.001, T1021.002` | Counts towards both sub-techniques |
| `AIE : T1059.001:PowerShell` | Works with LogRhythm Knowledge Base naming too |
| `..._T1078.00` | Counts as T1078 and flags the tag as incomplete |
| `..._T1562.001` | Retired by MITRE, so it counts under the replacement and flags the rule for renaming |
| `..._T1059.999` | Unknown sub-technique, so it counts as T1059 and flags the tag |
| `..._T1999` or `..._T10001` | Not counted, and flagged |
| `CAT1234` | Ignored, because the T is part of a longer word |

The **Rules** tab lists every flagged rule under **Has issues**.

---

## Sub-techniques

Unlike Exabeam correlation rules, LogRhythm rule names can carry sub-technique IDs, so the report measures coverage below the technique level:

- **Matrix:** techniques with covered sub-techniques open automatically to show them. Use **Expand covered**, **Expand all sub-techniques** or the handle on each tile to change this.
- **Coverage card:** shows how many sub-techniques have a rule, and how many of those have fired.
- **Focus tab, "Deepen" panel:** lists sub-techniques with no rule under techniques that are already covered, ranked by how many threat groups use them. These are the variants of a covered attack that would still go unseen.
- **Word briefing:** has a sub-technique depth section with the same gaps.
- **Matrix CSV:** has a row per sub-technique.

A technique counts as covered when any of its sub-techniques is. The **Count sub-technique coverage** switch turns that roll-up off, so you can see only direct technique tags.

---

## What the statuses mean

A rule is judged by the alarms it raised, because the alarm history is the firing evidence LogRhythm keeps.

| Rule status | Meaning | Technique score |
|---|---|---|
| **Active** | Raised an alarm in the last 60 days | Validated, 75-100 |
| **Gone quiet** | Last alarm 60 to 90 days ago | Quiet, 50-74 |
| **No alarm on record** | Has an alarm rule, but no alarm in the last 90 days | Unvalidated, 20-49 |
| **Alarming off** | Has no linked alarm rule, so firing can't be checked | Unvalidated, 20-49 |
| **Disabled** | Not active in the EMDB, or past its expiration date | Not counted |

### Validated coverage, or all coverage

By default the matrix and the Coverage Score count **validated coverage only**: techniques with a rule that raised an alarm in the last 60 days. Those detections are proven to work. Techniques whose rules have gone quiet or have no alarm on record show as hatched tiles and score 0.

Switch on **Include unvalidated coverage** above the matrix to count every enabled, tagged rule, as the scores in the table above. The cards change to match. The Word briefing gives both scores.

The 90-day limit matches LogRhythm's usual alarm retention: older alarms are deleted, so they can't be checked. The script reads how far back the alarm history really goes. If it's less than 90 days, it uses what exists and says so at the top of the report. Change the windows with `-StaleDays` and `-AlarmDays`.

Each additional rule in the same state adds 5 points within the band. The Coverage Score is the average across all parent techniques, and a parent takes the best score of its own rules and its sub-techniques' rules.

**Limits to keep in mind:**

- `dbo.AIERule` can hold rules that aren't deployed to an AI Engine server, such as unused Knowledge Base rules. Those still count if their names carry a technique ID, so coverage can look higher than it is. The report says so at the top.
- An AI Engine rule can generate events without raising an alarm. If its alarming is off, the report can't tell whether it fires.
- "No alarm on record" only covers the alarm history still in the database.
- The Attack Surface tab shows log source health, but not which rules depend on each log source.

---

## Options

| Option | Default | What it does |
|---|---|---|
| `-SqlServer` | `localhost` | SQL Server holding the LogRhythm databases |
| `-SqlDatabase`, `-SqlAlarmDatabase` | `LogRhythmEMDB`, `LogRhythm_Alarms` | Database names |
| `-SqlUser` | Windows login | SQL login. The password comes from `-SqlCredentialFile`, then `LR_SQL_PASSWORD`, or you're asked for it |
| `-SqlCredentialFile`, `-SaveSqlCredential` | | SQL login and password saved in an encrypted file, for scheduled runs |
| `-ApiTokenFile`, `-SaveApiToken` | | Admin API token saved in an encrypted file, for scheduled runs |
| `-PMHost`, `-Port`, `-BaseUrl` | `localhost`, 8501 | Where the Admin API is, for log sources |
| `-SkipCertificateCheck` | | Accept a self-signed Platform Manager certificate |
| `-StaleDays` | 60 | Days within which an alarm makes a rule active. An older last alarm makes it gone quiet |
| `-AlarmDays` | 90 | How far back to read alarms, usually the alarm retention. Shortened automatically if the history is shorter |
| `-SilentDays` | 7 | Days without a log before a log source counts as stopped |
| `-SocDays` | 7 | Days of SOC performance to report, ending now, each compared with the same number of days before |
| `-NoSoc` | | Leave out SOC performance. The Word briefing and email then cover ATT&CK coverage only |
| `-NoAnalystTable` | | Leave the actions per analyst out of the Word briefing |
| `-NoWord`, `-NoSurface`, `-NoCompare` | | Skip the Word briefing, log sources, or the comparison with the last run |
| `-SaveRaw` | | Also save the collected data in the run's `data` folder |
| `-FromRaw <folder>` | | Rebuild the reports from a run saved with `-SaveRaw` (the run folder or its `data` folder) |
| `-OutputRoot <folder>` | `output` | Where to write the reports |
| `-NoOpen` | | Don't open File Explorer at the end |
| `-SmtpServer`, `-SmtpPort`, `-SmtpUseSsl` | port 25 | Email the reports through this server. See [Email the reports](#email-the-reports) |
| `-MailFrom`, `-MailTo`, `-MailCc` | | Sender and recipients. Separate several recipients with commas |
| `-SmtpCredentialFile`, `-SaveSmtpCredential` | | Login for an SMTP server that needs one |
| `-MailSubject`, `-MailTemplateFile` | built in | Your own subject line or email body |
| `-LogoFile <file>` | | Company logo (PNG or JPG) for the email and the HTML report. It's embedded in the email, so it shows in Outlook straight away |
| `-MailPickupFolder <folder>` | | Write the email to a folder as an `.eml` file instead of sending it |

To skip the API token prompt, for example in a scheduled task, use `-ApiTokenFile` or set `LR_API_TOKEN`. Run the report weekly to get useful results in the **Changes** tab.

---

## Email the reports

The script can email the HTML report and the Word briefing when it finishes, which suits a weekly scheduled task. Everything it needs, including the email template, is inside the script.

```powershell
.\LogRhythmOutcomesNavigator.ps1 -NoSurface -Deployment "Contoso" -Sector "Financial services" `
    -SmtpServer smtp.contoso.com -MailFrom siem@contoso.com -MailTo "soc@contoso.com,ciso@contoso.com"
```

The email shows both Coverage Scores (validated only, and all rules), with the change since the last run. It also gives technique and sub-technique coverage, rule health, and what changed. Together, the two attachments are usually 1 to 3 MB.

**Preview it first.** Add `-MailPickupFolder C:\Temp\mail` to write the email as an `.eml` file instead of sending it, then open that file in Outlook.

**If the SMTP server needs a login**, save the credential once, as the Windows account that will run the job, on the same server:

```powershell
.\LogRhythmOutcomesNavigator.ps1 -SaveSmtpCredential -SmtpCredentialFile C:\LogRhythm\Scripts\smtp.cred
```

Then add `-SmtpCredentialFile C:\LogRhythm\Scripts\smtp.cred -SmtpPort 587 -SmtpUseSsl` to the command. The file is encrypted with Windows DPAPI, so only that account on that computer can read it. `-SmtpUseSsl` uses STARTTLS. Port 465, which uses implicit TLS, isn't supported, so use 587.

**Your own template.** `-MailTemplateFile` takes an HTML file to use as the email body. These tokens are filled in, and you can use them in `-MailSubject` too:

| Token | Value |
|---|---|
| `%%DEPLOYMENT%%`, `%%SECTOR%%`, `%%GENERATED%%`, `%%VERSION%%` | Run details |
| `%%VALIDATED_SCORE%%`, `%%VALIDATED_SCORE_DELTA%%` | Coverage Score counting validated rules only, and the change since the last run |
| `%%COVERAGE_SCORE%%`, `%%COVERAGE_SCORE_DELTA%%` | Coverage Score counting all rules, and the change |
| `%%VALIDATED_TECHNIQUES%%`, `%%VALIDATED_PCT%%` | Techniques with a rule that raised an alarm in the last `%%STALE_DAYS%%` days |
| `%%COVERED_TECHNIQUES%%`, `%%COVERED_PCT%%`, `%%TOTAL_TECHNIQUES%%` | Techniques with any enabled rule, out of the total |
| `%%SUBS_VALIDATED%%`, `%%SUBS_COVERED%%`, `%%SUBS_TOTAL%%` | Sub-technique counts |
| `%%RULES_ENABLED%%`, `%%RULES_ACTIVE%%`, `%%RULES_QUIET%%`, `%%RULES_NO_ALARM%%`, `%%RULES_ALARMING_OFF%%` | Rule health |
| `%%CHANGES%%` | What changed since the last run, as HTML |
| `%%DATA_NOTES%%` | Warnings about the data, as HTML |
| `%%RULES_UNTAGGED%%` | Enabled rules with no technique ID in the name, which don't count towards coverage |
| `%%REPORT_TITLE%%`, `%%SOC_SECTION%%` | Heading for the email (Weekly SOC Report), and the built-in SOC performance block as HTML (empty with `-NoSoc`) |
| `%%REPORT_PERIOD%%` | The period the SOC figures cover, for example `30 Nov to 7 Dec 2026`. The default subject is `Weekly SOC Report - %%REPORT_PERIOD%%` |
| `%%LOGO_ROW%%` | The `-LogoFile` logo as an email table row (empty without a logo). In your own template, use `<img src="cid:companylogo">` |
| `%%SOC_DAYS%%` | Days covered by the SOC figures |
| `%%MTTD%%`, `%%MTTD_DELTA%%`, `%%MTTR%%`, `%%MTTR_DELTA%%` | Mean times as HH:MM:SS, and the change on the previous period |
| `%%ALARMS%%`, `%%ALARMS_DELTA%%`, `%%ALARMS_PER_DAY%%`, `%%ALARMS_OPEN%%`, `%%ALARMS_NOT_OPENED%%`, `%%ALARMS_CLOSED_UNOPENED%%` | Alarm counts |
| `%%CASES%%`, `%%CASES_DELTA%%`, `%%LOGS%%` | Cases created and logs processed |

### Run it as a scheduled task

A scheduled run can't answer a prompt, so it needs to sign in to SQL, and to the API if you want log sources, without one. There are two ways:

- **A Windows account with read access to both databases (simplest).** Run the task as that account and leave out `-SqlUser`. Nothing needs saving.
- **A SQL login, such as a read-only reporting login.** Save it once to an encrypted file, then give the file to the task with `-SqlCredentialFile`. Do the same for the API token with `-SaveApiToken` and `-ApiTokenFile`, or use `-NoSurface` to skip log sources.

Save the files **as the account that will run the task, on the same server.** They're encrypted with Windows DPAPI, so no other account or computer can read them. To save them as a service account, open PowerShell as that account first, for example `runas /user:DOMAIN\svc-account powershell`.

```powershell
.\LogRhythmOutcomesNavigator.ps1 -SaveSqlCredential -SqlCredentialFile "C:\LogRhythm\Scripts\Outcomes Navigator\sql.cred"
.\LogRhythmOutcomesNavigator.ps1 -SaveApiToken -ApiTokenFile "C:\LogRhythm\Scripts\Outcomes Navigator\api.token"
```

Then register the task. This example uses a SQL credential file and an anonymous SMTP relay on port 25:

```powershell
$taskArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\LogRhythm\Scripts\Outcomes Navigator\LogRhythmOutcomesNavigator.ps1" ' +
        '-SqlCredentialFile "C:\LogRhythm\Scripts\Outcomes Navigator\sql.cred" -NoSurface -Deployment "Contoso" -Sector "Financial services" ' +
        '-SmtpServer smtp.contoso.com -MailFrom siem@contoso.com -MailTo "soc@contoso.com"'
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArgs
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 7am
Register-ScheduledTask -TaskName 'LogRhythm Outcomes Navigator' -Action $action -Trigger $trigger -User 'DOMAIN\svc-account' -Password (Read-Host 'Password')
```

If the email can't be sent, the reports are still written, and the script exits with code 1 so the task shows as failed.

---

## SOC performance

The Word briefing opens with SOC performance, and the email shows the headline figures above the coverage scores. The figures use the same definitions as the LogRhythm Grafana alarming dashboard, so they match what the SOC already sees there for the same period. With the default `-SocDays 7`, that's the dashboard set to **Last 7 days**.

| Figure | How it's counted | Source |
|---|---|---|
| MTTD | Average time from an AI Engine alarm being raised to an analyst first opening it | `LogRhythm_Alarms.dbo.AlarmMetrics` |
| MTTR | Average time from an AI Engine alarm being raised to it being closed, leaving out auto-closed alarms | `LogRhythm_Alarms.dbo.AlarmMetrics` |
| Alarms, per day, still open | All alarms raised in the period. Still open means New, Opened, Working or Escalated | `LogRhythm_Alarms.dbo.Alarm` |
| Awaiting first response | AI Engine alarms in the period that are still open and no analyst has opened | `LogRhythm_Alarms.dbo.AlarmMetrics` |
| Closed without being opened | AI Engine alarms closed with no analyst opening them first: auto-closed, or closed straight from the alarm list. They aren't in MTTD | `LogRhythm_Alarms.dbo.AlarmMetrics` |
| Cases | Cases created in the period | `LogRhythm_CMDB.dbo.Case` |
| Logs processed | Logs processed in the period | `LogRhythm_LogMart.dbo.StatsDeploymentCountsHour` |
| Alarms by priority | Priority of the AI Engine event behind each alarm: Critical 90+, Very High 75+, High 65+, Medium 50+, Low | `LogRhythm_Events.dbo.Msg` |
| Analyst actions | Alarm history entries per analyst, sorted by the wording of the comment (closed, escalated, working, open) | `LogRhythm_Alarms.dbo.AlarmHistory` |
| Slowest first responses | The 10 AI Engine alarms that waited longest to be opened | `LogRhythm_Alarms.dbo.AlarmMetrics` |

Each figure is compared with the same number of days before the period. If a database can't be read, only its figures are left out, and a data note says why. The Word briefing lists analysts by name, so add `-NoAnalystTable` if it goes to people outside the SOC.

---

## Keep the output private

The reports list your rule names, log sources and detection gaps. Each SQL run also saves `sql_schema.txt`, which lists table and column names but no rule content. Files saved with `-SaveRaw` include the collected data. Treat them all as confidential.

---

## Troubleshooting

| Message | What to do |
|---|---|
| `Could not connect to SQL Server` | Check the server name, then use a login with read access to both databases: run PowerShell as a Windows account that has it, or use a SQL login such as `-SqlUser sa` |
| `-SqlUser only takes SQL logins` | You gave a domain account. Leave out `-SqlUser` and run PowerShell as that account |
| `Table dbo.AIERule was not found` | Check `-SqlDatabase`, and that the login can read it |
| `Could not tell which dbo.AIERule column holds the rule name` | The message lists the columns. Please open an issue with that list |
| `Alarm history could not be read` | Check `-SqlAlarmDatabase` and the login's access to it |
| `The API refused the token (HTTP 401 or 403)` | Check the token, or use `-NoSurface` |
| `Could not reach ...` | Check the API host and port. If the certificate is self-signed, add `-SkipCertificateCheck` |
| `The reports were written, but the email could not be sent` | Check `-SmtpServer` and `-SmtpPort`, that this server may relay through it, and the login. Try `-MailPickupFolder` to check the email itself |
| `Could not read ... sql.cred` or `api.token` | The file was made by another account or on another computer. Run `-SaveSqlCredential` or `-SaveApiToken` again as the account that runs the job |
| `Could not read ... smtp.cred` | The credential file was made by another account or on another computer. Run `-SaveSmtpCredential` again as the account that runs the job |
| `This script is incomplete`, or a `missing the terminator` error | The paste was cut short. Copy the whole file again |
| `The data embedded in this script is damaged` | The paste changed some of the text. Copy the whole file again |

---

## For contributors

| Path | What it is |
|---|---|
| `LogRhythmOutcomesNavigator.ps1` | The single-file script that users run. It is built, so don't edit it directly |
| `src/` | The sources: the main script, `LrCommon.ps1` (JSON and asset helpers), `LrWordReport.ps1` (the Word briefing) and `assets/` |
| `Tools/Build-SingleFile.ps1` | Rebuilds the single file from `src/`. Run it after any change |
| `Tools/Update-AttackData.ps1` | Refreshes `src/assets/attack_data.json` from the latest MITRE ATT&CK release (needs internet access) |
| `Tests/Test-OutcomesNavigator.ps1` | End-to-end test against a stand-in SQL connection. Needs no SQL Server or LogRhythm |

```powershell
.\Tools\Build-SingleFile.ps1
.\Tests\Test-OutcomesNavigator.ps1
```

The bundled ATT&CK data is MITRE ATT&CK Enterprise v20.0. ATT&CK is subject to the licence at https://attack.mitre.org/resources/terms-of-use/ and the following copyright: © 2023 The MITRE Corporation. This work is reproduced and distributed with the permission of The MITRE Corporation.
