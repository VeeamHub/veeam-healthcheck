# Changelog

All notable changes to Veeam Health Check are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions are four-part
(`Major.Minor.Patch.Revision`) and computed from commit history, not hand-edited; see
[ADR 0031](https://github.com/VeeamHub/veeam-healthcheck/blob/dev/docs/adr/0031-commit-driven-four-part-versioning-with-csproj-floor.md).
Release dates are the GitHub release publish dates (UTC).

Every release is also published on the
[GitHub Releases page](https://github.com/VeeamHub/veeam-healthcheck/releases), which carries the download,
checksums, and scan results.

## [Unreleased]

## [3.2.0] - 2026-12-22

### Added

- KPI cards: both HTML reports open with one row of headline numbers under the page header. VBR shows jobs, protected
  workloads, session success over the report window, repositories and capacity, license use, and the security score
  when compliance data exists. VB365 shows organizations, backup jobs, job-session success, protected users, license
  use and repositories. The VBR license card adds up every license row. The VB365 Repositories card turns red when
  any local repository is out of sync or invalid, the same rows the Local Repositories table highlights. A card with
  no data shows N/A; scrubbed reports show the same numbers and no names.
- `SECURITY.md`: how to report a vulnerability privately, what the tool reads and writes, how releases are
  built, how to verify a download, and the known gaps.
- VBR Locations: collection now reads the geographic Locations defined in Veeam Backup & Replication
  (`Get-VBRLocation`, VBR 12.1 and later) and the managed servers, proxies, scale-out repositories, extents and
  repositories assigned to each, and writes them to `_Locations.csv`. The Managed Servers, Proxies, SOBR, SOBR Extents and
  Repositories tables each get a Location column when at least one of their rows has a location (a proxy with no
  location of its own shows its host's), and a Locations section under Infrastructure lists every location and what is assigned to
  it. Names are anonymized in scrubbed reports. Missing or unreadable location data leaves the column out and never
  stops the report. Read-only.
- Protected Workloads opens with license use by workload: used instances per type and, for VMs, the platform that uses
  them (VMware, Hyper-V, Azure and so on). ([#183](https://github.com/VeeamHub/veeam-healthcheck/issues/183))
- Protected Workloads lists each protected and unprotected workload by name.
  ([#216](https://github.com/VeeamHub/veeam-healthcheck/issues/216))
- Workloads on platforms without a table of their own (cloud VMs, Nutanix AHV, Proxmox) are counted in Protected
  Workloads.

### Changed

- The VB365 HTML report now uses the same layout as the VBR report: sidebar navigation, page header, collapsible
  section cards, the Expand / Collapse All toolbar button and footer. Job Statistics, Processing Statistics and Job
  Sessions start collapsed. PDF and PowerPoint exports open every collapsed card, and the PowerPoint cover reads the
  organization and date from the page header.
- The VBR User Roles table no longer shows a Description column. VBR does not expose a description for role
  assignments, so the column was always blank.
- JSON export: file shares have their own section, `nasWorkloads`, with `FileShareType`, `TotalShareSize`,
  `TotalFilesCount` and `TotalFoldersCount`. They were `NAS-` rows in `protectedWorkloads`, with the size under `Total`
  and the file count under `Protected`.

### Removed

- The release package no longer ships the developer validation harness (`vHC-VbrConfig\Validation`) or the
  module's Pester test files.

### Fixed

- JSON export: the `proxies` section had wrong column names in earlier releases, so most values sat under the name of
  a different field. For example, `Type` held the task count and `Ram` held the proxy type. Every name now matches
  its value. The HTML report was not affected. If you read this section from a script:
  - `Type`, `Tasks`, `Cores`, `Ram` and `TransportMode` keep their names and now hold the right values.
  - `IsOnHost`, `NetBufferSize`, `MaxConcurrentJobs` and `IsHvOffload` never held what they said. Their values are
    now under `FailoverToNetwork`, `CachePath`, `CacheSize` and `IsDisabled`.
  - `ChassisType` is a new name for the value that used to sit under `TransportMode`.
- VBR report sections now follow the sidebar's order, so consecutive navigation links lead to consecutive report sections. ([#185](https://github.com/VeeamHub/veeam-healthcheck/issues/185))
- Job sizes: a restore point with an unresolvable storage record no longer discards the job's readable
  on-disk or source sizes. Each failed storage lookup logs a WARNING naming the job and restore point. ([#199](https://github.com/VeeamHub/veeam-healthcheck/issues/199))
- Job Info now lists plug-in jobs by type, including their target repository and enabled state, so its plug-in count matches Job Summary. ([#241](https://github.com/VeeamHub/veeam-healthcheck/issues/241))
- Remote Auto detection now honors a successful VB365 module probe when dispatching collection. ([#235](https://github.com/VeeamHub/veeam-healthcheck/issues/235))
- Remote Auto detection resolves PowerShell 7 from PATH and checks the local VBR PowerShell requirement when neither module loads, so a missing or outdated PowerShell installation produces the existing version error. ([#236](https://github.com/VeeamHub/veeam-healthcheck/issues/236))
- Job sizes with `VHC_EXPERIMENTS` off: when an estate has a job type that runs the restore-point sweep (Backup
  Copy, NAS, plug-ins), a chain that resolved to a job already matched another way was still left out of that
  job's on-disk and source size, with nothing in the report saying so. It is now counted in the job; it is only
  set aside with `VHC_EXPERIMENTS` on, where Orphaned & Superseded Backups shows it. The console, the Jobs section
  and the JSON export (`UncountedRestorePoints`) now say how many restore-point chains no job counts and their
  source size, or say plainly that this was not evaluated. ([#334](https://github.com/VeeamHub/veeam-healthcheck/issues/334))
- Remote VBR runs: the MFA preflight failed against a Linux VBR appliance with a domain account (`user@domain`),
  logging `NTLM authentication is not supported on Linux`, and the run stopped before collecting anything. The
  preflight now connects with a credential object, the same way collection does. ([#332](https://github.com/VeeamHub/veeam-healthcheck/issues/332))
- NAS jobs: when one NAS listing failed (for example `Unable to get path commander.`), the NAS backup jobs and
  NAS backup copy jobs were both missing from the report and the log showed an ERROR. Each listing now fails on
  its own with a WARNING naming the cmdlet, and the other NAS data is still collected. When only the sizes could
  not be read, every NAS job is still listed with its sizes left empty in `_nasBackup.csv` (the report shows
  them as 0, as it already does for a job whose repository is gone). `Get-VBRNASBackupCopyJob` is still used wherever it
  exists, and its obsolete-cmdlet warning is ignored. Where only `Get-VBRUnstructuredBackupCopyJob` exists (Veeam
  PowerShell 12.1 and later), `_nasBCJ.csv` still counts NAS backup copies only: object storage backup copy jobs are
  left out by the source job's type, and a copy whose source cannot be resolved is kept with a WARNING naming the job.
- Tape Jobs table: on VBR 13.x, a file-to-tape job listed first made Incremental Enabled show a file share path or
  `Veeam.Backup.Core.CBackupJob`, and an object-to-tape job listed first shifted every column and blanked the job names.
  `_TapeJobs.csv` now always has the same columns in the order the report reads them; file-to-tape and object-to-tape
  jobs show a blank Incremental Enabled.
- Job backup data size and source size include restore points for objects removed from the job again (for
  example, a VM taken out of a job whose older restore points are still on disk), as in 3.0.1.193. 3.1.0 left
  them out to list them in the Orphaned & Superseded Backups section, which is hidden by default. That split,
  and the full restore point scan it forced on every run, now happen only when `VHC_EXPERIMENTS` is set.
- Job backup data size counts each backup file once. Jobs that don't use per-machine backup files store many VMs
  in one file, and its size was added once per VM, so those jobs showed far more data on disk than the repository
  holds. With `VHC_EXPERIMENTS`, the Orphaned & Superseded Backups sizes split a shared file across the VMs in it,
  and leave out files a job still uses ([#315](https://github.com/VeeamHub/veeam-healthcheck/issues/315)).
- Importing CSVs with `/import` now produces only the report for the product the files came from. A VB365
  import no longer also writes an empty VBR report, and a VBR import no longer writes a VB365 report.
- A complete VB365 export is no longer reported as missing a critical file (`LocalRepositories.csv`).
- VB365 report: Jobs rows after a job with no organization are no longer dropped, unscheduled jobs get their
  warning shading, the license row renders when 0 licenses are assigned, Controllers rows with a short OS string
  are no longer dropped, repository and object storage free-space shading now applies, and expired
  certificates on the Security table are flagged.
- VB365 report: tooltips on the Organizations and Object Storage tables that were missing are back.
- PowerPoint export now carries every table row and uses the report's visible section headings as slide
  titles.
- `/pdf` no longer crashes the process (exit code 134) when the PDF engine is unavailable, such as off
  Windows.
- A PDF export failure no longer stops the PowerPoint export, and a PowerPoint failure no longer skips
  opening the report. Each failed format is logged as an error, and the HTML report is still reported as
  written.
- A second PDF export in the same session (for example, running two reports from the GUI) no longer hangs
  for five minutes. The PDF engine can only be started once per process, so it is now shared.
- CSV files are no longer left locked after they are read.
- Remote VBR runs now report the configuration database type (MS SQL or PostgreSQL) instead of "Unknown",
  read from the VBR REST API.
- VB365 collection now records the real free-space percentage for local repositories instead of 0.00 %.
- Scrubbed reports now anonymize the CDP proxy cache path.
- Anonymized job session reports (`vHC-AnonymousReport/JobSessionReports/`) no longer show the real job name in their heading. The heading now carries the same token as the file name, per-machine child rows are scrubbed from their real name, and each file goes through the same final scrub pass as the main report.
- Scrubbed reports no longer keep real names that start like a scrub token (for example a job named `Job_Nightly` or a server named `Server_01`). Only tokens the scrubber issued itself pass through unchanged.
- Collection no longer loses `_nasBackup.csv`, `_nasBCJ.csv` or the restore-point sizing sweep when a job or backup references a repository that was deleted ("Unable to find repository id"). The broken object is skipped with a warning and everything else is collected; the skipped objects are listed in `_BrokenRepositoryReferences.csv`. The restore-point sweep also skips any single backup it cannot read (for example an encrypted or plug-in backup) with a warning instead of failing as a whole, `_nasBackup.csv` always carries its size columns, and Job Info shows 0 instead of failing when a CSV lacks them.
- Job Info no longer stops rendering when a NAS backup job has no matching row in `_nasBackup.csv`; the later job sections and the Tape and Entra tables now appear.
- Job Info reads NAS on-disk and source sizes in the machine's own number format, so on a machine that uses a comma for decimals (for example German or French) `256,75` shows as 256.75 GB instead of 25675; a `_nasBackup.csv` with `.` decimals still reads correctly there.
- Sizes and durations read correctly from CSVs collected on a machine that uses a decimal comma (for example German or French), including with `/import` on another machine. Job on-disk sizes, NAS sizes and totals, the security compliance scan duration and VB365 repository free-space highlights no longer come out many times too large or as 0, and Server Sizing warnings (cores, RAM, suggested tasks) are the same as for a decimal-point collection.
- VB365: the license and certificate expiry dates are now collected as `yyyy-MM-dd`, so their highlight no longer depends on the date format of the machine that collected the data or built the report. A date that can't be read is shown without a highlight instead of as expired; CSVs from older builds still parse. ([#318](https://github.com/VeeamHub/veeam-healthcheck/issues/318))
- The NAS table reads the VMC.log line prefix that VBR 12 and 13 write. Before, the share and object storage IDs were
  lost, child shares were never matched to their file server, and the CSV columns came out in a random order.
  ([#112](https://github.com/VeeamHub/veeam-healthcheck/issues/112))
- Object storage sizes and object counts in the NAS table are matched by column name. Earlier releases read them by
  position, so they could show the wrong numbers or drop the whole table.
- NAS sizes under 1 MB are shown in KB correctly. They were bytes labelled as KB.
- The NAS table no longer shows 0 for a share whose last backup was interrupted. VMC.log reports 0 in that case, and counts
  a share again for each backup copy, so sizes and counts now come from each share's last completed backup. A share without
  one says "No completed backup", "No backup found" or "Not reported".
- File shares are listed with their sizes when the backup server is remote or a Linux appliance. VMC.log cannot be read
  there, so only a job total was shown before.
- The NAS job source size is read from the newest completed restore point. It was read from the oldest one.
- The NAS job total shown when no share can be listed adds up source sizes. It was adding up on-disk sizes.
- A platform whose inventory could not be read shows "Not collected" in Protected Workloads, not 0 workloads.
- An agent backup that exposes only restore points no longer drops out of the protected count when another agent backup
  exposes more.
- A VM whose only backup is a backup copy counts as protected.
- "Vi Protected as Physical" matches whole machine names. `XDC011` no longer counts as `DC01`.
- Managed Servers no longer counts the VMs of `esx10` on `esx1`.
- The Protected Workloads card counts a VMware VM and a Hyper-V VM with the same name as two, like the table.
- Every Entra ID tenant and Entra job is listed. Two or more showed as `System.Object[]`.

### Security

- Release zips now carry a signed build-provenance attestation. Verify one with
  `gh attestation verify <zip> --repo VeeamHub/veeam-healthcheck`.
- The HTML report no longer loads the Inter font from Google Fonts, so opening a report makes no network
  request.
- Manual releases can no longer skip the VirusTotal scan, and a scan that is not clean now blocks the release.
- Passwords for remote and credentialed runs (`/remote`, `/host=`, `/savecreds`, `/credfile=`) are no longer
  passed to PowerShell on the command line, where other local processes and process-creation auditing
  (event 4688, Sysmon) could read them. They now reach the collector through its environment, and the
  collector clears them once read. The `-Password` and `-PasswordBase64` script parameters still work for
  manual runs.



- Orphaned & Superseded Backups (experimental): a chain is no longer called Orphaned while a sibling chain under the same parent backup was written within the active-chain window; Superseded groups (removed objects, suppressed matches) still being written are reported as still being written instead of reclaimable; and jobs that mix an explicit VM with a host, folder, tag, cluster or protection-group entry no longer have the VMs inside that container flagged as removed.

## [3.1.0] - 2026-10-16

### Added

- Redesigned GUI, migrated from WPF to Avalonia: new theme, a fixed-size layout with two-column
  cards, a localization pass over the GUI strings, and the console window is hidden on double-click.
  ([#247](https://github.com/VeeamHub/veeam-healthcheck/pull/247))
- New VBR report section, **Orphaned & Superseded Backups**: restore points that do not count toward any
  job's active size, grouped per repository with a job-level rollup and an expandable per-object breakdown
  (HTML and JSON). Fixes [#192](https://github.com/VeeamHub/veeam-healthcheck/issues/192). Gated behind
  the `VHC_EXPERIMENTS` environment variable (set it to `1` or `true`); hidden by default.
- JSON export now includes the `credentials`, `userRoles`, `emailNotification`, and `complianceTable`
  sections that were previously HTML-only, and stamps the `VhcVersion` that produced the file.
  Fixes [#169](https://github.com/VeeamHub/veeam-healthcheck/issues/169).

### Changed

- Moved the runtime from .NET 8 (end of support November 2026) to .NET 10 (LTS). The release is still a
  self-contained single-file executable, so nothing needs installing, and the embedded PowerShell SDK
  moves to 7.6.
- The PowerShell 7 preflight check now stops the run with a clear message when PowerShell 7 is missing
  entirely, and when the installed version is lower than the one the VBR PowerShell module requires (VBR 13.1
  raised it to 7.6). Fixes [#135](https://github.com/VeeamHub/veeam-healthcheck/issues/135) and
  [#186](https://github.com/VeeamHub/veeam-healthcheck/issues/186).
- Release versions are now computed from commit types
  ([ADR 0031](https://github.com/VeeamHub/veeam-healthcheck/blob/dev/docs/adr/0031-commit-driven-four-part-versioning-with-csproj-floor.md),
  [ADR 0032](https://github.com/VeeamHub/veeam-healthcheck/blob/dev/docs/adr/0032-base-tag-is-highest-ga-tag.md)).
- The VBR report's left navigation is now fully localized (group titles and every link, including Cloud
  Connect and Orphaned & Superseded Backups). The French, Japanese, and Chinese labels for these entries are
  machine-translated; please open an issue to request corrections.

### Removed

- Removed the experimental vhc-monitor integration: the `/monitor:*` command-line options and their
  `/help` section. The options are now ignored.
  ([#275](https://github.com/VeeamHub/veeam-healthcheck/pull/275))

### Fixed

- The VBR report's License Summary table no longer clips its right-hand columns (expiration dates, Cloud
  Connect, Auto Update) at 1440px wide; its cell padding and header size are tighter so all 16 columns fit without
  horizontal scrolling.
- The VBR report's Config Database row no longer shows a blank DATABASE TYPE on remote (`/remote /host`) and
  imported runs, where there is no local registry to read. The type now comes from the collected
  `_vbrinfo.csv`, and shows "Unknown" when the collection does not record one.
- VBR report tables with no collected data (SOBR, SOBR extents, capacity and archive tier, standalone
  repositories, object storage, license, managed servers, and every other section table) now show a single
  "No data available" row instead of rendering as a header-only table.
- Orphaned & Superseded Backups no longer labels a backup whose job could not be matched as **Orphaned** when
  something is still writing to it. The whole parent backup is judged on its newest restore point: if any of its
  restore points, across all of its VMs, is less than 35 days old (tunable via `OrphanedActiveChainWindowDays` in `VbrConfig.json`), every row is listed as
  **Unresolved** (not safe to reclaim; check it in the VBR console). A restore point with no usable timestamp is listed as Unresolved, not
  dropped, with Oldest/Newest taken from the dated points only (blank when there are none); a local-time timestamp is
  converted to UTC once, and the report shows the instant that was judged. Unresolved rows are counted in "backups
  flagged" but excluded from the "potentially reclaimable" GB totals, which report them separately as still being
  written. In the JSON output `Category` can now be `Unresolved`, so consumers that sum every row as reclaimable
  should filter on `Category`. Fixes [#221](https://github.com/VeeamHub/veeam-healthcheck/issues/221).
- A renamed job that `Get-VBRJob` does not return (for example a Nutanix AHV job on some VBR 12.3.x servers) is now
  listed under its current name in the session report and Job Session Summary, matching its Jobs entry, instead of
  the name it had when its older sessions ran. Follows
  [#224](https://github.com/VeeamHub/veeam-healthcheck/issues/224).
- Session history, success rate and size data are now collected for jobs that `Get-VBRJob` does not return
  (for example Nutanix AHV jobs on some VBR 12.3.x servers). The session collector previously never queried
  them, so they had no rows in the session report. Job discovery now runs once and is shared by the job
  inventory and the session collector. Fixes [#224](https://github.com/VeeamHub/veeam-healthcheck/issues/224).
- A Backup Copy job that was renamed after it was created no longer loses the sizing of its VM-sourced chains
  (unless another job now carries its old name): the restore-point sweep now attributes them to the job
  through its last backup, so the job's on-disk and source size are no longer understated and the chains are
  no longer listed as Orphaned in Orphaned & Superseded Backups. The job's source size also now includes its
  agent-sourced chains, counting each protected object once. Fixes [#268](https://github.com/VeeamHub/veeam-healthcheck/issues/268).
- The restore-point sweep now resolves a backup chain to its job by the job's Id before falling back to its
  name, so a chain is no longer attributed to the wrong job when a job was renamed and another job now
  carries the old name. An unknown or all-zero Id still falls back to the name, so that case is not yet covered
  when the backup does not record the job's Id. A renamed job's older chain that still records the job's Id is
  now attributed to it (counted, or listed as Superseded when the job already has a current chain) instead of
  being listed as Orphaned.
  Fixes [#270](https://github.com/VeeamHub/veeam-healthcheck/issues/270).
- The internal per-source worker inside a Backup Copy job (named `Parent\Child`) is no longer listed as a
  job of its own: it no longer adds a section to Job Info or a `SimpleBackupCopyParentWorker` count to the
  job summary and missing-jobs check, and its on-disk size is added to the parent Backup Copy job's row so
  no storage figure is lost. The row stays in the collected `_Jobs.csv`.
  Fixes [#225](https://github.com/VeeamHub/veeam-healthcheck/issues/225).
- Scrubbed reports no longer lose their theme when a registered value such as a user named `root` matches a
  CSS or HTML word: the final scrub pass now only replaces values in text and attribute values, and leaves
  the embedded stylesheet and script, tag names and attribute names alone.
  Fixes [#263](https://github.com/VeeamHub/veeam-healthcheck/issues/263).
- PDF and PowerPoint export are no longer skipped silently when scrubbing is on: the GUI disables the PDF
  option with a tooltip explaining why, the CLI warns when `/pdf` or `/pptx` is combined with `/scrub:true`,
  and the log records the skip and each PDF export step.
  Fixes [#261](https://github.com/VeeamHub/veeam-healthcheck/issues/261).
- The GUI now writes the main log file to the chosen output folder instead of the default folder, and a log
  folder that can't be written to no longer causes errors. Fixes [#259](https://github.com/VeeamHub/veeam-healthcheck/issues/259).
- PDF export applies print styles, so the sidebar no longer overlaps content, long tables render in full, and
  columns no longer break mid-word. Fixes [#123](https://github.com/VeeamHub/veeam-healthcheck/issues/123).
- Printing the HTML report from a browser (Ctrl+P) no longer clips wide tables or prints scrollbars; tables
  shrink and wrap to fit the page, and the report always prints in landscape.
  Fixes [#257](https://github.com/VeeamHub/veeam-healthcheck/issues/257).
- Job Session Summary showed every job with 0 sessions and 0 backup size on machines with a day-first date
  locale (for example en-AU or en-GB); session dates are now parsed correctly.
  Fixes [#217](https://github.com/VeeamHub/veeam-healthcheck/issues/217).
- Session statistics are now anchored to the collection start time rather than "now", so they no longer drift
  on long collections. Fixes [#218](https://github.com/VeeamHub/veeam-healthcheck/issues/218).
- Backup Copy per-machine child sessions are rolled up under their parent job instead of appearing under
  "Other Jobs". Fixes [#219](https://github.com/VeeamHub/veeam-healthcheck/issues/219).
- Jobs that `Get-VBRJob` omits (for example Nutanix AHV on VBR 12.3.x) are now discovered, and per-machine
  child jobs resolve to their parent. Fixes [#222](https://github.com/VeeamHub/veeam-healthcheck/issues/222).
- Job sizing no longer reports 0 MB / 0 GB for HPE Morpheus VME, Nutanix AHV, oVirt KVM, Proxmox, public
  cloud jobs, and some Backup Copy jobs; restore points are now matched to jobs in tiers.
- VMware Cloud Director vApp backups no longer show a double-counted Source Size, and rebuilt machines no
  longer leave stale backup chains counted as active. Fixes
  [#197](https://github.com/VeeamHub/veeam-healthcheck/issues/197).
- VBR v13 collection no longer hangs at start when the server certificate has not been accepted
  ([#149](https://github.com/VeeamHub/veeam-healthcheck/issues/149)); the certificate flag is only passed to
  VBR v13 and later, which fixes a regression on v12. MFA checks now time out instead of waiting forever.
- A completed VBR collection is no longer discarded when PowerShell exits with a non-zero code, and an
  orphaned standalone backup (its job was deleted) no longer aborts the Jobs collection.
- VB365 collection reports its real outcome instead of always reporting success, and a missing `VMC.log` no
  longer stops the whole run. NAS collection failures are isolated per stage and logged.
- OS Version is no longer blank for the backup server's own host record on VBR 12.3 and 13.1.
  Fixes [#190](https://github.com/VeeamHub/veeam-healthcheck/issues/190).
- Email Notification table column names now match the Veeam cmdlet output
  ([#176](https://github.com/VeeamHub/veeam-healthcheck/pull/176)).
- HTML markup no longer leaks into JSON export values.
- The GUI now shows an error and re-enables the run button when report generation throws, instead of
  appearing to hang and exiting with code 0.
- The pre-v12 version guard now blocks 3.x and later builds as intended and no longer throws on short or
  non-numeric versions. Fixes [#245](https://github.com/VeeamHub/veeam-healthcheck/issues/245).
- Collection logging is more detailed, and SQL connections use an explicit timeout.
- CLI runs with `/remote`, `/host=`, `/vbr` or `/vb365` but no `/run` now collect and report instead of silently
  exiting with code 0, and `/lite` now renders its report; when no action is selected the tool prints guidance.
  `/help` and `/clearcreds` never imply a run (`/clearcreds` still needs an explicit `/run`).
  Fixes [#226](https://github.com/VeeamHub/veeam-healthcheck/issues/226).
- The VBR report's left navigation now links every top-level section: Server Sizing, SOBR Extent Info,
  Capacity and Archive Tier Configuration, Object Storage Repositories, and a new General Settings group
  (Credentials, User Roles, Email Notification). The Compliance Summary and Compliance Details links are
  hidden when the compliance scan produced no data instead of pointing at a missing section.
  Fixes [#184](https://github.com/VeeamHub/veeam-healthcheck/issues/184).
- VB365 Job Sessions table: the `Avg. Throughput` column now has its own header (the `Log` header was sitting
  over throughput and the log column had none), and scrub mode no longer replaces the throughput value with a
  job placeholder.

### Security

- Scrub mode: the key map file is locked down to the current user, Administrators, and SYSTEM; a final pass
  catches leaked hostnames and private-range IPv4 addresses in scrubbed HTML.
- CSV formula injection is neutralized on the PowerShell export path (including the session report), and
  usernames and hosts are escaped in every PowerShell command builder.
- Scrub mode: the JSON report now gets the same final safety pass as the HTML (registered values and
  private-range IPv4 addresses), so a value the per-field scrub missed, such as a CDP proxy name, no longer
  survives in the JSON.
- Scrub mode: the VB365 report now scrubs the License Contact (a person's name) and the SharePoint Online app
  certificate name, which was left in clear while the Exchange Online one was scrubbed.
- Scrub mode: Microsoft Entra ID tenant names (Entra Backups table, Entra Jobs tables, and the Protected Workloads
  JSON) and the Entra tenant cache repository are now scrubbed at the source. They previously survived in the
  HTML and JSON unless the same value happened to appear in another scrubbed column.
- Updated `System.Security.Cryptography.Xml` and `System.Security.Cryptography.Pkcs` to 10.0.13, which fixes
  five denial-of-service advisories published on 2026-10-13 (GHSA-7hqp-7c5m-4vq6, GHSA-c399-9853-6jmj,
  GHSA-r955-8q5j-3h83, GHSA-846f-f764-76mx, GHSA-2fmv-rv2c-59x7).

## [3.0.1.193] - 2026-06-04

### Added

- Cloud Connect: tenant performance sub-table (max concurrent tasks, bandwidth throttling, max bandwidth).

### Changed

- Report body now follows the sidebar order (Overview, Infrastructure, Cloud Connect, Jobs, Misc), with
  General Settings and Registry Keys moved to the end.
  Fixes [#146](https://github.com/VeeamHub/veeam-healthcheck/issues/146).
- Cloud Connect tenant table: "Throttle Value" and "Throttle Unit" are now "Max Bandwidth" and
  "Bandwidth Unit", and a concurrent-task limit of 0 displays as "Unlimited".

### Fixed

- Protected Workloads counts for VMware and physical workloads.
  Fixes [#125](https://github.com/VeeamHub/veeam-healthcheck/issues/125).
- VBR report is named after the VBR server, not the configuration database host, when the two roles are on
  different machines. Fixes [#158](https://github.com/VeeamHub/veeam-healthcheck/issues/158).
- VB365 Job Statistics, Job Processing, and Sessions tables are expanded.
  Fixes [#49](https://github.com/VeeamHub/veeam-healthcheck/issues/49).
- Job Info subsections can be collapsed independently.
  Fixes [#145](https://github.com/VeeamHub/veeam-healthcheck/issues/145).
- Cloud Connect gateway RAM is shown in GB instead of raw bytes.

## [3.0.1.178] - 2026-06-03

### Added

- Cloud Connect reporting: new tables for failover plans, gateway pools, hardware plans and their
  datastores, replicas, and tenant backup and replication resources, backed by new collection scripts.

### Fixed

- The Cloud Connect navigation entry is hidden when there is no Cloud Connect data.
- Cloud Connect collection scripts no longer contain non-ASCII characters that broke PowerShell 5.1.

## [3.0.1.169] - 2026-05-30

### Added

- Security Compliance table flags rules the report does not recognise (a drift banner and a `NEW` badge), and
  collection emits a catalog of all compliance rule types with their mapping status.
- Description scrubbing covers more tables in scrub mode.

### Changed

- The `/outdir=` argument now takes effect immediately for the output path.

### Fixed

- `Get-NasInfo.ps1` works with the VBR v13 `VMC.log` format. Fixes
  [#112](https://github.com/VeeamHub/veeam-healthcheck/issues/112).
- Compliance labels that Veeam renamed in v13 (from "is X" to "should be X") are mapped again.
- User Roles table handles CSV files that have no Description column.
- Scrub mode no longer fails on lazily-read CSV data.

### Security

- Suppressed a sensitive-information-exposure finding for email notification settings.

## [3.0.1.163] - 2026-05-28

### Added

- Standalone (unmanaged) agents are now covered by session and job reporting.
- `JobId`, `PolicyName`, and `PolicyTag` are emitted in the session CSV and exposed on `CJobSessionInfo` for
  downstream consumers.
- Session collection fast path using `CBackupSession`, with a cmdlet fallback
  ([ADR 0018](https://github.com/VeeamHub/veeam-healthcheck/blob/dev/docs/adr/0018-cbackupsession-fast-path-for-session-collection.md)).

### Changed

- Session report uses GUID-based grouping (`JobId`) to roll up policy child sessions into their parent row.
- Renamed jobs are canonicalised by `JobId`, so session history follows the job rather than the name.
- Per-parent session report files are written separately, and stale files from earlier runs are cleaned up
  automatically.
- `CJobInfoTable` job type resolution matches `CJobSessSummary` (ADR 0020), so the Job Info and Session
  Summary tables show the same job types.
- Agent job `FriendlyType` is resolved for managed and standalone agent rows (`EndpointBackup`,
  `EpAgentBackup`, and `EpAgentPolicy` map to readable names).

### Fixed

- Duplicate and missing rows for policy jobs in the session report; agent job duplicates are dropped, and
  only `ManagedByBackupServer` jobs are deduplicated.
- Agent jobs are counted through the `AgentJobs` collection, which removes double-counting in the Job Session
  Summary totals row.
- Job Summary `missingJobs`: Agent Backup and Agent Standalone are included or excluded according to whether
  the environment has agent jobs.
- `Get-VBR*` cmdlets in `Get-VhcSessionReport` are wrapped in try/catch, so snap-in problems no longer crash
  the report.

### Security

- Scrub mode now redacts the keys of the agent-jobs dictionary (server names) as well as its values.

## [3.0.1.157] - 2026-05-13

### Fixed

- Object Storage Repos collection was silently failing for every run since 3.0.1.131 because the collector
  was missing from the module export list; it is exported now.
- Session collection iterates per job to avoid the Veeam SDK's roughly 600-second SQL command timeout on
  large environments with a remote SQL server.
- A stale-field bug in `CDbAccessor.TestConnection` that logged a misleading "ConnectionString property has
  not been initialized" warning.
- The Object Storage Repos renderer tolerates missing properties.
- `Get-NasInfo.ps1` handles a missing `VMC.log`.
- Veeam Console path detection (used by the MFA check) adds a WMI product probe.

## [3.0.1.148] - 2026-05-11

### Security

- Scrub mode now scrubs email From and To addresses (CWE-359).

## [3.0.1.142] - 2026-05-11

### Added

- Unattended execution path for fleet automation: `/silent` never prompts and fails fast, `/savecreds` seeds
  the DPAPI credential store, and `/credfile=<path>` loads credentials from a JSON file without storing them.
  Granular exit codes: 0 success, 2 credentials missing, 3 authentication failed, 4 MFA detected, 5 host
  unreachable, 6 credential file invalid, 7 product not detected.
- Platform column in the Managed Server and Job Info HTML tables (also in JSON). New PowerShell helper
  `Get-VhciPlatformMap` collects host-to-platform mappings from VBR `PlatformBackupJob` sessions (VBR 12.1+
  only). Canonical platform strings: Proxmox VE, Nutanix AHV, HPE Morpheus VME, SC HyperCore, XCP-ng, Sangfor
  HCI, RHV, Kasten. `CServerCsvInfos` and `CJobCsvInfos` gain an optional `Platform` field, so CSV files
  from earlier versions without the column still load.
- License Summary table shows the "Auto Update" flag.
- Job Session Summary table gains Avg Dedup Ratio and Avg Compress Ratio columns.
- Compliance scan metadata is emitted with the report data.
- Standalone Corruption Guard and Health Check session scripts.

### Changed

- The compliance scan wait ceiling was raised from 45 seconds to 600 seconds for VBR v13, where the Security
  Compliance Analyzer runs asynchronously and can take 4-6 minutes. Previously the compliance CSV was never
  written on real environments.

### Fixed

- Success rate no longer counts retries in totals (re-fix of
  [#108](https://github.com/VeeamHub/veeam-healthcheck/issues/108)).
- Average Change Rate always reported 0 (VBR's `TaskAlgorithm` is "Increment", not "Incremental"), and
  Dedup and Compress ratios were off by a factor of 100.
- `Get-VhciPlatformMap` is exported from the module manifest.
- PowerShell 5.1 compatibility: em dashes and non-ASCII characters were removed from collection scripts.
- Veeam Console path detection (MFA check) probes the Mount Service registry entry.

## [3.0.1.131] - 2026-05-05

### Added

- Executive Dashboard layout for the VBR HTML report: KPI bar, status badges, active sidebar navigation,
  two-column layout, progress bars for storage utilization, infrastructure chips, concurrency heat maps, a
  job schedule heatmap, and a security compliance grid, in the Veeam colour palette.
- Collection of backup accounts and users, user roles, email notification settings, and object storage
  repositories (provider-aware), with new General Settings and Object Storage Repos tables.
- Product type selection.

### Changed

- The HTML report is built with a typed HTML builder (`CSectionTable<T>`); the sections were migrated to a
  section-card pattern.

### Fixed

- MFA check: Veeam Console path is resolved dynamically and derived from `CorePath` for non-C: installs;
  ANSI escape codes are stripped from PowerShell stderr.
- Null reference in the job session summary, and missing compliance tables.
- On-disk totals for non-NAS job types.
- Malware detection handling and logging for VBR compatibility.
- User Roles table handles a missing Description column.
- Malformed HTML, nested tables, and collapsible sections in several report sections.

## [3.0.1.118] - 2026-04-01

### Fixed

- Success rate formula no longer double-counts retries
  ([#108](https://github.com/VeeamHub/veeam-healthcheck/issues/108)).
- Dead debug variable with a sign error in the `CDataFormer` session filter
  ([#113](https://github.com/VeeamHub/veeam-healthcheck/issues/113)).
- Backup server info falls back to `Get-VBRBackupServerInfo` when the registry read fails for non-admin users
  ([#114](https://github.com/VeeamHub/veeam-healthcheck/issues/114)).
- PDF export: balanced margins, print styles for table overflow, and conversion on a dedicated STA thread
  with a 5-minute timeout so the UI no longer hangs
  ([#32](https://github.com/VeeamHub/veeam-healthcheck/issues/32),
  [#123](https://github.com/VeeamHub/veeam-healthcheck/issues/123)).
- Hotfix detector: `serverlist.txt` working directory and a file-exists check before reading.

## [3.0.1.110] - 2026-03-25

### Changed

- Collection process execution now times out after 7 days instead of waiting indefinitely.

### Fixed

- Division by zero when calculating average change rate.

## [3.0.1.103] - 2026-03-21

### Fixed

- Startup hang: PowerShell modules are unblocked and run with `ExecutionPolicy Bypass`.
- Stdout/stderr deadlock in `PSInvoker`, and earlier startup logging was added.

## [3.0.1.101] - 2026-03-18

### Added

- `/outdir=` parameter redirects all output (CSVs, reports, and logs) to a custom path.
- Collection manifest ([ADR 0007](https://github.com/VeeamHub/veeam-healthcheck/blob/dev/docs/adr/0007-collection-manifest-for-error-surfacing.md)): the
  GUI shows a warning dialog and the CLI prints console warnings when a collector fails.
- Security assessment report.

### Changed

- The VBR collector was decomposed into the modular `vHC-VbrConfig` PowerShell module.
- Missing data in CSV parsers now yields empty sets instead of `null`, and CSV files are read with CsvHelper
  rather than splitting on commas.

### Fixed

- VB365 localization resource.
- Report links to the output directory are HTML-encoded and use `file:///` URIs.

## Older releases

Releases before 3.0.1.101 (2026-03) are not itemised above; see the
[GitHub Releases page](https://github.com/VeeamHub/veeam-healthcheck/releases) for those, including 2.0.x,
3.0.0.x, and 3.0.1.46 to 3.0.1.95. The entries below are the original change notes for 1.0.0.920 through
1.0.3.718, kept as written (only the heading and list markup were normalised for Markdown).

### 1.0.3.718

- Fixed issue where program would crash and not create report
- Job Session Summary Table:
    - Added Fails & Retries to Job Session Summary Table
    - Fixed TOTALS line of Jobs
    - Fixed layout
    - Fixed values out of alignment
- Job Info Table:
    - Added TOTAL line & summed up job sizes
    - Fixed layout

### 1.0.3.683

- Fixed issue with PS Collection script.

### 1.0.3.681

- Fixed issue where some columns were swapped
- Fixed issue where unused jobs were incorrectly reported
- Updated VB365 collection script
- Added Various bug fixes, refactors, and unit testing

### 1.0.3.520

- Fixed major crash issues with v11 & v12 both.

### 1.0.3.512

- Fixed issue where Registry Keys were not visible if they were type multi-string.
- Fixed issue where program would produce mostly empty report on v12
    - Added extra logging to PS Scripts for future cases

### 1.0.3.462

- Updated VB365 Script
    - Fixed issue with data collection

### 1.0.3.459

- added error handling to fix a bug/crash

### 1.0.3.434

- Fixed typo in nav table
- Fixed issue where autogate would show TRUE and gateway will still be shown
- Added logic to support gateway pools
- Added logic to prevent crash on log parser
- Added logic to fix success rate going above 100%
- Updated proxy sizing calculations to match BP
- various refactors

### 1.0.3.406

- Updated VB365 collection script
- Fixed issue with Job Concurrency table
- Updated VBR collection script for v12 compatibility
    - Method change broke collection of protected workloads
- Fixed discrepency between Protected Workloads table + Managed Server table

### 1.0.3.392

- Fixed issue with HotFix Detector

### 1.0.3.390

- various bug fixes, refactors and logging changes

### 1.0.3.340

v12 updates

- Proxy & Repository Sizing adjust to new v12 recommendations
- Postgres compatibility
- /lite CLI function: Skips output of individual job reports which can slow down overall report. Default is to collect the reports
- Assorted bug fixes

### 1.2.2.934

- Disabled ability to change output. Will enable when breaking issues are resolved.

### 1.0.2.867

- Updaded collection script for VB365

### 1.0.2.866

- fixed issue where anonymized report contained inconsidtent item replacement

### 1.0.2.863

- Updated dependency to resolve vulnerability: Microsoft Security Advisory CVE 2022-41064

### 1.0.2.862

- Added Error handling to prevent crashes in the event some CSV files are not generated

### 1.0.2.859

- Modified GUI text
- Modified ReadME

### 1.0.2.847

- Security:
    - Removed deprecated/unused dependencies
- Updated Hotfix Detector (/Tools/Hotfixdetector.zip)

### 1.0.2.833

- Fixed broken Job Wait calculation. This could cause the program to hang or crash
- Fixed issue where custom path would cause program to hang
- Added error handling + logging

### 1.0.2.811

- Fixed performance issue with data collection
- Added Hyper-V to protected workloads counter

### 1.0.2.793

- Performance tweaks
- multiple reports of "hangs" should be addressed.
- Fixed "Waits" columns to populate correctly again.

### 1.0.2.748

- CLI enhancement
- variable date ranges (7/30/90)
- improved anonymizations
- various issue/bug fixes

### 1.0.2.676

- Fixed minor bug with column alignment

### 1.0.2.675

- VB365 HealthCheck
    - Scripts added to create Health Check Report for VB365.
- Software detection
    - Software detects B&R or VB365 and creates report for detected software.
- Localization
    - Translating 'vhcres.txt' or 'vb365_vhcres.txt' and adding locale (i.e. vhcres.FR-FR.txt), program can be rebuilt and detect system locale to display GUI and Report in desired language.
- CLI
    - .\VeeamHealthCheck.exe help to see menu

### 1.0.1.1273

- Fixed Issues:
    - [#3](https://github.com/VeeamHub/veeam-healthcheck/issues/3)
    - [#4](https://github.com/VeeamHub/veeam-healthcheck/issues/4)
    - [#5](https://github.com/VeeamHub/veeam-healthcheck/issues/5)
- Fixed math where Job Sessions' success rate could be greater than 100%.

### 1.0.1.1272

- Fixed a bug where capacity tier NAME would show under TYPE. Issue also caused inconsistency with SOBR details.

### 1.0.1.1251

- redesigned UI
    - updated colors
    - collapsible sections
    - expand/collapse all button
- redirected output for HTML reports:
    - default = C:\temp\vHC\Original\
    - scrubbed = C:\temp\vHC\Anonymous
    - optional custom output for report
- added detected VM count (VMware)
    - compares VM count to VMs in backups to look for missing protection
- added detection of physical computers in Protection Groups
    - compares to backups to find if any computers do not have a backup
- + config backup last status

### 1.0.0.938

- fixed out-of-order columns in jobsession reports
- added GUI link to sensitive data kb
- added back-port to v10; partially tested
- fixed issue with registry key detection
- fixed issue with HTML report links

### 1.0.0.929

- fixed issue with missing data when scrub option is enabled

### 1.0.0.925

- fixed issue with config backup reporting

### 1.0.0.924

- PS windows are hidden to make the program look cleaner
- Removed some "TBD" data from report
- Removed SqlSecurePassword from detected registry keys
- adjusted GUI formatting and text

### 1.0.0.920

- Suppressed errors caused by certain job types that were not configured in an environment.

[Unreleased]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.2.0.352...dev
[3.2.0]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.1.0.279...v3.2.0.352
[3.1.0]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.193...v3.1.0.279
[3.0.1.193]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.178...v3.0.1.193
[3.0.1.178]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.169...v3.0.1.178
[3.0.1.169]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.163...v3.0.1.169
[3.0.1.163]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.157...v3.0.1.163
[3.0.1.157]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.148...v3.0.1.157
[3.0.1.148]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.142...v3.0.1.148
[3.0.1.142]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.131...v3.0.1.142
[3.0.1.131]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.118...v3.0.1.131
[3.0.1.118]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.110...v3.0.1.118
[3.0.1.110]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.103...v3.0.1.110
[3.0.1.103]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.101...v3.0.1.103
[3.0.1.101]: https://github.com/VeeamHub/veeam-healthcheck/compare/v3.0.1.95...v3.0.1.101
