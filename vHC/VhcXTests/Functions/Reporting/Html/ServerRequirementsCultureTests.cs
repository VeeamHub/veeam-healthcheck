using System.Globalization;
using System.Net;
using VhcXTests.TestData;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html;

[Collection("GlobalState")]
public sealed class ServerRequirementsCultureTests
{
    private const string Header =
        "\"Server\",\"Type\",\"Required Cores\",\"Available Cores\",\"Required RAM (GB)\",\"Available RAM (GB)\",\"Concurrent Tasks\",\"Suggested Tasks\",\"Names\"\r\n";

    [Theory]
    [InlineData("en-US", "6.5")]
    [InlineData("en-US", "6,5")]
    [InlineData("de-DE", "6,5")]
    [InlineData("de-DE", "6.5")]
    public void RequirementsTable_SuggestedTasksFromAnyMachine_WarnsWhenOverSubscribed(string reportCulture, string suggested)
    {
        string row = RenderRow(reportCulture, "4", "16", "8", "32", "10", suggested);

        Assert.Contains("class=\"cell-danger\">10</td>", row);
    }

    [Theory]
    [InlineData("en-US", "12.5")]
    [InlineData("en-US", "12,5")]
    [InlineData("de-DE", "12,5")]
    [InlineData("de-DE", "12.5")]
    public void RequirementsTable_RequiredRamFromAnyMachine_NoWarningWhenItFits(string reportCulture, string requiredRam)
    {
        string row = RenderRow(reportCulture, "4", "16", requiredRam, "16", "2", "6");

        Assert.DoesNotContain("cell-danger", row);
    }

    private static string RenderRow(
        string reportCulture, string reqCores, string availCores, string reqRam, string availRam, string concurrent, string suggested)
    {
        CultureInfo previous = CultureInfo.CurrentCulture;
        CultureInfo previousUi = CultureInfo.CurrentUICulture;
        using var report = new GoldenVbrReport();
        string csv = Header + string.Join(
            ",",
            new[] { "probe-srv", "Proxy", reqCores, availCores, reqRam, availRam, concurrent, suggested, "probe-srv" }.Select(c => "\"" + c + "\"")) + "\r\n";
        File.WriteAllText(Path.Combine(report.Input, "localhost_AllServersRequirementsComparison.csv"), csv);
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(reportCulture);
            CultureInfo.CurrentUICulture = new CultureInfo(reportCulture);
            string html = WebUtility.HtmlDecode(report.Generate(scrub: false));
            int start = html.IndexOf("probe-srv", StringComparison.Ordinal);
            Assert.True(start >= 0, "probe-srv row not rendered");
            int end = html.IndexOf("</tr>", start, StringComparison.Ordinal);
            return html.Substring(start, end - start);
        }
        finally
        {
            CultureInfo.CurrentCulture = previous;
            CultureInfo.CurrentUICulture = previousUi;
        }
    }
}
