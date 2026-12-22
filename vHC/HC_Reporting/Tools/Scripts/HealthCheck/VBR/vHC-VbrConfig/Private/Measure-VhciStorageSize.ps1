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
    param(
        [object[]]$RestorePoints,
        [string]$JobName
    )

    $Keys       = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $TotalBytes = [double]0
    $PointCount = 0
    $FileCount  = 0

    # A missing storage record only costs that point's on-disk contribution (#199).
    foreach ($RestorePoint in @($RestorePoints)) {
        if ($null -eq $RestorePoint) { continue }
        $PointCount++
        try {
            $Storage = $RestorePoint.GetStorage()
        } catch {
            try { Write-LogFile "Job '$JobName': could not read backup size for restore point '$($RestorePoint.Name)' - $($_.Exception.Message)" -LogLevel "WARNING" } catch {}
            continue
        }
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

# Source size of one sweep group (one protected object's chain, ADR 0023): the
# ApproxSize of its newest restore point, the same rule a job's OriginalSize
# uses. Reads properties the sweep already holds, so it makes no SDK call
# (#334). A point without a usable ApproxSize or CreationTimeUtc is skipped;
# a group with none of either counts 0.
function Get-VhciNewestApproxSize {
    [CmdletBinding()]
    param([object[]]$RestorePoints)

    $Newest     = $null
    $NewestWhen = $null
    foreach ($RestorePoint in @($RestorePoints)) {
        if ($null -eq $RestorePoint) { continue }
        $Size = $null
        $When = $null
        try { $Size = $RestorePoint.ApproxSize } catch { $Size = $null }
        if ($null -eq $Size) { continue }
        try { $When = $RestorePoint.CreationTimeUtc } catch { $When = $null }
        if ($null -eq $Newest -or ($When -is [datetime] -and ($NewestWhen -isnot [datetime] -or $When -gt $NewestWhen))) {
            $Newest     = $Size
            $NewestWhen = $When
        }
    }
    if ($null -eq $Newest) { return [double]0 }
    try { return [double]$Newest } catch { return [double]0 }
}
