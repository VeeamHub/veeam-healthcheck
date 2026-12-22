using System.Globalization;

namespace VhcXTests.Functions.Reporting.Html.VB365
{
    [Collection("GlobalState")]
    public class Vb365FormattedSizeTests
    {
        private const string GoldenLocalSizes = "\"20.000 TB\",\"8.250 TB (0.00 %)\"";
        private const string GoldenObjectSizes = "\"1,024.00 TB\",\"512.25 TB\",\"511.75 TB\"";

        [Theory]
        [InlineData("en-US", "1.024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("en-GB", "1.024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("de-DE", "1.024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("fr-FR", "1.024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("en-US", "1 024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("de-DE", "1 024,000 TB", "40,960 TB (4,00 %)")]
        [InlineData("en-US", "1,024.000 TB", "40.960 TB (4.00 %)")]
        [InlineData("de-DE", "1,024.000 TB", "40.960 TB (4.00 %)")]
        public void LocalRepositories_LowFreeSpaceFromAnyMachine_ShadesFreeCellDanger(string reportCulture, string capacity, string free)
        {
            string html = Render(reportCulture, "LocalRepositories.csv", GoldenLocalSizes, "\"" + capacity + "\",\"" + free + "\"");

            string freeCell = FindCell(Vb365ReportHarness.Section(html, "repos"), "Contoso-Primary-Repo", free);
            Assert.Contains("cell-danger", freeCell);
        }

        [Theory]
        [InlineData("en-US", "1.024,000 TB", "512,000 TB (50,00 %)")]
        [InlineData("de-DE", "1,024.000 TB", "512.000 TB (50.00 %)")]
        [InlineData("fr-FR", "1 024,000 TB", "512,000 TB (50,00 %)")]
        public void LocalRepositories_HalfFreeFromAnyMachine_NotShaded(string reportCulture, string capacity, string free)
        {
            string html = Render(reportCulture, "LocalRepositories.csv", GoldenLocalSizes, "\"" + capacity + "\",\"" + free + "\"");

            string freeCell = FindCell(Vb365ReportHarness.Section(html, "repos"), "Contoso-Primary-Repo", free);
            Assert.DoesNotContain("cell-danger", freeCell);
            Assert.DoesNotContain("cell-warning", freeCell);
        }

        [Theory]
        [InlineData("en-US", "en-US")]
        [InlineData("ar-SA", "en-US")]
        [InlineData("ar-SA", "de-DE")]
        [InlineData("fa-IR", "en-US")]
        public void LocalRepositories_TenPercentFreeFromAnyCollectorCulture_NotShaded(string collectorCulture, string reportCulture)
        {
            var collector = new CultureInfo(collectorCulture);
            string capacity = 29000d.ToString("#,##0.000 TB", collector);
            string free = 2999d.ToString("#,##0.000 TB", collector) + " (" + (2999d / 29000d).ToString("#,##0.00 %", collector) + ")";

            string html = Render(reportCulture, "LocalRepositories.csv", GoldenLocalSizes, "\"" + capacity + "\",\"" + free + "\"");

            string freeCell = FindCell(Vb365ReportHarness.Section(html, "repos"), "Contoso-Primary-Repo", free);
            Assert.DoesNotContain("cell-danger", freeCell);
            Assert.DoesNotContain("cell-warning", freeCell);
        }

        [Theory]
        [InlineData("ar-SA", "en-US")]
        [InlineData("ar-SA", "de-DE")]
        [InlineData("fa-IR", "en-US")]
        public void LocalRepositories_LowFreeSpaceFromArabicScriptCollector_ShadesFreeCellDanger(string collectorCulture, string reportCulture)
        {
            var collector = new CultureInfo(collectorCulture);
            string capacity = 1024d.ToString("#,##0.000 TB", collector);
            string free = 40.96d.ToString("#,##0.000 TB", collector) + " (" + (40.96d / 1024d).ToString("#,##0.00 %", collector) + ")";

            string html = Render(reportCulture, "LocalRepositories.csv", GoldenLocalSizes, "\"" + capacity + "\",\"" + free + "\"");

            string freeCell = FindCell(Vb365ReportHarness.Section(html, "repos"), "Contoso-Primary-Repo", free);
            Assert.Contains("cell-danger", freeCell);
        }

        [Theory]
        [InlineData("en-US", "1.024,00 TB", "983,04 TB", "40,96 TB")]
        [InlineData("en-GB", "1.024,00 TB", "983,04 TB", "40,96 TB")]
        [InlineData("de-DE", "1.024,00 TB", "983,04 TB", "40,96 TB")]
        [InlineData("fr-FR", "1 024,00 TB", "983,04 TB", "40,96 TB")]
        [InlineData("en-US", "1,024.00 TB", "983.04 TB", "40.96 TB")]
        [InlineData("de-DE", "1,024.00 TB", "983.04 TB", "40.96 TB")]
        [InlineData("fr-FR", "1,024.00 TB", "983.04 TB", "40.96 TB")]
        public void ObjectRepositories_LowFreeSpaceFromAnyMachine_ShadesFreeCellDanger(
            string reportCulture, string sizeLimit, string used, string free)
        {
            string html = Render(reportCulture, "ObjectRepositories.csv", GoldenObjectSizes, "\"" + sizeLimit + "\",\"" + used + "\",\"" + free + "\"");

            string freeCell = FindCell(Vb365ReportHarness.Section(html, "objrepo"), "contoso-archive-bucket", free);
            Assert.Contains("cell-danger", freeCell);
        }

        private static string Render(string reportCulture, string csv, string golden, string replacement)
        {
            CultureInfo previous = CultureInfo.CurrentCulture;
            using var h = new Vb365ReportHarness();
            h.Edit(csv, s =>
            {
                Assert.Contains(golden, s);
                return s.Replace(golden, replacement);
            });
            try
            {
                CultureInfo.CurrentCulture = new CultureInfo(reportCulture);
                return h.CompileReport();
            }
            finally
            {
                CultureInfo.CurrentCulture = previous;
            }
        }

        private static string FindCell(string section, string rowName, string cellText)
        {
            List<string> row = Assert.Single(
                Vb365ReportHarness.Rows(section),
                cells => cells.Any(c => Vb365ReportHarness.CellText(c) == rowName));
            return Assert.Single(row, c => System.Net.WebUtility.HtmlDecode(Vb365ReportHarness.CellText(c)) == cellText);
        }
    }
}
