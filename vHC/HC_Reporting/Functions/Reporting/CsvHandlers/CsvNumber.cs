// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    internal static class CsvNumber
    {
        internal static bool TryParse(string text, out double value)
        {
            value = 0;
            string raw = RawInvariantText(text);
            if (raw == null)
            {
                return false;
            }

            if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double parsed)
                || double.TryParse(raw.Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out parsed))
            {
                value = parsed;
                return true;
            }

            return false;
        }

        internal static bool TryParse(string text, out decimal value)
        {
            value = 0;
            string raw = RawInvariantText(text);
            if (raw == null)
            {
                return false;
            }

            if (decimal.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out decimal parsed)
                || decimal.TryParse(raw.Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out parsed))
            {
                value = parsed;
                return true;
            }

            return false;
        }

        internal static bool TryParseFormatted(string text, out double value)
        {
            value = 0;
            string s = Normalize(text);
            if (s == null)
            {
                return false;
            }

            int i = 0;
            bool negative = s[0] == '-';
            if (negative)
            {
                i++;
            }

            var digits = new StringBuilder();
            var separators = new List<(char Mark, int Position)>();
            for (; i < s.Length; i++)
            {
                char c = s[i];
                if (IsAsciiDigit(c))
                {
                    digits.Append(c);
                }
                else if (IsFormattedSeparator(c) && digits.Length > 0 && i + 1 < s.Length && IsAsciiDigit(s[i + 1]))
                {
                    separators.Add((c, digits.Length));
                }
                else
                {
                    break;
                }
            }

            if (digits.Length == 0 || (i < s.Length && !char.IsWhiteSpace(s[i])))
            {
                return false;
            }

            int decimalAt = separators.FindLastIndex(sep => sep.Mark == '.' || sep.Mark == ',');
            string number = digits.ToString();
            if (decimalAt >= 0)
            {
                char mark = separators[decimalAt].Mark;
                if (decimalAt < separators.Count - 1 || separators.FindIndex(sep => sep.Mark == mark) < decimalAt)
                {
                    return false;
                }

                int position = separators[decimalAt].Position;
                number = number.Substring(0, position) + "." + number.Substring(position);
            }

            if (!double.TryParse(number, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out double parsed))
            {
                return false;
            }

            value = negative ? -parsed : parsed;
            return true;
        }

        private static string RawInvariantText(string text)
        {
            string s = Normalize(text);
            if (s == null)
            {
                return null;
            }

            int commas = 0;
            int dots = 0;
            foreach (char c in s)
            {
                if (c == ',')
                {
                    commas++;
                }
                else if (c == '.')
                {
                    dots++;
                }
            }

            return commas + dots > 1 ? null : s;
        }

        private static string Normalize(string text)
        {
            if (text == null)
            {
                return null;
            }

            var sb = new StringBuilder(text.Length);
            foreach (char c in text)
            {
                switch (c)
                {
                    case '‎':
                    case '‏':
                    case '؜':
                        break;
                    case '−':
                        sb.Append('-');
                        break;
                    case '٫':
                        sb.Append('.');
                        break;
                    default:
                        sb.Append(c);
                        break;
                }
            }

            string trimmed = sb.ToString().Trim();
            return trimmed.Length == 0 ? null : trimmed;
        }

        private static bool IsAsciiDigit(char c) => c >= '0' && c <= '9';

        private static bool IsFormattedSeparator(char c) =>
            c == '.' || c == ',' || c == ' ' || c == ' ' || c == ' ' || c == '\'' || c == '’' || c == '٬';
    }
}
