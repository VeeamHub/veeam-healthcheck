using System.Globalization;
using System.Net;
using VeeamHealthCheck.Functions.Collection;
using VeeamHealthCheck.Shared;
using VhcXTests.TestData;

namespace VhcXTests.Functions.Reporting.Html;

/// <summary>
/// /import of a folder collected on a de-DE server (decimal commas in _Jobs.csv OnDiskGB,
/// _nasBackup.csv sizes and _CollectionManifest.csv durations) on an en-US machine must show
/// the same values as the same folder collected on an en-US server. The fixtures under
/// TestData/ImportCulture are the golden VBR CSVs with only the number format changed.
/// </summary>
[Collection("GlobalState")]
public sealed class ImportCultureTests
{
    [Theory]
    [InlineData("en-US")]
    [InlineData("en-GB")]
    public void Import_DeDeCollectedFolder_RendersSameReportAsEnUsFolder(string reportCulture)
    {
        string enUs = RenderWithFixture("en-US", reportCulture);
        string deDe = RenderWithFixture("de-DE", reportCulture);

        Assert.Contains("512.45", enUs);
        Assert.Contains("256.75", enUs);
        Assert.Contains("1281.25 GB", enUs);
        Assert.DoesNotContain("51245", deDe);
        Assert.DoesNotContain("25675", deDe);
        Assert.DoesNotContain("128125", deDe);
        Assert.Equal(enUs, deDe);
    }

    [Theory]
    [InlineData("en-US")]
    [InlineData("en-GB")]
    [InlineData("de-DE")]
    [InlineData("fr-FR")]
    public void Import_DeDeCollectedManifest_SameDurationsAsEnUsManifest(string reportCulture)
    {
        List<CCollectionManifestEntry> saved = CGlobals.CollectionManifest;
        CultureInfo previous = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(reportCulture);
            double[] enUs = LoadManifestDurations("en-US");
            double[] deDe = LoadManifestDurations("de-DE");

            Assert.Equal(new[] { 12.5, 0.03, 118.47 }, enUs);
            Assert.Equal(enUs, deDe);
        }
        finally
        {
            CultureInfo.CurrentCulture = previous;
            CGlobals.CollectionManifest = saved;
        }
    }

    private static double[] LoadManifestDurations(string fixture)
    {
        string dir = FixtureDirectory(fixture);
        new CCsvValidator(dir).LoadManifest(dir);
        return CGlobals.CollectionManifest.Select(e => Math.Round(e.DurationSeconds, 9)).ToArray();
    }

    private static string RenderWithFixture(string fixture, string reportCulture)
    {
        CultureInfo previousCulture = CultureInfo.CurrentCulture;
        CultureInfo previousUiCulture = CultureInfo.CurrentUICulture;
        using var report = new GoldenVbrReport();
        foreach (string file in Directory.GetFiles(FixtureDirectory(fixture), "*.csv"))
        {
            File.Copy(file, Path.Combine(report.Input, Path.GetFileName(file)), overwrite: true);
        }

        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(reportCulture);
            CultureInfo.CurrentUICulture = new CultureInfo(reportCulture);
            string html = WebUtility.HtmlDecode(report.Generate(scrub: false));
            return html.Replace(report.Root, "<ROOT>", StringComparison.Ordinal);
        }
        finally
        {
            CultureInfo.CurrentCulture = previousCulture;
            CultureInfo.CurrentUICulture = previousUiCulture;
        }
    }

    private static string FixtureDirectory(string name)
    {
        for (DirectoryInfo? d = new(AppContext.BaseDirectory); d != null; d = d.Parent)
        {
            string tests = Path.Combine(d.FullName, "vHC", "VhcXTests");
            if (Directory.Exists(tests))
            {
                return Path.Combine(tests, "TestData", "ImportCulture", name);
            }
        }

        throw new DirectoryNotFoundException("Cannot locate vHC/VhcXTests above AppContext.BaseDirectory.");
    }
}
