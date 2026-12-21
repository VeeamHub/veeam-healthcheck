#Requires -Version 7
# VhcChanges.psm1 - per-change fragment files, folded into ChangeLog.md and ISA.md at release time.
#
# Why: every PR used to append at the same four spots (the top of an [Unreleased] group in ChangeLog.md; the end of
# Criteria, Test Strategy and Decisions in ISA.md), so any two open PRs conflicted. A PR now adds one new file under
# changes/unreleased/, and two PRs that add different files cannot conflict. Format: changes/README.md.
#
# Pure text in, text out; Invoke-VhcChanges.ps1 is the CLI.

$ErrorActionPreference = 'Stop'

$script:Groups = @('Added', 'Changed', 'Deprecated', 'Removed', 'Fixed', 'Security')
$script:Sections = @('Changelog', 'Criteria', 'Test Strategy', 'Decisions')
$script:CriterionRx = '^- \[[ xX~]\] \*{0,2}(?<id>ISC-[\w-]+(?:\.[\w-]+)*)'

function Split-VhcLines {
    param([AllowEmptyString()][string]$Text)
    , @($Text -split "`r?`n")
}

function Get-VhcCriterionId {
    param([AllowEmptyString()][string]$Line)
    if ($Line -match $script:CriterionRx) { $Matches.id }
}

function Read-VhcChange {
    # One fragment -> its lines by destination, plus every reason it cannot be folded.
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $change = [pscustomobject]@{
        Name = $Name; Changelog = [ordered]@{}; Criteria = @(); Strategy = @(); Decisions = @(); Problems = @()
    }
    if ($Name -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*\.md$') { $change.Problems += 'file name must be lower-case words joined by hyphens, e.g. 241-plugin-jobs.md' }
    $section = $null; $group = $null; $open = $false; $n = 0
    foreach ($line in (Split-VhcLines $Text)) {
        $n++
        if ($line -match '^\s*$') { continue }
        if ($line -match '^## (.+?)\s*$') {
            $section = $Matches[1]; $group = $null; $open = $false
            if ($section -cnotin $script:Sections) { $change.Problems += "line ${n}: unknown section '## $section' (use $($script:Sections -join ', '))" }
            continue
        }
        if ($section -ceq 'Changelog' -and $line -match '^### (.+?)\s*$') {
            $group = $Matches[1]; $open = $false
            if ($group -cnotin $script:Groups) { $change.Problems += "line ${n}: unknown change group '### $group' (use $($script:Groups -join ', '))" }
            elseif (-not $change.Changelog.Contains($group)) { $change.Changelog[$group] = @() }
            continue
        }
        $bullet = $line -match '^- \S'
        $wrapped = $open -and $line -match '^\s+\S'   # continuation of the bullet above
        switch -CaseSensitive ($section) {
            'Changelog' {
                if ($group -and $change.Changelog.Contains($group) -and ($bullet -or $wrapped)) { $change.Changelog[$group] += $line; $open = $true; break }
                if (-not $group) { $change.Problems += "line ${n}: a changelog entry needs a group heading above it (### Fixed)"; break }
                if ($group -cin $script:Groups) { $change.Problems += "line ${n}: expected '- entry' or its indented continuation" }
            }
            'Criteria' {
                if (Get-VhcCriterionId $line) { $change.Criteria += $line; $open = $true }
                elseif ($wrapped) { $change.Criteria += $line }
                else { $change.Problems += "line ${n}: expected '- [ ] **ISC-<issue>.<n>**: ...'" }
            }
            'Test Strategy' {
                if ($line -match '^\|\s*ISC-.*\|\s*$') { $change.Strategy += $line }
                else { $change.Problems += "line ${n}: expected a '| ISC-... | type | check | threshold | tool |' row, without the table header" }
            }
            'Decisions' {
                if ($bullet -or $wrapped) { $change.Decisions += $line; $open = $true }
                else { $change.Problems += "line ${n}: expected '- **YYYY-MM-DD** - ...'" }
            }
            default { if ($null -eq $section) { $change.Problems += "line ${n}: text before the first '## ' section" } }
        }
    }
    if (-not ($change.Changelog.Count + $change.Criteria.Count + $change.Strategy.Count + $change.Decisions.Count)) { $change.Problems += 'nothing to fold' }
    foreach ($g in @($change.Changelog.Keys)) { if (-not $change.Changelog[$g].Count) { $change.Problems += "'### $g' has no entry" } }
    $change
}

function Read-VhcChanges {
    # Every fragment under changes/unreleased, by leading issue number, then by name.
    param([Parameter(Mandatory)][string]$RepoRoot)
    $dir = Join-Path $RepoRoot 'changes/unreleased'
    if (-not (Test-Path -LiteralPath $dir)) { return }
    Get-ChildItem -LiteralPath $dir -File -Force |
        Sort-Object { if ($_.Name -match '^(\d+)') { [long]$Matches[1] } else { [long]::MaxValue } }, Name |
        ForEach-Object { Read-VhcChange -Name $_.Name -Text ([IO.File]::ReadAllText($_.FullName)) }
}

function Find-VhcSection {
    # Index of a '## ' heading and of the line after its section ends.
    param([string[]]$Lines, [string]$HeadingRx, [string]$What)
    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) { if ($Lines[$i] -match $HeadingRx) { $start = $i; break } }
    if ($start -lt 0) { throw "${What}: section not found" }
    $end = $Lines.Count
    for ($i = $start + 1; $i -lt $Lines.Count; $i++) { if ($Lines[$i] -match '^## |^\[[^\]]+\]:\s') { $end = $i; break } }
    [pscustomobject]@{ Start = $start; End = $end }
}

function Assert-VhcNothingLost {
    # The fold may only add: every line that was there, and every line it was given, is in the result.
    param([string[]]$Before, [string[]]$Added, [string[]]$After, [string]$What)
    $left = @{}
    foreach ($l in $After) { if ($l.Trim()) { $left[$l] = 1 + [int]$left[$l] } }
    foreach ($l in @($Before) + @($Added)) {
        if (-not $l -or -not $l.Trim()) { continue }
        if ([int]$left[$l] -lt 1) { throw "${What}: the fold lost a line: $l" }
        $left[$l]--
    }
}

function Merge-VhcChangelog {
    param([Parameter(Mandatory)][string]$Text, [AllowEmptyCollection()][object[]]$Changes = @())
    $before = Split-VhcLines $Text
    $lines = [System.Collections.Generic.List[string]]::new([string[]]$before)
    $all = @()
    foreach ($g in $script:Groups) {
        $new = @($Changes | ForEach-Object { if ($_.Changelog.Contains($g)) { $_.Changelog[$g] } })
        if (-not $new.Count) { continue }
        $all += $new
        $s = Find-VhcSection -Lines $lines.ToArray() -HeadingRx '^## \[Unreleased\]\s*$' -What 'ChangeLog.md [Unreleased]'
        $at = -1; $insertBefore = $s.End
        for ($i = $s.Start + 1; $i -lt $s.End; $i++) {
            if ($lines[$i] -notmatch '^### (.+?)\s*$') { continue }
            if ($Matches[1] -ceq $g) { $at = $i; break }
            if ($insertBefore -eq $s.End -and $script:Groups.IndexOf($Matches[1]) -gt $script:Groups.IndexOf($g)) { $insertBefore = $i }
        }
        if ($at -ge 0) {
            $at++
            while ($at -lt $s.End -and -not $lines[$at].Trim()) { $at++ }
            $tail = if ($at -ge $s.End -or $lines[$at] -match '^### ') { @('') } else { @() }
            $lines.InsertRange($at, [string[]]($new + $tail))
        } else {
            $lines.InsertRange($insertBefore, [string[]](@("### $g", '') + $new + @('')))
        }
    }
    Assert-VhcNothingLost -Before $before -Added $all -After $lines.ToArray() -What 'ChangeLog.md'
    $lines -join "`n"
}

function Merge-VhcIsa {
    param([Parameter(Mandatory)][string]$Text, [AllowEmptyCollection()][object[]]$Changes = @())
    $before = Split-VhcLines $Text
    $seen = @{}
    foreach ($l in $before) { $id = Get-VhcCriterionId $l; if ($id) { $seen[$id] = 'ISA.md' } }
    foreach ($c in $Changes) {
        foreach ($l in $c.Criteria) {
            $id = Get-VhcCriterionId $l
            if (-not $id) { continue }
            if ($seen.ContainsKey($id)) { throw "$($c.Name): criterion $id is already in $($seen[$id])" }
            $seen[$id] = $c.Name
        }
    }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]$before)
    $all = @()
    foreach ($part in @(
            @{ Heading = '^## Criteria\s*$'; Item = '^\s*- \['; Prop = 'Criteria' }
            @{ Heading = '^## Test Strategy\s*$'; Item = '^\|'; Prop = 'Strategy' }
            @{ Heading = '^## Decisions\s*$'; Item = '^- \*\*\d{4}-\d{2}-\d{2}\*\*'; Prop = 'Decisions' })) {
        $new = @($Changes | ForEach-Object { $_.($part.Prop) })
        if (-not $new.Count) { continue }
        $all += $new
        $s = Find-VhcSection -Lines $lines.ToArray() -HeadingRx $part.Heading -What "ISA.md $($part.Prop)"
        $at = -1
        for ($i = $s.End - 1; $i -gt $s.Start; $i--) { if ($lines[$i] -match $part.Item) { $at = $i + 1; break } }
        if ($at -lt 0) { throw "ISA.md $($part.Prop): no existing entry to add after" }
        while ($at -lt $s.End -and $lines[$at] -match '^\s+\S') { $at++ }   # past the last entry's wrapped lines
        $lines.InsertRange($at, [string[]]$new)
    }
    Assert-VhcNothingLost -Before $before -Added $all -After $lines.ToArray() -What 'ISA.md'
    $lines -join "`n"
}

function Set-VhcChangelogStamp {
    # [Unreleased] -> [x.y.z] - date, with a fresh empty [Unreleased] above it.
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$Date)
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "version must be x.y.z, got '$Version'" }
    if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { throw "date must be YYYY-MM-DD, got '$Date'" }
    $lines = Split-VhcLines $Text
    if ($lines -match "^## \[$([regex]::Escape($Version))\]") { throw "ChangeLog.md already has a [$Version] section" }
    $s = Find-VhcSection -Lines $lines -HeadingRx '^## \[Unreleased\]\s*$' -What 'ChangeLog.md [Unreleased]'
    if (-not (@($lines[$s.Start..($s.End - 1)]) -match '^- ')) { throw '[Unreleased] has no entries to release' }
    $out = [System.Collections.Generic.List[string]]::new([string[]]$lines)
    $out.InsertRange($s.Start + 1, [string[]]@('', "## [$Version] - $Date"))
    $out -join "`n"
}

function Measure-VhcAppend {
    # How many entries sit at each shared spot; a PR that raises one of these recreates the conflict.
    param([AllowNull()][AllowEmptyString()][string]$Changelog, [AllowNull()][AllowEmptyString()][string]$Isa)
    $count = {
        param($text, $heading, $item)
        $in = $false; $n = 0
        foreach ($l in (Split-VhcLines "$text")) {
            if ($l -match '^## ') { $in = $l -match $heading; continue }
            if ($in -and $l -match $item) { $n++ }
        }
        $n
    }
    [ordered]@{
        'ChangeLog.md [Unreleased] entries' = & $count $Changelog '^## \[Unreleased\]\s*$' '^- '
        'ISA.md criteria'                   = & $count $Isa '^## Criteria\s*$' '^\s*- \['
        'ISA.md Test Strategy rows'         = & $count $Isa '^## Test Strategy\s*$' '^\|'
        'ISA.md Decisions'                  = & $count $Isa '^## Decisions\s*$' '^- '
    }
}

Export-ModuleMember -Function Read-VhcChange, Read-VhcChanges, Merge-VhcChangelog, Merge-VhcIsa, Set-VhcChangelogStamp, Measure-VhcAppend
