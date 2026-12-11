using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.DataTypes.Tape;

namespace VhcXTests.Functions.Reporting.CsvHandlers
{
    public sealed class TapeJobCsvTests : IDisposable
    {
        internal const string ReaderHeader =
            "\"FullBackupPolicy\",\"Object\",\"ProcessIncrementalBackup\",\"ScheduleOptions\",\"WaitForBackupJobs\",\"WaitPeriod\",\"GFSScheduleOptions\",\"AlwaysCopyFromLatestFull\",\"ParallelDriveOptions\",\"EjectCurrentMedium\",\"ExportCurrentMediaSet\",\"ExportDays\",\"FullBackupMediaPool\",\"IncrementalBackupMediaPool\",\"UseHardwareCompression\",\"NotificationOptions\",\"JobScriptOptions\",\"Enabled\",\"NextRun\",\"Target\",\"Type\",\"LastResult\",\"LastState\",\"Id\",\"Name\",\"Description\"";

        internal const string FileToTapeRow =
            "\"Weekly\",\"\\\\nas01\\share\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"False\",\"True\",\"\",\"File Full\",\"File Inc\",\"True\",\"\",\"\",\"True\",\"2026-12-06 22:00:00\",\"\",\"FileToTape\",\"Success\",\"Stopped\",\"11111111-1111-1111-1111-111111111111\",\"Job_28\",\"file to tape\"";

        internal const string BackupToTapeRow =
            "\"Monthly\",\"Veeam.Backup.Core.CBackupJob\",\"True\",\"Daily at 22:00\",\"True\",\"00:30:00\",\"\",\"False\",\"\",\"True\",\"False\",\"\",\"Backup Full\",\"Backup Inc\",\"False\",\"\",\"\",\"False\",\"2026-12-07 01:00:00\",\"\",\"BackupToTape\",\"Warning\",\"Stopped\",\"22222222-2222-2222-2222-222222222222\",\"Job_30\",\"backup to tape\"";

        internal const string BackupToTapeNoIncrementalRow =
            "\"Monthly\",\"Veeam.Backup.Core.CBackupJob\",\"False\",\"Daily at 23:00\",\"True\",\"00:30:00\",\"\",\"False\",\"\",\"True\",\"False\",\"\",\"Backup Full\",\"Backup Inc\",\"False\",\"\",\"\",\"True\",\"2026-12-07 02:00:00\",\"\",\"BackupToTape\",\"Success\",\"Stopped\",\"33333333-3333-3333-3333-333333333333\",\"Job_31\",\"\"";

        private readonly string dir = Path.Combine(Path.GetTempPath(), "VhcTapeJobs_" + Guid.NewGuid().ToString("N"));

        public TapeJobCsvTests()
        {
            Directory.CreateDirectory(this.dir);
        }

        public void Dispose()
        {
            Directory.Delete(this.dir, true);
        }

        [Theory]
        [InlineData(true)]
        [InlineData(false)]
        public void GetTapeJobInfoFromCsv_MixedJobTypesInReaderOrder_ReadsEachJobsOwnValues(bool fileToTapeFirst)
        {
            string[] rows = fileToTapeFirst
                ? new[] { FileToTapeRow, BackupToTapeRow, BackupToTapeNoIncrementalRow }
                : new[] { BackupToTapeRow, BackupToTapeNoIncrementalRow, FileToTapeRow };
            this.WriteTapeJobs(ReaderHeader, rows);

            Dictionary<string, CTapeJobInfo> jobs = new CCsvParser(this.dir).GetTapeJobInfoFromCsv().ToDictionary(j => j.Name);

            Assert.Equal(3, jobs.Count);

            CTapeJobInfo file = jobs["Job_28"];
            Assert.Equal(string.Empty, file.ProcessIncrementalBackup);
            Assert.Equal("File Full", file.FullBackupMediaPool);
            Assert.Equal("File Inc", file.IncrementalBackupMediaPool);
            Assert.Equal("True", file.UseHardwareCompression);
            Assert.Equal("False", file.EjectCurrentMedium);
            Assert.Equal("True", file.ExportCurrentMediaSet);
            Assert.Equal("True", file.Enabled);
            Assert.Equal("2026-12-06 22:00:00", file.NextRun);
            Assert.Equal("Success", file.LastResult);

            CTapeJobInfo backup = jobs["Job_30"];
            Assert.Equal("True", backup.ProcessIncrementalBackup);
            Assert.Equal("Backup Full", backup.FullBackupMediaPool);
            Assert.Equal("Backup Inc", backup.IncrementalBackupMediaPool);
            Assert.Equal("False", backup.UseHardwareCompression);
            Assert.Equal("True", backup.EjectCurrentMedium);
            Assert.Equal("False", backup.ExportCurrentMediaSet);
            Assert.Equal("False", backup.Enabled);
            Assert.Equal("Warning", backup.LastResult);

            Assert.Equal("False", jobs["Job_31"].ProcessIncrementalBackup);

            foreach (CTapeJobInfo job in jobs.Values)
            {
                Assert.DoesNotContain("\\", job.ProcessIncrementalBackup);
                Assert.DoesNotContain("CBackupJob", job.ProcessIncrementalBackup);
            }
        }

        [Fact]
        public void GetTapeJobInfoFromCsv_HeaderFromFileToTapeJob_ReadsByPositionNotByName()
        {
            const string fileToTapeHeader =
                "\"FullBackupPolicy\",\"IncrementalBackupPolicy\",\"Object\",\"NdmpObject\",\"UseVss\",\"GFSMediaSetsToExport\",\"GFSScheduleOptions\",\"ParallelDriveOptions\",\"EnableFileAclChangeTracking\",\"EjectCurrentMedium\",\"ExportCurrentMediaSet\",\"ExportDays\",\"FullBackupMediaPool\",\"IncrementalBackupMediaPool\",\"UseHardwareCompression\",\"NotificationOptions\",\"JobScriptOptions\",\"Enabled\",\"NextRun\",\"Target\",\"Type\",\"LastResult\",\"LastState\",\"Id\",\"Name\",\"Description\"";
            const string fileToTapeOwnShape =
                "\"Weekly\",\"Daily\",\"\\\\nas01\\share\",\"\",\"True\",\"\",\"\",\"\",\"False\",\"False\",\"True\",\"\",\"File Full\",\"File Inc\",\"True\",\"\",\"\",\"True\",\"2026-12-06 22:00:00\",\"\",\"FileToTape\",\"Success\",\"Stopped\",\"11111111-1111-1111-1111-111111111111\",\"Job_28\",\"file to tape\"";
            this.WriteTapeJobs(fileToTapeHeader, new[] { fileToTapeOwnShape });

            CTapeJobInfo job = Assert.Single(new CCsvParser(this.dir).GetTapeJobInfoFromCsv());

            Assert.Equal("\\\\nas01\\share", job.ProcessIncrementalBackup);
        }

        private void WriteTapeJobs(string header, IEnumerable<string> rows)
        {
            File.WriteAllLines(Path.Combine(this.dir, "srv_TapeJobs.csv"), new[] { header }.Concat(rows));
        }
    }
}
