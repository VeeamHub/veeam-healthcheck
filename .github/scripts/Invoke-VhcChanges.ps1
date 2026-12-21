#Requires -Version 7
<#
.SYNOPSIS
    Checks the change fragments in changes/unreleased, or folds them into ChangeLog.md and ISA.md for a release.
.DESCRIPTION
    Format and rules: changes/README.md.

    Check (default)         every fragment parses and folds cleanly. Writes nothing.
    -Against <ref>          also fails when ChangeLog.md or ISA.md gained entries since <ref> that no deleted fragment held.
    -Preview                prints the [Unreleased] section as it would read after a fold. Writes nothing.
    -Stamp x.y.z            folds, renames [Unreleased] to [x.y.z] - <date>, and deletes the folded fragments.
.EXAMPLE
    pwsh ./.github/scripts/Invoke-VhcChanges.ps1 -Stamp 3.2.0
#>
[CmdletBinding(DefaultParameterSetName = 'Check')]
param(
    [Parameter(ParameterSetName = 'Check')][string]$Against,
    [Parameter(ParameterSetName = 'Preview', Mandatory)][switch]$Preview,
    [Parameter(ParameterSetName = 'Stamp', Mandatory)][string]$Stamp,
    [Parameter(ParameterSetName = 'Stamp')][string]$Date = [DateTime]::UtcNow.ToString('yyyy-MM-dd'),
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'VhcChanges.psm1') -Force

$clPath = Join-Path $RepoRoot 'ChangeLog.md'
$isaPath = Join-Path $RepoRoot 'ISA.md'
$changes = @(Read-VhcChanges -RepoRoot $RepoRoot)
$problems = @($changes | ForEach-Object { $c = $_; $c.Problems | ForEach-Object { "changes/unreleased/$($c.Name): $_" } })

$changelog = [IO.File]::ReadAllText($clPath)
$isa = [IO.File]::ReadAllText($isaPath)
if (-not $problems.Count) {
    try {
        $newChangelog = Merge-VhcChangelog -Text $changelog -Changes $changes
        $newIsa = Merge-VhcIsa -Text $isa -Changes $changes
    } catch { $problems += $_.Exception.Message }
}

if ($Against) {
    git -C $RepoRoot rev-parse --verify --quiet "$Against^{commit}" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "cannot read '$Against'" }
    $readAt = { param($p) (@(git -C $RepoRoot show "${Against}:$p" 2>$null) -join "`n") }
    # A release fold moves entries out of the fragments it deletes, so only their own text may arrive this way.
    $folded = @(git -C $RepoRoot -c core.quotePath=false diff --no-renames --name-only --diff-filter=D $Against -- changes/unreleased | ForEach-Object { & $readAt $_ })
    $direct = @(Get-VhcDirectAppends -BaseChangelog (& $readAt 'ChangeLog.md') -BaseIsa (& $readAt 'ISA.md') -Changelog $changelog -Isa $isa -Folded $folded)
    # A fold moves everything or nothing: once one line of a deleted fragment arrived, a line that did not is lost.
    $before = "$(& $readAt 'ChangeLog.md')`n$(& $readAt 'ISA.md')" -split "`n"
    $after = "$changelog`n$isa" -split "`r?`n"
    $moved = @($folded | ForEach-Object { $_ -split "`r?`n" } | Where-Object { $_.Trim() -and $_ -notmatch '^##' -and $before -cnotcontains $_ })
    $lost = @($moved | Where-Object { $after -cnotcontains $_ })
    if ($lost.Count -and $lost.Count -lt $moved.Count) { $lost | ForEach-Object { $problems += "a deleted fragment's line is in neither ChangeLog.md nor ISA.md: $_" } }
    foreach ($d in $direct) {
        $short = if ($d.Entry.Length -gt 90) { $d.Entry.Substring(0, 90) + '...' } else { $d.Entry }
        $problems += "$($d.Where) has a new entry: $short Put it in changes/unreleased/<issue>-<slug>.md instead (changes/README.md), so PRs do not conflict."
    }
}

if ($problems.Count) {
    foreach ($p in $problems) {
        # File names and entries come from the PR: escaped, so they cannot start a workflow command of their own.
        $line = $p -replace '%', '%25' -replace "`r", '%0D' -replace "`n", '%0A'
        Write-Host $(if ($env:GITHUB_ACTIONS) { "::error title=Change fragments::$line" } else { "FAIL  $line" })
    }
    exit 1
}

switch ($PSCmdlet.ParameterSetName) {
    'Preview' {
        $in = $false
        foreach ($l in ($newChangelog -split "`n")) {
            if ($l -match '^## ') { if ($in) { break }; $in = $l -match '^## \[Unreleased\]' }
            if ($in) { $l }
        }
    }
    'Stamp' {
        $stamped = Set-VhcChangelogStamp -Text $newChangelog -Version $Stamp -Date $Date
        # Keep each file's own line endings.
        [IO.File]::WriteAllText($clPath, $(if ($changelog.Contains("`r`n")) { $stamped -replace "`n", "`r`n" } else { $stamped }))
        [IO.File]::WriteAllText($isaPath, $(if ($isa.Contains("`r`n")) { $newIsa -replace "`n", "`r`n" } else { $newIsa }))
        foreach ($c in $changes) { Remove-Item -LiteralPath (Join-Path $RepoRoot "changes/unreleased/$($c.Name)") }
        Write-Host "Folded $($changes.Count) change(s) and stamped [$Stamp] - $Date. Review the diff, then commit it on dev."
    }
    default { Write-Host "OK  $($changes.Count) change fragment(s) fold cleanly" }
}
exit 0
