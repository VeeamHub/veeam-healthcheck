#Requires -Version 5.1

function Get-VhciNasJob {
    <#
    .Synopsis
        Collects NAS backup jobs (with restore-point-based size metrics) and NAS backup copy jobs.
        Exports _nasBackup.csv, _nasBCJ.csv.
        Size metrics use Get-VBRUnstructuredBackupRestorePoint + CNasBackup/.GetNasBackupShortTerm()
        rather than session Progress fields, which are unreliable when the latest session failed.

        A job, backup or share that references a repository which no longer exists is skipped
        or left with blank sizes, logged as a WARNING and recorded for the report; every other
        object is still collected and both CSVs are still written.

        Any other failure of one of the three listings (NAS backup jobs, NAS backups for the
        sizes, NAS backup copy jobs) is logged as a WARNING naming the cmdlet and recorded as a
        Jobs collector error for the report; the other listings still run and each CSV is written
        as soon as its own listing is done. Without the job listing _nasBackup.csv is not written;
        without the backup listing the sizes are blank. When Veeam reports an error for some
        objects but returns the others, the returned objects are kept.
        Copy jobs are listed with Get-VBRNASBackupCopyJob where it exists. It returns NAS
        backup copies only; on 13.x it warns that it is obsolete, and that warning is ignored.
        Where only Get-VBRUnstructuredBackupCopyJob exists (Veeam PowerShell 12.1 and later),
        its object storage backup copy jobs are left out: a copy is kept only when its source
        job from Get-VBRUnstructuredBackupJob has .NET type name VBRNASBackupJob.
    .Parameter Jobs
        Jobs found by job discovery (Get-VBRJob does not resolve repositories, so it still
        lists a NAS job whose repository is gone). Only used when Veeam aborts a NAS job
        listing at a broken object: the names of the NAS jobs in it are then read one by one,
        so just the broken ones are lost.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object[]]$Jobs = @()
    )

    $message = "Collecting NAS jobs..."
    Write-LogFile $message

    $nasBackup = $null
    $nasBCJ    = $null

    $nasBackupNames = @(@($Jobs) | Where-Object { $null -ne $_ -and [string]$_.JobType -in @('NasBackup', 'ENasBackup') } | ForEach-Object { [string]$_.Name })
    $nasCopyNames   = @(@($Jobs) | Where-Object { $null -ne $_ -and [string]$_.JobType -eq 'NasBackupCopy' } | ForEach-Object { [string]$_.Name })

    Write-LogFile "Calling Get-VBRUnstructuredBackupJob..."
    $jobListing = Invoke-VhciNasListing -Cmdlet 'Get-VBRUnstructuredBackupJob' `
        -WhenFailed 'The NAS backup jobs could not be listed, so _nasBackup.csv is not written. The NAS backup copy jobs are still collected.' `
        -WhenPartial 'Those are written to _nasBackup.csv; any NAS backup job behind the error is missing from it.' `
        -Enumeration @{
            ObjectType       = 'NAS backup job'
            Collector        = 'NAS'
            Command          = { Get-VBRUnstructuredBackupJob -ErrorAction Continue }
            PerObjectCommand = { param($Name) Get-VBRUnstructuredBackupJob -Name $Name }
            ObjectNames      = $nasBackupNames
        }
    $nasBackup = @($jobListing.Items)

    if ($jobListing.Listed) {
        Write-LogFile "Found $(@($nasBackup).Count) NAS backup jobs"

        if (@($nasBackup).Count -gt 0) {

            # Get-VBRUnstructuredBackupRestorePoint requires VBRUnstructuredBackup objects,
            # not the VBRNASBackupJob objects returned by Get-VBRUnstructuredBackupJob.
            Write-LogFile "Calling Get-VBRUnstructuredBackup for restore-point size metrics..."
            $backupListing = Invoke-VhciNasListing -Cmdlet 'Get-VBRUnstructuredBackup' `
                -WhenFailed 'The NAS backup sizes could not be read, so every NAS backup job is written with blank OnDiskGB and SourceGB.' `
                -WhenPartial 'Their sizes are read; a NAS backup job without one is written with blank OnDiskGB and SourceGB.' `
                -Enumeration @{
                    ObjectType = 'NAS backup'
                    Collector  = 'NAS'
                    Command    = { Get-VBRUnstructuredBackup -ErrorAction Continue }
                }
            $unstructuredBackups = @($backupListing.Items)
            if ($backupListing.Listed) {
                Write-LogFile "Found $(@($unstructuredBackups).Count) unstructured backup chain(s)"
            }

            $jobCounter = 0
            foreach ($job in $unstructuredBackups) {
                $jobCounter++
                Write-LogFile "Processing NAS job $jobCounter/$(@($unstructuredBackups).Count): $($job.Name)"

                $onDiskGB        = 0
                $sourceGB        = 0
                $sizesUnresolved = $false

                try {
                    $points = Get-VBRUnstructuredBackupRestorePoint -Backup $job

                    # Keep first-seen per ServerName - API returns newest-first, so first = latest.
                    $shareLatest = @{}
                    foreach ($point in @($points)) {
                        if (-not $shareLatest.ContainsKey($point.ServerName)) {
                            $shareLatest[$point.ServerName] = $point
                        }
                    }
                    Write-LogFile "  $($shareLatest.Count) unique share(s)"

                    foreach ($shareName in $shareLatest.Keys) {
                        try {
                            $point      = $shareLatest[$shareName]
                            $backupInfo = [Veeam.Backup.Core.CNasBackup]::GetByNasPointId($point.Id)
                            $pointInfo  = [Veeam.Backup.Core.CNasBackupPoint]::Get($point.Id)
                            $shortTerm  = $backupInfo.GetNasBackupShortTerm()

                            $shareOnDisk = [Math]::Round(($shortTerm.Info.DataSize + $shortTerm.Info.MetaSize) / 1GB, 2)
                            $shareSource = [Math]::Round($pointInfo.Info.ProtectedSize / 1GB, 2)

                            $onDiskGB += $shareOnDisk
                            $sourceGB += $shareSource
                            Write-LogFile "    Share '$shareName': SourceGB=$shareSource, OnDiskGB=$shareOnDisk"
                        } catch {
                            $shareRepoId = Get-VhciMissingRepositoryId -Message $_.Exception.Message
                            if ($shareRepoId) {
                                Register-VhciBrokenRepositoryReference -ObjectType 'NAS share' -ObjectName "$($job.Name) / $shareName" -RepositoryId $shareRepoId -Collector 'NAS' `
                                    -Consequence 'Its size is left out of the job total; the other shares are included.'
                            } else {
                                Write-LogFile "    Warning: size fetch failed for share '$shareName' in '$($job.Name)': $($_.Exception.Message)" -LogLevel "WARNING"
                            }
                        }
                    }

                    Write-LogFile "  Total - OnDiskGB: $onDiskGB, SourceGB: $sourceGB"
                } catch {
                    $jobRepoId = Get-VhciMissingRepositoryId -Message $_.Exception.Message
                    if ($jobRepoId) {
                        # The size is unknown, not zero: leave it blank rather than report 0 GB.
                        $sizesUnresolved = $true
                        Register-VhciBrokenRepositoryReference -ObjectType 'NAS backup' -ObjectName $job.Name -RepositoryId $jobRepoId -Collector 'NAS' `
                            -Consequence 'Its restore points cannot be read, so its size is left blank; the job is still listed.'
                    } else {
                        Write-LogFile "  Warning: Failed to get restore points for job '$($job.Name)': $($_.Exception.Message)" -LogLevel "WARNING"
                    }
                }

                $nasJob = @($nasBackup) | Where-Object { $_.Name -eq $job.Name } | Select-Object -First 1
                if ($null -ne $nasJob) {
                    $nasJob | Add-Member -MemberType NoteProperty -Name JobType  -Value "NAS Backup" -Force
                    if ($sizesUnresolved) {
                        $nasJob | Add-Member -MemberType NoteProperty -Name OnDiskGB -Value $null -Force
                        $nasJob | Add-Member -MemberType NoteProperty -Name SourceGB -Value $null -Force
                    } else {
                        $nasJob | Add-Member -MemberType NoteProperty -Name OnDiskGB -Value $onDiskGB -Force
                        $nasJob | Add-Member -MemberType NoteProperty -Name SourceGB -Value $sourceGB -Force
                    }
                }
            }
        }

        # Export-Csv takes the whole file's header from the FIRST object. A job with no readable
        # backup chain (for instance one whose repository is gone, or every job when the backup
        # listing failed) never got the size columns above, and if it came first the header lost
        # them for every row. Give every row the full, stable column set; an unknown value stays
        # empty rather than becoming 0.
        foreach ($nasRow in @($nasBackup)) {
            if ($null -eq $nasRow) { continue }
            if ($null -eq $nasRow.PSObject.Properties['JobType']) {
                $nasRow | Add-Member -MemberType NoteProperty -Name JobType -Value "NAS Backup"
            }
            if ($null -eq $nasRow.PSObject.Properties['OnDiskGB']) {
                $nasRow | Add-Member -MemberType NoteProperty -Name OnDiskGB -Value $null
            }
            if ($null -eq $nasRow.PSObject.Properties['SourceGB']) {
                $nasRow | Add-Member -MemberType NoteProperty -Name SourceGB -Value $null
            }
        }

        $nasBackup | Export-VhciCsv -FileName '_nasBackup.csv'
    }

    $nasCopyJobCommand = 'Get-VBRNASBackupCopyJob'
    $filterCopyJobsBySource = $false
    if (Get-Command -Name 'Get-VBRNASBackupCopyJob' -ErrorAction SilentlyContinue) {
        $copyCommand = {
            $savedWarning = $WarningPreference
            $WarningPreference = 'SilentlyContinue'
            try { Get-VBRNASBackupCopyJob -ErrorAction Continue -WarningAction SilentlyContinue }
            finally { $WarningPreference = $savedWarning }
        }
        $copyPerObject = {
            param($Name)
            $savedWarning = $WarningPreference
            $WarningPreference = 'SilentlyContinue'
            try { Get-VBRNASBackupCopyJob -Name $Name -ErrorAction Continue -WarningAction SilentlyContinue }
            finally { $WarningPreference = $savedWarning }
        }
    } elseif (Get-Command -Name 'Get-VBRUnstructuredBackupCopyJob' -ErrorAction SilentlyContinue) {
        $nasCopyJobCommand = 'Get-VBRUnstructuredBackupCopyJob'
        $filterCopyJobsBySource = $true
        $copyCommand = { Get-VBRUnstructuredBackupCopyJob -ErrorAction Continue }
        $copyPerObject = { param($Name) Get-VBRUnstructuredBackupCopyJob -Name $Name -ErrorAction Continue }
    } else {
        $copyCommand = { Get-VBRNASBackupCopyJob -ErrorAction Continue }
        $copyPerObject = { param($Name) Get-VBRNASBackupCopyJob -Name $Name -ErrorAction Continue }
    }
    Write-LogFile "Calling $nasCopyJobCommand..."
    $copyListing = Invoke-VhciNasListing -Cmdlet $nasCopyJobCommand `
        -WhenFailed 'The NAS backup copy jobs could not be listed, so _nasBCJ.csv is not written.' `
        -WhenPartial 'Those are written to _nasBCJ.csv; any NAS backup copy job behind the error is missing from it.' `
        -Enumeration @{
            ObjectType       = 'NAS backup copy job'
            Collector        = 'NAS'
            Command          = $copyCommand
            PerObjectCommand = $copyPerObject
            ObjectNames      = $nasCopyNames
        }
    $nasBCJ = @($copyListing.Items)
    if ($copyListing.Listed -and $filterCopyJobsBySource) {
        $sourceJobs = @()
        if ($jobListing.Listed) { $sourceJobs = @($nasBackup) }
        $nasBCJ = @(Select-VhciNasBackupCopyJob -CopyJobs $nasBCJ -SourceJobs $sourceJobs)
    }

    if ($copyListing.Listed) {
        Write-LogFile "Found $(@($nasBCJ).Count) NAS backup copy jobs"
        $nasBCJ | Export-VhciCsv -FileName '_nasBCJ.csv'
    }

    Write-LogFile ($message + "DONE")
}

function Invoke-VhciNasListing {
    <#
    .Synopsis
        Runs one Get-VhciNasJob listing through Invoke-VhciTolerantEnumeration. A failure that is
        not a missing repository is a WARNING naming the cmdlet plus a Jobs collector error for
        the report, never an ERROR, so the other NAS listings still run. When Veeam reports an
        error for some objects but returns the others, the returned objects are kept.
    .Outputs
        [PSCustomObject] Listed (false when nothing could be listed) and Items.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Cmdlet,
        [Parameter(Mandatory)] [hashtable]$Enumeration,
        [Parameter(Mandatory)] [string]$WhenFailed,
        [Parameter(Mandatory)] [string]$WhenPartial
    )

    $errors = [System.Collections.Generic.List[object]]::new()
    $items  = @()
    $failure = $null
    try {
        $items = @(Invoke-VhciTolerantEnumeration @Enumeration -NonTerminatingErrors $errors)
    } catch {
        $failure = $_.Exception.Message
    }

    if ($null -eq $failure -and $errors.Count -gt 0 -and $items.Count -eq 0) {
        $failure = (@($errors | ForEach-Object { $_.Exception.Message }) | Select-Object -Unique) -join ' '
    }

    if ($null -ne $failure) {
        Write-LogFile "$Cmdlet failed: $failure $WhenFailed" -LogLevel "WARNING"
        Add-VhciModuleError -CollectorName 'Jobs' -ErrorMessage "$Cmdlet failed: $failure"
        return [PSCustomObject]@{ Listed = $false; Items = @() }
    }

    if ($errors.Count -gt 0) {
        $reported = (@($errors | ForEach-Object { $_.Exception.Message }) | Select-Object -Unique) -join ' '
        Write-LogFile "$Cmdlet reported $($errors.Count) error(s) and returned $($items.Count) object(s): $reported $WhenPartial" -LogLevel "WARNING"
        Add-VhciModuleError -CollectorName 'Jobs' -ErrorMessage "$Cmdlet reported: $reported"
    }

    return [PSCustomObject]@{ Listed = $true; Items = $items }
}

function ConvertTo-VhciJobIdKey {
    param($Value)
    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ($text.Length -ge 2 -and $text.StartsWith('{') -and $text.EndsWith('}')) {
        $text = $text.Substring(1, $text.Length - 2).Trim()
    }
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $parsed = [guid]::Empty
    if ([guid]::TryParse($text, [ref]$parsed)) {
        return $parsed.ToString('D').ToLowerInvariant()
    }
    return $text.ToLowerInvariant()
}

function Select-VhciNasBackupCopyJob {
    <#
    .Synopsis
        Keeps NAS backup copy jobs from Get-VBRUnstructuredBackupCopyJob.
        A copy is kept when a LinkedJobIds value is the Id of a source job from
        Get-VBRUnstructuredBackupJob whose .NET type name is VBRNASBackupJob, and dropped
        when that source's type name is VBRObjectStorageBackupJob. A copy whose source
        cannot be resolved is kept, with a WARNING naming the job.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object[]]$CopyJobs = @(),
        [Parameter(Mandatory = $false)]
        [object[]]$SourceJobs = @()
    )

    $sourceTypeById = @{}
    foreach ($source in @($SourceJobs)) {
        if ($null -eq $source) { continue }
        $key = ConvertTo-VhciJobIdKey $source.Id
        if ($null -eq $key) { continue }
        $typeName = $null
        try { $typeName = $source.GetType().Name } catch { $typeName = $null }
        if ([string]::IsNullOrWhiteSpace($typeName)) { continue }
        if ($sourceTypeById.ContainsKey($key) -and $sourceTypeById[$key] -eq 'VBRNASBackupJob') { continue }
        $sourceTypeById[$key] = $typeName
    }

    $kept = [System.Collections.Generic.List[object]]::new()
    foreach ($copy in @($CopyJobs)) {
        if ($null -eq $copy) { continue }
        $linked = $null
        try { $linked = $copy.LinkedJobIds } catch { $linked = $null }
        $sawNas = $false
        $sawResolved = $false
        if ($null -ne $linked) {
            foreach ($item in @($linked)) {
                $key = ConvertTo-VhciJobIdKey $item
                if ($null -eq $key -or -not $sourceTypeById.ContainsKey($key)) { continue }
                $sawResolved = $true
                if ($sourceTypeById[$key] -eq 'VBRNASBackupJob') { $sawNas = $true }
            }
        }
        if ($sawNas -or -not $sawResolved) {
            if (-not $sawNas) {
                $copyName = $null
                try { $copyName = [string]$copy.Name } catch { $copyName = $null }
                if ([string]::IsNullOrWhiteSpace($copyName)) { $copyName = '(unnamed)' }
                Write-LogFile "NAS backup copy job '$copyName' has no resolvable source job, so it is kept in _nasBCJ.csv." -LogLevel 'WARNING'
            }
            $kept.Add($copy)
        }
    }
    return @($kept.ToArray())
}
