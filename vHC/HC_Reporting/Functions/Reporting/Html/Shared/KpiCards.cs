// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Shared;

namespace VeeamHealthCheck.Functions.Reporting.Html.Shared
{
    internal enum KpiTone
    {
        Info,
        Green,
        Warning,
        Danger,
    }

    internal sealed record KpiCard(string Label, string Value, string Note, KpiTone Tone)
    {
        internal const string MissingNote = "No data collected";

        internal static KpiCard NotAvailable(string label, string note = MissingNote)
        {
            return new KpiCard(label, "N/A", note, KpiTone.Info);
        }
    }

    internal static class KpiMath
    {
        internal static KpiCard Safe(string label, Func<KpiCard> build)
        {
            try
            {
                return build() ?? KpiCard.NotAvailable(label);
            }
            catch (Exception ex)
            {
                CGlobals.Logger?.Warning("KPI card '" + label + "' fell back to N/A: " + ex.Message);
                return KpiCard.NotAvailable(label);
            }
        }

        internal static bool TryParseCount(string raw, out long value)
        {
            value = 0;
            if (string.IsNullOrWhiteSpace(raw))
            {
                return false;
            }

            return long.TryParse(raw.Trim(), NumberStyles.Integer | NumberStyles.AllowThousands, CultureInfo.InvariantCulture, out value);
        }

        internal static int Percent(long part, long whole)
        {
            return whole > 0 ? (int)Math.Round(part * 100.0 / whole, MidpointRounding.AwayFromZero) : 0;
        }

        internal static KpiCard SessionSuccess(string label, IEnumerable<string> statuses, string window)
        {
            var list = (statuses ?? Enumerable.Empty<string>()).Where(s => !string.IsNullOrWhiteSpace(s)).Select(s => s.Trim()).ToList();
            if (list.Count == 0)
            {
                return KpiCard.NotAvailable(label, "No sessions " + window);
            }

            int success = list.Count(s => s.Equals("Success", StringComparison.OrdinalIgnoreCase));
            int warning = list.Count(s => s.Equals("Warning", StringComparison.OrdinalIgnoreCase));
            int failed = list.Count(s => s.Equals("Failed", StringComparison.OrdinalIgnoreCase));
            int pct = Percent(success, list.Count);
            var tone = pct >= 95 ? KpiTone.Green : pct >= 80 ? KpiTone.Warning : KpiTone.Danger;
            string note = string.Format(CultureInfo.InvariantCulture, "{0} sessions {1} · {2} warning · {3} failed", list.Count, window, warning, failed);
            return new KpiCard(label, pct.ToString(CultureInfo.InvariantCulture) + "%", note, tone);
        }

        internal static KpiCard LicenseUse(string label, IEnumerable<(string Licensed, string Used)> rows, string unit, int warnAbove, int dangerAbove, string extraNote = null)
        {
            long licensed = 0;
            long used = 0;
            foreach (var (lic, use) in rows ?? Enumerable.Empty<(string, string)>())
            {
                if (TryParseCount(lic, out long l) && TryParseCount(use, out long u))
                {
                    licensed += l;
                    used += u;
                }
            }

            if (licensed <= 0)
            {
                return KpiCard.NotAvailable(label, "No license data");
            }

            int pct = Percent(used, licensed);
            var tone = pct > dangerAbove ? KpiTone.Danger : pct > warnAbove ? KpiTone.Warning : KpiTone.Green;
            string note = used.ToString("N0", CultureInfo.InvariantCulture) + " / " + licensed.ToString("N0", CultureInfo.InvariantCulture) + " " + unit;
            if (!string.IsNullOrWhiteSpace(extraNote))
            {
                note += " · " + extraNote;
            }

            return new KpiCard(label, pct.ToString(CultureInfo.InvariantCulture) + "%", note, tone);
        }
    }
}
