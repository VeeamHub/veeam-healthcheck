## Criteria

- [x] **ISC-CHG.1**: Two branches off `dev` that each add a changelog entry, criteria, Test Strategy rows and a decision merge in either order with no conflict, and a release fold carries every line of both. — evidence: Pester `VhcChanges.Tests.ps1`, with a control case where direct appends conflict (2026-12-21)
- [x] **ISC-CHG.2**: A PR into `dev` that adds an entry to `ChangeLog.md` `[Unreleased]`, or a criterion, Test Strategy row or decision to `ISA.md`, fails its `PR verification report` check with a message naming `changes/unreleased/`. — evidence: Pester `VhcChanges.Tests.ps1` "the PR check (-Against)" (2026-12-21)
- [x] **ISC-CHG.3**: **Anti:** Folding never drops or rewrites a line that was in `ChangeLog.md`, `ISA.md` or a fragment, and refuses a criterion id that is already taken. — evidence: `Assert-VhcNothingLost` runs on every fold; Pester "folding" (2026-12-21)

## Test Strategy

| ISC-CHG.1 | unit | Pester `VhcChanges.Tests.ps1` "two PRs merge in any order" (real `git merge` on this repo's files) | 0 failed | Pester |
| ISC-CHG.2 | unit | Pester `VhcChanges.Tests.ps1` "the PR check (-Against)" | 0 failed | Pester |
| ISC-CHG.3 | unit | Pester `VhcChanges.Tests.ps1` "folding" and "fragment format" | 0 failed | Pester |

## Decisions

- **2026-12-21** — **Each PR adds its own change file; ChangeLog.md and ISA.md are folded at release (ISC-CHG.1..ISC-CHG.3).** #337 to #340 shared no code but conflicted with each other, because each appended at the same four spots: the top of a changelog group and the ends of Criteria, Test Strategy and Decisions. Separate files cannot conflict. `.gitattributes` `merge=union` was rejected: GitHub is widely reported to ignore it for PR merges, and it can duplicate or interleave lines. Until a release folds them, new criteria are read from `changes/unreleased/` as well as this file.
