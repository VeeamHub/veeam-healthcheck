// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Html.VBR;
using VeeamHealthCheck.Scrubber;
using VeeamHealthCheck.Shared;

namespace VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.ProtectedWorkloads
{
    /// <summary>
    /// The parts of Protected Workloads that go past the per-platform counts: whether each platform was
    /// collected, used license instances per workload, platforms without a table of their own, and the
    /// workloads by name.
    /// </summary>
    internal sealed class CWorkloadDetails
    {
        internal const string NotCollected = "Not collected";
        internal const string VMware = "VMware";
        internal const string HyperV = "Hyper-V";
        internal const string Physical = "Physical";
        internal const string Other = "Other";
        internal const string License = "License";

        private readonly CHtmlFormatting form = new();
        private readonly CCsvParser csv = new();
        private readonly Dictionary<string, string> status = new(StringComparer.OrdinalIgnoreCase);

        internal CWorkloadDetails()
        {
            foreach (var row in this.csv.ProtectedStatusReader())
            {
                if (!string.IsNullOrEmpty(row.Platform))
                {
                    this.status[row.Platform] = row.Status;
                }
            }
        }

        // A CSV set from an earlier release has no status file; its platforms count as collected.
        internal bool Failed(string platform) => this.Is(platform, "Failed");

        internal bool Partial(string platform) => this.Is(platform, "Partial");

        private bool Is(string platform, string value) =>
            this.status.TryGetValue(platform, out string s) && string.Equals(s, value, StringComparison.OrdinalIgnoreCase);

        /// <summary>A count, or "Not collected" when the platform could not be read.</summary>
        internal string Count(string platform, int count) =>
            this.Failed(platform) ? NotCollected : count.ToString(CultureInfo.InvariantCulture);

        internal string PartialNote(string platform) =>
            this.Partial(platform)
                ? $"<p class=\"subtext\">Veeam returned a warning while listing {(platform == Other ? "other-platform" : platform)} workloads, so these numbers may be incomplete. The collector log has the message.</p>"
                : string.Empty;

        /// <summary>
        /// True when two names are the same machine: equal, or one is the short form of the other's FQDN.
        /// </summary>
        internal static bool SameMachine(string a, string b)
        {
            if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b))
            {
                return false;
            }

            return a.Equals(b, StringComparison.OrdinalIgnoreCase)
                || (!b.Contains('.') && a.StartsWith(b + ".", StringComparison.OrdinalIgnoreCase))
                || (!a.Contains('.') && b.StartsWith(a + ".", StringComparison.OrdinalIgnoreCase));
        }

        internal string LicenseUseTable()
        {
            const string title = "<h3>License Use by Workload</h3>";
            if (this.Failed(License))
            {
                return title + "<p>" + NotCollected + "</p>";
            }

            var use = this.csv.LicenseUseReader().ToList();
            if (use.Count == 0)
            {
                return string.Empty;
            }

            var headers = new List<string> { "Workload Type", "Platform", "Workloads", "Used Instances" };
            var rows = use
                .Select(u => (Row: u, Used: CsvNumber.TryParse(u.UsedInstances, out double n) ? n : 0))
                .OrderByDescending(u => u.Used)
                .Select(u => new List<string> { TypeName(u.Row.Type), u.Row.Platform ?? string.Empty, u.Row.Workloads, Number(u.Used) })
                .ToList();
            double total = use.Sum(u => CsvNumber.TryParse(u.UsedInstances, out double n) ? n : 0);
            int workloads = use.Sum(u => int.TryParse(u.Workloads, NumberStyles.Integer, CultureInfo.InvariantCulture, out int n) ? n : 0);
            rows.Add(new List<string> { "Total", string.Empty, workloads.ToString(CultureInfo.InvariantCulture), Number(total) });
            CHtmlTables.SetSectionPublic("licenseUseByWorkload", headers, rows, string.Empty);

            string s = title + this.Table(headers, new[]
            {
                "License type VBR assigns to the workload",
                "Platform of the backup that holds the VM. Unmatched: licensed, but no backup on this server has it (a replica-only VM, for example)",
                "Licensed workloads",
                "License instances these workloads use",
            }, rows);
            return s + "<p class=\"subtext\">This is VBR's own license count. It includes workloads the tables below do not inventory, so the totals can differ.</p>"
                + (this.Partial(License) ? "<p class=\"subtext\">Some backups could not be read, so VMs may show as Unmatched.</p>" : string.Empty);
        }

        internal string OtherPlatformsTable()
        {
            const string title = "<h3>Other Platforms</h3>";
            if (this.Failed(Other))
            {
                return title + "<p>" + NotCollected + "</p>";
            }

            var headers = new List<string> { "Platform", "Protected" };
            var rows = this.csv.OtherProtectedReader()
                .GroupBy(o => o.Platform)
                .OrderBy(g => g.Key, StringComparer.OrdinalIgnoreCase)
                .Select(g => new List<string> { g.Key, g.Count().ToString(CultureInfo.InvariantCulture) })
                .ToList();
            if (rows.Count == 0)
            {
                return this.Partial(Other) ? title + this.PartialNote(Other) : string.Empty;
            }

            CHtmlTables.SetSectionPublic("otherPlatformWorkloads", headers, rows, string.Empty);
            return title
                + this.Table(headers, new[] { "Platform of the backup", "Workloads with an existing backup" }, rows)
                + "<p class=\"subtext\">Only protected workloads are known here: VBR has no inventory of these platforms to compare with.</p>"
                + this.PartialNote(Other);
        }

        /// <summary>Every workload by name, unprotected first. Starts collapsed: it can hold thousands of rows.</summary>
        internal string NameListCard(bool scrub)
        {
            var headers = new List<string> { "Workload", "Platform", "Status" };
            var rows = this.Workloads()
                .Distinct()
                .OrderBy(w => w.Protected)
                .ThenBy(w => w.Platform, StringComparer.OrdinalIgnoreCase)
                .ThenBy(w => w.Name, StringComparer.OrdinalIgnoreCase)
                .Select(w => new List<string>
                {
                    scrub ? CGlobals.Scrubber.ScrubItem(w.Name, w.Platform == Physical ? ScrubItemType.Server : ScrubItemType.VM) : w.Name,
                    w.Platform,
                    w.Protected ? "Protected" : "Unprotected",
                })
                .ToList();
            if (rows.Count == 0)
            {
                return string.Empty;
            }

            CHtmlTables.SetSectionPublic("protectedWorkloadNames", headers, rows, string.Empty);

            // data-pptx="skip": the deck keeps this section's title but not its rows. At 12 rows a slide, a
            // few thousand names would bury it.
            string card = this.form.SectionCardStart("protectedworkloadnames", "Protected Workloads by Name", false);
            return card
                + "<div data-pptx=\"skip\">"
                + this.Table(headers, new[] { "Workload name", "Where the workload runs", "Protected: a restore point with this name exists" }, rows)
                + "</div>"
                + this.form.SectionEndNoTable();
        }

        private IEnumerable<(string Name, string Platform, bool Protected)> Workloads()
        {
            var all = this.csv.ViProtectedReader().Select(v => (v.Name, VMware, true))
                .Concat(this.csv.ViUnProtectedReader().Where(v => v.Type == "Vm").Select(v => (v.Name, VMware, false)))
                .Concat(this.csv.HvProtectedReader().Select(v => (v.Name, HyperV, true)))
                .Concat(this.csv.HvUnProtectedReader().Where(v => v.Type == "Vm").Select(v => (v.Name, HyperV, false)))
                .Concat(Computers(this.csv.GetPhysProtected()).Select(n => (n, Physical, true)))
                .Concat(Computers(this.csv.GetPhysNotProtected()).Select(n => (n, Physical, false)))
                .Concat(this.csv.OtherProtectedReader().Select(o => (o.Name, o.Platform, true)));
            return all.Where(w => !string.IsNullOrEmpty(w.Item1));
        }

        private static IEnumerable<string> Computers(IEnumerable<dynamic> rows)
        {
            foreach (object row in rows)
            {
                if (CVbrKpiRow.Field(row, "type") == "Computer")
                {
                    yield return CVbrKpiRow.Field(row, "name");
                }
            }
        }

        private string Table(IReadOnlyList<string> headers, IReadOnlyList<string> tooltips, IEnumerable<List<string>> rows)
        {
            var s = new System.Text.StringBuilder(this.form.Table());
            s.Append("<thead><tr>");
            for (int i = 0; i < headers.Count; i++)
            {
                s.Append(this.form.TableHeader(headers[i], tooltips[i]));
            }

            s.Append(this.form.TableHeaderEnd()).Append(this.form.TableBodyStart());
            foreach (var row in rows)
            {
                s.Append("<tr>");
                foreach (string cell in row)
                {
                    s.Append(this.form.TableData(WebUtility.HtmlEncode(cell), string.Empty));
                }

                s.Append("</tr>");
            }

            return s.Append("</tbody></table>").ToString();
        }

        private static string Number(double value) => value.ToString("0.##", CultureInfo.InvariantCulture);

        private static string TypeName(string type) => type switch
        {
            "FileShare" => "File share",
            "ObjectStorageFileShare" => "Object storage",
            "EntraId" => "Entra ID",
            _ => type,
        };
    }
}
