<p align="center">
  <img src="docs/images/health-check-icon.png" alt="Veeam Health Check" width="100">
</p>

<h1 align="center">Veeam Health Check</h1>

<p align="center">
  <strong>Generate comprehensive configuration reports for your Veeam environment in minutes.</strong>
</p>

<p align="center">
  <a href="https://github.com/VeeamHub/veeam-healthcheck/actions/workflows/ci-cd.yaml"><img src="https://github.com/VeeamHub/veeam-healthcheck/actions/workflows/ci-cd.yaml/badge.svg" alt="CI/CD"></a>
  <a href="https://github.com/VeeamHub/veeam-healthcheck/actions/workflows/codeql.yml"><img src="https://github.com/VeeamHub/veeam-healthcheck/actions/workflows/codeql.yml/badge.svg" alt="CodeQL"></a>
  <a href="https://github.com/VeeamHub/veeam-healthcheck/releases/latest"><img src="https://img.shields.io/github/v/release/VeeamHub/veeam-healthcheck?label=Latest%20Release" alt="Latest Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/VeeamHub/veeam-healthcheck" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/.NET-10.0-blue" alt=".NET 10.0">
  <a href="https://veeamhub.github.io/veeam-healthcheck/"><img src="https://img.shields.io/badge/docs-GitHub%20Pages-green" alt="Documentation"></a>
</p>

<p align="center">
  <a href="https://github.com/VeeamHub/veeam-healthcheck/releases/latest"><strong>Download Latest Release</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://htmlpreview.github.io/?https://github.com/VeeamHub/veeam-healthcheck/blob/master/SAMPLE/Veeam%20Health%20Check%20Report_VBR_anon_2024.11.01.101304.html"><strong>View Sample Report</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://veeamhub.github.io/veeam-healthcheck/"><strong>Documentation</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://github.com/VeeamHub/veeam-healthcheck/issues/new/choose"><strong>Report an Issue</strong></a>
</p>

---

> [!NOTE]
> This is a community-supported tool from [VeeamHub](https://github.com/VeeamHub) and is not an officially supported Veeam product. It does not phone home or communicate with anything beyond your Veeam infrastructure components.

<p align="center">
  <img src="docs/images/vhc-gui-light_dark.png" alt="The Veeam Health Check GUI in light and dark themes, showing the Ad-hoc Health Check tab" width="700">
</p>

## What It Does

Veeam Health Check is a lightweight Windows utility that analyzes your **Veeam Backup & Replication (VBR)** or **Veeam Backup for Microsoft 365 (VB365)** installation and produces a detailed, single-page HTML report covering:

- **Job session analytics** — min/max/average for duration, backup size, data size, and wait times
- **Success & change rates** across your environment
- **Concurrency heat maps** — job and task overlap visualized over time
- **Configuration review** — highlighting areas for potential improvement
- **Curated guidance** — best practices, recommendations, and links to relevant documentation

Export as **HTML**, **PDF**, or **PowerPoint**. Use **scrubbed mode** to anonymize sensitive data before sharing.

## Quick Start

1. **[Download](https://github.com/VeeamHub/veeam-healthcheck/releases/latest)** the latest `VeeamHealthCheck.zip`
2. **Extract** the archive on your Veeam backup server, or on a Windows machine with the matching Veeam Console installed ([which one?](https://veeamhub.github.io/veeam-healthcheck/faq/#should-i-run-health-check-on-the-backup-server-or-on-a-console-machine))
3. **Run** `VeeamHealthCheck.exe` as Administrator
4. **Configure** options in the GUI (or use CLI flags below)
5. **Accept** the terms and click **RUN**
6. **Review** the generated report

## Supported Platforms

| Product | Supported Versions | Notes |
|---|---|---|
| **Veeam Backup & Replication** | v12.3, v13 (Windows & Linux) | For v11 or v12 (pre-12.3), use [Health Check v2](https://github.com/VeeamHub/veeam-healthcheck/releases/tag/v2.0.0.681) |
| **Veeam Backup for Microsoft 365** | v6, v7, v8 | |

### Requirements

- Run as an **elevated user** with **Backup Administrator** role
- Run on the VBR or VB365 server itself, or on a Windows machine with that product's Console installed at the server's build, using `/host=<server>`
- **PowerShell 7** on the machine running the tool, even for `/remote` runs. Required for VBR v13, where the minimum version comes from the installed VBR PowerShell module (7.6 or later for current v13 builds). VBR v12.3 can run under Windows PowerShell 5.1.
- **500 MB** free disk space on `C:\` (default output: `C:\temp\vHC`)
- Veeam Cloud Service Provider servers are **not** supported

## CLI Reference

```
VeeamHealthCheck.exe [options]
```

| Option | Description |
|---|---|
| `/run` | Execute health check via CLI |
| `/gui` | Launch graphical interface (also the default when run with no arguments) |
| `/help` | Show full help menu |
| `/days:<N>` | Reporting window: 7, 12, 30, or 90 days (default: 7) |
| `/outdir=<path>` | Output directory (default: `C:\temp\vHC`) |
| `/pdf` | Also export as PDF |
| `/pptx` | Also export as PowerPoint |
| `/scrub:true` | Anonymize sensitive data |
| `/scrub:false` | Keep full detail (disable anonymization) |
| `/lite` | Skip per-job HTML exports (faster) |
| `/show:report` | Open report in browser when done |
| `/show:files` | Open output folder in Explorer |
| `/vbr`, `/vb365` | Target VBR or VB365 instead of auto-detecting; use both (`/vbr /vb365`) for a server running both products |
| `/remote` | Enable remote execution |
| `/host=<hostname>` | Target remote Veeam server |
| `/security` | Run security-focused assessment only |
| `/import` | Generate report from existing data, no new collection (default path: `C:\temp\vHC`) |
| `/import:<path>` | Generate report from CSV files at `<path>` (flat or nested `Original\VBR\<server>\<timestamp>` layout) |
| `/hotfix` | Run hotfix detection |
| `/path=<dir>` | Path for hotfix detection (used with `/hotfix`) |
| `/silent` | Never prompt; fail fast with an [exit code](https://veeamhub.github.io/veeam-healthcheck/getting-started/#exit-codes). Mutually exclusive with `/savecreds` |
| `/savecreds` | One-shot interactive seed: prompts for a username and password and stores them (DPAPI, current user) for `/host=` (default: localhost), then exits |
| `/credfile=<path>` | Load host credentials from a JSON credfile into memory only (nothing is persisted). Composes with `/silent` |
| `/clearcreds` | Clear stored credentials before a run (use with `/run`) |
| `/debug` | Enable debug logging |

### Examples

```powershell
# Standard health check
VeeamHealthCheck.exe /run

# 30-day window with PDF export
VeeamHealthCheck.exe /run /days:30 /pdf

# Custom output directory, open report when done
VeeamHealthCheck.exe /run /outdir=D:\Reports /show:report

# Remote VBR server
VeeamHealthCheck.exe /run /host=vbrserver.veeam.local

# Security-focused assessment on a remote server
VeeamHealthCheck.exe /security /host=vbrserver.veeam.local

# Generate report from previously collected data
VeeamHealthCheck.exe /import:D:\Exports\VBR-data
```

## Security

- Report vulnerabilities privately through [GitHub private vulnerability reporting](https://github.com/VeeamHub/veeam-healthcheck/security). See [SECURITY.md](SECURITY.md) for the full policy.
- vHC reads your Veeam configuration and job history, writes its output locally (default `C:\temp\vHC`), sends no telemetry, and makes no internet connections. Reports contain infrastructure details, so use `/scrub:true` before sharing one.
- Verify a download before running it: `gh attestation verify <zip> --repo VeeamHub/veeam-healthcheck` checks its build provenance, and the release notes list its SHA256. The executable is not code-signed yet; the known gaps are listed in [SECURITY.md](SECURITY.md#known-gaps).

## Troubleshooting

| Problem | Solution |
|---|---|
| **"Access Denied"** | Run as Administrator with Backup Administrator role |
| **"No Veeam Software detected"** | No VBR or VB365 service runs on this machine. Run on the backup server, or add `/host=<server> /vbr` (or `/vb365`) on a machine with the matching Console. See [where to run it](https://veeamhub.github.io/veeam-healthcheck/faq/#should-i-run-health-check-on-the-backup-server-or-on-a-console-machine) |
| **Low disk space errors** | Ensure `C:\` has at least 500 MB free |
| **PowerShell errors** | Verify PowerShell 7 is installed and meets the VBR module's minimum version (7.6+ for VBR v13). In silent mode this is exit code 8 |

## Building from Source

**Requirements:** .NET 10.0 SDK, Windows, PowerShell 7+

```bash
dotnet restore vHC/HC.sln
dotnet build vHC/HC.sln --configuration Release
```

**Run tests** (Windows, macOS, or Linux; Windows-only tests skip elsewhere):
```bash
dotnet test vHC/VhcXTests/VhcXTests.csproj
```

## Contributing

We welcome contributions! Create [issues](https://github.com/VeeamHub/veeam-healthcheck/issues/) for bugs and feature requests, or submit a pull request. See our [Contributing Guide](CONTRIBUTING.md) for details.

## License

[MIT](LICENSE)
