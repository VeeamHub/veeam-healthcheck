// Copyright (C) 2025 VeeamHub
// SPDX-License-Identifier: MIT

using AngleSharp.Html.Parser;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Functions.Reporting.Html.VB365;
using VeeamHealthCheck.Functions.Reporting.Html.VBR;
using VhcXTests.TestData;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.Shared;

[Trait("Category", "Unit")]
public class KpiRowTests
{
    [Fact]
    public void KpiRow_Cards_RendersSharedClassesAndEncodesText()
    {
        string html = new CHtmlFormatting().KpiRow(new[]
        {
            new KpiCard("A&B", "<1>", "note \"x\"", KpiTone.Danger),
            new KpiCard("Ok", "5", "fine", KpiTone.Green),
        });
        var row = new HtmlParser().ParseDocument(html).QuerySelector("div.kpi-row")!;

        Assert.Equal(2, row.Children.Length);
        Assert.Equal("kpi-card kpi-card--danger", row.Children[0].ClassName);
        Assert.Equal("kpi-card kpi-card--green", row.Children[1].ClassName);
        Assert.Equal("A&B", row.QuerySelector(".kpi-content .kpi-label")!.TextContent);
        Assert.Equal("<1>", row.QuerySelector(".kpi-content .kpi-value")!.TextContent);
        Assert.Equal("note \"x\"", row.QuerySelector(".kpi-content .kpi-sub")!.TextContent);
        Assert.DoesNotContain("<1>", html);
    }

    [Fact]
    public void Safe_BuilderThrows_ReturnsNotAvailableCard()
    {
        var card = KpiMath.Safe("Jobs", () => throw new InvalidOperationException("boom"));

        Assert.Equal("N/A", card.Value);
        Assert.Equal(KpiTone.Info, card.Tone);
        Assert.Equal("Jobs", card.Label);
    }

    [Fact]
    public void License_MultipleRows_SumsEveryRowInsteadOfTakingTheLast()
    {
        var card = CVbrKpiRow.License(new[]
        {
            ("500", "287", "", ""),
            ("100", "13", "", ""),
            ("n/a", "40", "", ""),
        });

        Assert.Equal("50%", card.Value);
        Assert.Equal("300 / 600 instances", card.Note);
        Assert.Equal(KpiTone.Green, card.Tone);
    }

    [Fact]
    public void License_NoInstances_FallsBackToSockets()
    {
        var card = CVbrKpiRow.License(new[] { ("0", "0", "16", "15"), ("", "", "4", "4") });

        Assert.Equal("95%", card.Value);
        Assert.Equal("19 / 20 sockets", card.Note);
        Assert.Equal(KpiTone.Warning, card.Tone);
    }

    [Fact]
    public void Builders_MissingData_ReturnNotAvailable()
    {
        Assert.All(
            new[]
            {
                CVbrKpiRow.Jobs(new Dictionary<string, int>()),
                CVbrKpiRow.Protected(0, 0),
                CVbrKpiRow.Repositories(0, 0, 0, 0),
                CVbrKpiRow.License(Array.Empty<(string, string, string, string)>()),
                CVbrKpiRow.SecurityScore(Array.Empty<string>()),
                KpiMath.SessionSuccess("Session Success", Array.Empty<string>(), "in the last 7 days"),
                CVb365KpiRow.Organizations(Array.Empty<string>()),
                CVb365KpiRow.Jobs(Array.Empty<string>()),
                CVb365KpiRow.ProtectedUsers(Array.Empty<(string, string)>()),
                CVb365KpiRow.License(null!),
                CVb365KpiRow.Repositories(null!, 0),
            },
            card =>
            {
                Assert.Equal("N/A", card.Value);
                Assert.Equal(KpiTone.Info, card.Tone);
                Assert.False(string.IsNullOrWhiteSpace(card.Note));
            });
    }

    [Theory]
    [InlineData(19, 1, 0, "95%", "Green")]
    [InlineData(8, 1, 1, "80%", "Warning")]
    [InlineData(1, 1, 2, "25%", "Danger")]
    public void SessionSuccess_StatusMix_ScoresSuccessShare(int success, int warning, int failed, string value, string tone)
    {
        var statuses = Enumerable.Repeat("Success", success).Concat(Enumerable.Repeat("Warning", warning)).Concat(Enumerable.Repeat("Failed", failed));

        var card = KpiMath.SessionSuccess("Session Success", statuses, "collected");

        Assert.Equal(value, card.Value);
        Assert.Equal(tone, card.Tone.ToString());
        Assert.Contains(warning + " warning", card.Note);
        Assert.Contains(failed + " failed", card.Note);
    }

    [Fact]
    public void Vb365ProtectedUsers_StaleAndMissing_CountAsUnprotected()
    {
        var rows = Enumerable.Repeat(("True", "False"), 8).Append(("False", "False")).Append(("True", "True"));

        var card = CVb365KpiRow.ProtectedUsers(rows);

        Assert.Equal("8 / 10", card.Value);
        Assert.Equal("1 without backup · 1 stale", card.Note);
        Assert.Equal(KpiTone.Warning, card.Tone);
    }

    [Fact]
    public void Vb365Repositories_OutOfSync_IsDanger()
    {
        var card = CVb365KpiRow.Repositories(new[] { "Healthy", "Out of Sync" }, 1);

        Assert.Equal("3", card.Value);
        Assert.Equal(KpiTone.Danger, card.Tone);
        Assert.Contains("1 need attention", card.Note);
    }

    [Fact]
    public void Vb365Repositories_CollectorStates_AreDanger()
    {
        var card = CVb365KpiRow.Repositories(new[] { "Healthy", "Out of Sync, Out of Date", "Invalid: path missing", "Invalid: Repository path is not available" }, 0);

        Assert.Equal("4", card.Value);
        Assert.Equal(KpiTone.Danger, card.Tone);
        Assert.EndsWith("3 need attention", card.Note);
    }

    [Fact]
    public void Vb365Repositories_OutOfDateOnly_StaysGreen()
    {
        var card = CVb365KpiRow.Repositories(new[] { "Healthy", "Out of Date" }, 0);

        Assert.Equal(KpiTone.Green, card.Tone);
        Assert.DoesNotContain("need attention", card.Note);
    }
}

[Trait("Category", "Unit")]
[Collection("GlobalState")]
public class VbrKpiRowReportTests
{
    [Fact]
    public void RunFullVbrReport_GoldenImport_KpiRowFollowsPageHeaderAndPrecedesToolbar()
    {
        using var report = new GoldenVbrReport();
        var doc = new HtmlParser().ParseDocument(report.Generate(scrub: false));

        var kpi = doc.QuerySelector("main.main .page-header")?.NextElementSibling;
        Assert.NotNull(kpi);
        Assert.True(kpi!.ClassList.Contains("kpi-row"));
        Assert.True(kpi.NextElementSibling?.ClassList.Contains("toolbar") == true);
        Assert.Single(doc.QuerySelectorAll(".kpi-row"));
        Assert.Single(doc.QuerySelectorAll(".toolbar"));
        string[] labels = kpi.QuerySelectorAll(".kpi-label").Select(e => e.TextContent).ToArray();
        Assert.Equal(new[] { "Jobs", "Protected Workloads", "Session Success", "Repositories", "License Use", "Security Score" }, labels);
        Assert.Contains(kpi.QuerySelectorAll(".kpi-card"), c => c.QuerySelector(".kpi-label")!.TextContent == "License Use" && c.QuerySelector(".kpi-value")!.TextContent == "57%" && c.QuerySelector(".kpi-sub")!.TextContent == "287 / 500 instances");
    }

    [Fact]
    public void RunFullVbrReport_ScrubbedGoldenImport_KpiRowMatchesOriginalAndHasNoNames()
    {
        using var report = new GoldenVbrReport();
        string original = new HtmlParser().ParseDocument(report.Generate(scrub: false)).QuerySelector(".kpi-row")!.TextContent;
        string scrubbed = new HtmlParser().ParseDocument(report.Generate(scrub: true)).QuerySelector(".kpi-row")!.TextContent;

        Assert.Equal(original, scrubbed);
        Assert.DoesNotContain("Test Organization", scrubbed);
        Assert.DoesNotContain("golden-fixture-server", scrubbed);
    }
}
