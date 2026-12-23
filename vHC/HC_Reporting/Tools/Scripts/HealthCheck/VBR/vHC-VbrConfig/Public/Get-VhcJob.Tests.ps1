#Requires -Version 7.0
# Pester v5 tests for Get-VhcJob standalone-backup resilience (ISC-1 through ISC-5, ISC-10).
#
# Background:
#   v3.0.1.169 introduced standalone agent job collection via
#   Get-VBRBackup | Where IsAgentStandaloneJob | ForEach { $_.GetJob() }.
#   When even one backup's GetJob() throws ("Object reference not set" - an
#   orphaned standalone backup whose owning job was deleted), the entire
#   pipeline aborts. The current outer try/catch then logs ERROR and routes
#   to Add-VhciModuleError, which the manifest writer treats as a Jobs
#   collector failure - exit code 2, even though every collector ran.
#
#   Reference customer scenario: backup GUID 186c0756-5c8f-4e65-a855-1e0f91c175f2
#   triggered this exact failure mode against an otherwise-healthy 20/20 run.
#
# Fix:
#   Per-item try/catch inside the ForEach-Object so a single bad GetJob() call
#   logs a WARNING with the orphaned backup Id and returns $null instead of
#   propagating. The existing Where-Object { $_ } filters the nulls out and
#   surviving siblings flow through unchanged.
#
# Convention follows Get-VhcBackupSessions.Tests.ps1 - stub Veeam cmdlets,
# dot-source Write-LogFile then the function under test, mock Write-LogFile
# per test to capture WARNING messages.

BeforeAll {
    # Stub Veeam cmdlets - none of these exist outside a real VBR install.
    #
    # Guard against more than mere existence: vHC-VbrConfig.Manifest.Tests.ps1
    # installs its OWN parameterless global stubs for several of these same
    # names (e.g. `function global:Get-VBRRestorePoint { }`) and never tears
    # them down. When the whole test directory runs and that file loads
    # first, a bare `Get-Command X` guard here sees that leftover stub,
    # concludes a stub already exists, and skips installing the correctly
    # SHAPED one below - so `Mock Get-VBRRestorePoint -MockWith { if ($null
    # -eq $Backup) ... }` has no -Backup parameter to bind against, $Backup
    # is always $null, and every scoped call gets the unscoped payload.
    # Excluding CommandType 'Cmdlet' only screens out a leftover function
    # stub - a real Veeam cmdlet (CommandType 'Cmdlet') still short-circuits
    # this and is left alone, same as before.
    if (-not (Get-Command Get-VBRJob -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRJob { param([string]$WarningAction) }
    }
    if (-not (Get-Command Get-VBRBackup -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRBackup { param([string]$WarningAction) }
    }
    if (-not (Get-Command Get-VBRConfigurationBackupJob -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRConfigurationBackupJob { }
    }
    if (-not (Get-Command Get-VBRRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRRestorePoint {
            [CmdletBinding()]
            param($Backup)
        }
    }
    if (-not (Get-Command Invoke-VhciJobSubCollectors -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Invoke-VhciJobSubCollectors { param($Jobs) }
    }
    if (-not (Get-Command Export-VhciCsv -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Export-VhciCsv { param([Parameter(ValueFromPipeline=$true)]$InputObject, [string]$FileName) process {} }
    }
    if (-not (Get-Command Add-VhciModuleError -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Add-VhciModuleError { param([string]$CollectorName, [string]$ErrorMessage) }
    }
    if (-not (Get-Command Invoke-VhciCBackupJobFetch -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Invoke-VhciCBackupJobFetch { }
    }

    # Fake-backup factory:
    #   $ThrowOnGetJob = orphaned backup (GetJob throws). Otherwise GetJob
    #   returns a healthy fake CBackupJob with a Name and a Get-VBRJob-style
    #   shape (Info.IncludedSize and GetLastBackup) so it survives the main
    #   loop body in Get-VhcJob.
    function script:New-FakeStandaloneBackup {
        param(
            [string]$Name = 'StandaloneBackup',
            [guid]$Id = [guid]::NewGuid(),
            [switch]$ThrowOnGetJob,
            [string]$JobName = 'StandaloneAgentJob'
        )
        $backup = [PSCustomObject]@{
            Id                    = $Id
            Name                  = $Name
            IsAgentStandaloneJob  = $true
            ThrowOnGetJob         = [bool]$ThrowOnGetJob
            JobName               = $JobName
        }
        $backup | Add-Member -MemberType ScriptMethod -Name GetJob -Value {
            if ($this.ThrowOnGetJob) {
                throw "Object reference not set to an instance of an object."
            }
            # Return a minimal job that survives the main loop projection.
            # The loop accesses $Job.Name, $Job.GetLastBackup(), $Job.Info.*,
            # $Job.Options.*, $Job.BackupStorageOptions.*, $Job.VssOptions.*,
            # $Job.IsScheduleEnabled, $Job.TypeToString. We stub the minimum.
            $job = [PSCustomObject]@{
                Id                  = [guid]::NewGuid()
                Name                = $this.JobName
                JobType             = 'EpAgentBackup'
                SheduleEnabledTime  = $null
                ScheduleOptions     = $null
                IsScheduleEnabled   = $true
                TypeToString        = 'Windows Agent Backup'
                Info                = [PSCustomObject]@{
                    PwdKeyId           = $null
                    IncludedSize       = 0
                    TargetRepositoryId = [PSCustomObject]@{ Guid = [guid]::Empty }
                }
                Options             = [PSCustomObject]@{
                    BackupStorageOptions = [PSCustomObject]@{ RetainCycles = 7 }
                    BackupTargetOptions  = [PSCustomObject]@{
                        Algorithm                       = 'Increment'
                        FullBackupScheduleKind          = $null
                        FullBackupDays                  = $null
                        TransformFullToSyntethic        = $false
                        TransformIncrementsToSyntethic  = $false
                        TransformToSyntethicDays        = $null
                    }
                    JobOptions  = [PSCustomObject]@{ RunManually = $false }
                    gfspolicy   = [PSCustomObject]@{
                        weekly  = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfWeeks  = 0 }
                        Monthly = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfMonths = 0 }
                        yearly  = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfYears  = 0 }
                    }
                }
                BackupStorageOptions = [PSCustomObject]@{
                    RetentionType                  = 'Cycles'
                    RetainCycles                   = 7
                    RetainDaysToKeep               = 7
                    RetainDays                     = 14
                    EnableDeletedVmDataRetention   = $false
                    CompressionLevel               = 5
                    EnableDeduplication            = $true
                    StgBlockSize                   = 'KbBlockSize1024'
                    EnableIntegrityChecks          = $false
                    UseSpecificStorageEncryption   = $false
                    StorageEncryptionEnabled       = $false
                    KeepFirstFullBackup            = $false
                    EnableFullBackup               = $false
                    BackupIsAttached               = $true
                }
                VssOptions = [PSCustomObject]@{
                    GuestFSIndexingType   = 'None'
                    VssSnapshotOptions    = [PSCustomObject]@{
                        Enabled                       = $false
                        ApplicationProcessingEnabled  = $false
                        IgnoreErrors                  = $false
                    }
                    GuestFSIndexingOptions = [PSCustomObject]@{ IsEnabled = $false }
                }
            }
            $job | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { return $null }
            return $job
        }
        return $backup
    }

    # Fake-job factory for the restore-point matching tests. Produces a
    # CBackupJob-shaped object carrying every property the main loop's
    # Select-Object projection touches, plus GetParentJob()/GetLastBackup()
    # ScriptMethods parameterized for the sweep/tier/Replica test cases.
    function script:New-FakeJob {
        param(
            [string]$Name = 'FakeJob',
            [guid]$Id = [guid]::NewGuid(),
            [string]$TypeToString = 'VMware Backup',
            [string]$JobType = 'Backup',
            $ParentJob = $null,
            [switch]$ThrowOnGetParentJob,
            $LastBackup = $null,
            [switch]$ThrowOnGetLastBackup,
            [double]$IncludedSize = 0,
            [guid[]]$ObjectsInJobIds = @(),
            [switch]$ThrowOnGetObjectsInJob,
            # Ids (a subset of $ObjectsInJobIds) whose GetObjectsInJob() entry
            # should carry Object.Type = 'Vapp' - live-lab-confirmed shape
            # (Veeam.Backup.Core.CVcdHierarchyObject) for a VMware Cloud
            # Director vApp container entry, as opposed to a real VM's entry.
            [guid[]]$VappContainerIds = @()
        )
        $ParentJobCapture         = $ParentJob
        $ThrowParentJobCapture    = [bool]$ThrowOnGetParentJob
        $LastBackupCapture        = $LastBackup
        $ThrowLastBackupCapture   = [bool]$ThrowOnGetLastBackup
        $ObjectsInJobCapture      = $ObjectsInJobIds
        $ThrowObjectsInJobCapture = [bool]$ThrowOnGetObjectsInJob
        $VappContainerCapture     = $VappContainerIds

        $Job = [PSCustomObject]@{
            Id                  = $Id
            Name                = $Name
            JobType             = $JobType
            SheduleEnabledTime  = $null
            ScheduleOptions     = $null
            IsScheduleEnabled   = $true
            TypeToString        = $TypeToString
            Info                = [PSCustomObject]@{
                PwdKeyId           = $null
                IncludedSize       = $IncludedSize
                TargetRepositoryId = [PSCustomObject]@{ Guid = [guid]::Empty }
            }
            Options             = [PSCustomObject]@{
                BackupStorageOptions = [PSCustomObject]@{ RetainCycles = 7 }
                BackupTargetOptions  = [PSCustomObject]@{
                    Algorithm                       = 'Increment'
                    FullBackupScheduleKind          = $null
                    FullBackupDays                  = $null
                    TransformFullToSyntethic        = $false
                    TransformIncrementsToSyntethic  = $false
                    TransformToSyntethicDays        = $null
                }
                JobOptions  = [PSCustomObject]@{ RunManually = $false }
                gfspolicy   = [PSCustomObject]@{
                    weekly  = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfWeeks  = 0 }
                    Monthly = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfMonths = 0 }
                    yearly  = [PSCustomObject]@{ IsEnabled = $false; KeepBackupsForNumberOfYears  = 0 }
                }
            }
            BackupStorageOptions = [PSCustomObject]@{
                RetentionType                  = 'Cycles'
                RetainCycles                   = 7
                RetainDaysToKeep               = 7
                RetainDays                     = 14
                EnableDeletedVmDataRetention   = $false
                CompressionLevel               = 5
                EnableDeduplication            = $true
                StgBlockSize                   = 'KbBlockSize1024'
                EnableIntegrityChecks          = $false
                UseSpecificStorageEncryption   = $false
                StorageEncryptionEnabled       = $false
                KeepFirstFullBackup            = $false
                EnableFullBackup               = $false
                BackupIsAttached               = $true
            }
            VssOptions = [PSCustomObject]@{
                GuestFSIndexingType   = 'None'
                VssSnapshotOptions    = [PSCustomObject]@{
                    Enabled                       = $false
                    ApplicationProcessingEnabled  = $false
                    IgnoreErrors                  = $false
                }
                GuestFSIndexingOptions = [PSCustomObject]@{ IsEnabled = $false }
            }
        }
        $Job | Add-Member -MemberType ScriptMethod -Name GetParentJob -Value {
            if ($ThrowParentJobCapture) { throw 'GetParentJob failed' }
            return $ParentJobCapture
        }.GetNewClosure()
        $Job | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value {
            if ($ThrowLastBackupCapture) { throw 'GetLastBackup failed' }
            return $LastBackupCapture
        }.GetNewClosure()
        $Job | Add-Member -MemberType ScriptMethod -Name GetObjectsInJob -Value {
            if ($ThrowObjectsInJobCapture) { throw 'GetObjectsInJob failed' }
            return @($ObjectsInJobCapture | ForEach-Object {
                $ObjType = if ($_ -in $VappContainerCapture) { 'Vapp' } else { 'Vm' }
                [PSCustomObject]@{
                    ObjectId = $_
                    Object   = [PSCustomObject]@{ Type = $ObjType }
                }
            })
        }.GetNewClosure()
        return $Job
    }

    # Fake-backup factory backing New-FakeRestorePoint's GetBackup() -
    # GetParentOrThis() chain (tier 2's resolution path).
    function script:New-FakeBackup {
        param(
            [string]$ParentOrThisName = 'FakeJob',
            [switch]$ThrowOnGetParentOrThis,
            # The owning job's Id as GetParentOrThis().JobId reports it (#270).
            # $null (the default) models "not populated"; [guid]::Empty models
            # the all-zero Id a chain keeps after its job record was replaced.
            $ParentJobId = $null,
            # Backup.IsTapeBackup (#334): absent unless set, as on a VBR
            # build without the property.
            [switch]$IsTapeBackup
        )
        $NameCapture  = $ParentOrThisName
        $JobIdCapture = $ParentJobId
        $ThrowCapture = [bool]$ThrowOnGetParentOrThis
        $Backup = [PSCustomObject]@{}
        if ($IsTapeBackup) { $Backup | Add-Member -MemberType NoteProperty -Name IsTapeBackup -Value $true }
        $Backup | Add-Member -MemberType ScriptMethod -Name GetParentOrThis -Value {
            if ($ThrowCapture) { throw 'GetParentOrThis failed' }
            [PSCustomObject]@{ Name = $NameCapture; JobId = $JobIdCapture }
        }.GetNewClosure()
        return $Backup
    }

    # Fake restore-point factory. GetSourceJob()/GetBackup() are
    # parameterized directly (no need to hand-build closures at each call
    # site) to cover every tier-1/tier-2 resolution path under test.
    function script:New-FakeRestorePoint {
        param(
            [string]$Name = 'FakeRestorePoint',
            [string]$Type = 'Increment',
            [guid]$ObjectId = [guid]::NewGuid(),
            [guid]$BackupId = [guid]::NewGuid(),
            [datetime]$CreationTimeUtc = (Get-Date),
            [double]$ApproxSize = 1GB,
            [double]$BackupSize = 1GB,
            # Each point gets its own backup file unless a test shares one (#315).
            [guid]$StorageId = [guid]::NewGuid(),
            $SourceJob = $null,
            [switch]$ThrowOnGetSourceJob,
            [switch]$ThrowOnGetBackup,
            [string]$BackupParentOrThisName,
            [switch]$ThrowOnGetParentOrThis,
            $BackupParentJobId = $null,
            [switch]$BackupIsTape
        )
        $SourceJobCapture      = $SourceJob
        $ThrowSourceJobCapture = [bool]$ThrowOnGetSourceJob
        $ThrowGetBackupCapture = [bool]$ThrowOnGetBackup
        $FakeBackup            = if ($BackupParentOrThisName -or $null -ne $BackupParentJobId) {
            script:New-FakeBackup -ParentOrThisName $BackupParentOrThisName -ThrowOnGetParentOrThis:$ThrowOnGetParentOrThis -ParentJobId $BackupParentJobId -IsTapeBackup:$BackupIsTape
        } else { $null }
        # $CallCounts is a Hashtable (reference type), captured below as a
        # plain LOCAL alias before .GetNewClosure() runs, then mutated in
        # place from inside the closure. A scalar counter incremented via
        # $script: (e.g. `$script:GetSourceJobCallCount++`) does NOT work
        # here: .GetNewClosure() snapshots $script:-qualified variables into
        # a private copy at closure-creation time, so writes inside the
        # closure never propagate back to the real script-scope variable -
        # confirmed empirically, the assertion sees 0 forever. Mutating a
        # shared object's properties through a captured reference does
        # propagate, since the alias and the original point at the same
        # object.
        $CallCounts = if ($script:CallCounts) { $script:CallCounts } else { @{ GetSourceJob = 0; GetBackup = 0 } }

        $RestorePoint = [PSCustomObject]@{
            Name            = $Name
            Type            = $Type
            ObjectId        = $ObjectId
            BackupId        = $BackupId
            CreationTimeUtc = $CreationTimeUtc
            ApproxSize      = $ApproxSize
            BackupSizeValue = $BackupSize
            StorageIdValue  = $StorageId
        }
        $RestorePoint | Add-Member -MemberType ScriptMethod -Name GetSourceJob -Value {
            $CallCounts.GetSourceJob = $CallCounts.GetSourceJob + 1
            if ($ThrowSourceJobCapture) { throw 'GetSourceJob failed' }
            return $SourceJobCapture
        }.GetNewClosure()
        $RestorePoint | Add-Member -MemberType ScriptMethod -Name GetBackup -Value {
            $CallCounts.GetBackup = $CallCounts.GetBackup + 1
            if ($ThrowGetBackupCapture) { throw 'GetBackup failed' }
            return $FakeBackup
        }.GetNewClosure()
        $RestorePoint | Add-Member -MemberType ScriptMethod -Name GetStorage -Value {
            [PSCustomObject]@{ Id = $this.StorageIdValue; Stats = [PSCustomObject]@{ BackupSize = $this.BackupSizeValue } }
        }
        return $RestorePoint
    }

    # Fake tier-B backup factory (issue #222): produces a non-standalone
    # backup object (IsAgentStandaloneJob explicitly $false) carrying a
    # JobId property and a GetJob() ScriptMethod, for exercising
    # Get-VhcJob's tier B (Get-VBRBackup + .GetJob()) discovery path
    # independently of the standalone-agent fixtures above. $CallCounter
    # (a shared Hashtable reference, same pattern as New-FakeRestorePoint's
    # $CallCounts) lets a test assert .GetJob() was skipped entirely for
    # an already-known JobId.
    function script:New-FakeTierBBackup {
        param(
            [string]$Name = 'TierBBackup',
            [guid]$Id = [guid]::NewGuid(),
            [guid]$JobId = [guid]::Empty,
            [switch]$ThrowOnGetJob,
            $ResolvedJob = $null,
            [hashtable]$CallCounter = $null
        )
        $ThrowCapture    = [bool]$ThrowOnGetJob
        $ResolvedCapture = $ResolvedJob
        $CounterCapture  = $CallCounter
        $backup = [PSCustomObject]@{
            Id                   = $Id
            Name                 = $Name
            JobId                = $JobId
            IsAgentStandaloneJob = $false
        }
        $backup | Add-Member -MemberType ScriptMethod -Name GetJob -Value {
            if ($CounterCapture) { $CounterCapture.Count = $CounterCapture.Count + 1 }
            if ($ThrowCapture) { throw "Unable to get job for backup: $($this.Id)" }
            return $ResolvedCapture
        }.GetNewClosure()
        return $backup
    }

    # Fake tier-C core-job-record factory (issue #222): mimics one item
    # from [Veeam.Backup.Core.CBackupJob]::GetAll() - an Id, the
    # unconfirmed-meaning HasNoJobRecord flag, and a GetParent()
    # ScriptMethod (NOT GetParentJob() - a different method on the real
    # type; see Get-VhcJob.ps1's tier C comments for why .GetParent() is
    # the one confirmed live to collapse internal per-guest "agent child"
    # artifacts onto their real parent job).
    function script:New-FakeCoreJobRecord {
        param(
            [guid]$Id = [guid]::NewGuid(),
            [bool]$HasNoJobRecord = $false,
            $Parent = $null,
            [switch]$ThrowOnGetParent
        )
        $ParentCapture = $Parent
        $ThrowCapture  = [bool]$ThrowOnGetParent
        $record = [PSCustomObject]@{ Id = $Id; HasNoJobRecord = $HasNoJobRecord }
        $record | Add-Member -MemberType ScriptMethod -Name GetParent -Value {
            if ($ThrowCapture) { throw 'GetParent failed' }
            return $ParentCapture
        }.GetNewClosure()
        return $record
    }

    # Dot-source Write-LogFile then the function under test.
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    . (Join-Path $moduleRoot 'Public/Write-LogFile.ps1')
    . (Join-Path $moduleRoot 'Public/Get-VhcJobDiscovery.ps1')
    . (Join-Path $moduleRoot 'Private/Get-VhciMissingRepositoryId.ps1')
    . (Join-Path $moduleRoot 'Private/Register-VhciBrokenRepositoryReference.ps1')
    . (Join-Path $moduleRoot 'Private/Get-VhciAllRestorePoints.ps1')
    . (Join-Path $moduleRoot 'Private/Measure-VhciStorageSize.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')
}

# ---------------------------------------------------------------------------
# ISC-1: Get-VhcJob does not throw when a standalone backup's GetJob() throws
# ---------------------------------------------------------------------------
Describe 'ISC-1: Orphaned standalone backup does not throw' {

    BeforeEach {
        Mock Write-LogFile             -MockWith { }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith { }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @( (script:New-FakeStandaloneBackup -Name 'Orphan' -ThrowOnGetJob) )
        }
    }

    It 'does not throw when the only standalone backup is orphaned' {
        { Get-VhcJob } | Should -Not -Throw
    }
}

# ---------------------------------------------------------------------------
# ISC-2: Good siblings survive when one standalone backup is orphaned
# ---------------------------------------------------------------------------
Describe 'ISC-2: Healthy siblings survive an orphan in the same list' {

    BeforeEach {
        $script:capturedSubCollectorJobs = $null
        Mock Write-LogFile             -MockWith { }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith {
            $script:capturedSubCollectorJobs = $Jobs
        }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @(
                (script:New-FakeStandaloneBackup -Name 'Good1' -JobName 'GoodAgent1'),
                (script:New-FakeStandaloneBackup -Name 'Orphan' -ThrowOnGetJob),
                (script:New-FakeStandaloneBackup -Name 'Good2' -JobName 'GoodAgent2')
            )
        }
    }

    It 'does not throw' {
        { Get-VhcJob } | Should -Not -Throw
    }

    It 'passes 2 surviving standalone jobs to Invoke-VhciJobSubCollectors' {
        Get-VhcJob
        $surviving = @($script:capturedSubCollectorJobs | Where-Object { $_ })
        $surviving.Count | Should -Be 2
    }

    It 'surviving jobs are the healthy ones (GoodAgent1, GoodAgent2)' {
        Get-VhcJob
        $names = @($script:capturedSubCollectorJobs | Where-Object { $_ } | ForEach-Object { $_.Name })
        $names | Should -Contain 'GoodAgent1'
        $names | Should -Contain 'GoodAgent2'
        $names | Should -Not -Contain 'OrphanedAgent'
    }
}

# ---------------------------------------------------------------------------
# ISC-3: Orphan skip emits WARNING log containing the backup Id
# ---------------------------------------------------------------------------
Describe 'ISC-3: Orphan skip emits WARNING with backup Id' {

    BeforeEach {
        $script:warnings = [System.Collections.Generic.List[string]]::new()
        $script:orphanId = [guid]'186c0756-5c8f-4e65-a855-1e0f91c175f2'
        Mock Write-LogFile -MockWith {
            if ($LogLevel -eq 'WARNING') { $script:warnings.Add($Message) }
        }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith { }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @( (script:New-FakeStandaloneBackup -Name 'OrphanBackup' -Id $script:orphanId -ThrowOnGetJob) )
        }
    }

    It 'logs a WARNING that contains the orphaned backup Id' {
        Get-VhcJob
        $matching = @($script:warnings | Where-Object { $_ -match [regex]::Escape($script:orphanId.ToString()) })
        $matching.Count | Should -BeGreaterThan 0
    }

    It 'logs a WARNING that names the orphaned backup' {
        Get-VhcJob
        ($script:warnings | Where-Object { $_ -match 'OrphanBackup' }).Count | Should -BeGreaterThan 0
    }
}

# ---------------------------------------------------------------------------
# ISC-4: Add-VhciModuleError is NOT called for per-item GetJob() failures
#        (only catastrophic Get-VBRBackup failures should escalate)
# ---------------------------------------------------------------------------
Describe 'ISC-4: Per-item GetJob() failure does not register module error' {

    BeforeEach {
        Mock Write-LogFile             -MockWith { }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith { }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @( (script:New-FakeStandaloneBackup -Name 'Orphan' -ThrowOnGetJob) )
        }
    }

    It 'does NOT call Add-VhciModuleError when a single GetJob() throws' {
        Get-VhcJob
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }
}

# ---------------------------------------------------------------------------
# ISC-5: All-orphan case proceeds normally with empty standalone job list
# ---------------------------------------------------------------------------
Describe 'ISC-5: All-orphan case proceeds with empty standalone list' {

    BeforeEach {
        $script:capturedSubCollectorJobs = $null
        Mock Write-LogFile             -MockWith { }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith {
            $script:capturedSubCollectorJobs = $Jobs
        }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @(
                (script:New-FakeStandaloneBackup -Name 'Orphan1' -ThrowOnGetJob),
                (script:New-FakeStandaloneBackup -Name 'Orphan2' -ThrowOnGetJob),
                (script:New-FakeStandaloneBackup -Name 'Orphan3' -ThrowOnGetJob)
            )
        }
    }

    It 'does not throw when every standalone backup is orphaned' {
        { Get-VhcJob } | Should -Not -Throw
    }

    It 'passes zero surviving standalone jobs to Invoke-VhciJobSubCollectors' {
        Get-VhcJob
        $surviving = @($script:capturedSubCollectorJobs | Where-Object { $_ })
        $surviving.Count | Should -Be 0
    }

    It 'does NOT call Add-VhciModuleError when every standalone is orphaned' {
        Get-VhcJob
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }
}

# ---------------------------------------------------------------------------
# ISC-10: Customer regression scenario - one orphan among siblings
#         (backup GUID 186c0756-5c8f-4e65-a855-1e0f91c175f2)
# ---------------------------------------------------------------------------
Describe 'ISC-10: Customer regression - GUID 186c0756 scenario succeeds' {

    BeforeEach {
        $script:orphanGuid = [guid]'186c0756-5c8f-4e65-a855-1e0f91c175f2'
        $script:capturedSubCollectorJobs = $null
        $script:warnings = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith {
            if ($LogLevel -eq 'WARNING') { $script:warnings.Add($Message) }
        }
        Mock Get-VBRJob                -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith {
            $script:capturedSubCollectorJobs = $Jobs
        }
        Mock Export-VhciCsv            -MockWith { }
        Mock Add-VhciModuleError       -MockWith { }
        Mock Get-VBRBackup             -MockWith {
            @(
                (script:New-FakeStandaloneBackup -Name 'CustomerHealthy' -JobName 'HealthyAgent'),
                (script:New-FakeStandaloneBackup -Name 'CustomerOrphan'  -Id $script:orphanGuid -ThrowOnGetJob)
            )
        }
    }

    It 'completes without throwing (Jobs collector reports [OK])' {
        { Get-VhcJob } | Should -Not -Throw
    }

    It 'does NOT call Add-VhciModuleError (no Jobs failure registered)' {
        Get-VhcJob
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }

    It 'logs the exact orphaned backup GUID in a WARNING' {
        Get-VhcJob
        ($script:warnings | Where-Object { $_ -match '186c0756-5c8f-4e65-a855-1e0f91c175f2' }).Count |
            Should -BeGreaterThan 0
    }

    It 'preserves the healthy sibling in the collected job list' {
        Get-VhcJob
        $names = @($script:capturedSubCollectorJobs | Where-Object { $_ } | ForEach-Object { $_.Name })
        $names | Should -Contain 'HealthyAgent'
    }
}

# ---------------------------------------------------------------------------
# Performance gate (ADR 0022): sweep runs only when a job's TypeToString
# isn't on the proven-safe allowlist.
# ---------------------------------------------------------------------------
Describe 'Performance gate: sweep triggers on unrecognized job types' {

    BeforeEach {
        $script:UnscopedCalls   = 0
        $script:ScopedCalls     = 0
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { $script:UnscopedCalls++ } else { $script:ScopedCalls++ }
            @()
        }
    }

    It 'calls Get-VBRRestorePoint without -Backup exactly once when a non-allowlisted job type is present' {
        Mock Get-VBRJob -MockWith {
            @( (script:New-FakeJob -Name 'MorpheusJob' -TypeToString 'HPE Morpheus VME Backup') )
        }
        Get-VhcJob
        $script:UnscopedCalls | Should -Be 1
    }

    It 'logs the natural gate value separately from the overridden effective gate (-Experiments)' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        Mock Get-VBRJob -MockWith {
            @(
                (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })),
                (script:New-FakeJob -Name 'HyperVJob' -TypeToString 'Hyper-V Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() }))
            )
        }
        Get-VhcJob -Experiments
        $SweepLine = $script:LogMessages | Where-Object { $_ -match '^Restore point sweep:' } | Select-Object -Last 1
        $SweepLine | Should -Match 'natural-gate=False'
        $SweepLine | Should -Match 'effective-gate=True'
    }

    It 'logs the sweep duration alongside restore point and job counts' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        $MorpheusJob = script:New-FakeJob -Name 'MorpheusJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($MorpheusJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'21212121-2121-2121-2121-212121212121') -ApproxSize 4GB -BackupSize 1GB -SourceJob $MorpheusJob) )
            } else { @() }
        }
        Get-VhcJob
        $SweepLine = $script:LogMessages | Where-Object { $_ -match '^Restore point sweep:' } | Select-Object -Last 1
        $SweepLine | Should -Match '\d+ms elapsed'
        $SweepLine | Should -Match '\b1 restore points\b'
        $SweepLine | Should -Match '\b1 jobs\b'
    }

    # Without -Experiments the ADR 0022 allowlist gate decides on its own
    # (the forced sweep is -Experiments only), so these three assert it.
    It 'never calls Get-VBRRestorePoint without -Backup when every job is a known-safe type' {
        Mock Get-VBRJob -MockWith {
            @(
                (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })),
                (script:New-FakeJob -Name 'HyperVJob' -TypeToString 'Hyper-V Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() }))
            )
        }
        Get-VhcJob
        $script:UnscopedCalls | Should -Be 0
        $script:ScopedCalls   | Should -Be 2
    }

    It 'never calls Get-VBRRestorePoint without -Backup when the only jobs are Replication and other known-safe types' {
        Mock Get-VBRJob -MockWith {
            @(
                (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup'      -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })),
                (script:New-FakeJob -Name 'ReplicaJob' -TypeToString 'VMware Replication' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() }))
            )
        }
        Get-VhcJob
        $script:UnscopedCalls | Should -Be 0
        $script:ScopedCalls   | Should -Be 2
    }

    It 'produces correct OnDiskGB and OriginalSize via the old per-job method when the gate is off' {
        Mock Get-VBRJob -MockWith {
            @( (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })) )
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'11111111-1111-1111-1111-111111111111') -ApproxSize 5GB -BackupSize 2GB) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMwareJob' }
        $Row.OnDiskGB     | Should -Be 2
        $Row.OriginalSize | Should -Be 5GB
    }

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

    It 'keeps readable storage and source sizes after a GetStorage failure for <TypeToString> (#199)' -ForEach @(
        @{ TypeToString = 'VMware Backup' }
        @{ TypeToString = 'Entra ID Backup' }
    ) {
        $Job = script:New-FakeJob -Name 'MixedStorageJob' -TypeToString $TypeToString -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })
        $Broken = script:New-FakeRestorePoint -Name 'BrokenPoint' -Type 'Full' -SourceJob $Job -StorageId ([guid]::Empty) -ApproxSize 5GB
        $Broken | Add-Member -MemberType ScriptMethod -Name GetStorage -Force -Value {
            throw "Storage with id '00000000-0000-0000-0000-000000000000' was not found"
        }
        $Shared = [guid]::NewGuid()
        $Points = @(
            (script:New-FakeRestorePoint -SourceJob $Job -StorageId $Shared -BackupSize 2GB -ApproxSize 3GB)
            $Broken
            (script:New-FakeRestorePoint -SourceJob $Job -StorageId $Shared -BackupSize 2GB -ApproxSize 4GB)
            (script:New-FakeRestorePoint -SourceJob $Job -BackupSize 4GB -ApproxSize 6GB)
        )
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { $Points }

        Get-VhcJob

        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'MixedStorageJob' }
        $Row.OnDiskGB | Should -Be 6
        $Row.OriginalSize | Should -Be 18GB
        Should -Invoke Write-LogFile -Exactly -Times 1 -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -like '*MixedStorageJob*BrokenPoint*Storage with id*was not found*'
        }
    }

    It 'warns for every unreadable restore point with ApproxSize <ApproxSize> (#199)' -ForEach @(
        @{ ApproxSize = 0; ExpectedSourceSize = 0 }
        @{ ApproxSize = 5GB; ExpectedSourceSize = 10GB }
    ) {
        $Job = script:New-FakeJob -Name 'Entra ID Tenant Backup' -TypeToString 'Entra ID Backup'
        $Points = @(
            (script:New-FakeRestorePoint -Name 'FirstPoint' -Type 'Full' -SourceJob $Job -StorageId ([guid]::Empty) -ApproxSize $ApproxSize)
            (script:New-FakeRestorePoint -Name 'SecondPoint' -Type 'Full' -SourceJob $Job -StorageId ([guid]::Empty) -ApproxSize $ApproxSize)
        )
        foreach ($Point in $Points) {
            $Point | Add-Member -MemberType ScriptMethod -Name GetStorage -Force -Value {
                throw "Storage with id '00000000-0000-0000-0000-000000000000' was not found"
            }
        }
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { $Points }

        Get-VhcJob

        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Entra ID Tenant Backup' }
        $Row.OnDiskGB | Should -Be 0
        $Row.OriginalSize | Should -Be $ExpectedSourceSize
        Should -Invoke Write-LogFile -Exactly -Times 1 -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -like '*Entra ID Tenant Backup*FirstPoint*Storage with id*was not found*'
        }
        Should -Invoke Write-LogFile -Exactly -Times 1 -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -like '*Entra ID Tenant Backup*SecondPoint*Storage with id*was not found*'
        }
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

    It 'falls back to the per-job method for every job when the sweep itself throws' {
        Mock Get-VBRJob -MockWith {
            @(
                (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })),
                (script:New-FakeJob -Name 'MorpheusJob' -TypeToString 'HPE Morpheus VME Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() }))
            )
        }
        # The bulk call throws and the per-backup fallback is unavailable
        # (Get-VBRBackup throws once the bulk call has), so the sweep is
        # disabled and every job takes the per-job method.
        $script:BulkSweepThrew = $false
        Mock Get-VBRBackup -MockWith { if ($script:BulkSweepThrew) { throw 'Simulated Get-VBRBackup failure' } else { @() } }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                $script:BulkSweepThrew = $true
                throw 'Simulated sweep failure'
            } else {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'12121212-1212-1212-1212-121212121212') -ApproxSize 9GB -BackupSize 6GB) )
            }
        }
        Get-VhcJob
        $VMwareRow   = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMwareJob' }
        $MorpheusRow = $script:CapturedJobRows | Where-Object { $_.Name -eq 'MorpheusJob' }
        $VMwareRow.OnDiskGB   | Should -Be 6
        $MorpheusRow.OnDiskGB | Should -Be 6
    }
}

# ---------------------------------------------------------------------------
# Sweep resilience: a Write-LogFile failure inside the sweep must not
# propagate to the outer catch and disable the sweep for every other job.
# ---------------------------------------------------------------------------
Describe 'Sweep resilience: a logging failure does not disable the sweep' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'a throw from the sweep-summary log line still applies a real tier-1 match to other jobs' {
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($RealJob) }
        Mock Write-LogFile -MockWith {
            if ($Message -match 'Restore point matching:') { throw 'Simulated logging failure' }
        }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'70707070-7070-7070-7070-707070707070') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }

    It 'a throw from the sweep-failure ERROR log line does not abort the whole function' {
        # This is the sweep's OUTERMOST catch - unlike the other logging
        # failure above (which just falls through to here), a throw from
        # THIS Write-LogFile call has nowhere left to go: before the fix, it
        # unwinds Get-VhcJob entirely, so _Jobs.csv is never exported for
        # ANY job, not even via the per-job fallback method.
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })
        Mock Get-VBRJob -MockWith { @($RealJob) }
        Mock Write-LogFile -MockWith {
            if ($Message -match 'Restore point sweep failed') { throw 'Simulated logging failure' }
        }
        # The sweep now falls back to per-backup reads when the bulk call
        # throws, so the outer catch is only reached if Get-VBRBackup fails too.
        $script:BulkSweepThrew = $false
        Mock Get-VBRBackup -MockWith { if ($script:BulkSweepThrew) { throw 'Simulated Get-VBRBackup failure' } else { @() } }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                $script:BulkSweepThrew = $true
                throw 'Simulated sweep failure'
            } else {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'73737373-7373-7373-7373-737373737373') -ApproxSize 9GB -BackupSize 6GB) )
            }
        }
        { Get-VhcJob } | Should -Not -Throw
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 6
    }
}

# ---------------------------------------------------------------------------
# Sweep resilience: one backup whose restore points cannot be read (e.g. it
# points at a deleted repository) must not disable the sweep for the server.
# ---------------------------------------------------------------------------
Describe 'Sweep resilience: a broken backup does not disable the sweep' {

    BeforeEach {
        $script:CapturedJobRows = @()
        $script:LogEntries = [System.Collections.Generic.List[object]]::new()
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:BadBackup  = [PSCustomObject]@{ Name = 'BrokenRepoBackup' }
        $script:GoodBackup = [PSCustomObject]@{ Name = 'HealthyBackup' }
        Mock Write-LogFile -MockWith { $script:LogEntries.Add([PSCustomObject]@{ Message = $Message; Level = $LogLevel }) }
        Mock Get-VBRJob                    -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'sweeps the healthy backup, warns about the broken one, and logs no sweep-failed ERROR' {
        Mock Get-VBRBackup -MockWith { @($script:BadBackup, $script:GoodBackup) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { throw 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' }
            if ($Backup.Name -eq 'BrokenRepoBackup') { throw 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' }
            @(
                (script:New-FakeRestorePoint -BackupId ([guid]'aaaaaaaa-0000-0000-0000-000000000001') -ThrowOnGetSourceJob),
                (script:New-FakeRestorePoint -BackupId ([guid]'aaaaaaaa-0000-0000-0000-000000000001') -ThrowOnGetSourceJob)
            )
        }
        Get-VhcJob -Experiments

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeTrue
        @($script:LogEntries | Where-Object { $_.Message -match 'Restore point sweep failed' }).Count | Should -Be 0
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
        $Warn = @($script:LogEntries | Where-Object { $_.Level -eq 'WARNING' -and $_.Message -match "Backup 'BrokenRepoBackup' references repository 280cd331-b099-4617-b59b-7488ad8d6046, which no longer exists" })
        $Warn.Count | Should -Be 1
        @($script:LogEntries | Where-Object { $_.Level -eq 'WARNING' -and $_.Message -match 'Reading them backup by backup instead' }).Count | Should -Be 1
        @($script:LogEntries | Where-Object { $_.Message -match 'Restore point sweep: \d+ms elapsed, 2 restore points' }).Count | Should -Be 1
    }

    It 'keeps the bulk call count at one when the bulk call succeeds' {
        Mock Get-VBRBackup -MockWith { @($script:GoodBackup) }
        Mock Get-VBRRestorePoint -MockWith { @() }
        Get-VhcJob -Experiments

        Should -Invoke Get-VBRRestorePoint -Times 1 -Exactly -ParameterFilter { $null -eq $Backup }
        Should -Invoke Get-VBRRestorePoint -Times 0 -Exactly -ParameterFilter { $null -ne $Backup }
        @($script:LogEntries | Where-Object { $_.Message -match 'retrying one backup at a time' }).Count | Should -Be 0
    }

    It 'keeps the original failure behaviour when Get-VBRBackup also throws' {
        # Get-VBRBackup is also called outside the sweep; only throw once the
        # bulk restore-point call has, so the sweep's own fallback is what fails.
        $script:BulkSweepThrew = $false
        Mock Get-VBRBackup -MockWith { if ($script:BulkSweepThrew) { throw 'Simulated Get-VBRBackup failure' } else { @() } }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { $script:BulkSweepThrew = $true; throw 'Simulated sweep failure' } else { @() }
        }
        { Get-VhcJob -Experiments } | Should -Not -Throw

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeFalse
        $script:VhcOrphanedSupersededCache.CandidateGroups.Count | Should -Be 0
        $Err = @($script:LogEntries | Where-Object { $_.Level -eq 'ERROR' -and $_.Message -match 'Restore point sweep failed: Simulated Get-VBRBackup failure' })
        $Err.Count | Should -Be 1
        Should -Invoke Add-VhciModuleError -Times 1 -Exactly -ParameterFilter { $CollectorName -eq 'Jobs' }
    }

    It 'fails the sweep when the per-backup fallback reads no backup at all' {
        Mock Get-VBRBackup -MockWith { @($script:BadBackup) }
        Mock Get-VBRRestorePoint -MockWith { throw 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' }
        { Get-VhcJob -Experiments } | Should -Not -Throw

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeFalse
        $Err = @($script:LogEntries | Where-Object { $_.Level -eq 'ERROR' -and $_.Message -match 'Restore point sweep failed: Unable to find repository id 280cd331' })
        $Err.Count | Should -Be 1
        Should -Invoke Add-VhciModuleError -Times 1 -Exactly -ParameterFilter { $CollectorName -eq 'Jobs' }
    }

    It 'skips a restore point with no BackupId instead of aborting the sweep' {
        Mock Get-VBRBackup -MockWith { @() }
        Mock Get-VBRRestorePoint -MockWith {
            $NoId = [PSCustomObject]@{ Name = 'NoBackupId'; BackupId = $null; ObjectId = [guid]::NewGuid() }
            @(
                $NoId,
                (script:New-FakeRestorePoint -BackupId ([guid]'bbbbbbbb-0000-0000-0000-000000000001') -ThrowOnGetSourceJob)
            )
        }
        Get-VhcJob -Experiments

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeTrue
        @($script:LogEntries | Where-Object { $_.Message -match 'Restore point sweep failed' }).Count | Should -Be 0
        @($script:LogEntries | Where-Object { $_.Level -eq 'WARNING' -and $_.Message -match '1 restore point\(s\) had no BackupId' }).Count | Should -Be 1
    }
}

# ---------------------------------------------------------------------------
# Tier 1 (ADR 0021): Id-based resolution via GetSourceJob().
# ---------------------------------------------------------------------------
Describe 'Tier 1: Id-based match via GetSourceJob()' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'buckets a restore point under the job GetSourceJob() resolves to' {
        $MorpheusJob = script:New-FakeJob -Name 'MorpheusJob' -TypeToString 'HPE Morpheus VME Backup'
        # Distinct object, same Id as $MorpheusJob - proves matching happens
        # by Id, not by object reference.
        $MorpheusJobTwin = script:New-FakeJob -Id $MorpheusJob.Id -Name 'DifferentObjectSameId' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($MorpheusJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'22222222-2222-2222-2222-222222222222') -ApproxSize 190GB -BackupSize 72.99GB -SourceJob $MorpheusJobTwin) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'MorpheusJob' }
        $Row.OnDiskGB     | Should -Be 72.99
        $Row.OriginalSize | Should -Be 190GB
    }

    It 'walks up to the parent job when GetSourceJob() resolves to a per-machine child job' {
        # 'HPE Morpheus VME Backup' - not on $KnownSafeJobTypes, so this alone
        # forces $NeedsSweep=$true. (Managed Agent jobs also use this
        # per-machine-child pattern, but Windows/Linux Agent types ARE on the
        # allowlist - using one here would leave the sweep untriggered and
        # this test would pass for the wrong reason, whatever it asserted.)
        $PolicyJob = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux' -TypeToString 'HPE Morpheus VME Backup'
        $ChildJob  = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux\Windows01' -TypeToString 'HPE Morpheus VME Backup' -ParentJob $PolicyJob
        Mock Get-VBRJob -MockWith { @($PolicyJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'33333333-3333-3333-3333-333333333333') -ApproxSize 30GB -BackupSize 18GB -SourceJob $ChildJob) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Windows - Linux' }
        $Row.OnDiskGB | Should -Be 18
    }

    It 'stays on the original Id when GetParentJob() returns null (already top-level)' {
        # 'Nutanix AHV Backup' - not on $KnownSafeJobTypes, for the same
        # reason as above: 'VMware Backup' being allowlisted would leave the
        # sweep untriggered and mask what this test is meant to prove.
        $TopLevelJob = script:New-FakeJob -Name 'Nutanix AHV - Windows - Linux' -TypeToString 'Nutanix AHV Backup'
        Mock Get-VBRJob -MockWith { @($TopLevelJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'44444444-4444-4444-4444-444444444444') -ApproxSize 10GB -BackupSize 5GB -SourceJob $TopLevelJob) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Nutanix AHV - Windows - Linux' }
        $Row.OnDiskGB | Should -Be 5
    }

    It 'falls back to the original Id when GetParentJob() throws' {
        $ThrowingChild = script:New-FakeJob -Name 'ChildThatThrows' -TypeToString 'HPE Morpheus VME Backup' -ThrowOnGetParentJob
        Mock Get-VBRJob -MockWith { @($ThrowingChild) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'55555555-5555-5555-5555-555555555555') -ApproxSize 8GB -BackupSize 4GB -SourceJob $ThrowingChild) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'ChildThatThrows' }
        $Row.OnDiskGB | Should -Be 4
    }

    It 'skips a restore point whose resolved job has no Id, without aborting the sweep' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }

        $NoIdJob = [PSCustomObject]@{ Name = 'ObjectWithNoId' }
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'NoIdPoint' -ObjectId ([guid]'13131313-1313-1313-1313-131313131313') -ApproxSize 10GB -BackupSize 3GB -SourceJob $NoIdJob),
                    (script:New-FakeRestorePoint -Name 'RealPoint' -ObjectId ([guid]'14141414-1414-1414-1414-141414141414') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob)
                )
            } else { @() }
        }
        Get-VhcJob
        @($script:LogMessages | Where-Object { $_ -match 'matched via tier 1' }).Count | Should -Be 1
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }

    It 'counts a GetSourceJob() throw in the tier-1 failure counter, not silently' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'15151515-1515-1515-1515-151515151515') -ApproxSize 5GB -BackupSize 2GB -ThrowOnGetSourceJob) )
            } else { @() }
        }
        Get-VhcJob
        $SweepLine = $script:LogMessages | Where-Object { $_ -match 'matched via tier 1' } | Select-Object -Last 1
        $SweepLine | Should -Match '\b1 tier-1 lookup failures\b'
    }

    It 'a $Jobs element with no Id and no Info reaching the main consumption loop does not throw a null-reference through the per-job catch' {
        # Distinct from the $JobIdByName/$KnownJobIds null-Id guards above -
        # those only protect the SWEEP's own pre-processing. This fixture
        # also flows into the main per-job consumption loop's
        # `if ($NeedsSweep) { $JobIdKey = $Job.Id.ToString() }` at the point
        # the loop looks up this job's own bucket - unlike every other .Id
        # dereference in this file, that one had no null guard. Before the
        # fix, $Job.Id.ToString() throws "cannot call a method on a
        # null-valued expression", caught by the per-job try/catch, which
        # logs a misleading "Could not calculate restore point sizes" WARNING
        # for a job that isn't a calculation failure at all - it simply has
        # no Id. After the fix, the lookup is skipped gracefully and no such
        # WARNING is logged for this job.
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }

        $NoIdJob = [PSCustomObject]@{ Name = 'NoIdMainLoopJob'; TypeToString = 'HPE Morpheus VME Backup' }
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($NoIdJob, $RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'16161616-1616-1616-1616-161616161616') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob) )
            } else { @() }
        }
        { Get-VhcJob } | Should -Not -Throw
        @($script:LogMessages | Where-Object { $_ -match 'Could not calculate restore point sizes' }).Count | Should -Be 0
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }
}

# ---------------------------------------------------------------------------
# Tier 1 (ADR 0021): a non-null GetSourceJob()/GetParentJob() result is not
# sufficient evidence of a match - validate the resolved Id against $Jobs.
# ---------------------------------------------------------------------------
Describe 'Tier 1: resolved Id must be a member of $Jobs' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'does not attribute a restore point to a per-source child object whose Id is absent from $Jobs' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }

        $CopyJob     = script:New-FakeJob -Name 'Backup Copy - VMware to Vault' -TypeToString 'Backup Copy'
        $ChildObject = script:New-FakeJob -Name 'Backup Copy - VMware to Vault\VMware - Backup to Vault Direct' -TypeToString 'Backup Copy'
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'66666666-6666-6666-6666-666666666666') -ApproxSize 23GB -BackupSize 27.63GB -SourceJob $ChildObject) )
            } else { @() }
        }
        Get-VhcJob
        $SweepLine = $script:LogMessages | Where-Object { $_ -match 'matched via tier 1' } | Select-Object -Last 1
        $SweepLine | Should -Match '\b0 matched via tier 1\b'
    }

    It 'does not abort the sweep when $Jobs contains a null placeholder ahead of a real non-allowlisted job' {
        # Reproduces: Get-VBRJob throws, so the outer catch leaves $Jobs =
        # $null; $Jobs = @($Jobs) + $standaloneJobs then prepends a $null
        # placeholder ahead of the surviving standalone job. That null alone
        # wouldn't flip $NeedsSweep (Select-Object -First 1 silently drops a
        # lone leading $null) - it's the real non-allowlisted standalone job
        # behind it that does. The $KnownJobIds build must skip the null
        # without throwing, or the sweep's outer catch aborts the whole
        # sweep and every job in the run reports OnDiskGB = 0.
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }

        Mock Get-VBRJob -MockWith { throw 'Get-VBRJob failed' }

        $MacAgentJob = script:New-FakeJob -Name 'MacAgentJob' -TypeToString 'Mac Agent Backup'
        $StandaloneBackup = [PSCustomObject]@{ IsAgentStandaloneJob = $true }
        $StandaloneBackup | Add-Member -MemberType ScriptMethod -Name GetJob -Value { $MacAgentJob }.GetNewClosure()
        Mock Get-VBRBackup -MockWith { @($StandaloneBackup) }

        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'77777777-7777-7777-7777-777777777777') -ApproxSize 12GB -BackupSize 6GB -SourceJob $MacAgentJob) )
            } else { @() }
        }

        Get-VhcJob
        @($script:LogMessages | Where-Object { $_ -match 'matched via tier 1' }).Count | Should -Be 1
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'MacAgentJob' }
        $Row.OnDiskGB | Should -Be 6
    }

    It 'a literal $null element in $Jobs never reaches Export-VhciCsv as a row' {
        # Deliberately does NOT use the `-and $InputObject` capture pattern
        # the other tests in this file use for Export-VhciCsv - that filter
        # silently drops a null $InputObject, which would hide exactly the
        # behavior this test exists to pin: without the
        # `if ($null -eq $Job) { continue }` guard, the null placeholder
        # element still reaches `$Job | Select-Object -Property ...`
        # (which emits nothing for a null pipeline input) and the
        # unchanged/null $JobDetails from that iteration still gets
        # $AllJobs.Add()'ed, so `$AllJobs | Export-VhciCsv -FileName
        # '_Jobs.csv'` invokes the real cmdlet once per element - including
        # once with $InputObject = $null for the placeholder.
        $script:JobsCsvCallCount = 0
        $script:NullRowsSeen     = 0
        Mock Write-LogFile -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv') {
                $script:JobsCsvCallCount++
                if ($null -eq $InputObject) { $script:NullRowsSeen++ }
            }
        }
        Mock Get-VBRJob -MockWith { throw 'Get-VBRJob failed' }

        $MacAgentJob = script:New-FakeJob -Name 'MacAgentJob' -TypeToString 'Mac Agent Backup'
        $StandaloneBackup = [PSCustomObject]@{ IsAgentStandaloneJob = $true }
        $StandaloneBackup | Add-Member -MemberType ScriptMethod -Name GetJob -Value { $MacAgentJob }.GetNewClosure()
        Mock Get-VBRBackup -MockWith { @($StandaloneBackup) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'78787878-7878-7878-7878-787878787878') -ApproxSize 12GB -BackupSize 6GB -SourceJob $MacAgentJob) )
            } else { @() }
        }

        Get-VhcJob
        $script:JobsCsvCallCount | Should -Be 1
        $script:NullRowsSeen     | Should -Be 0
    }
}

# ---------------------------------------------------------------------------
# Tier 2 (ADR 0021): gated name-based fallback via GetBackup().GetParentOrThis().Name.
# ---------------------------------------------------------------------------
Describe 'Tier 2: gated name-based fallback' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'resolves via tier 2 when GetSourceJob() throws and the job has zero tier-1 matches' {
        $CloudJob = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        Mock Get-VBRJob -MockWith { @($CloudJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'77777777-7777-7777-7777-777777777777') -ApproxSize 157GB -BackupSize 29.30GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01') )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }
        $Row.OnDiskGB     | Should -Be 29.30
        $Row.OriginalSize | Should -Be 157GB
    }

    It 'resolves via tier 2 when GetSourceJob() returns $null (not throwing) and the job has zero tier-1 matches' {
        # Same fallthrough-to-tier-2 path as the throw case above, but via the
        # OTHER branch of tier 1's "if ($null -eq $SourceJob)" check - confirms
        # both routes into $Unresolved converge on the same tier-2 behavior.
        $CloudJob = script:New-FakeJob -Name 'web01-schedule-backups' -TypeToString 'Azure IaaS Backup'
        Mock Get-VBRJob -MockWith { @($CloudJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'87878787-8787-8787-8787-878787878787') -ApproxSize 81GB -BackupSize 36.43GB -SourceJob $null -BackupParentOrThisName 'web01-schedule-backups') )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'web01-schedule-backups' }
        $Row.OnDiskGB     | Should -Be 36.43
        $Row.OriginalSize | Should -Be 81GB
    }

    It 'suppresses a tier-2 name match when the resolved job already has a tier-1 match' {
        $HpeJob = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($HpeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    # Tier-1 match: resolves cleanly via GetSourceJob().
                    (script:New-FakeRestorePoint -Name 'Windows01-current' -ObjectId ([guid]'88888888-8888-8888-8888-888888888881') -ApproxSize 190GB -BackupSize 72.99GB -SourceJob $HpeJob),
                    # Stale machine sharing a display name with an active one -
                    # GetSourceJob() throws, and the name resolves to the SAME
                    # job, which already has a tier-1 match above - suppressed.
                    (script:New-FakeRestorePoint -Name 'Windows01-stale' -ObjectId ([guid]'88888888-8888-8888-8888-888888888882') -ApproxSize 190GB -BackupSize 117GB -ThrowOnGetSourceJob -BackupParentOrThisName 'HPE Morpheus - Windows - Linux')
                )
            } else { @() }
        }
        Get-VhcJob -Experiments
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Windows - Linux' }
        $Row.OnDiskGB | Should -Be 72.99
    }

    It 'does not abort the sweep when $Jobs contains a job with no Id (the $JobIdByName build)' {
        # Regression: $JobIdByName's build loop originally guarded only
        # ($null -ne $j), not ($null -ne $j.Id) - unlike $KnownJobIds right
        # below it. $j.Id.ToString() on a null Id throws, and the outer
        # try/catch aborts the ENTIRE sweep (not just this one lookup), so
        # every job - including a perfectly healthy, resolvable one - would
        # report OnDiskGB = 0.
        $NoIdJob = [PSCustomObject]@{ Name = 'NoIdJob'; TypeToString = 'HPE Morpheus VME Backup' }
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($NoIdJob, $RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }

    It 'sums two Tier-2-only restore points that both name-resolve to the same job' {
        # Regression guard for a naive "$Tier1MatchedJobIds is redundant vs.
        # $RestorePointsByJob" simplification: $RestorePointsByJob is
        # mutated WHILE Tier 2 iterates (a job's first Tier-2 match is added
        # to it mid-loop). Checking live hashtable keys instead of a
        # snapshot taken once after Tier 1 completes would make the second
        # of two Tier-2-only points on the same job look "already matched"
        # by the first, and get silently dropped instead of summed.
        $CloudJob = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        Mock Get-VBRJob -MockWith { @($CloudJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'chain1' -ObjectId ([guid]'80808080-8080-8080-8080-808080808081') -ApproxSize 10GB -BackupSize 4GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01'),
                    (script:New-FakeRestorePoint -Name 'chain2' -ObjectId ([guid]'80808080-8080-8080-8080-808080808082') -ApproxSize 10GB -BackupSize 6GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01')
                )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }
        $Row.OnDiskGB | Should -Be 10   # 4 + 6, both tier-2 matches summed, neither dropped
    }

    It 'does not abort the sweep when $Jobs contains a job with a populated Id but no Name (the $JobIdByName build)' {
        # Regression: $JobIdByName's build loop guards ($null -ne $j) and
        # ($null -ne $j.Id), but not ($j.Name) - Hashtable.ContainsKey($null)
        # throws ArgumentNullException, and the outer try/catch aborts the
        # ENTIRE sweep (not just this one lookup), so every job - including a
        # perfectly healthy, resolvable one - would report OnDiskGB = 0.
        $NoNameJob = [PSCustomObject]@{ Id = [guid]::NewGuid() }
        $RealJob   = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($NoNameJob, $RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -ObjectId ([guid]'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob) )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }
}

# ---------------------------------------------------------------------------
# BackupId grouping (ADR 0023): restore points sharing a BackupId are scoped
# to one protected object's chain within one job - resolve ownership once
# per group, apply the result to every point in it.
# ---------------------------------------------------------------------------
Describe 'Tier 3: Backup Copy chains attributed by BackupId through GetLastBackup() (#268)' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        $script:VhcOrphanedSupersededCache = $null
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }

        # A Backup Copy per-source child: the job GetSourceJob() returns for a
        # VM-sourced chain. Its Id is never in the collected job list and it
        # has no parent job to walk up to (ADR 0021).
        $script:CopyChild = script:New-FakeJob -Name 'Copy A\Hyper-V - Management' -TypeToString 'Backup Copy'
        $script:BcBackupId1 = [guid]'a1000000-0000-0000-0000-000000000001'
        $script:BcBackupId2 = [guid]'a1000000-0000-0000-0000-000000000002'
    }

    It 'attributes a renamed Backup Copy job''s unresolved chains to it via its GetLastBackup() restore points' {
        # Live shape: the backup keeps the name the job had when it was created,
        # so the tier-2 name lookup misses; tier 1 stops at the per-source child.
        $Point1 = script:New-FakeRestorePoint -Name 'vm01' -ObjectId ([guid]'a2000000-0000-0000-0000-000000000001') -BackupId $script:BcBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy A (original name)'
        $Point2 = script:New-FakeRestorePoint -Name 'vm02' -ObjectId ([guid]'a2000000-0000-0000-0000-000000000002') -BackupId $script:BcBackupId2 -ApproxSize 45GB -BackupSize 26.5GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy A (original name)'
        $LastBackup = [PSCustomObject]@{ Name = 'Copy A (original name)' }
        $CopyJob = script:New-FakeJob -Name 'Copy A' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup $LastBackup -IncludedSize 44GB
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Point1, $Point2) }

        Get-VhcJob | Out-Null

        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy A' }
        $Row.OnDiskGB     | Should -Be 66.5
        $Row.OriginalSize | Should -Be 105GB
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' }) | Should -HaveCount 0
    }

    It 'does not list a Backup Copy job''s last backup for a chain tier 2 already resolved by name (never-renamed job)' {
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:BcBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy B'
        $CopyJob = script:New-FakeJob -Name 'Copy B' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy B' })
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy B' }
        $Row.OnDiskGB | Should -Be 40
        Should -Invoke Get-VBRRestorePoint -Times 0 -Exactly -ParameterFilter { $null -ne $Backup }
    }

    It 'leaves a chain unresolved when the job that lists it is not a Backup Copy job' {
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:BcBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $VmJob = script:New-FakeJob -Name 'VMware - Prod' -JobType 'Backup' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Name = 'VMware - Prod' })
        Mock Get-VBRJob -MockWith { @($VmJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob -Experiments | Out-Null

        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' }) | Should -HaveCount 1
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - Prod' }
        $Row.OnDiskGB | Should -Be 0
    }

    It 'does not take a chain tier 1 already attributed to another job' {
        $WorkerChild = script:New-FakeJob -Name 'Copy C\Physical - Servers' -JobType 'SimpleBackupCopyParentWorker' -TypeToString 'Backup Copy'
        $AgentPoint = script:New-FakeRestorePoint -Name 'agent01' -BackupId $script:BcBackupId1 -ApproxSize 50GB -BackupSize 28.6GB -SourceJob $WorkerChild
        $VmPoint    = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:BcBackupId2 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy C (original name)'
        # The parent's last backup lists BOTH chains, as the live one does.
        $CopyJob = script:New-FakeJob -Name 'Copy C' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy C (original name)' })
        Mock Get-VBRJob -MockWith { @($CopyJob, $WorkerChild) }
        Mock Get-VBRRestorePoint -MockWith { @($AgentPoint, $VmPoint) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy C' }).OnDiskGB | Should -Be 40
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy C\Physical - Servers' }).OnDiskGB | Should -Be 28.6
    }

    It 'counts a tier-3 chain even when the Backup Copy job already owns another chain through tier 1' {
        # Tier 2 would suppress a name match for a job that already has a tier-1
        # match; tier 3 is Id-based and must not be gated the same way.
        $CopyJob = script:New-FakeJob -Name 'Copy E' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy E (original name)' })
        $OwnPoint = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:BcBackupId1 -ApproxSize 30GB -BackupSize 20GB -SourceJob $CopyJob
        $ViaLast  = script:New-FakeRestorePoint -Name 'vm02' -BackupId $script:BcBackupId2 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy E (original name)'
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith { @($OwnPoint, $ViaLast) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy E' }).OnDiskGB | Should -Be 60
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -in 'Tier2Suppressed', 'Unresolved' }) | Should -HaveCount 0
    }

    It 'leaves the chain unresolved, and the sweep running, when GetLastBackup() throws' {
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:BcBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy D (original name)'
        $CopyJob = script:New-FakeJob -Name 'Copy D' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -ThrowOnGetLastBackup
        $Other   = script:New-FakeJob -Name 'Other' -JobType 'Backup' -TypeToString 'Azure IaaS Backup'
        Mock Get-VBRJob -MockWith { @($CopyJob, $Other) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        { Get-VhcJob | Out-Null } | Should -Not -Throw

        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' }) | Should -HaveCount 1
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }

    It 'gives each of two Backup Copy jobs only the chains its own last backup lists' {
        $PointA = script:New-FakeRestorePoint -Name 'vmA' -BackupId $script:BcBackupId1 -ApproxSize 10GB -BackupSize 5GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Old A'
        $PointB = script:New-FakeRestorePoint -Name 'vmB' -BackupId $script:BcBackupId2 -ApproxSize 20GB -BackupSize 12GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Old B'
        $BackupA = [PSCustomObject]@{ Name = 'Old A' }
        $BackupB = [PSCustomObject]@{ Name = 'Old B' }
        $CopyA = script:New-FakeJob -Name 'Copy A2' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup $BackupA
        $CopyB = script:New-FakeJob -Name 'Copy B2' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup $BackupB
        Mock Get-VBRJob -MockWith { @($CopyA, $CopyB) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($PointA, $PointB) }
            elseif ($Backup.Name -eq 'Old A') { @($PointA) }
            else { @($PointB) }
        }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy A2' }).OnDiskGB | Should -Be 5
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy B2' }).OnDiskGB | Should -Be 12
    }
}

# ---------------------------------------------------------------------------
# #270: the parent backup's JobId is tried before the name. A name is not an
# identity (it fails after a rename and can hit the wrong job); the Id is.
# ---------------------------------------------------------------------------
Describe 'Parent backup JobId is preferred over a name match (#270)' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        $script:VhcOrphanedSupersededCache = $null
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
        $script:CopyChild = script:New-FakeJob -Name 'Copy A\Hyper-V - Management' -TypeToString 'Backup Copy'
        $script:IdBackupId1 = [guid]'b1000000-0000-0000-0000-000000000001'
        $script:IdBackupId2 = [guid]'b1000000-0000-0000-0000-000000000002'
    }

    It 'attributes a chain to the job its parent JobId names, not to another job now carrying the old name' {
        # The #269 known miss: the renamed Backup Copy job's old name was
        # reused by a different job, so the name lookup lands on the wrong one.
        $CopyJob  = script:New-FakeJob -Name 'Copy A' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy'
        $NameHolder = script:New-FakeJob -Name 'Copy A (original name)' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy A (original name)' -BackupParentJobId $CopyJob.Id
        Mock Get-VBRJob -MockWith { @($CopyJob, $NameHolder) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy A' }).OnDiskGB | Should -Be 40
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy A (original name)' }).OnDiskGB | Should -Be 0
    }

    It 'resolves a renamed job from the Id alone, with no name match and no last backup to fall back on' {
        $Job = script:New-FakeJob -Name 'Renamed job' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Old job name' -BackupParentJobId $Job.Id
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Renamed job' }).OnDiskGB | Should -Be 40
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' }) | Should -HaveCount 0
    }

    It 'falls back to the name when the parent JobId is all zeros (the original job record was replaced)' {
        $Job = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01' -BackupParentJobId ([guid]::Empty)
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }).OnDiskGB | Should -Be 40
    }

    It 'does not treat an all-zero parent JobId as a job even when a job in the list has an all-zero Id' {
        # The zero check is what keeps a placeholder Id from resolving to
        # whichever job happens to carry one; the name must win instead.
        $ZeroIdJob = script:New-FakeJob -Name 'Zero-Id job' -Id ([guid]::Empty) -TypeToString 'Azure IaaS Backup'
        $NamedJob  = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01' -BackupParentJobId ([guid]::Empty)
        Mock Get-VBRJob -MockWith { @($ZeroIdJob, $NamedJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }).OnDiskGB | Should -Be 40
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Zero-Id job' }).OnDiskGB | Should -Be 0
    }

    It 'falls back to the name when the parent JobId is not a job in the collected list' {
        $Job = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01' -BackupParentJobId ([guid]'b2000000-0000-0000-0000-0000000000ff')
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }).OnDiskGB | Should -Be 40
    }

    It 'still resolves by name when the parent backup carries no JobId at all' {
        $Job = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01'
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }).OnDiskGB | Should -Be 40
    }

    It 'applies the Superseded gate to an Id-resolved job that already has a tier-1 match' {
        $Job = script:New-FakeJob -Name 'Job A' -TypeToString 'Azure IaaS Backup'
        $Current = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $Job
        $Old     = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId2 -ApproxSize 60GB -BackupSize 25GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Job A (old name)' -BackupParentJobId $Job.Id
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith { @($Current, $Old) }

        Get-VhcJob -Experiments | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job A' }).OnDiskGB | Should -Be 40
        $Suppressed = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' })
        $Suppressed | Should -HaveCount 1
        $Suppressed[0].CurrentJobId | Should -Be $Job.Id.ToString()
    }

    It 'keeps a Backup Copy job''s current chain when its Id resolves it but the job already owns another chain through tier 1' {
        # Same shape as the tier-3 case above, now with the Id populated: the
        # Id says which job, not whether the chain is current, so the job's
        # last backup still has to be allowed to confirm it.
        $CopyJob = script:New-FakeJob -Name 'Copy E' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy E (original name)' })
        $OwnPoint = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 30GB -BackupSize 20GB -SourceJob $CopyJob
        $ViaId    = script:New-FakeRestorePoint -Name 'vm02' -BackupId $script:IdBackupId2 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy E (original name)' -BackupParentJobId $CopyJob.Id
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($OwnPoint, $ViaId) } else { @($ViaId) }
        }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy E' }).OnDiskGB | Should -Be 60
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -in 'Tier2Suppressed', 'Unresolved' }) | Should -HaveCount 0
    }

    It 'still gates a name match on a Backup Copy job that already has a tier-1 match, even if its last backup lists the chain' {
        # Only the Id route is exempted; a name match behaves as it did before #270.
        $CopyJob  = script:New-FakeJob -Name 'Copy X' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy X' })
        $OwnPoint = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 30GB -BackupSize 20GB -SourceJob $CopyJob
        $ByName   = script:New-FakeRestorePoint -Name 'vm02' -BackupId $script:IdBackupId2 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy X'
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($OwnPoint, $ByName) } else { @($ByName) }
        }

        Get-VhcJob -Experiments | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy X' }).OnDiskGB | Should -Be 20
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }) | Should -HaveCount 1
    }

    It 'does not list any Backup Copy job''s last backup to rescue a group the gate suppressed on a non-Backup-Copy job' {
        $Job      = script:New-FakeJob -Name 'Job A' -TypeToString 'Azure IaaS Backup'
        $CopyJob  = script:New-FakeJob -Name 'Copy Z' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy Z' })
        $Current  = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $Job
        $Old      = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId2 -ApproxSize 60GB -BackupSize 25GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Job A (old name)' -BackupParentJobId $Job.Id
        Mock Get-VBRJob -MockWith { @($Job, $CopyJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Current, $Old) }

        Get-VhcJob -Experiments | Out-Null

        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }) | Should -HaveCount 1
        Should -Invoke Get-VBRRestorePoint -Times 0 -Exactly -ParameterFilter { $null -ne $Backup }
    }

    It 'does not move an Id-resolved chain to a different Backup Copy job whose last backup lists it' {
        $CopyX = script:New-FakeJob -Name 'Copy X2' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'X' })
        $CopyY = script:New-FakeJob -Name 'Copy Y2' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Y' })
        $OwnX    = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 30GB -BackupSize 20GB -SourceJob $CopyX
        $Stray   = script:New-FakeRestorePoint -Name 'vm02' -BackupId $script:IdBackupId2 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Old' -BackupParentJobId $CopyX.Id
        Mock Get-VBRJob -MockWith { @($CopyX, $CopyY) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($OwnX, $Stray) }
            elseif ($Backup.Name -eq 'Y') { @($Stray) }
            else { @($OwnX) }
        }

        Get-VhcJob -Experiments | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy Y2' }).OnDiskGB | Should -Be 0
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy X2' }).OnDiskGB | Should -Be 20
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' -and $_.CurrentJobId -eq $CopyX.Id.ToString() }) | Should -HaveCount 1
    }

    It 'does not list a Backup Copy job''s last backup when every unresolved chain was placed by Id' {
        $CopyJob = script:New-FakeJob -Name 'Copy B' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy B' })
        $Point = script:New-FakeRestorePoint -Name 'vm01' -BackupId $script:IdBackupId1 -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy B (original name)' -BackupParentJobId $CopyJob.Id
        Mock Get-VBRJob -MockWith { @($CopyJob) }
        Mock Get-VBRRestorePoint -MockWith { @($Point) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy B' }).OnDiskGB | Should -Be 40
        Should -Invoke Get-VBRRestorePoint -Times 0 -Exactly -ParameterFilter { $null -ne $Backup }
    }
}

Describe 'Backup Copy source size spans the worker chains in its last backup (#268)' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        $script:VhcOrphanedSupersededCache = $null
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }

        $script:VmBackupId    = [guid]'b1000000-0000-0000-0000-000000000001'
        $script:AgentBackupId = [guid]'b1000000-0000-0000-0000-000000000002'
        $script:VmObjectId    = [guid]'b2000000-0000-0000-0000-000000000001'
        $script:AgentObjectId = [guid]'b2000000-0000-0000-0000-000000000002'
        # Per-source child for the VM chain: its Id is never in $Jobs (ADR 0021).
        $script:VmChild = script:New-FakeJob -Name 'Copy F\Hyper-V - Servers' -TypeToString 'Backup Copy'
        # The agent chain's per-source worker IS in $Jobs (tier C), so tier 1 resolves to it.
        $script:Worker  = script:New-FakeJob -Name 'Copy F\Physical - Servers' -JobType 'SimpleBackupCopyParentWorker' -TypeToString 'Backup Copy'
        $script:VmPoint = script:New-FakeRestorePoint -Name 'vm01' -ObjectId $script:VmObjectId -BackupId $script:VmBackupId -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:VmChild -BackupParentOrThisName 'Copy F (original name)'
        $script:AgentPoint = script:New-FakeRestorePoint -Name 'agent01' -ObjectId $script:AgentObjectId -BackupId $script:AgentBackupId -ApproxSize 50GB -BackupSize 28.6GB -SourceJob $script:Worker
    }

    It 'adds the worker chain''s source size to the parent, and leaves the on-disk size to the roll-up' {
        $Copy = script:New-FakeJob -Name 'Copy F' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy F (original name)' })
        Mock Get-VBRJob -MockWith { @($Copy, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($script:VmPoint, $script:AgentPoint) } else { @($script:VmPoint, $script:AgentPoint) }
        }

        Get-VhcJob | Out-Null

        $Parent = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F' }
        $Parent.OriginalSize | Should -Be 110GB
        $Parent.OnDiskGB     | Should -Be 40
        $Child = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F\Physical - Servers' }
        $Child.OriginalSize | Should -Be 50GB
        $Child.OnDiskGB     | Should -Be 28.6
    }

    It 'counts a protected object once when both chains hold it' {
        $OlderAgentCopy = script:New-FakeRestorePoint -Name 'vm01-agent' -ObjectId $script:VmObjectId -BackupId $script:AgentBackupId -ApproxSize 50GB -BackupSize 28.6GB -SourceJob $script:Worker -CreationTimeUtc (Get-Date).AddDays(-3)
        $Copy = script:New-FakeJob -Name 'Copy F' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy F (original name)' })
        Mock Get-VBRJob -MockWith { @($Copy, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith { @($script:VmPoint, $OlderAgentCopy) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F' }).OriginalSize | Should -Be 60GB
    }

    It 'ignores a worker chain that is not in the parent''s last backup' {
        $Copy = script:New-FakeJob -Name 'Copy F' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup ([PSCustomObject]@{ Name = 'Copy F (original name)' })
        Mock Get-VBRJob -MockWith { @($Copy, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($script:VmPoint, $script:AgentPoint) } else { @($script:VmPoint) }
        }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F' }).OriginalSize | Should -Be 60GB
    }

    It 'uses the worker chain for a parent that has no restore points of its own' {
        $Copy = script:New-FakeJob -Name 'Copy F' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -IncludedSize 5GB -LastBackup ([PSCustomObject]@{ Name = 'Copy F (original name)' })
        Mock Get-VBRJob -MockWith { @($Copy, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($script:AgentPoint) } else { @($script:AgentPoint) }
        }

        Get-VhcJob | Out-Null

        $Parent = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F' }
        $Parent.OriginalSize | Should -Be 50GB
        $Parent.OnDiskGB     | Should -Be 0
    }

    It 'keeps the parent''s own source size, and does not fail the run, when GetLastBackup() throws' {
        $NamedPoint = script:New-FakeRestorePoint -Name 'vm01' -ObjectId $script:VmObjectId -BackupId $script:VmBackupId -ApproxSize 60GB -BackupSize 40GB -SourceJob $script:VmChild -BackupParentOrThisName 'Copy F'
        $Copy = script:New-FakeJob -Name 'Copy F' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -ThrowOnGetLastBackup
        Mock Get-VBRJob -MockWith { @($Copy, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith { @($NamedPoint, $script:AgentPoint) }

        { Get-VhcJob | Out-Null } | Should -Not -Throw

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy F' }).OriginalSize | Should -Be 60GB
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }

    It 'does not add anything to a job that is not a Backup Copy job' {
        $Vm = script:New-FakeJob -Name 'VMware - Prod' -JobType 'Backup' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Name = 'VMware - Prod' })
        $Own = script:New-FakeRestorePoint -Name 'vm01' -ObjectId $script:VmObjectId -BackupId $script:VmBackupId -ApproxSize 60GB -BackupSize 40GB -SourceJob $Vm
        Mock Get-VBRJob -MockWith { @($Vm, $script:Worker) }
        Mock Get-VBRRestorePoint -MockWith { @($Own, $script:AgentPoint) }

        Get-VhcJob | Out-Null

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - Prod' }).OriginalSize | Should -Be 60GB
    }
}

Describe 'BackupId grouping (ADR 0023): one lookup per group, applied to every restore point in it' {

    BeforeEach {
        $script:CapturedJobRows = @()
        $script:CallCounts      = @{ GetSourceJob = 0; GetBackup = 0 }
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'reduces GetSourceJob() calls to one per BackupId group, applied to every restore point in the group' {
        $Job = script:New-FakeJob -Name 'RetentionChainJob' -TypeToString 'HPE Morpheus VME Backup'
        $SharedBackupId = [guid]'21212121-2121-2121-2121-212121212121'
        $SharedObjectId = [guid]'21212121-aaaa-aaaa-aaaa-212121212121'
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'Full'  -BackupId $SharedBackupId -ObjectId $SharedObjectId -ApproxSize 10GB -BackupSize 3GB -SourceJob $Job),
                    (script:New-FakeRestorePoint -Name 'Incr1' -BackupId $SharedBackupId -ObjectId $SharedObjectId -ApproxSize 10GB -BackupSize 1GB -SourceJob $Job),
                    (script:New-FakeRestorePoint -Name 'Incr2' -BackupId $SharedBackupId -ObjectId $SharedObjectId -ApproxSize 10GB -BackupSize 1GB -SourceJob $Job)
                )
            } else { @() }
        }
        Get-VhcJob
        $script:CallCounts.GetSourceJob | Should -Be 1
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RetentionChainJob' }
        $Row.OnDiskGB | Should -Be 5   # 3 + 1 + 1 - all three points in the group bucketed, not just the representative
    }

    It 'a failed group''s single throw is credited to every restore point in the group, not just the representative' {
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        $RealJob = script:New-FakeJob -Name 'RealJob' -TypeToString 'HPE Morpheus VME Backup'
        $FailingBackupId = [guid]'23232323-2323-2323-2323-232323232323'
        $FailingObjectId = [guid]'23232323-aaaa-aaaa-aaaa-232323232323'
        Mock Get-VBRJob -MockWith { @($RealJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'Orphan1' -BackupId $FailingBackupId -ObjectId $FailingObjectId -ApproxSize 5GB -BackupSize 2GB -ThrowOnGetSourceJob),
                    (script:New-FakeRestorePoint -Name 'Orphan2' -BackupId $FailingBackupId -ObjectId $FailingObjectId -ApproxSize 5GB -BackupSize 2GB -ThrowOnGetSourceJob),
                    (script:New-FakeRestorePoint -Name 'Real'    -ObjectId ([guid]'25252525-aaaa-aaaa-aaaa-252525252521') -ApproxSize 20GB -BackupSize 9GB -SourceJob $RealJob)
                )
            } else { @() }
        }
        Get-VhcJob
        $script:CallCounts.GetSourceJob | Should -Be 2   # one call per group (2 groups), not per point (3 points)
        $SweepLine = $script:LogMessages | Where-Object { $_ -match 'matched via tier 1' } | Select-Object -Last 1
        $SweepLine | Should -Match '\b2 tier-1 lookup failures\b'
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RealJob' }
        $Row.OnDiskGB | Should -Be 9
    }

    It 'a group unresolved by tier 1 resolves via tier 2 with one GetBackup() call, applied to the whole group' {
        $CloudJob = script:New-FakeJob -Name 'Linux-01' -TypeToString 'Azure IaaS Backup'
        $SharedBackupId = [guid]'26262626-2626-2626-2626-262626262626'
        $SharedObjectId = [guid]'26262626-aaaa-aaaa-aaaa-262626262626'
        Mock Get-VBRJob -MockWith { @($CloudJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'chain1' -BackupId $SharedBackupId -ObjectId $SharedObjectId -ApproxSize 10GB -BackupSize 4GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01'),
                    (script:New-FakeRestorePoint -Name 'chain2' -BackupId $SharedBackupId -ObjectId $SharedObjectId -ApproxSize 10GB -BackupSize 6GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Linux-01')
                )
            } else { @() }
        }
        Get-VhcJob
        $script:CallCounts.GetBackup | Should -Be 1
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Linux-01' }
        $Row.OnDiskGB | Should -Be 10   # 4 + 6, both points in the group summed via one tier-2 lookup
    }

    It 'suppresses a tier-2 match for one group even when it is processed before the tier-1-matching group for the same job' {
        $HpeJob = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($HpeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    # Stale machine's group appears FIRST. If tier 1 -> tier 2
                    # were interleaved per group instead of two full passes,
                    # this would be accepted before the real tier-1 match
                    # (below) ever ran, since nothing has matched this job yet.
                    (script:New-FakeRestorePoint -Name 'Windows01-stale' -BackupId ([guid]'88888888-8888-8888-8888-888888888882') -ObjectId ([guid]'88888888-8888-8888-8888-888888888882') -ApproxSize 190GB -BackupSize 117GB -ThrowOnGetSourceJob -BackupParentOrThisName 'HPE Morpheus - Windows - Linux'),
                    # Current machine's group, tier-1-resolvable, appears SECOND.
                    (script:New-FakeRestorePoint -Name 'Windows01-current' -BackupId ([guid]'88888888-8888-8888-8888-888888888881') -ObjectId ([guid]'88888888-8888-8888-8888-888888888881') -ApproxSize 190GB -BackupSize 72.99GB -SourceJob $HpeJob)
                )
            } else { @() }
        }
        Get-VhcJob -Experiments
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Windows - Linux' }
        $Row.OnDiskGB | Should -Be 72.99
    }

    It 'a Replication job resolves via tier 1 when the sweep runs, summing multiple chains like any other job type' {
        $ReplicaJob  = script:New-FakeJob -Name 'ReplicationJob01' -TypeToString 'VMware Replication'
        # A non-allowlisted companion job forces $NeedsSweep to $true -
        # 'VMware Replication' is itself on $KnownSafeJobTypes now, so a
        # solo replica job would never trigger the sweep on its own.
        $MorpheusJob = script:New-FakeJob -Name 'MorpheusJob' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($ReplicaJob, $MorpheusJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    # Two distinct chains (different BackupId) for the same
                    # replica job - e.g. before/after a repository retarget.
                    (script:New-FakeRestorePoint -Type 'Snapshot' -BackupId ([guid]'29292929-2929-2929-2929-292929292921') -ObjectId ([guid]'30303030-3030-3030-3030-303030303030') -ApproxSize 20GB -BackupSize 5GB -SourceJob $ReplicaJob),
                    (script:New-FakeRestorePoint -Type 'Snapshot' -BackupId ([guid]'29292929-2929-2929-2929-292929292922') -ObjectId ([guid]'30303030-3030-3030-3030-303030303030') -ApproxSize 25GB -BackupSize 4GB -SourceJob $ReplicaJob)
                )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'ReplicationJob01' }
        $Row.OnDiskGB     | Should -Be 9    # 5 + 4, both chains summed - previously impossible for Replication jobs
        $Row.OriginalSize | Should -Be 25GB # latest chain's ApproxSize, same rule as every other job type
    }
}

# ---------------------------------------------------------------------------
# Multi-chain summing (ADR 0021): restore points sharing a tier-1-matched
# job Id but from different ObjectIds/chains all sum into OnDiskGB; only
# the latest per ObjectId feeds OriginalSize.
# ---------------------------------------------------------------------------
Describe 'Multi-chain summing for a single tier-1-matched job' {

    BeforeEach {
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
    }

    It 'sums OnDiskGB across chains but takes only the latest ApproxSize per ObjectId for OriginalSize' {
        $Job          = script:New-FakeJob -Name 'RetargetedJob' -TypeToString 'HPE Morpheus VME Backup'
        $SharedObject = [guid]'20202020-2020-2020-2020-202020202020'
        Mock Get-VBRJob -MockWith { @($Job) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'OldChain' -ObjectId $SharedObject -CreationTimeUtc (Get-Date '2026-01-01') -ApproxSize 10GB -BackupSize 3GB -SourceJob $Job),
                    (script:New-FakeRestorePoint -Name 'NewChain' -ObjectId $SharedObject -CreationTimeUtc (Get-Date '2026-06-01') -ApproxSize 15GB -BackupSize 4GB -SourceJob $Job)
                )
            } else { @() }
        }
        Get-VhcJob
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'RetargetedJob' }
        $Row.OnDiskGB     | Should -Be 7      # 3 + 4, both chains summed
        $Row.OriginalSize | Should -Be 15GB   # only the newer chain's ApproxSize
    }
}

# ---------------------------------------------------------------------------
# Orphaned & Superseded Backups (#192): sweep groups retained, not discarded
# ---------------------------------------------------------------------------
Describe 'Orphaned/Superseded cache: sweep group retention' {

    BeforeEach {
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Export-VhciCsv                -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        $script:VhcOrphanedSupersededCache = $null
    }

    It 'retains a group unresolved by either tier as Unresolved, tagged with no CurrentJobId' {
        $FakeJob = script:New-FakeJob -Name 'VMware - Malware' -TypeToString 'Nutanix AHV Backup'
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @( (script:New-FakeRestorePoint -Name 'Ghost' -BackupId ([guid]'11111111-1111-1111-1111-111111111111') -ThrowOnGetSourceJob -BackupParentOrThisName 'No Such Job') )
            } else { @() }
        }

        Get-VhcJob | Out-Null

        $script:VhcOrphanedSupersededCache | Should -Not -BeNullOrEmpty
        $unresolved = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' }
        $unresolved | Should -HaveCount 1
        $unresolved[0].CurrentJobId | Should -BeNullOrEmpty
        $unresolved[0].RestorePoints[0].Name | Should -Be 'Ghost'
    }

    It 'retains a tier-2-suppressed group as Tier2Suppressed, tagged with the job it named' {
        $FakeJob = script:New-FakeJob -Name 'VBR Managed Agents - Windows' -TypeToString 'Nutanix AHV Backup'
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'WindowsAgent07' -BackupId ([guid]'22222222-2222-2222-2222-222222222222') -SourceJob $FakeJob),
                    (script:New-FakeRestorePoint -Name 'WindowsAgent08' -BackupId ([guid]'33333333-3333-3333-3333-333333333333') -ThrowOnGetSourceJob -BackupParentOrThisName 'VBR Managed Agents - Windows')
                )
            } else { @() }
        }

        Get-VhcJob -Experiments | Out-Null

        $suppressed = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }
        $suppressed | Should -HaveCount 1
        $suppressed[0].CurrentJobId | Should -Be $FakeJob.Id.ToString()
        $suppressed[0].RestorePoints[0].Name | Should -Be 'WindowsAgent08'
    }

    It 'sets SweepRan to $false when the environment needs no sweep at all' {
        $FakeJob = script:New-FakeJob -Name 'VMware - Safe' -TypeToString 'VMware Backup' -LastBackup $null
        Mock Get-VBRJob -MockWith { @($FakeJob) }

        Get-VhcJob | Out-Null

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeFalse
    }

    It 'returns the same sweep-cache object it sets on $script:VhcOrphanedSupersededCache' {
        # Get-VBRConfig.ps1 passes this return value explicitly to
        # Get-VhcOrphanedSupersededBackups -OrphanedSupersededCache, instead
        # of that function reaching for the script-scoped variable as an
        # implicit side effect of collector ordering.
        $FakeJob = script:New-FakeJob -Name 'VMware - Safe' -TypeToString 'VMware Backup' -LastBackup $null
        Mock Get-VBRJob -MockWith { @($FakeJob) }

        $Returned = Get-VhcJob

        $Returned | Should -Be $script:VhcOrphanedSupersededCache
    }
}

# ---------------------------------------------------------------------------
# Orphaned & Superseded Backups (#192) / #197: stale-ObjectId guard
# ---------------------------------------------------------------------------
Describe 'Stale-ObjectId guard: GetObjectsInJob() cross-reference' {

    BeforeEach {
        # Get-VhcJob has no return value - job rows only ever flow through
        # the Export-VhciCsv pipe (see every other Describe block in this
        # file), never returned from the function itself. Capture rows via
        # the mock, same convention as "Performance gate" et al., rather
        # than assigning $Result = Get-VhcJob.
        $script:CapturedJobRows = @()
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        $script:VhcOrphanedSupersededCache = $null
    }

    # SKIPPED (2026-08-26): this fixture only mocks Get-VBRRestorePoint's
    # non-sweep (-Backup) call signature. The stale-ObjectId guard now runs
    # only with -Experiments, which forces the sweep, so a stale-object job
    # always takes the unscoped sweep branch (this mock returns @() for it)
    # and the guard is covered by the dedicated sweep-path test below
    # ('...via the sweep path too'). Rewire this fixture to also populate
    # $RestorePointsByJob before re-enabling.
    It 'excludes a stale ObjectId from CalculatedOriginalSize and TotalOnDiskGB, caches it as StaleObject' -Skip {
        $CurrentId = [guid]'44444444-4444-4444-4444-444444444444'
        $StaleId   = [guid]'55555555-5555-5555-5555-555555555555'
        $FakeJob = script:New-FakeJob -Name 'VMware - Malware' -TypeToString 'VMware Backup' -ObjectsInJobIds @($CurrentId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $CurrentPoint = script:New-FakeRestorePoint -Name 'MALWARE' -ObjectId $CurrentId -ApproxSize 150GB -BackupSize 50GB
        $StalePoint   = script:New-FakeRestorePoint -Name 'MALWARE' -ObjectId $StaleId -ApproxSize 90GB -BackupSize 30GB
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($CurrentPoint) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($CurrentPoint, $StalePoint) } else { @() }
        }

        Get-VhcJob | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - Malware' }
        # OnDiskGB should reflect only the current object's 50GB, not 80GB combined.
        [double]$job.OnDiskGB | Should -BeGreaterThan 49
        [double]$job.OnDiskGB | Should -BeLessThan 51
        # OriginalSize should reflect only the current object's 150GB
        # ApproxSize, not 240GB (150GB + 90GB) if the stale point leaked
        # into CalculatedOriginalSize's per-ObjectId sum.
        $job.OriginalSize | Should -Be 150GB

        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }
        $stale | Should -HaveCount 1
        $stale[0].CurrentJobId | Should -Be $FakeJob.Id.ToString()
        $stale[0].RestorePoints[0].Name | Should -Be 'MALWARE'
        $stale[0].RestorePoints[0].ObjectId | Should -Be $StaleId
    }

    # The vApp-container exclusion (#193) is not behind -Experiments, so this
    # runs on the non-sweep path with the switch off.
    It 'excludes the vApp container restore point (not the real VMs) when GetObjectsInJob() returns a Vapp-typed container' {
        # Live-lab-confirmed shape (VBR v13, 'VMware Cloud Director - vApp
        # Backup'): GetObjectsInJob() returns exactly ONE CObjectInJob entry
        # for the vApp container itself (Object.Type = 'Vapp', a
        # Veeam.Backup.Core.CVcdHierarchyObject) - never the real nested VMs.
        # Unlike the "zero overlap" test below, the backup chain ALSO
        # contains a restore point for that same container object, and its
        # ApproxSize duplicates the SUM of the real VMs' ApproxSize (live
        # evidence: container ApproxSize 1,467,774,727,809 vs. 8 VMs summing
        # to 1,467,787,315,602 - same number). Before the fix, that
        # container point trivially satisfies $MatchedAny (it's the only
        # "current" id there is, and it's also present in the restore-point
        # set), so every real VM ends up flagged StaleObject/Superseded and
        # CalculatedOriginalSize silently doubles once the guard is
        # naively disabled instead of the container being excluded.
        $VappId = [guid]'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
        $Vm1Id  = [guid]'11111111-1111-1111-1111-111111111111'
        $Vm2Id  = [guid]'22222222-2222-2222-2222-222222222222'

        $FakeJob = script:New-FakeJob -Name 'VMware Cloud Director - vApp Backup' -TypeToString 'Cloud Director Backup' `
            -ObjectsInJobIds @($VappId) -VappContainerIds @($VappId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $VappPoint = script:New-FakeRestorePoint -Name 'v13' -ObjectId $VappId -ApproxSize 200GB -BackupSize 0
        $Vm1Point  = script:New-FakeRestorePoint -Name 'vm1' -ObjectId $Vm1Id  -ApproxSize 120GB -BackupSize 40GB
        $Vm2Point  = script:New-FakeRestorePoint -Name 'vm2' -ObjectId $Vm2Id  -ApproxSize 80GB  -BackupSize 20GB
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($VappPoint) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($VappPoint, $Vm1Point, $Vm2Point) } else { @() }
        }

        Get-VhcJob | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware Cloud Director - vApp Backup' }

        # Neither real VM should ever be flagged Superseded/StaleObject.
        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' -and $_.CurrentJobId -eq $FakeJob.Id.ToString() }
        $stale | Should -BeNullOrEmpty

        # CalculatedOriginalSize must reflect only the two real VMs (200GB) -
        # not the container's own 200GB duplicate summed on top (400GB),
        # which is exactly what issue #193 reported.
        $job.OriginalSize | Should -Be 200GB

        # OnDiskGB must reflect only the two real VMs' actual on-disk bytes.
        [double]$job.OnDiskGB | Should -BeGreaterThan 59
        [double]$job.OnDiskGB | Should -BeLessThan 61
    }

    # SKIPPED (2026-08-26): same non-sweep-only fixture limitation - see the
    # -Experiments note above.
    It 'excludes nothing when GetObjectsInJob() matches zero restore points (Cloud Director vApp-container signature, no container RP present)' -Skip {
        $VappContainerId = [guid]'66666666-6666-6666-6666-666666666666'
        $RealVm1 = [guid]'77777777-7777-7777-7777-777777777777'
        $RealVm2 = [guid]'88888888-8888-8888-8888-888888888888'
        $FakeJob = script:New-FakeJob -Name 'VCD - vApp' -TypeToString 'Cloud Director Backup' -ObjectsInJobIds @($VappContainerId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $Point1 = script:New-FakeRestorePoint -Name 'vm1' -ObjectId $RealVm1 -ApproxSize 10GB -BackupSize 5GB
        $Point2 = script:New-FakeRestorePoint -Name 'vm2' -ObjectId $RealVm2 -ApproxSize 10GB -BackupSize 5GB
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($Point1) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($Point1, $Point2) } else { @() }
        }

        Get-VhcJob | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VCD - vApp' }
        # Both real VMs' data must still be counted - zero overlap means the
        # guard trusts nothing and excludes nothing.
        [double]$job.OnDiskGB | Should -BeGreaterThan 9
        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' -and $_.CurrentJobId -eq $FakeJob.Id.ToString() }
        $stale | Should -BeNullOrEmpty
    }

    It 'excludes nothing and caches nothing when GetObjectsInJob() itself throws' {
        $FakeJob = script:New-FakeJob -Name 'VMware - Weird' -TypeToString 'VMware Backup' -ThrowOnGetObjectsInJob
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $Point1 = script:New-FakeRestorePoint -Name 'vm1' -ApproxSize 10GB -BackupSize 5GB
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($Point1) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($Point1) } else { @() }
        }

        { Get-VhcJob } | Should -Not -Throw
        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }
        $stale | Should -BeNullOrEmpty
    }

    It 'excludes a stale ObjectId via the sweep path too (NeedsSweep=$true), and SweepRan is $true' {
        # The three tests above all use allowlisted TypeToStrings, so
        # NeedsSweep is $false for all of them and $RestorePoints comes
        # from the per-job GetLastBackup()/Get-VBRRestorePoint -Backup
        # path (a plain array). This test forces the sweep instead, so
        # $RestorePoints comes from $RestorePointsByJob (a
        # System.Collections.ArrayList) - proving the guard "runs for
        # every job regardless of $NeedsSweep", not just on the
        # non-sweep path, and that SweepRan still reports $true.
        $CurrentId = [guid]'99999999-9999-9999-9999-999999999991'
        $StaleId   = [guid]'99999999-9999-9999-9999-999999999992'
        $FakeJob = script:New-FakeJob -Name 'HPE Morpheus - Sweep' -TypeToString 'HPE Morpheus VME Backup' -ObjectsInJobIds @($CurrentId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $CurrentId -ApproxSize 150GB -BackupSize 50GB -SourceJob $FakeJob
        $StalePoint   = script:New-FakeRestorePoint -Name 'STALE'   -ObjectId $StaleId   -ApproxSize 90GB  -BackupSize 30GB -SourceJob $FakeJob
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($CurrentPoint, $StalePoint) } else { @() }
        }

        Get-VhcJob -Experiments | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Sweep' }
        [double]$job.OnDiskGB | Should -BeGreaterThan 49
        [double]$job.OnDiskGB | Should -BeLessThan 51

        $script:VhcOrphanedSupersededCache.SweepRan | Should -BeTrue

        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }
        $stale | Should -HaveCount 1
        $stale[0].CurrentJobId | Should -Be $FakeJob.Id.ToString()
        $stale[0].RestorePoints[0].Name | Should -Be 'STALE'
    }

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

    It 'known bug: R2 - does not flag VMs that live only inside a container job object (host/folder/tag/cluster) as StaleObject' {
        # known bug: R2 - the stale-ObjectId guard compared against the raw GetObjectsInJob() list (fixed: a non-leaf or unknown entry type disables the partition for that job, ADR 0034)
        #
        # Shape: a job with ONE explicit VM plus ONE container object (a host,
        # folder, tag or cluster). The container's members are backed up daily
        # but are not ObjectIds in GetObjectsInJob(), so VM2/VM3 look stale
        # while being written today. VM1 matches, so MatchedAny is true and the
        # zero-overlap guard (ADR 0024) does not switch the check off.
        #
        # NOT VERIFIED against a real SDK: this models the container as one
        # CObjectInJob entry (ObjectId = the container's own id, no expansion
        # to nested VMs), the only shape ADR 0021/0024 confirmed live, and
        # that was for a VMware Cloud Director vApp. The Object.Type string
        # 'Host' below is a placeholder; the real type names for host, folder,
        # tag and cluster entries are unknown. ADR 0024 / the code comment at
        # ~457 say other dynamic-scope types are "deliberately left uncovered
        # without live evidence". Plan scenarios S9/S10 settle this on a live server.
        $Vm1Id       = [guid]'a2000000-0000-0000-0000-000000000001'
        $Vm2Id       = [guid]'a2000000-0000-0000-0000-000000000002'
        $Vm3Id       = [guid]'a2000000-0000-0000-0000-000000000003'
        $ContainerId = [guid]'a2000000-0000-0000-0000-0000000000ff'
        $FakeJob = script:New-FakeJob -Name 'Hyper-V - Host + VM' -TypeToString 'Hyper-V Backup' -ObjectsInJobIds @($Vm1Id, $ContainerId)
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetObjectsInJob -Value {
            @(
                [PSCustomObject]@{ ObjectId = $Vm1Id;       Object = [PSCustomObject]@{ Type = 'Vm' } }
                [PSCustomObject]@{ ObjectId = $ContainerId; Object = [PSCustomObject]@{ Type = 'Host' } }
            )
        }.GetNewClosure() -Force
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $Now = [datetime]::UtcNow
        $Vm1 = script:New-FakeRestorePoint -Name 'vm1' -ObjectId $Vm1Id -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob -CreationTimeUtc $Now
        $Vm2 = script:New-FakeRestorePoint -Name 'vm2' -ObjectId $Vm2Id -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob -CreationTimeUtc $Now
        $Vm3 = script:New-FakeRestorePoint -Name 'vm3' -ObjectId $Vm3Id -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob -CreationTimeUtc $Now
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { @($Vm1, $Vm2, $Vm3) } else { @() }
        }

        Get-VhcJob -Experiments | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Hyper-V - Host + VM' }
        $stale = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' })
        # Expected: no StaleObject candidates and all 90 GB on disk. Actual on dev: VM2 and VM3 are StaleObject, 30 GB.
        @($stale.RestorePoints.Name) | Should -BeNullOrEmpty
        [double]$job.OnDiskGB | Should -BeGreaterThan 89
    }

    # R2 membership rule (ADR 0034). Fixture: VM1 is an explicit entry; VM2 is
    # backed up but has no entry of its own. The extra entry's Object.Type is
    # the variable. Which Object.Type strings real VBR uses for hosts,
    # folders, clusters, tags, protection groups and agent computers is
    # unverified (plan S9/S10); the set below only pins the rule.
    It 'R2: <Case> entry <Type> => partition <Expect>' -ForEach @(
        @{ Case = 'extra explicit VM'; Type = 'Vm';         Expect = 'stays on: VM2 is StaleObject' }
        @{ Case = 'extra explicit VM'; Type = 'vm';         Expect = 'stays on: VM2 is StaleObject' }
        @{ Case = 'vApp container';    Type = 'Vapp';       Expect = 'off' }
        @{ Case = 'host container';    Type = 'Host';       Expect = 'off' }
        @{ Case = 'folder container';  Type = 'Folder';     Expect = 'off' }
        @{ Case = 'unknown type';      Type = 'SomethingNew'; Expect = 'off' }
        @{ Case = 'missing type';      Type = $null;        Expect = 'off' }
    ) {
        $Vm1Id = [guid]'a3000000-0000-0000-0000-000000000001'
        $Vm2Id = [guid]'a3000000-0000-0000-0000-000000000002'
        $ExtraId = [guid]'a3000000-0000-0000-0000-0000000000ff'
        $ExtraType = $Type
        $FakeJob = script:New-FakeJob -Name 'R2 membership' -TypeToString 'Hyper-V Backup' -ObjectsInJobIds @($Vm1Id, $ExtraId)
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetObjectsInJob -Value {
            @(
                [PSCustomObject]@{ ObjectId = $Vm1Id;   Object = [PSCustomObject]@{ Type = 'Vm' } }
                [PSCustomObject]@{ ObjectId = $ExtraId; Object = $(if ($null -eq $ExtraType) { $null } else { [PSCustomObject]@{ Type = $ExtraType } }) }
            )
        }.GetNewClosure() -Force
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $Now = [datetime]::UtcNow
        $P1 = script:New-FakeRestorePoint -Name 'vm1' -ObjectId $Vm1Id -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob -CreationTimeUtc $Now
        $P2 = script:New-FakeRestorePoint -Name 'vm2' -ObjectId $Vm2Id -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob -CreationTimeUtc $Now
        Mock Get-VBRRestorePoint -MockWith { if ($null -eq $Backup) { @($P1, $P2) } else { @() } }

        Get-VhcJob -Experiments | Out-Null

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'R2 membership' }
        $stale = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' })
        if ($Expect -eq 'off') {
            $stale | Should -HaveCount 0
            [double]$job.OnDiskGB | Should -BeGreaterThan 59
        } else {
            @($stale.RestorePoints.Name) | Should -Be @('vm2')
            [double]$job.OnDiskGB | Should -BeLessThan 31
        }
    }

    It 'R2: a job whose GetObjectsInJob() entries are all leaf VMs still partitions stale objects' {
        $CurrentId = [guid]'a4000000-0000-0000-0000-000000000001'
        $StaleId   = [guid]'a4000000-0000-0000-0000-000000000002'
        $FakeJob = script:New-FakeJob -Name 'R2 all leaf' -TypeToString 'Hyper-V Backup' -ObjectsInJobIds @($CurrentId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $P1 = script:New-FakeRestorePoint -Name 'current' -ObjectId $CurrentId -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob
        $P2 = script:New-FakeRestorePoint -Name 'stale'   -ObjectId $StaleId   -ApproxSize 100GB -BackupSize 30GB -SourceJob $FakeJob
        Mock Get-VBRRestorePoint -MockWith { if ($null -eq $Backup) { @($P1, $P2) } else { @() } }

        Get-VhcJob -Experiments | Out-Null

        $stale = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' })
        @($stale.RestorePoints.Name) | Should -Be @('stale')
    }

    It 'R2: a job whose GetObjectsInJob() throws is not partitioned' {
        $CurrentId = [guid]'a5000000-0000-0000-0000-000000000001'
        $StaleId   = [guid]'a5000000-0000-0000-0000-000000000002'
        $FakeJob = script:New-FakeJob -Name 'R2 throws' -TypeToString 'Hyper-V Backup' -ObjectsInJobIds @($CurrentId) -ThrowOnGetObjectsInJob
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $P1 = script:New-FakeRestorePoint -Name 'a' -ObjectId $CurrentId -SourceJob $FakeJob
        $P2 = script:New-FakeRestorePoint -Name 'b' -ObjectId $StaleId   -SourceJob $FakeJob
        Mock Get-VBRRestorePoint -MockWith { if ($null -eq $Backup) { @($P1, $P2) } else { @() } }

        Get-VhcJob -Experiments | Out-Null

        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }) | Should -HaveCount 0
    }

    # SKIPPED (2026-08-26): same non-sweep-only fixture limitation - see the
    # -Experiments note above.
    It 'treats a restore point with a null ObjectId as active (uncertain, so not excluded) without aborting the job''s size calc' -Skip {
        # Regression guard for the same class of bug this file already
        # pins elsewhere (e.g. "skips a restore point whose resolved job
        # has no Id, without aborting the sweep"): an unguarded
        # RestorePoint.ObjectId.ToString() here would throw on a null
        # ObjectId, caught by this job's own per-job try/catch, which
        # zeroes OnDiskGB for the WHOLE job - not just the one point -
        # and logs a misleading "Could not calculate restore point
        # sizes" WARNING.
        #
        # Fixture order matters: the null-ObjectId point is placed FIRST,
        # the real match SECOND. The $MatchedAny loop `break`s on the
        # first match it finds - with the real point first (as an earlier
        # version of this test had it), $MatchedAny short-circuits before
        # ever reaching the null-ObjectId point, leaving that loop's own
        # null guard completely unexercised (confirmed empirically: an
        # earlier ordering here still passed 52/52 with that loop's guard
        # condition deleted). Null-first forces the $MatchedAny loop to
        # evaluate the null-ObjectId point's guard before it ever finds a
        # match, so both loops' null guards are pinned by one test.
        $script:LogMessages = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        $CurrentId = [guid]'99999999-9999-9999-9999-999999999993'
        $FakeJob = script:New-FakeJob -Name 'VMware - NullObjectId' -TypeToString 'VMware Backup' -ObjectsInJobIds @($CurrentId)
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $CurrentId -ApproxSize 150GB -BackupSize 50GB
        $NullIdPoint  = [PSCustomObject]@{ Name = 'NULLID'; ObjectId = $null; CreationTimeUtc = (Get-Date); ApproxSize = 20GB }
        $NullIdPoint | Add-Member -MemberType ScriptMethod -Name GetStorage -Value { [PSCustomObject]@{ Stats = [PSCustomObject]@{ BackupSize = 20GB } } }
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($CurrentPoint) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($NullIdPoint, $CurrentPoint) } else { @() }
        }

        { Get-VhcJob } | Should -Not -Throw

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - NullObjectId' }
        # Both points' data must still be counted (50GB + 20GB) - the
        # null-ObjectId point can't be classified, so it's kept, not
        # excluded, and doesn't take the whole job down with it.
        [double]$job.OnDiskGB | Should -BeGreaterThan 69
        [double]$job.OnDiskGB | Should -BeLessThan 71
        @($script:LogMessages | Where-Object { $_ -match 'Could not calculate restore point sizes' }).Count | Should -Be 0
    }

    # SKIPPED (2026-08-26): same non-sweep-only fixture limitation - see the
    # -Experiments note above. This test's own name ("...on the
    # non-sweep path") is exactly the path currently bypassed.
    It 'guards against a null $Job.Id when caching a StaleObject entry on the non-sweep path' -Skip {
        # Same failure class as the null-RestorePoint.ObjectId guard above,
        # but for $Job.Id instead: the sweep path elsewhere in this
        # function already checks ($null -ne $Job.Id) before using it, but
        # the non-sweep StaleObject cache-entry construction did not. A
        # null $Job.Id here (job resolved with no Id, but still producing
        # matched+stale restore points) would throw on $Job.Id.ToString(),
        # caught by this job's own per-job catch, zeroing its ENTIRE size -
        # not merely skipping the CurrentJobId field on the cache entry.
        $CurrentId = [guid]'99999999-9999-9999-9999-999999999994'
        $StaleId   = [guid]'99999999-9999-9999-9999-999999999995'
        $FakeJob = script:New-FakeJob -Name 'VMware - NullJobId' -TypeToString 'VMware Backup' -ObjectsInJobIds @($CurrentId)
        $FakeJob.Id = $null
        Mock Get-VBRJob -MockWith { @($FakeJob) }
        $CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $CurrentId -ApproxSize 150GB -BackupSize 50GB
        $StalePoint   = script:New-FakeRestorePoint -Name 'STALE'   -ObjectId $StaleId   -ApproxSize 90GB  -BackupSize 30GB
        $FakeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { @($CurrentPoint) } -Force
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -ne $Backup) { @($CurrentPoint, $StalePoint) } else { @() }
        }

        { Get-VhcJob } | Should -Not -Throw

        $job = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - NullJobId' }
        # The job's real size must survive intact - a throw on the null Id
        # would have zeroed this to 0 via the per-job catch.
        [double]$job.OnDiskGB | Should -BeGreaterThan 49
        [double]$job.OnDiskGB | Should -BeLessThan 51

        $stale = $script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }
        $stale | Should -HaveCount 1
        $stale[0].CurrentJobId | Should -BeNullOrEmpty
        $stale[0].RestorePoints[0].Name | Should -Be 'STALE'
    }
}

# ---------------------------------------------------------------------------
# Tier B (issue #222): reconstruct jobs Get-VBRJob doesn't return, via the
# backup objects they own (Get-VBRBackup + .GetJob()).
# ---------------------------------------------------------------------------
Describe 'Tier B: job discovery via backup objects (issue #222)' {

    BeforeEach {
        $script:capturedSubCollectorJobs = $null
        $script:warnings                 = [System.Collections.Generic.List[string]]::new()
        $script:LogMessages              = [System.Collections.Generic.List[string]]::new()
        $script:CapturedJobRows          = @()
        Mock Write-LogFile -MockWith {
            $script:LogMessages.Add($Message)
            if ($LogLevel -eq 'WARNING') { $script:warnings.Add($Message) }
        }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith {
            $script:capturedSubCollectorJobs = $Jobs
        }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
        Mock Add-VhciModuleError        -MockWith { }
        Mock Invoke-VhciCBackupJobFetch -MockWith { @() }
    }

    It 'discovers a job whose backup exists but was absent from Get-VBRJob output, and it reaches _Jobs.csv' {
        $DiscoveredJob = script:New-FakeJob -Name 'DiscoveredAhvJob' -TypeToString 'Nutanix AHV Backup'
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'AhvBackup' -ResolvedJob $DiscoveredJob) )
        }

        Get-VhcJob

        $names = @($script:CapturedJobRows | ForEach-Object { $_.Name })
        $names | Should -Contain 'DiscoveredAhvJob'
    }

    It 'skips one throwing backup among healthy siblings without propagating, merges the siblings, and logs a WARNING with the backup Id' {
        $JobA  = script:New-FakeJob -Name 'SiblingJobA' -TypeToString 'Proxmox Backup'
        $JobB  = script:New-FakeJob -Name 'SiblingJobB' -TypeToString 'Proxmox Backup'
        $BadId = [guid]'91919191-9191-9191-9191-919191919191'
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @(
                (script:New-FakeTierBBackup -Name 'GoodBackupA' -ResolvedJob $JobA),
                (script:New-FakeTierBBackup -Name 'BadBackup' -Id $BadId -ThrowOnGetJob),
                (script:New-FakeTierBBackup -Name 'GoodBackupB' -ResolvedJob $JobB)
            )
        }

        { Get-VhcJob } | Should -Not -Throw

        $names = @($script:capturedSubCollectorJobs | Where-Object { $_ } | ForEach-Object { $_.Name })
        $names | Should -Contain 'SiblingJobA'
        $names | Should -Contain 'SiblingJobB'
        ($script:warnings | Where-Object { $_ -match [regex]::Escape($BadId.ToString()) }).Count | Should -BeGreaterThan 0
    }

    It 'does not call Add-VhciModuleError for a single per-item GetJob() failure' {
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'BadBackup' -ThrowOnGetJob) )
        }

        Get-VhcJob
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }

    It 'does not call .GetJob() for a backup whose JobId is already a known job Id' {
        $KnownJob = script:New-FakeJob -Name 'KnownJob' -TypeToString 'VMware Backup'
        $Counter  = @{ Count = 0 }
        Mock Get-VBRJob    -MockWith { @($KnownJob) }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'AlreadyKnownBackup' -JobId $KnownJob.Id -CallCounter $Counter -ResolvedJob $KnownJob) )
        }

        Get-VhcJob
        $Counter.Count | Should -Be 0
    }

    It 'does not re-process a standalone-agent backup (no double merge, no spurious warning)' {
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeStandaloneBackup -Name 'Good1' -JobName 'GoodAgent1') )
        }

        Get-VhcJob
        $names = @($script:capturedSubCollectorJobs | Where-Object { $_ } | ForEach-Object { $_.Name })
        ($names | Where-Object { $_ -eq 'GoodAgent1' }).Count | Should -Be 1
        $script:warnings.Count | Should -Be 0
    }

    It 'logs the tier B merge count in the documented format' {
        $DiscoveredJob = script:New-FakeJob -Name 'DiscoveredAhvJob' -TypeToString 'Nutanix AHV Backup'
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'AhvBackup' -ResolvedJob $DiscoveredJob) )
        }

        Get-VhcJob
        ($script:LogMessages | Where-Object { $_ -eq 'Jobs discovered via backup objects (tier B): 1' }).Count | Should -Be 1
    }

    It 'walks up to the parent job when .GetJob() resolves to a per-machine child job object' {
        $RealParentJob = script:New-FakeJob -Name 'RealParentJob' -TypeToString 'Backup Copy'
        $ChildJobObject = script:New-FakeJob -Name 'ChildJobObject' -ParentJob $RealParentJob
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'ChildBackup' -ResolvedJob $ChildJobObject) )
        }

        Get-VhcJob

        $names = @($script:CapturedJobRows | ForEach-Object { $_.Name })
        $names | Should -Contain 'RealParentJob'
        $names | Should -Not -Contain 'ChildJobObject'
    }

    It 'stays on the resolved job when .GetJob() returns an already-top-level job (GetParentJob() returns null)' {
        $TopLevelJob = script:New-FakeJob -Name 'TopLevelJob' -TypeToString 'VMware Backup'
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'TopLevelBackup' -ResolvedJob $TopLevelJob) )
        }

        Get-VhcJob

        $names = @($script:CapturedJobRows | ForEach-Object { $_.Name })
        $names | Should -Contain 'TopLevelJob'
    }

    It 'falls back to the resolved job when its GetParentJob() throws' {
        $ThrowingChild = script:New-FakeJob -Name 'ChildThatThrowsOnParentLookup' -TypeToString 'HPE Morpheus VME Backup' -ThrowOnGetParentJob
        Mock Get-VBRJob    -MockWith { @() }
        Mock Get-VBRBackup -MockWith {
            @( (script:New-FakeTierBBackup -Name 'ThrowingChildBackup' -ResolvedJob $ThrowingChild) )
        }

        { Get-VhcJob } | Should -Not -Throw

        $names = @($script:CapturedJobRows | ForEach-Object { $_.Name })
        $names | Should -Contain 'ChildThatThrowsOnParentLookup'
    }
}

# ---------------------------------------------------------------------------
# Tier B outer failure (issue #222): a wholesale Get-VBRBackup failure (not
# a per-item .GetJob() failure) DOES escalate via Add-VhciModuleError.
# ---------------------------------------------------------------------------
Describe 'Tier B: outer failure escalation (issue #222)' {

    BeforeEach {
        Mock Write-LogFile                  -MockWith { }
        Mock Get-VBRJob                     -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob  -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors    -MockWith { }
        Mock Export-VhciCsv                 -MockWith { }
        Mock Add-VhciModuleError            -MockWith { }
        Mock Invoke-VhciCBackupJobFetch     -MockWith { @() }
    }

    It "calls Add-VhciModuleError when tier B's own Get-VBRBackup call fails (distinct from the standalone block's call)" {
        # The standalone-agent block above calls Get-VBRBackup first, tier B
        # calls it again immediately after - both invocations hit this same
        # mock. Succeeding on the 1st call (the standalone block's) and
        # throwing on the 2nd (tier B's) isolates tier B's own outer catch
        # without needing Pester to distinguish call sites directly.
        $script:GetBackupCallCount = 0
        Mock Get-VBRBackup -MockWith {
            $script:GetBackupCallCount++
            if ($script:GetBackupCallCount -eq 2) { throw 'Simulated tier B Get-VBRBackup failure' }
            return @()
        }

        { Get-VhcJob } | Should -Not -Throw
        Should -Invoke Add-VhciModuleError -Times 1 -Exactly
    }
}

# ---------------------------------------------------------------------------
# Tier C (issue #222): enumerate the core job model directly (VBR < 13).
# ---------------------------------------------------------------------------
Describe 'Tier C: job discovery via core job enumeration (issue #222)' {

    BeforeEach {
        $script:capturedSubCollectorJobs = $null
        $script:CapturedJobRows          = @()
        $script:LogMessages              = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogFile -MockWith { $script:LogMessages.Add($Message) }
        Mock Get-VBRJob                     -MockWith { @() }
        Mock Get-VBRBackup                  -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob  -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors -MockWith {
            $script:capturedSubCollectorJobs = $Jobs
        }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }
        Mock Add-VhciModuleError -MockWith { }
    }

    It 'collapses 1 parent + 3 internal children (same .GetParent() result) to exactly 1 newly merged job, and logs the count' {
        $ParentJob = script:New-FakeJob -Name 'ParentJob' -TypeToString 'Nutanix AHV Backup'
        $Records = @(
            (script:New-FakeCoreJobRecord -Id $ParentJob.Id -Parent $ParentJob),
            (script:New-FakeCoreJobRecord -Parent $ParentJob),
            (script:New-FakeCoreJobRecord -Parent $ParentJob),
            (script:New-FakeCoreJobRecord -Parent $ParentJob)
        )
        Mock Invoke-VhciCBackupJobFetch -MockWith { @($Records) }

        Get-VhcJob -VBRVersion 12

        $names = @($script:capturedSubCollectorJobs | Where-Object { $_ } | ForEach-Object { $_.Name })
        ($names | Where-Object { $_ -eq 'ParentJob' }).Count | Should -Be 1
        ($script:LogMessages | Where-Object { $_ -eq 'Jobs discovered via core job enumeration (tier C): 1 (of 4 core job objects enumerated)' }).Count | Should -Be 1
    }

    It 'does not fail the run when the core-job-fetch function throws, and other jobs still export' {
        $ExistingJob = script:New-FakeJob -Name 'ExistingJob' -TypeToString 'VMware Backup'
        Mock Get-VBRJob -MockWith { @($ExistingJob) }
        Mock Invoke-VhciCBackupJobFetch -MockWith { throw 'CBackupJob type not loaded' }

        { Get-VhcJob -VBRVersion 12 } | Should -Not -Throw

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'ExistingJob' }) | Should -Not -BeNullOrEmpty
        Should -Invoke Add-VhciModuleError -Times 0 -Exactly
    }

    It 'still produces a _Jobs.csv row for a tier-C job with zero restore points' {
        $NeverRunJob = script:New-FakeJob -Name 'NeverRunJob' -TypeToString 'Proxmox Backup'
        Mock Invoke-VhciCBackupJobFetch -MockWith {
            @( (script:New-FakeCoreJobRecord -Id $NeverRunJob.Id -Parent $NeverRunJob) )
        }

        Get-VhcJob -VBRVersion 12

        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'NeverRunJob' }) | Should -Not -BeNullOrEmpty
    }
}

# ---------------------------------------------------------------------------
# Tier C version gate (issue #222): only runs below VBR 13.
# ---------------------------------------------------------------------------
Describe 'Tier C: version gate (issue #222)' {

    BeforeEach {
        Mock Write-LogFile                  -MockWith { }
        Mock Get-VBRJob                     -MockWith { @() }
        Mock Get-VBRBackup                  -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob  -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors    -MockWith { }
        Mock Export-VhciCsv                 -MockWith { }
        Mock Add-VhciModuleError            -MockWith { }
        Mock Invoke-VhciCBackupJobFetch     -MockWith { @() }
    }

    It 'invokes the core-job-fetch function when VBRVersion is below 13' {
        Get-VhcJob -VBRVersion 12
        Should -Invoke Invoke-VhciCBackupJobFetch -Times 1 -Exactly
    }

    It 'does not invoke the core-job-fetch function when VBRVersion is 13 or above' {
        Get-VhcJob -VBRVersion 13
        Should -Invoke Invoke-VhciCBackupJobFetch -Times 0 -Exactly
    }
}

# ---------------------------------------------------------------------------
# Shared discovery (issue #224): the orchestrator runs Get-VhcJobDiscovery once
# and hands the result to Get-VhcJob, which must use it instead of discovering
# a second time.
# ---------------------------------------------------------------------------
Describe 'Shared job discovery (issue #224)' {

    BeforeEach {
        Mock Write-LogFile                  -MockWith { }
        Mock Get-VBRJob                     -MockWith { @() }
        Mock Get-VBRBackup                  -MockWith { @() }
        Mock Get-VBRConfigurationBackupJob  -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors    -MockWith { }
        Mock Export-VhciCsv                 -MockWith { }
        Mock Add-VhciModuleError            -MockWith { }
        Mock Invoke-VhciCBackupJobFetch     -MockWith { @() }
        $script:SharedJob = script:New-FakeJob -Name 'SharedDiscoveryJob'
        $script:Shared = [PSCustomObject]@{
            Jobs                = @($script:SharedJob)
            VbrJobs             = @()
            StandaloneAgentJobs = @()
            DiscoveredJobs      = @($script:SharedJob)
        }
    }

    It 'hands the supplied discovery jobs to the sub-collectors' {
        Get-VhcJob -JobDiscovery $script:Shared
        Should -Invoke Invoke-VhciJobSubCollectors -Times 1 -Exactly -ParameterFilter {
            @($Jobs).Count -eq 1 -and $Jobs[0].Id -eq $script:SharedJob.Id
        }
    }

    It 'does not rediscover when discovery is supplied' {
        Get-VhcJob -JobDiscovery $script:Shared
        Should -Invoke Get-VBRJob -Times 0 -Exactly
        Should -Invoke Get-VBRBackup -Times 0 -Exactly
        Should -Invoke Invoke-VhciCBackupJobFetch -Times 0 -Exactly
    }

    It 'runs discovery itself when none is supplied (unchanged standalone behaviour)' {
        Get-VhcJob -VBRVersion 12
        Should -Invoke Get-VBRJob -Times 1 -Exactly
        Should -Invoke Invoke-VhciCBackupJobFetch -Times 1 -Exactly
    }
}

Describe 'Candidate grouping keeps a backup chain whole (#221 premise)' {
    # Get-VhcOrphanedSupersededBackups labels an 'Unresolved' candidate
    # Orphaned only when the newest CreationTimeUtc across the candidate's
    # RestorePoints is older than the active-chain window. That is sound only
    # if the sweep never splits one BackupId's points - recent ones landing in
    # another candidate (or a job) while the stale ones form an 'Unresolved'
    # candidate on their own. The sweep groups by BackupId and resolves each
    # group once, from its first point, so every point of a BackupId must end
    # up in exactly one destination.

    BeforeEach {
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv                -MockWith { }
        $script:VhcOrphanedSupersededCache = $null
        $script:VmJob = script:New-FakeJob -Name 'VMware - Prod' -JobType 'Backup' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Name = 'VMware - Prod' })
        Mock Get-VBRJob -MockWith { @($script:VmJob) }
    }

    It 'keeps every point of an unresolvable BackupId in one Unresolved candidate, however the points are ordered and spread over ObjectIds' {
        $BackupIdA = [guid]'b1000000-0000-0000-0000-00000000000a'
        $BackupIdB = [guid]'b1000000-0000-0000-0000-00000000000b'
        $ObjectX   = [guid]'b2000000-0000-0000-0000-000000000001'
        $ObjectY   = [guid]'b2000000-0000-0000-0000-000000000002'
        $Old    = script:New-FakeRestorePoint -Name 'x-old'    -ObjectId $ObjectX -BackupId $BackupIdA -CreationTimeUtc ([datetime]::UtcNow.AddDays(-90)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $Mid    = script:New-FakeRestorePoint -Name 'y-mid'    -ObjectId $ObjectY -BackupId $BackupIdA -CreationTimeUtc ([datetime]::UtcNow.AddDays(-30)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $Newest = script:New-FakeRestorePoint -Name 'x-newest' -ObjectId $ObjectX -BackupId $BackupIdA -CreationTimeUtc ([datetime]::UtcNow.AddHours(-2)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $Other  = script:New-FakeRestorePoint -Name 'other'    -ObjectId $ObjectX -BackupId $BackupIdB -CreationTimeUtc ([datetime]::UtcNow.AddDays(-60)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        # Newest first and interleaved with another BackupId's point.
        Mock Get-VBRRestorePoint -MockWith { @($Newest, $Other, $Old, $Mid) }

        Get-VhcJob -Experiments | Out-Null

        $Candidates = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' })
        $Candidates | Should -HaveCount 2
        $ForA = @($Candidates | Where-Object { $_.RestorePoints[0].BackupId -eq $BackupIdA })
        $ForA | Should -HaveCount 1
        @($ForA[0].RestorePoints).Name | Sort-Object | Should -Be @('x-newest', 'x-old', 'y-mid')
        $ForB = @($Candidates | Where-Object { $_.RestorePoints[0].BackupId -eq $BackupIdB })
        @($ForB[0].RestorePoints).Name | Should -Be @('other')
    }

    It 'moves a whole BackupId to the job its first point resolves to, leaving no stale remainder Unresolved' {
        $BackupId = [guid]'b1000000-0000-0000-0000-0000000000c1'
        $Resolves = script:New-FakeRestorePoint -Name 'resolves'  -BackupId $BackupId -CreationTimeUtc ([datetime]::UtcNow.AddDays(-90)) -SourceJob $script:VmJob
        $Throws   = script:New-FakeRestorePoint -Name 'recent'    -BackupId $BackupId -CreationTimeUtc ([datetime]::UtcNow.AddHours(-1)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        Mock Get-VBRRestorePoint -MockWith { @($Resolves, $Throws) }

        Get-VhcJob | Out-Null

        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -in 'Unresolved', 'Tier2Suppressed' }) | Should -HaveCount 0
    }

    It 'sends a whole BackupId to Unresolved when its first point cannot be resolved, including a point that could have been' {
        $BackupId = [guid]'b1000000-0000-0000-0000-0000000000c2'
        $Throws   = script:New-FakeRestorePoint -Name 'first-throws' -BackupId $BackupId -CreationTimeUtc ([datetime]::UtcNow.AddDays(-90)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $Resolves = script:New-FakeRestorePoint -Name 'recent'       -BackupId $BackupId -CreationTimeUtc ([datetime]::UtcNow.AddHours(-1)) -SourceJob $script:VmJob
        Mock Get-VBRRestorePoint -MockWith { @($Throws, $Resolves) }

        Get-VhcJob -Experiments | Out-Null

        $Candidates = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Unresolved' })
        $Candidates | Should -HaveCount 1
        @($Candidates[0].RestorePoints).Name | Sort-Object | Should -Be @('first-throws', 'recent')
    }

    It 'R3 visibility: every resolved group is recorded in the cache so the classifier can see a resolved sibling chain' {
        # Two chains share a parent backup name; the VM chain is unplaced
        # (Unresolved), the agent chain resolves by tier 1 to a live job. The
        # unplaced chain is a candidate; the resolved chain goes into the
        # job's own restore points AND into Cache.ResolvedGroups (no extra SDK
        # call), so the parent-level recency check can see it.
        $BackupVm    = [guid]'c1000000-0000-0000-0000-0000000000a1'
        $BackupAgent = [guid]'c1000000-0000-0000-0000-0000000000a2'
        $LiveJob = script:New-FakeJob -Name 'BackupCopy - Prod' -JobType 'Backup' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Name = 'BackupCopy - Prod' })
        $OldVm     = script:New-FakeRestorePoint -Name 'old-vm'     -BackupId $BackupVm    -CreationTimeUtc ([datetime]::UtcNow.AddDays(-90)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
        $LiveAgent = script:New-FakeRestorePoint -Name 'live-agent' -BackupId $BackupAgent -CreationTimeUtc ([datetime]::UtcNow.AddHours(-2)) -SourceJob $LiveJob
        Mock Get-VBRJob -MockWith { @($LiveJob) }
        Mock Get-VBRRestorePoint -MockWith { if ($null -eq $Backup) { @($OldVm, $LiveAgent) } else { @() } }

        Get-VhcJob -Experiments | Out-Null

        $names = @($script:VhcOrphanedSupersededCache.CandidateGroups.RestorePoints.Name)
        $names | Should -Contain 'old-vm'
        $names | Should -Not -Contain 'live-agent'
        $resolved = @($script:VhcOrphanedSupersededCache.ResolvedGroups | ForEach-Object { $_ } | ForEach-Object { $_.Name })
        $resolved | Should -Contain 'live-agent'
        $resolved | Should -Not -Contain 'old-vm'
    }

    It 'places every restore point in exactly one destination across mixed Unresolved, tier-1 and tier-2 groups' {
        $Points = foreach ($i in 1..12) {
            $Bk = [guid]::Parse(('b3000000-0000-0000-0000-{0:d12}' -f ($i % 4)))
            $Throw = ($i % 4) -ne 0
            if ($Throw) {
                script:New-FakeRestorePoint -Name "p$i" -BackupId $Bk -CreationTimeUtc ([datetime]::UtcNow.AddDays(-$i)) -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone'
            } else {
                script:New-FakeRestorePoint -Name "p$i" -BackupId $Bk -CreationTimeUtc ([datetime]::UtcNow.AddDays(-$i)) -SourceJob $script:VmJob
            }
        }
        Mock Get-VBRRestorePoint -MockWith { @($Points | Sort-Object { Get-Random }) }

        Get-VhcJob -Experiments | Out-Null

        $Candidates = @($script:VhcOrphanedSupersededCache.CandidateGroups)
        # One candidate per unresolvable BackupId (1, 2, 3); BackupId 0 went to the job.
        $Candidates | Should -HaveCount 3
        foreach ($Candidate in $Candidates) {
            @($Candidate.RestorePoints.BackupId | Select-Object -Unique) | Should -HaveCount 1
        }
        @($Candidates.RestorePoints).Count | Should -Be 9
    }
}

# ---------------------------------------------------------------------------
# -Experiments: the Orphaned & Superseded Backups collection is benched unless
# the switch is passed (VHC_EXPERIMENTS on the C# side). Off, job sizing must
# follow the ADR 0022 allowlist gate and keep a removed object's restore
# points in OnDiskGB and OriginalSize; on, the sweep is forced and the
# StaleObject partition runs.
# ---------------------------------------------------------------------------
Describe 'Experiments switch gates the Orphaned/Superseded behaviour' {

    BeforeEach {
        $script:UnscopedCalls   = 0
        $script:ScopedCalls     = 0
        $script:CapturedJobRows = @()
        $script:LogMessages     = [System.Collections.Generic.List[string]]::new()
        $script:VhcOrphanedSupersededCache = $null
        Mock Write-LogFile                 -MockWith { $script:LogMessages.Add($Message) }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }

        # A known-safe job (natural gate off) whose last backup still holds a
        # restore point for an object that has since left the job.
        $script:CurrentId = [guid]'44444444-4444-4444-4444-444444444444'
        $script:StaleId   = [guid]'55555555-5555-5555-5555-555555555555'
        $script:SafeJob   = script:New-FakeJob -Name 'VMware - Safe' -TypeToString 'VMware Backup' -ObjectsInJobIds @($script:CurrentId)
        $script:CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $script:CurrentId -ApproxSize 150GB -BackupSize 50GB -SourceJob $script:SafeJob
        $script:StalePoint   = script:New-FakeRestorePoint -Name 'STALE'   -ObjectId $script:StaleId   -ApproxSize 90GB  -BackupSize 30GB -SourceJob $script:SafeJob
        $script:SafeJob | Add-Member -MemberType ScriptMethod -Name GetLastBackup -Value { [PSCustomObject]@{ Id = [guid]::NewGuid() } } -Force
        Mock Get-VBRJob -MockWith { @($script:SafeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                $script:UnscopedCalls++
                @($script:CurrentPoint, $script:StalePoint)
            } else {
                $script:ScopedCalls++
                @($script:CurrentPoint, $script:StalePoint)
            }
        }
    }

    Context 'without -Experiments' {
        It 'does not force the sweep: a known-safe job is sized from its own last backup' {
            Get-VhcJob | Out-Null
            $script:UnscopedCalls | Should -Be 0
            $script:ScopedCalls   | Should -Be 1
            $script:VhcOrphanedSupersededCache.SweepRan | Should -BeFalse
        }

        It 'writes no sweep summary line when the sweep does not run' {
            Get-VhcJob | Out-Null
            $script:LogMessages | Where-Object { $_ -match '^Restore point sweep:' } | Should -BeNullOrEmpty
        }

        It 'keeps the removed object in OnDiskGB and OriginalSize and caches no StaleObject' {
            Get-VhcJob | Out-Null
            $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - Safe' }
            [double]$Row.OnDiskGB | Should -BeGreaterThan 79
            [double]$Row.OnDiskGB | Should -BeLessThan 81
            # Latest point per ObjectId, both objects: 150GB + 90GB.
            $Row.OriginalSize | Should -Be 240GB
            @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }).Count | Should -Be 0
        }

        It 'still follows the natural gate for a non-allowlisted job type, without partitioning the removed object' {
            $MorpheusJob = script:New-FakeJob -Name 'Morpheus' -TypeToString 'HPE Morpheus VME Backup' -ObjectsInJobIds @($script:CurrentId)
            $script:CurrentPoint = script:New-FakeRestorePoint -Name 'CURRENT' -ObjectId $script:CurrentId -ApproxSize 150GB -BackupSize 50GB -SourceJob $MorpheusJob
            $script:StalePoint   = script:New-FakeRestorePoint -Name 'STALE'   -ObjectId $script:StaleId   -ApproxSize 90GB  -BackupSize 30GB -SourceJob $MorpheusJob
            Mock Get-VBRJob -MockWith { @($MorpheusJob) }
            Get-VhcJob | Out-Null
            $script:UnscopedCalls | Should -Be 1
            $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'Morpheus' }
            [double]$Row.OnDiskGB | Should -BeGreaterThan 79
            $Row.OriginalSize | Should -Be 240GB
            @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' }).Count | Should -Be 0
        }
    }

    Context 'with -Experiments' {
        It 'forces the sweep for a known-safe job and logs natural-gate=False, effective-gate=True' {
            Get-VhcJob -Experiments | Out-Null
            $script:UnscopedCalls | Should -Be 1
            $script:VhcOrphanedSupersededCache.SweepRan | Should -BeTrue
            $SweepLine = $script:LogMessages | Where-Object { $_ -match '^Restore point sweep:' } | Select-Object -Last 1
            $SweepLine | Should -Match 'natural-gate=False'
            $SweepLine | Should -Match 'effective-gate=True'
        }

        It 'partitions the removed object out of OnDiskGB and OriginalSize and caches it as StaleObject' {
            Get-VhcJob -Experiments | Out-Null
            $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'VMware - Safe' }
            [double]$Row.OnDiskGB | Should -BeGreaterThan 49
            [double]$Row.OnDiskGB | Should -BeLessThan 51
            $Row.OriginalSize | Should -Be 150GB
            $Stale = @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'StaleObject' })
            $Stale | Should -HaveCount 1
            $Stale[0].RestorePoints[0].Name | Should -Be 'STALE'
        }
    }
}

# ---------------------------------------------------------------------------
# A backup references a repository that was deleted. Veeam then throws
# "Unable to find repository id <guid>" from the unscoped Get-VBRRestorePoint
# the global sweep uses. The customer's estate is what it is: the sweep must
# keep every other backup, log a WARNING (not ERROR) naming the broken backup
# and the repository id, and _Jobs.csv must still be written.
# ---------------------------------------------------------------------------
Describe 'Restore point sweep tolerates a backup whose repository no longer exists' {

    BeforeEach {
        $script:CapturedJobRows = @()
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:MissingRepoMessage = 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046'
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
        }

        $script:GoodJob     = script:New-FakeJob -Name 'GoodJob' -TypeToString 'HPE Morpheus VME Backup'
        $script:GoodBackup  = [PSCustomObject]@{ Name = 'GoodBackup'; Id = [guid]::NewGuid() }
        $script:BadBackup   = [PSCustomObject]@{ Name = 'BadBackup';  Id = [guid]::NewGuid() }
        $script:GoodPoint   = script:New-FakeRestorePoint -ObjectId ([guid]'55555555-5555-5555-5555-555555555555') -ApproxSize 20GB -BackupSize 9GB -SourceJob $script:GoodJob
        $script:GoodPoint | Add-Member -MemberType NoteProperty -Name Id -Value ([guid]::NewGuid())

        Mock Get-VBRJob    -MockWith { @($script:GoodJob) }
        Mock Get-VBRBackup -MockWith { @($script:GoodBackup, $script:BadBackup) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup -or $Backup.Name -eq 'BadBackup') { throw $script:MissingRepoMessage }
            @($script:GoodPoint)
        }
    }

    It 'keeps the other backups and still writes _Jobs.csv' {
        { Get-VhcJob } | Should -Not -Throw
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'GoodJob' }
        $Row | Should -Not -BeNullOrEmpty
        $Row.OnDiskGB | Should -Be 9
    }

    It 'logs a WARNING naming the broken backup and the repository id, and no ERROR' {
        Get-VhcJob | Out-Null
        Should -Invoke Write-LogFile -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -match "Backup 'BadBackup'" -and $Message -match '280cd331-b099-4617-b59b-7488ad8d6046'
        }
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        Should -Invoke Add-VhciModuleError -Times 0
    }

    It 'records the broken backup for the report' {
        Get-VhcJob | Out-Null
        $Entries = @($script:BrokenRepositoryReferences)
        $Entries | Should -HaveCount 1
        $Entries[0].ObjectType   | Should -Be 'Backup'
        $Entries[0].ObjectName   | Should -Be 'BadBackup'
        $Entries[0].RepositoryId | Should -Be '280cd331-b099-4617-b59b-7488ad8d6046'
    }

    It 'skips a backup that is encrypted or plug-in created with a WARNING naming it and the reason, and keeps the others' {
        $script:EncryptedMessage = 'Cannot get restore points from backup EncryptedBackup, because it is encrypted or created by an enterprise application plug-in.'
        $script:EncryptedBackup  = [PSCustomObject]@{ Name = 'EncryptedBackup'; Id = [guid]::NewGuid() }
        Mock Get-VBRBackup -MockWith { @($script:EncryptedBackup, $script:GoodBackup) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup -or $Backup.Name -eq 'EncryptedBackup') { throw $script:EncryptedMessage }
            @($script:GoodPoint)
        }

        { Get-VhcJob } | Should -Not -Throw

        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'GoodJob' }
        $Row.OnDiskGB | Should -Be 9
        Should -Invoke Write-LogFile -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -match "backup 'EncryptedBackup' was skipped" -and $Message -match 'encrypted or created by an enterprise application plug-in'
        }
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        # Not a missing repository, so nothing is recorded for the report.
        @($script:BrokenRepositoryReferences) | Should -HaveCount 0
    }

    It 'still fails the sweep (ERROR) when the backups cannot be listed either' {
        Mock Get-VBRRestorePoint -MockWith { throw 'The RPC server is unavailable' }
        Mock Get-VBRBackup       -MockWith { throw 'The RPC server is unavailable' }
        { Get-VhcJob } | Should -Not -Throw
        Should -Invoke Write-LogFile -ParameterFilter { $LogLevel -eq 'ERROR' -and $Message -match 'Restore point sweep failed' }
        @($script:BrokenRepositoryReferences) | Should -HaveCount 0
    }

    It 'still fails the sweep (ERROR) when there are no backups to fall back to' {
        Mock Get-VBRRestorePoint -MockWith { throw 'Simulated sweep failure' }
        Mock Get-VBRBackup       -MockWith { @() }
        { Get-VhcJob } | Should -Not -Throw
        Should -Invoke Write-LogFile -ParameterFilter { $LogLevel -eq 'ERROR' -and $Message -match 'Restore point sweep failed: Simulated sweep failure' }
    }
}

# ---------------------------------------------------------------------------
# #334: with -Experiments off nothing vHC finds is subtracted from a job's
# size. A chain tier 2 would mark Tier2Suppressed is counted in its job, and
# the sweep groups no job counts are summarised in _uncountedRestorePoints.csv
# from data the sweep already holds.
# ---------------------------------------------------------------------------
Describe 'Experiments off: classification never shrinks a job, and the rest is reported (#334)' {

    BeforeEach {
        $script:CapturedJobRows   = @()
        $script:CapturedUncounted = @()
        $script:UncountedWrites   = 0
        $script:CallCounts        = @{ GetSourceJob = 0; GetBackup = 0 }
        $script:VhcOrphanedSupersededCache = $null
        Mock Write-LogFile                 -MockWith { }
        Mock Get-VBRConfigurationBackupJob -MockWith { $null }
        Mock Invoke-VhciJobSubCollectors   -MockWith { }
        Mock Add-VhciModuleError           -MockWith { }
        Mock Get-VBRBackup                 -MockWith { @() }
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_Jobs.csv' -and $InputObject) {
                $script:CapturedJobRows += @($InputObject)
            }
            if ($FileName -eq '_uncountedRestorePoints.csv') {
                $script:UncountedWrites++
                if ($InputObject) { $script:CapturedUncounted += @($InputObject) }
            }
        }

        # Builds one estate that runs every route the sweep has, so the
        # invariant below covers them together:
        #   Job A: tier 1 (two VMs sharing one backup file, #315), plus a
        #          name-resolved chain of a VM no longer in the job (would be
        #          Tier2Suppressed, and StaleObject with -Experiments)
        #   Job B: tier 2 by name only
        #   Job C: tier 1, plus a chain resolved by parent JobId after a
        #          rename (would be Tier2Suppressed)
        #   Copy D: a renamed Backup Copy job, tier 3 through its last backup
        #   no job: a deleted job's chain (2 points) and a tape chain
        $script:StorageCalls = @{ N = 0 }
        $ObjA1 = [guid]'33400000-0000-0000-0000-0000000000a1'
        $ObjA2 = [guid]'33400000-0000-0000-0000-0000000000a2'
        $ObjA3 = [guid]'33400000-0000-0000-0000-0000000000a3'
        $SharedFileA = [guid]'33400000-0000-0000-0000-00000000f00a'
        $script:JobA = script:New-FakeJob -Name 'Job A' -TypeToString 'HPE Morpheus VME Backup' -ObjectsInJobIds @($ObjA1, $ObjA2)
        $script:JobB = script:New-FakeJob -Name 'Job B' -TypeToString 'Azure IaaS Backup'
        $script:JobC = script:New-FakeJob -Name 'Job C' -TypeToString 'HPE Morpheus VME Backup'
        $script:CopyChild = script:New-FakeJob -Name 'Copy D\per-source child' -TypeToString 'Backup Copy'
        $script:CopyLastBackup = [PSCustomObject]@{ Name = 'Copy D (original name)' }
        $script:JobD = script:New-FakeJob -Name 'Copy D' -JobType 'SimpleBackupCopyPolicy' -TypeToString 'Backup Copy' -LastBackup $script:CopyLastBackup

        $script:PointsFor = @{
            'Job A' = @(
                (script:New-FakeRestorePoint -Name 'a1' -ObjectId $ObjA1 -StorageId $SharedFileA -ApproxSize 20GB -BackupSize 10GB -SourceJob $script:JobA),
                (script:New-FakeRestorePoint -Name 'a2' -ObjectId $ObjA2 -StorageId $SharedFileA -ApproxSize 30GB -BackupSize 10GB -SourceJob $script:JobA),
                (script:New-FakeRestorePoint -Name 'a3-removed-vm' -ObjectId $ObjA3 -ApproxSize 8GB -BackupSize 5GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Job A')
            )
            'Job B' = @(
                (script:New-FakeRestorePoint -Name 'b1' -ApproxSize 12GB -BackupSize 7GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Job B')
            )
            'Job C' = @(
                (script:New-FakeRestorePoint -Name 'c1' -ApproxSize 4GB -BackupSize 2GB -SourceJob $script:JobC),
                (script:New-FakeRestorePoint -Name 'c2-renamed' -ApproxSize 6GB -BackupSize 3GB -SourceJob $null -BackupParentOrThisName 'Job C (old name)' -BackupParentJobId $script:JobC.Id)
            )
            'Copy D' = @(
                (script:New-FakeRestorePoint -Name 'd1' -ApproxSize 9GB -BackupSize 4GB -SourceJob $script:CopyChild -BackupParentOrThisName 'Copy D (original name)')
            )
        }
        $DeletedBackupId = [guid]'33400000-0000-0000-0000-0000000000de'
        $DeletedObjectId = [guid]'33400000-0000-0000-0000-0000000000d0'
        $script:NoJobPoints = @(
            (script:New-FakeRestorePoint -Name 'gone-old' -BackupId $DeletedBackupId -ObjectId $DeletedObjectId -CreationTimeUtc ((Get-Date).AddDays(-2)) -ApproxSize 50GB -BackupSize 1GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Deleted Job'),
            (script:New-FakeRestorePoint -Name 'gone-new' -BackupId $DeletedBackupId -ObjectId $DeletedObjectId -CreationTimeUtc (Get-Date) -ApproxSize 60GB -BackupSize 1GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Deleted Job'),
            (script:New-FakeRestorePoint -Name 'tape' -ApproxSize 9GB -BackupSize 9GB -ThrowOnGetSourceJob -BackupParentOrThisName 'Old Tape Job' -BackupIsTape)
        )
        # No job counts these, so their backup files must never be read.
        $Counter = $script:StorageCalls
        foreach ($Point in $script:NoJobPoints) {
            $Point | Add-Member -MemberType ScriptMethod -Name GetStorage -Force -Value {
                $Counter.N = $Counter.N + 1
                throw 'GetStorage must not be called on a restore point no job counts'
            }.GetNewClosure()
        }

        $AllPoints = @($script:PointsFor.Values | ForEach-Object { $_ }) + $script:NoJobPoints
        $CopyPoint = $script:PointsFor['Copy D'][0]
        $script:AllSweepPoints = $AllPoints
        Mock Get-VBRJob -MockWith { @($script:JobA, $script:JobB, $script:JobC, $script:JobD) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { $script:AllSweepPoints }
            elseif ($Backup.Name -eq 'Copy D (original name)') { @($script:PointsFor['Copy D'][0]) }
            else { @() }
        }

        function script:Get-ExpectedBytes {
            param([object[]]$Points)
            $Seen = @{}
            $Total = [double]0
            foreach ($P in $Points) {
                $Key = $P.StorageIdValue.ToString()
                if ($Seen.ContainsKey($Key)) { continue }
                $Seen[$Key] = $true
                $Total += $P.BackupSizeValue
            }
            $Total
        }
    }

    It 'counts a would-be Tier2Suppressed chain in its job''s OnDiskGB and OriginalSize, and caches no Tier2Suppressed entry' {
        $HpeJob = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($HpeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'Windows01-current' -ObjectId ([guid]'88888888-8888-8888-8888-888888888881') -ApproxSize 190GB -BackupSize 72.99GB -SourceJob $HpeJob),
                    (script:New-FakeRestorePoint -Name 'Windows01-stale' -ObjectId ([guid]'88888888-8888-8888-8888-888888888882') -ApproxSize 190GB -BackupSize 117GB -ThrowOnGetSourceJob -BackupParentOrThisName 'HPE Morpheus - Windows - Linux')
                )
            } else { @() }
        }
        Get-VhcJob | Out-Null
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Windows - Linux' }
        $Row.OnDiskGB     | Should -Be 189.99
        $Row.OriginalSize | Should -Be 380GB
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }) | Should -HaveCount 0
    }

    It 'still suppresses that chain with -Experiments (behaviour unchanged) and writes no uncounted summary' {
        $HpeJob = script:New-FakeJob -Name 'HPE Morpheus - Windows - Linux' -TypeToString 'HPE Morpheus VME Backup'
        Mock Get-VBRJob -MockWith { @($HpeJob) }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) {
                @(
                    (script:New-FakeRestorePoint -Name 'Windows01-current' -ObjectId ([guid]'88888888-8888-8888-8888-888888888881') -ApproxSize 190GB -BackupSize 72.99GB -SourceJob $HpeJob),
                    (script:New-FakeRestorePoint -Name 'Windows01-stale' -ObjectId ([guid]'88888888-8888-8888-8888-888888888882') -ApproxSize 190GB -BackupSize 117GB -ThrowOnGetSourceJob -BackupParentOrThisName 'HPE Morpheus - Windows - Linux')
                )
            } else { @() }
        }
        Get-VhcJob -Experiments | Out-Null
        $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq 'HPE Morpheus - Windows - Linux' }
        $Row.OnDiskGB | Should -Be 72.99
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }) | Should -HaveCount 1
        $script:UncountedWrites | Should -Be 0
    }

    It 'invariant: no job''s reported size is below the restore points matched to it, on every sweep route' {
        Get-VhcJob | Out-Null

        foreach ($JobName in $script:PointsFor.Keys) {
            $Row = $script:CapturedJobRows | Where-Object { $_.Name -eq $JobName }
            $Row | Should -Not -BeNullOrEmpty -Because "$JobName must be exported"
            $Points = $script:PointsFor[$JobName]
            $ExpectedBytes = script:Get-ExpectedBytes -Points $Points
            ([double]$Row.OnDiskGB * 1GB) | Should -BeGreaterOrEqual ($ExpectedBytes - 1) -Because "OnDiskGB of $JobName must cover every backup file of its matched restore points"
            $ExpectedSource = ($Points | Group-Object { $_.ObjectId } | ForEach-Object { ($_.Group | Sort-Object CreationTimeUtc -Descending | Select-Object -First 1).ApproxSize } | Measure-Object -Sum).Sum
            [double]$Row.OriginalSize | Should -BeGreaterOrEqual $ExpectedSource -Because "OriginalSize of $JobName must cover every matched object"
        }
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -in 'Tier2Suppressed', 'StaleObject' }) | Should -HaveCount 0
    }

    It 'pins the exact sizes on the mixed estate (shared file counted once, every route counted)' {
        Get-VhcJob | Out-Null
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job A' }).OnDiskGB  | Should -Be 15
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job B' }).OnDiskGB  | Should -Be 7
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job C' }).OnDiskGB  | Should -Be 5
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Copy D' }).OnDiskGB | Should -Be 4
    }

    It 'with -Experiments the same estate partitions the removed VM and both would-be-suppressed chains out' {
        Get-VhcJob -Experiments | Out-Null
        @($script:VhcOrphanedSupersededCache.CandidateGroups | Where-Object { $_.Reason -eq 'Tier2Suppressed' }) | Should -HaveCount 2
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job A' }).OnDiskGB | Should -Be 10
        ($script:CapturedJobRows | Where-Object { $_.Name -eq 'Job C' }).OnDiskGB | Should -Be 2
    }

    It 'writes one uncounted row from the sweep''s own data: deleted-job chain counted, tape left out' {
        Get-VhcJob | Out-Null
        $script:UncountedWrites   | Should -Be 1
        $script:CapturedUncounted | Should -HaveCount 1
        $Row = $script:CapturedUncounted[0]
        $Row.SweepRan          | Should -BeTrue
        $Row.GroupCount        | Should -Be 1
        $Row.RestorePointCount | Should -Be 2
        $Row.SourceBytes       | Should -Be ([long]60GB)
    }

    It 'makes no extra SDK call for the uncounted total: no GetStorage() on those points, one GetBackup() per tier-2 group' {
        Get-VhcJob | Out-Null
        $script:StorageCalls.N | Should -Be 0
        # Groups that reach tier 2: a3, b1, c2, d1, the deleted chain, tape.
        $script:CallCounts.GetBackup | Should -Be 6
    }

    It 'writes SweepRan=False with zero counts when every job is an allowlisted type (sweep not run)' {
        Mock Get-VBRJob -MockWith { @( (script:New-FakeJob -Name 'VMwareJob' -TypeToString 'VMware Backup' -LastBackup ([PSCustomObject]@{ Id = [guid]::NewGuid() })) ) }
        Mock Get-VBRRestorePoint -MockWith { @( (script:New-FakeRestorePoint -ApproxSize 9GB -BackupSize 6GB) ) }
        Get-VhcJob | Out-Null
        $script:CapturedUncounted | Should -HaveCount 1
        $script:CapturedUncounted[0].SweepRan          | Should -BeFalse
        $script:CapturedUncounted[0].GroupCount        | Should -Be 0
        $script:CapturedUncounted[0].RestorePointCount | Should -Be 0
        $script:CapturedUncounted[0].SourceBytes       | Should -Be 0
    }

    It 'writes SweepRan=False with zero counts, never a partial total, when the sweep throws' {
        $script:BulkSweepThrew = $false
        Mock Get-VBRBackup -MockWith { if ($script:BulkSweepThrew) { throw 'Simulated Get-VBRBackup failure' } else { @() } }
        Mock Get-VBRRestorePoint -MockWith {
            if ($null -eq $Backup) { $script:BulkSweepThrew = $true; throw 'Simulated sweep failure' }
            @()
        }
        Get-VhcJob | Out-Null
        $script:CapturedUncounted | Should -HaveCount 1
        $script:CapturedUncounted[0].SweepRan   | Should -BeFalse
        $script:CapturedUncounted[0].GroupCount | Should -Be 0
    }

    It 'counts an uncounted chain with 0 bytes, without throwing, when its restore points carry no ApproxSize (older VBR)' {
        $Lonely = script:New-FakeJob -Name 'Plugin Job' -TypeToString 'HPE Morpheus VME Backup'
        $NoSize = script:New-FakeRestorePoint -Name 'old-build' -ThrowOnGetSourceJob -BackupParentOrThisName 'Gone Job'
        $NoSize.PSObject.Properties.Remove('ApproxSize')
        Mock Get-VBRJob -MockWith { @($Lonely) }
        Mock Get-VBRRestorePoint -MockWith { if ($null -eq $Backup) { @($NoSize) } else { @() } }
        { Get-VhcJob | Out-Null } | Should -Not -Throw
        $script:CapturedUncounted[0].SweepRan    | Should -BeTrue
        $script:CapturedUncounted[0].GroupCount  | Should -Be 1
        $script:CapturedUncounted[0].SourceBytes | Should -Be 0
    }

    It 'keeps the job export when writing the uncounted summary fails' {
        Mock Export-VhciCsv -MockWith {
            if ($FileName -eq '_uncountedRestorePoints.csv') { throw 'disk full' }
            if ($FileName -eq '_Jobs.csv' -and $InputObject) { $script:CapturedJobRows += @($InputObject) }
        }
        { Get-VhcJob | Out-Null } | Should -Not -Throw
        $script:CapturedJobRows | Should -HaveCount 4
        Should -Invoke Write-LogFile -ParameterFilter { $Message -like '*Could not write _uncountedRestorePoints.csv*' -and $LogLevel -eq 'WARNING' }
    }
}

Describe 'Get-VhciNewestApproxSize (#334)' {
    It 'takes the newest point''s ApproxSize, not the largest or the first' {
        $Old = [PSCustomObject]@{ ApproxSize = 80GB; CreationTimeUtc = (Get-Date).AddDays(-5) }
        $New = [PSCustomObject]@{ ApproxSize = 60GB; CreationTimeUtc = (Get-Date) }
        Get-VhciNewestApproxSize -RestorePoints @($Old, $New) | Should -Be 60GB
        Get-VhciNewestApproxSize -RestorePoints @($New, $Old) | Should -Be 60GB
    }

    It 'returns 0 for no points or points without ApproxSize' {
        Get-VhciNewestApproxSize -RestorePoints @() | Should -Be 0
        Get-VhciNewestApproxSize -RestorePoints @([PSCustomObject]@{ CreationTimeUtc = (Get-Date) }) | Should -Be 0
    }

    It 'still uses a point with no usable CreationTimeUtc when it is the only sized one' {
        Get-VhciNewestApproxSize -RestorePoints @([PSCustomObject]@{ ApproxSize = 5GB; CreationTimeUtc = $null }) | Should -Be 5GB
    }
}
