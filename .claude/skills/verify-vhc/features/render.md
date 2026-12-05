# Report render (browser smoke)

A reader opens the generated HTML report in a browser. `import-report` proves the HTML *contains* the right strings; `render` proves the page actually works when loaded: scripts run, the sidebar links land on their sections, each section header collapses and expands, and the core sections are not empty.

## Sub-features

- `render-console` fails on any `console.error`, uncaught page error or failed sub-request.
- `render-nav` clicks every `a[href^="#"]`; the target element must exist and be visible afterwards.
- `render-toggle` clicks every `.section-header[onclick*="toggleSection"]`; the card's `open` state **and** the body's visibility must flip, and a second click must restore them.
- `render-core` requires the six core VBR sections to exist with at least one body row (a table data row, or a status tile for Security Summary): `license`, `vbrserver`, `secsummary`, `proxies`, `repos`, `jobsummary`. With `--profile vb365` it requires the six core VB365 sections instead: `global`, `protstat`, `repos`, `orgs`, `jobs`, `jobsessions`.
- `render-screenshot` saves a full-page PNG per report.

## How to get to it (user POV)

Open `Veeam Health Check Report_VBR_*.html` or `Veeam Health Check Report_VB365_*.html` in any browser.

## Driving it with vhc-verify.sh

Preconditions:

- `bun` on PATH, recent enough to read the committed `tools/report-smoke/bun.lock` (`"lockfileVersion": 2`); CI installs the latest bun with `setup-bun`. `doctor` prints the local bun version. An older bun fails at `bun install --frozen-lockfile` with `Unknown lockfile version`; upgrade bun rather than regenerating the lockfile. A browser: on macOS with Google Chrome installed the helper uses it (`REPORT_SMOKE_CHANNEL=chrome`); elsewhere run `cd tools/report-smoke && bun install --frozen-lockfile && bunx playwright install chromium` once.

- **Render the import output.** `.claude/skills/verify-vhc/scripts/vhc-verify.sh render <ID>` runs `import-report <ID>`, `import-scrub <ID>-scrub`, `import-vb365 <ID>-vb365` and `import-vb365 <ID>-vb365-scrub true` if their output is missing. It then opens every html from the VBR imports (the VBR report and its VB365 sibling, plain and scrubbed = 4 files, auto profile) and the two VB365 reports from the VB365 imports with `--profile vb365`. Output prints `report-smoke: 4/4 reports clean`, then `report-smoke: 2/2 reports clean`, then `RENDER: verified`.
- **Screenshots.** `.verify-vhc/evidence/<ID>/render/*.png` (full page, 1440 px wide).
- **Any report, directly.** `bun tools/report-smoke/smoke.ts [--out <dir>] [--profile auto|vbr|vb365|none] <report.html|dir> ...` exits 1 if any report has a finding. This is how CI checks the real reports from the live integration jobs (`report-render-smoke` job in `ci-cd.yaml`).
- **Prove the tool can fail.** `cd tools/report-smoke && bun selftest.ts <clean-report.html>` writes five copies (clean, injected `<script>throw new Error('x')</script>`, Proxy Info section removed, nav target id renamed, `toggleSection` disabled) and requires exit 0 for the clean one and exit 1 for each broken one.

## Gotchas

- The auto profile is detected from the page header (`Backup & Replication` means the VBR core list applies). The VB365 core list is opt-in (`--profile vb365`) because every import also writes an empty VB365 sibling, and the live `report-render-smoke` job runs with auto. VB365 reports under auto are still console/nav/toggle checked (`core=0` in the output).
- The VB365 sibling report that the CLI writes for VBR-only golden input has 13 nav links, 13 section cards and a KPI row of `N/A` cards; that is expected.
- `@media print` forces every `.section-body` visible; the smoke runs with screen media, so a collapsed section is genuinely hidden.
- The 3 real CI reports used while developing this are internal lab data and are never committed.
