## Changelog

### Fixed

- Job sizes: a restore point with an unresolvable storage record no longer discards the job's readable
  on-disk or source sizes. Each failed storage lookup logs a WARNING naming the job and restore point. ([#199](https://github.com/VeeamHub/veeam-healthcheck/issues/199))

## Criteria

- [x] **ISC-199.1**: A `GetStorage()` failure on one restore point keeps the job's readable on-disk total and source size, never a silent 0/0. — evidence: Pester 162/0 on macOS, 4 fail on dev; Windows .NET suite 2150/0 (2026-12-20)
- [x] **ISC-199.2**: Every failed storage lookup logs one WARNING naming the job and the restore point, including when every lookup fails. — evidence: Pester 162/0 on macOS, 4 fail on dev; Windows .NET suite 2150/0 (2026-12-20)
- [x] **ISC-199.3**: Backup files shared between restore points are still counted once after a lookup fails. — evidence: Pester 162/0 on macOS, 4 fail on dev; Windows .NET suite 2150/0 (2026-12-20)

## Test Strategy

| ISC-199.1 | unit | Pester `Get-VhcJob.Tests.ps1` "keeps readable storage and source sizes after a GetStorage failure" | pass | Pester |
| ISC-199.2 | unit | Pester `Get-VhcJob.Tests.ps1` "warns for every unreadable restore point" | pass | Pester |
| ISC-199.3 | unit | Pester `Measure-VhciStorageSize.Tests.ps1` "skips a GetStorage() failure and preserves counted file keys" | pass | Pester |

## Decisions

- **2026-12-20** — **One unreadable restore point no longer zeroes a job (ISC-199.1..ISC-199.3).** An exception from `GetStorage()` escaped `Measure-VhciStorageSize` into the job-level catch, which threw away the sizes already read and wrote 0/0 OnDiskGB. Each lookup now fails on its own with a WARNING, and the rest of the job is still sized.
