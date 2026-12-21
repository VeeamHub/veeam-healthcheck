## Changelog

### Fixed

- Job Info now lists plug-in jobs by type, including their target repository and enabled state, so its plug-in count matches Job Summary. ([#241](https://github.com/VeeamHub/veeam-healthcheck/issues/241))

## Criteria

- [x] **ISC-241.1**: Every plugin job counted in Job Summary is listed in the Job Info table. — evidence: xUnit JobInfoPluginTests 8/8, 7 fail on dev; Windows suite 2158/0 (2026-12-20)
- [x] **ISC-241.2**: Plugin rows are read by column name, so both the real Veeam 13.2 `_pluginjobs.csv` header (`Id,Name,Type,LastRun,LastResult,LastState,NextRun,TargetRepositoryId,Description,IsEnabled`) and the golden header render the same jobs. — evidence: xUnit JobInfoPluginTests 8/8, 7 fail on dev; Windows suite 2158/0 (2026-12-20)
- [x] **ISC-241.3**: A scrubbed report shows no plugin job name, repository name or description. — evidence: xUnit JobInfoPluginTests 8/8, 7 fail on dev; Windows suite 2158/0 (2026-12-20)
- [x] **ISC-241.4**: **Anti:** A CSV folder without `_pluginjobs.csv` renders no plugin section and no error. — evidence: xUnit JobInfoPluginTests 8/8, 7 fail on dev; Windows suite 2158/0 (2026-12-20)

## Test Strategy

| ISC-241.1 | unit | `JobInfoPluginTests.Render_PluginCsvRows_MatchJobSummaryPluginCount` (both headers); 7 of 8 fail on `origin/dev` | pass | xUnit |
| ISC-241.2 | unit | `JobInfoPluginTests.Render_PluginCsvHeaders_ShowsJobFieldsGroupedByType`, `Render_GoldenPluginRows_GroupsJobsSharingAType` | pass | xUnit |
| ISC-241.3 | unit | `JobInfoPluginTests.Render_ScrubbedPluginCsv_AnonymizesNamesRepositoriesAndDescription` | pass | xUnit |
| ISC-241.4 | unit | `JobInfoPluginTests.Render_MissingPluginCsv_SkipsPluginSections` | pass | xUnit |

## Decisions

- **2026-12-20** — **Plugin jobs are listed in Job Info (ISC-241.1..ISC-241.4).** Job Summary read `_pluginjobs.csv` and Job Info never did. The golden `_pluginjobs.csv` header was hand-written; the real one, read from `Get-VBRPluginJob`'s type on a Windows lab host (VBR 13.2.0.193), is `Id,Name,Type,LastRun,LastResult,LastState,NextRun,TargetRepositoryId,Description,IsEnabled`, so the reader goes by column name and the goldens stay as they are. The golden VBR report gains one Plugin PluginBackup Jobs section on purpose (ISC-40 does not hold across this branch). Items 2 and 3 of the issue (session JobId map, per-type collection log) are left for a follow-up.
