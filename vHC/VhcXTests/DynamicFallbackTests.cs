using VeeamHealthCheck.Functions.Collection;
using VeeamHealthCheck.Functions.Collection.PSCollections;
using VeeamHealthCheck.Shared;
using Xunit;

namespace VhcXTests
{
    [Collection("GlobalState")]
    public class DynamicFallbackTests : IDisposable
    {
        private readonly TargetProduct originalTarget = CGlobals.TargetProductType;
        private readonly bool originalRemoteExec = CGlobals.REMOTEEXEC;
        private readonly bool originalIsVbr = CGlobals.IsVbr;
        private readonly bool originalIsVb365 = CGlobals.IsVb365;
        private readonly string originalUserFacingError = CGlobals.UserFacingError;

        public DynamicFallbackTests()
        {
            CGlobals.TargetProductType = TargetProduct.Auto;
            CGlobals.REMOTEEXEC = true;
            CGlobals.IsVbr = false;
            CGlobals.IsVb365 = false;
            CGlobals.UserFacingError = string.Empty;
        }

        public void Dispose()
        {
            CGlobals.TargetProductType = originalTarget;
            CGlobals.REMOTEEXEC = originalRemoteExec;
            CGlobals.IsVbr = originalIsVbr;
            CGlobals.IsVb365 = originalIsVb365;
            CGlobals.UserFacingError = originalUserFacingError;
        }

        [Theory]
        [InlineData(false)]
        [InlineData(true)]
        public void ExecVb365Scripts_DynamicFallbackResolvesVb365_InvokesCollector(bool vbrAvailable)
        {
            var collections = new CCollections();
            var result = collections.DynamicFallback(
                (module, _, _) => module == "Veeam.Archiver.PowerShell" || vbrAvailable,
                () => throw new InvalidOperationException("A successful probe must not enter the failure preflight."));

            Assert.Equal((vbrAvailable, true), result);
            Assert.False(CGlobals.EffectiveIsVb365);

            int invocations = 0;
            collections.ExecVb365Scripts(() =>
            {
                invocations++;
                return true;
            });

            Assert.Equal(1, invocations);
            Assert.True(collections.SCRIPTSUCCESS);
        }

        [Theory]
        [InlineData(true, "no PowerShell 7 installation was found")]
        [InlineData(false, "this computer has PowerShell 7.4.6 installed")]
        public void DynamicFallback_NeitherModuleLoads_ReportsPowerShellVersionFailure(bool missingPwsh, string expected)
        {
            var collections = new CCollections();
            var requiredVersion = new Version(7, 6);
            var installedVersion = missingPwsh ? null : new Version(7, 4, 6);
            var status = CPowerShellVersionChecker.EvaluatePwshVersionStatus(
                missingPwsh ? null : "pwsh.exe", installedVersion, requiredVersion);

            // Stand in for the existing fatal VBR preflight, which calls Environment.Exit.
            var exception = Assert.Throws<InvalidOperationException>(() => collections.DynamicFallback(
                (_, _, _) => false,
                () => throw new InvalidOperationException(CPowerShellVersionChecker.BuildPwshVersionFailureMessage(
                    status, "13.1.0.0", requiredVersion, installedVersion?.ToString()))));

            Assert.Contains("requires PowerShell 7.6 or higher", exception.Message);
            Assert.Contains(expected, exception.Message);
            Assert.Empty(CGlobals.UserFacingError);
        }

        [Fact]
        public void DynamicFallback_NeitherModuleLoadsAndPreflightPasses_ReportsLocalModuleFailure()
        {
            var collections = new CCollections();
            int preflightCalls = 0;
            var result = collections.DynamicFallback((_, _, _) => false, () => preflightCalls++);

            Assert.Equal((false, false), result);
            Assert.Equal(1, preflightCalls);
            Assert.Contains("PowerShell module on this computer", CGlobals.UserFacingError);
        }

        [UnixOnlyFact]
        public void TryModuleLoad_PwshOnPath_UsesResolvedExecutable()
        {
            string? originalPath = Environment.GetEnvironmentVariable("PATH");
            string directory = Path.Combine(Path.GetTempPath(), $"vhc-module-probe-{Guid.NewGuid()}");
            Directory.CreateDirectory(directory);
            string executable = Path.Combine(directory, "pwsh.exe");
            try
            {
                File.WriteAllText(executable, "#!/bin/sh\n touch \"$0.invoked\"\n exit 0\n");
                if (!OperatingSystem.IsWindows())
                {
                    File.SetUnixFileMode(executable, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
                }
                Environment.SetEnvironmentVariable("PATH", directory + Path.PathSeparator + originalPath);

                Assert.True(new CCollections().TryModuleLoad("Veeam.Backup.PowerShell", "VBR"));
                Assert.True(File.Exists(executable + ".invoked"));
            }
            finally
            {
                Environment.SetEnvironmentVariable("PATH", originalPath);
                Directory.Delete(directory, recursive: true);
            }
        }
    }
}
