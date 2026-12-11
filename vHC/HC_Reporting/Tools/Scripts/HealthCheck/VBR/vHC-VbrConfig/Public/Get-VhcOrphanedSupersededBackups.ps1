#Requires -Version 5.1

function Get-VhcOrphanedSupersededBackups {
    <#
    .Synopsis
        Reads the sweep cache Get-VhcJob populates, excludes Tape Backups,
        classifies each remaining BackupId group's restore points as
        Orphaned, Superseded or Unresolved, splits into one row per (BackupId,
        ObjectId), and exports _orphanedSupersededBackups.csv.
    .Parameter RepositoryDetails
        ArrayList of [pscustomobject]@{ID; Name} rows returned by
        Get-VhcRepository - the same object Get-VhcJob takes, used the same
        way: resolving RepositoryId to a human-readable RepositoryName for
        the report's per-repo grouping. May be $null - RepositoryName will
        be blank in that case, matching Get-VhcJob's own RepoName behavior.
    .Parameter ActiveChainWindowDays
        An 'Unresolved' candidate (no job matched) whose parent backup's newest
        restore point, across every candidate of that parent, is within this many days of collection is
        still being written to, so it is reported as Category 'Unresolved'
        rather than 'Orphaned' (#221): "safe to consider reclaiming" must not
        be claimed for a chain something is actively writing. Default 35 (Get-VBRConfig.ps1 passes VbrConfig.json
        Thresholds.OrphanedActiveChainWindowDays).
    .Parameter OrphanedSupersededCache
        The sweep-result object Get-VhcJob now returns explicitly. Pass it
        here (Get-VBRConfig.ps1 does) rather than relying on this function
        reading $script:VhcOrphanedSupersededCache as a side effect of
        Get-VhcJob having already run in the same collection pass - that
        ordering dependency used to be enforced only by a comment, so a
        future reorder/parallelization of the collector list could silently
        break it. Falls back to $script:VhcOrphanedSupersededCache when not
        supplied, for direct/standalone calls (this function's own Pester
        tests build that script variable directly as a fixture).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object]$RepositoryDetails = $null,

        [Parameter(Mandatory = $false)]
        [object]$OrphanedSupersededCache = $null,

        [Parameter(Mandatory = $false)]
        [ValidateRange(0, 3650)]
        [int]$ActiveChainWindowDays = 35
    )

    $message = "Collecting orphaned and superseded backups..."
    Write-LogFile $message

    # One pass over a candidate's restore points: converts each usable
    # CreationTimeUtc to UTC exactly once (Kind=Local is converted, Utc and
    # Unspecified are taken as UTC) and tracks the newest usable instant.
    # Unusable = not a [datetime], or at/below MinValue (a placeholder).
    # Utc is index-aligned with the input, $null where unusable, so the same
    # instants drive both the Orphaned/Unresolved decision and the exported
    # Oldest/NewestRestorePoint.
    function script:Get-VhciPointTimeScan {
        param([object[]]$Points)
        $Utc = [System.Collections.Generic.List[object]]::new()
        $Newest = $null
        $HasUnusable = $false
        foreach ($Point in $Points) {
            $When = $Point.CreationTimeUtc
            if ($When -is [datetime] -and $When -gt [datetime]::MinValue) {
                if ($When.Kind -eq [System.DateTimeKind]::Local) { $When = $When.ToUniversalTime() }
                if ($null -eq $Newest -or $When -gt $Newest) { $Newest = $When }
                $Utc.Add($When)
            } else {
                $Utc.Add($null)
                $HasUnusable = $true
            }
        }
        [PSCustomObject]@{ Utc = $Utc; Newest = $Newest; HasUnusable = $HasUnusable }
    }

    # Captured once so every candidate is judged against the same instant.
    $CollectionTimeUtc = [datetime]::UtcNow
    $Rows  = [System.Collections.Generic.List[object]]::new()
    $SweepRan = $false
    $Cache = if ($null -ne $OrphanedSupersededCache) { $OrphanedSupersededCache } else { $script:VhcOrphanedSupersededCache }

    if ($null -eq $Cache) {
        # Deliberately falls through to the meta-CSV export below instead of
        # returning here: that file's entire purpose is letting the C# side
        # tell "sweep never ran / cache never existed" apart from "ran, found
        # nothing" (Get-VhcJob's sub-collectors can throw before ever setting
        # the cache - a real, reachable path via Invoke-VhciJobSubCollectors).
        # An early return here would recreate the exact missing-file
        # ambiguity the meta file exists to remove.
        Write-LogFile "No sweep cache available - Get-VhcJob did not run first, or found nothing to retain." -LogLevel "WARNING"
    } else {
        # [bool] cast, not a bare assignment: if the cache object exists but
        # SweepRan is missing or explicitly $null, an unguarded assignment
        # would carry $null into the meta CSV (a blank cell) instead of the
        # $false the C# side needs to read as a real signal.
        $SweepRan = [bool]$Cache.SweepRan
        if (-not $SweepRan) {
            # Orphaned detection needs the global sweep; an environment made
            # entirely of ADR 0022 "safe" allowlist job types never triggers
            # it. This is an accepted gap (see ADR 0025) - Superseded/#197
            # coverage from the per-job stale-ObjectId guard is unaffected,
            # since that guard doesn't depend on the sweep having run, so
            # StaleObject candidates (if any) still export normally below.
            Write-LogFile "Global restore-point sweep did not run for this environment - Orphaned Backup detection not evaluated." -LogLevel "INFO"
        }

        # Pre-pass (#221): recency of an Unresolved candidate is judged per
        # PARENT backup, not per candidate. With per-VM chains each VM is its
        # own candidate and BackupId, so a live job writing VM-A and VM-B
        # daily would otherwise still leave VM-C (removed long ago, same job)
        # looking Orphaned. The parent is keyed on GetParentOrThis().Id,
        # falling back to the candidate's own BackupId when the parent Id is
        # unavailable.
        #
        # The parent's newest point comes from EVERY chain under it that the
        # sweep saw (R3): other candidates of any Reason, and groups a tier
        # already placed on a job (Cache.ResolvedGroups). A sibling chain that
        # resolved to a live job and was written today keeps an old Unresolved
        # chain out of Orphaned, as the #278 text promises.
        $Candidates  = @($Cache.CandidateGroups)
        $Scans       = [object[]]::new($Candidates.Count)
        $CandidateParentKeys = [string[]]::new($Candidates.Count)
        # Each candidate's GetBackup() is read once, here, and reused by the
        # share pre-pass and the main loop below.
        $CandidateBackups = [object[]]::new($Candidates.Count)
        $ParentState = @{}
        $ActiveEdgeUtc = $CollectionTimeUtc.AddDays(-$ActiveChainWindowDays)
        $HasUnresolvedCandidate = $false

        function script:Get-VhciParentKey {
            param($Point, [string]$Fallback, $Backup = $null)
            $PointBackup = $Backup
            if ($null -eq $PointBackup) {
                try { $PointBackup = $Point.GetBackup() } catch { $PointBackup = $null }
            }
            if ($null -eq $PointBackup) { return $null }
            $PointParent = $null
            try { $PointParent = $PointBackup.GetParentOrThis() } catch { $PointParent = $PointBackup }
            if ($null -eq $PointParent) { $PointParent = $PointBackup }
            $PointParentId = $null
            try { $PointParentId = $PointParent.Id } catch { $PointParentId = $null }
            if ($PointParentId) { return "parent:$PointParentId" }
            if ($Point.BackupId) { return "backup:$($Point.BackupId)" }
            return $Fallback
        }

        for ($i = 0; $i -lt $Candidates.Count; $i++) {
            $Points = @($Candidates[$i].RestorePoints)
            if ($Points.Count -eq 0) { continue }
            $Scans[$i] = script:Get-VhciPointTimeScan -Points $Points
            try { $CandidateBackups[$i] = $Points[0].GetBackup() } catch { $CandidateBackups[$i] = $null }
            if ($Candidates[$i].Reason -eq 'Unresolved') { $HasUnresolvedCandidate = $true }

            $Key = script:Get-VhciParentKey -Point $Points[0] -Backup $CandidateBackups[$i] -Fallback "candidate:$i"
            if ($null -eq $Key) { continue }
            $CandidateParentKeys[$i] = $Key

            if (-not $ParentState.ContainsKey($Key)) {
                $ParentState[$Key] = [PSCustomObject]@{ Newest = $null; HasUnusable = $false }
            }
            $State = $ParentState[$Key]
            if ($Scans[$i].HasUnusable) { $State.HasUnusable = $true }
            if ($null -ne $Scans[$i].Newest -and ($null -eq $State.Newest -or $Scans[$i].Newest -gt $State.Newest)) {
                $State.Newest = $Scans[$i].Newest
            }
        }

        # Resolved sibling chains only matter to a parent an Unresolved
        # candidate belongs to, and only when they could change the verdict
        # (inside the window, or with an unusable timestamp). Skipping the
        # rest keeps the extra GetBackup()/GetParentOrThis() calls to the
        # groups that can matter; a run with no Unresolved candidate pays none.
        $ResolvedGroups = if ($Cache.PSObject.Properties['ResolvedGroups']) { @($Cache.ResolvedGroups) } else { @() }
        if ($HasUnresolvedCandidate) {
            $UnresolvedKeys = [System.Collections.Generic.HashSet[string]]::new()
            for ($i = 0; $i -lt $Candidates.Count; $i++) {
                if ($Candidates[$i].Reason -eq 'Unresolved' -and $CandidateParentKeys[$i]) { [void]$UnresolvedKeys.Add($CandidateParentKeys[$i]) }
            }
            foreach ($GroupPoints in $ResolvedGroups) {
                $GroupPoints = @($GroupPoints)
                if ($GroupPoints.Count -eq 0) { continue }
                $GroupScan = script:Get-VhciPointTimeScan -Points $GroupPoints
                if (-not $GroupScan.HasUnusable -and $null -ne $GroupScan.Newest -and $GroupScan.Newest -le $ActiveEdgeUtc) { continue }
                $Key = script:Get-VhciParentKey -Point $GroupPoints[0] -Fallback $null
                if ($null -eq $Key -or -not $UnresolvedKeys.Contains($Key)) { continue }
                $State = $ParentState[$Key]
                if ($GroupScan.HasUnusable) { $State.HasUnusable = $true }
                if ($null -ne $GroupScan.Newest -and ($null -eq $State.Newest -or $GroupScan.Newest -gt $State.Newest)) {
                    $State.Newest = $GroupScan.Newest
                }
            }
        }

        # Backup file shares (#315). Stats.BackupSize is a whole backup file,
        # and without per-machine backup files one file holds many VMs, each
        # with its own row here. Each file is read once and its size split
        # across the restore points in it, weighted by ApproxSize (an equal
        # split when no weights are usable), so the rows add up to the file
        # once. A file a job's active restore points use counts 0: the job's
        # OnDiskGB already has it, and removing one VM's points frees nothing.
        # A storage without a usable Id keeps its whole size, as before.
        # Only candidates the main loop exports take part (a backup that
        # can't be read, or a tape backup, is skipped there too).
        # A $null share means the size couldn't be read: it is left out of
        # the averages and the total rather than counted as 0, which would
        # understate both. One unreadable point only loses its own share.
        $ActiveStorageIds = $null
        if ($Cache.PSObject.Properties['ActiveStorageIds']) { $ActiveStorageIds = $Cache.ActiveStorageIds }
        $PointShares = [object[]]::new($Candidates.Count)
        $SharedFiles = @{}
        for ($i = 0; $i -lt $Candidates.Count; $i++) {
            $SharePoints = @($Candidates[$i].RestorePoints)
            $PointShares[$i] = [object[]]::new($SharePoints.Count)
            $ShareBackup = $CandidateBackups[$i]
            if ($null -eq $ShareBackup) { continue }
            $ShareIsTape = $false
            try { $ShareIsTape = [bool]$ShareBackup.IsTapeBackup } catch { $ShareIsTape = $false }
            if ($ShareIsTape) { continue }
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
                try { if ($SharePoint.ApproxSize -gt 0) { $Weight = [double]$SharePoint.ApproxSize } } catch { $Weight = [double]0 }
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

        for ($CandidateIndex = 0; $CandidateIndex -lt $Candidates.Count; $CandidateIndex++) {
            $Candidate = $Candidates[$CandidateIndex]
            try {
                $RestorePoints = @($Candidate.RestorePoints)
                if ($RestorePoints.Count -eq 0) { continue }

                $Backup = $CandidateBackups[$CandidateIndex]
                if ($null -eq $Backup) { continue }

                $ParentOrThis = $null
                try { $ParentOrThis = $Backup.GetParentOrThis() } catch { $ParentOrThis = $Backup }
                if ($null -eq $ParentOrThis) { $ParentOrThis = $Backup }

                # Tape exclusion (#192): checked on the immediate GetBackup()
                # object, not GetParentOrThis(), which walks past the tape-copy
                # relationship. Confirmed live: TypeToString is unreliable across
                # platforms for this (a Proxmox-to-tape copy reads "Proxmox", no
                # "Tape" substring), but IsTapeBackup is a consistent boolean at
                # this level.
                $IsTape = $false
                try { $IsTape = [bool]$Backup.IsTapeBackup } catch { $IsTape = $false }
                if ($IsTape) { continue }

                $JobName        = $null
                $OriginalType   = $null
                $RepositoryId   = $null
                try { $JobName      = $ParentOrThis.Name } catch {}
                try { $OriginalType = $ParentOrThis.TypeToString } catch {}
                try { $RepositoryId = $ParentOrThis.RepositoryId } catch {}

                # [guid]::Empty is truthy in PowerShell (`if ($g)` is $true
                # even when $g -eq [guid]::Empty), so a "no repository"
                # all-zero-Guid sentinel from the VBR SDK would otherwise
                # pass the "$RepositoryId present" check below and the
                # `RepositoryId = $RepositoryId` export a few lines down,
                # landing in the CSV as the literal all-zero Guid string
                # instead of blank/$null. Normalizing here, right after the
                # read, means every downstream use (the RepositoryName
                # lookup's truthiness check, and the exported column) treats
                # it the same as a genuinely-missing RepositoryId - falling
                # into the "unknown" bucket the C# table already has for
                # $null (COrphanedSupersededBackupsTable.Render groups by
                # `r.RepositoryId ?? "unknown"`), rather than a distinct,
                # meaningless all-zero-Guid group.
                if ($RepositoryId -eq [guid]::Empty) { $RepositoryId = $null }

                # Same resolution Get-VhcJob.ps1 already does for its own
                # RepoName column - RepositoryId alone is a bare Guid with no
                # human-readable meaning to a report reader.
                $RepositoryName = $null
                if ($RepositoryDetails -and $RepositoryId) {
                    $RepositoryName = $RepositoryDetails |
                        Where-Object { $_.Id -eq $RepositoryId } |
                        Select-Object -First 1 -ExpandProperty Name
                }

                $CurrentJobId = if ($Candidate.CurrentJobId) { $Candidate.CurrentJobId } else { [guid]::Empty.ToString() }

                # Category must come from Candidate.Reason, not from
                # CurrentJobId's truthiness: a 'StaleObject' candidate (#197)
                # always belongs to a live, currently-configured job by
                # construction (Get-VhcJob.ps1 only emits it after confirming
                # $MatchedAny on that job's current membership) - but its
                # CurrentJobId can still be $null in the edge case where
                # $Job.Id itself returned null. Deriving Category from
                # CurrentJobId's truthiness alone would misclassify that
                # candidate as 'Orphaned' ("no live job") when the opposite
                # is true. Only 'Unresolved' (Tier 1 + Tier 2 both failed to
                # resolve any job) is genuinely Orphaned; 'Tier2Suppressed'
                # and 'StaleObject' both name a real, current job.
                #
                # 'Unresolved' alone is not enough to call a chain Orphaned
                # (#221): a job the sweep could not match can still be
                # receiving restore points (hundreds of TB written within a
                # day of collection were labeled Orphaned in the field).
                # Recency is judged on the newest restore point of the whole
                # PARENT backup (every Unresolved candidate sharing it, see
                # the pre-pass above), so one live VM keeps every sibling out
                # of "safe to reclaim". Fails safe: any unusable timestamp
                # anywhere in the parent, or a point newer than the window
                # edge (including future-dated, clock skew), keeps it
                # Unresolved.
                #
                # The same window guards 'Superseded' (R1): a StaleObject or
                # Tier2Suppressed group whose own newest point is inside the
                # window is still being written (a VM removed minutes ago, a
                # chain the job still extends), so it is reported as
                # 'Unresolved' (not counted as reclaimable) instead. Judged on
                # the group's own points, not the parent: under per-VM chains
                # a removed VM shares its parent with live siblings, and
                # parent-level recency would never let any of them be
                # Superseded. Outside the window it stays Superseded.
                $Scan = $Scans[$CandidateIndex]
                $RecencyState = if ($Candidate.Reason -eq 'Unresolved') { $ParentState[$CandidateParentKeys[$CandidateIndex]] } else { $Scan }
                $StillActive = $RecencyState.HasUnusable -or $null -eq $RecencyState.Newest -or $RecencyState.Newest -gt $ActiveEdgeUtc
                $Category = if ($StillActive) { 'Unresolved' }
                            elseif ($Candidate.Reason -eq 'Unresolved') { 'Orphaned' }
                            else { 'Superseded' }

                # A null ObjectId can't be safely merged under any key shared
                # with another restore point - two unrelated null-ObjectId
                # points grouped together would misattribute Full/Increment
                # counts and sizes across them. Calling .ToString() on a null
                # ObjectId also throws, and (unguarded) that exception would
                # be caught by this candidate's own try/catch above, silently
                # discarding every OTHER ObjectId in this group along with
                # the null one. Get-VhcJob.ps1's own stale-ObjectId guard
                # treats a null ObjectId as "uncertain -> keep it, don't
                # exclude, don't let it take anything else down" - mirrored
                # here by giving each null-ObjectId point its own singleton
                # key instead of ever calling .ToString() on it.
                $ByObjectId = @{}
                $ByObjectIdTimes = @{}
                $ByObjectIdShares = @{}
                $NullObjectIdSequence = 0
                for ($PointIndex = 0; $PointIndex -lt $RestorePoints.Count; $PointIndex++) {
                    $RestorePoint = $RestorePoints[$PointIndex]
                    if ($null -eq $RestorePoint.ObjectId) {
                        # NOT $($NullObjectIdSequence++) - a bare postfix
                        # increment used as a value (even inside a string
                        # subexpression) doesn't write to the output stream
                        # in PowerShell, so that form evaluates to an empty
                        # string every time and every null-ObjectId point
                        # collapses onto the same "null-objectid-" key -
                        # silently re-merging unrelated points' Full/
                        # Increment counts and sizes, exactly what this
                        # singleton-key approach exists to prevent.
                        $ObjKey = "null-objectid-$NullObjectIdSequence"
                        $NullObjectIdSequence++
                    } else {
                        $ObjKey = $RestorePoint.ObjectId.ToString()
                    }
                    if (-not $ByObjectId.ContainsKey($ObjKey)) {
                        $ByObjectId[$ObjKey] = [System.Collections.Generic.List[object]]::new()
                        $ByObjectIdTimes[$ObjKey] = [System.Collections.Generic.List[object]]::new()
                        $ByObjectIdShares[$ObjKey] = [System.Collections.Generic.List[object]]::new()
                    }
                    $ByObjectId[$ObjKey].Add($RestorePoint)
                    $ByObjectIdTimes[$ObjKey].Add($Scan.Utc[$PointIndex])
                    $ByObjectIdShares[$ObjKey].Add($PointShares[$CandidateIndex][$PointIndex])
                }

                foreach ($ObjKey in $ByObjectId.Keys) {
                    $ObjectPoints = $ByObjectId[$ObjKey]
                    $Fulls        = @($ObjectPoints | Where-Object { $_.Type -eq 'Full' })
                    $Increments   = @($ObjectPoints | Where-Object { $_.Type -eq 'Increment' })

                    $OldestUtc = $null
                    $NewestUtc = $null
                    foreach ($When in $ByObjectIdTimes[$ObjKey]) {
                        if ($null -eq $When) { continue }
                        if ($null -eq $OldestUtc -or $When -lt $OldestUtc) { $OldestUtc = $When }
                        if ($null -eq $NewestUtc -or $When -gt $NewestUtc) { $NewestUtc = $When }
                    }
                    $Invariant = [System.Globalization.CultureInfo]::InvariantCulture

                    # GetStorage().Stats.BackupSize, not ApproxSize: ApproxSize is
                    # the source VM's original/uncompressed size (what Get-VhcJob.ps1
                    # calls CalculatedOriginalSize - VBR console's "Original Size"
                    # column), which barely changes across a VM's own restore
                    # points. This section's whole purpose is estimating
                    # reclaimable REPOSITORY space, which has to be the actual
                    # on-disk/compressed/deduped footprint - VBR console's
                    # "Backup Size" column and "Backup size: X GB (X GB actual)"
                    # total - the same property Get-VhcJob.ps1 already uses for
                    # OnDiskGB. Each size is this VM's share of its backup file
                    # (see the share pre-pass above, #315), so a file shared by
                    # many VMs is counted once across their rows.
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

                    $AvgFullSize = if ($FullSizes.Count -gt 0) {
                        ($FullSizes | Measure-Object -Average).Average
                    } else { 0 }
                    $AvgIncrementalSize = if ($IncrementSizes.Count -gt 0) {
                        ($IncrementSizes | Measure-Object -Average).Average
                    } else { 0 }
                    $TotalSize = if ($AllSizes.Count -gt 0) {
                        ($AllSizes | Measure-Object -Sum).Sum
                    } else { 0 }

                    # Pin an explicit, invariant wire format for the date/double
                    # columns instead of leaving them as raw [DateTime]/[double]
                    # values for Export-Csv (via Export-VhciCsv) to stringify
                    # implicitly. Export-Csv formats non-string properties using
                    # the collecting host's CURRENT culture, not invariant - on
                    # a comma-decimal host (most of continental Europe) a value
                    # like 8500000000.5 would be written as "8500000000,5", and
                    # on a dd/MM host (UK, AU/NZ, India, LatAm, most of Europe)
                    # a date would be written "07.03.2026 10:30:00" with no
                    # unambiguous year-first ordering. The C# consumer
                    # (OrphanedSupersededBackupAggregator.MapRow) parses these
                    # columns with CultureInfo.InvariantCulture, so a
                    # current-culture string either silently misparses (e.g.
                    # "8500000000,5" read as 85000000005 - ~10x inflated,
                    # or day/month swapped - both with no exception) or throws
                    # and the whole row is silently dropped. Round-trip ISO
                    # 8601 ("o") for dates and InvariantCulture for doubles are
                    # the exact mutual inverse of what the consumer parses.
                    $Rows.Add([PSCustomObject]@{
                        RepositoryId             = $RepositoryId
                        RepositoryName           = $RepositoryName
                        JobName                  = $JobName
                        CurrentJobId             = $CurrentJobId
                        Category                 = $Category
                        OriginalJobType          = $OriginalType
                        ObjectId                 = $ObjectPoints[0].ObjectId
                        BackupId                 = $ObjectPoints[0].BackupId
                        ObjectName               = $ObjectPoints[0].Name
                        FullCount                = $Fulls.Count
                        IncrementalCount         = $Increments.Count
                        AvgFullSizeBytes         = $AvgFullSize.ToString([System.Globalization.CultureInfo]::InvariantCulture)
                        AvgIncrementalSizeBytes  = $AvgIncrementalSize.ToString([System.Globalization.CultureInfo]::InvariantCulture)
                        TotalSizeBytes           = $TotalSize.ToString([System.Globalization.CultureInfo]::InvariantCulture)
                        OldestRestorePoint       = if ($null -ne $OldestUtc) { $OldestUtc.ToString('o', $Invariant) } else { '' }
                        NewestRestorePoint       = if ($null -ne $NewestUtc) { $NewestUtc.ToString('o', $Invariant) } else { '' }
                    })
                }
            } catch {
                Write-LogFile "Could not process an orphaned/superseded candidate group: $($_.Exception.Message)" -LogLevel "WARNING"
                Add-VhciModuleError -CollectorName 'OrphanedSupersededBackups' -ErrorMessage $_.Exception.Message
            }
        }
    }

    $Rows | Export-VhciCsv -FileName '_orphanedSupersededBackups.csv'

    # Meta file, always exactly one row, even when the cache was entirely
    # $null: Export-VhciCsv skips writing entirely when there are zero rows
    # to export, so an empty/missing _orphanedSupersededBackups.csv can't
    # distinguish "sweep never ran"/"cache never existed" from "ran, found
    # nothing." This one-row file always exports (never zero rows), giving
    # the C# side a real signal to tell them apart.
    [PSCustomObject]@{
        SweepRan = $SweepRan
    } | Export-VhciCsv -FileName '_orphanedSupersededBackupsMeta.csv'

    Write-LogFile ($message + "DONE")
}
