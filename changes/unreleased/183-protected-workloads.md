## Changelog

### Added

- Protected Workloads opens with license use by workload: used instances per type and, for VMs, the platform that uses
  them (VMware, Hyper-V, Azure and so on). ([#183](https://github.com/VeeamHub/veeam-healthcheck/issues/183))
- Protected Workloads lists each protected and unprotected workload by name.
  ([#216](https://github.com/VeeamHub/veeam-healthcheck/issues/216))
- Workloads on platforms without a table of their own (cloud VMs, Nutanix AHV, Proxmox) are counted in Protected
  Workloads.

### Fixed

- A platform whose inventory could not be read shows "Not collected" in Protected Workloads, not 0 workloads.
- An agent backup that exposes only restore points no longer drops out of the protected count when another agent backup
  exposes more.
- A VM whose only backup is a backup copy counts as protected.
- "Vi Protected as Physical" matches whole machine names. `XDC011` no longer counts as `DC01`.
- Managed Servers no longer counts the VMs of `esx10` on `esx1`.
- The Protected Workloads card counts a VMware VM and a Hyper-V VM with the same name as two, like the table.
- Every Entra ID tenant and Entra job is listed. Two or more showed as `System.Object[]`.

## Criteria

- [x] **ISC-183.1**: Protected Workloads shows used instances per license workload type and, for type VM, per backup platform, from `_LicUsage.csv`. — evidence: xUnit + golden import (2026-12-22)
- [x] **ISC-183.2**: The used instances in `_LicUsage.csv` add up to the `UsedInstances` VBR reports. — evidence: live VBR 13.2 lab: 21 = 21 (2026-12-22)
- [x] **ISC-183.3**: A licensed VM that matches no backup is shown as "Unmatched", never left out or assigned a guessed platform. — evidence: Pester (2026-12-22)
- [x] **ISC-183.4**: Each agent backup is resolved on its own, so one that has only restore points still marks its machine protected. — evidence: Pester, fails on dev (2026-12-22)
- [x] **ISC-183.5**: Backups are sorted by platform, so a VM whose only backup is a copy is protected. — evidence: Pester, fails on dev (2026-12-22)
- [x] **ISC-183.6**: **Anti:** A replica or a tape backup alone never marks a VM protected. — evidence: Pester (2026-12-22)
- [x] **ISC-183.7**: A platform whose collection failed is "Not collected" in its table, and the KPI card names it. — evidence: Pester + xUnit (2026-12-22)
- [x] **ISC-183.8**: A platform whose inventory call warned is marked as possibly incomplete. — evidence: Pester + xUnit (2026-12-22)
- [x] **ISC-183.9**: A VM counts as protected by an agent only when the machine names are equal, or one is the short form of the other. — evidence: xUnit (2026-12-22)
- [x] **ISC-183.10**: Every Entra tenant, log job and tenant job has its own CSV row. — evidence: Pester, fails on dev (2026-12-22)
- [x] **ISC-183.11**: Backups on any other platform are counted per platform. — evidence: Pester + xUnit (2026-12-22)
- [x] **ISC-183.12**: A CSV set from an earlier release (none of the new files) still renders the same VMware, Hyper-V and Physical numbers. — evidence: golden import, old build against new: 23 of 24 sections identical, the other is the new name list (2026-12-22)
- [x] **ISC-183.13**: Managed Servers counts a VM only on the server its path starts with, matched as a whole name. — evidence: xUnit (2026-12-22)
- [x] **ISC-183.14**: The KPI card and the tables count the same workloads when a VMware VM and a Hyper-V VM share a name. — evidence: xUnit (2026-12-22)
- [x] **ISC-216.1**: Every VMware, Hyper-V, physical and other-platform workload is listed by name with its status, unprotected first. — evidence: xUnit (2026-12-22)
- [x] **ISC-216.2**: **Anti:** A scrubbed report contains no workload name from the name list, in the HTML or the JSON. — evidence: xUnit + scrubbed golden import, 0 of 19 names (2026-12-22)
- [x] **ISC-216.3**: The PowerPoint export keeps the name list's title and leaves out its rows. — evidence: xUnit (2026-12-22)

## Test Strategy

| ISC-183.1 | unit | `ProtectedWorkloadDetailsTests` | rows rendered per type and platform | xUnit |
| ISC-183.2 | live | collector on a Windows lab host with a real license | sum equals `UsedInstances` | live run |
| ISC-183.3 | unit | `Get-VhcProtectedWorkloads.Tests.ps1` | Unmatched row | Pester |
| ISC-183.4 | unit | same file | both machines protected | Pester |
| ISC-183.5 | unit | same file | copy-only VM protected | Pester |
| ISC-183.6 | unit | same file | replica-only and tape-only VMs unprotected | Pester |
| ISC-183.7 | unit | same file and `ProtectedWorkloadDetailsTests` | status row, "Not collected", KPI note | Pester + xUnit |
| ISC-183.8 | unit | same files | Partial status and note | Pester + xUnit |
| ISC-183.9 | unit | `ProtectedWorkloadDetailsTests` | `XDC011` no match, short name match | xUnit |
| ISC-183.10 | unit | `Get-VhcEntraId.Tests.ps1` | one row each | Pester |
| ISC-183.11 | unit | `Get-VhcProtectedWorkloads.Tests.ps1` | rows per platform | Pester |
| ISC-183.12 | import | golden CSVs without the new files, old build against new | same three rows | CLI import |
| ISC-183.13 | unit | `ProtectedWorkloadDetailsTests` | `esx1` 0, `esx10` 2 | xUnit |
| ISC-183.14 | unit | `ProtectedWorkloadDetailsTests` | 1 / 2 | xUnit |
| ISC-216.1 | unit | `ProtectedWorkloadDetailsTests` | order and count | xUnit |
| ISC-216.2 | unit | `ProtectedWorkloadDetailsTests` | names absent | xUnit |
| ISC-216.3 | unit | `HtmlToPptxConverterTests` | title present, name absent | xUnit |

## Decisions

- **2026-12-22** - VBR's license types have no cloud entry, so cloud VMs would fall under `VM`. A licensed workload's `InstanceId` equals the restore point's `ObjectId` (20 of 20 on a VBR 13.2 lab with Hyper-V), so each licensed VM takes the platform of its backup. The same match for Azure VMs is unproven until a server with an Azure appliance is read (ISC-183.1, ISC-183.3).
- **2026-12-22** - `BackupPlatform` decides the platform, with `TypeToString` only when it is empty. It does not depend on the job type, so copies are covered without a list of labels. No VM backup copy was available on the lab, so this is unit-tested only (ISC-183.5).
- **2026-12-22** - The golden `_HvUnprotected.csv` files used the type `VirtualMachine`; a real server returns `Vm`, which is what the report reads. The golden files change, not the report.
- **2026-12-22** - `_HvUnprotected.csv` still lists hosts with their Type, as before: the live CSV check requires rows in it on every lab server, and the report drops them (ISC-183.12).
- **2026-12-22** - The PowerPoint holds 12 rows a slide, so a few thousand names would add hundreds of slides (ISC-216.3).
- **2026-12-22** - The KPI card counts VMware, Hyper-V and physical only. Other platforms have no inventory, so their protected workloads would raise the percentage without any unprotected ones to set against them (ISC-183.11).
- **2026-12-22** - The live CSV check no longer requires the three Entra files on vbr-13-sql. That server returns no Entra tenant; the old collector wrote one blank row to each file, and the check passed on those. vbr-2 has a tenant and still requires all three (ISC-183.10).
- **2026-12-22** - The NAS table is out of scope here; it is handled under #112.
