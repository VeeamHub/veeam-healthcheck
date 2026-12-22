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
$script:DecisionRx = '^- \*\*\d{4}-\d{2}-\d{2}\*\*'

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
    $section = $null; $group = $null; $open = $false; $blank = $false; $n = 0; $empty = @{}
    foreach ($line in (Split-VhcLines $Text)) {
        $n++
        if ($line -match '^\s*$') { $blank = $true; continue }
        $gap = if ($blank) { @('') } else { @() }   # a blank line inside an entry separates its paragraphs
        $blank = $false
        if (($line -replace '`[^`]*`') -match '\]\((?!https?://|mailto:)[^)]*\)') { $change.Problems += "line ${n}: use a full https:// link; a relative one breaks when the entry moves to another file" }
        if ($line -match '^## (.+?)\s*$') {
            $section = $Matches[1]; $group = $null; $open = $false
            $empty[$section] = $true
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
        if ($section) { $empty.Remove($section) }
        switch -CaseSensitive ($section) {
            'Changelog' {
                if ($group -and $change.Changelog.Contains($group) -and ($bullet -or $wrapped)) { $change.Changelog[$group] += @(if ($wrapped) { $gap }) + $line; $open = $true; break }
                if (-not $group) { $change.Problems += "line ${n}: a changelog entry needs a group heading above it (### Fixed)"; break }
                if ($group -cin $script:Groups) { $change.Problems += "line ${n}: expected '- entry' or its indented continuation" }
            }
            'Criteria' {
                if ($line -match ($script:CriterionRx + '\*{0,2}:\s*\S')) { $change.Criteria += $line; $open = $true }
                elseif ($wrapped) { $change.Criteria += @($gap) + $line }
                else { $change.Problems += "line ${n}: expected '- [ ] **ISC-<issue>.<n>**: ...'" }
            }
            'Test Strategy' {
                if ($line -match '^\|\s*ISC-[^|]*[^|\s]\s*(\|[^|]*[^|\s][^|]*){4,}\|\s*$') { $change.Strategy += $line }
                else { $change.Problems += "line ${n}: expected a '| ISC-... | type | check | threshold | tool |' row, without the table header" }
            }
            'Decisions' {
                if ($line -match ($script:DecisionRx + '\s*\S')) { $change.Decisions += $line; $open = $true }
                elseif ($wrapped) { $change.Decisions += @($gap) + $line }
                else { $change.Problems += "line ${n}: expected '- **YYYY-MM-DD** - ...'" }
            }
            default { if ($null -eq $section) { $change.Problems += "line ${n}: text before the first '## ' section" } }
        }
    }
    if (-not ($change.Changelog.Count + $change.Criteria.Count + $change.Strategy.Count + $change.Decisions.Count)) { $change.Problems += 'nothing to fold' }
    foreach ($s in $empty.Keys) { $change.Problems += "'## $s' has no entry" }
    foreach ($g in @($change.Changelog.Keys)) { if (-not $change.Changelog[$g].Count) { $change.Problems += "'### $g' has no entry" } }
    $change
}

function Read-VhcChanges {
    # Every fragment under changes/unreleased, by leading issue number, then by name.
    param([Parameter(Mandatory)][string]$RepoRoot)
    $dir = Join-Path $RepoRoot 'changes/unreleased'
    if (-not (Test-Path -LiteralPath $dir)) { return }
    foreach ($sub in (Get-ChildItem -LiteralPath $dir -Directory -Force)) {
        $c = Read-VhcChange -Name "$($sub.Name)/" -Text ''
        $c.Problems = @('fragments go directly in changes/unreleased, not in a subfolder')
        $c
    }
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
    # The fold may only add: the old lines are all still there in the same order, and so is every line it was given.
    param([string[]]$Before, [string[]]$Added, [string[]]$After, [string]$What)
    $i = 0
    foreach ($l in $After) { if ($i -lt $Before.Count -and $l -ceq $Before[$i]) { $i++ } }
    if ($i -lt $Before.Count) { throw "${What}: the fold lost or moved a line: $($Before[$i])" }
    $left = [System.Collections.Generic.List[string]]::new([string[]]$After)   # one copy used up per line, so a lost duplicate shows
    foreach ($l in @($Before) + @($Added)) { if ($l.Trim() -and -not $left.Remove($l)) { throw "${What}: the fold lost a line: $l" } }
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
            @{ Heading = '^## Criteria\s*$'; Item = '^- \['; Prop = 'Criteria' }
            @{ Heading = '^## Test Strategy\s*$'; Item = '^\|'; Prop = 'Strategy' }
            @{ Heading = '^## Decisions\s*$'; Item = $script:DecisionRx; Prop = 'Decisions' })) {
        $new = @($Changes | ForEach-Object { $_.($part.Prop) })
        if (-not $new.Count) { continue }
        $all += $new
        $s = Find-VhcSection -Lines $lines.ToArray() -HeadingRx $part.Heading -What "ISA.md $($part.Prop)"
        $at = -1
        for ($i = $s.End - 1; $i -gt $s.Start; $i--) { if ($lines[$i] -match $part.Item) { $at = $i + 1; break } }
        if ($at -lt 0) { throw "ISA.md $($part.Prop): no existing entry to add after" }
        for ($i = $at; $i -lt $s.End -and $lines[$i] -match '^(\s+\S|\s*$)'; $i++) { if ($lines[$i].Trim()) { $at = $i + 1 } }   # past the last entry's own lines and paragraphs
        $lines.InsertRange($at, [string[]]$new)
    }
    Assert-VhcNothingLost -Before $before -Added $all -After $lines.ToArray() -What 'ISA.md'
    $lines -join "`n"
}

function Set-VhcChangelogStamp {
    # [Unreleased] -> [x.y.z] - date, with a fresh empty [Unreleased] above it.
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$Date)
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "version must be x.y.z, got '$Version'" }
    $parsed = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Date, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)) { throw "date must be YYYY-MM-DD, got '$Date'" }
    $lines = Split-VhcLines $Text
    if ($lines -match "^## \[$([regex]::Escape($Version))\]") { throw "ChangeLog.md already has a [$Version] section" }
    $s = Find-VhcSection -Lines $lines -HeadingRx '^## \[Unreleased\]\s*$' -What 'ChangeLog.md [Unreleased]'
    $out = [System.Collections.Generic.List[string]]::new([string[]]$lines)
    $out.InsertRange($s.Start + 1, [string[]](@('', "## [$Version] - $Date") + @(if (-not (@($lines[$s.Start..($s.End - 1)]) -match '^[-*+] ')) { '', 'No user-visible changes.' })))
    $out -join "`n"
}

function Get-VhcEntries {
    # The top-level entries of one section, each with its own indented lines, as single-spaced text.
    param([AllowNull()][AllowEmptyString()][string]$Text, [string]$HeadingRx, [string]$ItemRx)
    $in = $false; $entries = [System.Collections.Generic.List[string]]::new()
    foreach ($l in (Split-VhcLines "$Text")) {
        if ($l -match '^## ') { $in = $l -match $HeadingRx; continue }
        if (-not $in) { continue }
        if ($l -match $ItemRx) { $entries.Add(($l -replace '\s+', ' ').Trim()) }
        elseif ($entries.Count -and $l -match '^\s+\S') { $entries[$entries.Count - 1] += ' ' + ($l -replace '\s+', ' ').Trim() }
    }
    $entries.ToArray()
}

function Get-VhcOverlap {
    # Share of entry B's words that entry A also has: a corrected entry keeps at least half its words.
    param([string]$A, [string]$B)
    $x = [System.Collections.Generic.HashSet[string]]::new([string[]](($A -replace '^[-*+|]\s+').ToLowerInvariant() -split ' '))
    $y = [System.Collections.Generic.HashSet[string]]::new([string[]](($B -replace '^[-*+|]\s+').ToLowerInvariant() -split ' '))
    $x.IntersectWith($y)
    $x.Count / [Math]::Max(1, $y.Count)
}

function Get-VhcDirectAppends {
    # Entries the shared files gained since the base that are neither a correction of an entry that was there nor
    # text folded from a fragment this change deletes ($Folded: the deleted fragments' text).
    param([AllowNull()][AllowEmptyString()][string]$BaseChangelog, [AllowNull()][AllowEmptyString()][string]$BaseIsa,
        [AllowNull()][AllowEmptyString()][string]$Changelog, [AllowNull()][AllowEmptyString()][string]$Isa,
        [AllowEmptyCollection()][string[]]$Folded = @())
    foreach ($spot in @(
            @{ Name = 'ChangeLog.md [Unreleased]'; Rx = '^## \[Unreleased\]\s*$'; From = '^## Changelog\s*$'; Item = '^[-*+]\s+\S'; Was = $BaseChangelog; Now = $Changelog }
            @{ Name = 'ISA.md Criteria'; Rx = '^## Criteria\s*$'; From = '^## Criteria\s*$'; Item = '^[-*+]\s+\S'; Was = $BaseIsa; Now = $Isa }
            @{ Name = 'ISA.md Test Strategy'; Rx = '^## Test Strategy\s*$'; From = '^## Test Strategy\s*$'; Item = '^\|'; Was = $BaseIsa; Now = $Isa }
            @{ Name = 'ISA.md Decisions'; Rx = '^## Decisions\s*$'; From = '^## Decisions\s*$'; Item = '^[-*+]\s+\S'; Was = $BaseIsa; Now = $Isa })) {
        $was = @(Get-VhcEntries $spot.Was $spot.Rx $spot.Item)
        $now = @(Get-VhcEntries $spot.Now $spot.Rx $spot.Item)
        $fold = @($Folded | ForEach-Object { Get-VhcEntries $_ $spot.From $spot.Item })
        # Each old or folded entry accounts for one entry now, so a second copy counts as new.
        $gone = [System.Collections.Generic.List[string]]::new([string[]]$was)
        $new = @($now | Where-Object { -not $gone.Remove($_) })
        $owed = [System.Collections.Generic.List[string]]::new([string[]]$fold)
        $new = @($new | Where-Object { -not $owed.Remove($_) })
        foreach ($entry in $new) {
            # A correction replaces one entry that left: the same criterion id, or mostly the same words.
            $id = Get-VhcCriterionId $entry
            $match = $gone | Where-Object { if ($id) { (Get-VhcCriterionId $_) -ceq $id } else { (Get-VhcOverlap $_ $entry) -ge 0.5 } } | Select-Object -First 1
            if ($match) { [void]$gone.Remove($match); continue }
            [pscustomobject]@{ Where = $spot.Name; Entry = $entry }
        }
    }
}

Export-ModuleMember -Function Read-VhcChange, Read-VhcChanges, Merge-VhcChangelog, Merge-VhcIsa, Set-VhcChangelogStamp, Get-VhcDirectAppends
