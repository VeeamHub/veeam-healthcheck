# FAQ

Answers to errors and questions that come up when running Veeam Health Check. For setup problems, start with [Troubleshooting](getting-started.md#troubleshooting).

## Should I run Health Check on the backup server or on a console machine?

Either works, for both Veeam Backup & Replication (VBR) and Veeam Backup for Microsoft 365 (VB365).

| Where you run it | What it needs | How to start it |
|---|---|---|
| The VBR or VB365 server itself | Nothing extra; the Console and its PowerShell module are already there | `VeeamHealthCheck.exe /run`, or the GUI. The product is found from its running service |
| A Windows machine with only the Console installed | The VBR Console or VB365 Console at the server's exact build, and an account without MFA | `VeeamHealthCheck.exe /run /host=<server> /vbr` (or `/vb365`). You are prompted for credentials |

**Why the Console matters**

Health Check collects through Veeam's PowerShell module (`Veeam.Backup.PowerShell` for VBR, `Veeam.Archiver.PowerShell` for VB365), always loaded from the machine it runs on. The module comes with the Console, so a machine without one cannot collect.

**Which to choose**

- The backup server gives the fullest report: a console-machine run skips the steps that read the server's own disk (see [remote runs](#can-i-run-health-check-against-a-remote-or-linux-vsa-backup-server)).
- A console machine is the only option for a Linux-based Veeam Software Appliance, and avoids logging in to the server.
- On a console machine, auto-detect finds no running Veeam service, so pass `/host=` and `/vbr` or `/vb365`.

## PowerShell module requires update to match server version

**Symptom**

The run stops during collection with:

```
Write-Error: Cannot connect to backup server because local PowerShell module requires update to match server version.
ERROR  Script execution has failed. Exiting program. See log for details:
       C:\temp\vHC\Original\Log\Job.HealthCheck_<timestamp>.log
```

**Cause**

This message comes from Veeam's `Connect-VBRServer` cmdlet, not from Health Check. Health Check always loads the `Veeam.Backup.PowerShell` module from the machine it runs on, and that module ships with the Veeam Backup & Replication Console. When the console on that machine is an older build than the backup server, the module refuses to connect.

This happens with remote runs too: `/remote /host=<server>` only changes which server Health Check connects to, not which module it loads. A common trigger is a backup server patched to a newer cumulative patch while the console on the jump box was not.

**Fix**

Do one of these, then run Health Check again:

1. Upgrade the Veeam Backup & Replication Console on the machine running Health Check to the server's exact build, patches and hotfixes included.
2. Run Health Check on the backup server itself.

**Check the versions**

On the machine running Health Check:

```powershell
Get-Module Veeam.Backup.PowerShell -ListAvailable | Select-Object Version
```

Compare it with the server build shown in the console under **Help > About** while connected to the backup server. The two must match.

## Why does the run hang or never finish?

**Symptom**

The progress bar or console stops moving, no report appears, or the run ends with a timeout error.

**Cause**

Open the newest `Job.HealthCheck_<timestamp>_.log` and `CollectorVeeamConfigScript.log` in `C:\temp\vHC\Original\Log` (or `<outdir>\Original\Log`), find the last line, and match it:

| What you see | Cause | Fix |
|---|---|---|
| Last line is `Running local MFA check ... Connect-VBRServer -Server localhost` on VBR v13 | The VBR server certificate was never accepted, so `Connect-VBRServer` waits for an answer nobody can give | Upgrade to 3.1.0 or later. It passes `-ForceAcceptTlsCertificate` (v13 only) and gives up after 90 seconds with a clear error. On an older build, run the two commands below once and accept the certificate |
| `Script execution timeout after 5 minutes` | Some builds before 3.0.1.110 (reported on 3.0.1.103) killed the collection script after 5 minutes | Upgrade to 3.0.1.110 or later. The limit is now a fixed 7 days |
| Last line is `Fetching all backup sessions for the last 7 days...` or a NAS session step, PowerShell uses several GB of memory, and the backup server has a large session history | Builds before 3.0.1.101 loaded the whole session table from the database, once per NAS job. One report took 9 hours 40 minutes for 42,409 sessions | Upgrade to 3.0.1.101 or later |
| Collection finished (`CollectionManifest.csv` exists) but the run stops with no report | A non-zero PowerShell exit code was treated as fatal, for example when the environment has orphaned standalone agent backups | Upgrade to 3.1.0 or later. A completed collection is kept |
| `/remote /host=<server>` exits at once with code 0 and no report | No `/run` was given, so nothing was selected to run | Upgrade to 3.1.0 or later, where these flags imply `/run`. On an older build, add `/run` |
| Stuck after the HTML report was written, with `/pdf` on a machine that has both VBR and VB365 | PDF conversion deadlocked | Upgrade to 3.0.1.118 or later. The GUI also disables the PDF option on such a machine |
| A second PDF export in one GUI session waits 5 minutes | The PDF engine can only be started once per process | Fixed on the `dev` branch after 3.1.0; it ships in the next release |
| The console title starts with `Select` | Clicking inside the console window pauses the program | Press Enter in the console |

For the certificate case, run this in PowerShell 7 on the machine, then accept the certificate when asked:

```powershell
Import-Module Veeam.Backup.PowerShell
Connect-VBRServer -Server localhost
```

**Slow, not stuck**

- On VBR v13 the security compliance scan can take 4 to 6 minutes. Collection waits up to 600 seconds for it, and `CollectorVeeamConfigScript.log` gets a `[SecurityCompliance] Scan in progress...` line every 15 seconds while it waits.
- **Rescan Hosts** in the GUI adds several minutes ([Getting Started](getting-started.md#gui-options)).

If none of these match, open an issue at <https://github.com/VeeamHub/veeam-healthcheck/issues> with the Health Check version, the VBR version and the last 20 lines of the log.

## Why do the report numbers look wrong?

**Symptom**

Job success rate above 100%, Protected Workloads at 0 or far below the real count, license used not matching protected workloads, job on-disk size 0, or sizes many times too large.

**Cause and fix**

| What you see | Cause | Fix |
|---|---|---|
| Success rate above 100% (for example 318 sessions, 18 failed, 60 retries gave 113%) | Retries were added to the successful sessions | Upgrade to 3.0.1.142 or later |
| Protected Workloads shows 0, or a handful of VMware VMs out of thousands | The protected lookup over-matched or under-matched VMs on large or multi-vCenter inventories | Upgrade to 3.0.1.193 or later |
| On-disk size is 0 for every job except NAS | Only NAS jobs had their on-disk size filled in | Upgrade to 3.0.1.131 or later |
| Source Size never changes | It was read from a cached value in VBR. It is now the sum of the newest restore point of each object | Upgrade to 3.0.1.89 or later |
| Job Session Summary shows 0 sessions for every job on a machine with a day-first date format such as en-GB or en-AU | Session dates were read in the wrong order | Upgrade to 3.1.0 or later |
| Sizes and durations come out many times too large, or as 0, when the data was collected on a machine that writes a decimal comma (German, French), including with `/import` on another machine | The CSV numbers were read with the wrong decimal separator | Fixed on the `dev` branch after 3.1.0; it ships in the next release |

**License used and Protected Workloads do not match**

This is not a counting bug. The two numbers come from different places:

- The License Summary shows what `Get-VBRInstalledLicense` returns, unchanged (`Get-VhcLicense.ps1`).
- Protected Workloads is Health Check's own count. For VMware and Hyper-V it compares the live inventory with the names on the newest restore points, and it also covers physical machines, NAS and Entra. "Vi" means VMware only.

The Protected Workloads count is meant to show unprotected workloads, not license use. After 3.2.0 (on the `dev` branch, ships in the next release) the section also shows which workload types and platforms use the license, and counts protected workloads on other platforms such as Nutanix AHV and cloud VMs. See <https://github.com/VeeamHub/veeam-healthcheck/issues/183>.

## Which PowerShell version do I need?

**Symptom**

The run stops with a message about PowerShell, exits with code 8 under `/silent`, or the log shows:

```
Import-Module: The version of PowerShell on this computer is '7.4.6'. The module '...\Veeam.Backup.PowerShell.psd1' requires a minimum PowerShell version of '7.6' to run.
```

**Cause**

Health Check picks the PowerShell from the Veeam Backup & Replication Console installed on the machine it runs on, even for `/remote` runs:

| Console version on this machine | PowerShell used |
|---|---|
| VBR v12.3 | Windows PowerShell 5.1 |
| VBR v13 | PowerShell 7 (`pwsh.exe`), at least the version the local `Veeam.Backup.PowerShell` module asks for. VBR 13.1 raised it to 7.6 |

From 3.1.0 the run checks this before collecting and stops with the required and installed versions, for example `requires PowerShell 7.6 or higher, but this computer has PowerShell 7.4.6 installed`. Builds before 3.1.0 did not compare the versions, so an older 7.x failed later inside `TestMfa.ps1` with the error above. Builds before 3.1.0 could also pick PowerShell 5.1 for a remote VBR v13 target when no local VBR service was running.

**Fix**

Install the current PowerShell 7 from <https://aka.ms/powershell-release?tag=stable>, then run Health Check again.

**Check the versions**

```powershell
pwsh -NoProfile -Command '$PSVersionTable.PSVersion'
(Import-PowerShellDataFile 'C:\Program Files\Veeam\Backup and Replication\Console\Veeam.Backup.PowerShell\Veeam.Backup.PowerShell.psd1').PowerShellVersion
```

The first number must be at least the second. Change the path if the Console is installed elsewhere.

**Known issue**

On a remote run with no `/vbr` or `/vb365` flag and no local Veeam product, a missing or too old PowerShell 7 shows `Unable to connect to <host> as either VBR or VB365`, which points at the wrong place. Install or upgrade PowerShell 7 and add `/vbr` (or `/vb365`) so the PowerShell check runs and names the real problem. Tracked at <https://github.com/VeeamHub/veeam-healthcheck/issues/236>.

## Can I run Health Check against a remote or Linux (VSA) backup server?

**Symptom**

You want to collect from a backup server without logging in to it, or the backup server is a Linux-based Veeam Software Appliance, where Health Check cannot be installed.

**Cause**

Health Check runs on Windows only. It always starts PowerShell and the `Veeam.Backup.PowerShell` module on the machine it runs on, and `/host=` only changes which server the module connects to.

**Fix**

On a Windows machine with the VBR Console installed:

```powershell
VeeamHealthCheck.exe /run /host=<server> /vbr
```

- Use `/vb365` for a VB365 server, or both flags for a server that runs both.
- Remote runs need credentials, so you are prompted for them. Use an account without MFA (see [MFA](#why-does-health-check-fail-with-an-mfa-enabled-account)). For unattended runs see [Remote Execution](getting-started.md#remote-execution).
- The Console on this machine must match the server's build ([PowerShell module mismatch](#powershell-module-requires-update-to-match-server-version)) and the PowerShell rules above apply ([PowerShell version](#which-powershell-version-do-i-need)).
- `/host=` with the name of the machine you are on runs locally with Windows authentication.
- Remote runs skip the steps that read the backup server's own disk: NAS info collection (file shares that have a backup are still listed, from their backups), the VMC log reader, registry and database queries. The Registry Keys table says `Registry key collection not supported in remote execution mode`.

**Known issue**

With no `/vbr` or `/vb365` flag and no Veeam product on the local machine, Health Check probes the local PowerShell modules to guess the product. If that guess is VB365, collection never starts and nothing is logged. Pass `/vb365` explicitly. Tracked at <https://github.com/VeeamHub/veeam-healthcheck/issues/235>.

A remote run against a v13 appliance hung in builds before 3.0.0.414.

## Why do I see SQL login errors, and what database permissions are needed?

**Symptom**

The log has one of these lines:

```
Sql Test Connection Failed: <message>
SQL connection pre-flight failed. If subsequent queries log 'Login failed', the user running vHC needs db_datareader on the Veeam config database, or vHC should be run under the VBR service account.
```

**Cause**

On a local run against an MS SQL configuration database, Health Check connects to the database with the Windows account that runs it (integrated authentication, 15 second connect timeout) to read the SQL Server edition, version, CPU cores and RAM. The account has no login there, for example on a backup server that is not domain joined and uses a domain SQL server.

These queries are optional. A failure is logged and the run carries on. PostgreSQL configuration databases skip the step (`SQL queries skipped (PostgreSQL backend)`), and so do `/remote` runs, so neither needs a database account.

**Fix**

Do one of these:

1. Grant the account that runs Health Check `db_datareader` on the Veeam configuration database.
2. Run Health Check under the VBR service account.
3. Ignore the lines. Only the database edition, version, cores and RAM are missing.

If the report is also missing most of its sections, the SQL error is a side effect. Look in the log for a PowerShell error such as `Failed to load license from backup service`, and check that you can run VBR commands in the Console's PowerShell window.

## Why is the VB365 report blank or incomplete?

**Symptom**

The VB365 report has empty sections, or the Job Statistics, Processing Statistics and Job Sessions tables do not expand.

**Cause and fix**

| What you see | Cause | Fix |
|---|---|---|
| Job Statistics, Processing Statistics and Job Sessions will not expand | A bug in how the report rendered those tables | Upgrade to 3.0.1.193 or later |
| Run against a remote VB365 server with no `/vb365` flag finishes with no VB365 data | Collection never starts when auto-detection resolves the target as VB365 | Pass `/vb365`. Known issue: <https://github.com/VeeamHub/veeam-healthcheck/issues/235> |
| Global configuration, organization, proxies, jobs and job sessions are empty on VB365 v8.1 | No cause found yet | Known issue: <https://github.com/VeeamHub/veeam-healthcheck/issues/48> |

Before 3.1.0 a failed VB365 collection could still report success. The VB365 collector writes its log to `CollectorMain.log` in `<outdir>\Original\VB365`; read it for the real error.

## Why is there no PDF or PowerPoint file?

**Symptom**

Only the HTML (and JSON) report is in the output folder, the **Export PDF** option is greyed out, or the PDF is unreadable.

**Cause and fix**

| What you see | Cause | Fix |
|---|---|---|
| No PDF or PowerPoint, and the run used scrubbing | PDF and PowerPoint are only made from the original report, never from the scrubbed one. The GUI ticks scrubbing by default and disables **Export PDF**. The CLI warns `/pdf is ignored: PDF export is not available for scrubbed reports (/scrub:true)` | Untick scrubbing in the GUI, or run with `/scrub:false /pdf /pptx`. Builds before 3.1.0 skipped the export without saying so |
| No PowerPoint from the GUI | The GUI has no PowerPoint option | Use the CLI: `VeeamHealthCheck.exe /run /pptx` |
| **Export PDF** is greyed out and scrubbing is off | VB365 and VBR are both detected on this machine, and the GUI turns the option off by design | The CLI `/pdf` flag is not blocked. PDF hangs on such machines were reported before 3.0.1.118 |
| The log has `Failed to export PDF` or `Failed to export PowerPoint` | The export threw an error. The HTML report is still written | Read the error lines above it in the log |
| PDF tables are cut off, the sidebar overlaps the text, or the header is garbled | The report's print styles were not applied to the PDF | Upgrade to 3.1.0 or later |
| Run hangs while exporting the PDF | See [the run hangs](#why-does-the-run-hang-or-never-finish) | Upgrade to 3.0.1.118 or later |

PDF and PowerPoint files are written next to the HTML report ([where output goes](#where-do-the-report-logs-and-csv-files-go)).

## How do I anonymize a report before sharing it?

**Symptom**

You need to send a report outside your organization without server names, job names, IP addresses and similar details.

**Cause**

A report holds the real names unless scrubbing is on. The GUI ticks **Remove sensitive data types from report** by default. The CLI does not scrub unless you pass `/scrub:true`.

**Fix**

Run with scrubbing on and share only the files in `<outdir>\vHC-AnonymousReport`:

```powershell
VeeamHealthCheck.exe /run /scrub:true
```

**What scrubbing covers**

- Job, media pool, repository, server, path, VM, scale-out repository, tenant and location names are replaced with generated tokens, plus email addresses, descriptions, Entra tenant names and the VB365 license contact (all in 3.1.0).
- A final pass over the HTML and JSON replaces any registered real value that still appears in the text, and every private-range IPv4 address (`10.x`, `172.16` to `172.31`, `192.168`, `169.254`, `127.x`).

**What it does not cover**

- The final pass does not match public IPv4 addresses by pattern, because they look like product versions such as `13.0.2.29`. A public address is only replaced if the scrubber registered it from a field it handles.
- The `Original` folder is never scrubbed. It holds the raw CSVs and the logs, and the key files `vHC_KeyFile.xml` and `vHC_KeyFile.json` that map each token back to the real name. Do not share any of it.
- In 3.1.0, the per-job pages in `vHC-AnonymousReport\JobSessionReports` show the real job name in their heading. This is fixed on the `dev` branch and ships in the next release; until then leave that folder out.
- PDF and PowerPoint are not produced for a scrubbed report ([why](#why-is-there-no-pdf-or-powerpoint-file)).

**Check**

Search the files in `vHC-AnonymousReport` for your server names, domain and customer names before you send them.

## Where do the report, logs and CSV files go?

**Symptom**

You cannot find the report or the log, or the run fails with `Access to the path 'C:\temp\vHC\Original\vHC_KeyFile.xml' is denied` after you chose another folder.

**Cause**

Everything is written under one output folder. The default is `C:\temp\vHC`.

| What | Where |
|---|---|
| Report, not scrubbed | `<outdir>\vHC-Report\Veeam Health Check Report_VBR_<server>_<yyyy.MM.dd.HHmmss>.html`, with a `.json` of the same name |
| Report, scrubbed | `<outdir>\vHC-AnonymousReport\Veeam Health Check Report_VBR_<id>_<yyyy.MM.dd.HHmmss>.html` |
| Per-job session reports | `JobSessionReports` inside the report folder |
| Collected CSV files | `<outdir>\Original\VBR\<server>\<timestamp>` (VB365: `<outdir>\Original\VB365`) |
| Logs | `<outdir>\Original\Log`: `Job.HealthCheck_<date>_<time>_.log` and `CollectorVeeamConfigScript.log` (VB365: `CollectorMain.log` in `<outdir>\Original\VB365`) |
| Scrub key files | `<outdir>\Original\vHC_KeyFile.xml` and `vHC_KeyFile.json` |

VB365 reports use `_VB365_` in the file name instead of `_VBR_`.

**Fix**

Set the folder in the GUI (**Output path**) or on the CLI with an equals sign:

```powershell
VeeamHealthCheck.exe /run /outdir=D:\Reports
```

The account running Health Check needs write access to that folder. Before 3.0.1.169, `/outdir` was ignored for the log and the key file, which still went to `C:\temp\vHC\Original`. Before 3.1.0, the GUI wrote its main log there too, so a user without write access to `C:\temp\vHC` got no main log.

## Why does Health Check fail with an MFA-enabled account?

**Symptom**

The run stops during the MFA check with:

```
Unable to connect to VBR because the current account is MFA-enabled. Please run Veeam Health Check from Command Prompt or PowerShell using a non-MFA-enabled account, or provide alternate credentials in the app.
```

The log shows `Connect-VBRServer : Unable to connect to the server with MFA-enabled user account`. With `/silent` the exit code is 4.

**Cause**

Veeam's PowerShell does not support MFA-enabled accounts; Veeam documents that PowerShell must run under an account with MFA disabled. Health Check connects through that PowerShell, so it cannot use such an account.

**Fix**

Run Health Check as a Windows account that has the Backup Administrator role and no MFA. For a remote run, enter the credentials of such an account when prompted, or add `/clearcreds` to the `/run` to replace saved ones.

If the MFA check instead fails because it cannot find the VBR Console, and VBR is installed outside `C:\Program Files`, upgrade to 3.0.1.131 or later. Builds before that looked for the Console only under the default path; 3.0.1.142 and 3.0.1.157 widened the lookup.

## Why are my hardened repositories not shown as immutable?

**Symptom**

In the SOBR Extent Details table, Linux Hardened extents show **Use Immutability** as false, or a SOBR shows **CapTier Immutable** as false although the extents are immutable.

**Cause**

- On VBR v13 the `IsImmutabilitySupported` property no longer exists on repository objects, so a collector that read it directly got nothing for SOBR performance extents. The collector now calls `GetImmutabilitySettings().IsEnabled`. This is fixed in 3.0.1.101 and later.
- **CapTier Immutable** and **Immutable Period** describe the capacity tier only. They show false when the SOBR has no capacity tier or its capacity tier is not immutable, whatever the performance extents do.

**Fix**

Upgrade to 3.0.1.101 or later. To check what VBR reports for an extent:

```powershell
Get-VBRBackupRepository -ScaleOut | ForEach-Object { Get-VBRRepositoryExtent -Repository $_ } | Select-Object @{n='Extent'; e={$_.Repository.Name}}, @{n='Immutable'; e={$_.Repository.GetImmutabilitySettings().IsEnabled}}
```
