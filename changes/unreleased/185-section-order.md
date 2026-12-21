## Changelog

### Fixed

- VBR report sections now follow the sidebar's order, so consecutive navigation links lead to consecutive report sections. ([#185](https://github.com/VeeamHub/veeam-healthcheck/issues/185))

## Criteria

- [x] **ISC-185.1**: In a rendered VBR report, the order of `.section-card[id]` elements equals the order of the sidebar `href="#id"` links, for every section with a nav link. — evidence: xUnit VbrReportSectionOrderTests 3/3, 3 fail on dev; Windows suite 2153/0; live VBR 13.2 report has its 27 nav ids in sidebar order (2026-12-20); golden report in Chrome at 1440 px: 27 linked sections run top to bottom at one width, nothing overlaps (2026-12-21)
- [x] **ISC-185.2**: **Anti:** Reordering changes no section id or section content, only position. — evidence: xUnit VbrReportSectionOrderTests 3/3, 3 fail on dev; Windows suite 2153/0; live VBR 13.2 report has its 27 nav ids in sidebar order (2026-12-20)
- [x] **ISC-185.3**: The order holds with scrubbing on and with the experimental sections (`orphanedsupersededbackups`, `cloudgateways`) present; the Backup Jobs ids render together, and `repos` renders before `sobr`. — evidence: xUnit VbrReportSectionOrderTests 3/3, 3 fail on dev; Windows suite 2153/0; live VBR 13.2 report has its 27 nav ids in sidebar order (2026-12-20)

## Test Strategy

| ISC-185.1 | unit | `VbrReportSectionOrderTests.FullReport_GoldenVbrData_SectionOrderMatchesSidebar` (default case); 3 of 3 fail on `origin/dev` | pass | xUnit |
| ISC-185.2 | regression | full `VhcXTests`; section ids before and after equal as sets | 0 failed | xUnit |
| ISC-185.3 | unit | `VbrReportSectionOrderTests` scrub and `VHC_EXPERIMENTS` cases | pass | xUnit |

## Decisions

- **2026-12-20** — **The report body follows the sidebar (ISC-185.1, ISC-185.2).** #185 left the choice open; the body moves to the sidebar's groups and order (Overview, Infrastructure, Backup Jobs, Performance, Misc) because the sidebar is the intended structure, so scroll-spy moves top to bottom and nav clicks land nearby. Security Summary and Server Summary no longer share a `two-col` row: they belong to different sidebar groups (Overview and Infrastructure), so they cannot be adjacent.
