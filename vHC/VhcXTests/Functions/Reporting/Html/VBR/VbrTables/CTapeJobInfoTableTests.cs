using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.Jobs_Info;
using VeeamHealthCheck.Shared;
using VhcXTests.Functions.Reporting.CsvHandlers;
using VhcXTests.Functions.Reporting.Html.VBR.VbrTables.GeneralSettings;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VBR.VbrTables
{
    [Collection("GlobalState")]
    public class CTapeJobInfoTableTests : VbrTableScrubTestBase
    {
        private readonly bool originalScrub = CGlobals.Scrub;

        public CTapeJobInfoTableTests() : base("VhcTapeJobTableTests_")
        {
            CGlobals.Scrub = false;
        }

        [Theory]
        [InlineData(true)]
        [InlineData(false)]
        public void TapeJobTable_MixedJobTypesInReaderOrder_IncrementalEnabledShowsEachJobsOwnValue(bool fileToTapeFirst)
        {
            string[] rows = fileToTapeFirst
                ? new[] { TapeJobCsvTests.FileToTapeRow, TapeJobCsvTests.BackupToTapeRow, TapeJobCsvTests.BackupToTapeNoIncrementalRow }
                : new[] { TapeJobCsvTests.BackupToTapeRow, TapeJobCsvTests.BackupToTapeNoIncrementalRow, TapeJobCsvTests.FileToTapeRow };
            File.WriteAllLines(Path.Combine(this.VbrDir, "srv_TapeJobs.csv"), new[] { TapeJobCsvTests.ReaderHeader }.Concat(rows));

            try
            {
                string html = new CTapeJobInfoTable().TapeJobTable();

                Assert.Equal(new[] { "Job_28", "File Full", string.Empty, "File Inc", "True", "False", "True", "True", "2026-12-06 22:00:00", "Success" }, RowCells(html, "Job_28"));
                Assert.Equal(new[] { "Job_30", "Backup Full", "True", "Backup Inc", "False", "True", "False", "False", "2026-12-07 01:00:00", "Warning" }, RowCells(html, "Job_30"));
                Assert.Equal("False", RowCells(html, "Job_31")[2]);
                Assert.DoesNotContain("CBackupJob", html);
                Assert.DoesNotContain("nas01", html);
            }
            finally
            {
                CGlobals.Scrub = this.originalScrub;
            }
        }

        private static string[] RowCells(string html, string jobName)
        {
            string row = Regex.Matches(html, "<tr>(.*?)</tr>", RegexOptions.Singleline)
                .Select(m => m.Groups[1].Value)
                .Single(r => r.Contains(">" + jobName + "</td>"));
            return Regex.Matches(row, "<td[^>]*>(.*?)</td>", RegexOptions.Singleline).Select(m => m.Groups[1].Value).ToArray();
        }
    }
}
