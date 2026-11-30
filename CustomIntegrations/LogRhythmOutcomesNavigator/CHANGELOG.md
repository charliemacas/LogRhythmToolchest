# Changelog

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
