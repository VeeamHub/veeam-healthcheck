// Copyright (C) 2025 VeeamHub
// SPDX-License-Identifier: MIT

using System.Text.RegularExpressions;
using AngleSharp.Dom;
using AngleSharp.Html.Parser;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VB365;

[Trait("Category", "Unit")]
[Collection("GlobalState")]
public class Vb365ReportShellTests : IClassFixture<Vb365CompiledReportFixture>
{
    private static readonly string[] CollapsedIds = { "jobstats", "procstats", "jobsessions" };

    private readonly Vb365CompiledReportFixture report;

    public Vb365ReportShellTests(Vb365CompiledReportFixture report) => this.report = report;

    private IDocument Doc => new HtmlParser().ParseDocument(this.report.Html);

    [Fact]
    public void CompileReport_FixtureData_HasExactlyOneBodyAndClosesTheDocument()
    {
        Assert.Single(Regex.Matches(this.report.Html, "<body\\b"));
        Assert.EndsWith("</body></html>", this.report.Html.TrimEnd());
    }

    [Fact]
    public void CompileReport_FixtureData_RendersSidebarMainHeaderToolbarAndFooter()
    {
        var doc = this.Doc;
        Assert.NotNull(doc.QuerySelector("nav.sidebar"));
        Assert.NotNull(doc.QuerySelector("main.main"));
        var header = doc.QuerySelector("main.main .page-header");
        Assert.NotNull(header);
        Assert.Contains("Veeam Backup for Microsoft 365", header!.TextContent);
        Assert.NotNull(doc.QuerySelector(".toolbar button[onclick='toggleAll()']"));
        Assert.Contains("vHC Version:", doc.QuerySelector("footer")?.TextContent ?? string.Empty);
    }

    [Fact]
    public void CompileReport_FixtureData_HasNoLegacyMarkup()
    {
        string html = this.report.Html;

        Assert.DoesNotContain("image-container", html);
        Assert.DoesNotContain("onclick=\"test()\"", html);
        Assert.DoesNotContain("<h1><u>", html);
        Assert.DoesNotContain("<table border=\"1\">", html);
    }

    [Fact]
    public void CompileReport_FixtureData_EveryNavLinkResolvesToASectionCard()
    {
        var doc = this.Doc;
        string[] targets = doc.QuerySelectorAll("nav.sidebar a[href^='#']").Select(a => a.GetAttribute("href")!.Substring(1)).ToArray();

        Assert.NotEmpty(targets);
        string[] dead = targets.Where(id => doc.QuerySelector($"div.section-card[id='{id}']") == null).ToArray();
        Assert.True(dead.Length == 0, "Nav links without a section card: " + string.Join(", ", dead));
    }

    [Fact]
    public void CompileReport_FixtureData_StatisticsCardsStartCollapsedAndOthersOpen()
    {
        var cards = this.Doc.QuerySelectorAll("div.section-card[id]").ToList();

        Assert.NotEmpty(cards);
        foreach (var card in cards)
        {
            bool open = card.ClassList.Contains("open");
            Assert.True(CollapsedIds.Contains(card.Id) ? !open : open, card.Id + (open ? " is open" : " is collapsed"));
            Assert.NotNull(card.QuerySelector(".section-header[onclick]"));
        }

        Assert.All(CollapsedIds, id => Assert.Contains(cards, c => c.Id == id));
        Assert.DoesNotContain("style=\"display: none\"", this.report.Html);
    }

    [Fact]
    public void CompileReport_FixtureData_KpiRowSitsBetweenPageHeaderAndToolbar()
    {
        var header = this.Doc.QuerySelector("main.main .page-header");
        var kpi = header?.NextElementSibling;

        Assert.NotNull(kpi);
        Assert.True(kpi!.ClassList.Contains("kpi-row"), "element after .page-header: " + kpi.ClassName);
        Assert.True(kpi.NextElementSibling?.ClassList.Contains("toolbar") == true);
        string[] labels = kpi.QuerySelectorAll(".kpi-card .kpi-label").Select(e => e.TextContent).ToArray();
        Assert.Equal(new[] { "Organizations", "Backup Jobs", "Job Session Success", "Protected Users", "License Use", "Repositories" }, labels);
    }

    [Fact]
    public void CompileReport_Scrubbed_KpiRowCarriesNoNamesAndMatchesTheOriginal()
    {
        string original = KpiRowText(this.report.Html);
        string scrubbed = KpiRowText(this.report.ScrubbedHtml);

        Assert.DoesNotContain("contoso", scrubbed, StringComparison.OrdinalIgnoreCase);
        Assert.Equal(original, scrubbed);
    }

    [Fact]
    public void CompileReport_FixtureData_RepositoriesCardToneMatchesTableDangerCells()
    {
        var doc = this.Doc;
        var table = doc.QuerySelector("div.section-card#repos table");
        Assert.NotNull(table);
        var headers = table!.QuerySelectorAll("thead th").Select(th => th.TextContent.Trim()).ToList();
        int stateCol = headers.IndexOf(VeeamHealthCheck.Resources.Localization.VB365.Vb365ResourceHandler.RepoColumn8);
        Assert.True(stateCol >= 0, "State column not found in: " + string.Join(", ", headers));
        int dangerRows = table.QuerySelectorAll("tbody tr")
            .Count(tr => tr.Children.ElementAtOrDefault(stateCol)?.ClassList.Contains("cell-danger") == true);

        var card = doc.QuerySelectorAll(".kpi-row .kpi-card")
            .Single(c => c.QuerySelector(".kpi-label")?.TextContent == "Repositories");
        string note = card.QuerySelector(".kpi-sub")?.TextContent ?? string.Empty;

        Assert.True(dangerRows > 0, "golden fixture has no danger repo state");
        Assert.True(card.ClassList.Contains("kpi-card--danger"), "Repositories card is " + card.ClassName + " with " + dangerRows + " danger rows");
        Assert.EndsWith(dangerRows + " need attention", note);
    }

    private static string KpiRowText(string html) =>
        new HtmlParser().ParseDocument(html).QuerySelector(".kpi-row")?.TextContent ?? throw new Xunit.Sdk.XunitException("no .kpi-row");
}
