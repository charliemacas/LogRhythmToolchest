# LR-Echo-Coverage

**Turn the alarms your LogRhythm SIEM actually raised into replayable LogRhythm Echo use cases.**

You have a set of enabled AIE rules. This toolkit finds which of them fired in the last 90 days. For each one, it takes the real logs that triggered the alarm and creates an Echo use case named after that alarm. Then it gives you a report of exactly what was built. You can run it across everything that fired, for chosen rules, or for one specific alarm: see [Choose what to run](#choose-what-to-run).

> [!NOTE]
> Community tool. **Not an official LogRhythm or Exabeam product**, and not supported by them. LogRhythm, Echo and related names are trademarks of their respective owners. Parts of the Echo API it uses are undocumented, so try it in a lab first.

![Example coverage report (synthetic data)](docs/images/report-example.png)

---

## How it works

```
Enabled AIE rules ─► Which fired? ─► Drilldown logs ─► .llx per rule ─► Echo use case ─► HTML report
```

1. **List the enabled AIE rules** from the EMDB (or a CSV).
2. **Find which fired** in the lookback period, using the LogRhythm Alarm API. Alarms are matched to rules by the rule name, or by the rule's Common Event name when the two aren't synced.
3. **Fetch the triggering logs** for the newest alarm of each rule, using the AIE Drilldown API.
4. **Package them as a `.llx`** (LogRhythm log export), keeping every log exactly as received.
5. **Create the Echo use case** through Echo's API, titled with the alarm name, with each log under its own log source type.
6. **Report** on every enabled rule: created, already in Echo, fired but no drilldown data, or didn't fire.

Nothing is changed in LogRhythm. Echo is the only place anything is created.

---

## Quick start

Requires Windows PowerShell 5.1 or PowerShell 7+. Nothing else to install.

The tool lives in `CustomIntegrations/EchoSyncTool` of the [LogRhythmToolchest](../../README.md) repository. Download it and open PowerShell in that folder:

```powershell
Invoke-WebRequest https://github.com/charliemacas/LogRhythmToolchest/archive/refs/heads/main.zip -OutFile LogRhythmToolchest.zip
Expand-Archive LogRhythmToolchest.zip C:\Tools
cd C:\Tools\LogRhythmToolchest-main\CustomIntegrations\EchoSyncTool
```

Then, once per PowerShell window:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force   # this window only; the scripts aren't signed
Get-ChildItem -Recurse | Unblock-File
$env:LR_API_TOKEN = Read-Host 'LogRhythm API token'

# Connection settings used by every command below. Change the hosts to match yours.
$c = @{ SqlServer = 'localhost'; LrApiBaseUrl = 'https://localhost:8501'
        EchoBaseUrl = 'https://localhost:33333'; SkipCertificateCheck = $true }

# Only if needed (remove the # to use):
# $c.SqlCredential  = Get-Credential    # SQL needs a SQL login rather than your Windows account
# $c.EchoCredential = Get-Credential    # Echo's API needs a login (HTTP 401/403 without one)
```

`SkipCertificateCheck` accepts the self-signed certificates LogRhythm and Echo normally use. Each run writes to a new `EchoCoverage_<date>_<time>\` folder. Open `coverage-report.html` in it.

---

## Choose what to run

| I want to… | Use | Changes Echo? |
|---|---|---|
| [A. Build use cases for **everything** that fired recently](#a-everything-that-fired-in-the-last-90-days) | `Build-EchoCoverage.ps1` | Yes |
| [B. Build use cases for **one rule** or a few rules](#b-one-rule-or-a-few-rules) | `Build-EchoCoverage.ps1 -RuleFilter` | Yes |
| [C. Build a use case from **one specific alarm**](#c-one-specific-alarm) | `Lab\` scripts with `-AlarmId` | Yes |
| [D. Only **see which rules fired**, with no Echo involved](#d-see-which-rules-fired-read-only) | `-StopAfter Alarms` | No |
| [E. **Preview** everything first, or produce `.llx` files to import by hand](#e-preview-nothing-created-in-echo) | `-DryRun` | No |
| [F. Make use cases that are **safe to share or demo**](#f-anonymised-use-cases) | `-Anonymise` | Yes |
| [G. **Top up** Echo later, or **continue** an interrupted run](#g-top-up-or-continue) | Run again, or `-Resume` | Yes |
| [H. Echo is **on another server and only reachable locally**](#h-echo-only-reachable-on-its-own-server) | Run on the Echo server, or split the run | Yes |

On a new system, do **D**, then **E** on a couple of rules, before **A**.

### A. Everything that fired in the last 90 days

The main use. For every enabled AIE rule that raised an alarm in the window, the tool takes the **newest alarm with drilldown logs** and creates one Echo use case from it, titled with the alarm name. Rules that already have a use case with that title in Echo are skipped.

```powershell
.\Build-EchoCoverage.ps1 @c                      # default window: 90 days
.\Build-EchoCoverage.ps1 @c -LookbackDays 30     # or any other window
```

A window longer than LogRhythm keeps alarms for finds nothing extra.

### B. One rule or a few rules

`-RuleFilter` takes AIE rule names or IDs, with wildcards. It works exactly like A, limited to the rules you name: the newest alarm with drilldown logs is used (up to 5 recent alarms are tried; change this with `-MaxAlarmsPerRule`).

```powershell
.\Build-EchoCoverage.ps1 @c -RuleFilter 'AIE: Brute Force Login'      # one rule, by name
.\Build-EchoCoverage.ps1 @c -RuleFilter '1000000123'                   # one rule, by AIE rule ID
.\Build-EchoCoverage.ps1 @c -RuleFilter '*Brute*', '*Malware*'         # several, by wildcard
```

### C. One specific alarm

When you want a particular alarm rather than the newest one for its rule, use the two Lab scripts with the alarm ID from the LogRhythm alarm list. They run one stage at a time and pause so you can check each step.

```powershell
cd .\Lab
.\Invoke-LlxLabPoc.ps1 -LrApiBaseUrl https://localhost:8501 -AlarmId 123456 -LicenseID 1 `
    -EchoBaseUrl https://localhost:33333 -SkipCertificateCheck      # drilldown -> .llx -> Echo decodes it
.\New-EchoUseCaseFromLab.ps1 -SkipCertificateCheck                  # creates the use case, titled with the alarm name
```

Limitation: the Lab scripts put **one log source type** in the use case. If the alarm's logs span several types, they keep the most common one (or the one you pass with `-MsgSourceTypeID`) and tell you. Options A and B have no such limit.

### D. See which rules fired (read-only)

Lists the enabled AIE rules and checks which fired, without fetching logs or contacting Echo. The report shows fired or didn't fire for every rule.

```powershell
.\Build-EchoCoverage.ps1 @c -StopAfter Alarms
```

### E. Preview: nothing created in Echo

Does everything except create use cases (it only reads Echo's type list and existing titles): fetches the logs, and writes one `.llx` per rule to `llx\` and the exact Echo payloads to `echo\`. You can import the `.llx` files into Echo by hand if you prefer.

```powershell
.\Build-EchoCoverage.ps1 @c -DryRun
.\Build-EchoCoverage.ps1 @c -DryRun -RuleFilter '*Brute*'      # combine with any filter
```

### F. Anonymised use cases

Before the `.llx` is written, consistently replaces IP addresses, e-mail addresses, Windows user, host and domain fields, plus any hosts or terms you list. Useful for a demo Echo or for sharing with another team. The run folder's `anonymisation-map.csv` reverses it, so keep that private.

```powershell
.\Build-EchoCoverage.ps1 @c -Anonymise -AnonymiseDomain 'corp.example' -AnonymiseTermsFile .\Examples\anonymise-terms-example.txt
```

### G. Top up or continue

- **Top up:** run A again later. Use cases that already exist (same title) are skipped, so only newly fired rules are added. Add `-ExistingUseCase Duplicate` to create them again anyway.
- **Continue:** if a run was interrupted (for example Echo went down), finish it without redoing completed work:

```powershell
.\Build-EchoCoverage.ps1 @c -RunFolder .\EchoCoverage_20261201_090000 -Resume
```

### H. Echo only reachable on its own server

Echo's API is often bound to `localhost` on purpose. Then it can't be reached from the Platform Manager, even though a browser on the Echo server opens it. To confirm, run this from the PM:

```powershell
Test-NetConnection <echo-server> -Port 33333      # False = not reachable from here
```

There are two ways round it. First check which one you can use, **from the Echo server**:

```powershell
Test-NetConnection <PM> -Port 8501                # LogRhythm API gateway
Test-NetConnection <SQL server> -Port 1433        # EMDB (usually the PM)
```

#### H1. Both True: run everything on the Echo server

1. Copy the `EchoSyncTool` folder to the Echo server, e.g. `C:\temp\EchoSyncTool`.
2. On the Echo server, open Windows PowerShell in that folder and set up, with `$c` pointing at the PM and at the local Echo:

   ```powershell
   cd C:\temp\EchoSyncTool
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
   Get-ChildItem -Recurse | Unblock-File
   $env:LR_API_TOKEN = Read-Host 'LogRhythm API token'
   $c = @{ SqlServer = '<PM or SQL server>'; LrApiBaseUrl = 'https://<PM>:8501'
           EchoBaseUrl = 'https://127.0.0.1:33333'; SkipCertificateCheck = $true }
   $c.SqlCredential = Get-Credential               # if SQL needs a SQL login
   ```

3. Then run the scenarios as normal. A first time through looks like this:

   ```powershell
   .\Build-EchoCoverage.ps1 @c -StopAfter Alarms                # D: which rules fired
   .\Build-EchoCoverage.ps1 @c -RuleFilter '<RuleID>' -DryRun   # E: one rule, nothing created
   .\Build-EchoCoverage.ps1 @c -RuleFilter '<RuleID>'           # B: create it, then check it in Echo
   .\Build-EchoCoverage.ps1 @c                                  # A: everything that fired
   ```

   To list the rules that fired after the first command, so you can pick one:

   ```powershell
   $f = Get-ChildItem -Directory EchoCoverage_* | Sort-Object Name | Select-Object -Last 1
   (Get-Content "$f\state.json" -Raw | ConvertFrom-Json).Rules | Where-Object AlarmCount |
       Sort-Object AlarmCount -Descending | Select-Object RuleID, Name, AlarmCount
   ```

#### H2. The Echo server can't reach the PM: split the run

Fetch on the PM, then finish on the Echo server. Nothing crosses between the servers except a folder you copy. This needs version 1.0.3 or later on the Echo server.

1. On the **PM**, as normal: fetch the logs and build the `.llx` files, then stop.

   ```powershell
   .\Build-EchoCoverage.ps1 @c -RuleFilter '<RuleID>' -StopAfter Llx     # or without -RuleFilter for everything
   ```

   The summary should say **prepared**, not *no drilldown data*.

2. Copy to the **Echo server**, keeping the folder names. These are the minimum; copying both folders whole also works:

   ```
   EchoSyncTool\Build-EchoCoverage.ps1
   EchoSyncTool\LLX-Tool.ps1
   EchoSyncTool\EchoCoverage_<date>_<time>\state.json
   EchoSyncTool\EchoCoverage_<date>_<time>\drilldown\*.logs.json
   EchoSyncTool\EchoCoverage_<date>_<time>\llx\*.llx
   ```

3. On the **Echo server**, create the use cases. No LogRhythm API, SQL or token is needed for this half:

   ```powershell
   cd C:\temp\EchoSyncTool
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
   Get-ChildItem -Recurse | Unblock-File
   $run = 'C:\temp\EchoSyncTool\EchoCoverage_<date>_<time>'
   .\Build-EchoCoverage.ps1 -RunFolder $run -Resume -EchoBaseUrl https://127.0.0.1:33333 -SkipCertificateCheck -DryRun   # check first
   .\Build-EchoCoverage.ps1 -RunFolder $run -Resume -EchoBaseUrl https://127.0.0.1:33333 -SkipCertificateCheck
   ```

   Add `-EchoCredential (Get-Credential)` if Echo needs a login. The report in `$run` is updated with the result.

The run folders hold the customer's real logs, so delete them from both servers when you're done.

### Other situations

| Situation | Option |
|---|---|
| SQL needs a **SQL login** (not your Windows account) | Add `-SqlCredential (Get-Credential)` and enter the SQL login |
| SQL needs a **different Windows/domain account** | Start PowerShell as that account, then run as normal (no `-SqlCredential`): `runas /user:DOMAIN\user powershell.exe` |
| No EMDB access | Remove `SqlServer` from `$c` and add `-RulesCsv rules.csv` with `AIERuleID,Name` columns, plus an optional `CommonEventName` column ([example](Examples/rules-example.csv)) |
| Rules renamed since they fired | `-RenameMapCsv` with `OldName,NewName` columns ([example](Examples/rename-map-example.csv)) |
| Tell generated use cases apart in Echo | `-TitlePrefix 'Coverage: '` |
| Rebuild only the report from an earlier run | `-Mode Report -RunFolder <folder>` |

### Troubleshooting

| What you see | Likely cause | What to do |
|---|---|---|
| `...cannot be loaded. The file ... is not digitally signed` | Execution policy | `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force`, in the same window |
| Fewer rules "fired" than you expect | Alarms are matched by name. A rule's alarms may be named after its **Common Event** (when that isn't synced with the rule name), or after an **old rule name** | Common Event names are matched automatically from 1.0.4: the log says *"N rule(s) have a Common Event name that differs…"*. For renamed rules, use `-RenameMapCsv`. To compare names yourself, see `alarms.json` in the run folder |
| A rule you can see firing shows *didn't fire* | It may log **AIE events without raising alarms** (visible in searches, not in the Alarms list). The tool works only from alarms | Check the Alarms list. Turn on the rule's alarm and Auto Drilldown if you want it covered |
| *Fired, but no drilldown data* | Auto Drilldown is off for that rule, or the drilldown cache has expired | Turn on Auto Drilldown; new alarms will have logs |
| *Couldn't find how AIE rules link to Common Events in this EMDB* | Unrecognised EMDB layout | Matching falls back to rule names. The message lists the columns; report them so the query can be adjusted |
| Echo calls fail with HTTP 0, *Unable to connect* | Wrong Echo address, or Echo bound to `localhost` on another server | `Test-NetConnection <echo-host> -Port 33333`; see [H](#h-echo-only-reachable-on-its-own-server) |
| Echo HTTP 401 / 403 | Echo's API needs a login | `$c.EchoCredential = Get-Credential` |
| *-SqlCredential takes a SQL login, not a Windows account* | A domain account was given | Start PowerShell as that account (`runas`) and leave `-SqlCredential` out |
| Browser shows *Your connection isn't private* for Echo | Echo's self-signed certificate | Normal. The script accepts it with `SkipCertificateCheck` |

Full instructions, every option and troubleshooting: **[docs/Build-EchoCoverage.md](docs/Build-EchoCoverage.md)**

---

## What you need

| | |
|---|---|
| **LogRhythm API token** | Issued by a Global Administrator from a third-party application in the Client Console |
| **Network access** | From wherever you run it: the LogRhythm API gateway (usually port `8501`), SQL (`1433`) and Echo (default port `33333`). If Echo only listens on its own server, run it there or split the run ([H](#h-echo-only-reachable-on-its-own-server)). |
| **EMDB read access** | To list the enabled AIE rules, or supply them as a CSV |
| **Auto Drilldown** | Enabled on the AIE rules you want covered. Only those alarms keep their triggering logs. |

---

## What's in this folder

| Path | What it is |
|---|---|
| [`Build-EchoCoverage.ps1`](Build-EchoCoverage.ps1) | The pipeline described above. Supports resume, dry run, rule filters, renamed rules and an optional anonymiser. |
| [`LLX-Tool.ps1`](LLX-Tool.ps1) | Standalone `.llx` reader/writer: view, export to text, compile from text or JSON, bulk convert. Safe on untrusted files. [Guide](docs/LLX-Tool.md) |
| [`Lab/`](Lab) | Two small scripts that prove the whole chain on a single alarm, one stage at a time. [Guide](docs/Build-EchoCoverage.md#quick-start-one-alarm-by-hand-lab-scripts) |
| [`docs/`](docs) | User guides, LLX file-format internals, API capture checklist |
| [`Examples/`](Examples) | Synthetic sample logs and example CSVs |
| [`Tests/`](Tests) | Self-tests, and simulated LogRhythm/Echo servers for contributors |
| [`HANDOVER.md`](HANDOVER.md) | Technical design, confirmed API formats and troubleshooting, for engineers and AI assistants |

### Working with `.llx` files on their own

```powershell
.\LLX-Tool.ps1 View    .\export.llx -ExpandEventXml        # see what's inside
.\LLX-Tool.ps1 Export  .\export.llx                        # -> export.txt
.\LLX-Tool.ps1 Compile .\logs.txt -TemplateLlx .\export.llx
.\LLX-Tool.ps1 BulkCompile .\folder-of-txt -OutputPath .\llx
```

---

## Status

- **Proven on a live LogRhythm 7.x + Echo system, one alarm end to end:** drilldown → `.llx` → Echo use case created through the API → replayed → the logs landed and parsed exactly like the originals.
- **The `.llx` files** are byte-identical to a genuine LogRhythm export.
- **The multi-rule pipeline** is covered by automated tests against simulated servers that reproduce the real API formats. For the first run on a new system, start with the read-only and dry-run steps above.

A replayed use case doesn't always re-trigger its alarm. For example, rules scoped to a specific log source won't match Echo's simulated sources. [Here's why](docs/Build-EchoCoverage.md#why-a-use-case-might-not-re-trigger-its-alarm).

---

## Contributing and data handling

Real SIEM logs contain usernames, hostnames and IP addresses, so:

- **Never commit run output.** That means the `EchoCoverage_*` and `LabPoc_*` folders, real `.llx` files, and `anonymisation-map.csv`. The included `.gitignore` excludes them.
- **Never paste real logs into issues.** Share field names and structure, or redacted samples.
- Everything in `Examples/` and `Tests/` is synthetic.

See [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md) and [CHANGELOG.md](CHANGELOG.md).

---

## Licence

*To be added.*
