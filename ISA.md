---
project: veeam-healthcheck
task: "Project ISA — Veeam Health Check (VHC Core)"
effort: E3
effort_source: explicit
phase: observe
progress: 0/25
mode: interactive
started: 2026-05-15T18:30:00Z
updated: 2026-12-07T16:25:12Z
---

# Veeam Health Check — Project ISA

> **Status:** Seed-generated draft. Human-author review required before this ISA is treated as authoritative.
> Run `Skill("ISA", "interview me on /Users/adam.congdon/code/veeam-healthcheck/ISA.md")` to deepen Vision, Principles, refine Criteria.

## Problem

Veeam administrators and field engineers need a fast, offline way to assess the configuration health of a Veeam Backup & Replication (VBR) or Veeam Backup for Microsoft 365 (VB365) installation. Vendor logs, registry settings, SQL state, and PowerShell-only configuration data are scattered across the server and tedious to correlate by hand. Pre-sales, support, and customer-success workflows currently rely on ad-hoc scripts and manual screenshots, producing inconsistent assessments and slow turnaround on customer engagements.

## Vision

A field engineer runs `VeeamHealthCheck.exe /run` on a customer's Veeam server, accepts a short prompt, and within minutes opens a single self-contained HTML report that tells the whole story: job analytics, concurrency heat maps, configuration findings, and curated guidance with links back to Veeam docs. The customer can hand the report to their CISO; the SE can hand it to a TAM. Scrub mode lets the same report leave the customer's environment without leaking IPs, hostnames, or credentials. Nothing phones home.

## Out of Scope

- **Phone-home telemetry or cloud upload of customer data.** The tool runs locally and writes locally; remote operation is opt-in and targets the customer's own VBR host.
- **Veeam Cloud Service Provider (VCSP) environments.** VCSP-specific topologies are explicitly not supported.
- **Non-Windows execution of the main `VeeamHealthCheck.exe`.** A separate `VhcXTests.CrossPlatform` project exists for portable unit tests, but the GUI/CLI binary is Windows-only.
- **Active mitigation or change.** VHC is a read-only assessment tool. It never modifies the VBR/VB365 configuration it inspects.
- **NOT A Replacement for Veeam ONE or other live monitoring.** Continuous monitoring is out of scope. VHC is a point-in-time assessment tool and ships no companion monitor; use Veeam ONE for live monitoring.

## Constraints

- **Runtime:** .NET 10.0 targeting `net10.0-windows7.0` (upgraded from .NET 8; see Decisions 2026-05-15). Avalonia for GUI. PowerShell 7 SDK embedded for script execution. No Mono, no cross-compile of the main binary.
- **Deployment:** Single-file self-contained `.exe` packaged via `VeeamHealthCheck.zip`. Must run from an arbitrary directory without an installer.
- **Privileges:** Runs at any privilege level. **Elevation is not required.** Limited-privilege runs surface a clearly-degraded capability set (e.g. WMI/SQL probes that need admin are skipped with a recorded reason) rather than hard-failing. Full-fidelity collection benefits from Veeam Backup Administrator role.
- **Output isolation:** Default working directory `C:\temp\vHC`. No write outside the configured `outdir`. A specific free-disk-space minimum has not been measured against current report sizes — the historical "500 MB on `C:\`" figure was an initial guess and is flagged for re-measurement (see Decisions 2026-05-15).
- **Dependencies:** CsvHelper, DocumentFormat.OpenXml, HtmlToOpenXml, DinkToPdf are the only externally-visible runtime dependencies; new dependencies require justification.
- **Security:** Scrub mode must anonymize IPs, server names, credentials, **and email addresses** (CWE-359 fix per commit `1412047`) before any artifact leaves the customer environment.
- **Compatibility:** Supports VBR v12.3 and v13 (Windows and Linux backup infrastructure); supports VB365 v6, v7, v8. Earlier VBR (v11, pre-12.3) is explicitly handled by the legacy v2 line.
- **Community-supported.** This is a VeeamHub community tool, not an official Veeam product. No Veeam Support escalation path; issues route through GitHub.

## Principles

<!-- TODO: author Principles — substrate-independent truths the work must respect.
Candidates to consider:
- Read-only assessment beats live modification for safety.
- A single HTML file is more durable than a multi-file report.
- Determinism in scrub mode is worth more than performance.
- Field engineers trust tools whose source they can read. -->

## Goal

Deliver a Windows executable that, when run on a host with Veeam VBR or VB365 installed, collects configuration and operational data across a configurable reporting window (7/12/30/90 days), processes it into typed report objects, and emits a single-page HTML report (with optional PDF, PowerPoint, and scrubbed variants) — in under fifteen minutes on a representative customer environment, with zero outbound network traffic beyond the targeted Veeam infrastructure.

## Criteria

- [ ] **ISC-1**: `dotnet restore vHC/HC.sln` exits 0 on a clean checkout.
- [ ] **ISC-2**: `dotnet build vHC/HC.sln --configuration Release` exits 0 with no errors and zero new warnings beyond the suppressed analyzer list in the csproj.
- [ ] **ISC-3**: `dotnet test vHC/VhcXTests/VhcXTests.csproj` passes on Windows with 100% of declared tests green.
- [ ] **ISC-4**: `dotnet test vHC/VhcXTests.CrossPlatform/` (or the equivalent) passes on macOS/Linux, demonstrating the cross-platform-safe test slice.
- [ ] **ISC-5**: Pester tests under `Tools/Scripts/HealthCheck/**/*.Tests.ps1` all pass under the CI workflow (`ci-cd.yaml`).
- [ ] **ISC-6**: CodeQL workflow (`codeql.yml`) reports no new high-severity findings on the default branch.
- [ ] **ISC-7**: Product detection (`CClientFunctions.ModeCheck()`) correctly identifies VBR mode when `Veeam.Backup.Service` is running and VB365 mode when `Veeam.Archiver.Service` is running.
- [ ] **ISC-8**: A full run against a VBR v12.3 lab environment produces an HTML report at `C:\temp\vHC\…\Veeam Health Check Report_VBR_*.html` that opens in a modern browser with no broken images or missing tables.
- [ ] **ISC-9**: A full run against a VB365 v8 lab environment produces an HTML report at `C:\temp\vHC\…\Veeam Health Check Report_VB365_*.html` with the VB365-specific table set rendered.
- [ ] **ISC-10**: `/pdf` flag produces a PDF that opens in Acrobat/Preview without rendering errors.
- [ ] **ISC-11**: `/pptx` flag produces a PowerPoint that opens in PowerPoint 2019+ without recovery prompts.
- [ ] **ISC-12**: `/scrub:true` produces a report in which no real customer IPv4 address, FQDN, Windows credential, or email From/To header value appears in the output HTML (regex sweep of the rendered file).
- [ ] **ISC-13**: `/import:<path>` reproduces a report from previously-collected CSV data without requiring access to a live Veeam server.
- [ ] **ISC-14**: `/remote /host=<fqdn>` executes against a remote VBR host using the same code path, surfacing the same report shape.
- [ ] **ISC-15**: Default reporting window of 7 days, configurable via `/days:7|12|30|90`, is honored end-to-end (collected → processed → rendered).
- [ ] **ISC-16**: Single-file deployment: extracting `VeeamHealthCheck.zip` and running `VeeamHealthCheck.exe` requires no separate installer, no admin install step, and no MSI.
- [ ] **ISC-17**: Tool runs at any privilege level. When launched non-elevated, it announces the degraded-capability set up front, runs the probes it can, and records skipped/limited probes (with reasons) in the report — it does **not** hard-fail on lack of elevation.
- [ ] **ISC-18**: Credentials stored under `%AppData%\VeeamHealthCheck\creds.json` are encrypted at rest using a per-user Windows DPAPI scope (verified by `CredentialStoreSecurityTests`).
- [ ] **ISC-19**: `/clearcreds` removes the stored credential file and re-prompts on next run.
- [ ] **ISC-20**: **Anti:** No code path in the running binary issues an outbound network request to a non-customer-controlled host (no analytics, no auto-update ping, no telemetry). Verified by a network capture of a clean `/run`.
- [ ] **ISC-21**: **Anti:** The tool never writes outside the configured `outdir` (default `C:\temp\vHC`). Verified by Process Monitor trace on a `/run`.
- [ ] **ISC-22**: **Anti:** The tool never modifies VBR/VB365 configuration. Verified by a before/after `Get-VBR*` baseline diff on a `/run`.
- [ ] **ISC-23**: **Anti:** Scrubbed job session reports contain no raw identifiers. No file under `vHC-AnonymousReport/JobSessionReports/` contains a real job, VM or server name anywhere in its HTML (heading, rows or free-text columns), and each file's `<h2>` shows the same scrubbed token as its file name.

- [ ] **ISC-24**: The VB365 HTML report uses the VBR report shell: exactly one `<body>`, a `<nav class="sidebar">` whose groups are Overview / Backup Infrastructure / Security / M365 Backups, a `<main class="main">`, a `.page-header` naming "Veeam Backup for Microsoft 365", the `toggleAll()` toolbar, a `<footer>` with the vHC version, and a document that ends with `</body></html>`.
- [ ] **ISC-24.1**: **Anti:** The VB365 HTML contains no `image-container` banner, no `onclick="test()"`, no `<h1><u>` group titles and no `<table border="1">`.
- [ ] **ISC-25**: Every VB365 table is a `.section-card` carrying its existing id, and every sidebar `href="#id"` resolves to a `.section-card[id]` in the same document.
- [ ] **ISC-25.1**: The VB365 Job Statistics, Processing Statistics and Job Sessions cards start collapsed (no `open` class, no separate Show button), and `toggleAll()` opens them.
- [ ] **ISC-26**: Both HTML reports emit one `.kpi-row` directly after the `.page-header` and before the toolbar, built by the shared `CHtmlFormatting.KpiRow` renderer from data the report already loads. VBR: jobs, protected workloads, session success over the report window, repositories, license use, and security score when compliance data exists. VB365: organizations, backup jobs, job-session success, protected users, license use, repositories.
- [ ] **ISC-26.1**: A KPI card whose data is missing shows `N/A` with a neutral note, and a failure building a card never stops the report.
- [ ] **ISC-26.2**: **Anti:** A scrubbed report's KPI row contains no server, organization, job or license-holder name; it is identical to the unscrubbed KPI row.
- [ ] **ISC-27**: The VBR license KPI sums licensed and used instances across every license row and skips values that are not numbers (falling back to sockets when no instances are licensed), instead of taking the last row.
- [ ] **ISC-28**: PDF and PPTX export copies open every collapsed `.section-card`, and the PPTX cover reads the organization and date from the `.page-header` when the report has no `text-overlay` banner.
- [ ] **ISC-29**: verify-vhc `import-vb365`, `ci` and `render` import a copy of `GoldenBaselines/VB365`, assert the VB365 shell, KPI row, core section ids, nav anchors and scrubbed names, and open both reports with the report-smoke `vb365` profile (`VB365_CORE`).
- [ ] **ISC-29.1**: **Anti:** Tracked `GoldenBaselines` files are byte-identical after every verify-vhc run.
- [ ] **ISC-30**: **Anti:** The report-shell and KPI work adds no new colour value, no second stylesheet, no dark-mode toggle, and no change under `Tools/Scripts/` or `Functions/Collection/`.
- [ ] **ISC-31**: `VhcXTests`, `VhcXTests.CrossPlatform` and the headless GUI suite pass, with `Vb365ReportCompilerTests` checking the sidebar groups instead of the old `<h1><u>` titles.
- [ ] **ISC-32**: The VB365 Repositories KPI card is danger, and counts the repo as needing attention, whenever the Local Repositories table shades that repo's State cell `cell-danger`. Card and table call one shared rule (State contains `Out of Sync` or `Invalid`), so collector strings such as `Out of Sync, Out of Date` and `Invalid: <reason>` turn both red.

- [ ] **ISC-318.1**: VB365 license and certificate expiry shading is the same whatever date format the collecting or reporting machine uses: the collector writes the six expiry dates as invariant `yyyy-MM-dd`, the report still reads CSVs from older builds, and an empty or unreadable expiry date is never shaded as expired.
- [ ] **ISC-33**: NAS on-disk size in the Job Info table is the same value whatever machine wrote the CSV and whatever machine runs the report: a `_nasBackup.csv` written under de-DE (`256,75`) or en-US (`256.75`) shows 256.75 GB on an en-US, en-GB, de-DE or fr-FR report host, never 25675 and never 0, and an invariant CSV still reads correctly.
- [ ] **ISC-34**: (PR B, collectors) On a de-DE or fr-FR host, every raw numeric cell the VBR, NAS and VB365 collectors write uses `.` for decimals and no grouping (`256.75`, never `256,75`), and every file is comma-delimited.
- [ ] **ISC-35**: (PR B, collectors) Every DateTime cell the collectors write without an explicit format is `yyyy-MM-dd HH:mm:ss`, on de-DE, fr-FR, en-US and sv-SE hosts. Columns already pinned to `'o'` are unchanged.
- [ ] **ISC-36**: (PR B, collectors) After a collector entry script returns or throws, the calling thread's `CurrentCulture` and `CurrentUICulture` equal their values before the call.
- [ ] **ISC-37**: (PR B, collectors) VB365 aggregate columns built from `ConvertData` are the same on de-DE and en-US hosts: 1536 MB and 2048 MB average to 1.750 GB, never 17,500.
- [ ] **ISC-38**: Raw CSV numbers parse to the same value whatever the report machine's culture: `256.75`, `256,75` and `−256,75` read as 256.75, 256.75 and -256.75 under en-US, de-DE and fr-FR.
- [ ] **ISC-38.1**: A raw collector cell is read without the host culture and without guessing. One `,` or one `.` is the decimal separator, so `1,234` and `1.234` both read 1.234 (Export-Csv never writes grouping separators). A cell with both `,` and `.`, or with more than one of either, is not a raw number: `CsvNumber.TryParse`, `GetDouble` and the NAS totals return false (0) for it, never a guess. Typed CsvHelper columns (`double`, `decimal` and their nullables) fall back to the previous invariant read for any shape `CsvNumber` rejects, so there `1,234,567` still reads 1234567 and `1,234.5` reads 1234.5, as before; no collector writes those shapes. A formatted VB365 size (`#,##0.000 TB`, `#,##0.00 TB`) is read with the last-separator rule: the last `.` or `,` is the decimal point and every other `.`, `,`, space, no-break space, narrow no-break space, apostrophe or Arabic thousands separator (U+066C) between digits is grouping, so `1.234,567 TB`, `1,234.567 TB`, `1 234,567 TB` and `1٬234٫567 TB` read 1234.567, and a lone separator before three digits (`1,234 TB`, `1.234 TB`) is the decimal point (1.234), because every collector size format prints two or three decimals. The number must end at the end of the cell or at whitespace; text that stops at any other mark (`1e3 TB`, an unknown group mark such as U+2E41 or U+060C) is not read as a number, so a collector string in any .NET culture reads its exact value or nothing.
- [ ] **ISC-38.2**: The Server Sizing table reads the cores, RAM and task cells of `AllServersRequirementsComparison.csv` with the raw rule (ISC-38.1), never `NumberStyles.Any`: a de-DE `6,5` suggested tasks reads 6.5 on an en-US or de-DE host, so 10 concurrent tasks get the same over-subscription warning as with an en-US `6.5`, and a `12,5` GB required RAM never raises a false warning against 16 GB. A cell that is not a number still gives no warning.
- [ ] **ISC-39**: `/import` of an old de-DE-collected folder on an en-US machine shows the same job on-disk and original size, NAS size and manifest duration as the en-US-collected folder: never 0, never 100x.
- [ ] **ISC-40**: **Anti:** An en-US collection renders the same as before. The golden VBR and VB365 reports are byte-identical before and after.
- [ ] **ISC-41**: **Anti:** (PR B, collectors) Collectors never change `CurrentUICulture`, so Veeam error text stays in the host's language and `PSInvoker`'s error-text matches keep working.
- [x] **ISC-53**: The docs site has a FAQ page in its nav whose first entry explains the "local PowerShell module requires update to match server version" error: symptom, cause (the local VBR Console build is older than the server), the two fixes, and how to compare the versions.
- [x] **ISC-54**: The Getting Started Troubleshooting table has a row for that error whose link lands on the FAQ entry's anchor, and `mkdocs build --strict` passes.
- [x] **ISC-55**: Every FAQ entry after the first has a question-style `##` heading and the Symptom, Cause and Fix labels. A bug that is fixed names the release that fixed it, taken from a git tag that contains the fix, or says it is fixed on `dev` for the next release. An open bug says it is a known issue and links the issue with a full URL. No entry names a person or customer, links an internal Veeam URL, or states something the current code or the changelog does not support.
- [x] **ISC-56**: The FAQ entry on hangs maps the last log line to its cause and fix: the unaccepted v13 server certificate in the MFA check (fixed in 3.1.0), the 5-minute script timeout (fixed in 3.0.1.110), the full session-table read on large environments (fixed in 3.0.1.101), a completed collection discarded on a non-zero PowerShell exit code (3.1.0), `/remote` or `/host=` without `/run` (3.1.0), the PDF deadlock (3.0.1.118) and the console Select pause, and it names the v13 compliance scan and Rescan Hosts as slow but not stuck.
- [x] **ISC-57**: The FAQ entry on wrong numbers gives the cause and fixing release for a success rate above 100% (3.0.1.142), Protected Workloads at 0 or far too low (3.0.1.193), on-disk size 0 (3.0.1.131), a stale Source Size (3.0.1.89), 0 sessions on day-first date locales (3.1.0) and decimal-comma CSVs (next release), and explains that the license figure and Protected Workloads come from different sources, linking the open issue.
- [x] **ISC-58**: The FAQ entry on PowerShell versions states that VBR v12.3 uses Windows PowerShell 5.1 and v13 uses PowerShell 7 at or above the local module manifest's minimum (7.6 from VBR 13.1), that the check runs from 3.1.0 and exits 8 under `/silent`, and how to compare the installed and required versions; it links the open issue for the misleading remote auto-detect error.
- [x] **ISC-59**: The FAQ entry on remote and Linux (VSA) servers states that PowerShell and the module always run locally on a Windows machine with the VBR Console, gives the `/run /host=<server> /vbr` form, lists what a remote run skips, and links the open auto-detect issue with the `/vb365` workaround.
- [x] **ISC-60**: The FAQ entry on SQL errors names `db_datareader` on the Veeam configuration database or the VBR service account as the fix, states which runs skip the SQL step (PostgreSQL, `/remote`) and that a failure does not stop the run.
- [x] **ISC-61**: The FAQ entry on the VB365 report covers the tables that did not expand (3.0.1.193), the remote auto-detect case with the `/vb365` workaround, and the open empty-sections issue, and names where the VB365 collector log is.
- [x] **ISC-62**: The FAQ entry on PDF and PowerPoint states that scrubbed reports never get either, that the GUI disables PDF while scrubbing and when both products are present, that PowerPoint is CLI-only (`/pptx`), and the release that fixed the unreadable PDF and the PDF hang.
- [x] **ISC-63**: The FAQ entry on anonymizing states how to turn scrubbing on (GUI default on, CLI `/scrub:true`), what it covers, and what it does not: public IPv4 by pattern, the `Original` folder with its raw CSVs, logs and key files, and the 3.1.0 per-job session pages.
- [x] **ISC-64**: The FAQ entry on output locations gives the report, JSON, per-job, CSV, log and key-file paths under `<outdir>`, the `/outdir=<path>` form, and the releases that fixed `/outdir` for the log and key file (3.0.1.169) and the GUI log folder (3.1.0).
- [x] **ISC-65**: The FAQ entry on MFA quotes the error, states that Veeam PowerShell does not support MFA-enabled accounts and that `/silent` exits 4, and gives the fix: an account with the Backup Administrator role and no MFA; it names 3.0.1.131 for the Console path on non-default installs.
- [x] **ISC-66**: The FAQ entry on immutability explains the v13 property removal (fixed in 3.0.1.101 by `GetImmutabilitySettings().IsEnabled`) and that the SOBR capacity-tier columns say nothing about performance extents.
- [x] **ISC-68**: README Quick Start, README Requirements, Getting Started Requirements and the FAQ give one answer to where Health Check runs: the VBR or VB365 server, or a Windows machine with that product's Console at the server's build using `/host=` and `/vbr` or `/vb365`; the FAQ entry names the PowerShell module each product loads.
- [x] **ISC-67**: The Getting Started Troubleshooting table points to the hang, wrong-numbers, PDF and PowerPoint, PowerShell version and MFA entries, each link landing on its FAQ anchor, and `mkdocs build --strict` passes.
- [ ] **ISC-46**: `Get-VhciNasJob` runs each NAS listing (`Get-VBRUnstructuredBackupJob`, `Get-VBRUnstructuredBackup`, and the NAS backup copy job listing) in its own failure scope. A failure in one of them that is not a missing repository logs one WARNING naming that cmdlet and Veeam's message, never an ERROR, and the later listings still run.
- [ ] **ISC-47**: `_nasBackup.csv` is written as soon as the NAS backup jobs and their sizes are collected, before the copy-job listing runs. When `Get-VBRUnstructuredBackup` fails, every listed NAS job is still written, with blank `OnDiskGB` and `SourceGB` (never 0), the same as a job whose repository is gone.
- [ ] **ISC-48**: `_nasBCJ.csv` is written whenever the copy-job listing returns jobs, even when the NAS backup job listing or the size listing failed.
- [ ] **ISC-49**: **Anti:** When `Get-VBRUnstructuredBackupJob` itself fails, the WARNING says `_nasBackup.csv` is not written because the NAS backup jobs could not be listed, no `_nasBackup.csv` is written, and the vbr-2 `nonEmpty` expectation for `nasBackup` stays, so the live CSV check still fails.
- [ ] **ISC-50**: `_nasBCJ.csv` counts NAS backup copy jobs only, on every VBR version. The copy-job listing calls `Get-VBRNASBackupCopyJob` when that command exists, lists only the jobs it returns, and ignores its obsolete-cmdlet warning on 13.x (that warning is not an error). Where only `Get-VBRUnstructuredBackupCopyJob` exists, a copy job is kept only when one of its `LinkedJobIds` equals the `Id` of a source job from `Get-VBRUnstructuredBackupJob` whose .NET type name (`GetType().Name`) is `VBRNASBackupJob`, and dropped when that source's type name is `VBRObjectStorageBackupJob`. A copy whose source cannot be resolved is kept, with a WARNING naming the job. The selection is one function, and the same type-name check works for mocked objects and real Veeam objects.
- [ ] **ISC-51**: The CI `Scan VHC logs for errors` step prints the up to 10 log lines before each finding. Which lines count as findings and the step's exit code are unchanged.
- [ ] **ISC-52**: **Anti:** Missing-repository handling is unchanged: a broken repository reference is still skipped or left blank with `Register-VhciBrokenRepositoryReference`, and every existing `Get-VhciNasJob.Tests.ps1` missing-repository case passes unchanged. The one existing case that expected any other error to throw now expects ISC-46's WARNING, with no `_nasBackup.csv` and no broken-repository entry.

## Test Strategy

| isc | type | check | threshold | tool |
|-----|------|-------|-----------|------|
| ISC-1 | command | `dotnet restore vHC/HC.sln` | exit 0 | dotnet CLI |
| ISC-2 | command | `dotnet build vHC/HC.sln -c Release` | exit 0, 0 new warnings | dotnet CLI |
| ISC-3 | command | `dotnet test vHC/VhcXTests/VhcXTests.csproj` | 100% pass | dotnet test |
| ISC-4 | command | cross-platform test project run on macOS/Linux | 100% pass | dotnet test |
| ISC-5 | command | Pester invocation in `ci-cd.yaml` | 100% pass | Pester |
| ISC-6 | workflow | GitHub `codeql.yml` run | no new high-severity | CodeQL |
| ISC-7 | unit | mock-process test of `ModeCheck()` | both branches covered | xUnit + Moq |
| ISC-8 | integration | full VBR lab run | HTML opens, no broken anchors | manual + DOM check |
| ISC-9 | integration | full VB365 lab run | HTML opens with VB365 tables | manual + DOM check |
| ISC-10 | integration | `/pdf` run | PDF opens cleanly | Acrobat / Preview |
| ISC-11 | integration | `/pptx` run | PPTX opens without recovery | PowerPoint |
| ISC-12 | integration | scrub mode regex sweep | zero leaks across IP/FQDN/creds/email | grep / ContentValidation tests |
| ISC-13 | integration | `/import` against archived CSV bundle | report reproduced | manual |
| ISC-14 | integration | remote run against lab VBR | report shape matches local run | manual |
| ISC-15 | integration | each `/days:` value | window honored end-to-end | report metadata check |
| ISC-16 | smoke | unzip + run on clean Windows VM | no MSI required | manual |
| ISC-17 | unit/integration | non-elevated launch | runs, reports degraded capabilities, skips elevation-only probes with reasons | `SilentModeTests` / manual |
| ISC-18 | unit | `CredentialStoreSecurityTests` | DPAPI scope verified | xUnit |
| ISC-19 | integration | `/clearcreds` + relaunch | re-prompts | manual |
| ISC-20 | integration | clean `/run` with packet capture | zero non-Veeam outbound | Wireshark / pktmon |
| ISC-21 | integration | clean `/run` with Process Monitor | no writes outside outdir | Procmon |
| ISC-22 | integration | before/after VBR config diff | zero deltas attributable to VHC | PowerShell `Get-VBR*` |
| ISC-23 | unit + integration | `IndividualJobSessionsHelperScrubTests`; on a `/scrub:true` run, grep every `JobSessionReports/*.html` in the anonymous report for each original in `vHC_KeyFile.json` | zero raw names; `<h2>` token equals file name | xUnit + grep |
| ISC-318.1 | unit | `Vb365ExpiryDateTests` (pins en-NZ, de-DE, en-US); full `VhcXTests` under `LANG=en_NZ.UTF-8` | 0 failed | xUnit |
| ISC-24 | unit + import | `Vb365ReportShellTests`; `vhc-verify.sh import-vb365` | all pass | xUnit + verify-vhc |
| ISC-24.1 | unit + import | `Vb365ReportShellTests.CompileReport_FixtureData_HasNoLegacyMarkup`; `import-vb365` `hasnt` checks | 0 matches | xUnit + verify-vhc |
| ISC-25 | unit + browser | `Vb365ReportShellTests` nav-to-card check; `vhc-verify.sh render` with `--profile vb365` | 0 dead links | xUnit + report-smoke |
| ISC-25.1 | unit + browser | `Vb365ReportShellTests.CompileReport_FixtureData_StatisticsCardsStartCollapsedAndOthersOpen`; report-smoke toggle check | collapsed, toggles work | xUnit + report-smoke |
| ISC-26 | unit + import | `Vb365ReportShellTests`, `VbrKpiRowReportTests`; `import-report` and `import-vb365` order checks | kpi-row between page-header and toolbar in both | xUnit + verify-vhc |
| ISC-26.1 | unit | `KpiRowTests.Builders_MissingData_ReturnNotAvailable`, `KpiRowTests.Safe_BuilderThrows_ReturnsNotAvailableCard` | N/A, no throw | xUnit |
| ISC-26.2 | unit + import | scrubbed-vs-original KPI row tests for both reports; `import-scrub` and `import-vb365 true` name checks | identical row, 0 names | xUnit + verify-vhc |
| ISC-27 | unit + import | `KpiRowTests.License_MultipleRows_SumsEveryRowInsteadOfTakingTheLast`; `import-report` license value | sum of rows | xUnit + verify-vhc |
| ISC-28 | unit | `ExportShellTests`; `CHtmlExporterOptionalExportTests.Export_CollapsedSectionCards_PdfAndPptxReceiveEveryCardOpen` (VBR + VB365, through the injected converters) | cards opened in both export paths; cover from page-header | xUnit |
| ISC-29 | command | `vhc-verify.sh ci` (crossplatform-tests.yml runs `import-vb365` plain and scrubbed, then `render`) | IMPORT-VB365 and RENDER verified | verify-vhc |
| ISC-29.1 | command | `git diff --quiet -- vHC/HC_Reporting/Tools/GoldenBaselines` inside every import | exit 0 | verify-vhc |
| ISC-30 | command | `git diff --name-only upstream/dev -- vHC/HC_Reporting/Tools/Scripts vHC/HC_Reporting/Functions/Collection` on the branch | 0 files | git |
| ISC-31 | command | `vhc-verify.sh tests` | 0 failed | xUnit |
| ISC-32 | unit + import | `KpiRowTests.Vb365Repositories_CollectorStates_AreDanger`, `KpiRowTests.Vb365Repositories_OutOfDateOnly_StaysGreen`, `Vb365ReportShellTests.CompileReport_FixtureData_RepositoriesCardToneMatchesTableDangerCells` on the golden VB365 fixture | card danger iff the `repos` table has a `cell-danger` State cell; attention count equals that cell count | xUnit |
| ISC-33 | unit + integration | `JobInfoNasSizeTests` cross-machine cases (de-DE `256,75` and en-US `256.75` CSVs on en-US, en-GB, de-DE and fr-FR report hosts, exact on-disk cell) and `CDynamicCsvRecordTests` | on-disk cell parses back to 256.75 in the host's format, never 25675 or 0; 0 failed | xUnit |
| ISC-34 | unit + integration | (PR B) Pester de-DE/fr-FR byte asserts on Get-NasInfo, Export-VhciCsv; winhost `--culture de-DE` grep `\d,\d` in raw columns | 0 comma decimals, delimiter `,` | Pester + grep |
| ISC-35 | unit | (PR B) `Export-VhciCsv.Tests.ps1` date cases | exact string match | Pester |
| ISC-36 | unit | (PR B) Pester in-process run, culture compared before/after, incl. throw path | equal | Pester (pwsh and 5.1) |
| ISC-37 | unit | (PR B) AST-extracted `ConvertData` under de-DE in invariant scope | avg == 1.75 | Pester |
| ISC-38 | unit | `CsvNumberTests` matrix under en-US, en-GB, de-DE, fr-FR; `CsvNumberReaderTests` typed `_Jobs.csv` and manifest reads | 0 failed | xUnit |
| ISC-38.1 | unit + integration | `CsvNumberTests` ambiguous cases (`1,234`, `1.234`, both separators, repeated separators, formatted `1,234 TB`, `1 234,567 TB`, `1٬234٫567 TB`, unknown-mark and `1e3 TB` rejects), the every-culture collector-format loop (exact value or false), and the premise test that `double.ToString()` never groups; `CsvNumberReaderTests.JobsCsv_ShapeCsvNumberRejects_FallsBackToInvariantRead` (typed fallback); `Vb365FormattedSizeTests` Arabic-script collector cases | 0 failed | xUnit |
| ISC-38.2 | integration | `ServerRequirementsCultureTests`: golden VBR report with `6.5`/`6,5` suggested tasks and `12.5`/`12,5` GB required RAM on en-US and de-DE hosts | same warnings for both separators; 0 failed | xUnit |
| ISC-39 | integration | `ImportCultureTests`: golden VBR folder overlaid with the de-DE fixture (`TestData/ImportCulture/de-DE`) vs the en-US fixture, report run under en-US | same job sizes, NAS sizes and manifest duration; 0 failed | xUnit |
| ISC-40 | regression | golden report tests (`GoldenImportScrubTests`, `Vb365ReportShellTests`, verify-vhc `ci`) and `git diff --quiet` on `GoldenBaselines` | byte-identical | xUnit + verify-vhc |
| ISC-41 | unit | (PR B) Pester asserts UI culture untouched; existing `PSInvoker` tests | 0 failed | Pester + xUnit |
| ISC-53 | docs | `mkdocs build --strict`; FAQ page open in a browser shows the entry and the FAQ nav item | builds clean, entry visible | MkDocs + browser |
| ISC-54 | docs | Troubleshooting row link clicked in a browser lands on the FAQ anchor | anchor reached | MkDocs + browser |
| ISC-55 | docs | `mkdocs build --strict`; each entry's fix release checked with `git tag --contains <fix commit>` or the changelog; grep of the FAQ for names, customers and internal hosts | builds clean, every release claim traced, 0 hits | MkDocs + git |
| ISC-56 | docs | Hang entry read against `PSInvoker.cs` (timeouts, exit-code tolerance), `CCollections.cs`, `CArgsParser.cs` (implied `/run`), `Get-VhcSecurityCompliance.ps1` and the changelog | every row traces to code or a release | MkDocs + code read |
| ISC-57 | docs | Numbers entry read against `CJobSessSummary.cs`, `Get-VhcProtectedWorkloads.ps1`, `Get-VhcLicense.ps1` and the changelog | every row traces to code or a release | MkDocs + code read |
| ISC-58 | docs | PowerShell entry read against `CClientFunctions.cs`, `CPowerShellVersionChecker.cs` and `SilentExit.cs` | 5.1 for v12, 7 for v13, exit 8 confirmed | MkDocs + code read |
| ISC-59 | docs | Remote entry read against `CGlobals.cs`, `CCollections.cs`, `PSInvoker.cs` and `CRegKeysTable.cs` | the skipped steps and the known issue match the code | MkDocs + code read |
| ISC-60 | docs | SQL entry read against `CDbAccessor.cs`, `CSqlExecutor.cs` and `CCollections.cs` | warning text, skipped runs and fix match the code | MkDocs + code read |
| ISC-61 | docs | VB365 entry read against `CCollections.cs`, `Collect-VB365Data.ps1` and the changelog | rows and log path match | MkDocs + code read |
| ISC-62 | docs | PDF entry read against `CHtmlExporter.cs`, `ScrubbedExportPolicy.cs`, `CArgsParser.cs`, `VhcGui.axaml.cs` and the changelog | rows match; no GUI PowerPoint control | MkDocs + code read |
| ISC-63 | docs | Scrub entry read against `CXmlHandler.cs`, `CHtmlCompiler.cs` and the changelog | coverage and gaps match | MkDocs + code read |
| ISC-64 | docs | Output entry read against `CVariables.cs`, `CHtmlExporter.cs`, `CLogger.cs`, `IndividualJobSessionsHelper.cs` and `CArgsParser.cs` | paths and flag form match | MkDocs + code read |
| ISC-65 | docs | MFA entry read against `CCollections.cs`, `SilentExit.cs` and the changelog | message, exit code and fix release match | MkDocs + code read |
| ISC-66 | docs | Immutability entry read against `Get-VhcRepository.ps1` and `git show v3.0.1.95` versus `v3.0.1.101` | fix release confirmed | MkDocs + git |
| ISC-68 | docs | FAQ entry read against `CClientFunctions.cs` (service-based detection), `PSInvoker.cs` and `Collect-VB365Data.ps1` (`Import-Module Veeam.Archiver.PowerShell`, `Connect-VBOServer -Server`); grep of README and docs for "Veeam server" wording; `mkdocs build --strict` | one consistent answer, builds clean | MkDocs + code read |
| ISC-67 | docs | `mkdocs build --strict`; each new Troubleshooting link resolved to an anchor in the built site | builds clean, anchors present | MkDocs |
| ISC-46 | unit | `Get-VhciNasJob.Tests.ps1`: each of the three listings in turn throws `Unable to get path commander.` (terminating and non-terminating) | one WARNING naming that cmdlet and the message; no ERROR; later listings called | Pester |
| ISC-47 | unit | same file: `Get-VBRUnstructuredBackup` throws; `Export-VhciCsv` call order recorded | `_nasBackup.csv` has every job with blank sizes; written before the copy-job listing is called | Pester |
| ISC-48 | unit | same file: the job listing or the size listing throws while copy jobs exist | `_nasBCJ.csv` written with the copy jobs | Pester |
| ISC-49 | unit + command | same file: `Get-VBRUnstructuredBackupJob` throws; `jq '.profiles["vbr-2"].nonEmpty.nasBackup'` | WARNING names the cmdlet and says `_nasBackup.csv` is not written; no `_nasBackup.csv`; expectation present | Pester + jq |
| ISC-50 | unit | `Get-VhciNasJob.Tests.ps1`: `Get-VBRNASBackupCopyJob` present, with and without `Get-VBRUnstructuredBackupCopyJob`; the old cmdlet emits an obsolete warning under `$WarningPreference = 'Stop'` | only the old cmdlet is called; `_nasBCJ.csv` lists only its jobs; the warning is not an error and the listing still writes the CSV | Pester |
| ISC-50 | unit | same file: only `Get-VBRUnstructuredBackupCopyJob` exists; source jobs whose `GetType().Name` is `VBRNASBackupJob` and `VBRObjectStorageBackupJob`; one copy whose `LinkedJobIds` match neither; `Select-VhciNasBackupCopyJob` called directly and through the mocked cmdlets | NAS copy kept, object-storage copy absent, unresolved copy kept, one WARNING naming that job | Pester |
| ISC-50 | live | winhost `--live` on the ZBook (VBR 13.2), both cmdlets present, NAS copy and object-storage copy both present | `_nasBCJ.csv` has the NAS copy row only; collector log has no NAS ERROR | verify-vhc winhost |
| ISC-46 | unit | same file: one listing throws `Unable to get path commander.` while the other listings return jobs | each listing that succeeded still writes its CSV; the failure is a WARNING naming the cmdlet plus a Jobs collector error, never an ERROR line | Pester |
| ISC-51 | unit | the scan step's script run against a fixture log with a finding at line 3 and at line 40 | prints lines 1-2 and 30-39 before them; findings and exit code equal the unchanged script's | pwsh |
| ISC-52 | regression | the existing `Get-VhciNasJob.Tests.ps1` and `Invoke-VhciTolerantEnumeration` cases | 0 failed | Pester |

## Features

| name | description | satisfies | depends_on | parallelizable |
|------|-------------|-----------|------------|----------------|
| Entry & arg parsing | `Startup/EntryPoint.cs`, `Startup/CArgsParser.cs`, `VhcGui.axaml.cs` — routes between GUI and CLI, parses flags. | ISC-7, ISC-15, ISC-16, ISC-17 | — | yes |
| Mode detection | `CClientFunctions.ModeCheck()` — detects VBR vs VB365 by running processes. | ISC-7 | Entry & arg parsing | yes |
| Collection — VBR | `Functions/Collection/` + `Tools/Scripts/HealthCheck/VBR/` PowerShell scripts; writes CSV to `C:\temp\vHC\Original\VBR\…`. | ISC-8, ISC-14, ISC-15, ISC-34, ISC-35, ISC-36, ISC-41, ISC-46, ISC-47, ISC-48, ISC-49, ISC-50, ISC-52 | Mode detection | yes |
| Collection — VB365 | `Functions/Collection/` + `Tools/Scripts/HealthCheck/VB365/`. | ISC-9, ISC-15, ISC-318.1, ISC-34, ISC-35, ISC-36, ISC-37, ISC-41 | Mode detection | yes |
| Credentials | `CredsWindow/` + `%AppData%\VeeamHealthCheck\creds.json` via DPAPI; `/clearcreds`. | ISC-18, ISC-19 | Entry & arg parsing | yes |
| Data processing | `Functions/Reporting/CsvHandlers/CCsvReader.cs`, `CCsvParser.cs`, `CCsvRow.cs`, `CDynamicCsvRecord.cs`, `DataFormers/CDataFormer.cs`. | ISC-8, ISC-9, ISC-13, ISC-33, ISC-38, ISC-38.1, ISC-39, ISC-40 | Collection (either) | no |
| HTML rendering — VBR | `Functions/Reporting/Html/VBR/CHtmlCompiler.cs` + `VbrTables/`; KPI row from `CVbrKpiRow`. | ISC-8, ISC-26, ISC-26.1, ISC-27, ISC-33, ISC-38.2 | Data processing | yes |
| HTML rendering — VB365 | `Functions/Reporting/Html/VB365/CVb365HtmlCompiler.cs` + `CM365Tables.cs`; same shell as VBR, KPI row from `CVb365KpiRow`. | ISC-9, ISC-24, ISC-24.1, ISC-25, ISC-25.1, ISC-26, ISC-26.1, ISC-30, ISC-32, ISC-318.1 | Data processing | yes |
| PDF export | DinkToPdf wrapper invoked by `/pdf`. | ISC-10, ISC-28 | HTML rendering | yes |
| PowerPoint export | HtmlToOpenXml + DocumentFormat.OpenXml; `/pptx`. | ISC-11, ISC-28 | HTML rendering | yes |
| Scrub mode | `CScrubHandler` — anonymizes IPs, hostnames, credentials, and email From/To. | ISC-12, ISC-20, ISC-23, ISC-26.2 | HTML rendering | yes |
| Remote execution | `/remote /host=<fqdn>` path through Collection. | ISC-14 | Collection (either) | no |
| Import mode | `/import:<path>` — bypass collection, render from prior CSV. | ISC-13, ISC-39 | Data processing | yes |
| CI/CD | `.github/workflows/ci-cd.yaml`, `codeql.yml`, `crossplatform-tests.yml` — build, .NET tests, Pester tests, CodeQL, verify-vhc. | ISC-1, ISC-2, ISC-3, ISC-5, ISC-6, ISC-29, ISC-29.1, ISC-31, ISC-51 | — | yes |
| Cross-platform test slice | `vHC/VhcXTests.CrossPlatform/` — portable unit tests for logic that doesn't need the main project's Windows-targeted dependencies. | ISC-4 | — | yes |
| Documentation site | MkDocs Material at `docs/` deployed to GitHub Pages via CI. | ISC-53 to ISC-68 | — | yes |

## Decisions

- **2026-05-15** — Seed-generated draft created from README, the companion-monitor spec (since deleted), repository structure, and the most recent 30 commits. ISCs ISC-1..ISC-22 are seeded conservatively; expect refinement when a human author runs the Interview workflow. Principles section deliberately left as a TODO — those are author-driven and Seed will not fabricate them.
- **2026-05-15** — Out of Scope captures the four loud constraints surfaced by the README + recent commit history: no phone-home, no VCSP, no non-Windows main binary, read-only. These were chosen as the prose guardrails most likely to be violated by future drift.
- **2026-05-15** — Cross-platform test project (`VhcXTests.CrossPlatform`) treated as a first-class Feature and pinned to ISC-4 rather than folded into ISC-3 — the two are independently meaningful: Windows tests catch WPF/COM regressions, cross-platform tests keep portable logic honest in CI on Linux runners.
- **2026-05-15** — *refined:* **Runtime upgrade to .NET 10 is in scope.** The Seed draft pinned the Constraint to .NET 8.0 because that matches the current csproj; on review, Adam flagged that .NET 8 is reaching the end of its useful window and the project should target .NET 10. Constraint updated to "currently .NET 8.0; planned upgrade to .NET 10." A future ISC family (TBD when the upgrade work is scoped) will cover: csproj targets bumped, CI runner images updated, dependency compatibility audit (CsvHelper, DocumentFormat.OpenXml, HtmlToOpenXml, DinkToPdf, PowerShell SDK), build/test/Pester green on .NET 10.
- **2026-05-15** — *refined:* **Elevation is not a hard requirement.** The Seed draft incorrectly stated the tool refuses to start when not elevated. Corrected by Adam: VHC runs at any privilege level with a degraded capability surface when elevation is missing. Constraint and ISC-17 reworded; ID preserved per the ID-stability rule. Verification at VERIFY phase should include a non-elevated lab run and confirm the "skipped probes" list is surfaced in the report.
- **2026-05-15** — *refined:* **The 500 MB free-disk minimum is unverified.** The Seed draft pulled "500 MB on `C:\`" from the README, which itself was an initial-creation guess. Constraint reworded to flag the figure as unmeasured. Action: measure peak outdir size across a representative VBR full run, a VB365 full run, and the worst-case `/days:90 /pdf /pptx` matrix; replace the hand-wavy threshold with a measured one and update README accordingly.
- **2026-10-21** — **Continuous monitoring is out of scope, with no companion.** The companion monitor integration (its CLI options, GUI tab, bundling step and spec) was removed in #275 (commit 602d2a7d), and its leftover docs were cleared afterwards. VHC stays a point-in-time assessment tool; live monitoring belongs to Veeam ONE.
- **2026-11-04** — **Per-job session reports join the scrub contract (ISC-23).** Real anonymized output showed the `<h2>` of nearly every `JobSessionReports/*.html` carrying the real job name while the file name and rows were scrubbed. ISC-12 covered only the main report, so the per-job files had no criterion. They now run through the same `FinalizeScrubbedText` pass as the main report.
- **2026-11-05** — **A name that looks like a token is still a name (ISC-12, ISC-23).** `ScrubItem` used to return any value starting with `<Type>_` unchanged, so a real job named `Job_Nightly` reached every scrubbed report. It now passes through only tokens it issued itself, and never issues a token equal to a registered real name (the final pass would rewrite it).
- **2026-12-04** — **VB365 joins the VBR report shell, and both reports open with KPI cards (ISC-24..ISC-31).** The VB365 report still emitted the pre-redesign banner, link-table nav and bordered tables against a stylesheet that no longer styled them. It now uses the VBR sidebar, page header, section cards and footer, and both reports show one row of KPI cards from data they already load. The three large VB365 statistics tables start as collapsed cards. The VB365 license card shows the collected expiry string rather than parsing it, so it does not duplicate the ISC-318.1 parser. The VBR license KPI now sums every license row. License cards show the use percentage as the value and `used / licensed` in the note, and `.kpi-row` uses `repeat(auto-fit, minmax(160px, 1fr))`, so six cards fit one row at 1440 px. report-smoke's `vb365` profile is opt-in because every import also writes an empty VB365 sibling.
- **2026-12-05** — **The VB365 Repositories card and the Local Repositories table share one danger rule (ISC-32).** Review of #321 found the card matched the State text exactly (`Out of Sync`, `Invalid`), while the collector writes `Out of Sync, Out of Date` and `Invalid: <reason>`, so on the golden fixture the card stayed green while the table showed two danger rows. The table's `Contains` rule now lives in one predicate that both call.
- **2026-12-05** — **NAS sizes follow the host's culture, not invariant (ISC-33).** #297 switched the `_nasBackup.csv` size parse to the invariant culture, but the collector's `Export-Csv` writes doubles in the host culture, so a de-DE host's `256,75` became 25675 with no error. The reader now tries the host culture first and falls back to invariant, without thousands separators (the collector never writes them), so a CSV written in the host's number format, and an invariant CSV, both read correctly when the report runs on a machine with the same number format that wrote the file. A cross-machine read (for example a de-DE CSV imported on an en-US host) can show 0; that known gap is fixed by a follow-up reader PR (try invariant first, then a decimal-comma parse, and never the host culture).
- **2026-12-05** — *refined:* **CSV numbers are read culture-free, never with the report host's culture (ISC-33, ISC-38..ISC-40; supersedes the 2026-12-05 "NAS sizes follow the host's culture" entry).** The host-culture-first reader fixed same-machine reads but left a de-DE `256,75` reading 0 on an en-US or en-GB host. Readers now try the invariant culture, then read one `,` as the decimal point, in that order on every host (`CsvNumber`), and the CsvHelper typed reads (`_Jobs.csv`, `_CollectionManifest.csv`, `_SecurityComplianceMeta.csv`) use the same rule through one converter. A raw `1,234` reads 1.234 because Export-Csv stringifies a double without grouping in every culture; `CsvNumber.TryParse`, `GetDouble` and the NAS totals reject a cell with both separators rather than guess, while typed columns fall back to CsvHelper's previous invariant read for any shape `CsvNumber` rejects, so typed reads raise no new exceptions; no collector writes those shapes (ISC-38.1). VB365 display strings use the last-separator rule, since every collector size format prints two or three decimals, and the number must end at the end of the cell or at whitespace, so an unknown group mark reads as no number instead of a digit prefix. The Server Sizing table reads its CSV with the same raw rule (ISC-38.2). Collectors writing invariant numbers (ISC-34..ISC-37, ISC-41) is a separate PR B. Adam approved the build and the non-English report format change on 2026-12-05.
- **2026-12-06** — **One failing NAS listing no longer loses both NAS CSVs (ISC-46..ISC-52).** On vbr-2 (13.1.2.57 appliance, remote console) a NAS cmdlet threw `Unable to get path commander.`, which `Invoke-VhciTolerantEnumeration` rethrows because it is not a missing repository, and `Get-VhciNasJob` wrote both CSVs only at its very end, so `_nasBackup.csv` and `_nasBCJ.csv` were both lost and the sub-collector logged an ERROR. Which of the three listings threw is not in the CI log (the collector log is not uploaded), so each listing gets its own failure scope, each CSV is written as soon as its own list is collected, and a non-repository failure is a WARNING naming the cmdlet, as broken repositories already are. It is not added to the module error registry, matching the broken-repository path. The scan step now prints the 10 log lines before each finding so the next lab run names the cmdlet. If the failing cmdlet is `Get-VBRUnstructuredBackupJob`, `_nasBackup.csv` cannot be produced and vbr-2 stays red on purpose (ISC-49); a real fallback, such as building NAS rows from the job objects already in `_Jobs.csv`, would be its own change. `Get-VBRNASBackupCopyJob` warns that it is obsolete on 13.x and names `Get-VBRUnstructuredBackupCopyJob`. Which copy jobs `_nasBCJ.csv` keeps is ISC-50, refined on 2026-12-07: the old cmdlet stays preferred so the file's meaning does not change.
- **2026-12-06** — *refined:* **ISC-52 names the one existing test that changes.** `still fails on an error that is not a missing repository` asserted that an RPC error from `Get-VBRUnstructuredBackupJob` throws out of `Get-VhciNasJob`, which is exactly the behavior ISC-46 replaces. It now asserts the WARNING, no `_nasBackup.csv` and no broken-repository entry; the missing-repository cases are untouched. When the size listing fails, `JobType` keeps whatever the job object already carries, as the existing column normalization does. Only the listings are guarded: a failure writing either CSV still throws to the sub-collector as before, so a disk or module-state failure is never reported as "could not be listed" (interrogate seat 2 reproduced that with `_nasBCJ.csv`; pinned by a Pester case).
- **2026-12-07** — *refined:* **NAS backup copy jobs stay NAS copies only, on every VBR version (ISC-50; supersedes the 2026-12-06 cmdlet choice).** Adam's call: VHC stays backward compatible with VBR 12.x, and `_nasBCJ.csv` keeps counting NAS backup copies only. `Get-VBRNASBackupCopyJob` is used wherever it exists, because it returns NAS copies only; on 13.x it prints an obsolete warning, which is suppressed and is not an error. `Get-VBRUnstructuredBackupCopyJob` (Veeam PowerShell 12.1 and later) also returns object storage backup copy jobs, and `CBackupJob.JobType` cannot separate them (`NasBackupCopy = 13003` only). It is used only when the old cmdlet is absent. Its results are filtered by the source job: a copy's `LinkedJobIds` value equals the `Id` of a job from `Get-VBRUnstructuredBackupJob`, and the copy is kept only when that source's `.GetType().Name` is `VBRNASBackupJob` and dropped when it is `VBRObjectStorageBackupJob`. On the ZBook (13.2.0.193) that is `VHC-NAS-Backup` (`0acc6481-e7f2-47a6-86af-ec3b644d076c`) versus `VHC-OBJ-Backup` (`01ef403b-9d0e-4e7f-94e2-edf70d11b555`). A copy whose source cannot be resolved is kept, with a WARNING naming the job, never silently dropped. `Get-VBRJob`'s `JobType` is not used: it reports both NAS and object storage backups as `NasBackup`. A live VBR 12.x run is still pending lab credentials.
- **Source artifacts consulted:** `README.md`, the companion-monitor spec (since deleted), `CLAUDE.md`, `vHC/HC.sln`, top-level `Functions/` subdirectories, last 30 `git log --oneline` commits.

<!-- TODO: run `Skill('ISA', 'interview me on this file')` to author Principles, refine Vision, and audit Criteria against actual lab runs. -->
