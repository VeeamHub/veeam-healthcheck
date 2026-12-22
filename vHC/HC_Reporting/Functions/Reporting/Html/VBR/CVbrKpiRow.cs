// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.ProtectedWorkloads;
using VeeamHealthCheck.Shared;

namespace VeeamHealthCheck.Functions.Reporting.Html.VBR
{
    internal static class CVbrKpiRow
    {
        internal const string JobsLabel = "Jobs";
        internal const string ProtectedLabel = "Protected Workloads";
        internal const string SessionsLabel = "Session Success";
        internal const string ReposLabel = "Repositories";
        internal const string LicenseLabel = "License Use";
        internal const string SecurityLabel = "Security Score";

        internal static List<KpiCard> Build()
        {
            var cards = new List<KpiCard>
            {
                KpiMath.Safe(JobsLabel, () => Jobs(new CJobSummaryTable().JobSummaryTable())),
                KpiMath.Safe(ProtectedLabel, LoadProtected),
                KpiMath.Safe(SessionsLabel, LoadSessions),
                KpiMath.Safe(ReposLabel, LoadRepositories),
                KpiMath.Safe(LicenseLabel, LoadLicense),
            };

            var security = KpiMath.Safe(SecurityLabel, LoadSecurity);
            if (security.Value != "N/A")
            {
                cards.Add(security);
            }

            return cards;
        }

        internal static KpiCard Jobs(IDictionary<string, int> typeCounts)
        {
            if (typeCounts == null || typeCounts.Count == 0)
            {
                return KpiCard.NotAvailable(JobsLabel);
            }

            int total = typeCounts.Values.Sum();
            int types = typeCounts.Count(kv => kv.Value > 0);
            string note = total == 0 ? "No jobs configured" : types + (types == 1 ? " job type" : " job types");
            return new KpiCard(JobsLabel, total.ToString("N0", CultureInfo.InvariantCulture), note, KpiTone.Info);
        }

        internal static KpiCard Protected(int protectedCount, int unprotectedCount)
        {
            int total = protectedCount + unprotectedCount;
            if (total <= 0)
            {
                return KpiCard.NotAvailable(ProtectedLabel, "No workloads found");
            }

            int pct = KpiMath.Percent(protectedCount, total);
            var tone = unprotectedCount == 0 ? KpiTone.Green : pct >= 80 ? KpiTone.Warning : KpiTone.Danger;
            string note = pct.ToString(CultureInfo.InvariantCulture) + "% protected · " + unprotectedCount.ToString("N0", CultureInfo.InvariantCulture) + " unprotected";
            return new KpiCard(ProtectedLabel, protectedCount.ToString("N0", CultureInfo.InvariantCulture) + " / " + total.ToString("N0", CultureInfo.InvariantCulture), note, tone);
        }

        internal static KpiCard Repositories(int standalone, int sobrs, long totalGb, long freeGb)
        {
            int count = standalone + sobrs;
            if (count <= 0)
            {
                return KpiCard.NotAvailable(ReposLabel, "No repositories found");
            }

            string note = standalone + " standalone · " + sobrs + " SOBR";
            var tone = KpiTone.Info;
            if (totalGb > 0)
            {
                int usedPct = KpiMath.Percent(Math.Max(0, totalGb - freeGb), totalGb);
                double totalTb = totalGb / 1024.0;
                note += " · " + totalTb.ToString("0.#", CultureInfo.InvariantCulture) + " TB, " + usedPct + "% used";
                tone = usedPct >= 80 ? KpiTone.Danger : usedPct >= 60 ? KpiTone.Warning : KpiTone.Green;
            }

            return new KpiCard(ReposLabel, count.ToString("N0", CultureInfo.InvariantCulture), note, tone);
        }

        internal static KpiCard License(IEnumerable<(string LicensedInstances, string UsedInstances, string LicensedSockets, string UsedSockets)> rows)
        {
            var list = (rows ?? Enumerable.Empty<(string, string, string, string)>()).ToList();
            var instances = KpiMath.LicenseUse(LicenseLabel, list.Select(r => (r.LicensedInstances, r.UsedInstances)), "instances", 80, 95);
            if (instances.Value != "N/A")
            {
                return instances;
            }

            return KpiMath.LicenseUse(LicenseLabel, list.Select(r => (r.LicensedSockets, r.UsedSockets)), "sockets", 80, 95);
        }

        internal static KpiCard SecurityScore(IEnumerable<string> statuses)
        {
            var list = (statuses ?? Enumerable.Empty<string>()).Where(s => s != null).ToList();
            if (list.Count == 0)
            {
                return KpiCard.NotAvailable(SecurityLabel, "No compliance data");
            }

            int passed = list.Count(s => s.Trim().Equals("Passed", StringComparison.OrdinalIgnoreCase));
            int pct = KpiMath.Percent(passed, list.Count);
            var tone = pct >= 80 ? KpiTone.Green : pct >= 50 ? KpiTone.Warning : KpiTone.Danger;
            return new KpiCard(SecurityLabel, pct + "%", passed + " / " + list.Count + " checks passed", tone);
        }

        private static KpiCard LoadProtected()
        {
            var csv = new CCsvParser();
            var prot = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var unprot = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            // The platform is part of the key: a VMware VM and a Hyper-V VM with one name are two workloads.
            AddVms(prot, "vi:", csv.ViProtectedReader(), false);
            AddVms(prot, "hv:", csv.HvProtectedReader(), false);
            AddVms(unprot, "vi:", csv.ViUnProtectedReader(), true);
            AddVms(unprot, "hv:", csv.HvUnProtectedReader(), true);

            foreach (var p in csv.GetPhysProtected() ?? Enumerable.Empty<dynamic>())
            {
                if (Field(p, "type") == "Computer" && !string.IsNullOrEmpty(Field(p, "name")))
                {
                    prot.Add("pc:" + Field(p, "name"));
                }
            }

            foreach (var p in csv.GetPhysNotProtected() ?? Enumerable.Empty<dynamic>())
            {
                if (Field(p, "type") == "Computer" && !string.IsNullOrEmpty(Field(p, "name")))
                {
                    unprot.Add("pc:" + Field(p, "name"));
                }
            }

            unprot.ExceptWith(prot);
            var details = new CWorkloadDetails();
            var failed = new[] { CWorkloadDetails.VMware, CWorkloadDetails.HyperV, CWorkloadDetails.Physical }.Where(details.Failed).ToList();
            if (details.Failed(CWorkloadDetails.Other))
            {
                failed.Add("Other platforms");
            }

            return WithFailed(Protected(prot.Count, unprot.Count), failed);
        }

        // A platform that could not be read must not leave the card looking complete.
        internal static KpiCard WithFailed(KpiCard card, IReadOnlyCollection<string> failed)
        {
            if (failed.Count == 0)
            {
                return card;
            }

            string missing = string.Join(", ", failed) + " not collected";
            return card.Value == "N/A"
                ? KpiCard.NotAvailable(card.Label, missing)
                : card with { Note = card.Note + " · " + missing, Tone = card.Tone == KpiTone.Green ? KpiTone.Warning : card.Tone };
        }

        // The protected files have no Type column; the unprotected ones also list hosts and folders.
        private static void AddVms(HashSet<string> names, string platform, IEnumerable<CViProtected> rows, bool vmTypeOnly)
        {
            foreach (var v in rows ?? Enumerable.Empty<CViProtected>())
            {
                if (!string.IsNullOrEmpty(v?.Name) && (!vmTypeOnly || v.Type == "Vm"))
                {
                    names.Add(platform + v.Name);
                }
            }
        }

        private static KpiCard LoadSessions()
        {
            var sessions = CGlobals.DtParser?.JobSessions;
            if (sessions == null)
            {
                return KpiCard.NotAvailable(SessionsLabel);
            }

            var since = CGlobals.GetToolStart.AddDays(-CGlobals.ReportDays);
            var statuses = sessions.Where(s => s != null && s.CreationTime >= since).Select(s => s.Status);
            return KpiMath.SessionSuccess(SessionsLabel, statuses, "in the last " + CGlobals.ReportDays + " days");
        }

        private static KpiCard LoadRepositories()
        {
            var dt = CGlobals.DtParser;
            if (dt == null)
            {
                return KpiCard.NotAvailable(ReposLabel);
            }

            var repos = dt.RepoInfos ?? new List<VeeamHealthCheck.Functions.Reporting.DataTypes.CRepoTypeInfos>();
            var extents = dt.ExtentInfo ?? new List<VeeamHealthCheck.Functions.Reporting.DataTypes.CRepoTypeInfos>();
            int sobrs = dt.SobrInfo?.Count ?? 0;
            long total = repos.Concat(extents).Sum(r => (long)Math.Max(0, r.TotalSpace));
            long free = repos.Concat(extents).Sum(r => (long)Math.Max(0, r.FreeSPace));
            return Repositories(repos.Count, sobrs, total, free);
        }

        private static KpiCard LoadLicense()
        {
            var rows = new List<(string, string, string, string)>();
            foreach (var r in new CCsvParser().GetDynamicLicenseCsv() ?? Enumerable.Empty<dynamic>())
            {
                rows.Add((Field(r, "licensedinstances"), Field(r, "usedinstances"), Field(r, "licensedsockets"), Field(r, "usedsockets")));
            }

            return License(rows);
        }

        private static KpiCard LoadSecurity()
        {
            var rows = new CCsvParser().ComplianceCsv();
            return SecurityScore(rows?.Select(r => r?.Status));
        }

        internal static string Field(object row, string key)
        {
            if (row is IDictionary<string, object> dict && dict.TryGetValue(key, out var value))
            {
                return value?.ToString();
            }

            return null;
        }
    }
}
