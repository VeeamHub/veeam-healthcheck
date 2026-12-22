using System.Globalization;
using System.Net;
using System.Text.RegularExpressions;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.Jobs_Info;
using VhcXTests.TestData;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html;

[Collection("GlobalState")]
public sealed class JobInfoNasSizeTests
{
    private const string NasJobName = "NAS-Orphaned-Repo-Job";
    private const string ImportFailedMessage = "Job Info Data import failed";

    [Fact]
    public void RunFullVbrReport_NasJobWithNasBackupCsvMissing_RendersJobInfoWithoutImportError()
    {
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, NasJobName);
        DeleteNasBackupCsv(report.Input);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        AssertNoImportError(report);
        Assert.Contains(NasJobName, html);
    }

    [Fact]
    public void RunFullVbrReport_NasJobAbsentFromNasBackupCsv_RendersJobInfoWithoutImportError()
    {
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, NasJobName);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        AssertNoImportError(report);
        Assert.Contains(NasJobName, html);
    }

    [Fact]
    public void RunFullVbrReport_NasJobPresentInNasBackupCsv_ShowsSizeFromCsv()
    {
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, "NAS-FileShare-Backup");

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        AssertNoImportError(report);
        Assert.Contains("512", html);
    }

    [Theory]
    [InlineData("de-DE", "256,75", "512,25", "256,75", "512,25")]
    [InlineData("en-US", "256.75", "512.25", "256.75", "512.25")]
    public void RunFullVbrReport_NasSizeWrittenInHostCulture_ShowsSameSizeInHostFormat(
        string cultureName, string csvOnDisk, string csvSource, string expectedOnDiskCell, string expectedSourceCell)
    {
        CultureInfo previousCulture = CultureInfo.CurrentCulture;
        CultureInfo previousUiCulture = CultureInfo.CurrentUICulture;
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, "NAS-FileShare-Backup");
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Name\",\"Description\",\"JobType\",\"OnDiskGB\",\"SourceGB\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"NAS-FileShare-Backup\",\"File share backup job\",\"NAS Backup\",\""
            + csvOnDisk + "\",\"" + csvSource + "\"" + Environment.NewLine);

        string html;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(cultureName);
            CultureInfo.CurrentUICulture = new CultureInfo(cultureName);
            html = WebUtility.HtmlDecode(report.Generate(scrub: false));
        }
        finally
        {
            CultureInfo.CurrentCulture = previousCulture;
            CultureInfo.CurrentUICulture = previousUiCulture;
        }

        AssertNoImportError(report);
        Match row = Assert.Single(NasRowCells.Matches(html).Cast<Match>());
        Assert.Equal(expectedSourceCell, row.Groups["source"].Value);
        Assert.Equal(expectedOnDiskCell, row.Groups["ondisk"].Value);
        Assert.DoesNotContain("25675", row.Value);
        Assert.DoesNotContain("51225", row.Value);
    }

    [Theory]
    [InlineData("en-US", "256,75", "512,25")]
    [InlineData("en-GB", "256,75", "512,25")]
    [InlineData("de-DE", "256,75", "512,25")]
    [InlineData("fr-FR", "256,75", "512,25")]
    [InlineData("en-US", "256.75", "512.25")]
    [InlineData("en-GB", "256.75", "512.25")]
    [InlineData("de-DE", "256.75", "512.25")]
    [InlineData("fr-FR", "256.75", "512.25")]
    public void RunFullVbrReport_NasCsvFromAnyMachine_ShowsSameSizeOnEveryReportHost(
        string reportCulture, string csvOnDisk, string csvSource)
    {
        CultureInfo previousCulture = CultureInfo.CurrentCulture;
        CultureInfo previousUiCulture = CultureInfo.CurrentUICulture;
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, "NAS-FileShare-Backup");
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Name\",\"Description\",\"JobType\",\"OnDiskGB\",\"SourceGB\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"NAS-FileShare-Backup\",\"File share backup job\",\"NAS Backup\",\""
            + csvOnDisk + "\",\"" + csvSource + "\"" + Environment.NewLine);

        string html;
        var host = new CultureInfo(reportCulture);
        try
        {
            CultureInfo.CurrentCulture = host;
            CultureInfo.CurrentUICulture = host;
            html = WebUtility.HtmlDecode(report.Generate(scrub: false));
        }
        finally
        {
            CultureInfo.CurrentCulture = previousCulture;
            CultureInfo.CurrentUICulture = previousUiCulture;
        }

        AssertNoImportError(report);
        Match row = Assert.Single(NasRowCells.Matches(html).Cast<Match>());
        Assert.Equal(256.75, double.Parse(row.Groups["ondisk"].Value, NumberStyles.Float, host), 9);
        Assert.Equal(512.25, double.Parse(row.Groups["source"].Value, NumberStyles.Float, host), 9);
        Assert.DoesNotContain("25675", row.Value);
        Assert.DoesNotContain("51225", row.Value);
    }

    [Theory]
    [InlineData("en-US", "256,75", "1024,5")]
    [InlineData("en-GB", "256,75", "1024,5")]
    [InlineData("de-DE", "256.75", "1024.5")]
    [InlineData("fr-FR", "256.75", "1024.5")]
    [InlineData("en-US", "256.75", "1024.5")]
    public void RunFullVbrReport_NasTotalsWithoutVmcData_SumsSizesFromAnyMachine(
        string reportCulture, string first, string second)
    {
        CultureInfo previousCulture = CultureInfo.CurrentCulture;
        CultureInfo previousUiCulture = CultureInfo.CurrentUICulture;
        using var report = new GoldenVbrReport();
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Name\",\"Description\",\"JobType\",\"OnDiskGB\",\"SourceGB\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"NAS-FileShare-Backup\",\"d\",\"NAS Backup\",\"1.5\",\"" + first + "\"" + Environment.NewLine
            + "\"ffff6666-0000-1111-2222-333366666666\",\"NAS-Archive-Backup\",\"d\",\"NAS Backup\",\"2.5\",\"" + second + "\"" + Environment.NewLine);

        string html;
        var host = new CultureInfo(reportCulture);
        try
        {
            CultureInfo.CurrentCulture = host;
            CultureInfo.CurrentUICulture = host;
            html = WebUtility.HtmlDecode(report.Generate(scrub: false));
        }
        finally
        {
            CultureInfo.CurrentCulture = previousCulture;
            CultureInfo.CurrentUICulture = previousUiCulture;
        }

        Match total = NasTotalCell.Match(html);
        Assert.True(total.Success, "NAS Backup Jobs summary table not found");
        Assert.Equal("2", total.Groups["count"].Value);
        Assert.Equal(1281.25, double.Parse(total.Groups["total"].Value, NumberStyles.Float, host), 9);
    }

    [Fact]
    public void RunFullVbrReport_NasTotalsFromGoldenCsv_SumsSourceNotOnDisk()
    {
        using var report = new GoldenVbrReport();

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        Assert.Equal("2560.00", NasTotalCell.Match(html).Groups["total"].Value);
    }

    [Theory]
    [InlineData("", "", "Not reported")]
    [InlineData("512", "", "512.00 GB (1 of 2 jobs not reported)")]
    public void RunFullVbrReport_NasSourceSizeBlank_SaysSoInsteadOfUsingOnDisk(string first, string second, string expected)
    {
        using var report = new GoldenVbrReport();
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Name\",\"JobType\",\"OnDiskGB\",\"SourceGB\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"NAS-FileShare-Backup\",\"NAS Backup\",\"77\",\"" + first + "\"" + Environment.NewLine
            + "\"ffff6666-0000-1111-2222-333366666666\",\"NAS-Archive-Backup\",\"NAS Backup\",\"88\",\"" + second + "\"" + Environment.NewLine);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        Assert.Matches("NAS Backup Jobs.*?<td[^>]*>2</td><td[^>]*>" + Regex.Escape(expected) + "</td>", html);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void RunFullVbrReport_NasShares_HaveTheirOwnJsonSectionWithMatchingHeaders(bool scrub)
    {
        using var report = new GoldenVbrReport();
        File.WriteAllText(
            Path.Combine(report.Input, "_NasShareStats.csv"),
            "ServerId,ShareType,Status,ProtectedSize,FilesCount,FoldersCount,LastCompletedBackup" + Environment.NewLine
            + "share-1,SMB,Complete,2199023255552,125000,900,2026-01-05T00:00:00" + Environment.NewLine
            + "share-2,SMB,NoCompletedBackup,,,," + Environment.NewLine);

        string html = WebUtility.HtmlDecode(report.Generate(scrub));

        using var json = System.Text.Json.JsonDocument.Parse(File.ReadAllText(report.JsonPath));
        var sections = json.RootElement.GetProperty("Sections");
        var nas = sections.GetProperty("nasWorkloads");
        string[] Cells(System.Text.Json.JsonElement row) => row.EnumerateArray().Select(c => c.GetString()!).ToArray();
        Assert.Equal(new[] { "FileShareType", "TotalShareSize", "TotalFilesCount", "TotalFoldersCount" }, Cells(nas.GetProperty("Headers")));
        Assert.Equal(new[] { "SMB", "2.00 TB", "125000", "900" }, Cells(nas.GetProperty("Rows")[0]));
        Assert.Equal(new[] { "SMB", "No completed backup", "N/A", "N/A" }, Cells(nas.GetProperty("Rows")[1]));
        Assert.DoesNotContain(sections.GetProperty("protectedWorkloads").GetProperty("Rows").EnumerateArray(), r => r[0].GetString()!.StartsWith("NAS-"));
        Assert.Contains("<td>No completed backup</td><td>N/A</td><td>N/A</td>", html);
        Assert.Contains("last completed backup", html);
    }

    [Theory]
    [InlineData(",,Unreadable,,,,", true)]
    [InlineData("", false)]
    public void RunFullVbrReport_SomeNasBackupsUnreadable_SaysTheListMayBeIncomplete(string marker, bool expected)
    {
        using var report = new GoldenVbrReport();
        File.WriteAllText(
            Path.Combine(report.Input, "_NasShareStats.csv"),
            "ServerId,ShareType,Status,ProtectedSize,FilesCount,FoldersCount,LastCompletedBackup" + Environment.NewLine
            + "share-1,SMB,Complete,2048,1,1,2026-01-05T00:00:00" + Environment.NewLine + marker + Environment.NewLine);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        Assert.Equal(expected, html.Contains("Some backups could not be read, so shares may be missing."));
    }

    private static readonly Regex NasTotalCell = new(
        "NAS Backup Jobs.*?<tr><td[^>]*>(?<count>\\d+)</td><td[^>]*>(?<total>[^<]*) GB</td></tr>",
        RegexOptions.CultureInvariant | RegexOptions.Singleline);

    private static readonly Regex NasRowCells = new(
        "<td style=\"text-align:left\">NAS-FileShare-Backup</td><td>[^<]*</td><td>(?<source>[^<]*)</td><td>(?<ondisk>[^<]*)</td>",
        RegexOptions.CultureInvariant);

    [Fact]
    public void RunFullVbrReport_NasBackupCsvWithoutSizeColumns_RendersJobInfoWithoutImportError()
    {
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, "NAS-FileShare-Backup");
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Name\",\"Description\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"NAS-FileShare-Backup\",\"File share backup job\"" + Environment.NewLine);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        AssertNoImportError(report);
        Assert.Contains("NAS-FileShare-Backup", html);
    }

    [Fact]
    public void RunFullVbrReport_NasBackupCsvWithoutNameColumn_RendersJobInfoWithoutImportError()
    {
        using var report = new GoldenVbrReport();
        AddNasJobToJobsCsv(report.Input, NasJobName);
        ReplaceNasBackupCsv(
            report.Input,
            "\"Id\",\"Description\"" + Environment.NewLine
            + "\"eeee5555-ffff-0000-1111-222255555555\",\"File share backup job\"" + Environment.NewLine);

        string html = WebUtility.HtmlDecode(report.Generate(scrub: false));

        AssertNoImportError(report);
        Assert.Contains(NasJobName, html);
    }

    private static void AssertNoImportError(GoldenVbrReport report)
    {
        string[] lines = File.ReadAllLines(Path.Combine(report.Root, "report.log"));
        int failed = Array.FindIndex(lines, line => line.Contains(ImportFailedMessage, StringComparison.Ordinal));
        string detail = failed < 0 ? string.Empty : string.Join(Environment.NewLine, lines.Skip(failed).Take(3));
        Assert.True(failed < 0, "Job Info import logged an error:" + Environment.NewLine + detail);
    }

    private static void ReplaceNasBackupCsv(string input, string content)
    {
        string path = Assert.Single(Directory.GetFiles(input, "*nasBackup.csv"));
        File.WriteAllText(path, content);
    }

    private static void DeleteNasBackupCsv(string input)
    {
        string[] files = Directory.GetFiles(input, "*nasBackup.csv");
        Assert.Single(files);
        File.Delete(files[0]);
    }

    // Appends a NasBackup row to the copied _Jobs.csv by reusing the columns of the first golden row.
    private static void AddNasJobToJobsCsv(string input, string name)
    {
        string jobsCsv = Assert.Single(Directory.GetFiles(input, "*_Jobs.csv"));
        string template = File.ReadAllLines(jobsCsv)[1];
        int afterName = template.IndexOf("\",\"", StringComparison.Ordinal);
        int afterType = template.IndexOf("\",\"", afterName + 3, StringComparison.Ordinal);
        string nasRow = "\"" + name + "\",\"NasBackup" + template.Substring(afterType);
        File.AppendAllText(jobsCsv, Environment.NewLine + nasRow + Environment.NewLine);
    }
}
