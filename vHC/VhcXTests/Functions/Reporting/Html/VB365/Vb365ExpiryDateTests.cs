// Copyright (C) 2025 VeeamHub
// SPDX-License-Identifier: MIT

using System;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.Html.VB365;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VB365
{
    /// <summary>
    /// Issue #318: expiry shading must not depend on the machine's date format.
    /// Each test pins a culture so a month-first CI runner still exercises the day-first path.
    /// </summary>
    [Trait("Category", "Unit")]
    [Collection("GlobalState")]
    public class Vb365ExpiryDateTests
    {
        private static readonly DateTime Now = new DateTime(2026, 12, 4, 12, 0, 0);

        [Theory]
        [InlineData("en-US")]
        [InlineData("en-NZ")]
        [InlineData("de-DE")]
        public void TryParseExpiryDate_IsoDate_ParsesSameDateInEveryCulture(string culture)
        {
            using var scope = new CultureScope(culture);

            Assert.True(CM365Tables.TryParseExpiryDate("2027-03-04", out DateTime expiry));
            Assert.Equal(new DateTime(2027, 3, 4), expiry);
        }

        [Theory]
        [InlineData("01/15/2020", 2020, 1, 15)]
        [InlineData("12/31/2099", 2099, 12, 31)]
        public void TryParseExpiryDate_LegacyMonthFirstDateWithDayAbove12_ParsesOnDayFirstCulture(string value, int year, int month, int day)
        {
            using var scope = new CultureScope("en-NZ");

            Assert.True(CM365Tables.TryParseExpiryDate(value, out DateTime expiry));
            Assert.Equal(new DateTime(year, month, day), expiry.Date);
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        [InlineData("   ")]
        [InlineData("not a date")]
        public void ExpiryShade_UnreadableDate_IsNotShaded(string value)
        {
            using var scope = new CultureScope("en-NZ");

            Assert.False(CM365Tables.TryParseExpiryDate(value, out _));
            Assert.Equal(0, CM365Tables.ExpiryShade(value, Now));
        }

        [Theory]
        [InlineData("en-US", "2026-12-03", 1)]
        [InlineData("en-NZ", "2026-12-03", 1)]
        [InlineData("en-US", "2027-01-10", 3)]
        [InlineData("en-NZ", "2027-01-10", 3)]
        [InlineData("en-US", "2027-06-01", 0)]
        [InlineData("en-NZ", "2027-06-01", 0)]
        [InlineData("en-NZ", "01/15/2020", 1)]
        public void ExpiryShade_ExpiredSoonOrLater_ShadesByThreshold(string culture, string value, int expected)
        {
            using var scope = new CultureScope(culture);

            Assert.Equal(expected, CM365Tables.ExpiryShade(value, Now));
        }

        [Fact]
        public void Globals_DayFirstCultureWithLegacyFixtureExpiry_LicenseExpiryIsNotShaded()
        {
            using var scope = new CultureScope("en-NZ");
            using var h = new Vb365ReportHarness();

            var cells = Vb365ReportHarness.Rows(new CM365Tables().Globals()).Single();

            Assert.Equal("12/31/2099", Vb365ReportHarness.CellText(cells[1]));
            Assert.DoesNotContain("class=", cells[1]);
        }

        [Fact]
        public void Globals_DayFirstCultureWithExpiredIsoLicense_LicenseExpiryIsDanger()
        {
            using var scope = new CultureScope("en-NZ");
            using var h = new Vb365ReportHarness();
            h.Edit("Global.csv", s => s.Replace("\"12/31/2099\",\"12/31/2099\"", "\"2020-01-15\",\"12/31/2099\""));

            var cells = Vb365ReportHarness.Rows(new CM365Tables().Globals()).Single();

            Assert.Contains("cell-danger", cells[1]);
        }

        [Fact]
        public void Globals_DayFirstCultureWithIsoLicenseExpiringSoon_LicenseExpiryIsWarning()
        {
            using var scope = new CultureScope("en-NZ");
            using var h = new Vb365ReportHarness();
            string soon = DateTime.Now.AddDays(30).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            h.Edit("Global.csv", s => s.Replace("\"12/31/2099\",\"12/31/2099\"", $"\"{soon}\",\"12/31/2099\""));

            var cells = Vb365ReportHarness.Rows(new CM365Tables().Globals()).Single();

            Assert.Contains("cell-warning", cells[1]);
        }

        [Fact]
        public void Globals_DayFirstCultureWithUnreadableLicenseExpiry_LicenseExpiryIsNotShaded()
        {
            using var scope = new CultureScope("en-NZ");
            using var h = new Vb365ReportHarness();
            h.Edit("Global.csv", s => s.Replace("\"12/31/2099\",\"12/31/2099\"", "\"not a date\",\"12/31/2099\""));

            var cells = Vb365ReportHarness.Rows(new CM365Tables().Globals()).Single();

            Assert.Equal("not a date", Vb365ReportHarness.CellText(cells[1]));
            Assert.DoesNotContain("class=", cells[1]);
        }

        [Fact]
        public void CultureScope_Dispose_RestoresOriginalCulture()
        {
            CultureInfo original = CultureInfo.CurrentCulture;

            using (new CultureScope(original.Name == "en-NZ" ? "de-DE" : "en-NZ"))
            {
                Assert.NotEqual(original.Name, CultureInfo.CurrentCulture.Name);
            }

            Assert.Equal(original, CultureInfo.CurrentCulture);
        }

        private sealed class CultureScope : IDisposable
        {
            private readonly CultureInfo original = CultureInfo.CurrentCulture;

            public CultureScope(string name)
            {
                CultureInfo.CurrentCulture = new CultureInfo(name);
            }

            public void Dispose()
            {
                CultureInfo.CurrentCulture = this.original;
            }
        }
    }
}
