# CSV import to health-check output

A user points VHC at a folder of already-collected CSV files and gets a self-contained HTML health check plus a JSON copy, without collecting anything. This is the one end-to-end output path that runs off Windows.

## Sub-features

- `import-resolve` finds the CSV folder from a flat path, a `VBR/<server>/<timestamp>` tree, an `Original/VBR` tree, or a recursive search.
- `import-render-html` writes `vHC-Report/Veeam Health Check Report_VBR_<host>_<timestamp>.html` with sections built from the CSVs.
- `import-render-json` writes the matching `.json` with `VhcVersion` and a `Sections` object keyed by section name.
- `import-no-collect` does not start PowerShell collection or touch the input CSVs.
- `import-vb365-sibling` also writes a `Report_VB365_*.html` (see Gotchas).

## How to get to it (user POV)

- CLI: `VeeamHealthCheck.exe /import=<path> /run` (also `/import:<path>`). On macOS/Linux: `dotnet vHC/HC_Reporting/bin/Debug/net10.0-windows7.0/VeeamHealthCheck.dll /import=<abs path> /outdir=<abs path> /run`.
- GUI: the import option in the Avalonia window. **Not drivable here**, see [gui-and-collection](./gui-and-collection.md).

## Driving it with vhc-verify.sh

Preconditions:

- `vhc-verify.sh build` succeeded and `vhc-verify.sh doctor` prints `DOCTOR: ready`.
- The golden CSVs are present under `vHC/HC_Reporting/Tools/GoldenBaselines/VBRConfig`, `NasInfo` and `SessionReports`.

- **Run the import.** Run `.claude/skills/verify-vhc/scripts/vhc-verify.sh import-report <ID>`. Output ends with `IMPORT-REPORT: verified`, `exit code: 0`, and `assertions: 14/14 passed`.
- **Output exists.** `ls .verify-vhc/evidence/<ID>/output/vHC-Report/` lists a `Report_VBR_*.html` of roughly 130 KB and a `Report_VBR_*.json`.
- **Content reflects input rows.** The helper greps the HTML for `<title>Veeam HealthCheck Report</title>`, `Production-VM-Backup` and `SQL-Servers-Backup` (from `_Jobs.csv`), `Linux Hardened Repo` (from `_Repositories.csv`), `PROXY01` (from `_Proxies.csv`) and `12.1.2.172` (from `_vbrinfo.csv`). All must be present.
- **KPI row.** The helper requires one `.kpi-row` between the page header and the toolbar, and the License Use card to read `57%` over `287 / 500 instances` (the instance columns of `_LicInfo.csv`).
- **Experiments gate.** The helper unsets `VHC_EXPERIMENTS` for the run and asserts the HTML has neither `id="orphanedsupersededbackups"` nor a `#orphanedsupersededbackups` nav link (the Orphaned & Superseded Backups section ships dark). To see the section, run the CLI by hand with `VHC_EXPERIMENTS=1` and expect both.
- **Nav anchors resolve.** The helper statically parses the HTML and requires every in-page `<a href="#id">` (27 in the golden report, including the Locations section, which renders only its `No locations defined` empty-state row because no fixture has a `_Locations.csv`) to have an element with that `id`. The browser-side equivalent (click and visibility) is `render`, see [render](./render.md).
- **JSON shape.** The helper parses the JSON and requires `VhcVersion` and a non-empty `Sections`. `Sections` is a JSON object (not an array) keyed by section name, such as `backupServer`, `securitySummary`, `jobSummary`.
- **Inputs untouched.** The helper asserts `git diff --quiet -- vHC/HC_Reporting/Tools/GoldenBaselines`.
- **Proof.** Keep `.verify-vhc/evidence/<ID>/{command.txt,stdout.log,exit_code.txt,MANIFEST.sha256,output/}`. The MANIFEST hashes every generated file.

## Folder layouts (`import-layouts`)

`CImportPathResolver.FindCsvDirectory` accepts several folder shapes. `vhc-verify.sh import-layouts <ID>` stages the golden CSVs into each, runs `/import` on the root, and requires a VBR html + json for every layout and that every layout's html (generation date normalised) and json are identical to the flat run:

| Layout name | CSVs live at |
|---|---|
| `flat` | `<root>/` |
| `vbr-direct` | `<root>/VBR/` |
| `vbr-server-ts` | `<root>/VBR/VBR01/2026.10.16.120000/` |
| `original-vbr` | `<root>/Original/VBR/` |
| `original-vbr-server-ts` | `<root>/Original/VBR/VBR01/2026.10.16.120000/` |
| `recursive` | `<root>/archive/2026/customer-a/collected/` (found by the depth-5 recursive search) |

Output ends with `IMPORT-LAYOUTS: verified` and `assertions: 17/17 passed`. VB365 trees resolve through the same code; `import-vb365` below drives the `VB365/<server>/<ts>` one.

## VB365 import (`import-vb365`)

`vhc-verify.sh import-vb365 <ID> [true|false]` copies `vHC/HC_Reporting/Tools/GoldenBaselines/VB365/*.csv` into `.verify-vhc/scratch/<ID>/input/VB365/vb365-golden/20261014/`, runs `/import` on the root, and asserts on `Report_VB365_*.html`: exactly one `<body>`, the document ends with `</body></html>`, the sidebar, main area, `Veeam Backup for Microsoft 365` page header, footer and toolbar exist, the KPI row sits between the page header and the toolbar with its six cards and License Use `86%` over `4,300 / 5,000 licenses` (from `Global.csv`), the legacy markup (`image-container`, `onclick="test()"`, `<h1><u>`, `<table border="1">`) is absent, all 13 section ids exist, Job Statistics, Processing Statistics and Job Sessions start as collapsed cards, every nav anchor resolves, and the fixtures are untouched. Plain runs require `Contoso-Prod-Mailbox-Backup` and `contoso-prx01.contoso.example`; `true` (scrubbed, `vHC-AnonymousReport/`) requires them and the organization and license-holder names to be absent. Output ends with `IMPORT-VB365: verified` and `assertions: 38/38 passed` (40/40 scrubbed).

## Gotchas

- The golden CSVs are not a complete collection. There is no `_CollectionManifest.csv`, so the log says collector-level error surfacing is unavailable, and some tables are empty. That is expected.
- Every non-Windows run logs `ERROR ... Exception during VBR version detection` from the registry reader and `WARN Script unblock failed ... kernel32`. These are platform noise, not failures.
- The output file names embed the machine's hostname (no `vbrinfo` CSV name matches the lookup, so it falls back to the local host name). Evidence names therefore contain a local hostname; do not paste them into public issues or commits.
- A `Report_VB365_*.html` of about 1.5 MB is written alongside the VBR one even for VBR-only input. Assert on the `VBR` file.
- A stray folder named `Original\Log` (literal backslash in the name) appears under `/outdir`. That is a Windows path separator used verbatim on Linux/macOS and is harmless.
- Exit code is `0` even when import resolution fails; see [cli-arguments](./cli-arguments.md).
- Fixture markers prove the pipeline carried the input rows through. They do not prove the numbers are right for a real environment; for that, compare against a real collection on Windows.
