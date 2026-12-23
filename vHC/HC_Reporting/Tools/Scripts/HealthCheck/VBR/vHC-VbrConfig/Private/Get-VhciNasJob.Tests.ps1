#Requires -Version 7.0
# Pester v5 tests for Get-VhciNasJob and the missing-repository tolerance helpers.
#
# Background: the lab VBR server had one repository deleted out from under existing
# objects. Veeam then throws "Unable to find repository id <guid>" while listing, and
# because the collectors run with $ErrorActionPreference = 'Stop', that one object threw
# away _nasBackup.csv and _nasBCJ.csv entirely. A customer should not have to repair their
# estate for vHC to work: the broken object is skipped (WARNING, never ERROR), everything
# else is collected, and the CSVs are still written. A real failure still fails.
#
# Convention follows Get-VhcJob.Tests.ps1: stub the Veeam cmdlets, dot-source the
# production logger and helpers, mock Write-LogFile to capture log levels.

BeforeAll {
    foreach ($stub in @('Get-VBRUnstructuredBackupJob', 'Get-VBRNASBackupCopyJob')) {
        if (-not (Get-Command $stub -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
            Set-Item -Path "function:global:$stub" -Value { [CmdletBinding()] param([string]$Name) }
        }
    }
    if (-not (Get-Command Get-VBRUnstructuredBackup -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRUnstructuredBackup { [CmdletBinding()] param() }
    }
    if (-not (Get-Command Get-VBRUnstructuredBackupRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRUnstructuredBackupRestorePoint { [CmdletBinding()] param($Backup) }
    }
    if (-not (Get-Command Get-VBRUnstructuredServer -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Get-VBRUnstructuredServer { [CmdletBinding()] param() }
    }
    foreach ($stub in @('Get-VBRUnstructuredBackupSession', 'Get-VBRUnstructuredBackupTaskSession')) {
        if (-not (Get-Command $stub -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
            Set-Item -Path "function:global:$stub" -Value { [CmdletBinding()] param([string[]]$Name, $Session) }
        }
    }
    if (-not (Get-Command Export-VhciCsv -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
        function global:Export-VhciCsv { param([Parameter(ValueFromPipeline = $true)]$InputObject, [string]$FileName) process {} }
    }

    $moduleRoot = Split-Path -Parent $PSScriptRoot
    . (Join-Path $moduleRoot 'Public/Write-LogFile.ps1')
    . (Join-Path $moduleRoot 'Private/Get-VhciMissingRepositoryId.ps1')
    . (Join-Path $moduleRoot 'Private/Register-VhciBrokenRepositoryReference.ps1')
    . (Join-Path $moduleRoot 'Private/Invoke-VhciTolerantEnumeration.ps1')
    . (Join-Path $moduleRoot 'Private/Add-VhciModuleError.ps1')
    $script:ModuleErrors = [System.Collections.Generic.List[PSCustomObject]]::new()
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    function script:New-NasJob {
        param([string]$Name, [string]$JobType = 'NasBackup')
        [PSCustomObject]@{ Name = $Name; JobType = $JobType; Id = [guid]::NewGuid() }
    }
}

Describe 'Get-VhciMissingRepositoryId' {
    It 'extracts the repository id from the Veeam message' {
        Get-VhciMissingRepositoryId -Message 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' |
            Should -Be '280cd331-b099-4617-b59b-7488ad8d6046'
    }

    It 'extracts it when the message carries extra text around it' {
        Get-VhciMissingRepositoryId -Message 'Job failed. Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046.' |
            Should -Be '280cd331-b099-4617-b59b-7488ad8d6046'
    }

    It 'returns nothing for any other error' {
        Get-VhciMissingRepositoryId -Message 'The RPC server is unavailable' | Should -BeNullOrEmpty
        Get-VhciMissingRepositoryId -Message '' | Should -BeNullOrEmpty
        Get-VhciMissingRepositoryId -Message $null | Should -BeNullOrEmpty
    }
}

Describe 'Get-VhciNasJob: a NAS job references a repository that no longer exists' {

    BeforeEach {
        $script:Exported = @{}
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:MissingRepoMessage = 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046'

        $script:JobA   = script:New-NasJob -Name 'NasA'
        $script:JobBad = script:New-NasJob -Name 'NasBad'
        $script:JobC   = script:New-NasJob -Name 'NasC'

        $script:ModuleErrors = [System.Collections.Generic.List[PSCustomObject]]::new()
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRNASBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRNASBackupCopyJob' } }
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRUnstructuredBackupCopyJob' } -MockWith { }
        Mock Write-LogFile -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if (-not $script:Exported.ContainsKey($FileName)) { $script:Exported[$FileName] = @() }
            if ($null -ne $InputObject) { $script:Exported[$FileName] += @($InputObject) }
        }
        Mock Get-VBRUnstructuredBackup -MockWith { @() }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith { @() }
        Mock Get-VBRNASBackupCopyJob -MockWith { @() }
    }

    It 'reads the remaining jobs one by one when Veeam aborts the listing, and writes the CSV' {
        Mock Get-VBRUnstructuredBackupJob -MockWith {
            if ($Name) {
                if ($Name -eq 'NasBad') { throw $script:MissingRepoMessage }
                return @($script:JobA, $script:JobC) | Where-Object { $_.Name -eq $Name }
            }
            $script:JobA
            throw $script:MissingRepoMessage
        }

        { Get-VhciNasJob -Jobs @($script:JobA, $script:JobBad, $script:JobC) } | Should -Not -Throw

        $script:Exported.ContainsKey('_nasBackup.csv') | Should -BeTrue
        @($script:Exported['_nasBackup.csv'].Name | Sort-Object) | Should -Be @('NasA', 'NasC')
    }

    It 'logs a WARNING naming the job and the repository id, never an ERROR' {
        Mock Get-VBRUnstructuredBackupJob -MockWith {
            if ($Name) {
                if ($Name -eq 'NasBad') { throw $script:MissingRepoMessage }
                return @($script:JobA, $script:JobC) | Where-Object { $_.Name -eq $Name }
            }
            $script:JobA
            throw $script:MissingRepoMessage
        }

        Get-VhciNasJob -Jobs @($script:JobA, $script:JobBad, $script:JobC)

        Should -Invoke Write-LogFile -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -match "NAS backup job 'NasBad'" -and $Message -match '280cd331-b099-4617-b59b-7488ad8d6046'
        }
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        $Entry = @($script:BrokenRepositoryReferences | Where-Object { $_.ObjectName -eq 'NasBad' })
        $Entry | Should -HaveCount 1
        $Entry[0].RepositoryId | Should -Be '280cd331-b099-4617-b59b-7488ad8d6046'
    }

    It 'keeps every other job when Veeam reports the bad one as a non-terminating error' {
        Mock Get-VBRUnstructuredBackupJob -MockWith {
            $script:JobA
            Write-Error -Message $script:MissingRepoMessage -TargetObject $script:JobBad -ErrorAction Continue
            $script:JobC
        }

        { Get-VhciNasJob } | Should -Not -Throw

        @($script:Exported['_nasBackup.csv'].Name | Sort-Object) | Should -Be @('NasA', 'NasC')
        @($script:BrokenRepositoryReferences | Where-Object { $_.ObjectName -eq 'NasBad' }) | Should -HaveCount 1
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
    }

    It 'keeps the jobs read before the abort when no job names are known' {
        Mock Get-VBRUnstructuredBackupJob -MockWith {
            $script:JobA
            throw $script:MissingRepoMessage
        }

        { Get-VhciNasJob } | Should -Not -Throw

        @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('NasA')
        Should -Invoke Write-LogFile -ParameterFilter { $LogLevel -eq 'WARNING' -and $Message -match '280cd331' }
    }

    It 'still writes _nasBCJ.csv when a backup copy job is the broken one' {
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA) }
        $CopyGood = script:New-NasJob -Name 'CopyGood' -JobType 'NasBackupCopy'
        $CopyBad  = script:New-NasJob -Name 'CopyBad'  -JobType 'NasBackupCopy'
        Mock Get-VBRNASBackupCopyJob -MockWith {
            if ($Name) {
                if ($Name -eq 'CopyBad') { throw $script:MissingRepoMessage }
                return $CopyGood
            }
            throw $script:MissingRepoMessage
        }

        { Get-VhciNasJob -Jobs @($script:JobA, $CopyGood, $CopyBad) } | Should -Not -Throw

        @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('NasA')
        @($script:Exported['_nasBCJ.csv'].Name)    | Should -Be @('CopyGood')
        Should -Invoke Write-LogFile -ParameterFilter { $LogLevel -eq 'WARNING' -and $Message -match "NAS backup copy job 'CopyBad'" }
    }

    It 'leaves the size blank, not zero, for a backup whose restore points cannot be read' {
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA, $script:JobBad) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:JobA, $script:JobBad) }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith {
            if ($Backup.Name -eq 'NasBad') { throw $script:MissingRepoMessage }
            @()
        }

        { Get-VhciNasJob } | Should -Not -Throw

        $Rows = @($script:Exported['_nasBackup.csv'])
        $Rows | Should -HaveCount 2
        ($Rows | Where-Object { $_.Name -eq 'NasA' }).OnDiskGB   | Should -Be 0
        ($Rows | Where-Object { $_.Name -eq 'NasBad' }).OnDiskGB | Should -BeNullOrEmpty
        ($Rows | Where-Object { $_.Name -eq 'NasBad' }).SourceGB | Should -BeNullOrEmpty
        Should -Invoke Write-LogFile -ParameterFilter { $LogLevel -eq 'WARNING' -and $Message -match "NAS backup 'NasBad'" -and $Message -match '280cd331' }
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
    }

    It 'gives every row the size columns, so the CSV header survives when the FIRST job is the broken one' {
        # Export-Csv takes the header from the first object: the broken job has no backup
        # chain, so it never gets OnDiskGB/SourceGB from the size loop.
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobBad, $script:JobA) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:JobA) }

        { Get-VhciNasJob } | Should -Not -Throw

        $Rows = @($script:Exported['_nasBackup.csv'])
        $Rows | Should -HaveCount 2
        $Rows[0].Name | Should -Be 'NasBad'
        foreach ($Row in $Rows) {
            $Row.PSObject.Properties.Name | Should -Contain 'OnDiskGB'
            $Row.PSObject.Properties.Name | Should -Contain 'SourceGB'
            $Row.PSObject.Properties.Name | Should -Contain 'JobType'
        }
        $Header = ($Rows | ConvertTo-Csv -NoTypeInformation)[0]
        $Header | Should -Match '"OnDiskGB"'
        $Header | Should -Match '"SourceGB"'
        # Unknown, not 0.
        $Rows[0].OnDiskGB | Should -BeNullOrEmpty
        $Rows[1].OnDiskGB | Should -Be 0
    }

    It 'leaves the size of a share blank, as a broken repository reference, when its repository is gone' {
        Mock Get-VhciNasPointInfo -MockWith { throw $script:MissingRepoMessage }
        Mock Get-VhciNasPointOnDiskByte -MockWith { throw $script:MissingRepoMessage }
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:JobA) }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith { @([PSCustomObject]@{ ServerName = '\\nas01\share'; Id = [guid]::NewGuid() }) }

        { Get-VhciNasJob } | Should -Not -Throw

        $Entry = @($script:BrokenRepositoryReferences | Where-Object { $_.ObjectType -eq 'NAS share' })
        $Entry | Should -HaveCount 1
        $Entry[0].ObjectName | Should -Be 'NasA / \\nas01\share'
        @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -BeNullOrEmpty
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
    }

    It 'gives the size columns to a job whose restore points threw a missing-repository error, even when it is first' {
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobBad, $script:JobA) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:JobBad, $script:JobA) }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith {
            if ($Backup.Name -eq 'NasBad') { throw $script:MissingRepoMessage }
            @()
        }

        Get-VhciNasJob

        $Header = (@($script:Exported['_nasBackup.csv']) | ConvertTo-Csv -NoTypeInformation)[0]
        $Header | Should -Match '"OnDiskGB"'
        $Header | Should -Match '"SourceGB"'
    }

    It 'logs a WARNING, not a broken repository, for an error that is not a missing repository' {
        Mock Get-VBRUnstructuredBackupJob -MockWith { throw 'The RPC server is unavailable' }

        { Get-VhciNasJob } | Should -Not -Throw

        Should -Invoke Write-LogFile -ParameterFilter {
            $LogLevel -eq 'WARNING' -and $Message -match 'Get-VBRUnstructuredBackupJob' -and $Message -match 'RPC server is unavailable'
        }
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        $script:Exported.ContainsKey('_nasBackup.csv') | Should -BeFalse
        @($script:BrokenRepositoryReferences) | Should -HaveCount 0
    }
}

Describe 'Get-VhciNasJob: one NAS listing fails with an error that is not a missing repository' {

    BeforeEach {
        $script:Exported = @{}
        $script:CallOrder = [System.Collections.Generic.List[string]]::new()
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:PathCommander = 'Unable to get path commander.'
        $script:ModuleErrors = [System.Collections.Generic.List[PSCustomObject]]::new()
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRNASBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRNASBackupCopyJob' } }
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRUnstructuredBackupCopyJob' } -MockWith { }

        $script:JobA  = script:New-NasJob -Name 'NasA'
        $script:JobB  = script:New-NasJob -Name 'NasB'
        $script:CopyA = script:New-NasJob -Name 'CopyA' -JobType 'NasBackupCopy'

        Mock Write-LogFile -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if (-not $script:Exported.ContainsKey($FileName)) {
                $script:Exported[$FileName] = @()
                $script:CallOrder.Add("export $FileName")
            }
            if ($null -ne $InputObject) { $script:Exported[$FileName] += @($InputObject) }
        }
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA, $script:JobB) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:JobA, $script:JobB) }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith { @() }
        Mock Get-VBRNASBackupCopyJob -MockWith { $script:CallOrder.Add('copy listing'); @($script:CopyA) }
    }

    Context 'Get-VBRUnstructuredBackupJob fails (<Kind>)' -ForEach @(
        @{ Kind = 'terminating' }
        @{ Kind = 'non-terminating' }
    ) {
        BeforeEach {
            if ($Kind -eq 'terminating') {
                Mock Get-VBRUnstructuredBackupJob -MockWith { throw $script:PathCommander }
            } else {
                Mock Get-VBRUnstructuredBackupJob -MockWith { Write-Error -Message $script:PathCommander -ErrorAction Continue }
            }
        }

        It 'writes no _nasBackup.csv and says so in a WARNING naming the cmdlet, never an ERROR' {
            { Get-VhciNasJob -Jobs @($script:JobA, $script:JobB, $script:CopyA) } | Should -Not -Throw

            @($script:ModuleErrors | Where-Object { $_.CollectorName -eq 'Jobs' -and $_.Error -match 'Get-VBRUnstructuredBackupJob' }) | Should -HaveCount 1

            $script:Exported.ContainsKey('_nasBackup.csv') | Should -BeFalse
            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match 'Get-VBRUnstructuredBackupJob' -and
                $Message -match [regex]::Escape($script:PathCommander) -and $Message -match '_nasBackup\.csv is not written'
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
            @($script:BrokenRepositoryReferences) | Should -HaveCount 0
        }

        It 'still lists and writes the NAS backup copy jobs' {
            Get-VhciNasJob -Jobs @($script:JobA, $script:JobB, $script:CopyA)

            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
            Should -Invoke Get-VBRUnstructuredBackup -Times 0
        }
    }

    Context 'Get-VBRUnstructuredBackup fails (<Kind>)' -ForEach @(
        @{ Kind = 'terminating' }
        @{ Kind = 'non-terminating' }
    ) {
        BeforeEach {
            if ($Kind -eq 'terminating') {
                Mock Get-VBRUnstructuredBackup -MockWith { throw $script:PathCommander }
            } else {
                Mock Get-VBRUnstructuredBackup -MockWith { Write-Error -Message $script:PathCommander -ErrorAction Continue }
            }
        }

        It 'writes every NAS job with blank sizes, before the copy-job listing runs' {
            { Get-VhciNasJob } | Should -Not -Throw

            $Rows = @($script:Exported['_nasBackup.csv'])
            @($Rows.Name) | Should -Be @('NasA', 'NasB')
            foreach ($Row in $Rows) {
                $Row.PSObject.Properties.Name | Should -Contain 'OnDiskGB'
                $Row.PSObject.Properties.Name | Should -Contain 'SourceGB'
                $Row.OnDiskGB | Should -BeNullOrEmpty
                $Row.SourceGB | Should -BeNullOrEmpty
                $Row.PSObject.Properties.Name | Should -Contain 'JobType'
            }
            $script:CallOrder.IndexOf('export _nasBackup.csv') | Should -BeGreaterOrEqual 0
            $script:CallOrder.IndexOf('export _nasBackup.csv') | Should -BeLessThan $script:CallOrder.IndexOf('copy listing')
        }

        It 'logs one WARNING naming the cmdlet, never an ERROR, and still writes the copy jobs' {
            Get-VhciNasJob

            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match 'Get-VBRUnstructuredBackup\b' -and
                $Message -notmatch 'Get-VBRUnstructuredBackupJob' -and $Message -match [regex]::Escape($script:PathCommander)
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
            Should -Invoke Get-VBRUnstructuredBackupRestorePoint -Times 0
        }
    }

    Context 'the NAS backup copy job listing fails (<Kind>)' -ForEach @(
        @{ Kind = 'terminating' }
        @{ Kind = 'non-terminating' }
    ) {
        BeforeEach {
            if ($Kind -eq 'terminating') {
                Mock Get-VBRNASBackupCopyJob -MockWith { throw $script:PathCommander }
            } else {
                Mock Get-VBRNASBackupCopyJob -MockWith { Write-Error -Message $script:PathCommander -ErrorAction Continue }
            }
        }

        It 'still writes _nasBackup.csv with its sizes and logs one WARNING naming the cmdlet, never an ERROR' {
            { Get-VhciNasJob -Jobs @($script:JobA, $script:JobB, $script:CopyA) } | Should -Not -Throw

            @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('NasA', 'NasB')
            @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -Be 0
            $script:Exported.ContainsKey('_nasBCJ.csv') | Should -BeFalse
            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match 'Get-VBRNASBackupCopyJob' -and $Message -match [regex]::Escape($script:PathCommander)
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        }
    }

    Context 'both NAS copy cmdlets exist' {
        BeforeAll {
            function global:Get-VBRUnstructuredBackupCopyJob { [CmdletBinding()] param([string]$Name) }
        }
        AfterAll {
            Remove-Item -Path Function:\Get-VBRUnstructuredBackupCopyJob -ErrorAction SilentlyContinue
        }
        BeforeEach {
            Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRUnstructuredBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRUnstructuredBackupCopyJob' } }
            Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRNASBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRNASBackupCopyJob' } }
            Mock Get-VBRUnstructuredBackupCopyJob -MockWith { }
        }

        It 'lists copy jobs with Get-VBRNASBackupCopyJob only, even though the newer cmdlet exists' {
            Mock Get-VBRNASBackupCopyJob -MockWith { $script:CallOrder.Add('old copy'); @($script:CopyA) }
            Mock Get-VBRUnstructuredBackupCopyJob -MockWith { @($script:CopyA, (script:New-NasJob -Name 'ObjCopy' -JobType 'NasBackupCopy')) }

            Get-VhciNasJob

            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
            Should -Invoke Get-VBRNASBackupCopyJob -Times 1 -Exactly
            Should -Invoke Get-VBRUnstructuredBackupCopyJob -Times 0
        }

        It 'ignores the obsolete warning from Get-VBRNASBackupCopyJob, even when warnings are errors' {
            Mock Get-VBRNASBackupCopyJob -MockWith {
                Write-Warning 'The cmdlet is obsolete. Use Get-VBRUnstructuredBackupCopyJob instead.'
                @($script:CopyA)
            }

            $saved = $WarningPreference
            try {
                $WarningPreference = 'Stop'
                { Get-VhciNasJob } | Should -Not -Throw
            } finally {
                $WarningPreference = $saved
            }

            @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('NasA', 'NasB')
            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
            Should -Invoke Get-VBRUnstructuredBackupCopyJob -Times 0
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $Message -match 'obsolete' }
            @($script:ModuleErrors | Where-Object { $_.Error -match 'obsolete' }) | Should -HaveCount 0
        }
    }

    Context 'only Get-VBRUnstructuredBackupCopyJob exists' {
        BeforeAll {
            if (-not ('VhciTest.VBRNASBackupJob' -as [type])) {
                Add-Type -TypeDefinition @'
namespace VhciTest {
    public class VBRNASBackupJob {
        public System.Guid Id { get; set; }
        public string Name { get; set; }
    }
    public class VBRObjectStorageBackupJob {
        public System.Guid Id { get; set; }
        public string Name { get; set; }
    }
    public class NasBackupCopyJob {
        public string Name { get; set; }
        public System.Guid[] LinkedJobIds { get; set; }
    }
}
'@
            }
            if (-not (Get-Command Get-VBRUnstructuredBackupCopyJob -ErrorAction SilentlyContinue)) {
                function global:Get-VBRUnstructuredBackupCopyJob { [CmdletBinding()] param([string]$Name) }
            }
        }
        BeforeEach {
            Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRNASBackupCopyJob' } -MockWith { }
            Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRUnstructuredBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRUnstructuredBackupCopyJob' } }

            $script:NasId = [guid]'aaaa0000-0000-0000-0000-000000000001'
            $script:ObjId = [guid]'aaaa0000-0000-0000-0000-000000000002'
            $script:NasSource = [VhciTest.VBRNASBackupJob]::new()
            $script:NasSource.Id = $script:NasId
            $script:NasSource.Name = 'Sample-NAS-Backup'
            $script:ObjSource = [VhciTest.VBRObjectStorageBackupJob]::new()
            $script:ObjSource.Id = $script:ObjId
            $script:ObjSource.Name = 'Sample-OBJ-Backup'
            Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:NasSource, $script:ObjSource) }
            Mock Get-VBRUnstructuredBackup -MockWith { @($script:NasSource) }
        }

        It 'keeps the NAS copy, drops the object-storage copy, and keeps an unresolved source with a WARNING' {
            $nasCopy = [VhciTest.NasBackupCopyJob]::new()
            $nasCopy.Name = 'Sample-NAS-Backup (Copy) 1'
            $nasCopy.LinkedJobIds = @($script:NasId)
            $objCopy = [VhciTest.NasBackupCopyJob]::new()
            $objCopy.Name = 'Sample-OBJ-Backup (Copy) 1'
            $objCopy.LinkedJobIds = @($script:ObjId)
            $lostCopy = [VhciTest.NasBackupCopyJob]::new()
            $lostCopy.Name = 'Sample-Lost (Copy) 1'
            $lostCopy.LinkedJobIds = @([guid]'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee')
            Mock Get-VBRUnstructuredBackupCopyJob -MockWith { @($nasCopy, $objCopy, $lostCopy) }

            { Get-VhciNasJob } | Should -Not -Throw

            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('Sample-NAS-Backup (Copy) 1', 'Sample-Lost (Copy) 1')
            @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('Sample-NAS-Backup', 'Sample-OBJ-Backup')
            Should -Invoke Get-VBRNASBackupCopyJob -Times 0
            Should -Invoke Get-VBRUnstructuredBackupCopyJob -Times 1 -Exactly
            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match [regex]::Escape('Sample-Lost (Copy) 1')
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
        }

        It 'selects the same way when called directly on the CLR objects the mocks return' {
            $nasCopy = [VhciTest.NasBackupCopyJob]::new()
            $nasCopy.Name = 'Same Name'
            $nasCopy.LinkedJobIds = @([guid]('{' + $script:NasId.ToString('D').ToUpperInvariant() + '}'))
            $objCopy = [VhciTest.NasBackupCopyJob]::new()
            $objCopy.Name = 'Same Name'
            $objCopy.LinkedJobIds = @($script:ObjId.ToString('D'))
            $lostCopy = [VhciTest.NasBackupCopyJob]::new()
            $lostCopy.Name = 'Same Name'
            $lostCopy.LinkedJobIds = @()
            $nullLinked = [VhciTest.NasBackupCopyJob]::new()
            $nullLinked.Name = 'No Link'

            $kept = @(Select-VhciNasBackupCopyJob -CopyJobs @($null, $nasCopy, $objCopy, $lostCopy, $nullLinked) -SourceJobs @($null, $script:NasSource, $script:ObjSource))

            @($kept.Name) | Should -Be @('Same Name', 'Same Name', 'No Link')
            $kept[0].LinkedJobIds[0] | Should -Be $nasCopy.LinkedJobIds[0]
            Should -Invoke Write-LogFile -Times 2 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match 'Same Name|No Link'
            }
        }

        It 'reads the remaining copy jobs one by one when the listing is aborted at a broken repository' {
            $nasCopy = [VhciTest.NasBackupCopyJob]::new()
            $nasCopy.Name = 'CopyA'
            $nasCopy.LinkedJobIds = @($script:NasId)
            Mock Get-VBRUnstructuredBackupCopyJob -MockWith {
                if ($Name) {
                    if ($Name -eq 'CopyBad') { throw 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' }
                    return $nasCopy
                }
                throw 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046'
            }

            Get-VhciNasJob -Jobs @([PSCustomObject]@{ Name = 'CopyA'; JobType = 'NasBackupCopy' }, [PSCustomObject]@{ Name = 'CopyBad'; JobType = 'NasBackupCopy' })

            @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
            Should -Invoke Get-VBRUnstructuredBackupCopyJob -ParameterFilter { $Name -eq 'CopyA' } -Times 1 -Exactly
            Should -Invoke Get-VBRNASBackupCopyJob -Times 0
        }

        It 'names Get-VBRUnstructuredBackupCopyJob in the WARNING when it fails, and still writes _nasBackup.csv' {
            Mock Get-VBRUnstructuredBackupCopyJob -MockWith { throw $script:PathCommander }

            { Get-VhciNasJob } | Should -Not -Throw

            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match 'Get-VBRUnstructuredBackupCopyJob' -and $Message -match [regex]::Escape($script:PathCommander)
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
            @($script:ModuleErrors | Where-Object { $_.CollectorName -eq 'Jobs' -and $_.Error -match 'Get-VBRUnstructuredBackupCopyJob' }) | Should -HaveCount 1
            @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('Sample-NAS-Backup', 'Sample-OBJ-Backup')
            $script:Exported.ContainsKey('_nasBCJ.csv') | Should -BeFalse
        }
    }

    Context 'a listing reports an error for one object but returns the others (<Cmdlet>)' -ForEach @(
        @{ Cmdlet = 'Get-VBRUnstructuredBackupJob' }
        @{ Cmdlet = 'Get-VBRUnstructuredBackup' }
        @{ Cmdlet = 'Get-VBRNASBackupCopyJob' }
    ) {
        BeforeEach {
            $script:ExpectedCmdlet = $Cmdlet
            $script:Returned = switch ($Cmdlet) {
                'Get-VBRNASBackupCopyJob' { @($script:CopyA) }
                default                   { @($script:JobA, $script:JobB) }
            }
            Mock $Cmdlet -MockWith {
                $script:Returned[0]
                Write-Error -Message $script:PathCommander -ErrorAction Continue
                @($script:Returned | Select-Object -Skip 1)
            }
        }

        It 'keeps what Veeam returned and logs one WARNING naming the cmdlet, never an ERROR' {
            { Get-VhciNasJob } | Should -Not -Throw

            @($script:Exported['_nasBackup.csv'].Name) | Should -Be @('NasA', 'NasB')
            @($script:Exported['_nasBCJ.csv'].Name)    | Should -Be @('CopyA')
            Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter {
                $LogLevel -eq 'WARNING' -and $Message -match "^$script:ExpectedCmdlet reported 1 error" -and $Message -match [regex]::Escape($script:PathCommander)
            }
            Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
            @($script:ModuleErrors | Where-Object { $_.CollectorName -eq 'Jobs' -and $_.Error -match $Cmdlet }) | Should -HaveCount 1
        }

        It 'still reads the sizes of the NAS backups that were returned' -Skip:($Cmdlet -ne 'Get-VBRUnstructuredBackup') {
            Get-VhciNasJob

            Should -Invoke Get-VBRUnstructuredBackupRestorePoint -Times 2 -Exactly
            @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -Be 0
        }
    }

    It 'still fails, and does not blame the listing, when writing _nasBCJ.csv fails' {
        Mock Export-VhciCsv -MockWith { if ($FileName -eq '_nasBCJ.csv') { throw 'Disk full' } }

        { Get-VhciNasJob } | Should -Throw '*Disk full*'

        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'WARNING' -and $Message -match 'could not be listed' }
    }

    It 'uses Get-VBRNASBackupCopyJob when Get-VBRUnstructuredBackupCopyJob does not exist' {
        Get-Command Get-VBRUnstructuredBackupCopyJob -ErrorAction SilentlyContinue | Should -BeNullOrEmpty

        Get-VhciNasJob

        Should -Invoke Get-VBRNASBackupCopyJob -Times 1 -Exactly
        @($script:Exported['_nasBCJ.csv'].Name) | Should -Be @('CopyA')
    }
}

Describe 'Export-VhcBrokenRepositoryReferences' {

    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Public/Export-VhcBrokenRepositoryReferences.ps1')
        if (-not (Get-Command Add-VhciModuleError -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Cmdlet' })) {
            function global:Add-VhciModuleError { param([string]$CollectorName, [string]$ErrorMessage) }
        }
    }

    BeforeEach {
        $script:Exported = @{}
        Mock Write-LogFile -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if (-not $script:Exported.ContainsKey($FileName)) { $script:Exported[$FileName] = @() }
            if ($null -ne $InputObject) { $script:Exported[$FileName] += @($InputObject) }
        }
    }

    It 'writes one row per registered reference, de-duplicated' {
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        Register-VhciBrokenRepositoryReference -ObjectType 'Backup' -ObjectName 'B1' -RepositoryId 'aaaaaaaa-0000-0000-0000-000000000001' -Collector 'Jobs'
        Register-VhciBrokenRepositoryReference -ObjectType 'Backup' -ObjectName 'B1' -RepositoryId 'aaaaaaaa-0000-0000-0000-000000000001' -Collector 'Jobs'
        Register-VhciBrokenRepositoryReference -ObjectType 'NAS backup job' -ObjectName 'N1' -RepositoryId 'aaaaaaaa-0000-0000-0000-000000000001' -Collector 'NAS'

        Export-VhcBrokenRepositoryReferences

        $Rows = @($script:Exported['_BrokenRepositoryReferences.csv'])
        $Rows | Should -HaveCount 2
        $Rows[0].PSObject.Properties.Name | Should -Be @('ObjectType', 'ObjectName', 'RepositoryId', 'Collector')
    }

    It 'writes nothing when no reference is broken' {
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()

        Export-VhcBrokenRepositoryReferences

        $script:Exported.ContainsKey('_BrokenRepositoryReferences.csv') | Should -BeFalse
    }
}

Describe 'Get-VhciNasJob: share sizes come from the last completed backup (#112)' {

    BeforeEach {
        $script:Exported = @{}
        $script:ModuleErrors = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:BrokenRepositoryReferences = [System.Collections.Generic.List[PSCustomObject]]::new()
        $script:Stats = @{}

        function script:New-NasPoint {
            param([string]$ServerId, [int]$Day, [bool]$Complete = $true, [long]$Size = 0, [int]$Files = 0, [int]$Folders = 0, [string]$ServerName = "\\nas01\$ServerId")
            $id = [guid]::NewGuid()
            $script:Stats["$id"] = [PSCustomObject]@{ ProtectedSize = $Size; TotalFilesCount = $Files; TotalFoldersCount = $Folders }
            [PSCustomObject]@{ Id = $id; ServerId = $ServerId; ServerName = $ServerName; CreationTime = [datetime]::new(2026, 1, $Day); IsComplete = $Complete }
        }
        function script:New-NasBackup {
            param($Job, [string]$Name)
            if ($Job) { return [PSCustomObject]@{ Id = [guid]::NewGuid(); Name = $Job.Name; JobId = $Job.Id } }
            [PSCustomObject]@{ Id = [guid]::NewGuid(); Name = $Name; JobId = [guid]::NewGuid() }
        }

        # SMB is 0 in Veeam's enum, so a truth test on the type loses it.
        if (-not ('VhcTestNasServerType' -as [type])) { Add-Type -TypeDefinition 'public enum VhcTestNasServerType { SMB = 0, NFS = 1 }' }
        $script:JobA = script:New-NasJob -Name 'NasA'
        $script:Points = @{}
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRNASBackupCopyJob' } -MockWith { [PSCustomObject]@{ Name = 'Get-VBRNASBackupCopyJob' } }
        Mock Get-Command -ParameterFilter { $Name -eq 'Get-VBRUnstructuredBackupCopyJob' } -MockWith { }
        Mock Write-LogFile -MockWith { }
        Mock Export-VhciCsv -MockWith {
            if (-not $script:Exported.ContainsKey($FileName)) { $script:Exported[$FileName] = @() }
            if ($null -ne $InputObject) { $script:Exported[$FileName] += @($InputObject) }
        }
        Mock Get-VBRNASBackupCopyJob -MockWith { @() }
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA) }
        Mock Get-VBRUnstructuredBackup -MockWith { @($script:Backups) }
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith { @($script:Points["$($Backup.Id)"]) }
        Mock Get-VBRUnstructuredServer -MockWith { @([PSCustomObject]@{ Id = 'share-1'; Type = [VhcTestNasServerType]::SMB }) }
        Mock Get-VhciNasPointInfo -MockWith { $script:Stats["$PointId"] }
        Mock Get-VhciNasPointOnDiskByte -MockWith { 3GB }
        $script:Sessions = @()
        Mock Get-VBRUnstructuredBackupSession -MockWith { @($script:Sessions) }
        Mock Get-VBRUnstructuredBackupTaskSession -MockWith { @($Session.Tasks) }

        function script:New-NasSession {
            param($Job, [int]$Day, [string]$Result = 'Success', [long]$Size = 0, [int]$Files = 0, [int]$Processed = $Files, [int]$Folders = 0, [string]$Share = '\\nas01\share-1')
            $progress = [PSCustomObject]@{ ProcessedSize = $Size; TotalFiles = $Files; ProcessedFilesCount = $Processed; TotalFolders = $Folders }
            [PSCustomObject]@{
                JobId = $Job.Id; CreationTime = [datetime]::new(2026, 1, $Day); Result = $Result
                Tasks = @([PSCustomObject]@{ Name = $Share; Result = $Result; CreationTime = [datetime]::new(2026, 1, $Day); Progress = $progress })
            }
        }
    }

    It 'reads the newest complete restore point, not the oldest and not a newer incomplete one' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        # Veeam returns the oldest restore point first.
        $script:Points["$($b.Id)"] = @(
            script:New-NasPoint 'share-1' 1 $true 100GB 10 1
            script:New-NasPoint 'share-1' 5 $true 200GB 20 2
            script:New-NasPoint 'share-1' 6 $false 0 0 0
        )

        Get-VhciNasJob

        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -Be 200
        @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -Be 3
        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row | Should -HaveCount 1
        $Row[0].ServerId            | Should -Be 'share-1'
        $Row[0].ShareType           | Should -Be 'SMB'
        $Row[0].Status              | Should -Be 'Complete'
        $Row[0].ProtectedSize       | Should -Be 200GB
        $Row[0].FilesCount          | Should -Be 20
        $Row[0].FoldersCount        | Should -Be 2
        $Row[0].LastCompletedBackup | Should -Be '2026-01-05T00:00:00'
    }

    It 'counts a share once when a backup copy holds it too, using the backup job numbers' {
        $copy = script:New-NasBackup -Name 'Copy'
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($copy, $b)
        $script:Points["$($copy.Id)"] = @(script:New-NasPoint 'share-1' 7 $true 900GB 90 0)
        $script:Points["$($b.Id)"]    = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)

        Get-VhciNasJob

        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row | Should -HaveCount 1
        $Row[0].ProtectedSize | Should -Be 200GB
        $Row[0].FilesCount    | Should -Be 20
    }

    It 'says a share has no completed backup instead of reporting 0' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 6 $false 0 0 0)

        Get-VhciNasJob

        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row[0].Status        | Should -Be 'NoCompletedBackup'
        $Row[0].ProtectedSize | Should -BeNullOrEmpty
        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -BeNullOrEmpty
    }

    It 'keeps the source size when only the on-disk size cannot be read, and the reverse' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)
        Mock Get-VhciNasPointOnDiskByte -MockWith { throw 'Unable to get path commander.' }

        { Get-VhciNasJob } | Should -Not -Throw

        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -Be 200
        @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -BeNullOrEmpty
        @($script:Exported['_NasShareStats.csv'])[0].Status | Should -Be 'Complete'

        $script:Exported = @{}
        Mock Get-VhciNasPointOnDiskByte -MockWith { 3GB }
        Mock Get-VhciNasPointInfo -MockWith { throw 'Unable to get path commander.' }
        Get-VhciNasJob

        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -BeNullOrEmpty
        @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -Be 3
        @($script:Exported['_NasShareStats.csv'])[0].Status | Should -Be 'Unreadable'
        Should -Invoke Write-LogFile -Times 0 -ParameterFilter { $LogLevel -eq 'ERROR' }
    }

    It 'marks the share list incomplete when the restore points of one backup cannot be read' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        Mock Get-VBRUnstructuredBackupRestorePoint -MockWith { throw 'Unable to get path commander.' }

        { Get-VhciNasJob } | Should -Not -Throw

        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row | Should -HaveCount 1
        $Row[0].ServerId | Should -BeNullOrEmpty
        $Row[0].Status   | Should -Be 'Unreadable'
        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -BeNullOrEmpty
    }

    It 'still writes the sizes when the file servers cannot be listed' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)
        Mock Get-VBRUnstructuredServer -MockWith { throw 'Unable to get path commander.' }

        { Get-VhciNasJob } | Should -Not -Throw

        @($script:Exported['_NasShareStats.csv'])[0].ProtectedSize | Should -Be 200GB
        @($script:Exported['_NasShareStats.csv'])[0].ShareType     | Should -Be 'File share'
    }

    It 'uses the last successful job session when the restore point details cannot be read, as on an appliance' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true)
        Mock Get-VhciNasPointInfo -MockWith { throw 'Unable to get path commander.' }
        $other = script:New-NasJob -Name 'NasA-other'
        $script:Sessions = @(
            script:New-NasSession $script:JobA 3 'Success' 100GB 10
            script:New-NasSession $script:JobA 5 'Success' 200GB 20 20 2
            script:New-NasSession $script:JobA 6 'Failed'
            script:New-NasSession $other 7 'Success' 900GB 90
        )

        Get-VhciNasJob

        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row | Should -HaveCount 1
        $Row[0].ServerId            | Should -Be 'share-1'
        $Row[0].Status              | Should -Be 'Complete'
        $Row[0].ProtectedSize       | Should -Be 200GB
        $Row[0].FilesCount          | Should -Be 20
        $Row[0].FoldersCount        | Should -Be 2
        $Row[0].SizeIsMinimum       | Should -BeFalse
        $Row[0].LastCompletedBackup | Should -Be '2026-01-05T00:00:00'
        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -Be 200
    }

    It 'lists the shares from the job sessions when <Cmdlet> fails, by the ID of the file server' -ForEach @(
        @{ Cmdlet = 'Get-VBRUnstructuredBackup' }
        @{ Cmdlet = 'Get-VBRUnstructuredBackupRestorePoint' }
    ) {
        $script:Backups = @(script:New-NasBackup -Job $script:JobA)
        Mock $Cmdlet -MockWith { throw 'Unable to get path commander.' }
        Mock Get-VBRUnstructuredServer -MockWith { @([PSCustomObject]@{ Id = 'share-1'; Type = 'SMB'; Path = '\\NAS01\share-1' }) }
        $script:Sessions = @(
            script:New-NasSession $script:JobA 5 'Warning' 200GB 20 18 2
        )

        { Get-VhciNasJob } | Should -Not -Throw

        $Row = @($script:Exported['_NasShareStats.csv'])
        $Row[0].ServerId      | Should -Be 'share-1'
        $Row[0].ShareType     | Should -Be 'SMB'
        $Row[0].Status        | Should -Be 'Complete'
        # 2 of the 20 files were not read, so the size is a lower bound.
        $Row[0].SizeIsMinimum | Should -BeTrue
        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -Be 200
    }

    It 'does not ask for sessions when every restore point could be read' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)
        Get-VhciNasJob
        Should -Invoke Get-VBRUnstructuredBackupSession -Times 0 -Exactly
    }

    It 'reports the newest completed backup when two backups hold the share' {
        $jobB = script:New-NasJob -Name 'NasB'
        Mock Get-VBRUnstructuredBackupJob -MockWith { @($script:JobA, $jobB) }
        $a = script:New-NasBackup -Job $script:JobA
        $b = script:New-NasBackup -Job $jobB
        $script:Backups = @($a, $b)
        $script:Points["$($a.Id)"] = @(script:New-NasPoint 'share-1' 2 $true 100GB 10 1)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 1 $true 200GB 20 2)

        Get-VhciNasJob

        @($script:Exported['_NasShareStats.csv'])[0].ProtectedSize | Should -Be 100GB
    }

    It 'treats details without a size as unreadable, not as 0' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true)
        Mock Get-VhciNasPointInfo -MockWith { [PSCustomObject]@{ ProtectedSize = $null; TotalFilesCount = $null; TotalFoldersCount = $null } }
        Mock Get-VhciNasPointOnDiskByte -MockWith { }

        Get-VhciNasJob

        @($script:Exported['_NasShareStats.csv'])[0].Status | Should -Be 'Unreadable'
        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -BeNullOrEmpty
        @($script:Exported['_nasBackup.csv'])[0].OnDiskGB | Should -BeNullOrEmpty
    }

    It 'marks the share list incomplete when a backup is skipped because its repository is gone' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)
        $script:Backups = @($b)
        Mock Get-VBRUnstructuredBackup -MockWith {
            $script:Backups
            Write-Error -Message 'Unable to find repository id 280cd331-b099-4617-b59b-7488ad8d6046' -ErrorAction Continue
        }

        Get-VhciNasJob

        @($script:Exported['_NasShareStats.csv'] | Where-Object { -not $_.ServerId }) | Should -HaveCount 1
    }

    It 'still writes _nasBackup.csv when _NasShareStats.csv cannot be written' {
        $b = script:New-NasBackup -Job $script:JobA
        $script:Backups = @($b)
        $script:Points["$($b.Id)"] = @(script:New-NasPoint 'share-1' 5 $true 200GB 20 2)
        Mock Export-VhciCsv -ParameterFilter { $FileName -eq '_NasShareStats.csv' } -MockWith { throw 'locked' }

        { Get-VhciNasJob } | Should -Not -Throw

        @($script:Exported['_nasBackup.csv'])[0].SourceGB | Should -Be 200
    }
}
