using System.Globalization;
using VeeamHealthCheck.Functions.Collection;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Shared;

namespace VhcXTests.Functions.Reporting.CsvHandlers
{
    [Collection("GlobalState")]
    public sealed class CsvNumberReaderTests : IDisposable
    {
        private readonly string dir = Path.Combine(Path.GetTempPath(), "VhcCsvNumber_" + Guid.NewGuid().ToString("N"));
        private readonly CultureInfo culture = CultureInfo.CurrentCulture;
        private readonly List<CCollectionManifestEntry> manifest = CGlobals.CollectionManifest;

        public CsvNumberReaderTests()
        {
            Directory.CreateDirectory(this.dir);
        }

        public void Dispose()
        {
            CultureInfo.CurrentCulture = this.culture;
            CGlobals.CollectionManifest = this.manifest;
            Directory.Delete(this.dir, true);
        }

        public static IEnumerable<object[]> JobCells()
        {
            foreach (string host in CsvNumberTests.HostCultures)
            {
                yield return new object[] { host, "150,25", 150.25 };
                yield return new object[] { host, "150.25", 150.25 };
                yield return new object[] { host, "1234567,5", 1234567.5 };
                yield return new object[] { host, "1,234", 1.234 };
                yield return new object[] { host, "512", 512.0 };
            }
        }

        [Theory]
        [MemberData(nameof(JobCells))]
        public void JobsCsv_OnDiskGbWrittenInAnyCulture_ReadsSameValueOnEveryHost(string hostCulture, string raw, double expected)
        {
            this.WriteJobsCsv(raw, "1099511627776");
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            CJobCsvInfos job = this.ReadJobs().Single();

            Assert.Equal(expected, job.OnDiskGB!.Value, 9);
            Assert.Equal(1099511627776d, job.OriginalSize!.Value);
        }

        [Theory]
        [InlineData("en-US", "1,234,567", 1234567.0)]
        [InlineData("de-DE", "1,234,567", 1234567.0)]
        [InlineData("en-US", "1,234.5", 1234.5)]
        [InlineData("de-DE", "1,234.5", 1234.5)]
        public void JobsCsv_ShapeCsvNumberRejects_FallsBackToInvariantRead(string hostCulture, string raw, double expected)
        {
            Assert.False(CsvNumber.TryParse(raw, out double _));
            this.WriteJobsCsv(raw, raw);
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            CJobCsvInfos job = Assert.Single(new CCsvParser(this.dir).JobCsvParser());

            Assert.Equal(expected, job.OnDiskGB!.Value, 9);
            Assert.Equal(expected, job.OriginalSize!.Value, 9);
        }

        [Theory]
        [InlineData("en-US")]
        [InlineData("de-DE")]
        public void JobsCsv_OnDiskGbBlank_StaysNull(string hostCulture)
        {
            this.WriteJobsCsv(string.Empty, string.Empty);
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            CJobCsvInfos job = this.ReadJobs().Single();

            Assert.Null(job.OnDiskGB);
            Assert.Null(job.OriginalSize);
        }

        [Theory]
        [InlineData("en-US", "12,5")]
        [InlineData("en-GB", "12,5")]
        [InlineData("de-DE", "12.5")]
        [InlineData("fr-FR", "12.5")]
        [InlineData("en-US", "12.5")]
        [InlineData("de-DE", "12,5")]
        public void ComplianceMetaCsv_ScanDurationInAnyCulture_ReadsSameValue(string hostCulture, string raw)
        {
            File.WriteAllText(
                Path.Combine(this.dir, "srv_SecurityComplianceMeta.csv"),
                "\"ScanStartedAt\",\"ScanCompletedAt\",\"ScanDurationSeconds\",\"ScanStatus\"\n"
                + "\"2026-03-07T14:05:09.0000000Z\",\"2026-03-07T14:05:21.5000000Z\",\"" + raw + "\",\"Completed\"\n");
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            using var reader = new CCsvReader().FileFinder("SecurityComplianceMeta", this.dir);
            CComplianceMetaCsv meta = reader.GetRecords<CComplianceMetaCsv>().Single();

            Assert.Equal(12.5, meta.ScanDurationSeconds, 9);
        }

        [Theory]
        [InlineData("en-US", "12,5", "0,03")]
        [InlineData("en-GB", "12,5", "0,03")]
        [InlineData("fr-FR", "12.5", "0.03")]
        [InlineData("de-DE", "12.5", "0.03")]
        [InlineData("de-DE", "12,5", "0,03")]
        public void CollectionManifest_DurationInAnyCulture_ReadsSameValue(string hostCulture, string first, string second)
        {
            File.WriteAllText(
                Path.Combine(this.dir, "srv_CollectionManifest.csv"),
                "\"Name\",\"Success\",\"DurationSeconds\",\"Error\",\"Timestamp\"\n"
                + "\"Get-VhcJob\",\"True\",\"" + first + "\",,\"2026-03-07T14:05:09\"\n"
                + "\"Get-VhcServer\",\"False\",\"" + second + "\",\"boom\",\"2026-03-07T14:05:10\"\n");
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            new CCsvValidator(this.dir).LoadManifest(this.dir);

            Assert.Equal(new[] { 12.5, 0.03 }, CGlobals.CollectionManifest.Select(e => Math.Round(e.DurationSeconds, 9)));
            Assert.Equal(new[] { true, false }, CGlobals.CollectionManifest.Select(e => e.Success));
        }

        [Theory]
        [InlineData("en-US")]
        [InlineData("de-DE")]
        public void TypedRead_DoubleDecimalAndNullables_UseTheSameRule(string hostCulture)
        {
            File.WriteAllText(
                Path.Combine(this.dir, "srv_Probe.csv"),
                "\"Dbl\",\"NDbl\",\"Dec\",\"NDec\"\n"
                + "\"256,75\",\"256,75\",\"256,75\",\"256,75\"\n"
                + "\"1.5\",\"\",\"1.5\",\"\"\n");
            CultureInfo.CurrentCulture = new CultureInfo(hostCulture);

            using var reader = new CCsvReader().FileFinder("Probe", this.dir);
            List<ProbeRow> rows = reader.GetRecords<ProbeRow>().ToList();

            Assert.Equal(256.75, rows[0].Dbl, 9);
            Assert.Equal(256.75, rows[0].NDbl!.Value, 9);
            Assert.Equal(256.75m, rows[0].Dec);
            Assert.Equal(256.75m, rows[0].NDec);
            Assert.Equal(1.5, rows[1].Dbl, 9);
            Assert.Null(rows[1].NDbl);
            Assert.Equal(1.5m, rows[1].Dec);
            Assert.Null(rows[1].NDec);
        }

        [Fact]
        public void TypedRead_TextThatIsNotANumber_KeepsCsvHelpersOwnHandling()
        {
            File.WriteAllText(
                Path.Combine(this.dir, "srv_Probe.csv"),
                "\"Dbl\",\"NDbl\",\"Dec\",\"NDec\"\n"
                + "\"N/A\",\"N/A\",\"N/A\",\"N/A\"\n");

            using var reader = new CCsvReader().FileFinder("Probe", this.dir);

            Assert.Throws<CsvHelper.TypeConversion.TypeConverterException>(() => reader.GetRecords<ProbeRow>().ToList());
        }

        private void WriteJobsCsv(string onDiskGb, string originalSize)
        {
            string[] golden = File.ReadAllLines(Path.Combine(GoldenVbrDirectory(), "_Jobs.csv"));
            string[] header = golden[0].Trim('"').Split("\",\"");
            string[] row = golden[1].Trim('"').Split("\",\"");
            Assert.Equal("OriginalSize", header[13]);
            Assert.Equal("OnDiskGB", header[35]);
            row[13] = originalSize;
            row[35] = onDiskGb;
            File.WriteAllText(
                Path.Combine(this.dir, "srv_Jobs.csv"),
                golden[0] + "\n" + string.Join(",", row.Select(c => "\"" + c + "\"")) + "\n");
        }

        private static string GoldenVbrDirectory()
        {
            for (DirectoryInfo? d = new(AppContext.BaseDirectory); d != null; d = d.Parent)
            {
                string product = Path.Combine(d.FullName, "vHC", "HC_Reporting");
                if (Directory.Exists(product))
                {
                    return Path.Combine(product, "Tools", "GoldenBaselines", "VBRConfig");
                }
            }

            throw new DirectoryNotFoundException("Cannot locate vHC/HC_Reporting above AppContext.BaseDirectory.");
        }

        private List<CJobCsvInfos> ReadJobs()
        {
            using var reader = new CCsvReader().FileFinder("Jobs", this.dir);
            return reader.GetRecords<CJobCsvInfos>().ToList();
        }

        public sealed class ProbeRow
        {
            public double Dbl { get; set; }

            public double? NDbl { get; set; }

            public decimal Dec { get; set; }

            public decimal? NDec { get; set; }
        }
    }
}
