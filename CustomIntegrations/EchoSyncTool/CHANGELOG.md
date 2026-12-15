# Changelog

## 1.0.5

### Build-EchoCoverage.ps1 1.0.5 and Lab/New-EchoUseCaseFromLab.ps1
- Logs are added to Echo with no `timestamp`. Echo (confirmed on 2.0.3.26) ignores `customtime` and ticks *Custom Log Message Date* whenever a timestamp is stored, so every replay carried the use case's build time. The first replay looked fine, and later ones landed in the past and didn't show in recent searches. Use cases built with 1.0.4 or earlier have the box ticked on every log: rebuild them (delete them in Echo, then run again) or untick the box per log.

### Tests
- The end-to-end test now fails if any log reaches Echo with a fixed timestamp.

## 1.0.4

### Build-EchoCoverage.ps1 1.0.4
- Alarms are also matched on each AIE rule's Common Event name. When a rule's Common Event isn't synced with the rule name, its alarms are named after the Common Event, so those rules were reported as not having fired. The EMDB query now reads the Common Event name too (read-only; nothing in LogRhythm is changed). A rules CSV can supply it in an optional `CommonEventName` column. `-RuleFilter` also matches Common Event names.

### Tests
- New end-to-end test for an unsynced Common Event name. 14/14 pass on Windows PowerShell 5.1.

## 1.0.3

### Build-EchoCoverage.ps1 1.0.3
- Split runs for an Echo API that only listens on its own server: build with `-StopAfter Llx` on the PM, copy the run folder, then finish with `-Resume` on the Echo server. The second half needs only `-EchoBaseUrl`: no LogRhythm API, SQL or token. The `.llx` files are found in the copied folder.
- `-SqlCredential` given a Windows account (`DOMAIN\user` or `user@domain`) now stops with a message to use `runas` instead of failing with "Login failed".

### Tests
- New end-to-end test for the split run. 13/13 pass on Windows PowerShell 5.1.

## 1.0.2

### Build-EchoCoverage.ps1 1.0.2
- The report notes any log source type that isn't in Echo's list of types (for example a custom type that exists only on the SIEM), since the replay may fail or not parse.
- `-EchoImportMode Unpack`: a log keeps its log source type name from the drilldown when Echo's unpack response has none.
- Drilldown logs with no message text are noted instead of being left out silently.

### Tests
- New end-to-end test: 16 awkward log shapes (multi-line, XML, JSON, CEF, Unicode and emoji, control characters, a 60,000-character log, and more) must reach Echo byte for byte with their own log source type, in both import modes. Plus a 400-log, 4 MB drilldown. 12/12 pass on Windows PowerShell 5.1.

## 1.0.1

### Build-EchoCoverage.ps1 1.0.1
- Windows PowerShell 5.1: string request bodies are now sent as UTF-8 bytes with `charset=utf-8`. Before, 5.1 encoded them as ISO-8859-1, so `addLogs` failed for logs containing characters such as a BOM (seen in McAfee ePO logs). The empty use case was rolled back and the rule reported as Failed.
- Windows PowerShell 5.1: a rule whose drilldown returned exactly one log no longer fails at the LLX stage with "The property 'Count' cannot be found".

### Tests
- `Test-LLXTool.ps1` and `Test-EchoCoverage.ps1` now run on Windows PowerShell 5.1 as well as PowerShell 7.

### Repository
- Moved into `CustomIntegrations/EchoSyncTool` of LogRhythmToolchest. Setup instructions updated for the new location.

## 1.0.0

### Build-EchoCoverage.ps1 1.0.0
- Pipeline: enabled AIE rules → which fired in the lookback period (default 90 days) → one Echo use case per rule, built from its drilldown logs and **titled with the alarm name**.
- Read-only first pass with `-StopAfter Alarms`; `-DryRun`; `-Resume`; `-RuleFilter`; `-RenameMapCsv` for renamed rules; optional `-Anonymise`.
- Customer-friendly HTML report: headline numbers, one card per use case with sample logs, the reason each remaining rule has no use case, and the rules that didn't fire. Plus a CSV.
- Formats confirmed against a live system:
  - The drilldown API needs `Content-Type: application/json`, even on GET (it returns HTTP 400 without it).
  - Drilldown log fields: `logMessage`, `logSourceType`, `logSourceTypeName`, `ruleBlockNumber`, `sequenceNumber`, …
  - Echo `POST /api/usecase` takes plain JSON (JSON:API → 415).
  - Echo `POST /api/addLogs`.
- Log source type IDs are looked up from the type name when missing (Echo's list, then the EMDB).
- Alarms flagged `alarmDataCached = Y` are tried first.
- Responses are decoded as UTF-8 (Windows PowerShell 5.1 otherwise mangles non-ASCII, e.g. `Â`).

### LLX-Tool.ps1 1.1.1
- 1.1.1: *Auto* split mode only treats a file as Windows event XML when a line **starts** with `<Event`. Logs that embed `<Event>` elements (e.g. McAfee ePO) are no longer cut down.
- 1.1.0: JSON record input with per-message log source type, log source and MPE rule IDs.
- 1.0.0: View / Export / Compile / BulkCompile; own NRBF reader/writer (no BinaryFormatter); hardened against hostile files.

### Lab scripts
- `Lab/Invoke-LlxLabPoc.ps1`: a single alarm, stage by stage. Drilldown → LLX (content verified against the source) → Echo decodes the LLX.
- `Lab/New-EchoUseCaseFromLab.ps1`: creates the Echo use case from a lab run via the API, titled with the alarm name.
