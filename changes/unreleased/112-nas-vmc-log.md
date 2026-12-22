## Changelog

### Fixed

- The NAS table reads the VMC.log line prefix that VBR 12 and 13 write. Before, the share and object storage IDs were
  lost, child shares were never matched to their file server, and the CSV columns came out in a random order.
  ([#112](https://github.com/VeeamHub/veeam-healthcheck/issues/112))
- Object storage sizes and object counts in the NAS table are matched by column name. Earlier releases read them by
  position, so they could show the wrong numbers or drop the whole table.
- NAS sizes under 1 MB are shown in KB correctly. They were bytes labelled as KB.

## Criteria

- [x] **ISC-112.1**: `Get-NasInfo.ps1` strips the whole VMC.log line prefix, both `[time]    <22>    Info (3)    ` and `[time]    <22> [0005]    Info (3)    `, so every CSV header is a VMC.log key name.
- [x] **ISC-112.2**: A child share is exported with the `BackupMode` and `CacheRepository` of the file server its `ParentServerID` names.
- [x] **ISC-112.3**: The three NAS CSVs list columns in the order they are first seen, never in a random order, and a column that only some rows have is still exported.
- [x] **ISC-112.4**: The object storage row shows the size and object count of its own columns, whatever their order.
- [x] **ISC-112.5**: **Anti:** A share with a size is never left out of the NAS table because its file server is unknown, and one blank or unreadable count never hides the other rows.
- [x] **ISC-112.6**: A NAS size under 1 MB is shown as bytes / 1024 with the KB label.
- [x] **ISC-112.7**: A NAS section with lines whose prefix is not recognised logs one WARNING in `CollectorNasInfo.log`, and every row is still exported.

## Test Strategy

| ISC-112.1 | unit | `Get-NasInfo.Tests.ps1`: both prefix formats | IDs exported under their own names | Pester |
| ISC-112.2 | unit | same file: child share with a known file server | server fields on the child row | Pester |
| ISC-112.3 | unit | same file: first row has fewer columns than a later one | all columns, log order | Pester |
| ISC-112.4 | unit | `NasSourceInfoTests`: shuffled object columns, and a CSV written by an earlier release | exact size and count | xUnit |
| ISC-112.5 | unit | `NasSourceInfoTests`: share with a blank `BackupMode`; share with a blank count | all rows present | xUnit |
| ISC-112.6 | unit | `NasSourceInfoTests`: 8600 bytes | 8.40 KB | xUnit |
| ISC-112.7 | unit | `Get-NasInfo.Tests.ps1`: two unknown prefixes | exactly one WARNING, no ERROR, all rows exported | Pester |
| ISC-112.1 | live | collector and report on a Windows lab host with NAS and object storage jobs | table equals VMC.log | live run |

## Decisions

- **2026-12-22** - The prefix pattern from #112 expected a bare thread number, but VBR writes `<22>`, so it did not match either format. The new one takes anything between the timestamp and the `(level)` that holds no `:` or `,`, so it cannot eat a `key: value` pair (ISC-112.1).
- **2026-12-22** - Readers match by name rather than relying on the new fixed column order, because `/import` still has to read CSVs written by earlier releases (ISC-112.4).
