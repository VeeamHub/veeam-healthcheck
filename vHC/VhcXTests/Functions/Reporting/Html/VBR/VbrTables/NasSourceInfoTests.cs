// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System.IO;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.ProtectedWorkloads;
using VhcXTests.Functions.Reporting.Html.VBR.VbrTables.GeneralSettings;
using Xunit;

namespace VhcXTests.Functions.Reporting.Html.VBR.VbrTables
{
    /// <summary>
    /// The NAS table must show the numbers VMC.log holds, whatever order the CSV columns come in (#112).
    /// </summary>
    [Collection("GlobalState")]
    public class NasSourceInfoTests : VbrTableScrubTestBase
    {
        public NasSourceInfoTests() : base("VhcNasSourceInfoTests_")
        {
        }

        [Theory]
        [InlineData(
            "ObjectStorageBucketID,ParentObjectStorageID,TotalObjectStorageSize,TotalObjectsCount,AvgIncrementSize,AvgObjectsCountPerInc",
            "bucket-1,store-1,8600,10,0,0")]
        [InlineData(
            "AvgObjectsCountPerInc,TotalObjectsCount,AvgIncrementSize,ParentObjectStorageID,TotalObjectStorageSize,ObjectStorageBucketID",
            "0,10,0,store-1,8600,bucket-1")]
        // Written by an earlier release: the log prefix is still in the first key.
        [InlineData(
            "TotalObjectStorageSize,AvgIncrementSize,[21.12.2026 14,TotalObjectsCount,AvgObjectsCountPerInc,ParentObjectStorageID",
            "8600,0,51:15.920]    <22> [0005]    Info (3)    ObjectStorageBucketID: bucket-1,10,0,store-1")]
        public void NasTable_ObjectStorageColumnsInAnyOrder_ShowsItsOwnSizeAndCount(string header, string row)
        {
            this.WriteCsv("_NasObjectSourceStorageSize.csv", header, row);

            var workload = Assert.Single(new NasSourceInfo().NasTable().nasWorkloads);

            Assert.Equal("Object", workload.FileShareType);
            Assert.Equal($"{8600 / 1024.0:0.00} KB", workload.TotalShareSize);
            Assert.Equal(10, workload.TotalFilesCount);
        }

        [Fact]
        public void NasTable_ShareWithUnknownFileServer_IsStillListed()
        {
            this.WriteCsv(
                "_NasSharesize.csv",
                "FileShareID,FileShareType,TotalShareSize,TotalFilesCount,TotalFoldersCount,ParentServerID,BackupMode",
                "child-orphan,SmbServerChildShare,2097152,4,2,none,",
                "child-1,SmbServerChildShare,3145728,3,1,server-1,Direct");

            var workloads = new NasSourceInfo().NasTable().nasWorkloads;

            Assert.Equal(new[] { 4d, 3d }, workloads.Select(w => w.TotalFilesCount));
            Assert.Equal($"{2.0:0.00} MB", workloads[0].TotalShareSize);
        }

        [Fact]
        public void NasTable_ShareWithBlankCount_DoesNotHideTheOtherWorkloads()
        {
            this.WriteCsv(
                "_NasSharesize.csv",
                "FileShareType,TotalShareSize,TotalFilesCount,TotalFoldersCount,BackupMode",
                "SMB,2097152,4,2,Direct",
                "SmbServerChildShare,3145728,,1,");
            this.WriteCsv(
                "_NasObjectSourceStorageSize.csv",
                "ObjectStorageBucketID,TotalObjectStorageSize,TotalObjectsCount",
                "bucket-1,8600,");

            var workloads = new NasSourceInfo().NasTable().nasWorkloads;

            Assert.Equal(new[] { "SMB", "SmbServerChildShare", "Object" }, workloads.Select(w => w.FileShareType));
            Assert.Equal(new[] { 4d, 0d, 0d }, workloads.Select(w => w.TotalFilesCount));
        }

        private void WriteCsv(string name, params string[] lines)
        {
            File.WriteAllLines(Path.Combine(this.VbrDir, name), lines);
        }
    }
}
