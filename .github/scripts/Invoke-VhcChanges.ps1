#Requires -Version 7
<#
.SYNOPSIS
    Checks the change fragments in changes/unreleased, or folds them into ChangeLog.md and ISA.md for a release.
.DESCRIPTION
    Format and rules: changes/README.md.

    Check (default)         every fragment parses and folds cleanly. Writes nothing.
    -Against <ref>          also fails when ChangeLog.md or ISA.md gained entries since <ref> without a fold.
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
    $was = Measure-VhcAppend -Changelog (& $readAt 'ChangeLog.md') -Isa (& $readAt 'ISA.md')
    $now = Measure-VhcAppend -Changelog $changelog -Isa $isa
    # A fold moves entries out of fragments, so it removes the files it folded.
    $folded = @(git -C $RepoRoot diff --no-renames --name-only --diff-filter=D $Against -- changes/unreleased).Count -gt 0
    if (-not $folded) {
        foreach ($k in $now.Keys) {
            if ($now[$k] -gt $was[$k]) { $problems += "$k grew from $($was[$k]) to $($now[$k]). Put new entries in changes/unreleased/<issue>-<slug>.md instead (changes/README.md), so PRs do not conflict." }
        }
    }
}

if ($problems.Count) {
    foreach ($p in $problems) { Write-Host $(if ($env:GITHUB_ACTIONS) { "::error title=Change fragments::$p" } else { "FAIL  $p" }) }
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
        [IO.File]::WriteAllText($clPath, $stamped)
        [IO.File]::WriteAllText($isaPath, $newIsa)
        foreach ($c in $changes) { Remove-Item -LiteralPath (Join-Path $RepoRoot "changes/unreleased/$($c.Name)") }
        Write-Host "Folded $($changes.Count) change(s) and stamped [$Stamp] - $Date. Review the diff, then commit it on dev."
    }
    default { Write-Host "OK  $($changes.Count) change fragment(s) fold cleanly" }
}
exit 0
