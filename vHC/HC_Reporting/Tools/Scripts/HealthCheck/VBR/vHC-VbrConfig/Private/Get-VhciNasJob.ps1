#Requires -Version 5.1

function Get-VhciNasJob {
    <#
    .Synopsis
        Collects NAS backup jobs (with restore-point-based size metrics) and NAS backup copy jobs.
        Exports _nasBackup.csv, _NasShareStats.csv, _nasBCJ.csv.
        Size metrics use Get-VBRUnstructuredBackupRestorePoint + CNasBackup/.GetNasBackupShortTerm()
        rather than session Progress fields, which are unreliable when the latest session failed.

        _NasShareStats.csv has one row per file share or bucket: the size, file count and folder
        count of its newest COMPLETE restore point. An interrupted backup leaves a restore point
        that reads 0, and VMC.log copies that 0. Status is Complete, NoCompletedBackup or
        Unreadable; an Unreadable row without a ServerId means some shares are missing from the
        file. When the restore points or their details cannot be read (a remote server or appliance),
        the last successful session of the backup job supplies the same numbers. SizeIsMinimum says
        that session skipped files, so the size is a lower bound. VMC.log is not needed, so this also works for a remote backup server or appliance.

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

            $shareStats = [ordered]@{}
            $shareStatsPartial = (-not $backupListing.Listed) -or $backupListing.Partial

            $shareStatsDetail = $null
            $jobCounter = 0
            $useSessions = -not $backupListing.Listed
            foreach ($job in $unstructuredBackups) {
                $jobCounter++
                Write-LogFile "Processing NAS job $jobCounter/$(@($unstructuredBackups).Count): $($job.Name)"

                $onDiskGB   = 0
                $sourceGB   = 0
                # Backups made by a backup job outrank backup copies of the same share.
                $isFromJob  = @(@($nasBackup) | Where-Object {
                        $_.Name -eq $job.Name -or ($job.JobId -and [string]$_.Id -eq [string]$job.JobId)
                    }).Count -gt 0

                try {
                    $points = Get-VBRUnstructuredBackupRestorePoint -Backup $job

                    # The order of the points is not documented (13.x returns the oldest first).
                    $shares = [ordered]@{}
                    foreach ($point in (@($points) | Where-Object { $null -ne $_ } | Sort-Object -Property CreationTime -Descending)) {
                        $shareKey = [string]$point.ServerId
                        if (-not $shareKey) { $shareKey = [string]$point.ServerName }
                        if (-not $shares.Contains($shareKey)) {
                            $shares[$shareKey] = @{ Name = $point.ServerName; Newest = $point; Complete = $null }
                        }
                        $isComplete = $null -eq $point.PSObject.Properties['IsComplete'] -or $point.IsComplete
                        if ($isComplete -and $null -eq $shares[$shareKey].Complete) {
                            $shares[$shareKey].Complete = $point
                        }
                    }
                    Write-LogFile "  $($shares.Count) unique share(s)"

                    $sourceRead = 0
                    $onDiskRead = 0
                    foreach ($shareKey in @($shares.Keys)) {
                        $share     = $shares[$shareKey]
                        $shareName = $share.Name
                        $errors    = [System.Collections.Generic.List[string]]::new()
                        $stat      = [ordered]@{
                            ServerId = $shareKey; ShareType = $null; Status = 'NoCompletedBackup'
                            ProtectedSize = $null; FilesCount = $null; FoldersCount = $null; LastCompletedBackup = $null
                            SizeIsMinimum = $false; Detail = $null; Path = $shareName
                        }
                        $shareSource = $null
                        $shareOnDisk = $null

                        if ($null -ne $share.Complete) {
                            try {
                                $info = Get-VhciNasPointInfo -PointId $share.Complete.Id
                                if ($null -eq $info -or $null -eq $info.ProtectedSize) { throw 'Veeam returned no size for the restore point.' }
                                $stat.ProtectedSize = [long]$info.ProtectedSize
                                $stat.FilesCount    = [long]$info.TotalFilesCount
                                $stat.FoldersCount  = [long]$info.TotalFoldersCount
                                $stat.Status        = 'Complete'
                                if ($null -ne $share.Complete.CreationTime) {
                                    $stat.LastCompletedBackup = ([datetime]$share.Complete.CreationTime).ToString('s', [cultureinfo]::InvariantCulture)
                                }
                                $shareSource = [Math]::Round($info.ProtectedSize / 1GB, 2)
                                $sourceGB += $shareSource
                                $sourceRead++
                            } catch {
                                $stat.Status = 'Unreadable'
                                $stat.Detail = $_.Exception.Message
                                $useSessions = $true
                                $errors.Add($_.Exception.Message)
                            }
                        }

                        # Read on its own, so that losing one of the two sizes does not lose the other.
                        try {
                            $diskPoint = $share.Newest
                            if ($null -ne $share.Complete) { $diskPoint = $share.Complete }
                            $diskBytes = Get-VhciNasPointOnDiskByte -PointId $diskPoint.Id
                            if ($null -eq $diskBytes) { throw 'Veeam returned no on-disk size for the share.' }
                            $shareOnDisk = [Math]::Round($diskBytes / 1GB, 2)
                            $onDiskGB += $shareOnDisk
                            $onDiskRead++
                        } catch {
                            $errors.Add($_.Exception.Message)
                        }

                        foreach ($errorText in @($errors | Select-Object -Unique)) {
                            $shareRepoId = Get-VhciMissingRepositoryId -Message $errorText
                            if ($shareRepoId) {
                                Register-VhciBrokenRepositoryReference -ObjectType 'NAS share' -ObjectName "$($job.Name) / $shareName" -RepositoryId $shareRepoId -Collector 'NAS' `
                                    -Consequence 'Its size is left out of the job total; the other shares are included.'
                            } else {
                                Write-LogFile "    Warning: size fetch failed for share '$shareName' in '$($job.Name)': $errorText" -LogLevel "WARNING"
                            }
                        }
                        Write-LogFile "    Share '$shareName': $($stat.Status), SourceGB=$shareSource, OnDiskGB=$shareOnDisk"

                        $stat.ShareType = 'File share'
                        if ($job.GetType().Name -eq 'VBRUnstructuredBackup') { $stat.ShareType = 'Object' }
                        Add-VhciNasShareStat -ShareStats $shareStats -Row $stat -IsFromJob $isFromJob
                    }

                    # The size is unknown, not zero, when shares exist and none could be read.
                    if ($shares.Count -gt 0 -and $sourceRead -eq 0) { $sourceGB = $null }
                    if ($shares.Count -gt 0 -and $onDiskRead -eq 0) { $onDiskGB = $null }
                    if ($null -ne $sourceGB) { $sourceGB = [Math]::Round($sourceGB, 2) }
                    if ($null -ne $onDiskGB) { $onDiskGB = [Math]::Round($onDiskGB, 2) }
                    Write-LogFile "  Total - OnDiskGB: $onDiskGB, SourceGB: $sourceGB"
                } catch {
                    # The size is unknown, not zero: leave it blank rather than report 0 GB.
                    $onDiskGB = $null
                    $sourceGB = $null
                    $shareStatsPartial = $true
                    $shareStatsDetail = $_.Exception.Message
                    $useSessions = $true
                    $jobRepoId = Get-VhciMissingRepositoryId -Message $_.Exception.Message
                    if ($jobRepoId) {
                        Register-VhciBrokenRepositoryReference -ObjectType 'NAS backup' -ObjectName $job.Name -RepositoryId $jobRepoId -Collector 'NAS' `
                            -Consequence 'Its restore points cannot be read, so its size is left blank; the job is still listed.'
                    } else {
                        Write-LogFile "  Warning: Failed to get restore points for job '$($job.Name)': $($_.Exception.Message)" -LogLevel "WARNING"
                    }
                }

                $nasJob = @($nasBackup) | Where-Object { $_.Name -eq $job.Name } | Select-Object -First 1
                if ($null -ne $nasJob) {
                    $nasJob | Add-Member -MemberType NoteProperty -Name JobType  -Value "NAS Backup" -Force
                    $nasJob | Add-Member -MemberType NoteProperty -Name OnDiskGB -Value $onDiskGB -Force
                    $nasJob | Add-Member -MemberType NoteProperty -Name SourceGB -Value $sourceGB -Force
                }
            }

            try {
                if ($useSessions) {
                    Write-LogFile "Some NAS sizes could not be read from the restore points. Reading the last successful job sessions..."
                    foreach ($nasJob in @($nasBackup)) {
                        $jobSourceGB = Add-VhciNasSessionStat -Job $nasJob -ShareStats $shareStats
                        if ($null -ne $jobSourceGB -and $null -eq $nasJob.SourceGB) {
                            $nasJob | Add-Member -MemberType NoteProperty -Name SourceGB -Value $jobSourceGB -Force
                        }
                    }
                }
                Export-VhciNasShareStat -ShareStats $shareStats -Partial $shareStatsPartial -Detail $shareStatsDetail
            } catch {
                # Supplementary: the job rows below matter more.
                Write-LogFile "_NasShareStats.csv was not written: $($_.Exception.Message)" -LogLevel "WARNING"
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

function Get-VhciNasPointInfo {
    param([Parameter(Mandatory)] $PointId)
    [Veeam.Backup.Core.CNasBackupPoint]::Get($PointId).Info
}

function Get-VhciNasPointOnDiskByte {
    param([Parameter(Mandatory)] $PointId)
    $shortTerm = [Veeam.Backup.Core.CNasBackup]::GetByNasPointId($PointId).GetNasBackupShortTerm()
    $shortTerm.Info.DataSize + $shortTerm.Info.MetaSize
}

function Add-VhciNasShareStat {
    <#
    .Synopsis
        Keeps the best row for a share: a completed backup of a backup job, then one of a backup
        copy, then an unreadable one. Of two equals the newest wins; adding them would count files twice.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$ShareStats,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Row,
        [Parameter(Mandatory)] [bool]$IsFromJob
    )
    $rank = @{ NoCompletedBackup = 0; Unreadable = 1; Complete = 2 }[$Row.Status]
    if ($Row.Status -eq 'Complete' -and $IsFromJob) { $rank = 3 }
    $known = $ShareStats[$Row.ServerId]
    if ($null -eq $known -or $rank -gt $known.Rank -or
        ($rank -eq $known.Rank -and [string]$Row.LastCompletedBackup -gt [string]$known.Row.LastCompletedBackup)) {
        $ShareStats[$Row.ServerId] = @{ Rank = $rank; Row = $Row }
    }
}

function Get-VhciNasPathKey {
    param($Path)
    ([string]$Path).Trim().TrimEnd('\', '/').ToLowerInvariant()
}

function Add-VhciNasSessionStat {
    <#
    .Synopsis
        Fills the shares of one backup job that have no readable restore point from the job's newest
        successful sessions. Uses documented cmdlets only, so it also works against a remote server.
    .Outputs
        The source size of the job in GB, or nothing when a share of it is still unknown.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Job,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$ShareStats
    )

    $found = [ordered]@{}
    try {
        $servers = @{}
        try {
            foreach ($server in @(Get-VBRUnstructuredServer -ErrorAction Stop)) {
                foreach ($text in @($server.Path, $server.Name)) {
                    if ($text) { $servers[(Get-VhciNasPathKey $text)] = [string]$server.Id }
                }
            }
        } catch {
            Write-LogFile "  The file servers could not be listed: $($_.Exception.Message)" -LogLevel "WARNING"
        }
        foreach ($entry in $ShareStats.Values) {
            if ($entry.Row.Path) { $servers[(Get-VhciNasPathKey $entry.Row.Path)] = [string]$entry.Row.ServerId }
        }

        $pattern  = [System.Management.Automation.WildcardPattern]::Escape([string]$Job.Name) + '*'
        $sessions = @(Get-VBRUnstructuredBackupSession -Name $pattern -ErrorAction Stop | Where-Object {
                $null -ne $_ -and [string]$_.JobId -eq [string]$Job.Id -and [string]$_.Result -in @('Success', 'Warning')
            } | Sort-Object -Property CreationTime -Descending | Select-Object -First 5)

        foreach ($session in $sessions) {
            foreach ($task in @(Get-VBRUnstructuredBackupTaskSession -Session $session -ErrorAction Stop)) {
                if ($null -eq $task -or [string]$task.Result -notin @('Success', 'Warning')) { continue }
                $pathKey = Get-VhciNasPathKey $task.Name
                if ($found.Contains($pathKey) -or $null -eq $task.Progress -or $null -eq $task.Progress.ProcessedSize) { continue }
                $serverId = $servers[$pathKey]
                if (-not $serverId) { $serverId = [string]$task.Name }
                $shareType = 'File share'
                if ($Job.GetType().Name -eq 'VBRObjectStorageBackupJob') { $shareType = 'Object' }
                $found[$pathKey] = [ordered]@{
                    ServerId = $serverId; ShareType = $shareType; Status = 'Complete'
                    ProtectedSize = [long]$task.Progress.ProcessedSize
                    FilesCount = $task.Progress.TotalFiles; FoldersCount = $task.Progress.TotalFolders
                    LastCompletedBackup = ([datetime]$session.CreationTime).ToString('s', [cultureinfo]::InvariantCulture)
                    SizeIsMinimum = [long]$task.Progress.ProcessedFilesCount -lt [long]$task.Progress.TotalFiles
                    Detail = 'Read from the job session'; Path = [string]$task.Name
                }
            }
        }
    } catch {
        Write-LogFile "  Warning: the sessions of NAS job '$($Job.Name)' could not be read: $($_.Exception.Message)" -LogLevel "WARNING"
        return
    }

    Write-LogFile "  NAS job '$($Job.Name)': $($found.Count) share size(s) read from its last successful session(s)"
    if ($found.Count -eq 0) { return }
    $total = 0
    foreach ($row in $found.Values) {
        $total += $row.ProtectedSize
        # A size read from the restore point stays: it covers every file.
        $known = $ShareStats[$row.ServerId]
        if ($null -eq $known -or $known.Row.Status -ne 'Complete') {
            Add-VhciNasShareStat -ShareStats $ShareStats -Row $row -IsFromJob $true
        }
    }
    [Math]::Round($total / 1GB, 2)
}

function Export-VhciNasShareStat {
    <#
    .Synopsis
        Writes _NasShareStats.csv, with the type each file server reports for the share.
        A trailing Unreadable row without a ServerId says that some shares are missing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$ShareStats,
        [Parameter(Mandatory)] [bool]$Partial,
        [Parameter(Mandatory = $false)] [string]$Detail = ''
    )

    $rows = [System.Collections.Generic.List[object]]::new()
    if ($ShareStats.Count -gt 0) {
        $types = @{}
        try {
            foreach ($server in @(Get-VBRUnstructuredServer -ErrorAction Stop)) {
                if ($null -ne $server -and $null -ne $server.Type) { $types[[string]$server.Id] = [string]$server.Type }
            }
        } catch {
            Write-LogFile "  The file share types could not be read, so shares are listed without one: $($_.Exception.Message)" -LogLevel "WARNING"
        }
        foreach ($entry in $ShareStats.Values) {
            $type = $types[[string]$entry.Row.ServerId]
            if ($type) { $entry.Row.ShareType = $type }
            $entry.Row.Remove('Path')
            $rows.Add([PSCustomObject]$entry.Row)
        }
    }
    if ($Partial) {
        $rows.Add([PSCustomObject][ordered]@{
                ServerId = $null; ShareType = $null; Status = 'Unreadable'
                ProtectedSize = $null; FilesCount = $null; FoldersCount = $null; LastCompletedBackup = $null
                SizeIsMinimum = $false; Detail = $Detail
            })
    }
    $rows | Export-VhciCsv -FileName '_NasShareStats.csv'
}

function Invoke-VhciNasListing {
    <#
    .Synopsis
        Runs one Get-VhciNasJob listing through Invoke-VhciTolerantEnumeration. A failure that is
        not a missing repository is a WARNING naming the cmdlet plus a Jobs collector error for
        the report, never an ERROR, so the other NAS listings still run. When Veeam reports an
        error for some objects but returns the others, the returned objects are kept.
    .Outputs
        [PSCustomObject] Listed (false when nothing could be listed), Partial (some were lost) and Items.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Cmdlet,
        [Parameter(Mandatory)] [hashtable]$Enumeration,
        [Parameter(Mandatory)] [string]$WhenFailed,
        [Parameter(Mandatory)] [string]$WhenPartial
    )

    $errors = [System.Collections.Generic.List[object]]::new()
    $brokenBefore = 0
    if ($null -ne $script:BrokenRepositoryReferences) { $brokenBefore = $script:BrokenRepositoryReferences.Count }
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
        return [PSCustomObject]@{ Listed = $false; Partial = $true; Items = @() }
    }

    if ($errors.Count -gt 0) {
        $reported = (@($errors | ForEach-Object { $_.Exception.Message }) | Select-Object -Unique) -join ' '
        Write-LogFile "$Cmdlet reported $($errors.Count) error(s) and returned $($items.Count) object(s): $reported $WhenPartial" -LogLevel "WARNING"
        Add-VhciModuleError -CollectorName 'Jobs' -ErrorMessage "$Cmdlet reported: $reported"
    }

    # An object whose repository is gone is recorded there, not in $errors.
    $brokenAfter = 0
    if ($null -ne $script:BrokenRepositoryReferences) { $brokenAfter = $script:BrokenRepositoryReferences.Count }
    return [PSCustomObject]@{ Listed = $true; Partial = ($errors.Count -gt 0 -or $brokenAfter -gt $brokenBefore); Items = $items }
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
