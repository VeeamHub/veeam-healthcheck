using System.Collections;
using System.Reflection;
using System.Text.RegularExpressions;
using VeeamHealthCheck;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Shared;
using Xunit;

namespace VhcXTests.Functions.Reporting.CsvHandlers
{
    [Trait("Category", "CsvParsing")]
    [Collection("GlobalState")]
    public sealed class CCsvRowTests : IDisposable
    {
        private readonly string root = Path.Combine(Path.GetTempPath(), "VhcCsvRow_" + Guid.NewGuid());
        private readonly bool priorImport = CGlobals.IMPORT;
        private readonly string priorResolved = CVariables.ResolvedImportPath;

        public CCsvRowTests()
        {
            Directory.CreateDirectory(this.root);
            var parser = new CCsvParser(Path.GetTempPath());
            var tokens = typeof(CCsvParser).GetFields(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static)
                .Where(f => f.FieldType == typeof(string))
                .Select(f => f.GetValue(f.IsStatic ? null : parser) as string)
                .Where(v => !string.IsNullOrWhiteSpace(v) && v.IndexOfAny(new[] { '/', '\\', ':' }) < 0)
                .Distinct(StringComparer.OrdinalIgnoreCase);
            foreach (string token in tokens)
            {
                File.WriteAllText(Path.Combine(this.root, token + ".csv"), "Name,Blank\nfirst,\n");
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

        public static IEnumerable<object[]> DynamicAccessors() =>
            typeof(CCsvParser).GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly)
                .Where(m => m.GetParameters().Length == 0 && m.ReturnType == typeof(IEnumerable<object>) && m.Name != nameof(CCsvParser.RepoCsvParser))
                .Select(m => new object[] { m.Name });

        [Theory]
        [MemberData(nameof(DynamicAccessors))]
        public void DynamicAccessor_ColumnMissingFromFile_ReadsEmptyInsteadOfThrowing(string accessor)
        {
            MethodInfo method = typeof(CCsvParser).GetMethod(accessor)!;
            var rows = (IEnumerable<object>)method.Invoke(method.IsStatic ? null : new CCsvParser(this.root), null)!;

            dynamic row = Assert.Single(rows);

            Assert.Equal("first", (string)row.name);
            Assert.Equal("first", (string)row.Name);
            Assert.Equal(string.Empty, (string)row.blank);
            Assert.Equal(string.Empty, (string)row.acolumnnoneofthesefilesdeclare);
            Assert.Equal("fallback", (string)(row.acolumnnoneofthesefilesdeclare == "" ? "fallback" : "x"));
        }

        [Fact]
        public void CsvRow_ReadAsDictionary_ExposesOnlyTheColumnsInTheFile()
        {
            dynamic row = new CCsvParser(this.root).GetDynamicCredentials().Single();
            var fields = (IDictionary<string, object>)row;

            Assert.Equal(new[] { "name", "blank" }, fields.Keys.ToArray());
            Assert.False(fields.ContainsKey("description"));
            Assert.Equal("first", CDynamicCsvRecord.GetString((object)row, "Name"));
            Assert.Null(CDynamicCsvRecord.GetString((object)row, "description"));
        }

        [Fact]
        public void Source_ReadsDynamicRowsOnlyThroughCCsvRow()
        {
            string repo = AppContext.BaseDirectory;
            while (repo != null && !Directory.Exists(Path.Combine(repo, "HC_Reporting")))
            {
                repo = Path.GetDirectoryName(repo);
            }

            Assert.NotNull(repo);
            var raw = new Regex(@"GetRecords<\s*(dynamic|object|ExpandoObject)\s*>|ReadAll<\s*dynamic\s*>");
            string[] offenders = Directory.EnumerateFiles(Path.Combine(repo!, "HC_Reporting"), "*.cs", SearchOption.AllDirectories)
                .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}"))
                .SelectMany(f => File.ReadLines(f).Select((line, i) => (file: Path.GetRelativePath(repo!, f), n: i + 1, line)))
                .Where(x => raw.IsMatch(x.line) && !x.line.TrimStart().StartsWith("//"))
                .Where(x => !(x.file.EndsWith("CCsvParser.cs") && x.line.Contains("ReadAll<dynamic>(reader).Select(row => (dynamic)new CCsvRow(row))")))
                .Select(x => $"{x.file}:{x.n}")
                .ToArray();

            Assert.True(offenders.Length == 0,
                "Reading CSV rows as raw dynamic gives CsvHelper's FastDynamicObject, which throws CsvHelperException when a column is missing "
                + "(ab8d967, aa89b59, 4f991ad, 6cd7bf7). Return rows from CCsvParser.ReadRows, which wraps them in CCsvRow. Found: "
                + string.Join(", ", offenders));
        }
    }
}
