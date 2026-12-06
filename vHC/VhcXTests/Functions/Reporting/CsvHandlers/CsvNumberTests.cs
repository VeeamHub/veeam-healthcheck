using System.Globalization;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;

namespace VhcXTests.Functions.Reporting.CsvHandlers
{
    public class CsvNumberTests
    {
        public static readonly string[] HostCultures = { "en-US", "en-GB", "de-DE", "fr-FR" };

        public static IEnumerable<object[]> RawCells()
        {
            var cases = new (string Raw, double Expected)[]
            {
                ("256.75", 256.75),
                ("256,75", 256.75),
                ("1,234", 1.234),
                ("1.234", 1.234),
                ("1234567,5", 1234567.5),
                ("1234567.5", 1234567.5),
                ("12345", 12345),
                ("0", 0),
                ("-5,3", -5.3),
                ("−5,3", -5.3),
                ("−256,75", -256.75),
                ("1E+15", 1e15),
                ("1,5E+15", 1.5e15),
                ("2.5e-3", 0.0025),
                (" 256,75 ", 256.75),
                (" 256.75", 256.75),
                (" 256,75 ", 256.75),
                ("‎−1234,5", -1234.5),
                ("1234٫5", 1234.5),
            };

            foreach (string culture in HostCultures)
            {
                foreach (var c in cases)
                {
                    yield return new object[] { culture, c.Raw, c.Expected };
                }
            }
        }

        public static IEnumerable<object[]> InvalidRawCells()
        {
            string[] cells =
            {
                null,
                string.Empty,
                "   ",
                " ",
                "N/A",
                "-",
                "abc",
                "256,75 GB",
                "1.234,5",
                "1,234.5",
                "1,234,567",
                "1.234.567",
                "1 234",
                "1 234,5",
                "1'234",
            };

            foreach (string culture in HostCultures)
            {
                foreach (string cell in cells)
                {
                    yield return new object[] { culture, cell };
                }
            }
        }

        public static IEnumerable<object[]> FormattedCells()
        {
            var cases = new (string Text, double Expected)[]
            {
                ("1.234,567 TB", 1234.567),
                ("1,234.567 TB", 1234.567),
                ("1 234,567 TB", 1234.567),
                ("1 234,567 TB", 1234.567),
                ("1 234,567 TB", 1234.567),
                ("1’234.567 TB", 1234.567),
                ("1'234.567 TB", 1234.567),
                ("1.234.567,500 GB", 1234567.5),
                ("1,234,567.500 GB", 1234567.5),
                ("1,234 TB", 1.234),
                ("1.234 TB", 1.234),
                ("1,024.00 TB", 1024),
                ("1.024,00 TB", 1024),
                ("123,45 TB", 123.45),
                ("123.45 TB", 123.45),
                ("8.250 TB (0.00 %)", 8.25),
                ("8,250 TB (0,00 %)", 8.25),
                ("0.040 TB (0.00 %)", 0.04),
                ("20.000 TB", 20),
                ("−123,45 TB", -123.45),
                ("511.75", 511.75),
                ("1٬234٫567 TB", 1234.567),
                ("2٬999٫000 TB (10٫34 ٪؜)", 2999),
            };

            foreach (string culture in HostCultures)
            {
                foreach (var c in cases)
                {
                    yield return new object[] { culture, c.Text, c.Expected };
                }
            }
        }

        public static IEnumerable<object[]> InvalidFormattedCells()
        {
            string[] cells =
            {
                null, string.Empty, "  ", "Unlimited", "TB", "N/A", "1.234.567 TB", "1,234,567 TB",
                "1e3 TB", "1⹁234.567 TB", "1،234.567 TB", "12abc TB", "5% TB",
            };

            foreach (string culture in HostCultures)
            {
                foreach (string cell in cells)
                {
                    yield return new object[] { culture, cell };
                }
            }
        }

        [Theory]
        [MemberData(nameof(RawCells))]
        public void TryParse_RawCell_SameValueOnEveryHostCulture(string hostCulture, string raw, double expected)
        {
            using var scope = new CultureScope(hostCulture);

            Assert.True(CsvNumber.TryParse(raw, out double value), $"'{raw}' should parse under {hostCulture}");
            Assert.Equal(expected, value, 9);
        }

        [Theory]
        [MemberData(nameof(InvalidRawCells))]
        public void TryParse_NotARawNumber_ReturnsFalseAndZero(string hostCulture, string raw)
        {
            using var scope = new CultureScope(hostCulture);

            Assert.False(CsvNumber.TryParse(raw, out double value), $"'{raw}' must not parse under {hostCulture}");
            Assert.Equal(0, value);
        }

        [Theory]
        [MemberData(nameof(FormattedCells))]
        public void TryParseFormatted_Vb365DisplayString_LastSeparatorIsDecimal(string hostCulture, string text, double expected)
        {
            using var scope = new CultureScope(hostCulture);

            Assert.True(CsvNumber.TryParseFormatted(text, out double value), $"'{text}' should parse under {hostCulture}");
            Assert.Equal(expected, value, 9);
        }

        [Theory]
        [MemberData(nameof(InvalidFormattedCells))]
        public void TryParseFormatted_NoNumber_ReturnsFalseAndZero(string hostCulture, string text)
        {
            using var scope = new CultureScope(hostCulture);

            Assert.False(CsvNumber.TryParseFormatted(text, out double value), $"'{text}' must not parse under {hostCulture}");
            Assert.Equal(0, value);
        }

        [Fact]
        public void TryParseFormatted_CollectorFormatInEveryCulture_ExactValueOrFalse()
        {
            using var scope = new CultureScope("en-US");
            var wrong = new List<string>();
            int parsed = 0;
            foreach (CultureInfo culture in CultureInfo.GetCultures(CultureTypes.AllCultures))
            {
                foreach (double v in new[] { 0.5, 1234.567, 1234567.891 })
                {
                    foreach (string format in new[] { "#,##0.000 TB", "#,##0.00 TB" })
                    {
                        string text = v.ToString(format, culture);
                        double expected = Math.Round(v, format.Contains(".000") ? 3 : 2);
                        if (!CsvNumber.TryParseFormatted(text, out double value))
                        {
                            continue;
                        }

                        parsed++;
                        if (Math.Abs(value - expected) > 1e-9)
                        {
                            wrong.Add($"{culture.Name} '{text}' read {value.ToString("R", CultureInfo.InvariantCulture)}, expected {expected.ToString(CultureInfo.InvariantCulture)}");
                        }
                    }
                }
            }

            Assert.True(parsed > 0);
            Assert.Empty(wrong);
        }

        [Theory]
        [InlineData("en-US")]
        [InlineData("en-GB")]
        [InlineData("de-DE")]
        [InlineData("fr-FR")]
        [InlineData("sv-SE")]
        [InlineData("de-CH")]
        public void Premise_DoubleToStringInAnyCulture_NeverWritesGroupSeparators(string collectorCulture)
        {
            var culture = new CultureInfo(collectorCulture);
            double[] values = { 1234567.5, 1234.5, 1234, 256.75, -1234567.5, 1e15 };

            foreach (double v in values)
            {
                string cell = v.ToString(culture);
                Assert.DoesNotContain(culture.NumberFormat.NumberGroupSeparator, cell);
                using var scope = new CultureScope("en-US");
                Assert.True(CsvNumber.TryParse(cell, out double back), $"'{cell}' written under {collectorCulture}");
                Assert.Equal(v, back);
            }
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
