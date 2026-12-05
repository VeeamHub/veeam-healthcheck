using System.Collections;
using System.Reflection;
using CsvHelper;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck;
using Xunit;

namespace VhcXTests.Functions.Reporting.CsvHandlers
{
    [Trait("Category", "CsvParsing")]
    [Collection("GlobalState")]
    public sealed class CCsvParserRecordsTests : IDisposable
    {
        private readonly string root = Path.Combine(Path.GetTempPath(), "VhcCsvRecords_" + Guid.NewGuid());
        private readonly bool priorImport = CGlobals.IMPORT;
        private readonly string priorResolved = CVariables.ResolvedImportPath;
        private readonly List<string> files = new();

        public CCsvParserRecordsTests()
        {
            Directory.CreateDirectory(this.root);
            foreach (string token in TokenValues())
            {
                string file = Path.Combine(this.root, token + ".csv");
                File.WriteAllText(file, "Name,JobName,Id\nfirst,first,1\nsecond,second,2\n");
                this.files.Add(file);
            }

            CGlobals.IMPORT = true;
            CVariables.ResolvedImportPath = this.root;
        }

        public void Dispose()
        {
            CGlobals.IMPORT = this.priorImport;
            CVariables.ResolvedImportPath = this.priorResolved;
            Directory.Delete(this.root, recursive: true);
        }

        public static IEnumerable<object[]> ParameterlessAccessors() =>
            typeof(CCsvParser).GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly)
                .Where(m => m.GetParameters().Length == 0 && typeof(IEnumerable).IsAssignableFrom(m.ReturnType) && m.ReturnType != typeof(string))
                .Select(m => new object[] { m.Name });

        [Theory]
        [MemberData(nameof(ParameterlessAccessors))]
        public void Accessor_CalledOnce_CanBeEnumeratedTwiceAndLeavesFileUnlocked(string accessor)
        {
            var parser = new CCsvParser(this.root);
            try
            {
                var rows = (IEnumerable)typeof(CCsvParser).GetMethod(accessor)!.Invoke(parser, null)!;
                Assert.Equal(rows.Cast<object>().Count(), rows.Cast<object>().Count());
            }
            catch (Exception e) when (e is CsvHelperException || e.InnerException is CsvHelperException)
            {
                // The shared fixture does not fit every typed row; the file must still be released.
            }

            foreach (string file in this.files)
            {
                using var exclusive = new FileStream(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
            }
        }

        private static IEnumerable<string> TokenValues() =>
            typeof(CCsvParser).GetFields(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance)
                .Where(f => f.FieldType == typeof(string))
                .Select(f => f.GetValue(new CCsvParser(Path.GetTempPath())) as string)
                .Where(v => !string.IsNullOrWhiteSpace(v) && v.IndexOfAny(new[] { '/', '\\', ':' }) < 0)
                .Distinct(StringComparer.OrdinalIgnoreCase)!;
    }
}
