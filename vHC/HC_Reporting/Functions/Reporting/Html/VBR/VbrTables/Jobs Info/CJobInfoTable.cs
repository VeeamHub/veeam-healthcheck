using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.DataFormers.AgentJobs;
using VeeamHealthCheck.Functions.Reporting.DataFormers.UncountedRestorePoints;
using VeeamHealthCheck.Functions.Reporting.Html.DataFormers;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Html.VBR;
using VeeamHealthCheck.Reporting.Html.VBR;
using VeeamHealthCheck.Resources.Localization;
using VeeamHealthCheck.Scrubber;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;

namespace VeeamHealthCheck.Functions.Reporting.Html.VBR.VbrTables.Jobs_Info
{
    internal class CJobInfoTable
    {
        private readonly CHtmlFormatting form = new();
        private readonly CDataFormer df = new();
        private readonly CVbrSummaries sum = new();
        private readonly CLogger log = CGlobals.Logger;

        // Job types that support Application Aware Image Processing (guest OS quiescence)
        private static readonly HashSet<string> AaipSupportedJobTypes = new(StringComparer.OrdinalIgnoreCase)
        {
            "Backup",           // VM backups (VMware/Hyper-V)
            "EpAgentBackup",    // Physical/Endpoint backups
            "Replica"           // VM replication
        };

        private static bool JobTypeSupportsAaip(string jobType) => AaipSupportedJobTypes.Contains(jobType);

        // Job types that carry a platform string (external infrastructure / plug-in jobs)
        private static readonly HashSet<string> PlatformJobTypes = new(StringComparer.OrdinalIgnoreCase)
        {
            "VmbApiPolicyTempJob",   // Plug-in backup jobs (Proxmox VE, Nutanix AHV, etc.)
        };

        private static bool JobTypeHasPlatform(string jobType) => PlatformJobTypes.Contains(jobType);

        public CJobInfoTable() { }

        /// <summary>
        /// The #334 note under the job size totals, and the matching JSON field. Only with
        /// VHC_EXPERIMENTS off: with it on, Orphaned &amp; Superseded Backups shows the breakdown.
        /// </summary>
        private string UncountedRestorePointsNote()
        {
            if (CFeatureFlags.ExperimentsEnabled)
            {
                return string.Empty;
            }

            try
            {
                var uncounted = UncountedRestorePointsSummary.Load();
                CGlobals.FullReportJson.UncountedRestorePoints = uncounted;
                return RenderUncountedNote(uncounted);
            }
            catch (Exception e)
            {
                this.log.Error("Uncounted restore points note failed: " + e.Message);
                return string.Empty;
            }
        }

        /// <summary>Renders the note, or nothing when every chain the sweep found is counted in a job.</summary>
        internal static string RenderUncountedNote(UncountedRestorePointsSummary uncounted)
        {
            string message = uncounted?.Message();
            return message == null
                ? string.Empty
                : "<p class=\"label\" id=\"uncounted-restore-points\">" + System.Net.WebUtility.HtmlEncode(message) + "</p>";
        }

        public string Render(bool scrub)
        {
            string s = this.form.SectionStartWithButtonNoTable("jobs", VbrLocalizationHelper.JobInfoTitle, VbrLocalizationHelper.JobInfoBtn);

            string summary = this.sum.JobInfo();

            try
            {
                CCsvParser csvparser = new();
                var source = csvparser.JobCsvParser().OrderBy(x => x.Name).ToList();
                var jobTypes = source.Select(x => x.JobType).Distinct().ToList();

                // Agent rows need the AgentJobs-derived FriendlyType (so standalone shows
                // "Windows Agent Standalone" rather than the parser's generic "Agent
                // Backup"). Per-row cell lookups go through agentJobsByName.
                var agentJobsByName = this.df.AgentJobs
                    .ToDictionary(
                        a => a.JobName ?? string.Empty,
                        a => a,
                        System.StringComparer.OrdinalIgnoreCase);

                // Build the section list. Every JobType is split by its resolved
                // FriendlyType so that rows with different TypeToString values (e.g.,
                // "VMware Backup" vs "Hyper-V Backup" under the same "Backup" enum, or
                // plug-in types like "Proxmox Backup" under "VmbApiPolicyTempJob") each
                // get their own section header. Agent rows use their pre-computed
                // FriendlyType (which carries the Standalone/Managed distinction). All
                // other rows use ResolveJobFriendlyType which consults TypeToString first.
                // See ADR 0020.
                var sections = new List<(string JType, string FriendlyType, List<CJobCsvInfos> Rows)>();
                foreach (var jType in jobTypes)
                {
                    var rowsForType = source.Where(x => x.JobType == jType).ToList();
                    var friendlyGroups = rowsForType
                        .GroupBy(r =>
                        {
                            agentJobsByName.TryGetValue(r.Name ?? string.Empty, out var rec);
                            return CJobTypesParser.ResolveJobFriendlyType(r, rec?.FriendlyType);
                        })
                        .OrderBy(g => g.Key);
                    foreach (var fg in friendlyGroups)
                    {
                        sections.Add((jType, fg.Key, fg.ToList()));
                    }
                }

                try
                {
                    foreach (var section in sections)
                    {
                        var jType = section.JType;
                        var realType = section.FriendlyType;
                        double tSizeGB = 0;
                        double onDiskTotalGB = 0;

                        bool useSourceSize = !(jType == "NasBackupCopy" || jType == "Copy");

                        // Section slugs always include the friendly type suffix so that
                        // multiple friendly subsections under the same raw JobType get
                        // unique HTML anchor ids (e.g. jobTable-backup-vmware-backup vs
                        // jobTable-backup-hyper-v-backup). See ADR 0020.
                        string sectionSlug = (jType ?? "unknown").ToLower()
                            + "-" + (realType ?? "unknown").ToLower().Replace(" ", "-");
                        string jobTable = this.form.SectionStartWithButton("jobTable-" + sectionSlug, realType + " Jobs", string.Empty);
                        s += jobTable;
                        s += this.SetGenericJobTablHeader(useSourceSize, jType);
                        var res = section.Rows;
                        foreach (var job in res)
                        {
                            double onDiskGB = 0;
                            double sourceSizeGB = 0;

                            string row = string.Empty;
                            if (jType == "NasBackup")
                            {
                                var x = csvparser.GetDynamicNasBackup().ToList();

                                // The size columns are optional: a job with no row in _nasBackup.csv,
                                // a job whose size is unknown (blank), or a CSV from an older or
                                // partial collector without the columns at all must show 0, not
                                // throw. CDynamicCsvRecord reads them without a dynamic binder.
                                object nasRow = x.FirstOrDefault(r => CDynamicCsvRecord.GetString((object)r, "name") == job.Name);
                                onDiskGB = Math.Round(CDynamicCsvRecord.GetDouble(nasRow, "ondiskgb"), 2);
                                onDiskTotalGB += onDiskGB;

                                sourceSizeGB = Math.Round(CDynamicCsvRecord.GetDouble(nasRow, "sourcegb"), 2);
                            }
                            else
                            {
                                onDiskGB = Math.Round(job.OnDiskGB ?? 0, 2);
                                onDiskTotalGB += onDiskGB;
                            }

                            string jobName = job.Name;
                            string repoName = job.RepoName;
                            if (scrub)
                            {
                                jobName = CGlobals.Scrubber.ScrubItem(jobName, ScrubItemType.Job);
                                repoName = CGlobals.Scrubber.ScrubItem(repoName, ScrubItemType.Repository);
                            }

                            row += "<tr>";
                            row += this.form.TableDataLeftAligned(jobName, string.Empty);
                            row += this.form.TableData(repoName, string.Empty);

                            if (useSourceSize)
                            {
                                if (jType == "NasBackup")
                                {
                                    row += this.form.TableData(sourceSizeGB.ToString(), string.Empty);
                                    tSizeGB += sourceSizeGB;
                                }
                                else
                                {
                                    double trueSizeGB = Math.Round((job.OriginalSize ?? 0) / 1024 / 1024 / 1024, 2);
                                    double trueSizeTB = Math.Round((job.OriginalSize ?? 0) / 1024 / 1024 / 1024 / 1024, 2);
                                    double trueSizeMB = Math.Round((job.OriginalSize ?? 0) / 1024 / 1024, 2);
                                    tSizeGB += trueSizeGB;
                                    if (trueSizeGB > 999)
                                    {
                                        row += this.form.TableData(trueSizeTB.ToString() + " TB", string.Empty);
                                    }
                                    else if (trueSizeGB < 1)
                                    {
                                        row += this.form.TableData(trueSizeMB.ToString() + " MB", string.Empty);
                                    }
                                    else
                                    {
                                        row += this.form.TableData(trueSizeGB.ToString() + " GB", string.Empty);
                                    }
                                }
                            }
                            else
                            {
                            }

                            row += this.form.TableData(onDiskGB.ToString(), string.Empty);

                            row += job.RetentionType == "Cycles" ? this.form.TableData("Points", string.Empty) : this.form.TableData(job.RetentionType, string.Empty);
                            string retentionValue = job.RetentionType == "Cycles"
                                ? job.RetentionCount
                                : job.RetainDaysToKeep;
                            row += this.form.TableData(retentionValue, string.Empty);

                            row += job.StgEncryptionEnabled == "True" ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);
                            agentJobsByName.TryGetValue(job.Name ?? string.Empty, out var agentRecord);
                            string jobType = CJobTypesParser.ResolveJobFriendlyType(job, agentRecord?.FriendlyType);
                            row += this.form.TableData(jobType, string.Empty);

                            string compressionLevel = string.Empty;
                            if (job.CompressionLevel == "9")
                            {
                                compressionLevel = "Extreme";
                            }
                            else if (job.CompressionLevel == "6")
                            {
                                compressionLevel = "High";
                            }
                            else if (job.CompressionLevel == "5")
                            {
                                compressionLevel = "Optimal";
                            }
                            else if (job.CompressionLevel == "4")
                            {
                                compressionLevel = "Dedupe-Friendly";
                            }
                            else if (job.CompressionLevel == "0")
                            {
                                compressionLevel = "None";
                            }

                            row += this.form.TableData(compressionLevel, string.Empty);

                            string blockSize = string.Empty;
                            if (job.BlockSize == "KbBlockSize1024")
                            {
                                blockSize = "1 MB";
                            }
                            else if (job.BlockSize == "KbBlockSize512")
                            {
                                blockSize = "512 KB";
                            }
                            else if (job.BlockSize == "KbBlockSize256")
                            {
                                blockSize = "256 KB";
                            }
                            else if (job.BlockSize == "KbBlockSize4096")
                            {
                                blockSize = "4 MB";
                            }
                            else if (job.BlockSize == "KbBlockSize8192")
                            {
                                blockSize = "8 MB";
                            }

                            row += this.form.TableData(blockSize, string.Empty);
                            if (job.GfsMonthlyEnabled || job.GfsWeeklyIsEnabled || job.GfsYearlyEnabled)
                            {
                                row += this.form.TableData(this.form.True, string.Empty);
                                var gfsParts = new List<string>();
                                if (job.GfsWeeklyIsEnabled)
                                    gfsParts.Add("Weekly: " + job.GfsWeeklyCount);
                                if (job.GfsMonthlyEnabled)
                                    gfsParts.Add("Monthly: " + job.GfsMonthlyCount);
                                if (job.GfsYearlyEnabled)
                                    gfsParts.Add("Yearly: " + job.GfsYearlyCount);
                                string GfsString = string.Join("<br> ", gfsParts);
                                row += this.form.TableData(GfsString, string.Empty);
                            }
                            else
                            {
                                row += this.form.TableData(this.form.False, string.Empty);
                                row += this.form.TableData(string.Empty, string.Empty);
                            }

                            row += job.EnableFullBackup ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);
                            try
                            {
                                if (job.Algorithm == "Increment" && job.TransformFullToSyntethic == true)
                                {
                                    row += this.form.TableData(this.form.True, string.Empty);
                                }
                                else
                                {
                                    row += this.form.TableData(this.form.False, string.Empty);
                                }
                            }
                            catch
                            {
                                row += this.form.TableData(this.form.False, string.Empty);
                            }

                            row += job.Algorithm == "Syntethic" ? this.form.TableData("Reverse Incremental", string.Empty) : this.form.TableData("Forward Incremental", string.Empty);

                            row += job.IndexingType != "None" ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);

                            // AAIP/Guest Processing columns - only for job types that support it
                            if (JobTypeSupportsAaip(jType))
                            {
                                row += job.AAIPEnabled == "True" ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);
                                row += job.VSSIgnoreErrors == "True" ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);
                                row += job.GuestFSIndexingEnabled == "True" ? this.form.TableData(this.form.True, string.Empty) : this.form.TableData(this.form.False, string.Empty);
                            }

                            // Platform column - only for job types that carry a platform string
                            if (JobTypeHasPlatform(jType))
                            {
                                row += this.form.TableData(job.Platform ?? string.Empty, string.Empty);
                            }

                            row += "</tr>";

                            s += row;
                        }

                        // table summary/totals
                        if (useSourceSize)
                        {
                            s += "<tr>";
                            s += this.form.TableDataLeftAligned("Totals", string.Empty);
                            s += this.form.TableData(string.Empty, string.Empty);

                            double totalSizeTB = Math.Round(tSizeGB / 1024, 2);
                            double totalSizeMB = Math.Round(tSizeGB * 1024, 2);

                            double diskTotalTB = Math.Round(onDiskTotalGB / 1024, 2);
                            double diskTotalMB = Math.Round(onDiskTotalGB * 1024, 2);
                            if (tSizeGB > 999)
                            {
                                s += this.form.TableData(totalSizeTB.ToString() + " TB", string.Empty);
                            }
                            else if (tSizeGB < 1)
                            {
                                s += this.form.TableData(totalSizeMB.ToString() + " MB", string.Empty);
                            }
                            else
                            {
                                s += this.form.TableData(tSizeGB.ToString() + " GB", string.Empty);
                            }

                            if (diskTotalTB > 1)
                            {
                                s += this.form.TableData(onDiskTotalGB.ToString(), "TB");
                            }
                            else if (onDiskTotalGB > 1)
                            {
                                s += this.form.TableData(onDiskTotalGB.ToString(), "GB");
                            }
                            else
                            {
                                s += this.form.TableData(onDiskTotalGB.ToString(), "MB");
                            }
                        }

                        // end each table/section
                        if (useSourceSize)
                        {
                            s += "</tr>";
                        }

                        s += this.form.SectionEndWithEmptyState(s, summary);
                    }

                    s += this.UncountedRestorePointsNote();

                    // add tape table
                    try
                    {
                        CTapeJobInfoTable tapeTable = new();
                        string tt = tapeTable.TapeJobTable();
                        if (tt != string.Empty)
                        {
                            string tableButton = this.form.SectionStartWithButtonNoTable("jobTable-tape", "Tape Jobs", string.Empty);
                            s += tableButton;
                            s += tt;
                            s += this.form.SectionEndNoTable(summary);
                        }
                    }
                    catch (Exception e)
                    {
                        this.log.Error("Tape Job Data import failed. ERROR:");
                        this.log.Error("\t" + e.Message);
                    }

                    // Add Entra Table
                    try
                    {
                        CEntraJobsTable entraTable = new();
                        string et = entraTable.Table();
                        if (et != null && et.Length > 0)
                        {
                            this.log.Debug("Entra jobs table length: " + et.Length);
                            string tableButton = this.form.SectionStartWithButtonNoTable("jobTable-entra", "Entra Jobs", string.Empty);
                            s += tableButton;
                            s += et;
                            s += this.form.SectionEndNoTable(summary);
                        }
                        else
                        {
                            this.log.Info("No Entra backup jobs detected - skipping Entra jobs table", false);
                        }
                    }
                    catch (Exception e)
                    {
                        this.log.Error("Entra Job Data import failed. ERROR:");
                        this.log.Error("\t" + e.Message);
                    }
                }
                catch (Exception e)
                {
                    this.log.Error("Job Info Data import failed. ERROR:");
                    this.log.Error("\t" + e.Message);
                }
            }
            catch (Exception e)
            {
                this.log.Error("Jobs Data import failed. ERROR:");
                this.log.Error("\t" + e.Message);
            }

            try
            {
                s += this.RenderPluginJobs(scrub);
            }
            catch (Exception e)
            {
                this.log.Error("Plugin Job Data import failed: " + e.Message);
            }

            s += this.form.SectionEndNoTable(summary);

            // JSON job info capture
            try
            {
                CCsvParser csvparser = new();
                var source = csvparser.JobCsvParser().ToList();
                List<string> headers = new() { "JobName", "RepoName", "SourceSizeGB", "OnDiskGB", "RetentionScheme", "RetainDays", "Encrypted", "JobType", "CompressionLevel", "BlockSize", "GfsEnabled", "GfsDetails", "ActiveFullEnabled", "SyntheticFullEnabled", "BackupChainType", "IndexingEnabled", "AAIPEnabled", "VSSEnabled", "VSSIgnoreErrors", "GuestFSIndexing", "Platform" };
                List<List<string>> rows = new();

                var agentJobsByName = this.df.AgentJobs
                    .ToDictionary(
                        a => a.JobName ?? string.Empty,
                        a => a,
                        System.StringComparer.OrdinalIgnoreCase);

                foreach (var job in source)
                {
                    string jobName = scrub ? CGlobals.Scrubber.ScrubItem(job.Name, ScrubItemType.Job) : job.Name;
                    string repoName = scrub ? CGlobals.Scrubber.ScrubItem(job.RepoName, ScrubItemType.Repository) : job.RepoName;

                    double sourceSizeGB = Math.Round((job.OriginalSize ?? 0) / 1024.0 / 1024.0 / 1024.0, 2);
                    string compressionLevel = job.CompressionLevel switch
                    {
                        "9" => "Extreme",
                        "6" => "High",
                        "5" => "Optimal",
                        "4" => "Dedupe-Friendly",
                        "0" => "None",
                        _ => job.CompressionLevel,
                    };

                    string blockSize = job.BlockSize switch
                    {
                        "KbBlockSize1024" => "1 MB",
                        "KbBlockSize512" => "512 KB",
                        "KbBlockSize256" => "256 KB",
                        "KbBlockSize4096" => "4 MB",
                        "KbBlockSize8192" => "8 MB",
                        _ => job.BlockSize,
                    };

                    bool gfsEnabled = job.GfsMonthlyEnabled || job.GfsWeeklyIsEnabled || job.GfsYearlyEnabled;
                    var gfsDetailParts = new List<string>();
                    if (job.GfsWeeklyIsEnabled)
                        gfsDetailParts.Add($"Weekly:{job.GfsWeeklyCount}");
                    if (job.GfsMonthlyEnabled)
                        gfsDetailParts.Add($"Monthly:{job.GfsMonthlyCount}");
                    if (job.GfsYearlyEnabled)
                        gfsDetailParts.Add($"Yearly:{job.GfsYearlyCount}");
                    string gfsDetails = gfsEnabled ? string.Join(",", gfsDetailParts) : string.Empty;
                    bool syntheticFull = job.Algorithm == "Increment" && job.TransformFullToSyntethic;
                    string backupChainType = job.Algorithm == "Syntethic" ? "Reverse Incremental" : "Forward Incremental";
                    bool indexingEnabled = job.IndexingType != "None";

                    this.log.Debug($"Job: {jobName}, OnDiskGB: {job.OnDiskGB}");

                    string retentionValue = job.RetentionType == "Cycles" ? job.RetentionCount : job.RetainDaysToKeep;
                    rows.Add(new List<string>
                    {
                        jobName,
                        repoName,
                        sourceSizeGB.ToString(),
                        (job.OnDiskGB ?? 0).ToString(),
                        job.RetentionType == "Cycles" ? "Points" : job.RetentionType,
                        retentionValue,
                        job.StgEncryptionEnabled,
                        CJobTypesParser.ResolveJobFriendlyType(job,
                            agentJobsByName.TryGetValue(job.Name ?? string.Empty, out var agentRecord)
                                ? agentRecord.FriendlyType
                                : null),
                        compressionLevel,
                        blockSize,
                        gfsEnabled.ToString(),
                        gfsDetails,
                        job.EnableFullBackup.ToString(),
                        syntheticFull.ToString(),
                        backupChainType,
                        indexingEnabled.ToString(),
                        job.AAIPEnabled?.ToString() ?? "",
                        job.VSSEnabled?.ToString() ?? "",
                        job.VSSIgnoreErrors?.ToString() ?? "",
                        job.GuestFSIndexingEnabled?.ToString() ?? "",
                        job.Platform ?? "",
                    });
                }

                CHtmlTables.SetSectionPublic("jobInfo", headers, rows, summary);
            }
            catch (Exception ex)
            {
                this.log.Error("Failed to capture jobInfo JSON section: " + ex.Message);
            }

            return s;
        }

        private string RenderPluginJobs(bool scrub)
        {
            CCsvParser csv = new();
            var jobs = csv.PluginCsvParser().ToList();
            if (jobs.Count == 0)
                return string.Empty;

            var repositories = csv.GetDynamicSobr().Cast<object>()
                .Concat(csv.GetDynamicRepo().Cast<object>())
                .Select(row => (Id: CDynamicCsvRecord.GetString(row, "Id"),
                    Name: CDynamicCsvRecord.GetString(row, "Name")))
                .Where(repo => !string.IsNullOrEmpty(repo.Id) && !string.IsNullOrEmpty(repo.Name))
                .ToLookup(repo => repo.Id, repo => repo.Name, StringComparer.OrdinalIgnoreCase);

            string result = string.Empty;
            foreach (var group in jobs.GroupBy(job => string.IsNullOrWhiteSpace(job.Type) ? "Unknown" : job.Type,
                         StringComparer.OrdinalIgnoreCase).OrderBy(group => group.Key))
            {
                string slug = Uri.EscapeDataString(group.Key.ToLowerInvariant());
                var table = new CSectionTable<CPluginCsvInfo>("jobTable-plugin-" + slug, "Plugin " + group.Key + " Jobs")
                    .Column("Job Name", string.Empty, job =>
                        scrub ? CGlobals.Scrubber.ScrubItem(job.Name, ScrubItemType.Job) : job.Name, leftAlign: true)
                    .Column("Target Repository", string.Empty, job =>
                    {
                        string repository = repositories[job.TargetRepositoryId].FirstOrDefault() ?? job.TargetRepositoryId;
                        return scrub ? CGlobals.Scrubber.ScrubItem(repository, ScrubItemType.Repository) : repository;
                    })
                    .Column("Enabled", string.Empty, job => job.IsEnabled)
                    .Column("Description", string.Empty, job =>
                        scrub ? CGlobals.Scrubber.ScrubItem(job.Description, ScrubItemType.Item) : job.Description);

                result += table.Render(group.OrderBy(job => job.Name));
            }

            return result;
        }

        private string SetGenericJobTablHeader(bool useSourceSize, string jobType = null)
        {
            bool showAaipColumns = jobType != null && JobTypeSupportsAaip(jobType);

            string s = string.Empty;
            s += this.form.TableHeaderLeftAligned(VbrLocalizationHelper.JobInfo0, VbrLocalizationHelper.JobInfo0TT);
            s += this.form.TableHeader(VbrLocalizationHelper.JobInfo1, VbrLocalizationHelper.JobInfo1TT);
            if (useSourceSize)
            {
                s += this.form.TableHeader(VbrLocalizationHelper.JobInfo2, VbrLocalizationHelper.JobInfo2TT);
            }

            s += this.form.TableHeader("Est. On Disk GB", "Estimated size of the backup data on-disk.");
            s += this.form.TableHeader("Retention Scheme", "Is the job set to keep backups for X number of Days or Points");
            s += this.form.TableHeader(VbrLocalizationHelper.JobInfo3, VbrLocalizationHelper.JobInfo3TT);
            s += this.form.TableHeader(VbrLocalizationHelper.JobInfo4, VbrLocalizationHelper.JobInfo4TT);
            s += this.form.TableHeader(VbrLocalizationHelper.JobInfo5, VbrLocalizationHelper.JobInfo5TT);

            s += this.form.TableHeader("Compression Level", "Level of compression used in the job");
            s += this.form.TableHeader("Block Size", "Block Size set for the job");
            s += this.form.TableHeader("GFS Enabled", "True if any GFS Periods are enabled");
            s += this.form.TableHeader("GFS Retention", "Details about the GFS Retention period");
            s += this.form.TableHeader("Active Full Enabled", string.Empty);
            s += this.form.TableHeader("Synthetic Full Enabled", string.Empty);
            s += this.form.TableHeader("Backup Chain Type", "Type of backup chain used in the job");
            s += this.form.TableHeader("Indexing Enabled", string.Empty);

            if (showAaipColumns)
            {
                s += this.form.TableHeader("AAIP Enabled", "Enable application-aware processing checkbox in job settings");
                s += this.form.TableHeader("VSS Ignore Errors", "Continue backup if VSS errors occur");
                s += this.form.TableHeader("Guest FS Indexing", "Guest file system indexing enabled for file-level restore");
            }

            bool showPlatformColumn = jobType != null && JobTypeHasPlatform(jobType);
            if (showPlatformColumn)
            {
                s += this.form.TableHeader("Platform", CHtmlTablesHelper.PlatformColumnTooltip);
            }

            s += this.form.TableHeaderEnd();
            s += this.form.TableBodyStart();

            return s;
        }
    }
}
