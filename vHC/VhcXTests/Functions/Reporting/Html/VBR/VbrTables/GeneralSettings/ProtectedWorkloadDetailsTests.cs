// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.IO;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.Html;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Functions.Reporting.Html.VBR;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.ProtectedWorkloads;
using VeeamHealthCheck.Html.VBR;
using VeeamHealthCheck.Shared;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VBR.VbrTables.GeneralSettings
{
    [Collection("GlobalState")]
    public class ProtectedWorkloadDetailsTests : VbrTableScrubTestBase, IDisposable
    {
        private const string VmHeader = "\"Name\",\"PowerState\",\"ProvisionedSize\",\"UsedSize\",\"Path\"";
        private readonly bool originalScrub = CGlobals.Scrub;
        private readonly dynamic originalJson = CGlobals.FullReportJson;
        private readonly dynamic originalServers = CGlobals.ServerInfo;
        private readonly dynamic originalParser = CGlobals.DtParser;

        public ProtectedWorkloadDetailsTests() : base("VhcProtectedDetails_")
        {
            CGlobals.Scrub = false;
            CGlobals.FullReportJson = new();
        }

        public new void Dispose()
        {
            CGlobals.Scrub = originalScrub;
            CGlobals.FullReportJson = originalJson;
            CGlobals.ServerInfo = originalServers;
            CGlobals.DtParser = originalParser;
            base.Dispose();
        }

        private void Write(string file, params string[] lines) => File.WriteAllLines(Path.Combine(VbrDir, file), lines);

        private void Vms(string file, params string[] names) =>
            Write(file, names.Select(n => $"\"{n}\",\"On\",\"1\",\"1\",\"esx10\\vm\"").Prepend(VmHeader).ToArray());

        private void UnprotectedVms(string file, params (string Name, string Type)[] rows) =>
            Write(file, rows.Select(r => $"\"{r.Name}\",\"On\",\"1\",\"1\",\"esx10\\vm\",\"{r.Type}\"").Prepend(VmHeader + ",\"Type\"").ToArray());

        private void Computers(string file, params string[] names) =>
            Write(file, names.Select(n => $"\"{n}\",\"Computer\"").Prepend("\"Name\",\"Type\"").ToArray());

        private void Status(string vmware = "Collected", string hyperV = "Collected", string license = "Collected", string other = "Collected") =>
            Write("_ProtectedStatus.csv", "\"Platform\",\"Status\"", $"\"VMware\",\"{vmware}\"", $"\"Hyper-V\",\"{hyperV}\"",
                "\"Physical\",\"Collected\"", $"\"Other\",\"{other}\"", $"\"License\",\"{license}\"");

        private static string Render(bool scrub = false)
        {
            CGlobals.Scrub = scrub;
            return new CHtmlTables().AddProtectedWorkLoadsTable(scrub);
        }

        private static string[] Json(string section, string first) =>
            CGlobals.FullReportJson.Sections[section].Rows.First(r => r[0] == first).ToArray();

        private static KpiCard Kpi() => CVbrKpiRow.Build().Single(c => c.Label == CVbrKpiRow.ProtectedLabel);

        [Theory]
        [InlineData("DC01", "dc01", true)]
        [InlineData("dc01.lab.local", "DC01", true)]
        [InlineData("DC01", "dc01.lab.local", true)]
        [InlineData("XDC011", "DC01", false)]
        [InlineData("DC010.lab.local", "DC01", false)]
        [InlineData("dc01.a.local", "dc01.b.local", false)]
        [InlineData("dc01.lab.local", "dc01.lab.local.example.org", false)]
        [InlineData("dc01", "", false)]
        [InlineData("dc01", null, false)]
        public void SameMachine_Names_MatchWholeNamesOnly(string a, string b, bool expected)
        {
            Assert.Equal(expected, CWorkloadDetails.SameMachine(a, b));
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_AgentNameContainsVmName_NotCountedAsPhysical()
        {
            Vms("_ViProtected.csv", "DC01", "APP1");
            Computers("_PhysProtected.csv", "XDC011", "app1.lab.local");
            Render();
            Assert.Equal("1", Json("protectedWorkloads", "PhysicalVMsProtected")[1]);
        }

        [Fact]
        public void ServerXmlFromCsv_ServerNameIsPrefixOfAnother_VmCountedOnItsOwnServer()
        {
            CGlobals.DtParser = new VeeamHealthCheck.Functions.Reporting.DataTypes.CDataTypesParser();
            CGlobals.ServerInfo = new() { new() { Id = "1", Name = "esx1", Type = "ESXi" }, new() { Id = "2", Name = "esx10", Type = "ESXi" } };
            Vms("_ViProtected.csv", "a");
            UnprotectedVms("_ViUnprotected.csv", ("b", "Vm"));
            var servers = new CDataFormer().ServerXmlFromCsv(false);
            Assert.Equal(0, servers.Single(s => s.Name == "esx1").TotalVms);
            Assert.Equal(2, servers.Single(s => s.Name == "esx10").TotalVms);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_PlatformFailed_ShowsNotCollectedNotZero()
        {
            Status(vmware: "Failed");
            Vms("_HvProtected.csv", "h1");
            string html = Render();
            Assert.Equal(new[] { "VMware", "Not collected", "Not collected", "Not collected", "Not collected" }, Json("protectedWorkloads", "VMware"));
            Assert.Equal("1", Json("protectedWorkloads", "Hyper-V")[1]);
            Assert.Contains("<td>Not collected</td>", html);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_PlatformPartial_KeepsCountsAndSaysIncomplete()
        {
            Status(vmware: "Partial");
            Vms("_ViProtected.csv", "a");
            string html = Render();
            Assert.Equal("1", Json("protectedWorkloads", "VMware")[1]);
            Assert.Contains("VMware workloads, so these numbers may be incomplete", html);
            Assert.DoesNotContain("Hyper-V workloads, so these numbers", html);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_OlderCsvSet_RendersCountsWithoutNewBlocks()
        {
            Vms("_ViProtected.csv", "a", "b");
            UnprotectedVms("_ViUnprotected.csv", ("c", "Vm"), ("esx10", "Host"));
            string html = Render();
            Assert.Equal(new[] { "VMware", "3", "2", "1", "0" }, Json("protectedWorkloads", "VMware"));
            Assert.DoesNotContain("License Use by Workload", html);
            Assert.DoesNotContain("Other Platforms", html);
            Assert.DoesNotContain("Not collected", html);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_LicenseUse_ShowsEachPlatformAndTotal()
        {
            Status();
            Write("_LicUsage.csv", "\"Type\",\"Platform\",\"Workloads\",\"UsedInstances\"",
                "\"VM\",\"Azure IaaS\",\"20\",\"20\"", "\"VM\",\"VMware\",\"100\",\"100\"", "\"Workstation\",\"\",\"3\",\"0.99\"");
            string html = Render();
            var rows = CGlobals.FullReportJson.Sections["licenseUseByWorkload"].Rows;
            Assert.Equal(new[] { "VM", "VMware", "100", "100" }, rows[0]);
            Assert.Equal(new[] { "VM", "Azure IaaS", "20", "20" }, rows[1]);
            Assert.Equal(new[] { "Total", "", "123", "120.99" }, rows[3]);
            Assert.Contains("<td>Azure IaaS</td>", html);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_LicenseFailed_SaysNotCollected()
        {
            Status(license: "Failed");
            Assert.Contains("License Use by Workload</h3><p>Not collected</p>", Render());
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_OtherPlatforms_CountedPerPlatform()
        {
            Write("_OtherProtected.csv", "\"Platform\",\"Name\"", "\"Azure IaaS\",\"az1\"", "\"Azure IaaS\",\"az2\"", "\"Nutanix AHV\",\"n1\"");
            Render();
            Assert.Equal("2", Json("otherPlatformWorkloads", "Azure IaaS")[1]);
            Assert.Equal("1", Json("otherPlatformWorkloads", "Nutanix AHV")[1]);
        }

        [Fact]
        public void NameList_AllPlatforms_UnprotectedFirstOncePerWorkload()
        {
            Vms("_ViProtected.csv", "v1");
            UnprotectedVms("_ViUnprotected.csv", ("v2", "Vm"), ("dc", "Datacenter"));
            UnprotectedVms("_HvUnprotected.csv", ("h1", "Vm"), ("h1", "Vm"), ("node", "Host"));
            Computers("_PhysProtected.csv", "p1");
            Write("_OtherProtected.csv", "\"Platform\",\"Name\"", "\"Azure IaaS\",\"az<1>\"");
            string html = Render();
            var rows = CGlobals.FullReportJson.Sections["protectedWorkloadNames"].Rows.Select(r => string.Join("|", r)).ToArray();
            Assert.Equal(new[]
            {
                "h1|Hyper-V|Unprotected", "v2|VMware|Unprotected",
                "az<1>|Azure IaaS|Protected", "p1|Physical|Protected", "v1|VMware|Protected",
            }, rows);
            Assert.Contains("az&lt;1&gt;", html);
            Assert.DoesNotContain("az<1>", html);
        }

        [Fact]
        [Trait("Category", "Scrubbing")]
        public void NameList_ScrubTrue_NoWorkloadNameInHtmlOrJson()
        {
            string[] names = { "secret-vi-p", "secret-vi-u", "secret-hv-p", "secret-hv-u", "secret-pc-p", "secret-pc-u", "secret-az" };
            Vms("_ViProtected.csv", names[0]);
            UnprotectedVms("_ViUnprotected.csv", (names[1], "Vm"));
            Vms("_HvProtected.csv", names[2]);
            UnprotectedVms("_HvUnprotected.csv", (names[3], "Vm"));
            Computers("_PhysProtected.csv", names[4]);
            Computers("_PhysNotProtected.csv", names[5]);
            Write("_OtherProtected.csv", "\"Platform\",\"Name\"", $"\"Azure IaaS\",\"{names[6]}\"");
            string html = Render(scrub: true);
            var rows = CGlobals.FullReportJson.Sections["protectedWorkloadNames"].Rows;
            Assert.Equal(names.Length, rows.Count);
            string all = html + string.Join("|", rows.SelectMany(r => r));
            Assert.DoesNotContain("secret-", all);
        }

        [Fact]
        public void KpiCard_PlatformFailed_NamesItAndIsNotGreen()
        {
            Status(vmware: "Failed");
            Vms("_HvProtected.csv", "h1");
            var card = Kpi();
            Assert.Equal("1 / 1", card.Value);
            Assert.Contains("VMware not collected", card.Note);
            Assert.Equal(KpiTone.Warning, card.Tone);
        }

        [Fact]
        public void KpiCard_OtherPlatformsFailed_NamesThem()
        {
            Status(other: "Failed");
            Vms("_ViProtected.csv", "a");
            Assert.Contains("Other platforms not collected", Kpi().Note);
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_OtherPartialWithoutRows_StillSaysIncomplete()
        {
            Status(other: "Partial");
            Assert.Contains("other-platform workloads, so these numbers may be incomplete", Render());
        }

        [Fact]
        public void AddProtectedWorkLoadsTable_LicensePartial_SaysPlatformsMayBeMissing()
        {
            Status(license: "Partial");
            Write("_LicUsage.csv", "\"Type\",\"Platform\",\"Workloads\",\"UsedInstances\"", "\"VM\",\"Unmatched\",\"2\",\"2\"");
            Assert.Contains("Some backups could not be read, so VMs may show as Unmatched", Render());
        }

        [Fact]
        public void KpiCard_NothingCollected_SaysSoInsteadOfNoWorkloads()
        {
            Status(vmware: "Failed", hyperV: "Failed");
            Assert.Equal("VMware, Hyper-V not collected", Kpi().Note);
        }

        [Fact]
        public void KpiCard_SameNameOnTwoHypervisors_CountsBothLikeTheTable()
        {
            Vms("_ViProtected.csv", "app1");
            UnprotectedVms("_HvUnprotected.csv", ("app1", "Vm"));
            Assert.Equal("1 / 2", Kpi().Value);
        }
    }
}
