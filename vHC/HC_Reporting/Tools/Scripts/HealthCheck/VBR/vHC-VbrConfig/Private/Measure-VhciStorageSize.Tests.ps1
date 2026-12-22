#Requires -Version 7.0
# Pester v5 tests for Get-VhciStorageKey / Measure-VhciDistinctStorageSize (#315).
# Jobs without per-machine backup files store many VMs in one file, and every
# VM's restore point returns that same storage, so sizes must be added once per
# storage Id.

BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Public/Write-LogFile.ps1')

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
    It 'skips a GetStorage() failure and preserves counted file keys (#199)' {
        Mock Write-LogFile {}
        $s = [guid]::NewGuid()
        $r = Measure-VhciDistinctStorageSize -JobName 'TestJob' -RestorePoints @(
            (New-FakePoint -Throw), (New-FakePoint $s 2GB), (New-FakePoint $s 2GB)
        )
        $r.TotalBytes | Should -Be 2GB
        $r.PointCount | Should -Be 3
        $r.FileCount | Should -Be 1
        @($r.Keys) | Should -Be @($s.ToString())
        Should -Invoke Write-LogFile -Exactly -Times 1 -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -like '*TestJob*restore point ''p''*GetStorage failed*'
        }
    }
}
