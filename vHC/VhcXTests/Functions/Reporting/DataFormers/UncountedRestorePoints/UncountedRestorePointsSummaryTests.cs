using System;
using System.Collections.Generic;
using System.Dynamic;
using System.Globalization;
using System.Text.Json;
using VeeamHealthCheck.Functions.Reporting.DataFormers.UncountedRestorePoints;
using VeeamHealthCheck.Functions.Reporting.DataTypes;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.Jobs_Info;
using Xunit;

namespace VhcXTests.Functions.Reporting.DataFormers.UncountedRestorePoints
{
    // #334: with VHC_EXPERIMENTS off the default report says how much restore-point data no
    // job counts, or that it was not evaluated, from _uncountedRestorePoints.csv.
    [Trait("Category", "UncountedRestorePoints")]
    public class UncountedRestorePointsSummaryTests
    {
        private const long Gib = 1024L * 1024L * 1024L;

        // Lowercase member names, as CCsvParser's dynamic reader produces them.
        private static object Row(string sweepRan, string groupCount, string restorePointCount, string sourceBytes, string extraName = null)
        {
            dynamic row = new ExpandoObject();
            row.sweepran = sweepRan;
            row.groupcount = groupCount;
            row.restorepointcount = restorePointCount;
            row.sourcebytes = sourceBytes;
            if (extraName != null)
            {
                row.name = extraName;
            }

            return row;
        }

        [Fact]
        public void FromRows_NoRows_IsNotCollected()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new List<object>());

            Assert.False(summary.Evaluated);
            Assert.False(summary.SweepRan);
            Assert.Equal(UncountedRestorePointsSummary.ReasonNotCollected, summary.NotEvaluatedReason);
            Assert.Contains("not evaluated", summary.Message());
            Assert.Contains("older Health Check build", summary.Message());
        }

        [Fact]
        public void FromRows_SweepNotRun_SaysNotEvaluatedAndPointsToExperiments()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("False", "0", "0", "0") });

            Assert.False(summary.Evaluated);
            Assert.Equal(UncountedRestorePointsSummary.ReasonSweepNotRun, summary.NotEvaluatedReason);
            Assert.Contains("not evaluated", summary.Message());
            Assert.Contains("sweep did not run", summary.Message());
            Assert.Contains("VHC_EXPERIMENTS=1", summary.Message());
        }

        [Fact]
        public void FromRows_SweepRanWithChains_ReportsCountAndSourceSize()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "3", "41", (60 * Gib).ToString(CultureInfo.InvariantCulture)) });

            Assert.True(summary.Evaluated);
            Assert.True(summary.SweepRan);
            Assert.Null(summary.NotEvaluatedReason);
            Assert.Equal(3, summary.GroupCount);
            Assert.Equal(41, summary.RestorePointCount);
            Assert.Equal(60 * Gib, summary.SourceBytes);
            Assert.Equal(
                "3 restore point chains (60 GB of source data) aren't counted against any job. Set VHC_EXPERIMENTS=1 to see the breakdown in Orphaned & Superseded Backups.",
                summary.Message());
        }

        [Fact]
        public void Message_OneChain_UsesSingular()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "1", "7", (Gib + (Gib / 2)).ToString(CultureInfo.InvariantCulture)) });

            Assert.StartsWith("1 restore point chain (1.5 GB of source data) isn't counted against any job.", summary.Message());
        }

        [Fact]
        public void Message_LargeTotal_UsesTerabytes()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "12", "300", (2560 * Gib).ToString(CultureInfo.InvariantCulture)) });

            Assert.Contains("(2.5 TB of source data)", summary.Message());
        }

        [Fact]
        public void Message_NoSourceSize_SaysItIsNotAvailable()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "2", "4", "0") });

            Assert.Contains("(source size not available)", summary.Message());
        }

        [Fact]
        public void Message_SweepRanAndFoundNothing_IsNullAndRendersNoNote()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "0", "0", "0") });

            Assert.True(summary.Evaluated);
            Assert.Null(summary.Message());
            Assert.Equal(string.Empty, CJobInfoTable.RenderUncountedNote(summary));
        }

        [Fact]
        public void Message_DecimalCommaHost_StillWritesInvariantNumbers()
        {
            var previous = CultureInfo.CurrentCulture;
            try
            {
                CultureInfo.CurrentCulture = new CultureInfo("de-DE");
                var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "2", "4", (Gib + (Gib / 4)).ToString(CultureInfo.InvariantCulture)) });

                Assert.Contains("(1.25 GB of source data)", summary.Message());
            }
            finally
            {
                CultureInfo.CurrentCulture = previous;
            }
        }

        [Fact]
        public void FromRows_NegativeOrUnreadableCounts_ReadAsZero()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "-4", "abc", "") });

            Assert.Equal(0, summary.GroupCount);
            Assert.Equal(0, summary.RestorePointCount);
            Assert.Equal(0, summary.SourceBytes);
        }

        [Fact]
        public void RenderUncountedNote_Chains_IsALabelNoteInsideTheJobsSection()
        {
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "2", "9", (5 * Gib).ToString(CultureInfo.InvariantCulture)) });

            string html = CJobInfoTable.RenderUncountedNote(summary);

            Assert.StartsWith("<p class=\"label\" id=\"uncounted-restore-points\">", html);
            Assert.Contains("2 restore point chains (5 GB of source data) aren&#39;t counted against any job.", html);
            Assert.Contains("Orphaned &amp; Superseded Backups", html);
            Assert.EndsWith("</p>", html);
        }

        [Fact]
        public void RenderUncountedNote_NotCollected_StillRendersTheNotEvaluatedNote()
        {
            string html = CJobInfoTable.RenderUncountedNote(UncountedRestorePointsSummary.FromRows(new List<object>()));

            Assert.Contains("id=\"uncounted-restore-points\"", html);
            Assert.Contains("not evaluated", html);
        }

        [Fact]
        public void Message_NeverCarriesNamesFromTheRow()
        {
            // The collector writes numbers only; even if a row carried a name, the
            // message is built from fixed text and numbers, so a scrubbed report needs
            // no extra scrubbing.
            var summary = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "2", "9", (5 * Gib).ToString(CultureInfo.InvariantCulture), "prod-sql-01") });

            Assert.DoesNotContain("prod-sql-01", summary.Message());
            Assert.DoesNotContain("prod-sql-01", JsonSerializer.Serialize(summary));
        }

        [Fact]
        public void FullReportJson_CarriesTheSummaryFields_AndDefaultsToNull()
        {
            var empty = new CFullReportJson();
            Assert.Null(empty.UncountedRestorePoints);
            Assert.Contains("\"UncountedRestorePoints\":null", JsonSerializer.Serialize(empty));

            var report = new CFullReportJson
            {
                UncountedRestorePoints = UncountedRestorePointsSummary.FromRows(new[] { Row("True", "2", "9", "1234") }),
            };
            using var doc = JsonDocument.Parse(JsonSerializer.Serialize(report));
            var node = doc.RootElement.GetProperty("UncountedRestorePoints");

            Assert.True(node.GetProperty("Evaluated").GetBoolean());
            Assert.True(node.GetProperty("SweepRan").GetBoolean());
            Assert.Equal(JsonValueKind.Null, node.GetProperty("NotEvaluatedReason").ValueKind);
            Assert.Equal(2, node.GetProperty("GroupCount").GetInt32());
            Assert.Equal(9, node.GetProperty("RestorePointCount").GetInt32());
            Assert.Equal(1234, node.GetProperty("SourceBytes").GetInt64());
        }

        [Fact]
        public void FullReportJson_SweepNotRun_SaysSoForAutomatedConsumers()
        {
            var report = new CFullReportJson
            {
                UncountedRestorePoints = UncountedRestorePointsSummary.FromRows(new[] { Row("False", "0", "0", "0") }),
            };
            using var doc = JsonDocument.Parse(JsonSerializer.Serialize(report));
            var node = doc.RootElement.GetProperty("UncountedRestorePoints");

            Assert.False(node.GetProperty("Evaluated").GetBoolean());
            Assert.False(node.GetProperty("SweepRan").GetBoolean());
            Assert.Equal("SweepNotRun", node.GetProperty("NotEvaluatedReason").GetString());
        }
    }
}
