# Change fragments

Each PR describes itself in one new file, `changes/unreleased/<issue>-<slug>.md`. Don't add entries to
`ChangeLog.md` or `ISA.md` directly: when every PR adds lines at the same spot in those files, any two open PRs
conflict. Two PRs that add different files never do.

At release time a maintainer folds every fragment into `ChangeLog.md` and `ISA.md` and deletes it (see
[CONTRIBUTING.md](../CONTRIBUTING.md#changelog)).

## Format

Use only the sections you need. A user-visible change needs `## Changelog`; most contributors need nothing else. The
other three belong to the project's `ISA.md` (its acceptance criteria).

```markdown
## Changelog

### Fixed

- Job Info now lists plug-in jobs. ([#241](https://github.com/VeeamHub/veeam-healthcheck/issues/241))

## Criteria

- [x] **ISC-241.1**: Every plug-in job counted in Job Summary is listed in Job Info.

## Test Strategy

| ISC-241.1 | unit | `JobInfoPluginTests.Render_PluginCsvRows_MatchJobSummaryPluginCount` | pass | xUnit |

## Decisions

- **2026-12-20** - Why it was done this way (ISC-241.1).
```

- **File name:** lower-case words joined by hyphens, starting with the issue number when there is one.
- **Changelog groups:** `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`, `Security`. An entry may wrap onto
  indented lines.
- **Criterion ids:** `ISC-<issue>.<n>`, so two PRs never pick the same id.
- **Test Strategy:** rows only, no table header.
- **Links:** full `https://` addresses. A relative link breaks when the entry moves to another file.
- Correcting or ticking a line that is already in `ChangeLog.md` or `ISA.md` is still an edit to that file.

## Commands

```bash
pwsh ./.github/scripts/Invoke-VhcChanges.ps1                 # check that every fragment folds cleanly
pwsh ./.github/scripts/Invoke-VhcChanges.ps1 -Preview        # what [Unreleased] will say
pwsh ./.github/scripts/Invoke-VhcChanges.ps1 -Stamp 3.2.0    # release: fold, stamp, delete the fragments
```

The `PR verification report` check fails a PR into `dev` that adds entries to the shared files directly.
