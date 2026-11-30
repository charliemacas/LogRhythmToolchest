# Changelog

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
