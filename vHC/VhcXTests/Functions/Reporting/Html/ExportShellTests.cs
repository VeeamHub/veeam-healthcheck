// Copyright (C) 2025 VeeamHub
// SPDX-License-Identifier: MIT

using VeeamHealthCheck.Functions.Reporting.Html;
using VeeamHealthCheck.Functions.Reporting.Html.Exportables;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html;

[Trait("Category", "Unit")]
public class ExportShellTests
{
    [Fact]
    public void OpenSectionCards_CollapsedAndOpenCards_OpensEveryCard()
    {
        var form = new CHtmlFormatting();
        string html = form.SectionCardStart("jobstats", "Job Statistics", false) + form.SectionCardStart("global", "Global", true);

        string exported = CHtmlExporter.OpenSectionCards(html);

        Assert.DoesNotContain("class=\"section-card\"", exported);
        Assert.Contains("id=\"jobstats\"", exported);
        Assert.Equal(2, exported.Split("class=\"section-card open\"").Length - 1);
    }

    [Fact]
    public void PageHeaderCompany_NamedHeader_ReturnsOrganization()
    {
        string html = new CHtmlFormatting().PageHeader("Contoso &amp; Partners", 7, "Veeam Backup for Microsoft 365");

        Assert.Equal("Contoso & Partners", HtmlToPptxConverter.PageHeaderCompany(html));
    }

    [Fact]
    public void PageHeaderCompany_ScrubbedHeader_ReturnsNull()
    {
        string html = new CHtmlFormatting().PageHeader(" ", 7, "Veeam Backup for Microsoft 365");

        Assert.Null(HtmlToPptxConverter.PageHeaderCompany(html));
    }

    [Fact]
    public void PageHeaderDate_Header_ReturnsGeneratedDateAndPeriod()
    {
        string html = new CHtmlFormatting().PageHeader("Org", 30, "Veeam Backup &amp; Replication");

        string? date = HtmlToPptxConverter.PageHeaderDate(html);

        Assert.NotNull(date);
        Assert.EndsWith(" | 30 Day Report", date);
        Assert.Matches(@"^[A-Z][a-z]{2} \d{1,2}, \d{4} \| ", date);
    }

    [Fact]
    public void PageHeaderParsers_NoPageHeader_ReturnNull()
    {
        Assert.Null(HtmlToPptxConverter.PageHeaderCompany("<h1>x</h1>"));
        Assert.Null(HtmlToPptxConverter.PageHeaderDate("<div class=\"meta\"><span>Generated Jan 1, 2026</span></div>"));
    }
}
