#Requires -Version 7.0
# Pester v5 tests for Get-VhciTapeInfrastructure (ISC-42, ISC-44).
#
# CTapeJobInfo reads _TapeJobs.csv by position, and Export-Csv takes the header
# from the first object. On VBR 13.x a file-to-tape job has a different property
# set from a backup-to-tape job, so a file-to-tape job listed first shifted every
# column. The fake job types below carry the property order Veeam's own types
# have on 13.2.0.193.

BeforeAll {
    if (-not ('VhcTest.VBRFileToTapeJob' -as [type])) {
        Add-Type -TypeDefinition @'
namespace VhcTest {
    public class FakeCBackupJob { public override string ToString() { return "Veeam.Backup.Core.CBackupJob"; } }
    public class VBRFileToTapeJob {
        public string FullBackupPolicy { get; set; }
        public string IncrementalBackupPolicy { get; set; }
        public string Object { get; set; }
        public string NdmpObject { get; set; }
        public bool UseVss { get; set; }
        public string GFSMediaSetsToExport { get; set; }
        public string GFSScheduleOptions { get; set; }
        public string ParallelDriveOptions { get; set; }
        public bool EnableFileAclChangeTracking { get; set; }
        public bool EjectCurrentMedium { get; set; }
        public bool ExportCurrentMediaSet { get; set; }
        public string ExportDays { get; set; }
        public string FullBackupMediaPool { get; set; }
        public string IncrementalBackupMediaPool { get; set; }
        public bool UseHardwareCompression { get; set; }
        public string NotificationOptions { get; set; }
        public string JobScriptOptions { get; set; }
        public bool Enabled { get; set; }
        public string NextRun { get; set; }
        public string Target { get; set; }
        public string Type { get; set; }
        public string LastResult { get; set; }
        public string LastState { get; set; }
        public string Id { get; set; }
        public string Name { get; set; }
        public string Description { get; set; }
    }
    public class VBRObjectToTapeJob {
        public string FullBackupPolicy { get; set; }
        public string IncrementalBackupPolicy { get; set; }
        public string Object { get; set; }
        public string GFSMediaSetsToExport { get; set; }
        public string GFSScheduleOptions { get; set; }
        public bool EnableFileAclChangeTracking { get; set; }
        public string ParallelDriveOptions { get; set; }
        public bool EjectCurrentMedium { get; set; }
        public bool ExportCurrentMediaSet { get; set; }
        public string ExportDays { get; set; }
        public string FullBackupMediaPool { get; set; }
        public string IncrementalBackupMediaPool { get; set; }
        public bool UseHardwareCompression { get; set; }
        public string NotificationOptions { get; set; }
        public string JobScriptOptions { get; set; }
        public bool Enabled { get; set; }
        public string NextRun { get; set; }
        public string Target { get; set; }
        public string Type { get; set; }
        public string LastResult { get; set; }
        public string LastState { get; set; }
        public string Id { get; set; }
        public string Name { get; set; }
        public string Description { get; set; }
    }
    public class VBRBackupToTapeJob {
        public string FullBackupPolicy { get; set; }
        public object Object { get; set; }
        public bool ProcessIncrementalBackup { get; set; }
        public string ScheduleOptions { get; set; }
        public bool WaitForBackupJobs { get; set; }
        public string WaitPeriod { get; set; }
        public string GFSScheduleOptions { get; set; }
        public bool AlwaysCopyFromLatestFull { get; set; }
        public string ParallelDriveOptions { get; set; }
        public bool EjectCurrentMedium { get; set; }
        public bool ExportCurrentMediaSet { get; set; }
        public string ExportDays { get; set; }
        public string FullBackupMediaPool { get; set; }
        public string IncrementalBackupMediaPool { get; set; }
        public bool UseHardwareCompression { get; set; }
        public string NotificationOptions { get; set; }
        public string JobScriptOptions { get; set; }
        public bool Enabled { get; set; }
        public string NextRun { get; set; }
        public string Target { get; set; }
        public string Type { get; set; }
        public string LastResult { get; set; }
        public string LastState { get; set; }
        public string Id { get; set; }
        public string Name { get; set; }
        public string Description { get; set; }
    }
}
'@
    }

    foreach ($stub in 'Get-VBRTapeJob', 'Get-VBRTapeServer', 'Get-VBRTapeLibrary', 'Get-VBRTapeMediaPool', 'Get-VBRTapeVault') {
        if (-not (Get-Command $stub -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
            Set-Item -Path "function:global:$stub" -Value { [CmdletBinding()] param() }
        }
    }

    $moduleRoot = Split-Path -Parent $PSScriptRoot
    . (Join-Path $moduleRoot 'Public/Write-LogFile.ps1')
    . (Join-Path $moduleRoot 'Private/Protect-VhciCsvInjection.ps1')
    . (Join-Path $moduleRoot 'Private/Export-VhciCsv.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    $readerPath = Join-Path $PSScriptRoot '../../../../../../Functions/Reporting/DataTypes/Tape/CTapeJobInfo.cs'
    $readerSource = Get-Content -LiteralPath $readerPath -Raw
    $script:ReaderOrder = [regex]::Matches($readerSource, '\[Index\((\d+)\)\]\s*public\s+string\s+(\w+)') |
        Sort-Object { [int]$_.Groups[1].Value } |
        ForEach-Object { $_.Groups[2].Value }

    function script:New-FileToTapeJob {
        [VhcTest.VBRFileToTapeJob]@{
            FullBackupPolicy = 'Weekly'; IncrementalBackupPolicy = 'Daily'; Object = '\\nas01\share'
            NdmpObject = ''; UseVss = $true; EjectCurrentMedium = $false; ExportCurrentMediaSet = $true
            FullBackupMediaPool = 'File Full'; IncrementalBackupMediaPool = 'File Inc'; UseHardwareCompression = $true
            Enabled = $true; NextRun = '2026-12-06 22:00:00'; Type = 'FileToTape'; LastResult = 'Success'
            LastState = 'Stopped'; Id = '11111111-1111-1111-1111-111111111111'; Name = 'Job_28'; Description = 'file to tape'
        }
    }

    function script:New-ObjectToTapeJob {
        [VhcTest.VBRObjectToTapeJob]@{
            FullBackupPolicy = 'Weekly'; IncrementalBackupPolicy = 'Daily'; Object = 'bucket-01'
            EjectCurrentMedium = $true; ExportCurrentMediaSet = $false; FullBackupMediaPool = 'Object Full'
            IncrementalBackupMediaPool = 'Object Inc'; UseHardwareCompression = $true; Enabled = $true
            NextRun = '2026-12-08 03:00:00'; Type = 'ObjectToTape'; LastResult = 'Failed'; LastState = 'Stopped'
            Id = '44444444-4444-4444-4444-444444444444'; Name = 'Job_40'; Description = 'object to tape'
        }
    }

    function script:New-BackupToTapeJob {
        param([string]$Name = 'Job_30', [bool]$Incremental = $true)
        [VhcTest.VBRBackupToTapeJob]@{
            FullBackupPolicy = 'Monthly'; Object = [VhcTest.FakeCBackupJob]::new(); ProcessIncrementalBackup = $Incremental
            ScheduleOptions = 'Daily at 22:00'; WaitForBackupJobs = $true; WaitPeriod = '00:30:00'
            AlwaysCopyFromLatestFull = $false; EjectCurrentMedium = $true; ExportCurrentMediaSet = $false
            FullBackupMediaPool = 'Backup Full'; IncrementalBackupMediaPool = 'Backup Inc'; UseHardwareCompression = $false
            Enabled = $false; NextRun = '2026-12-07 01:00:00'; Type = 'BackupToTape'; LastResult = 'Warning'
            LastState = 'Stopped'; Id = '22222222-2222-2222-2222-222222222222'; Name = $Name; Description = 'backup to tape'
        }
    }
}

Describe 'Get-VhciTapeInfrastructure: _TapeJobs.csv columns' {

    BeforeEach {
        $script:ReportPath = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:ReportPath | Out-Null
        $script:VBRServer = 'srv'
        $script:TapeJobsFile = Join-Path $script:ReportPath 'srv_TapeJobs.csv'
        Mock Write-LogFile -MockWith { }
        Mock Get-VBRTapeServer -MockWith { }
        Mock Get-VBRTapeLibrary -MockWith { }
        Mock Get-VBRTapeMediaPool -MockWith { }
        Mock Get-VBRTapeVault -MockWith { }
    }

    It 'reads the 26 reader columns from CTapeJobInfo.cs' {
        $script:ReaderOrder.Count | Should -Be 26
        $script:ReaderOrder[2] | Should -Be 'ProcessIncrementalBackup'
    }

    It 'writes the header in reader order when the first job is <First>' -ForEach @(
        @{ First = 'file-to-tape' }
        @{ First = 'backup-to-tape' }
        @{ First = 'object-to-tape' }
    ) {
        switch ($First) {
            'file-to-tape'   { Mock Get-VBRTapeJob -MockWith { script:New-FileToTapeJob; script:New-BackupToTapeJob; script:New-ObjectToTapeJob } }
            'backup-to-tape' { Mock Get-VBRTapeJob -MockWith { script:New-BackupToTapeJob; script:New-FileToTapeJob; script:New-ObjectToTapeJob } }
            'object-to-tape' { Mock Get-VBRTapeJob -MockWith { script:New-ObjectToTapeJob; script:New-FileToTapeJob; script:New-BackupToTapeJob } }
        }

        Get-VhciTapeInfrastructure

        $header = (Get-Content -LiteralPath $script:TapeJobsFile -TotalCount 1) -replace '"', ''
        $header -split ',' | Should -Be $script:ReaderOrder
    }

    It 'gives every row its own values and leaves the backup-to-tape-only columns blank for file-to-tape and object-to-tape' {
        Mock Get-VBRTapeJob -MockWith { script:New-ObjectToTapeJob; script:New-FileToTapeJob; script:New-BackupToTapeJob }

        Get-VhciTapeInfrastructure

        $rows = @(Import-Csv -LiteralPath $script:TapeJobsFile)
        $rows.Count | Should -Be 3

        $object = $rows | Where-Object Name -eq 'Job_40'
        $object.ProcessIncrementalBackup | Should -BeNullOrEmpty
        $object.ScheduleOptions | Should -BeNullOrEmpty
        $object.Object | Should -Be 'bucket-01'
        $object.FullBackupMediaPool | Should -Be 'Object Full'
        $object.EjectCurrentMedium | Should -Be 'True'
        $object.LastResult | Should -Be 'Failed'
        $object.Type | Should -Be 'ObjectToTape'

        $file = $rows | Where-Object Name -eq 'Job_28'
        $file.ProcessIncrementalBackup | Should -BeNullOrEmpty
        $file.ScheduleOptions | Should -BeNullOrEmpty
        $file.WaitForBackupJobs | Should -BeNullOrEmpty
        $file.WaitPeriod | Should -BeNullOrEmpty
        $file.AlwaysCopyFromLatestFull | Should -BeNullOrEmpty
        $file.Object | Should -Be '\\nas01\share'
        $file.FullBackupMediaPool | Should -Be 'File Full'
        $file.IncrementalBackupMediaPool | Should -Be 'File Inc'
        $file.ExportCurrentMediaSet | Should -Be 'True'
        $file.Enabled | Should -Be 'True'
        $file.LastResult | Should -Be 'Success'
        $file.Type | Should -Be 'FileToTape'

        $backup = $rows | Where-Object Name -eq 'Job_30'
        $backup.ProcessIncrementalBackup | Should -Be 'True'
        $backup.Object | Should -Be 'Veeam.Backup.Core.CBackupJob'
        $backup.ScheduleOptions | Should -Be 'Daily at 22:00'
        $backup.WaitPeriod | Should -Be '00:30:00'
        $backup.FullBackupMediaPool | Should -Be 'Backup Full'
        $backup.Enabled | Should -Be 'False'
        $backup.LastResult | Should -Be 'Warning'
        $backup.Type | Should -Be 'BackupToTape'
    }

    It 'writes the same file as before when every job is backup-to-tape' {
        Mock Get-VBRTapeJob -MockWith { script:New-BackupToTapeJob -Name 'A' -Incremental $true; script:New-BackupToTapeJob -Name 'B' -Incremental $false }

        Get-VhciTapeInfrastructure

        $before = Join-Path $TestDrive 'before.csv'
        @((script:New-BackupToTapeJob -Name 'A' -Incremental $true), (script:New-BackupToTapeJob -Name 'B' -Incremental $false)) |
            Protect-VhciCsvInjection | Export-Csv -Path $before -NoTypeInformation
        [System.IO.File]::ReadAllBytes($script:TapeJobsFile) | Should -Be ([System.IO.File]::ReadAllBytes($before))
    }

    It 'writes no _TapeJobs.csv when there are no tape jobs' {
        Mock Get-VBRTapeJob -MockWith { }

        Get-VhciTapeInfrastructure

        Test-Path -LiteralPath $script:TapeJobsFile | Should -BeFalse
    }
}
