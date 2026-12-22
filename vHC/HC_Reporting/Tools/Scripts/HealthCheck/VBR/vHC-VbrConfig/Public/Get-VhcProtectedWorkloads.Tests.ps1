#Requires -Version 7.0
# Pester v5 tests for Get-VhcProtectedWorkloads: which backups mark a workload protected, what
# happens when a platform cannot be read, and how used license instances map to a platform.

BeforeAll {
    function global:Get-VBRBackup { [CmdletBinding()] param() }
    function global:Get-VBRRestorePoint { [CmdletBinding()] param($Backup) }
    function global:Find-VBRViEntity { [CmdletBinding()] param() }
    function global:Find-VBRHvEntity { [CmdletBinding()] param() }
    function global:Get-VBRDiscoveredComputer { [CmdletBinding()] param() }
    function global:Get-VBRInstalledLicense { [CmdletBinding()] param() }
    function global:Get-VBRLicensedInstanceWorkload { [CmdletBinding()] param($License) }
    function global:Add-VhciModuleError { param([string]$CollectorName, [string]$ErrorMessage) }

    $publicDir = Split-Path -Parent $PSCommandPath
    . (Join-Path $publicDir 'Write-LogFile.ps1')
    . (Join-Path (Join-Path (Split-Path -Parent $publicDir) 'Private') 'Export-VhciCsv.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    function script:New-Point([string]$Name, $Id = [guid]::NewGuid()) { [pscustomobject]@{ Name = $Name; ObjectId = $Id } }

    function script:New-Backup {
        param([string]$Type, $Platform, $Oibs = @(), $Points = @(), [string]$JobType = 'Backup', [bool]$Tape = $false, [switch]$OibThrows)
        $b = [pscustomobject]@{
            TypeToString = $Type; JobType = $JobType; IsTapeBackup = $Tape; Points = @($Points); Oibs = @($Oibs); Throws = [bool]$OibThrows
            BackupPlatform = $(if ($Platform) { [pscustomobject]@{ Platform = $Platform } } else { $null })
        }
        $b | Add-Member ScriptMethod GetLastOibs { param($x) if ($this.Throws) { throw 'oib read failed' }; $this.Oibs }
        $b
    }
    function script:New-Vm([string]$Name, [string]$Type = 'Vm') {
        [pscustomobject]@{ Name = $Name; PowerState = 'On'; ProvisionedSize = 1; UsedSize = 1; Path = "host\$Name"; Type = $Type }
    }
    function script:New-Pc([string]$Name) { [pscustomobject]@{ Name = $Name; Type = 'Computer' } }
    function script:Names([string]$File) { @($script:Exports[$File] | Where-Object { $_ } | ForEach-Object Name) }
    function script:StatusOf([string]$Platform) { @($script:Exports['_ProtectedStatus.csv'] | Where-Object Platform -eq $Platform)[0].Status }
}

Describe 'Get-VhcProtectedWorkloads' {

    BeforeEach {
        $script:Exports = @{}
        Mock Write-LogFile { }
        Mock Add-VhciModuleError { }
        Mock Export-VhciCsv {
            param($FileName, [Parameter(ValueFromPipeline)]$InputObject)
            if (-not $script:Exports.ContainsKey($FileName)) { $script:Exports[$FileName] = @() }
            if ($null -ne $InputObject) { $script:Exports[$FileName] += $InputObject }
        }
        Mock Get-VBRRestorePoint { param($Backup) $Backup.Points }
        Mock Get-VBRBackup { }
        Mock Find-VBRViEntity { }
        Mock Find-VBRHvEntity { }
        Mock Get-VBRDiscoveredComputer { }
        Mock Get-VBRInstalledLicense { [pscustomobject]@{ Status = 'Valid' } }
        Mock Get-VBRLicensedInstanceWorkload { }
    }

    It 'VMware: splits VMs by restore point name and leaves out containers' {
        Mock Get-VBRBackup { New-Backup 'VMware Backup' 'EVmware' @((New-Point 'a')) }
        Mock Find-VBRViEntity { New-Vm 'A'; New-Vm 'b'; New-Vm 'a' 'Host' }
        Get-VhcProtectedWorkloads
        Names '_ViProtected.csv' | Should -Be @('A')
        Names '_ViUnprotected.csv' | Should -Be @('b')
        StatusOf 'VMware' | Should -Be 'Collected'
    }

    It 'Hyper-V: a host is never protected, and keeps its Type so the report can drop it' {
        Mock Get-VBRBackup { New-Backup 'Hyper-V Backup' 'EHyperV' @((New-Point 'a'), (New-Point 'hv1')) }
        Mock Find-VBRHvEntity { New-Vm 'a'; New-Vm 'b'; New-Vm 'hv1' 'Host' }
        Get-VhcProtectedWorkloads
        Names '_HvProtected.csv' | Should -Be @('a')
        Names '_HvUnprotected.csv' | Should -Be @('hv1', 'b')
        $script:Exports['_HvUnprotected.csv'][0].Type | Should -Be 'Host'
    }

    It 'agents: a backup with only restore points is resolved on its own' {
        Mock Get-VBRBackup {
            New-Backup 'Linux Agent Backup' 'ELinuxPhysical' @((New-Point 'lin1'))
            New-Backup 'Windows Agent Backup' 'EEndPoint' @() @((New-Point 'win1'))
        }
        Mock Get-VBRDiscoveredComputer { New-Pc 'lin1'; New-Pc 'win1'; New-Pc 'win2' }
        Get-VhcProtectedWorkloads
        Names '_PhysProtected.csv' | Should -Be @('lin1', 'win1')
        Names '_PhysNotProtected.csv' | Should -Be @('win2')
    }

    It 'a backup whose newest points cannot be read falls back to its restore points' {
        Mock Get-VBRBackup {
            New-Backup 'VMware Backup' 'EVmware' @() @((New-Point 'a')) -OibThrows
            New-Backup 'VMware Backup' 'EVmware' @((New-Point 'b'))
        }
        Mock Find-VBRViEntity { New-Vm 'a'; New-Vm 'b' }
        Get-VhcProtectedWorkloads
        Names '_ViProtected.csv' | Should -Be @('a', 'b')
    }

    It 'one unreadable backup keeps the others and marks only its platform Partial' {
        Mock Get-VBRBackup {
            New-Backup 'VMware Backup' 'EVmware' @() @() -OibThrows
            New-Backup 'VMware Backup' 'EVmware' @((New-Point 'b'))
            New-Backup 'Hyper-V Backup' 'EHyperV' @((New-Point 'h'))
        }
        Mock Get-VBRRestorePoint { throw 'restore points unavailable' }
        Mock Find-VBRViEntity { New-Vm 'a'; New-Vm 'b' }
        Mock Find-VBRHvEntity { New-Vm 'h' }
        Get-VhcProtectedWorkloads
        Names '_ViProtected.csv' | Should -Be @('b')
        StatusOf 'VMware' | Should -Be 'Partial'
        StatusOf 'License' | Should -Be 'Partial'
        StatusOf 'Hyper-V' | Should -Be 'Collected'
    }

    It 'a VM whose only backup is a copy is protected, whatever the copy is called' {
        Mock Get-VBRBackup { New-Backup 'Some Copy Label' 'EVmware' @((New-Point 'a')) -JobType 'SimpleBackupCopyPolicy' }
        Mock Find-VBRViEntity { New-Vm 'a' }
        Get-VhcProtectedWorkloads
        Names '_ViProtected.csv' | Should -Be @('a')
    }

    It 'a replica or a tape backup alone does not protect a VM' {
        Mock Get-VBRBackup {
            New-Backup 'VMware Replication' 'EVmware' @((New-Point 'r')) -JobType 'Replica'
            New-Backup 'VMware Backup' 'EVmware' @((New-Point 't')) -Tape $true
        }
        Mock Find-VBRViEntity { New-Vm 'r'; New-Vm 't' }
        Get-VhcProtectedWorkloads
        @(Names '_ViProtected.csv').Count | Should -Be 0
        Names '_ViUnprotected.csv' | Should -Be @('r', 't')
    }

    It 'falls back to TypeToString when a backup has no platform' {
        Mock Get-VBRBackup {
            New-Backup 'VMware Backup' $null @((New-Point 'v')); New-Backup 'Hyper-V Backup' $null @((New-Point 'h'))
            New-Backup 'Windows Agent Backup' $null @((New-Point 'p'))
        }
        Mock Find-VBRViEntity { New-Vm 'v' }
        Mock Find-VBRHvEntity { New-Vm 'h' }
        Mock Get-VBRDiscoveredComputer { New-Pc 'p' }
        Get-VhcProtectedWorkloads
        Names '_ViProtected.csv' | Should -Be @('v')
        Names '_HvProtected.csv' | Should -Be @('h')
        Names '_PhysProtected.csv' | Should -Be @('p')
    }

    It 'lists other platforms, and leaves NAS and Entra to their own tables' {
        Mock Get-VBRBackup {
            New-Backup 'Azure IaaS Backup' 'ECustomPlatform' @((New-Point 'az1'), (New-Point 'az2'))
            New-Backup 'Nutanix AHV Backup' 'EAHV' @((New-Point 'n1'))
            New-Backup 'File Backup' 'ENasBackup' @((New-Point 'share'))
            New-Backup 'Entra ID Tenant Backup' 'EEntraId' @((New-Point 'tenant'))
        }
        Get-VhcProtectedWorkloads
        $rows = @($script:Exports['_OtherProtected.csv'])
        @($rows | Where-Object Platform -eq 'Azure IaaS').Count | Should -Be 2
        @($rows | Where-Object Platform -eq 'Nutanix AHV').Count | Should -Be 1
        $rows.Count | Should -Be 3
    }

    It 'a copy with no platform in its label takes the platform of the backup it copies' {
        $id = [guid]::NewGuid(); $azId = [guid]::NewGuid()
        Mock Get-VBRBackup {
            New-Backup 'Backup Copy' 'EAHV' @((New-Point 'n1' $id))
            New-Backup 'Backup Copy' 'ECustomPlatform' @((New-Point 'az1' $azId), (New-Point 'lost'))
            New-Backup 'Backup Copy' 'EMongoDb' @((New-Point 'm1'))
            New-Backup 'Nutanix AHV Backup' 'EAHV' @((New-Point 'n1' $id))
            New-Backup 'Azure IaaS Backup' 'ECustomPlatform' @((New-Point 'az1' $azId))
        }
        Get-VhcProtectedWorkloads
        @($script:Exports['_OtherProtected.csv'] | ForEach-Object { "$($_.Platform)/$($_.Name)" }) |
            Should -Be @('Azure IaaS/az1', 'MongoDb/m1', 'Nutanix AHV/n1', 'Unknown/lost')
    }

    It 'a platform that throws is Failed, and the others are still collected' {
        Mock Find-VBRViEntity { throw 'vCenter unreachable' }
        Mock Get-VBRBackup { New-Backup 'Hyper-V Backup' 'EHyperV' @((New-Point 'a')) }
        Mock Find-VBRHvEntity { New-Vm 'a' }
        Get-VhcProtectedWorkloads
        StatusOf 'VMware' | Should -Be 'Failed'
        StatusOf 'Hyper-V' | Should -Be 'Collected'
        Names '_HvProtected.csv' | Should -Be @('a')
        Should -Invoke Add-VhciModuleError -Times 1 -Exactly
    }

    It 'when the backups cannot be listed, no platform claims its VMs are unprotected' {
        Mock Get-VBRBackup { throw 'service down' }
        Mock Find-VBRViEntity { New-Vm 'a' }
        Get-VhcProtectedWorkloads
        @(Names '_ViUnprotected.csv').Count | Should -Be 0
        foreach ($p in 'VMware', 'Hyper-V', 'Physical', 'Other') { StatusOf $p | Should -Be 'Failed' }
    }

    It 'an inventory call that warns is Partial' {
        Mock Get-VBRBackup { New-Backup 'VMware Backup' 'EVmware' @((New-Point 'a')) }
        Mock Find-VBRViEntity { Write-Warning 'Failed to retrieve object hierarchy'; New-Vm 'a' }
        Get-VhcProtectedWorkloads 3>$null
        StatusOf 'VMware' | Should -Be 'Partial'
        StatusOf 'License' | Should -Be 'Collected'
        Should -Invoke Write-LogFile -Times 1 -Exactly -ParameterFilter { $Message -like '*VMware*Failed to retrieve object hierarchy*' -and $LogLevel -eq 'WARNING' }
        Names '_ViProtected.csv' | Should -Be @('a')
    }

    Context 'license use' {
        BeforeEach {
            $script:IdV = [guid]::NewGuid(); $script:IdA = [guid]::NewGuid(); $script:IdC = [guid]::NewGuid()
            Mock Get-VBRBackup {
                New-Backup 'VMware Backup' 'EVmware' @((New-Point 'v1' $script:IdV))
                New-Backup 'VMware Backup Copy' 'EVmware' @((New-Point 'v1' $script:IdV))
                New-Backup 'Azure IaaS Backup' 'ECustomPlatform' @((New-Point 'az1' $script:IdA))
            }
        }

        It 'groups VMs by the platform of their backup and keeps every instance' {
            # The real cmdlet returns one array object, not a stream of rows.
            Mock Get-VBRLicensedInstanceWorkload {
                , @(
                    [pscustomobject]@{ InstanceId = $script:IdV; Name = 'v1'; Type = 'VM'; UsedInstancesNumber = [double]1 }
                    [pscustomobject]@{ InstanceId = $script:IdA; Name = 'az1'; Type = 'VM'; UsedInstancesNumber = [double]1 }
                    [pscustomobject]@{ InstanceId = $script:IdC; Name = 'gone'; Type = 'VM'; UsedInstancesNumber = [double]1 }
                    [pscustomobject]@{ InstanceId = [guid]::NewGuid(); Name = 'w1'; Type = 'Workstation'; UsedInstancesNumber = [double]0.33 }
                    [pscustomobject]@{ InstanceId = [guid]::NewGuid(); Name = 'w2'; Type = 'Workstation'; UsedInstancesNumber = [double]0.33 }
                )
            }
            Get-VhcProtectedWorkloads
            $rows = @($script:Exports['_LicUsage.csv'])
            @($rows | Where-Object { $_.Type -eq 'VM' -and $_.Platform -eq 'VMware' })[0].UsedInstances | Should -Be '1'
            @($rows | Where-Object { $_.Type -eq 'VM' -and $_.Platform -eq 'Azure IaaS' })[0].Workloads | Should -Be 1
            @($rows | Where-Object { $_.Type -eq 'VM' -and $_.Platform -eq 'Unmatched' })[0].Workloads | Should -Be 1
            $ws = @($rows | Where-Object Type -eq 'Workstation')
            $ws.Count | Should -Be 1
            $ws[0].Workloads | Should -Be 2
            $ws[0].Platform | Should -Be ''
            $ws[0].UsedInstances | Should -Be '0.66'
        }

        It 'a license read failure leaves the workload files intact' {
            Mock Get-VBRLicensedInstanceWorkload { throw 'no license' }
            Mock Find-VBRViEntity { New-Vm 'v1' }
            Get-VhcProtectedWorkloads
            Names '_ViProtected.csv' | Should -Be @('v1')
            StatusOf 'License' | Should -Be 'Failed'
        }
    }
}
