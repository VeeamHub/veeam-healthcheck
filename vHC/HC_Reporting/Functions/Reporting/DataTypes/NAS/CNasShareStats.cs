// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
namespace VeeamHealthCheck.Functions.Reporting.DataTypes.NAS
{
    /// <summary>
    /// One file share or bucket in _NasShareStats.csv: the numbers of its newest completed backup.
    /// </summary>
    public class CNasShareStats
    {
        public const string Complete = "Complete";
        public const string NoCompletedBackup = "NoCompletedBackup";

        /// <summary>Gets or sets the ID VMC.log calls FileShareID or ObjectStorageBucketID. Blank: some shares are missing from the file.</summary>
        public string ServerId { get; set; }

        public string ShareType { get; set; }

        public string Status { get; set; }

        public string ProtectedSize { get; set; }

        public string FilesCount { get; set; }

        public string FoldersCount { get; set; }

        public string LastCompletedBackup { get; set; }

        /// <summary>Gets or sets "True" when the size comes from a job session that skipped files.</summary>
        public string SizeIsMinimum { get; set; }

        /// <summary>Gets or sets why a row is unreadable, or where its numbers come from.</summary>
        public string Detail { get; set; }
    }
}
