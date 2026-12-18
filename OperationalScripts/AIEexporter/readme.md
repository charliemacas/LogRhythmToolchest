# Export-LRAIERules

Export every LogRhythm AI Engine (AIE) rule to a readable report, with the rule logic decoded and laid out the way the Client Console's **Rule Block Summary** panel shows it.

It's pure PowerShell: no SqlServer module, no LogRhythm API, no third-party tools. It only runs `SELECT` queries against the EMDB.

<img width="1770" height="1350" alt="image" src="https://github.com/user-attachments/assets/8d645578-ec74-4625-a903-5cd4a878bb99" />

*Example report built from made-up rules. Open [`docs/sample-output.html`](docs/sample-output.html) for the interactive version.*

---

## Why

The Client Console shows one rule at a time, and its CSV export leaves out the rule logic. The logic lives in `LogRhythmEMDB.dbo.AIERule.RuleBlocks` as a binary .NET object. This script decodes that column for every rule in one pass, then writes a report you can search, filter, print or hand to a customer or auditor.

## What you get

A normal run writes these files to a new `AIERuleExport_<timestamp>` folder:

| File | Contents |
|---|---|
| `AIERules_Summary.html` | Searchable report: one card per rule with status, group, description and each rule block (Primary Criteria, Include/Exclude Filters, Day and Time Criteria, Log Sources, Group By, Threshold, Unique Values, Relationship). Shows enabled rules by default, with a toggle for disabled and retired ones. Prints cleanly. |
| `AIERules_Summary_Enabled.csv` | Enabled rules: Rule ID, Rule Name, Status, Rule Group, Description, Rule Logic (readable, multi-line). |
| `AIERules_Summary_All.csv` | The same columns for every rule, including disabled and retired. |

With `-Detailed`, it also writes:

| File | Contents |
|---|---|
| `AIERules_Detailed_All.csv` / `_Enabled.csv` | Every `AIERule` column, engine assignment, Common Event / Alarm Rule names, a one-line logic summary and the full decoded JSON. |
| `RuleLogic\<ID>_<Name>.json` | The complete decoded rule object for each rule. |
| `AIERule_Schema.csv` | The `AIERule` columns found on this EMDB version. |
| `FieldEnum_Usage.csv` | Every field number used in Group By, Threshold, Unique Values and joins, with its name. You can reuse it as a `-FieldMapFile`. |

## Requirements

- Run it on the **Platform Manager**, or anywhere that can reach the EMDB SQL instance.
- **Windows PowerShell 5.1** is recommended. PowerShell 7 works too, but 5.1 can read the field names from more LogRhythm builds (see below).
- Read access to `LogRhythmEMDB`. Windows integrated auth is used by default; `-Credential` switches to SQL auth.
- Tested on LogRhythm 7.15. Other 7.x versions should work, because the script finds the columns it needs at run time.

## Quick start

```powershell
# Optional: shows the schema and the decoded view of a few rules, writes nothing
.\Export-LRAIERules.ps1 -Probe

# Full export (customer-facing report + CSVs)
.\Export-LRAIERules.ps1
```

Example console output:

```
Connecting to localhost / LogRhythmEMDB ...
Enabled state: read per engine from AIERuleToEngine.Enabled
Rules read: 1559
Field names: 189 loaded

Decode results by column / format:
  RuleBlocks : LRRule(blocks=1)>NRBF>Json                                 1340
  RuleBlocks : LRRule(blocks=2)>NRBF>Json                                  201
  RuleBlocks : LRRule(blocks=3)>NRBF>Json                                   18

Rule summary report:     1559  -> ...\AIERules_Summary.html
Enabled rules (CSV):      494  -> ...\AIERules_Summary_Enabled.csv
All rules (CSV):         1559  -> ...\AIERules_Summary_All.csv
```

## Parameters

| Parameter | Default | Description |
|---|---|---|
| `-SqlServer` | `localhost` | EMDB SQL instance. |
| `-Database` | `LogRhythmEMDB` | EMDB database name. |
| `-Credential` | *(Windows auth)* | SQL login, e.g. `(Get-Credential LogRhythmAdmin)`. |
| `-OutputFolder` | `.\AIERuleExport_<timestamp>` | Where the files are written. |
| `-Detailed` | off | Also write the technical CSVs, per-rule JSON, schema and field list. |
| `-MaxValues` | `10` | Values listed per filter before `... (+N more)`. `0` lists them all. |
| `-LogRhythmPath` | `C:\Program Files\LogRhythm`, `C:\Program Files (x86)\LogRhythm` | Folders searched for the DLL that holds the field names. |
| `-FieldMapFile` | | CSV (`Id,Name`) of field names, used when the DLL isn't available. |
| `-IgnoreEngineAssignment` | off | Treat every non-retired rule as enabled, whatever its AI Engine state. |
| `-Probe` | off | Show the schema, detected encoding and the readable view of a few rules, then stop. |
| `-ProbeCount` | `3` | Number of rules shown by `-Probe`. |

## How it works

### Enabled, disabled, retired

| Status | Meaning |
|---|---|
| **Enabled** | `AIERule.RecordStatus = 1` and `AIERuleToEngine.Enabled = 1` on at least one AI Engine. |
| **Disabled** | Not retired, but not enabled on any engine (or not assigned to one). |
| **Retired** | `RecordStatus` is not 1. |

### Decoding the rule logic

`RuleBlocks` is a small LogRhythm container around one .NET BinaryFormatter stream per rule block:

```
int32 blockCount
repeat blockCount:
    int32 blockType | byte flag | int32 length | BinaryFormatter stream
```

The script includes a **record-level parser for the BinaryFormatter format** ([MS-NRBF]) written in PowerShell. It rebuilds the object graph (blocks, filters, group-by, thresholds, relationships) **without deserialising**. No LogRhythm assemblies are loaded for this, and nothing in the data is executed.

Inside each block:

- **Filters** (`hshFilter_MsgFilters`, `...In`, `...Out`) are nested containers (`int32 count`, then `int32 length` + BinaryFormatter stream for each) and are unpacked inline.
- **Day and Time Criteria** use LogRhythm's own binary layout: one entry per time window, each holding a start and end in .NET ticks counted from 01/01/0001 (a Monday) in UTC, plus the rule's time zone. The script shifts them into the rule's time zone so they match what the console shows (e.g. `Friday 20:00 To Saturday 23:59`).
- **Group By, Threshold, Unique Values and joins** store field numbers from LogRhythm's `FieldEnum`.

### Field names

The `FieldEnum` names aren't documented. The serialised data names the assembly that defines the enum (`scvbcomn.dll` on 7.15), so the script:

1. searches `-LogRhythmPath` for that DLL (there are usually several copies)
2. reads the enum's names from its **metadata only**, in a separate PowerShell process so the DLL isn't locked
3. converts them to Client Console labels, e.g. `Login` → `User (Origin)`, `KnownHostImpacted` → `Known Host (Impacted)`

If no copy can be read, fields show as `Field N` and the script writes `FieldEnum_Usage.csv`. Fill in its `Name` column once and pass it with `-FieldMapFile` on that server and on any other.

[MS-NRBF]: https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-nrbf/

## Notes and limitations

- **Read-only.** The script only runs `SELECT` statements and never writes to the EMDB.
- **Undocumented formats.** The storage layout was worked out from real deployments. Anything the script can't decode is listed in `Undecoded.csv` with the first 64 bytes, and the rest of the export carries on.
- **"Is Not"** is shown for field filters with `FilterMode = 2`. This matched rule descriptions in testing, but check against the console if something looks wrong.
- **Statistical rule criteria** show the compared fields and a raw operator code (e.g. `[compare op 2]`), because the operator codes aren't documented.
- **Excel cell limit.** The detailed CSVs cut the JSON column at 32,000 characters. The full logic is always in `RuleLogic\`. The summary CSVs aren't affected.
- **Speed.** Expect about 0.1 to 0.3 seconds per rule, so a few minutes for 1,500 rules.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Field names: ... not found` | Point `-LogRhythmPath` at a folder holding the named DLL (AI Engine, ARM or Console install folder), or use `-FieldMapFile`. |
| `Field names: could not read ...` | Run from **Windows PowerShell 5.1** (`powershell.exe`), not `pwsh`. The warning lists each load attempt and why it failed. |
| Login failed / cannot open database | Run as an account with EMDB read access, or use `-Credential`. |
| `Unknown(...)` in the decode summary | Send the matching rows of `Undecoded.csv`, which include the first 64 bytes of each value. |
| Day/time windows an hour out | Compare one rule with the console. Times are shifted by the rule's standard (non-summer-time) UTC offset, which matched the console in winter testing; summer-time behaviour hasn't been confirmed. |
