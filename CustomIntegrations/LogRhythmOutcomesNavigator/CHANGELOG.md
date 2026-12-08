# Changelog

## 1.1.0 - 2026-12-08

- **SOC performance:** the Word briefing now opens with SOC performance for the last 7 days (`-SocDays`): MTTD, MTTR, alarms per day, cases and logs processed, each compared with the 7 days before. It also has daily activity, alarms by priority, actions per analyst and the slowest first responses. The figures use the definitions of the LogRhythm Grafana alarming dashboard. `-NoSoc` leaves the section out, and `-NoAnalystTable` leaves out the analyst names.
- **Word briefing order:** SOC performance comes first, then MITRE ATT&CK coverage. Detection health and log sources move down, after the validation plan.
- **Untagged rules:** the Word briefing lists the enabled rules with no technique ID in the name (up to 15, rules that raise alarms first), so the briefing doubles as a tagging work list. The email gives their count, also available as the `%%RULES_UNTAGGED%%` token.
- **Subject and logo:** the default subject is now `Weekly SOC Report - <period>`, for example `Weekly SOC Report - 30 Nov to 7 Dec 2026`, and the email heading matches. `-LogoFile` adds a company logo to the email (embedded, so Outlook shows it) and to the HTML report.
- **Tidier email and files:** the email heading and logo are centred with a larger title, the report files are named after the deployment and date (for example `Contoso_SOC_Briefing_2026-12-07.docx`), and the note that rules come from `dbo.AIERule` now appears in the console only.
- **Alarms not opened:** alarms closed without being opened (auto-closed, or closed from the alarm list) are now counted separately, instead of as waiting for a response.
- **Email:** SOC performance tiles (MTTD, MTTR, alarms, cases, with the change on the previous period) at the top of the built-in template, and new tokens for your own templates. The default subject now gives MTTD and MTTR.

- **Scheduled runs with a SQL login:** `-SaveSqlCredential` saves a SQL login and password to an encrypted file, and `-SqlCredentialFile` reads it, so a scheduled task can use a SQL login without a prompt or a password in an environment variable. `-SaveApiToken` and `-ApiTokenFile` do the same for the Admin API token. Both files use Windows DPAPI, like `-SmtpCredentialFile`, so only the account that saved them, on the same computer, can read them.
- **One SQL password prompt:** with `-SqlUser` and no saved password, the password is now asked for once per run instead of once for rules and again for alarms.

## 1.0.5 - 2026-11-30

- **Alarm retention:** the default windows now fit LogRhythm's usual 90-day alarm retention. A rule is active (validated) with an alarm in the last 60 days, gone quiet if its last alarm was 60 to 90 days ago, and has no alarm on record with none in 90 days. Before, the 90-day active window filled the whole retention, so no rule could ever show as gone quiet. The script also reads how far back the alarm history really goes. If it's shorter, it uses that and says so at the top of the report.

## 1.0.4 - 2026-11-30

- **Email:** `-SmtpServer`, `-MailFrom` and `-MailTo` email the HTML report and Word briefing when the run finishes, with a built-in template showing both Coverage Scores, rule health and changes. Also adds `-MailTemplateFile` for your own body, `-SmtpCredentialFile` and `-SaveSmtpCredential` for servers that need a login, and `-MailPickupFolder` to preview the email as an `.eml` file. The README shows how to set this up as a scheduled task.
- **File Explorer:** opens at the run folder when the script is run by hand. `-NoOpen` turns this off.

## 1.0.3 - 2026-11-30

- **Validated or all coverage:** the matrix and the Coverage Score now count validated coverage only by default. Covered techniques without a recent alarm show as hatched tiles. The new **Include unvalidated coverage** switch counts every enabled, tagged rule, and the cards change to match. The Word briefing gives the validated-only score under the headline score, and `snapshot.json` records it as `validatedScore` for the Changes tab.

## 1.0.2 - 2026-11-30

- **Tidier output:** each run folder now holds only the HTML report and the Word briefing. CSV files, the ATT&CK Navigator layer, `snapshot.json`, `sql_schema.txt` and `-SaveRaw` files go in a `data` subfolder. The **Changes** tab still finds runs made by earlier versions.

## 1.0.1 - 2026-11-30

- **Domain accounts:** giving a domain account to `-SqlUser` now stops with a clear message: leave out `-SqlUser` and run PowerShell as that account. The README explains both ways to sign in to SQL.

## 1.0.0 - 2026-11-30

First release in LogRhythmToolchest.

- **Sources:** AI Engine rules and alarm history are read from SQL (`LogRhythmEMDB.dbo.AIERule` and `LogRhythm_Alarms.dbo.Alarm`). Log source health is read from the Admin API, and is optional with `-NoSurface`.
- **Sub-techniques:**
  - Sub-technique IDs in rule names count towards the sub-technique and its parent.
  - The matrix opens covered sub-techniques automatically.
  - The Focus tab ranks sub-technique gaps under covered techniques.
  - The Word briefing has a sub-technique depth section.
- **Rule names:** retired ATT&CK IDs count under their replacement, and incomplete, unknown and unreadable IDs are flagged.
- **Packaging:** ships as a single paste-ready script, built from `src/` by `Tools/Build-SingleFile.ps1`, with an end-to-end test that needs no SQL Server.
