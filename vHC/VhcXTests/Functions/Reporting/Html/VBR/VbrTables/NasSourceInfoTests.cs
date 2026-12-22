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

            Assert.Equal(new double?[] { 4, 3 }, workloads.Select(w => w.TotalFilesCount));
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
            Assert.Equal(new double?[] { 4, null, null }, workloads.Select(w => w.TotalFilesCount));
        }

        private const string ShareHeader = "FileShareID,FileShareType,TotalShareSize,TotalFilesCount,TotalFoldersCount,ParentServerID";
        private const string StatsHeader = "ServerId,ShareType,Status,ProtectedSize,FilesCount,FoldersCount,LastCompletedBackup";

        [Fact]
        public void NasTable_VmcLogSaysZeroButACompletedBackupExists_ShowsTheCompletedBackup()
        {
            this.WriteCsv("_NasSharesize.csv", ShareHeader, "AAAA-1,SMB,0,0,0,", "aaaa-2,SMB,2048,22,4,");
            this.WriteCsv(
                "_NasShareStats.csv",
                StatsHeader,
                "aaaa-1,SMB,Complete,2097152,83,7,2026-01-05T00:00:00",
                "aaaa-2,SMB,Complete,1024,11,2,2026-01-05T00:00:00");

            var workloads = new NasSourceInfo().NasTable().nasWorkloads;

            Assert.Equal(new[] { $"{2.0:0.00} MB", $"{1.0:0.00} KB" }, workloads.Select(w => w.TotalShareSize));
            Assert.Equal(new double?[] { 83, 11 }, workloads.Select(w => w.TotalFilesCount));
            Assert.Equal(new double?[] { 7, 2 }, workloads.Select(w => w.TotalFoldersCount));
        }

        [Theory]
        // The share list is whole, so a share missing from it has no backup.
        [InlineData("other,SMB,Complete,1024,1,1,", "No backup found")]
        [InlineData("share-1,SMB,NoCompletedBackup,,,,", "No completed backup")]
        [InlineData("share-1,SMB,Unreadable,,,,", "Not reported")]
        // Some backup could not be read, so a missing share proves nothing.
        [InlineData(",,Unreadable,,,,", "Not reported")]
        // The backup is held against the file server, not the share.
        [InlineData("server-1,SMBRoot,Complete,1024,1,1,", "Not reported")]
        public void NasTable_ZeroWithoutACompletedBackup_SaysWhyInsteadOfZero(string stats, string expected)
        {
            this.WriteCsv("_NasSharesize.csv", ShareHeader, "share-1,SMB,0,0,0,server-1");
            this.WriteCsv("_NasShareStats.csv", StatsHeader, stats);

            var share = new NasSourceInfo().NasTable().nasWorkloads[0];

            Assert.Equal(expected, share.TotalShareSize);
            Assert.Null(share.TotalFilesCount);
            Assert.Null(share.TotalFoldersCount);
        }

        [Fact]
        public void NasTable_ZeroInACollectionWithoutShareStats_IsNotReported()
        {
            this.WriteCsv("_NasSharesize.csv", ShareHeader, "share-1,SMB,0,0,0,", "share-2,SMB,2097152,4,2,");

            var workloads = new NasSourceInfo().NasTable().nasWorkloads;

            Assert.Equal(new[] { "Not reported", $"{2.0:0.00} MB" }, workloads.Select(w => w.TotalShareSize));
        }

        [Fact]
        public void NasTable_NoVmcLog_ListsTheSharesFromTheirBackups()
        {
            this.WriteCsv(
                "_NasShareStats.csv",
                StatsHeader,
                "share-1,SMB,Complete,2097152,83,7,2026-01-05T00:00:00",
                "share-2,NFS,NoCompletedBackup,,,,",
                "bucket-1,Object,Complete,4300,5,1,2026-01-05T00:00:00",
                ",,Unreadable,,,,");

            var source = new NasSourceInfo();
            var workloads = source.NasTable().nasWorkloads;

            Assert.True(source.FromBackupsOnly);
            Assert.Equal(new[] { "SMB", "NFS", "Object" }, workloads.Select(w => w.FileShareType));
            Assert.Equal(new[] { $"{2.0:0.00} MB", "No completed backup", $"{4300 / 1024.0:0.00} KB" }, workloads.Select(w => w.TotalShareSize));
        }

        [Fact]
        public void NasTable_NoVmcLogAndNoReadableBackup_IsEmptySoTheJobSummaryIsShown()
        {
            this.WriteCsv("_NasShareStats.csv", StatsHeader, "share-1,SMB,Unreadable,,,,");

            Assert.Empty(new NasSourceInfo().NasTable().nasWorkloads);
        }

        [Fact]
        public void NasTable_ObjectStorageWithABackupCopy_IsCountedOnce()
        {
            this.WriteCsv("_NasObjectSourceStorageSize.csv", "ObjectStorageBucketID,TotalObjectStorageSize,TotalObjectsCount", "bucket-1,8600,10");
            this.WriteCsv("_NasShareStats.csv", StatsHeader, "bucket-1,Object,Complete,4300,5,1,2026-01-05T00:00:00");

            var workload = Assert.Single(new NasSourceInfo().NasTable().nasWorkloads);

            Assert.Equal($"{4300 / 1024.0:0.00} KB", workload.TotalShareSize);
            Assert.Equal(5, workload.TotalFilesCount);
        }

        [Fact]
        public void NasTable_SizeFromASessionThatMissedFiles_IsShownAsALowerBound()
        {
            this.WriteCsv("_NasShareStats.csv", StatsHeader + ",SizeIsMinimum", "share-1,SMB,Complete,2097152,20,2,2026-01-05T00:00:00,True");

            Assert.Equal($"At least {2.0:0.00} MB", Assert.Single(new NasSourceInfo().NasTable().nasWorkloads).TotalShareSize);
        }

        [Fact]
        public void NasTable_ShareListedTwiceInVmcLog_IsShownOnce()
        {
            this.WriteCsv("_NasSharesize.csv", ShareHeader, "share-1,SMB,2048,4,2,", "share-1,SMB,2048,4,2,");

            Assert.Single(new NasSourceInfo().NasTable().nasWorkloads);
        }

        [Fact]
        public void NasTable_BucketWithoutABackup_SaysSo()
        {
            this.WriteCsv("_NasObjectSourceStorageSize.csv", "ObjectStorageBucketID,TotalObjectStorageSize,TotalObjectsCount", "bucket-2,0,0");
            this.WriteCsv("_NasShareStats.csv", StatsHeader, "bucket-1,Object,Complete,4300,5,1,2026-01-05T00:00:00");

            Assert.Equal("No backup found", new NasSourceInfo().NasTable().nasWorkloads[0].TotalShareSize);
        }

        private void WriteCsv(string name, params string[] lines)
        {
            File.WriteAllLines(Path.Combine(this.VbrDir, name), lines);
        }
    }
}
