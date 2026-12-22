#Requires -Version 5.1

function Get-VhcProtectedWorkloads {
    <#
    .Synopsis
        Collects protected and unprotected workloads per platform, and used license instances per workload type.

        Protection is resolved by name: the live inventory of a platform is split by the names in that
        platform's restore points. Veeam exposes no id that links a restore point to an inventory VM.
          * VMware   -- Find-VBRViEntity, Type 'Vm' only, one row per display name (a VM shows up once per
                        inventory view; see #125).
          * Hyper-V  -- Find-VBRHvEntity. Only Type 'Vm' can be protected; hosts stay in _HvUnprotected.csv with
                        their Type, and the report leaves them out.
          * Physical -- Get-VBRDiscoveredComputer.
          * Other    -- platforms with no inventory cmdlet (cloud VMs, Nutanix AHV, Proxmox): protected names only.
        File shares, object storage and Entra ID have their own collectors.

        Backups are sorted by BackupPlatform, not by TypeToString, so backup copies count. Replicas and
        tape backups do not. Each backup is read on its own: agent backups may expose no OIBs, and then
        that backup's restore points are used.

        A licensed VM takes the platform of the restore point whose ObjectId equals its InstanceId.

        A failure on one platform does not skip the others. _ProtectedStatus.csv says per platform
        whether it was Collected, Partial or Failed, so the report never shows a failed platform as 0.
        Exports _PhysProtected.csv, _PhysNotProtected.csv, _HvProtected.csv, _HvUnprotected.csv,
                _ViProtected.csv, _ViUnprotected.csv, _OtherProtected.csv, _LicUsage.csv, _ProtectedStatus.csv.
    #>
    [CmdletBinding()]
    param()

    Write-LogFile "Collecting protected workloads info..."

    $physProtected = @(); $physUnprotected = @()
    $hvProtected   = @(); $hvUnprotected   = @()
    $viProtected   = @(); $viUnprotected   = @()
    $other         = @(); $licUsage        = @()
    $status        = [ordered]@{ 'VMware' = 'Collected'; 'Hyper-V' = 'Collected'; 'Physical' = 'Collected'; 'Other' = 'Collected'; 'License' = 'Collected' }

    # The platform a backup belongs to, or $null when it is not counted here.
    function Get-BackupPlatformName {
        param($Backup)
        $type     = [string]$Backup.TypeToString
        $platform = [string]$Backup.BackupPlatform.Platform
        if ($Backup.IsTapeBackup -or "$($Backup.JobType)" -match 'Replica|Cdp' -or $type -match 'Replica') { return $null }
        if ($platform -match '^E(NasBackup|EntraId|Conf|Tape|Test|CdpGuest)') { return $null }
        if ($platform -in 'EVmware', 'EVcd', 'EEmulatedVmWare') { return 'VMware' }
        if ($platform -eq 'EHyperV') { return 'Hyper-V' }
        if ($platform -in 'EEndPoint', 'ELinuxPhysical' -or $type -like '*Agent*') { return 'Physical' }
        if (-not $platform) {
            if ($type -like 'VMware Backup*') { return 'VMware' }
            if ($type -like 'Hyper-V Backup*') { return 'Hyper-V' }
            if ($type -match '^(File|Object Storage)|Entra|Tape|Configuration') { return $null }
        }
        if ($platform -eq 'EAHV') { return 'Nutanix AHV' }
        # Cloud and plug-in platforms share one platform value, so only the label tells them apart.
        $label = ($type -replace '\s*Backup(\s+Copy)?$', '').Trim()
        if ($label) { return $label }
        return 'Unknown'
    }

    # Logs the warnings of an inventory call. True when there were any: the inventory may be only part of
    # the real one. A notice that the cmdlet is obsolete says nothing about the data.
    function Test-IncompleteWarning {
        param($Warnings, [string]$Platform)
        $relevant = @($Warnings | Where-Object { $_ -and "$_" -notmatch 'obsolete|deprecated' })
        foreach ($w in $relevant) { Write-LogFile "Warning while listing $Platform workloads: $w" -LogLevel "WARNING" }
        return $relevant.Count -gt 0
    }

    # Platform -> names, and restore point ObjectId -> platform.
    $names        = @{}
    $platformById = @{}
    $backupsRead  = $true
    $allPointsRead = $true
    try {
        $backups = @(Get-VBRBackup | Where-Object { $_ } |
            ForEach-Object { [pscustomobject]@{ Backup = $_; Platform = (Get-BackupPlatformName -Backup $_) } } |
            Where-Object { $_.Platform })
        # Unknown ones last: a copy whose label names no platform takes the platform of the backup it copies.
        $ordered = @($backups | Where-Object { $_.Platform -ne 'Unknown' }) + @($backups | Where-Object { $_.Platform -eq 'Unknown' })
        foreach ($entry in $ordered) {
            $backup   = $entry.Backup
            $platform = $entry.Platform
            # Without a source backup, the platform value itself names it, unless many platforms share that value.
            $value    = [string]$backup.BackupPlatform.Platform
            $fallback = if ($value -and $value -notmatch '^E(CustomPlatform|Extension)') { $value -replace '^E', '' } else { 'Unknown' }

            $points = @()
            try { $points = @($backup.GetLastOibs($true)) }
            catch { try { $points = @($backup.GetLastOibs()) } catch { $points = @() } }
            $points = @($points | Where-Object { $_ -and $_.Name })
            if ($points.Count -eq 0) {
                try { $points = @(Get-VBRRestorePoint -Backup $backup | Where-Object { $_ -and $_.Name }) }
                catch {
                    $allPointsRead = $false
                    Write-LogFile "Restore points of a $platform backup could not be read: $($_.Exception.Message)" -LogLevel "WARNING"
                    $key = if ($status.Contains($platform)) { $platform } else { 'Other' }
                    $status[$key] = 'Partial'
                }
            }

            foreach ($point in $points) {
                $id    = [string]$point.ObjectId
                $owner = $platform
                if ($platform -eq 'Unknown') {
                    $owner = if ($id -and $platformById.ContainsKey($id)) { $platformById[$id] } else { $fallback }
                }
                if (-not $names.ContainsKey($owner)) {
                    $names[$owner] = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
                }
                [void]$names[$owner].Add([string]$point.Name)
                if ($id -and -not $platformById.ContainsKey($id)) { $platformById[$id] = $owner }
            }
        }
    }
    catch {
        # Without the backups every workload would look unprotected.
        $backupsRead = $false
        foreach ($p in 'VMware', 'Hyper-V', 'Physical', 'Other') { $status[$p] = 'Failed' }
        Write-LogFile "Failed to list backups for protected workloads: $($_.Exception.Message)" -LogLevel "ERROR"
        Add-VhciModuleError -CollectorName 'ProtectedWorkloads' -ErrorMessage $_.Exception.Message
    }

    if ($backupsRead) {
        foreach ($p in 'VMware', 'Hyper-V', 'Physical') {
            if (-not $names.ContainsKey($p)) { $names[$p] = New-Object 'System.Collections.Generic.HashSet[string]' }
        }

        # VMware workloads
        try {
            $warned    = $null
            $inventory = @(Find-VBRViEntity -WarningVariable warned |
                Where-Object { "$($_.Type)" -eq 'Vm' } |
                Group-Object { [string]$_.Name } |
                ForEach-Object { $_.Group[0] })
            if (Test-IncompleteWarning $warned 'VMware') { $status['VMware'] = 'Partial' }
            $viProtected   = @($inventory | Where-Object { $names['VMware'].Contains([string]$_.Name) })
            $viUnprotected = @($inventory | Where-Object { -not $names['VMware'].Contains([string]$_.Name) })
        }
        catch {
            $status['VMware'] = 'Failed'
            Write-LogFile "Failed on VMware workloads: $($_.Exception.Message)" -LogLevel "ERROR"
            Add-VhciModuleError -CollectorName 'ProtectedWorkloads' -ErrorMessage $_.Exception.Message
        }

        # Hyper-V workloads
        try {
            $warned    = $null
            $inventory = @(Find-VBRHvEntity -WarningVariable warned | Where-Object { $_ })
            if (Test-IncompleteWarning $warned 'Hyper-V') { $status['Hyper-V'] = 'Partial' }
            $isProtected   = { "$($_.Type)" -eq 'Vm' -and $names['Hyper-V'].Contains([string]$_.Name) }
            $hvProtected   = @($inventory | Where-Object $isProtected)
            $hvUnprotected = @($inventory | Where-Object { -not (& $isProtected) })
        }
        catch {
            $status['Hyper-V'] = 'Failed'
            Write-LogFile "Failed on Hyper-V workloads: $($_.Exception.Message)" -LogLevel "ERROR"
            Add-VhciModuleError -CollectorName 'ProtectedWorkloads' -ErrorMessage $_.Exception.Message
        }

        # Physical workloads
        try {
            $warned    = $null
            $inventory = @(Get-VBRDiscoveredComputer -WarningVariable warned | Where-Object { $_ })
            if (Test-IncompleteWarning $warned 'Physical') { $status['Physical'] = 'Partial' }
            $physProtected   = @($inventory | Where-Object { $names['Physical'].Contains([string]$_.Name) })
            $physUnprotected = @($inventory | Where-Object { -not $names['Physical'].Contains([string]$_.Name) })
        }
        catch {
            $status['Physical'] = 'Failed'
            Write-LogFile "Failed on physical workloads: $($_.Exception.Message)" -LogLevel "ERROR"
            Add-VhciModuleError -CollectorName 'ProtectedWorkloads' -ErrorMessage $_.Exception.Message
        }

        $other = @(foreach ($p in @($names.Keys | Where-Object { $_ -notin 'VMware', 'Hyper-V', 'Physical' } | Sort-Object)) {
            foreach ($n in @($names[$p] | Sort-Object)) { [pscustomobject][ordered]@{ Platform = $p; Name = $n } }
        })
    }

    # Used license instances. The cmdlet returns one array object, so it is unrolled first.
    try {
        $license   = Get-VBRInstalledLicense
        $workloads = @(Get-VBRLicensedInstanceWorkload -License $license | ForEach-Object { $_ } | Where-Object { $_ })
        $licUsage  = @($workloads | Group-Object {
                $platform = ''
                if ("$($_.Type)" -eq 'VM') {
                    $platform = $platformById[[string]$_.InstanceId]
                    if (-not $platform) { $platform = 'Unmatched' }
                }
                "$($_.Type)|$platform"
            } | Sort-Object Name | ForEach-Object {
                $key  = $_.Name.Split('|')
                $used = ($_.Group | Measure-Object -Property UsedInstancesNumber -Sum).Sum
                [pscustomobject][ordered]@{
                    Type          = $key[0]
                    Platform      = $key[1]
                    Workloads     = $_.Count
                    UsedInstances = [math]::Round([double]$used, 2).ToString([System.Globalization.CultureInfo]::InvariantCulture)
                }
            })
        if (-not $backupsRead -or -not $allPointsRead) { $status['License'] = 'Partial' }
    }
    catch {
        $status['License'] = 'Failed'
        Write-LogFile "Used license instances per workload could not be read: $($_.Exception.Message)" -LogLevel "WARNING"
    }

    Write-LogFile "Exporting Protected Workloads files..."
    $physProtected   | Export-VhciCsv -FileName '_PhysProtected.csv'
    $physUnprotected | Export-VhciCsv -FileName '_PhysNotProtected.csv'
    $hvProtected     | Select-Object Name, PowerState, ProvisionedSize, UsedSize, Path |
        Sort-Object Path, Name | Export-VhciCsv -FileName '_HvProtected.csv'
    $hvUnprotected   | Select-Object Name, PowerState, ProvisionedSize, UsedSize, Path, Type |
        Sort-Object Type, Path, Name | Export-VhciCsv -FileName '_HvUnprotected.csv'
    $viProtected     | Select-Object Name, PowerState, ProvisionedSize, UsedSize, Path |
        Sort-Object Path, Name | Export-VhciCsv -FileName '_ViProtected.csv'
    $viUnprotected   | Select-Object Name, PowerState, ProvisionedSize, UsedSize, Path, Type |
        Sort-Object Path, Name | Export-VhciCsv -FileName '_ViUnprotected.csv'
    $other           | Export-VhciCsv -FileName '_OtherProtected.csv'
    $licUsage        | Export-VhciCsv -FileName '_LicUsage.csv'
    $status.GetEnumerator() | ForEach-Object { [pscustomobject][ordered]@{ Platform = $_.Key; Status = $_.Value } } |
        Export-VhciCsv -FileName '_ProtectedStatus.csv'
    Write-LogFile "Exporting Protected Workloads files...OK"
}
