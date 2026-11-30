# Issue #315: count shared backup files once — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Job on-disk sizes and Orphaned & Superseded sizes count each backup file once, instead of once per VM stored in it.

**Architecture:** A new private helper reads a restore point's storage once, keys it on `storage.Id`, and adds up `Stats.BackupSize` once per distinct file. `Get-VhcJob` uses it for `OnDiskGB`, and records every file an active job point uses in the sweep cache. `Get-VhcOrphanedSupersededBackups` runs a section-wide pre-pass:
- A file still used by an active job point counts 0 towards the reclaimable size. The job already counts it, and deleting the removed VM's points doesn't free the file.
- Every other file's size is split across the VMs whose points are in it, weighted by `ApproxSize` (an equal split when no weights are usable).

No C# or CSV schema changes.

**Tech Stack:** PowerShell 7 collector module `vHC-VbrConfig`, Pester 5.

**Branch:** `fix/315-shared-storage-sizes`, cut from `fix/3.1.x-backlog` @ `fc828e78`. The PR targets `fix/3.1.x-backlog` and is opened as a **draft** until lab regression testing is complete.

---

## Issue revalidation (2026-12-01)

Checked #315 against the code on `fix/3.1.x-backlog`:

| Claim in #315 | Status |
|---|---|
| `Get-VhcJob.ps1` sums `GetStorage().Stats.BackupSize` once per restore point | **Confirmed**, `Get-VhcJob.ps1:598-604`. Runs on every collection, with or without experiments. |
| `Get-VhcOrphanedSupersededBackups.ps1` sums per restore point | **Confirmed**, lines 327-339. **Correction:** since `0b07cc2d` (#297) this collector only runs with `VHC_EXPERIMENTS`. The default report is affected by the job-size half only. |
| Fix = de-dupe on storage Id | **Needs more for the orphaned half.** Its rows are one per VM. One VM's own points are already separate files, so de-duping inside a row changes nothing. The over-count comes from every VM's row carrying the whole shared file, which the report then adds up. The fix is to split each file across the VMs in it. |
| Fallback key "BackupId + file path" | **Changed.** No storage file-path property is live-verified, and the inventory scripts key on `storage.Id` only. A storage with no usable Id is counted on its own, which is today's behaviour, so uncertain data never merges. |
| Shared with "another job or group" | **Refined.** Under experiments, one file can hold both an active VM's points (job) and a removed VM's points (Superseded). Today it's counted in both. After the fix, it belongs to the job. |
| Lab facts | Already verified on VBR 13.1 (a lab and a large field environment): `Stats.BackupSize` is per file, and points in a non-per-machine job share one storage (`storage.Id`). In the field environment, the per-point sum was about 20 times the de-duplicated size. |

Not changed by this plan:
- `CalculatedOriginalSize` uses `ApproxSize` of the latest point per object, so it's per VM already.
- The NAS `OnDiskGB` comes from `Get-VhciNasJob`.
- Backup Copy worker chains add their own job rows, with their own files.

**Known gap, not in this PR:** on the non-sweep path, `Get-VBRRestorePoint -Backup $LastBackup` can return other backups' points. In one field environment, an orphaned parent returned points from many jobs. De-duping by file doesn't fix that. Note it in the PR as a follow-up.

## Where `OnDiskGB` shows up (what lab testing should look at)

- `CJobInfoTable.cs`: the Job Info table's "On Disk GB" column and its total row, plus the JSON `OnDiskGB`.
- `CCsvParser.cs:1056`: a Backup Copy worker's `OnDiskGB` is added to its parent row.
- With `VHC_EXPERIMENTS`: the Orphaned & Superseded section's per-repository totals and its per-row Total / Avg Full / Avg Incremental columns.

## File structure

| File | Change |
|---|---|
| `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Private/Measure-VhciStorageSize.ps1` | **Create.** `Get-VhciStorageKey` and `Measure-VhciDistinctStorageSize`. |
| `.../vHC-VbrConfig/Private/Measure-VhciStorageSize.Tests.ps1` | **Create.** Unit tests for both helpers. |
| `.../vHC-VbrConfig/Public/Get-VhcJob.ps1` | Use the helper for `OnDiskGB`, add `ActiveStorageIds` to the cache, add a log line. |
| `.../vHC-VbrConfig/Public/Get-VhcJob.Tests.ps1` | Fake gets `-StorageId`, dot-source the helper, add shared-file tests. |
| `.../vHC-VbrConfig/Public/Get-VhcOrphanedSupersededBackups.ps1` | Section-wide share pre-pass, rows read shares. Remove `Get-VhciBackupSizeOrNull`. |
| `.../vHC-VbrConfig/Public/Get-VhcOrphanedSupersededBackups.Tests.ps1` | Fake gets `-StorageId`, dot-source the helper, add split / held / old-cache tests. |
| `ChangeLog.md` | One Fixed line. |

The module loads `Private/*.ps1` automatically (`vHC-VbrConfig.psm1`), and private functions aren't exported, so `vHC-VbrConfig.psd1` doesn't change.

Pester command used throughout (from the repo root):

```bash
pwsh -NoProfile -Command "Invoke-Pester -Path '<test file>' -Output Detailed"
```

---

### Task 1: Storage helper

**Files:**
- Create: `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Private/Measure-VhciStorageSize.ps1`
- Test: `vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Private/Measure-VhciStorageSize.Tests.ps1`

- [ ] **Step 1: Write the failing tests**

```powershell
#Requires -Version 7.0
# Pester v5 tests for Get-VhciStorageKey / Measure-VhciDistinctStorageSize (#315).
# Jobs without per-machine backup files store many VMs in one file, and every
# VM's restore point returns that same storage, so sizes must be added once per
# storage Id.

BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    function script:New-FakePoint {
        param($StorageId, [double]$BackupSize = 1GB, [switch]$NullStorage, [switch]$Throw)
        $Capture = @{ Id = $StorageId; Size = $BackupSize; Null = [bool]$NullStorage; Throw = [bool]$Throw }
        $p = [PSCustomObject]@{ Name = 'p' }
        $p | Add-Member -MemberType ScriptMethod -Name GetStorage -Value {
            if ($Capture.Throw) { throw 'GetStorage failed' }
            if ($Capture.Null) { return $null }
            [PSCustomObject]@{ Id = $Capture.Id; Stats = [PSCustomObject]@{ BackupSize = $Capture.Size } }
        }.GetNewClosure()
        $p
    }
}

Describe 'Get-VhciStorageKey' {
    It 'returns the Id as lower-case text' {
        $g = [guid]'AAAAAAAA-0000-0000-0000-000000000001'
        Get-VhciStorageKey -Storage ([PSCustomObject]@{ Id = $g }) | Should -Be 'aaaaaaaa-0000-0000-0000-000000000001'
    }
    It 'returns $null for <case>' -ForEach @(
        @{ case = 'a null storage'; storage = $null }
        @{ case = 'a missing Id';   storage = [PSCustomObject]@{ Name = 'x' } }
        @{ case = 'a null Id';      storage = [PSCustomObject]@{ Id = $null } }
        @{ case = 'an empty Id';    storage = [PSCustomObject]@{ Id = '' } }
        @{ case = 'an all-zero Id'; storage = [PSCustomObject]@{ Id = [guid]::Empty } }
    ) {
        Get-VhciStorageKey -Storage $storage | Should -BeNullOrEmpty
    }
}

Describe 'Measure-VhciDistinctStorageSize' {
    It 'counts a file shared by two VMs once' {
        $s = [guid]::NewGuid()
        $r = Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint $s 10GB), (New-FakePoint $s 10GB))
        $r.TotalBytes | Should -Be 10GB
        $r.PointCount | Should -Be 2
        $r.FileCount  | Should -Be 1
    }
    It 'adds shared and per-machine files correctly' {
        $s1 = [guid]::NewGuid(); $s2 = [guid]::NewGuid()
        $r = Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint $s1 10GB), (New-FakePoint $s1 10GB), (New-FakePoint $s2 4GB))
        $r.TotalBytes | Should -Be 14GB
        $r.FileCount  | Should -Be 2
    }
    It 'counts every storage without a usable Id on its own' {
        $r = Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint $null 3GB), (New-FakePoint ([guid]::Empty) 3GB))
        $r.TotalBytes | Should -Be 6GB
        $r.FileCount  | Should -Be 2
    }
    It 'skips a point whose storage is null' {
        $r = Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint -NullStorage), (New-FakePoint ([guid]::NewGuid()) 2GB))
        $r.TotalBytes | Should -Be 2GB
        $r.PointCount | Should -Be 2
        $r.FileCount  | Should -Be 1
    }
    It 'returns the keys of the files it counted' {
        $s = [guid]'BBBBBBBB-0000-0000-0000-000000000002'
        $r = Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint $s), (New-FakePoint $null))
        @($r.Keys) | Should -Be @('bbbbbbbb-0000-0000-0000-000000000002')
    }
    It 'returns zeros for no points' {
        $r = Measure-VhciDistinctStorageSize -RestorePoints @()
        $r.TotalBytes | Should -Be 0
        $r.FileCount  | Should -Be 0
    }
    It 'lets a GetStorage() failure propagate, as the per-point sum did' {
        { Measure-VhciDistinctStorageSize -RestorePoints @((New-FakePoint -Throw)) } | Should -Throw '*GetStorage failed*'
    }
}
```

- [ ] **Step 2: Run, expect failure** (`Get-VhciStorageKey` not recognised / file not found)

- [ ] **Step 3: Implement**

```powershell
#Requires -Version 5.1

# Backup files (#315). Stats.BackupSize is the size of a whole backup file, and a
# job without per-machine backup files writes one file holding many VMs: every
# VM's restore point in it returns the same storage. Sizes are therefore added
# once per storage Id. A storage without a usable Id is counted on its own, as
# before, so uncertain data never merges two files.

function Get-VhciStorageKey {
    [CmdletBinding()]
    param([object]$Storage)

    if ($null -eq $Storage) { return $null }
    $Id = $null
    try { $Id = $Storage.Id } catch { $Id = $null }
    if ($null -eq $Id) { return $null }
    # [guid]::Empty is truthy in PowerShell, so compare the text.
    $Text = [string]$Id
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text -eq [guid]::Empty.ToString()) { return $null }
    return $Text.ToLowerInvariant()
}

function Measure-VhciDistinctStorageSize {
    [CmdletBinding()]
    param([object[]]$RestorePoints)

    $Keys       = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $TotalBytes = [double]0
    $PointCount = 0
    $FileCount  = 0

    # foreach over a plain array: GetStorage() failures propagate to the caller,
    # which decides whether one unreadable point voids the whole total.
    foreach ($RestorePoint in @($RestorePoints)) {
        if ($null -eq $RestorePoint) { continue }
        $PointCount++
        $Storage = $RestorePoint.GetStorage()
        if ($null -eq $Storage) { continue }
        $Key = Get-VhciStorageKey -Storage $Storage
        if ($null -ne $Key -and -not $Keys.Add($Key)) { continue }
        $FileCount++
        $Size = $Storage.Stats.BackupSize
        if ($null -ne $Size) { $TotalBytes += [double]$Size }
    }

    [PSCustomObject]@{
        TotalBytes = $TotalBytes
        PointCount = $PointCount
        FileCount  = $FileCount
        Keys       = $Keys
    }
}
```

- [ ] **Step 4: Run, expect all pass**

- [ ] **Step 5: Commit**

```bash
git add vHC/HC_Reporting/Tools/Scripts/HealthCheck/VBR/vHC-VbrConfig/Private/Measure-VhciStorageSize*.ps1
git commit -m "refactor(vbr-collect): add a helper that sizes each backup file once

Part of #315."
```

---

### Task 2: `Get-VhcJob` OnDiskGB

**Files:**
- Modify: `.../Public/Get-VhcJob.ps1:125-128` (cache), `:598-604` (sum), `:676` (log)
- Test: `.../Public/Get-VhcJob.Tests.ps1`

- [ ] **Step 1: Update the fixture.**
  - In `New-FakeRestorePoint` (about line 291), add a parameter `[guid]$StorageId = [guid]::NewGuid()`.
  - Store it as `StorageIdValue = $StorageId` on the point.
  - Change `GetStorage` to return `[PSCustomObject]@{ Id = $this.StorageIdValue; Stats = [PSCustomObject]@{ BackupSize = $this.BackupSizeValue } }`. The default is a new file per point, so every existing assertion keeps its meaning.
  - In `BeforeAll` (about line 415), add `. (Join-Path $moduleRoot 'Private/Measure-VhciStorageSize.ps1')` next to the other Private dot-sources.

- [ ] **Step 2: Write the failing tests.** Add them to the `Describe` holding `'produces correct OnDiskGB and OriginalSize via the old per-job method when the gate is off'` (about line 723), reusing its `BeforeEach`:

```powershell
    It 'counts a backup file shared by two VMs once in OnDiskGB (#315)' {
        $Shared = [guid]::NewGuid()
        Mock Get-VBRJob -MockWith {
            @( (script:New-FakeJob -Name 'SharedFileJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })) )
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]::NewGuid()) -BackupSize 10GB -StorageId $Shared),
                   (script:New-FakeRestorePoint -ObjectId ([guid]::NewGuid()) -BackupSize 10GB -StorageId $Shared) )
            } else { @() }
        }
        Get-VhcJob
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'SharedFileJob' }).OnDiskGB | Should -Be 10
    }

    It 'adds shared and per-machine files correctly in OnDiskGB (#315)' {
        $Shared = [guid]::NewGuid()
        Mock Get-VBRJob -MockWith {
            @( (script:New-FakeJob -Name 'MixedFileJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })) )
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]::NewGuid()) -BackupSize 10GB -StorageId $Shared),
                   (script:New-FakeRestorePoint -ObjectId ([guid]::NewGuid()) -BackupSize 10GB -StorageId $Shared),
                   (script:New-FakeRestorePoint -ObjectId ([guid]::NewGuid()) -BackupSize 4GB) )
            } else { @() }
        }
        Get-VhcJob
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'MixedFileJob' }).OnDiskGB | Should -Be 14
    }

    It 'logs how many backup files a job''s restore points are in (#315)' {
        $Shared = [guid]::NewGuid()
        Mock Get-VBRJob -MockWith {
            @( (script:New-FakeJob -Name 'LogJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })) )
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) {
                @( (script:New-FakeRestorePoint -BackupSize 1GB -StorageId $Shared),
                   (script:New-FakeRestorePoint -BackupSize 1GB -StorageId $Shared) )
            } else { @() }
        }
        Get-VhcJob
        Should -Invoke Write-LogFile -ParameterFilter { $Message -like "Job: LogJob - 2 restore points in 1 backup files*" }
    }
```

Then add this test next to `'excludes a stale ObjectId via the sweep path too ...'` (about line 2150):

```powershell
    It 'keeps a file shared by an active and a removed VM with the job, and records it as active (#315)' {
        $CurrentId = [guid]'99999999-9999-9999-9999-999999999981'
        $StaleId   = [guid]'99999999-9999-9999-9999-999999999982'
        $Shared    = [guid]'99999999-9999-9999-9999-999999999983'
        $FakeJob = script:New-FakeJob -Name 'Shared - Sweep' -TypeToString 'HPE Morpheus VME Backup' -ObjectsInJobIds @($CurrentId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $CurrentId -BackupSize 50GB -StorageId $Shared -SourceJob $FakeJob
        $StalePoint   = script:New-FakeRestorePoint -Name 'STALE'   -ObjectId $StaleId   -BackupSize 50GB -StorageId $Shared -SourceJob $FakeJob
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($CurrentPoint, $StalePoint) } else { @() }
        }

        Get-VhcJob -Experiments | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Shared - Sweep' }).OnDiskGB | Should -Be 50
        $script:VhcOrphanedSupersededCache.ActiveStorageIds.Contains($Shared.ToString()) | Should -BeTrue
    }
```

- [ ] **Step 3: Run, expect the four new tests to fail.**
  - Before the fix, the shared-file tests report 20 and 24. The sweep test fails because `ActiveStorageIds` doesn't exist.
  - The log test fails because the line isn't written yet.

- [ ] **Step 4: Implement.**

At the cache creation (`Get-VhcJob.ps1:125`):

```powershell
    $script:VhcOrphanedSupersededCache = [PSCustomObject]@{
        SweepRan         = $false
        CandidateGroups  = [System.Collections.Generic.List[object]]::new()
        # Backup files used by restore points that count towards a job's
        # OnDiskGB (#315). Get-VhcOrphanedSupersededBackups leaves these out of
        # reclaimable space: the job already counts them, and removing one VM's
        # points from a shared file frees nothing.
        ActiveStorageIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }
```

Replace `Get-VhcJob.ps1:598-604`:

```powershell
            # Each backup file counts once (#315): a job without per-machine
            # backup files stores many VMs in one file, and every VM's restore
            # point returns that same storage.
            $StorageSize   = Measure-VhciDistinctStorageSize -RestorePoints $RestorePoints
            $TotalOnDiskGB = $StorageSize.TotalBytes / 1GB
            $StorageNote   = "$($StorageSize.PointCount) restore points in $($StorageSize.FileCount) backup files"
            foreach ($StorageKey in $StorageSize.Keys) {
                [void]$script:VhcOrphanedSupersededCache.ActiveStorageIds.Add($StorageKey)
            }
```

Set `$StorageNote = $null` in two places: next to `$RestorePoints = @()` at the top of the per-job `try` (about line 438), and in the per-job `catch` (about line 672). Then change the log line (about line 676):

```powershell
        try {
            $FileNote = if ($StorageNote) { "$StorageNote, " } else { '' }
            Write-LogFile "Job: $($Job.Name) - $($FileNote)Total OnDisk GB: $TotalOnDiskGB"
        } catch {}
```

- [ ] **Step 5: Run the whole `Get-VhcJob.Tests.ps1`, expect all pass.** Existing tests still pass because every fake point has its own file.

- [ ] **Step 6: Commit**

```bash
git commit -am "fix(vbr-collect): count a shared backup file once in job on-disk size

Jobs that don't write per-machine backup files store many VMs in one
file, and each VM's restore point returned the whole file's size, so
OnDiskGB counted it once per VM. Sizes are now added once per storage Id.

Part of #315."
```

---

### Task 3: Orphaned & Superseded sizes

**Files:**
- Modify: `.../Public/Get-VhcOrphanedSupersededBackups.ps1`
- Test: `.../Public/Get-VhcOrphanedSupersededBackups.Tests.ps1`

- [ ] **Step 1: Update the fixture.**
  - In `New-FakeCandidateRestorePoint`, add `$StorageId = $null` and store `StorageIdValue = $StorageId`.
  - `GetStorage` returns `[PSCustomObject]@{ Id = $this.StorageIdValue; Stats = [PSCustomObject]@{ BackupSize = $this.BackupSizeValue } }`.
  - The default `$null` means "no usable Id", which keeps today's per-point sizes, so existing tests are unchanged.
  - In `BeforeAll` (about line 133), add `. (Join-Path $moduleRoot 'Private/Measure-VhciStorageSize.ps1')`.

- [ ] **Step 2: Write the failing tests.** Add a new `Describe`:

```powershell
Describe 'Get-VhcOrphanedSupersededBackups: shared backup files (#315)' {
    BeforeEach {
        Mock Write-LogFile -MockWith { }
        $script:Rows = @()
        Mock Export-VhciCsv -MockWith { if ($FileName -eq '_orphanedSupersededBackups.csv') { $script:Rows = @($InputObject) } }
    }

    BeforeAll {
    function script:Invoke-SharedProbe {
        param([object[]]$Points, $ActiveStorageIds = $null, [switch]$OldCacheShape)
        $script:VhcOrphanedSupersededCache = [PSCustomObject]@{
            SweepRan        = $true
            CandidateGroups = [System.Collections.Generic.List[object]]::new()
        }
        if (-not $OldCacheShape) {
            $Set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($k in @($ActiveStorageIds)) { if ($k) { [void]$Set.Add($k.ToString()) } }
            $script:VhcOrphanedSupersededCache | Add-Member -NotePropertyName ActiveStorageIds -NotePropertyValue $Set
        }
        # One StaleObject candidate per point, as Get-VhcJob writes them (one per removed VM).
        foreach ($p in $Points) {
            $script:VhcOrphanedSupersededCache.CandidateGroups.Add([PSCustomObject]@{
                Reason = 'StaleObject'; CurrentJobId = [guid]::NewGuid().ToString(); RestorePoints = @($p)
            })
        }
        Get-VhcOrphanedSupersededBackups
        $script:Rows
    }
    }

    It 'splits a shared file across its VMs by source size, so the rows add up to one file' {
        $b = script:New-FakeBackupObject -Name 'J'
        $s = [guid]::NewGuid()
        $rows = Invoke-SharedProbe -Points @(
            (script:New-FakeCandidateRestorePoint -Name 'big'   -Type 'Full' -ApproxSize 100GB -BackupSize 30GB -StorageId $s -BackupObject $b),
            (script:New-FakeCandidateRestorePoint -Name 'small' -Type 'Full' -ApproxSize 50GB  -BackupSize 30GB -StorageId $s -BackupObject $b))
        [double]($rows | Where-Object ObjectName -eq 'big').TotalSizeBytes   | Should -Be 20GB
        [double]($rows | Where-Object ObjectName -eq 'small').TotalSizeBytes | Should -Be 10GB
        [double]($rows | Where-Object ObjectName -eq 'big').AvgFullSizeBytes | Should -Be 20GB
    }

    It 'splits equally when no source sizes are usable' {
        $b = script:New-FakeBackupObject -Name 'J'
        $s = [guid]::NewGuid()
        $rows = Invoke-SharedProbe -Points @(
            (script:New-FakeCandidateRestorePoint -Name 'a' -Type 'Increment' -ApproxSize 0 -BackupSize 8GB -StorageId $s -BackupObject $b),
            (script:New-FakeCandidateRestorePoint -Name 'b' -Type 'Increment' -ApproxSize 0 -BackupSize 8GB -StorageId $s -BackupObject $b))
        $rows | ForEach-Object { [double]$_.TotalSizeBytes | Should -Be 4GB }
    }

    It 'counts 0 reclaimable for a file an active job point still uses, but keeps the point counts' {
        $b = script:New-FakeBackupObject -Name 'J'
        $s = [guid]::NewGuid()
        $rows = Invoke-SharedProbe -ActiveStorageIds @($s) -Points @(
            (script:New-FakeCandidateRestorePoint -Name 'held' -Type 'Full' -BackupSize 30GB -StorageId $s -BackupObject $b))
        [double]$rows[0].TotalSizeBytes | Should -Be 0
        $rows[0].FullCount | Should -Be 1
    }

    It 'still sizes files when the cache predates ActiveStorageIds' {
        $b = script:New-FakeBackupObject -Name 'J'
        $rows = Invoke-SharedProbe -OldCacheShape -Points @(
            (script:New-FakeCandidateRestorePoint -Name 'x' -Type 'Full' -BackupSize 7GB -StorageId ([guid]::NewGuid()) -BackupObject $b))
        [double]$rows[0].TotalSizeBytes | Should -Be 7GB
    }

    It 'gives a point without a usable storage Id its whole file, as before' {
        $b = script:New-FakeBackupObject -Name 'J'
        $rows = Invoke-SharedProbe -Points @(
            (script:New-FakeCandidateRestorePoint -Name 'a' -Type 'Full' -BackupSize 5GB -BackupObject $b),
            (script:New-FakeCandidateRestorePoint -Name 'b' -Type 'Full' -BackupSize 5GB -BackupObject $b))
        $rows | ForEach-Object { [double]$_.TotalSizeBytes | Should -Be 5GB }
    }
}
```

- [ ] **Step 3: Run, expect failures.**
  - The split test gets 30GB / 30GB.
  - The equal-split test gets 8GB each.
  - The held test gets 30GB.

  The old-cache and no-Id tests pass already. Keep them as guards.

- [ ] **Step 4: Implement.**
  1. Delete `script:Get-VhciBackupSizeOrNull` (lines 50-70). Its warning moves into the pre-pass below.
  2. After the existing parent pre-pass loop (after line 166), add:

```powershell
        # Backup file shares (#315). Stats.BackupSize is a whole backup file,
        # and without per-machine backup files one file holds many VMs, each
        # with its own row here. Each file is read once and its size split
        # across the restore points in it, weighted by ApproxSize (an equal
        # split when no weights are usable), so the rows add up to the file
        # once. A file a job's active restore points use counts 0: the job's
        # OnDiskGB already has it, and removing one VM's points frees nothing.
        # A storage without a usable Id keeps its whole size, as before.
        # $null share = size unreadable, excluded from the averages and total.
        $ActiveStorageIds = $null
        if ($Cache.PSObject.Properties['ActiveStorageIds']) { $ActiveStorageIds = $Cache.ActiveStorageIds }
        $PointShares = [object[]]::new($Candidates.Count)
        $SharedFiles = @{}
        for ($i = 0; $i -lt $Candidates.Count; $i++) {
            $SharePoints = @($Candidates[$i].RestorePoints)
            $PointShares[$i] = [object[]]::new($SharePoints.Count)
            for ($j = 0; $j -lt $SharePoints.Count; $j++) {
                $SharePoint = $SharePoints[$j]
                $Storage = $null
                $Size    = $null
                try {
                    $Storage = $SharePoint.GetStorage()
                    if ($null -ne $Storage) { $Size = $Storage.Stats.BackupSize }
                } catch {
                    Write-LogFile "Could not read backup size for restore point '$($SharePoint.Name)' (ObjectId $($SharePoint.ObjectId)): $($_.Exception.Message)" -LogLevel "WARNING"
                    continue
                }
                if ($null -eq $Size) { continue }
                $Key = Get-VhciStorageKey -Storage $Storage
                if ($null -eq $Key) { $PointShares[$i][$j] = [double]$Size; continue }
                if ($null -ne $ActiveStorageIds -and $ActiveStorageIds.Contains($Key)) { $PointShares[$i][$j] = [double]0; continue }
                if (-not $SharedFiles.ContainsKey($Key)) {
                    $SharedFiles[$Key] = [PSCustomObject]@{ Size = [double]$Size; Members = [System.Collections.Generic.List[object]]::new() }
                }
                $Weight = [double]0
                try { if ($SharePoint.ApproxSize -gt 0) { $Weight = [double]$SharePoint.ApproxSize } } catch {}
                $SharedFiles[$Key].Members.Add([PSCustomObject]@{ Candidate = $i; Point = $j; Weight = $Weight })
            }
        }
        foreach ($File in $SharedFiles.Values) {
            $WeightSum = [double]0
            foreach ($Member in $File.Members) { $WeightSum += $Member.Weight }
            foreach ($Member in $File.Members) {
                $PointShares[$Member.Candidate][$Member.Point] = if ($WeightSum -gt 0) {
                    $File.Size * $Member.Weight / $WeightSum
                } else {
                    $File.Size / $File.Members.Count
                }
            }
        }
```

  3. In the per-ObjectId grouping (lines 275-301), add `$ByObjectIdShares = @{}` next to `$ByObjectIdTimes`. Create the list with the others, and add `$ByObjectIdShares[$ObjKey].Add($PointShares[$CandidateIndex][$PointIndex])` next to the times `.Add`.
  4. Replace lines 327-329 (the three `Get-VhciBackupSizeOrNull` pipelines):

```powershell
                    $Shares         = $ByObjectIdShares[$ObjKey]
                    $FullSizes      = [System.Collections.Generic.List[double]]::new()
                    $IncrementSizes = [System.Collections.Generic.List[double]]::new()
                    $AllSizes       = [System.Collections.Generic.List[double]]::new()
                    for ($k = 0; $k -lt $ObjectPoints.Count; $k++) {
                        if ($null -eq $Shares[$k]) { continue }
                        $AllSizes.Add($Shares[$k])
                        if ($ObjectPoints[$k].Type -eq 'Full') { $FullSizes.Add($Shares[$k]) }
                        elseif ($ObjectPoints[$k].Type -eq 'Increment') { $IncrementSizes.Add($Shares[$k]) }
                    }
```

  The `.Count`, `Measure-Object -Average` and `-Sum` lines below work unchanged on `List[double]`. Update the comment above (lines 317-326) to say sizes are this VM's share of each backup file.

- [ ] **Step 5: Run the whole `Get-VhcOrphanedSupersededBackups.Tests.ps1`, expect all pass.** That includes `'keeps sibling ObjectIds when one restore point in the group fails GetStorage'`.

- [ ] **Step 6: Commit**

```bash
git commit -am "fix(vbr-collect): split shared backup files across Orphaned & Superseded rows

Each row is one VM, and every VM in a shared backup file carried the
whole file's size, so the section's totals counted it once per VM. Each
file's size is now split across the VMs in it by source size, and a file
an active job still uses counts 0 (the job's on-disk size has it).
Only runs with VHC_EXPERIMENTS.

Fixes #315"
```

---

### Task 4: ChangeLog

- [ ] Add under `## [Unreleased]` → `### Fixed`:

```markdown
- Job on-disk sizes count each backup file once. Jobs that don't use per-machine backup files store many VMs in
  one file, and its size was added once per VM, so those jobs showed far more data on disk than the repository
  holds. With `VHC_EXPERIMENTS`, the Orphaned & Superseded Backups sizes split a shared file across the VMs in it,
  and leave out files a job still uses ([#315](https://github.com/VeeamHub/veeam-healthcheck/issues/315)).
```

- [ ] Commit: `docs(changelog): note the shared backup file size fix`, body `Part of #315.`

---

### Task 5: Verify and open a draft PR

- [ ] Run the whole module's Pester suite: `.claude/skills/verify-vhc/scripts/vhc-verify.sh pester`. Expect 0 failed.
- [ ] Run `dotnet test vHC/VhcXTests/VhcXTests.csproj` under `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8`. There are no C# changes, so this is a sanity check. The 4 en-NZ failures are #318. Revert the csproj bump afterwards: `git checkout -- vHC/HC_Reporting/VeeamHealthCheck.csproj`.
- [ ] Push `fix/315-shared-storage-sizes` and open a **draft** PR against `fix/3.1.x-backlog`.
  - Title: `fix(vbr-collect): count shared backup files once in on-disk sizes`.
  - Body: summary, revalidation table, and the "Where OnDiskGB shows up" list as a lab checklist.
  - Note the known `-Backup` gap, and the vhc-verify verdict (`NEEDS-RUN` until the lab runs).
  - Retarget to `dev` after #297 merges.

## Lab regression checklist (for the user's runs)

For each lab, collect once on this branch, and once with `fix/3.1.x-backlog` or 3.1.0 for comparison:

1. **Collector log:** each job logs `Job: <name> - N restore points in M backup files, Total OnDisk GB: X`. For a job without per-machine files, M is well below N.
2. **Job Info "On Disk GB"** for that job ≈ the VBR console's Home > Backups > Disk > job > Properties backup size. Per-machine jobs should be unchanged from the old build.
3. **Backup Copy jobs with agent workers:** the parent row is still parent + workers.
4. **With `VHC_EXPERIMENTS`:**
   - The Orphaned & Superseded totals drop for non-per-machine jobs.
   - A removed VM whose points sit in files that active VMs still use shows 0 reclaimable.
   - No job shows less on disk than the console.
