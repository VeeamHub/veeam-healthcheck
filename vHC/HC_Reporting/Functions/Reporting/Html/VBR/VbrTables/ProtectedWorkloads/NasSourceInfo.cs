using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers.VB365;
using VeeamHealthCheck.Functions.Reporting.DataTypes;
using VeeamHealthCheck.Functions.Reporting.DataTypes.NAS;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;

namespace VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.ProtectedWorkloads
{
    /// <summary>
    /// One row per file share and bucket. VMC.log lists every share, but reports 0 after an interrupted
    /// backup and counts a share again for each backup copy, so the size and counts come from the newest
    /// completed backup (_NasShareStats.csv) when there is one. Without VMC.log (remote backup server or
    /// appliance) the shares that have a backup are listed from that file alone.
    /// </summary>
    internal class NasSourceInfo
    {
        internal const string NotReported = "Not reported";
        internal const string NoCompletedBackup = "No completed backup";
        internal const string NoBackupFound = "No backup found";

        /// <summary>Gets a value indicating whether the shares were listed without VMC.log.</summary>
        internal bool FromBackupsOnly { get; private set; }

        /// <summary>Gets a value indicating whether the collection has share numbers from backups.</summary>
        internal bool HasBackupNumbers { get; private set; }

        /// <summary>Gets a value indicating whether some backups could not be read, so shares may be missing.</summary>
        internal bool SharesMissing { get; private set; }

        public NasSourceInfo()
        {
        }

        public CProtectedWorkloads NasTable()
        {
            CProtectedWorkloads p = new();

            try
            {
                CCsvParser c = new();
                List<CNasShareStats> stats = new();
                try
                {
                    stats = c.GetNasShareStats().ToList();
                }
                catch (Exception ex)
                {
                    CGlobals.Logger.Warning("_NasShareStats.csv could not be read, so NAS sizes come from VMC.log only: " + ex.Message);
                }

                bool sharesMissing = stats.Any(x => string.IsNullOrWhiteSpace(x.ServerId));
                Dictionary<string, CNasShareStats> byId = new(StringComparer.OrdinalIgnoreCase);
                foreach (var stat in stats.Where(x => !string.IsNullOrWhiteSpace(x.ServerId)))
                {
                    byId[Key(stat.ServerId)] = stat;
                }

                this.HasBackupNumbers = byId.Count > 0;
                this.SharesMissing = sharesMissing;
                HashSet<string> shown = new(StringComparer.OrdinalIgnoreCase);
                bool vmcRows = false;

                foreach (var rec in c.GetDynamicNasShareSize())
                {
                    // File server lines carry no size; every share does, even one whose server is unknown.
                    if (string.IsNullOrEmpty(rec.TotalShareSize))
                    {
                        continue;
                    }

                    vmcRows = true;
                    string id = Key(rec.FileShareID);
                    if (!shown.Add(id) && id.Length > 0)
                    {
                        continue;
                    }

                    byId.TryGetValue(id, out var stat);
                    bool backedUpAsServer = byId.ContainsKey(Key(rec.ParentServerID));
                    bool listIsWhole = byId.Count > 0 && !sharesMissing && !backedUpAsServer;
                    p.nasWorkloads.Add(this.Row(
                        rec.FileShareType, stat, rec.TotalShareSize, rec.TotalFilesCount, rec.TotalFoldersCount, listIsWhole));
                }

                foreach (var rec in c.GetDynamicNasObjectSize())
                {
                    vmcRows = true;
                    string id = Key(rec.ObjectStorageBucketID);
                    if (!shown.Add(id) && id.Length > 0)
                    {
                        continue;
                    }

                    byId.TryGetValue(id, out var stat);
                    p.nasWorkloads.Add(this.Row(
                        "Object", stat, rec.TotalObjectStorageSize, rec.TotalObjectsCount, null, id.Length > 0 && byId.Count > 0 && !sharesMissing));
                }

                // Without VMC.log and without one readable backup there is nothing to list; the caller shows the job summary.
                if (vmcRows || byId.Values.Any(x => x.Status == CNasShareStats.Complete))
                {
                    this.FromBackupsOnly = !vmcRows;
                    foreach (var stat in byId.Where(x => !shown.Contains(x.Key)).Select(x => x.Value))
                    {
                        p.nasWorkloads.Add(this.Row(stat.ShareType, stat, null, null, null, false));
                    }
                }

                CGlobals.Logger.Info(
                    $"NAS shares: {p.nasWorkloads.Count} listed, {byId.Values.Count(x => x.Status == CNasShareStats.Complete)} with a completed backup, "
                    + $"{stats.Count(x => x.Status != CNasShareStats.Complete && x.Status != CNasShareStats.NoCompletedBackup)} unreadable, VMC.log data: {vmcRows}",
                    false);
                foreach (string reason in stats.Where(x => x.Status != CNasShareStats.Complete).Select(x => x.Detail).Where(x => !string.IsNullOrWhiteSpace(x)).Distinct().Take(3))
                {
                    CGlobals.Logger.Info("NAS share size not read: " + reason, false);
                }
            }
            catch (Exception e)
            {
                Console.WriteLine(e);
                throw;
            }

            return p;
        }

        private static string Key(string id) => (id ?? string.Empty).Trim().Trim('{', '}');

        // One unreadable cell must not take down the whole table.
        private static double? Number(string text) => CsvNumber.TryParse(text, out double value) ? value : null;

        private NasWorkloads Row(string type, CNasShareStats stat, string vmcSize, string vmcFiles, string vmcFolders, bool listIsWhole)
        {
            if (stat?.Status == CNasShareStats.Complete)
            {
                return new NasWorkloads
                {
                    FileShareType = type,
                    TotalShareSize = (bool.TryParse(stat.SizeIsMinimum, out bool minimum) && minimum ? "At least " : string.Empty)
                        + this.CalculateStorageString(stat.ProtectedSize),
                    TotalFilesCount = Number(stat.FilesCount),
                    TotalFoldersCount = Number(stat.FoldersCount),
                };
            }

            if (Number(vmcSize) > 0)
            {
                return new NasWorkloads
                {
                    FileShareType = type,
                    TotalShareSize = this.CalculateStorageString(vmcSize),
                    TotalFilesCount = Number(vmcFiles),
                    TotalFoldersCount = Number(vmcFolders),
                };
            }

            // VMC.log writes 0 both for a share without a backup and for one whose last backup was interrupted.
            string reason = stat?.Status == CNasShareStats.NoCompletedBackup ? NoCompletedBackup
                : stat == null && listIsWhole ? NoBackupFound
                : NotReported;
            return new NasWorkloads { FileShareType = type, TotalShareSize = reason };
        }

        private string CalculateStorageString(string size)
        {
            try
            {
                double sizeD = Convert.ToDouble(size);

                // check if size is in TB
                double sizeMB = sizeD / 1024 / 1024;
                double sizeGB = sizeD / 1024 / 1024 / 1024;
                double sizeTB = sizeD / 1024 / 1024 / 1024 / 1024;
                double sizePB = sizeD / 1024 / 1024 / 1024 / 1024 / 1024;

                if (sizePB > 1)
                {
                    return $"{sizePB:0.00} PB";
                }
                else if (sizeTB > 1)
                {
                    return $"{sizeTB:0.00} TB";
                }
                else if (sizeGB > 1)
                {
                    return $"{sizeGB:0.00} GB";
                }
                else if (sizeMB > 1)
                {
                    return $"{sizeMB:0.00} MB";
                }
                else
                {
                    return $"{sizeD / 1024:0.00} KB";
                }
            }
            catch(Exception ex)
            {
                CGlobals.Logger.Warning("Failed to parse NAS source size");
                CGlobals.Logger.Warning(ex.Message);
                return "Undetermined";
            }
        }
    }
}
