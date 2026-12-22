## Changelog

### Fixed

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

### Changed

- JSON export: file shares have their own section, `nasWorkloads`, with `FileShareType`, `TotalShareSize`,
  `TotalFilesCount` and `TotalFoldersCount`. They were `NAS-` rows in `protectedWorkloads`, with the size under `Total`
  and the file count under `Protected`.

## Criteria

- [x] **ISC-112.1**: `Get-NasInfo.ps1` strips the whole VMC.log line prefix, both `[time]    <22>    Info (3)    ` and `[time]    <22> [0005]    Info (3)    `, so every CSV header is a VMC.log key name.
- [x] **ISC-112.2**: A child share is exported with the `BackupMode` and `CacheRepository` of the file server its `ParentServerID` names.
- [x] **ISC-112.3**: The three NAS CSVs list columns in the order they are first seen, never in a random order, and a column that only some rows have is still exported.
- [x] **ISC-112.4**: The object storage row shows the size and object count of its own columns, whatever their order.
- [x] **ISC-112.5**: **Anti:** A share with a size is never left out of the NAS table because its file server is unknown, and one blank or unreadable count never hides the other rows.
- [x] **ISC-112.6**: A NAS size under 1 MB is shown as bytes / 1024 with the KB label.
- [x] **ISC-112.7**: A NAS section with lines whose prefix is not recognised logs one WARNING in `CollectorNasInfo.log`, and every row is still exported.
- [x] **ISC-112.8**: The NAS job total is the sum of `SourceGB`: 2560.00 GB for the golden CSVs. A blank `SourceGB` is called not reported; `OnDiskGB` never stands in for it.
- [x] **ISC-112.9**: The JSON export lists file shares in a `nasWorkloads` section whose headers name the values under them, and `protectedWorkloads` has no `NAS-` rows.
- [x] **ISC-112.10**: `_NasShareStats.csv` has one row per share or bucket with the size and counts of its newest complete restore point, whatever order Veeam returns the points in, and a share that also has a backup copy is listed once.
- [x] **ISC-112.11**: **Anti:** The NAS table never shows 0 for a share only because VMC.log says 0: it shows the last completed backup, or why there is no number.
- [x] **ISC-112.12**: Without VMC.log (remote backup server or appliance) the NAS table lists the shares that have a backup, and says that shares without one are not listed. With no readable backup it shows the job total. A size from a session that skipped files reads "At least", and the table says so when some backups could not be read.
- [x] **ISC-112.13**: Losing one of a share's two sizes keeps the other, and a size that could not be read is blank in `_nasBackup.csv`, never 0.

## Test Strategy

| ISC-112.1 | unit | `Get-NasInfo.Tests.ps1`: both prefix formats | IDs exported under their own names | Pester |
| ISC-112.2 | unit | same file: child share with a known file server | server fields on the child row | Pester |
| ISC-112.3 | unit | same file: first row has fewer columns than a later one | all columns, log order | Pester |
| ISC-112.4 | unit | `NasSourceInfoTests`: shuffled object columns, and a CSV written by an earlier release | exact size and count | xUnit |
| ISC-112.5 | unit | `NasSourceInfoTests`: share with a blank `BackupMode`; share with a blank count | all rows present | xUnit |
| ISC-112.6 | unit | `NasSourceInfoTests`: 8600 bytes | 8.40 KB | xUnit |
| ISC-112.7 | unit | `Get-NasInfo.Tests.ps1`: two unknown prefixes | exactly one WARNING, no ERROR, all rows exported | Pester |
| ISC-112.1 | live | collector and report on a Windows lab host with NAS and object storage jobs | table equals VMC.log | live run |
| ISC-112.8 | unit | `JobInfoNasSizeTests`: golden CSVs, one blank and all blank `SourceGB` | 2560.00 GB; partly and not reported | xUnit |
| ISC-112.9 | unit | same file: full report JSON, plain and scrubbed | section headers and rows match | xUnit |
| ISC-112.10 | unit | `Get-VhciNasJob.Tests.ps1`: oldest first with a newer incomplete point; backup plus copy | newest complete point; one row | Pester |
| ISC-112.11 | unit | `NasSourceInfoTests`: VMC.log 0 with and without a completed backup | real size, or the reason | xUnit |
| ISC-112.11 | live | report on a Windows lab host where the last backup of four shares was interrupted | sizes equal the last completed restore points | live run |
| ISC-112.12 | unit | `NasSourceInfoTests`: no VMC.log CSVs | shares listed; empty when nothing is readable | xUnit |
| ISC-112.12 | live | `integration-test-vbr-2` (remote appliance) report artifact | shares listed | CI |
| ISC-112.13 | unit | `Get-VhciNasJob.Tests.ps1`: either size lookup throws | the other size is kept, the lost one is blank | Pester |

## Decisions

- **2026-12-22** - The prefix pattern from #112 expected a bare thread number, but VBR writes `<22>`, so it did not match either format. The new one takes anything between the timestamp and the `(level)` that holds no `:` or `,`, so it cannot eat a `key: value` pair (ISC-112.1).
- **2026-12-22** - Readers match by name rather than relying on the new fixed column order, because `/import` still has to read CSVs written by earlier releases (ISC-112.4).

- **2026-12-22** - Share sizes come from restore points, not VMC.log (ISC-112.10, ISC-112.11). Measured on a lab host: after an interrupted backup VMC.log holds 0 for the share while its previous restore point holds the real size, and a share with a backup copy is counted twice. VMC.log is still what lists shares that have no backup.
- **2026-12-22** - `Get-VBRUnstructuredBackupRestorePoint` returns the oldest point first on 13.x, so the points are sorted by `CreationTime` (ISC-112.10).
- **2026-12-22** - A share protected by two jobs shows the newest completed backup, because adding them could count the same files twice (ISC-112.10).
- **2026-12-22** - The restore point size is an internal Veeam lookup that failed on the remote appliance, so the last successful job session is the fallback: on a lab host its `ProcessedSize`, `TotalFiles` and `TotalFolders` equal the restore point's numbers. A session that skipped files gives "At least" (ISC-112.12).
- **2026-12-22** - A share whose repository is gone leaves the job size blank when it is the job's only share. It was 0 (ISC-112.13).
- **2026-12-22** - NAS rows left `protectedWorkloads` instead of adding columns to it: nothing in this repository reads that section, and its other rows are counts of workloads (ISC-112.9).
