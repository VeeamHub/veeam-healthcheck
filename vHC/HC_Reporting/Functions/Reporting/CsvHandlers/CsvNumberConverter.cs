// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using CsvHelper;
using CsvHelper.Configuration;
using CsvHelper.TypeConversion;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    internal sealed class CsvNumberConverter : ITypeConverter
    {
        private readonly ITypeConverter stock;
        private readonly bool isDecimal;

        private CsvNumberConverter(ITypeConverter stock, bool isDecimal)
        {
            this.stock = stock;
            this.isDecimal = isDecimal;
        }

        internal static void Register(CsvContext context)
        {
            TypeConverterCache cache = context.TypeConverterCache;
            cache.AddConverter<double>(new CsvNumberConverter(new DoubleConverter(), isDecimal: false));
            cache.AddConverter<decimal>(new CsvNumberConverter(new DecimalConverter(), isDecimal: true));
            cache.AddConverter<double?>(new NullableConverter(typeof(double?), cache));
            cache.AddConverter<decimal?>(new NullableConverter(typeof(decimal?), cache));
        }

        public object ConvertFromString(string text, IReaderRow row, MemberMapData memberMapData)
        {
            if (this.isDecimal)
            {
                if (CsvNumber.TryParse(text, out decimal d))
                {
                    return d;
                }
            }
            else if (CsvNumber.TryParse(text, out double v))
            {
                return v;
            }

            return this.stock.ConvertFromString(text, row, memberMapData);
        }

        public string ConvertToString(object value, IWriterRow row, MemberMapData memberMapData) =>
            this.stock.ConvertToString(value, row, memberMapData);
    }
}
