using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Shared;

namespace VeeamHealthCheck.Functions.Reporting.DataFormers.UncountedRestorePoints
{
    /// <summary>
    /// What the restore-point sweep found that no job's size counts (#334), read from
    /// _uncountedRestorePoints.csv. Get-VhcJob writes that file only with VHC_EXPERIMENTS off,
    /// when the Orphaned &amp; Superseded Backups section is hidden; it is the default report's
    /// only signal that data was left out, or that the sweep did not run. Numbers only: no
    /// names, so scrubbed and unscrubbed reports carry the same values.
    /// </summary>
    internal sealed class UncountedRestorePointsSummary
    {
        public const string ReasonSweepNotRun = "SweepNotRun";
        public const string ReasonNotCollected = "NotCollected";

        /// <summary>Gets or sets a value indicating whether the sweep ran and its result was read.</summary>
        public bool Evaluated { get; set; }

        /// <summary>Gets or sets a value indicating whether the collector's restore-point sweep ran.</summary>
        public bool SweepRan { get; set; }

        /// <summary>Gets or sets why it was not evaluated (<see cref="ReasonSweepNotRun"/>, <see cref="ReasonNotCollected"/>), or null.</summary>
        public string NotEvaluatedReason { get; set; }

        /// <summary>Gets or sets the number of restore-point chains no job counts (tape excluded).</summary>
        public int GroupCount { get; set; }

        /// <summary>Gets or sets the number of restore points in those chains.</summary>
        public int RestorePointCount { get; set; }

        /// <summary>Gets or sets the source size of those chains: the newest point's ApproxSize per chain.</summary>
        public long SourceBytes { get; set; }

        /// <summary>
        /// Builds the summary from the CSV rows. No row (the file is missing: a CSV folder from an
        /// older build, or an experiments-on collection) is "not collected", never "nothing found".
        /// </summary>
        public static UncountedRestorePointsSummary FromRows(IEnumerable<object> rows)
        {
            var row = rows?.FirstOrDefault();
            if (row == null)
            {
                return new UncountedRestorePointsSummary { NotEvaluatedReason = ReasonNotCollected };
            }

            bool sweepRan = bool.TryParse(CDynamicCsvRecord.GetString(row, "SweepRan"), out bool ran) && ran;
            if (!sweepRan)
            {
                return new UncountedRestorePointsSummary { NotEvaluatedReason = ReasonSweepNotRun };
            }

            return new UncountedRestorePointsSummary
            {
                Evaluated = true,
                SweepRan = true,
                GroupCount = (int)Math.Max(0, ReadWhole(row, "GroupCount")),
                RestorePointCount = (int)Math.Max(0, ReadWhole(row, "RestorePointCount")),
                SourceBytes = Math.Max(0, ReadWhole(row, "SourceBytes")),
            };
        }

        /// <summary>Reads _uncountedRestorePoints.csv from the VBR CSV folder; any read failure is "not collected".</summary>
        public static UncountedRestorePointsSummary Load()
        {
            try
            {
                return FromRows(new CCsvParser().GetDynamicUncountedRestorePoints().Cast<object>().ToList());
            }
            catch (Exception ex)
            {
                CGlobals.Logger.Warning("[UncountedRestorePoints]\tFailed to read _uncountedRestorePoints.csv: " + ex.Message + ". Treating it as not evaluated.");
                return new UncountedRestorePointsSummary { NotEvaluatedReason = ReasonNotCollected };
            }
        }

        /// <summary>
        /// The line shown in the console and the Jobs section, or null when the sweep ran and every
        /// chain it found is counted in a job.
        /// </summary>
        public string Message()
        {
            if (!this.Evaluated)
            {
                return this.NotEvaluatedReason == ReasonSweepNotRun
                    ? "Restore points that no job counts were not evaluated: the restore-point sweep did not run " +
                      "(every job is a type that skips it, or it failed). Set VHC_EXPERIMENTS=1 to check them in Orphaned & Superseded Backups."
                    : "Restore points that no job counts were not evaluated: this collection did not record them " +
                      "(it was made with an older Health Check build, or with VHC_EXPERIMENTS on).";
            }

            if (this.GroupCount <= 0)
            {
                return null;
            }

            string size = this.SourceBytes > 0
                ? FormatSize(this.SourceBytes) + " of source data"
                : "source size not available";
            string chains = this.GroupCount == 1
                ? "1 restore point chain (" + size + ") isn't"
                : this.GroupCount.ToString(CultureInfo.InvariantCulture) + " restore point chains (" + size + ") aren't";
            return chains + " counted against any job. Set VHC_EXPERIMENTS=1 to see the breakdown in Orphaned & Superseded Backups.";
        }

        private static string FormatSize(long bytes)
        {
            const double Gib = 1024d * 1024d * 1024d;
            double gb = bytes / Gib;
            if (gb >= 1024)
            {
                return (gb / 1024).ToString("0.##", CultureInfo.InvariantCulture) + " TB";
            }

            return gb >= 0.01
                ? gb.ToString("0.##", CultureInfo.InvariantCulture) + " GB"
                : "less than 0.01 GB";
        }

        private static long ReadWhole(object row, string column)
        {
            string text = CDynamicCsvRecord.GetString(row, column);
            if (long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out long whole))
            {
                return whole;
            }

            return CsvNumber.TryParse(text, out double value) ? (long)Math.Round(value) : 0;
        }
    }
}
