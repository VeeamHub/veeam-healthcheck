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
    param([object[]]$RestorePoints)

    $Keys       = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $TotalBytes = [double]0
    $PointCount = 0
    $FileCount  = 0

    # foreach over a plain array: GetStorage() failures propagate to the caller,
    # which decides whether one unreadable point voids the whole total.
    foreach ($RestorePoint in @($RestorePoints)) {
        if ($null -eq $RestorePoint) { continue }
        $PointCount++
        $Storage = $RestorePoint.GetStorage()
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
