#Requires -Version 7
# Pester tests for the change fragments (changes/README.md). The merge tests run real `git merge` on throwaway
# clones of this repo's own ChangeLog.md and ISA.md, so they prove the property the fragments exist for.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'VhcChanges.psm1') -Force
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:Cli = Join-Path $PSScriptRoot 'Invoke-VhcChanges.ps1'
    $script:RealChangelog = [IO.File]::ReadAllText((Join-Path $script:Root 'ChangeLog.md')) -replace "`r`n", "`n"
    $script:RealIsa = [IO.File]::ReadAllText((Join-Path $script:Root 'ISA.md')) -replace "`r`n", "`n"

    function New-Fragment {
        param([int]$Issue, [string]$Group = 'Fixed')
        @"
## Changelog

### $Group

- Entry for $Issue
  wrapped line of $Issue. ([#$Issue](https://example.test/$Issue))

## Criteria

- [x] **ISC-$Issue.1**: Criterion of $Issue.

## Test Strategy

| ISC-$Issue.1 | unit | ``Test$Issue`` | pass | Pester |

## Decisions

- **2026-01-01** - Decision of $Issue (ISC-$Issue.1).
"@ -replace "`r`n", "`n"
    }

    function Invoke-TestGit {
        param([string]$Repo, [string[]]$GitArgs)
        $out = git -C $Repo -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.autocrlf=false @GitArgs 2>&1
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out -join "`n") }
    }

    function New-ChangeRepo {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vhcchg-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $path 'changes/unreleased') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $path 'ChangeLog.md'), $script:RealChangelog)
        [IO.File]::WriteAllText((Join-Path $path 'ISA.md'), $script:RealIsa)
        Invoke-TestGit $path @('init', '-q', '-b', 'dev') | Out-Null
        Invoke-TestGit $path @('add', '-A') | Out-Null
        Invoke-TestGit $path @('commit', '-qm', 'base') | Out-Null
        $path
    }

    function Add-Branch {
        # A branch off dev that changes files, as a PR would.
        param([string]$Repo, [string]$Name, [hashtable]$Files)
        Invoke-TestGit $Repo @('checkout', '-q', '-b', $Name, 'dev') | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $Repo 'changes/unreleased') -Force | Out-Null   # git drops the empty folder on checkout
        foreach ($f in $Files.Keys) { [IO.File]::WriteAllText((Join-Path $Repo $f), $Files[$f]) }
        Invoke-TestGit $Repo @('add', '-A') | Out-Null
        Invoke-TestGit $Repo @('commit', '-qm', $Name) | Out-Null
        Invoke-TestGit $Repo @('checkout', '-q', 'dev') | Out-Null
    }

    function Invoke-Cli {
        param([string]$Repo, [string[]]$CliArgs = @())
        $out = pwsh -NoProfile -File $script:Cli -RepoRoot $Repo @CliArgs 2>&1
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out -join "`n") }
    }
}

Describe 'two PRs merge in any order' {
    BeforeEach { $script:Repo = New-ChangeRepo }
    AfterEach { Remove-Item -LiteralPath $script:Repo -Recurse -Force -ErrorAction SilentlyContinue }

    It 'control: appending to the shared files directly conflicts' {
        foreach ($n in 901, 902) {
            $one = Read-VhcChange -Name "$n-x.md" -Text (New-Fragment $n)
            Add-Branch $script:Repo "pr-$n" @{
                'ChangeLog.md' = Merge-VhcChangelog -Text $script:RealChangelog -Changes @($one)
                'ISA.md'       = Merge-VhcIsa -Text $script:RealIsa -Changes @($one)
            }
        }
        (Invoke-TestGit $script:Repo @('merge', '-q', '--no-ff', '-m', 'm', 'pr-901')).Code | Should -Be 0
        $second = Invoke-TestGit $script:Repo @('merge', '--no-ff', '-m', 'm', 'pr-902')
        $second.Code | Should -Not -Be 0
        $second.Text | Should -Match 'CONFLICT.*ChangeLog\.md'
        $second.Text | Should -Match 'CONFLICT.*ISA\.md'
    }

    It 'fragments merge cleanly (<First> then <Second>) and both fold into the release' -ForEach @(
        @{ First = 901; Second = 902 }
        @{ First = 902; Second = 901 }
    ) {
        foreach ($n in 901, 902) { Add-Branch $script:Repo "pr-$n" @{ "changes/unreleased/$n-x.md" = New-Fragment $n } }
        foreach ($n in $First, $Second) {
            $m = Invoke-TestGit $script:Repo @('merge', '--no-ff', '-m', 'm', "pr-$n")
            $m.Code | Should -Be 0 -Because $m.Text
        }
        $r = Invoke-Cli $script:Repo @('-Stamp', '9.9.9', '-Date', '2026-01-02')
        $r.Code | Should -Be 0 -Because $r.Text
        $cl = [IO.File]::ReadAllText((Join-Path $script:Repo 'ChangeLog.md'))
        $isa = [IO.File]::ReadAllText((Join-Path $script:Repo 'ISA.md'))
        foreach ($n in 901, 902) {
            $cl | Should -Match "- Entry for $n\n  wrapped line of $n\."
            $isa | Should -Match "(?m)^- \[x\] \*\*ISC-$n\.1\*\*"
            $isa | Should -Match "(?m)^\| ISC-$n\.1 \|"
            $isa | Should -Match "(?m)^- \*\*2026-01-01\*\* - Decision of $n "
        }
        $cl | Should -Match '## \[Unreleased\]\n\n## \[9\.9\.9\] - 2026-01-02\n'
        @(Get-ChildItem (Join-Path $script:Repo 'changes/unreleased')).Count | Should -Be 0
    }
}

Describe 'folding' {
    It 'adds to an existing group, and creates a missing group in Keep a Changelog order' {
        $text = "# Changelog`n`n## [Unreleased]`n`n### Added`n`n- old`n`n### Fixed`n`n- old fix`n`n## [1.0.0] - 2025-01-01`n`n### Fixed`n`n- x`n"
        $c = @((Read-VhcChange -Name '1-a.md' -Text "## Changelog`n### Fixed`n- new fix"), (Read-VhcChange -Name '2-b.md' -Text "## Changelog`n### Removed`n- gone"))
        Merge-VhcChangelog -Text $text -Changes $c | Should -BeExactly "# Changelog`n`n## [Unreleased]`n`n### Added`n`n- old`n`n### Removed`n`n- gone`n`n### Fixed`n`n- new fix`n- old fix`n`n## [1.0.0] - 2025-01-01`n`n### Fixed`n`n- x`n"
    }
    It 'fills an empty [Unreleased]' {
        $c = @(Read-VhcChange -Name '1-a.md' -Text "## Changelog`n### Added`n- a")
        Merge-VhcChangelog -Text "## [Unreleased]`n`n## [1.0.0] - 2025-01-01`n" -Changes $c | Should -BeExactly "## [Unreleased]`n`n### Added`n`n- a`n`n## [1.0.0] - 2025-01-01`n"
    }
    It 'refuses a criterion id that ISA.md or another fragment already has' {
        $c = Read-VhcChange -Name '1-a.md' -Text "## Criteria`n- [ ] **ISC-1**: again"
        { Merge-VhcIsa -Text $script:RealIsa -Changes @($c) } | Should -Throw '*ISC-1 is already in ISA.md*'
        $d = Read-VhcChange -Name '2-a.md' -Text "## Criteria`n- [ ] **ISC-9001.1**: a"
        $e = Read-VhcChange -Name '2-b.md' -Text "## Criteria`n- [ ] **ISC-9001.1**: b"
        { Merge-VhcIsa -Text $script:RealIsa -Changes @($d, $e) } | Should -Throw '*already in 2-a.md*'
    }
    It 'refuses to stamp a version twice or an empty release' {
        { Set-VhcChangelogStamp -Text "## [Unreleased]`n`n- a`n`n## [1.0.0] - 2025-01-01`n" -Version '1.0.0' -Date '2026-01-01' } | Should -Throw '*already has*'
        { Set-VhcChangelogStamp -Text "## [Unreleased]`n`n## [1.0.0] - 2025-01-01`n" -Version '1.1.0' -Date '2026-01-01' } | Should -Throw '*no entries*'
    }
}

Describe 'fragment format' {
    It 'rejects <Case>' -ForEach @(
        @{ Case = 'an unknown section'; Name = '1-a.md'; Text = "## Notes`n- a"; Want = "*unknown section '## Notes'*" }
        @{ Case = 'an unknown changelog group'; Name = '1-a.md'; Text = "## Changelog`n### Bugs`n- a"; Want = "*unknown change group '### Bugs'*" }
        @{ Case = 'an entry with no group'; Name = '1-a.md'; Text = "## Changelog`n- a"; Want = '*needs a group heading*' }
        @{ Case = 'a group with no entry'; Name = '1-a.md'; Text = "## Changelog`n### Fixed"; Want = '*has no entry*' }
        @{ Case = 'text outside a section'; Name = '1-a.md'; Text = "hello`n## Changelog`n### Fixed`n- a"; Want = '*before the first*' }
        @{ Case = 'a criterion without an id'; Name = '1-a.md'; Text = "## Criteria`n- [ ] works"; Want = '*expected*ISC-*' }
        @{ Case = 'an empty file'; Name = '1-a.md'; Text = ''; Want = '*nothing to fold*' }
        @{ Case = 'a bad file name'; Name = 'My Change.md'; Text = "## Changelog`n### Fixed`n- a"; Want = '*file name*' }
    ) {
        (Read-VhcChange -Name $Name -Text $Text).Problems -join "`n" | Should -BeLike $Want
    }
    It 'every fragment in this repo folds cleanly' {
        $r = Invoke-Cli $script:Root
        $r.Code | Should -Be 0 -Because $r.Text
    }
}

Describe 'the PR check (-Against)' {
    BeforeEach { $script:Repo = New-ChangeRepo }
    AfterEach { Remove-Item -LiteralPath $script:Repo -Recurse -Force -ErrorAction SilentlyContinue }

    It 'fails a direct append to <File>' -ForEach @(@{ File = 'ChangeLog.md' }, @{ File = 'ISA.md' }) {
        $one = Read-VhcChange -Name '901-x.md' -Text (New-Fragment 901)
        $text = if ($File -eq 'ISA.md') { Merge-VhcIsa -Text $script:RealIsa -Changes @($one) } else { Merge-VhcChangelog -Text $script:RealChangelog -Changes @($one) }
        [IO.File]::WriteAllText((Join-Path $script:Repo $File), $text)
        $r = Invoke-Cli $script:Repo @('-Against', 'HEAD')
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'changes/unreleased'
    }
    It 'passes a new fragment, a ticked criterion and a release fold' {
        [IO.File]::WriteAllText((Join-Path $script:Repo 'changes/unreleased/901-x.md'), (New-Fragment 901))
        [IO.File]::WriteAllText((Join-Path $script:Repo 'ISA.md'), $script:RealIsa.Replace('- [ ] **ISC-1**', '- [x] **ISC-1**'))
        (Invoke-Cli $script:Repo @('-Against', 'HEAD')).Code | Should -Be 0
        Invoke-TestGit $script:Repo @('add', '-A') | Out-Null
        Invoke-TestGit $script:Repo @('commit', '-qm', 'pr') | Out-Null
        (Invoke-Cli $script:Repo @('-Stamp', '9.9.9')).Code | Should -Be 0
        $r = Invoke-Cli $script:Repo @('-Against', 'HEAD')
        $r.Code | Should -Be 0 -Because $r.Text
    }
}
