// Copyright (C) 2025 VeeamHub
// SPDX-License-Identifier: MIT
using AngleSharp.Html.Parser;
using VhcXTests.TestData;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VBR;

[Collection("GlobalState")]
public class VbrReportSectionOrderTests
{
    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public void FullReport_GoldenVbrData_SectionOrderMatchesSidebar(bool scrub, bool includeOptionalSections)
    {
        using var report = new GoldenVbrReport();
        if (includeOptionalSections)
        {
            Environment.SetEnvironmentVariable("VHC_EXPERIMENTS", "1");
            File.WriteAllText(Path.Combine(report.Input, "_CloudGateways.csv"),
                "name,description\ngw1,test gateway\n");
        }

        var doc = new HtmlParser().ParseDocument(report.Generate(scrub));
        var navIds = doc.QuerySelectorAll(".sidebar a.nav-link[href^='#']")
            .Select(link => link.GetAttribute("href")!.Substring(1))
            .ToArray();
        var sectionIds = doc.QuerySelectorAll(".section-card[id]")
            .Select(card => card.Id)
            .Where(navIds.Contains)
            .ToArray();

        Assert.NotEmpty(navIds);
        if (includeOptionalSections)
        {
            Assert.Contains("orphanedsupersededbackups", navIds);
            Assert.Contains("cloudgateways", navIds);
        }

        Assert.Equal(navIds, sectionIds);
    }
}
