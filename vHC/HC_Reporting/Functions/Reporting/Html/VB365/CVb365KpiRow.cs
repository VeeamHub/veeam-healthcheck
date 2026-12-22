// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers.VB365;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Functions.Reporting.Html.VBR;

namespace VeeamHealthCheck.Functions.Reporting.Html.VB365
{
    internal static class CVb365KpiRow
    {
        internal const string OrgsLabel = "Organizations";
        internal const string JobsLabel = "Backup Jobs";
        internal const string SessionsLabel = "Job Session Success";
        internal const string UsersLabel = "Protected Users";
        internal const string LicenseLabel = "License Use";
        internal const string ReposLabel = "Repositories";

        internal static List<KpiCard> Build(CCsvParser csv)
        {
            return new List<KpiCard>
            {
                KpiMath.Safe(OrgsLabel, () => Organizations(Rows(csv.GetDynVboOrg()).Select(r => Field(r, "licensedusers")))),
                KpiMath.Safe(JobsLabel, () => Jobs(Rows(csv.GetDynamicVboJobs()).Select(r => Field(r, "enabled")))),
                KpiMath.Safe(SessionsLabel, () => KpiMath.SessionSuccess(SessionsLabel, Rows(csv.GetDynVboJobSess()).Select(r => Field(r, "status")), "collected")),
                KpiMath.Safe(UsersLabel, () => ProtectedUsers(Rows(csv.GetDynVboProtStat()).Select(r => (Field(r, "hasbackup"), Field(r, "isstale"))))),
                KpiMath.Safe(LicenseLabel, () => License(csv.GetDynamicVboGlobal()?.ToList())),
                KpiMath.Safe(ReposLabel, () => Repositories(csv.GetDynamicVboRepo()?.Select(r => r?.State).ToList(), Rows(csv.GetDynVboObjRepo()).Count)),
            };
        }

        internal static KpiCard Organizations(IEnumerable<string> licensedUsers)
        {
            var list = (licensedUsers ?? Enumerable.Empty<string>()).ToList();
            if (list.Count == 0)
            {
                return KpiCard.NotAvailable(OrgsLabel, "No organizations collected");
            }

            long users = 0;
            foreach (var raw in list)
            {
                if (KpiMath.TryParseCount(raw, out long n))
                {
                    users += n;
                }
            }

            return new KpiCard(OrgsLabel, list.Count.ToString("N0", CultureInfo.InvariantCulture), users.ToString("N0", CultureInfo.InvariantCulture) + " licensed users", KpiTone.Info);
        }

        internal static KpiCard Jobs(IEnumerable<string> enabledFlags)
        {
            var list = (enabledFlags ?? Enumerable.Empty<string>()).ToList();
            if (list.Count == 0)
            {
                return KpiCard.NotAvailable(JobsLabel, "No jobs collected");
            }

            int disabled = list.Count(f => string.Equals(f?.Trim(), "False", StringComparison.OrdinalIgnoreCase));
            int enabled = list.Count - disabled;
            var tone = disabled > 0 ? KpiTone.Warning : KpiTone.Green;
            return new KpiCard(JobsLabel, list.Count.ToString("N0", CultureInfo.InvariantCulture), enabled + " enabled · " + disabled + " disabled", tone);
        }

        internal static KpiCard ProtectedUsers(IEnumerable<(string HasBackup, string IsStale)> rows)
        {
            var list = (rows ?? Enumerable.Empty<(string, string)>()).ToList();
            if (list.Count == 0)
            {
                return KpiCard.NotAvailable(UsersLabel, "No protection status collected");
            }

            static bool IsTrue(string v) => string.Equals(v?.Trim(), "True", StringComparison.OrdinalIgnoreCase);
            int noBackup = list.Count(r => !IsTrue(r.HasBackup));
            int stale = list.Count(r => IsTrue(r.HasBackup) && IsTrue(r.IsStale));
            int protectedCount = list.Count - noBackup - stale;
            int unprotectedPct = KpiMath.Percent(list.Count - protectedCount, list.Count);
            var tone = unprotectedPct > 20 ? KpiTone.Danger : unprotectedPct > 10 ? KpiTone.Warning : KpiTone.Green;
            return new KpiCard(
                UsersLabel,
                protectedCount.ToString("N0", CultureInfo.InvariantCulture) + " / " + list.Count.ToString("N0", CultureInfo.InvariantCulture),
                noBackup + " without backup · " + stale + " stale",
                tone);
        }

        internal static KpiCard License(IList<CGlobalCsv> globals)
        {
            if (globals == null || globals.Count == 0)
            {
                return KpiCard.NotAvailable(LicenseLabel, "No license data");
            }

            string expiry = globals.Select(g => g?.LicenseExpiry).FirstOrDefault(e => !string.IsNullOrWhiteSpace(e));
            return KpiMath.LicenseUse(
                LicenseLabel,
                globals.Where(g => g != null).Select(g => (g.LicensedFor, g.LicensesUsed)),
                "licenses",
                90,
                95,
                string.IsNullOrWhiteSpace(expiry) ? null : "expires " + expiry.Trim());
        }

        internal static KpiCard Repositories(IList<string> localStates, int objectRepos)
        {
            int local = localStates?.Count ?? 0;
            int total = local + Math.Max(0, objectRepos);
            if (total == 0)
            {
                return KpiCard.NotAvailable(ReposLabel, "No repositories collected");
            }

            int bad = (localStates ?? new List<string>()).Count(RepoStateIsDanger);
            var tone = bad > 0 ? KpiTone.Danger : KpiTone.Green;
            string note = local + " local · " + objectRepos + " object";
            if (bad > 0)
            {
                note += " · " + bad + " need attention";
            }

            return new KpiCard(ReposLabel, total.ToString("N0", CultureInfo.InvariantCulture), note, tone);
        }

        internal static bool RepoStateIsDanger(string state)
        {
            return state != null && (state.Contains("Out of Sync") || state.Contains("Invalid"));
        }

        private static List<object> Rows(IEnumerable<dynamic> rows)
        {
            return rows == null ? new List<object>() : rows.Cast<object>().ToList();
        }

        private static string Field(object row, string key)
        {
            return CVbrKpiRow.Field(row, key);
        }
    }
}
