using System.Net;
using System.Text.RegularExpressions;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables;
using VhcXTests.TestData;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html;

[Collection("GlobalState")]
public sealed class JobInfoPluginTests
{
    private const string RealHeader = "Id,Name,Type,LastRun,LastResult,LastState,NextRun,TargetRepositoryId,Description,IsEnabled";
    private const string GoldenHeader = "Id,Name,Description,Type,Platform,TargetRepositoryId,ScheduleEnabled,ScheduleOptions,RetentionPolicy";
    private const string FirstName = "Private-Oracle-Job";
    private const string SecondName = "Private-SAP-Job";
    private const string Description = "Backup on private-db.example.org";

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Render_PluginCsvHeaders_ShowsJobFieldsGroupedByType(bool realHeader)
    {
        using var report = new GoldenVbrReport();
        WritePluginCsv(report.Input, realHeader);

        var tables = PluginTables(report.Generate(scrub: false));

        Assert.Equal(2, tables.Length);
        var parsed = new CCsvParser().PluginCsvParser().Single(job => job.Name == FirstName);
        Assert.Equal("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", parsed.Id);
        Assert.Contains(tables, table => table.Contains("OracleRMANBackup") &&
            table.Contains(FirstName) && table.Contains("ReFS Repository") &&
            table.Contains(Description) && table.Contains(">True</td>"));
        Assert.Contains(tables, table => table.Contains("SapBackintBackup") &&
            table.Contains(SecondName) && table.Contains("Production SOBR") &&
            table.Contains(">False</td>"));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Render_PluginCsvRows_MatchJobSummaryPluginCount(bool realHeader)
    {
        using var report = new GoldenVbrReport();
        WritePluginCsv(report.Input, realHeader);

        var tables = PluginTables(report.Generate(scrub: false));
        int rowCount = tables.Sum(table => Regex.Matches(table, "<tr>").Count - 1);

        int summaryCount = new CJobSummaryTable().JobSummaryTable()["Plugin"];
        Assert.Equal(2, summaryCount);
        Assert.Equal(summaryCount, rowCount);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Render_ScrubbedPluginCsv_AnonymizesNamesRepositoriesAndDescription(bool realHeader)
    {
        using var report = new GoldenVbrReport();
        WritePluginCsv(report.Input, realHeader);

        string[] tables = PluginTables(report.Generate(scrub: true));

        Assert.Equal(2, tables.Length);
        string html = string.Join("", tables);
        Assert.DoesNotContain(FirstName, html);
        Assert.DoesNotContain(SecondName, html);
        Assert.DoesNotContain("ReFS Repository", html);
        Assert.DoesNotContain("Production SOBR", html);
        Assert.DoesNotContain("private-db.example.org", html);
        Assert.Contains("Job_", html);
        Assert.Contains("Repository_", html);
        Assert.Contains("Item_", html);
    }

    [Fact]
    public void Render_GoldenPluginRows_GroupsJobsSharingAType()
    {
        using var report = new GoldenVbrReport();

        string table = Assert.Single(PluginTables(report.Generate(scrub: false)));
        Assert.Contains("PluginBackup", table);
        Assert.Contains("SAP-HANA-Backup", table);
        Assert.Contains("Oracle-RMAN-Backup", table);
        Assert.Equal(2, Regex.Matches(table, "<tr>").Count - 1);
    }

    [Fact]
    public void Render_MissingPluginCsv_SkipsPluginSections()
    {
        using var report = new GoldenVbrReport();
        File.Delete(Path.Combine(report.Input, "_pluginjobs.csv"));

        Assert.Empty(PluginTables(report.Generate(scrub: false)));
        Assert.Equal(0, new CJobSummaryTable().JobSummaryTable()["Plugin"]);
    }

    private static string[] PluginTables(string html) =>
        Regex.Matches(html, "<div id=\"jobTable-plugin-[^\"]+\".*?</table>", RegexOptions.Singleline)
            .Select(match => WebUtility.HtmlDecode(match.Value)).ToArray();

    private static void WritePluginCsv(string input, bool realHeader)
    {
        string content = realHeader
            ? RealHeader + "\n" +
              $"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa,{FirstName},OracleRMANBackup,,,,,22222222-2222-2222-2222-222222222222,{Description},True\n" +
              $"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb,{SecondName},SapBackintBackup,,,,,55555555-5555-5555-5555-555555555555,SAP backup,False\n"
            : GoldenHeader + "\n" +
              $"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa,{FirstName},{Description},OracleRMANBackup,OracleRman,22222222-2222-2222-2222-222222222222,True,,\n" +
              $"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb,{SecondName},SAP backup,SapBackintBackup,SapHana,55555555-5555-5555-5555-555555555555,False,,\n";
        File.WriteAllText(Path.Combine(input, "_pluginjobs.csv"), content);
    }
}
