// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using CsvHelper;
using CsvHelper.Configuration;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection.PortableExecutable;

// using VeeamHealthCheck.Functions.Reporting.CsvHandlers.Proxies;
// using VeeamHealthCheck.Functions.Reporting.CsvHandlers.Repositories;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers.VB365;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;
using VeeamHealthCheck.Functions.Reporting.DataTypes;
using VeeamHealthCheck.Functions.Reporting.DataTypes.NAS;
using VeeamHealthCheck.Functions.Reporting.DataTypes.Tape;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    public class CCsvParser
    {
        private readonly CLogger log = CGlobals.Logger;
        private readonly CCsvReader vbrReader = new();
        private static readonly CCsvReader vbrReaderStatic = new();
        private readonly CCsvReader vboReader = new();

        // CSV Paths.
        public string sessionPath = "VeeamSessionReport";
        public string outPath;// = CVariables.vbrDir;
        public readonly string sobrExtReportName = "SOBRExtents";
        public readonly string sobrReportName = "SOBRs";
        public static readonly string proxyReportName = "Proxies";
        public readonly string repoReportName = "Repositories";
        public readonly string serverReportName = "Servers";
        public readonly string licReportName = "LicInfo";
        public readonly string wanReportName = "WanAcc";
        public static readonly string cdpProxReportName = "CdpProxy";
        public static readonly string hvProxReportName = "HvProxy";
        public static readonly string nasProxReportName = "NasProxy";
        public readonly string bnrInfoName = "vbrinfo";
        public readonly string bjobs = "bjobs";
        public readonly string capTier = "capTier";
        public readonly string archTier = "archTier";
        public readonly string trafficRules = "trafficRules";
        public readonly string configBackup = "configBackup";
        public readonly string regOptions = "regkeys";
        public readonly string waits = "waits";
        public readonly string ViProtected = "ViProtected";
        public readonly string viUnprotected = "ViUnprotected";
        public readonly string physProtected = "PhysProtected";
        public readonly string physNotProtected = "PhysNotProtected";
        public readonly string HvProtected = "HvProtected";
        public readonly string HvUnprotected = "HvUnprotected";
        public readonly string otherProtected = "OtherProtected";
        public readonly string protectedStatus = "ProtectedStatus";
        public readonly string licUsage = "LicUsage";
        public readonly string malware = "malware_settings";
        public readonly string malwareObjects = "malware_infectedobject";
        public readonly string malwareEvents = "malware_events";
        public readonly string malwareExclusions = "malware_exclusions";
        public readonly string nasFileData = "NasFileData";
        public readonly string nasShareSize = "NasSharesize";
        public readonly string nasObjectSize = "NasObjectSourceStorageSize";
        public readonly string nasShareStats = "NasShareStats";
        public readonly string compliance = "SecurityCompliance";
        public readonly string complianceCatalog = "_SecurityComplianceCatalog";
        public readonly string complianceMeta = "SecurityComplianceMeta";
        public readonly string allServersRequirements = "AllServersRequirementsComparison";

        // Job files
        public readonly string piReportName = "pluginjobs";
        public readonly string jobReportName = "Jobs";
        private const string BackupCopyParentWorkerJobType = "SimpleBackupCopyParentWorker";

        // make string for these job types: "AgentBackupJob.csv", "catalystJob", "cdpjobs", EndpointJob, nasBackup, nasBCJ, SureBackupJob
        public readonly string agentBackupJob = "AgentBackupJob";
        public readonly string catalystJob = "catalystJob";
        public readonly string cdpjobs = "cdpjobs";
        public readonly string EndpointJob = "EndpointJob";
        public readonly string nasBackup = "nasBackup";
        public readonly string nasBCJ = "nasBCJ";
        public readonly string SureBackupJob = "SureBackupJob";
        public readonly string orphanedSupersededBackups = "orphanedSupersededBackups";
        public readonly string orphanedSupersededBackupsMeta = "orphanedSupersededBackupsMeta";
        public readonly string uncountedRestorePoints = "uncountedRestorePoints";

        public readonly string tapeJobInfo = "TapeJobs";

        // Replication
        public readonly string replicaJobs = "ReplicaJobs";
        public readonly string replicas = "Replicas";
        public readonly string failoverPlans = "FailoverPlans";

        // Tape Infrastructure
        public readonly string tapeServers = "TapeServers";
        public readonly string tapeLibraries = "TapeLibraries";
        public readonly string tapeMediaPools = "TapeMediaPools";
        public readonly string tapeVaults = "TapeVaults";

        // Cloud Connect
        public readonly string cloudGateways = "CloudGateways";
        public readonly string cloudTenants = "CloudTenants";
        public readonly string cloudGatewayPools = "CloudGatewayPools";
        public readonly string cloudTenantBackupResources = "CloudTenantBackupResources";
        public readonly string cloudTenantReplicationResources = "CloudTenantReplicationResources";
        public readonly string cloudHardwarePlans = "CloudHardwarePlans";
        public readonly string cloudHardwarePlanDatastores = "CloudHardwarePlanDatastores";
        public readonly string cloudReplicas = "CloudReplicas";
        public readonly string cloudFailoverPlans = "CloudFailoverPlans";
        public readonly string cloudFailoverPlanObjects = "CloudFailoverPlanObjects";

        // SureBackup Details
        public readonly string sureBackupAppGroups = "SureBackupAppGroups";
        public readonly string sureBackupVirtualLabs = "SureBackupVirtualLabs";

        // General Settings
        public readonly string emailNotification = "EmailNotification";
        public readonly string credentials = "Credentials";
        public readonly string objectStorageRepos = "ObjectStorageRepos";
        public readonly string userRoles = "UserRoles";
        public readonly string locations = "Locations";

        // VBO Files
        private readonly string vboGlobalCsv = "Global";
        private readonly string vboProxies = "Proxies";
        private readonly string vboRBAC = "RBACRoles";
        private readonly string vboRepositories = "LocalRepositories";
        private readonly string vboSecurity = "Security";
        private readonly string vboController = "Controller";
        private readonly string vboControllerDriver = "ControllerDrives";
        private readonly string vboJobSessions = "JobSessions";
        private readonly string vboJobStats = "JobStats";
        private readonly string vboObjectRepos = "ObjectRepositories";
        private readonly string vboOrganizations = "Organizations";
        private readonly string vboPermissions = "Permissions";
        private readonly string vboProtectionStatus = "ProtectionStatus";
        private readonly string vboLiceOverView = "LicenseOverviewReport";
        private readonly string vboMailboxProtection = "MailboxProtection";
        private readonly string StorageConsumption = "StorageConsumption";
        private readonly string vboJobs = "Jobs";
        private readonly string vboProcStat = "ProcessingStats";

        public CCsvParser()
        {
            this.Start(null);
        }

        public CCsvParser(string csvRepo)
        {
            this.Start(csvRepo);
        }

        private void Start(string csvRepo)
        {
            if (string.IsNullOrEmpty(csvRepo))
            {
                this.outPath = CVariables.vbrDir;
            }
            else
            {
                this.outPath = csvRepo;
            }
        }

        private IEnumerable<dynamic> VbrGetDynamicCsvRecs(string file, string vbrOrVboPath)
        {
            var res = this.VbrFileReader(file);
            if (res != null)
            {

                return ReadRows(res);
            }


            return Enumerable.Empty<dynamic>();
        }

        private static IEnumerable<dynamic> VbrGetDynamicCsvRecsStatic(string file, string vbrOrVboPath)
        {
            var res = VbrFileReaderStatic(file);
            if (res != null)
            {

                return ReadRows(res);
            }


            return Enumerable.Empty<dynamic>();
        }

        private IEnumerable<dynamic> VboGetDynamicCsvRecs(string file, string vbrOrVboPath)
        {
            var res = this.VboFileReader(file);
            if (res != null)
            {

                return ReadRows(res);
            }


            return Enumerable.Empty<dynamic>();
        }
        #region m365CsvParser

        public IEnumerable<CGlobalCsv> GetDynamicVboGlobal()
        {
            var res = this.VboFileReader(this.vboGlobalCsv);
            if (res != null)
            {

                return ReadAll<CGlobalCsv>(res);
            }


            return Enumerable.Empty<CGlobalCsv>();
        }

        public IEnumerable<dynamic> GetDynamicVboProxies()
        {
            return this.VboGetDynamicCsvRecs(this.vboProxies, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynamicVboRbac()
        {
            return this.VboGetDynamicCsvRecs(this.vboRBAC, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynamicVboJobs()
        {
            return this.VboGetDynamicCsvRecs(this.vboJobs, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynamicVboProcStat()
        {
            return this.VboGetDynamicCsvRecs(this.vboProcStat, CVariables.vb365dir);
        }

        public IEnumerable<CLocalRepos> GetDynamicVboRepo()
        {
            // return VboGetDynamicCsvRecs(_vboRepositories, CVariables.vb365dir);
            var res = this.VboFileReader(this.vboRepositories);
            if (res != null)
            {

                return ReadAll<CLocalRepos>(res);
            }


            return Enumerable.Empty<CLocalRepos>();

            // return FileFinder(_vboRepositories, CVariables.vb365dir).GetRecords<CLocalRepos>();
        }

        public IEnumerable<CSecurityCsv> GetDynamicVboSec()
        {
            // return FileFinder(_vboSecurity, CVariables.vb365dir).GetRecords<CSecurityCsv>();
            var res = this.VboFileReader(this.vboSecurity);
            if (res != null)
            {

                return ReadAll<CSecurityCsv>(res);
            }


            return Enumerable.Empty<CSecurityCsv>();
        }

        public IEnumerable<dynamic> GetDynVboController()
        {
            return this.VboGetDynamicCsvRecs(this.vboController, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboControllerDriver()
        {
            return this.VboGetDynamicCsvRecs(this.vboControllerDriver, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboJobSess()
        {
            return this.VboGetDynamicCsvRecs(this.vboJobSessions, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboJobStats()
        {
            return this.VboGetDynamicCsvRecs(this.vboJobStats, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboObjRepo()
        {
            return this.VboGetDynamicCsvRecs(this.vboObjectRepos, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboOrg()
        {
            return this.VboGetDynamicCsvRecs(this.vboOrganizations, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboPerms()
        {
            return this.VboGetDynamicCsvRecs(this.vboPermissions, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboProtStat()
        {
            return this.VboGetDynamicCsvRecs(this.vboProtectionStatus, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboLicOver()
        {
            return this.VboGetDynamicCsvRecs(this.vboLiceOverView, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboMbProtRep()
        {
            return this.VboGetDynamicCsvRecs(this.vboMailboxProtection, CVariables.vb365dir);
        }

        public IEnumerable<dynamic> GetDynVboMbStgConsumption()
        {
            return this.VboGetDynamicCsvRecs(this.StorageConsumption, CVariables.vb365dir);
        }

        #endregion

        #region DynamicCsvParsers-VBR

        public IEnumerable<dynamic> GetDynamicLicenseCsv()
        {
            return this.VbrGetDynamicCsvRecs(this.licReportName, CVariables.vbrDir);

            // return FileFinder(_licReportName).GetRecords<dynamic>();
        }

        public IEnumerable<dynamic> GetDynamicVbrInfo()
        {
            return this.VbrGetDynamicCsvRecs(this.bnrInfoName, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicConfigBackup()
        {
            return this.VbrGetDynamicCsvRecs(this.configBackup, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetPhysProtected()
        {
            return this.VbrGetDynamicCsvRecs(this.physProtected, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetPhysNotProtected()
        {
            return this.VbrGetDynamicCsvRecs(this.physNotProtected, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicJobInfo()
        {
            return this.VbrGetDynamicCsvRecs(this.jobReportName, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicPluginJobs()
        {
            return this.VbrGetDynamicCsvRecs(this.piReportName, CVariables.vbrDir);
        }

        // make similar method as line 244 for the newly added file names
        public IEnumerable<dynamic> GetDynamicAgentBackupJob()
        {
            return this.VbrGetDynamicCsvRecs(this.agentBackupJob, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCatalystJob()
        {
            return this.VbrGetDynamicCsvRecs(this.catalystJob, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCdpJobs()
        {
            return this.VbrGetDynamicCsvRecs(this.cdpjobs, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicEndpointJob()
        {
            return this.VbrGetDynamicCsvRecs(this.EndpointJob, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicNasBackup()
        {
            return this.VbrGetDynamicCsvRecs(this.nasBackup, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicOrphanedSupersededBackups()
        {
            return this.VbrGetDynamicCsvRecs(this.orphanedSupersededBackups, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicOrphanedSupersededBackupsMeta()
        {
            return this.VbrGetDynamicCsvRecs(this.orphanedSupersededBackupsMeta, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicUncountedRestorePoints()
        {
            return this.VbrGetDynamicCsvRecs(this.uncountedRestorePoints, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicNasBCJ()
        {
            return this.VbrGetDynamicCsvRecs(this.nasBCJ, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicSureBackupJob()
        {
            return this.VbrGetDynamicCsvRecs(this.SureBackupJob, CVariables.vbrDir);
        }

        // Replication
        public IEnumerable<dynamic> GetDynamicReplicaJobs()
        {
            return this.VbrGetDynamicCsvRecs(this.replicaJobs, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicReplicas()
        {
            return this.VbrGetDynamicCsvRecs(this.replicas, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicFailoverPlans()
        {
            return this.VbrGetDynamicCsvRecs(this.failoverPlans, CVariables.vbrDir);
        }

        // Tape Infrastructure
        public IEnumerable<dynamic> GetDynamicTapeServers()
        {
            return this.VbrGetDynamicCsvRecs(this.tapeServers, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicTapeLibraries()
        {
            return this.VbrGetDynamicCsvRecs(this.tapeLibraries, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicTapeMediaPools()
        {
            return this.VbrGetDynamicCsvRecs(this.tapeMediaPools, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicTapeVaults()
        {
            return this.VbrGetDynamicCsvRecs(this.tapeVaults, CVariables.vbrDir);
        }

        // Cloud Connect
        public IEnumerable<dynamic> GetDynamicCloudGateways()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudGateways, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudTenants()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudTenants, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudGatewayPools()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudGatewayPools, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudTenantBackupResources()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudTenantBackupResources, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudTenantReplicationResources()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudTenantReplicationResources, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudHardwarePlans()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudHardwarePlans, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudHardwarePlanDatastores()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudHardwarePlanDatastores, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudReplicas()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudReplicas, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudFailoverPlans()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudFailoverPlans, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCloudFailoverPlanObjects()
        {
            return this.VbrGetDynamicCsvRecs(this.cloudFailoverPlanObjects, CVariables.vbrDir);
        }

        // SureBackup Details
        public IEnumerable<dynamic> GetDynamicSureBackupAppGroups()
        {
            return this.VbrGetDynamicCsvRecs(this.sureBackupAppGroups, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicSureBackupVirtualLabs()
        {
            return this.VbrGetDynamicCsvRecs(this.sureBackupVirtualLabs, CVariables.vbrDir);
        }

        // General Settings
        public IEnumerable<dynamic> GetDynamicEmailNotification()
        {
            return this.VbrGetDynamicCsvRecs(this.emailNotification, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCredentials()
        {
            return this.VbrGetDynamicCsvRecs(this.credentials, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicObjectStorageRepos()
        {
            return this.VbrGetDynamicCsvRecs(this.objectStorageRepos, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicLocations()
        {
            return this.VbrGetDynamicCsvRecs(this.locations, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicUserRoles()
        {
            return this.VbrGetDynamicCsvRecs(this.userRoles, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamincConfigBackup()
        {
            return this.VbrGetDynamicCsvRecs(this.configBackup, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamincNetRules()
        {
            return this.VbrGetDynamicCsvRecs(this.trafficRules, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicRepo()
        {
            return this.VbrGetDynamicCsvRecs(this.repoReportName, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicSobrExt()
        {
            return this.VbrGetDynamicCsvRecs(this.sobrExtReportName, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicSobr()
        {
            return this.VbrGetDynamicCsvRecs(this.sobrReportName, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicCapTier()
        {
            return this.VbrGetDynamicCsvRecs(this.capTier, CVariables.vbrDir);
        }

        public IEnumerable<dynamic> GetDynamicArchiveTier()
        {
            return this.VbrGetDynamicCsvRecs(this.archTier, CVariables.vbrDir);
        }

        public static IEnumerable<dynamic> GetDynViProxy()
        {
            return VbrGetDynamicCsvRecsStatic(proxyReportName, CVariables.vbrDir);
        }

        public static IEnumerable<dynamic> GetDynHvProxy()
        {
            return VbrGetDynamicCsvRecsStatic(hvProxReportName, CVariables.vbrDir);
        }

        public static IEnumerable<dynamic> GetDynNasProxy()
        {
            return VbrGetDynamicCsvRecsStatic(nasProxReportName, CVariables.vbrDir);
        }

        public static IEnumerable<dynamic> GetDynCdpProxy()
        {
            return VbrGetDynamicCsvRecsStatic(cdpProxReportName, CVariables.vbrDir);
        }
        #endregion

        #region oldCsvParsers

        public IEnumerable<CJobSessionCsvInfos> SessionCsvParser()
        {
            var res = this.VbrFileReader(this.sessionPath);
            if (res != null)
            {

                return ReadAll<CJobSessionCsvInfos>(res);
            }


            return Enumerable.Empty<CJobSessionCsvInfos>();
        }

        public IEnumerable<CBnRCsvInfo> BnrCsvParser()
        {
            var res = this.VbrFileReader(this.bnrInfoName);
            if (res != null)
            {

                return ReadAll<CBnRCsvInfo>(res);
            }


            return Enumerable.Empty<CBnRCsvInfo>();
        }

        // The canonical VBR-info CSV suffix. Collection writes every CSV as
        // "{vbrServerName}_{token}.csv" and the containing folder is also named after the
        // VBR server (see CVariables.GetVbrDirWithTimestamp). The filename prefix is therefore
        // the authoritative VBR server name for BOTH live runs and imports — and, unlike the
        // PgHost/MsHost columns inside vbrinfo.csv, it is immune to the database living on a
        // separate host (issue #158).
        private const string VbrInfoCsvSuffix = "_vbrinfo.csv";

        /// <summary>
        /// Extracts the VBR server name from a collected CSV file name of the form
        /// "{server}_vbrinfo.csv" (e.g. "vbr-v13-rtm.home.lab_vbrinfo.csv" -> "vbr-v13-rtm.home.lab").
        /// Anchors on the known "_vbrinfo.csv" suffix so server names containing dots (FQDNs) are
        /// preserved and tokens that themselves contain underscores cannot corrupt the result.
        /// Returns null when the name does not match the expected pattern.
        /// </summary>
        public static string ExtractServerNameFromCsvFileName(string fileName)
        {
            if (string.IsNullOrEmpty(fileName))
                return null;

            // These file names originate from the VBR server's (always-Windows) collection
            // folder structure, independent of the OS this parser runs on, so the separator
            // must be treated as literal rather than via Path.GetFileName's host-OS behavior
            // (which ignores '\' entirely on non-Windows).
            int lastSeparator = fileName.LastIndexOfAny(new[] { '\\', '/' });
            if (lastSeparator >= 0)
            {
                fileName = fileName[(lastSeparator + 1)..];
            }

            if (!fileName.EndsWith(VbrInfoCsvSuffix, StringComparison.OrdinalIgnoreCase))
                return null;

            string server = fileName.Substring(0, fileName.Length - VbrInfoCsvSuffix.Length);
            return string.IsNullOrWhiteSpace(server) ? null : server;
        }

        /// <summary>
        /// Resolves the VBR server name by locating the "{server}_vbrinfo.csv" file beneath the
        /// supplied collection directory and reading its filename prefix. This is the source of
        /// truth for report naming because collection itself derived the same name when it wrote
        /// the folder/files. Works for live and imported datasets alike. Returns null when no
        /// vbrinfo CSV is present or the directory does not exist.
        /// </summary>
        public static string ResolveServerNameFromCsvDir(string csvDirectory)
        {
            if (string.IsNullOrEmpty(csvDirectory) || !Directory.Exists(csvDirectory))
                return null;

            try
            {
                string match = Directory
                    .EnumerateFiles(csvDirectory, "*" + VbrInfoCsvSuffix, SearchOption.AllDirectories)
                    .FirstOrDefault();

                return match == null ? null : ExtractServerNameFromCsvFileName(match);
            }
            catch (Exception)
            {
                return null;
            }
        }

        public IEnumerable<CSobrExtentCsvInfos> SobrExtParser()
        {
            this.log.Info($"[CCsvParser] Looking for SOBR Extent CSV file: {this.sobrExtReportName}");
            var res = this.VbrFileReader(this.sobrExtReportName);
            if (res != null)
            {
                this.log.Info($"[CCsvParser] SOBR Extent CSV file found and opened successfully");
                return ReadAll<CSobrExtentCsvInfos>(res);
            }

            this.log.Warning($"[CCsvParser] SOBR Extent CSV file not found: {this.sobrExtReportName}");
            return Enumerable.Empty<CSobrExtentCsvInfos>();
        }

        public IEnumerable<CWaitsCsv> WaitsCsvReader()
        {
            var res = this.VbrFileReader(this.waits);
            if (res != null)
            {

                return ReadAll<CWaitsCsv>(res);
            }


            return Enumerable.Empty<CWaitsCsv>();
        }

        public IEnumerable<COtherProtected> OtherProtectedReader() => this.ReadVbr<COtherProtected>(this.otherProtected);

        public IEnumerable<CProtectedStatus> ProtectedStatusReader() => this.ReadVbr<CProtectedStatus>(this.protectedStatus);

        public IEnumerable<CLicenseUse> LicenseUseReader() => this.ReadVbr<CLicenseUse>(this.licUsage);

        private IEnumerable<T> ReadVbr<T>(string file)
        {
            var res = this.VbrFileReader(file);
            return res != null ? ReadAll<T>(res) : Enumerable.Empty<T>();
        }

        public IEnumerable<CViProtected> ViProtectedReader()
        {
            var res = this.VbrFileReader(this.ViProtected);
            if (res != null)
            {

                return ReadAll<CViProtected>(res);
            }


            return Enumerable.Empty<CViProtected>();
        }

        public IEnumerable<CViProtected> ViUnProtectedReader()
        {
            var res = this.VbrFileReader(this.viUnprotected);
            if (res != null)
            {

                return ReadAll<CViProtected>(res);
            }


            return Enumerable.Empty<CViProtected>();
        }

        public IEnumerable<CViProtected> HvProtectedReader()
        {
            var res = this.VbrFileReader(this.HvProtected);
            if (res != null)
            {

                return ReadAll<CViProtected>(res);
            }


            return Enumerable.Empty<CViProtected>();
        }

        public IEnumerable<CViProtected> HvUnProtectedReader()
        {
            var res = this.VbrFileReader(this.HvUnprotected);
            if (res != null)
            {

                return ReadAll<CViProtected>(res);
            }


            return Enumerable.Empty<CViProtected>();
        }

        public IEnumerable<CMalwareObject> MalwareSettings()
        {
            var res = this.VbrFileReader(this.malware);
            if (res != null)
            {
                res.Context.RegisterClassMap<CMalwareObjectMap>();
                return ReadAll<CMalwareObject>(res);
            }

            return Enumerable.Empty<CMalwareObject>();
        }

        public IEnumerable<CMalwareInfectedObjects> MalwareInfectedObjects()
        {
            var res = this.VbrFileReader(this.malwareObjects);
            if (res != null)
            {

                return ReadAll<CMalwareInfectedObjects>(res);
            }


            return Enumerable.Empty<CMalwareInfectedObjects>();
        }

        public IEnumerable<CMalwareEvents> MalwareEvents()
        {
            var res = this.VbrFileReader(this.malwareEvents);
            if (res != null)
            {

                return ReadAll<CMalwareEvents>(res);
            }


            return Enumerable.Empty<CMalwareEvents>();
        }

        public IEnumerable<CComplianceCsv> ComplianceCsv()
        {
            var res = this.VbrFileReader(this.compliance);
            if (res != null)
            {

                return ReadAll<CComplianceCsv>(res);
            }


            return Enumerable.Empty<CComplianceCsv>();
        }

        public IEnumerable<CComplianceCatalogCsv> ComplianceCatalogCsv()
        {
            var res = this.VbrFileReader(this.complianceCatalog);
            if (res != null)
            {
                return ReadAll<CComplianceCatalogCsv>(res);
            }

            return Enumerable.Empty<CComplianceCatalogCsv>();
        }

        public CComplianceMetaCsv ComplianceMetaCsv()
        {
            var res = this.VbrFileReader(this.complianceMeta);
            if (res == null) return null;
            return ReadAll<CComplianceMetaCsv>(res).FirstOrDefault();
        }

        public IEnumerable<CMalwareExcludedItem> MalwareExclusions()
        {
            var res = this.VbrFileReader(this.malwareExclusions);
            if (res != null)
            {

                return ReadAll<CMalwareExcludedItem>(res);
            }


            return Enumerable.Empty<CMalwareExcludedItem>();
        }

        // public IEnumerable<CNasFileDataVmc> GetDynamicNasFileData()
        // {
        //    var res = VbrFileReader(_nasFileData);
        //    if (res != null)
        //        return ReadAll<CNasFileDataVmc>(res);
        //    return null;
        // }
        public IEnumerable<CNasVmcInfo> GetDynamicNasShareSize()
        {
            var res = this.VbrFileReader(this.nasShareSize);
            if (res != null)
            {

                return ReadAll<CNasVmcInfo>(res);
            }


            return Enumerable.Empty<CNasVmcInfo>();
        }

        public IEnumerable<CEntraTenant> GetDynamicEntraTenants()
        {
            var res = this.VbrFileReader("entraTenants");
            if (res != null)
            {

                return ReadAll<CEntraTenant>(res);
            }


            return Enumerable.Empty<CEntraTenant>();
        }

        public IEnumerable<CEntraLogJobs> GetDynamicEntraLogJobs()
        {
            var res = this.VbrFileReader("entraLogJob");
            if (res != null)
            {

                return ReadAll<CEntraLogJobs>(res);
            }


            return Enumerable.Empty<CEntraLogJobs>();
        }

        public IEnumerable<CEntraTenantJobs> GetDynamicEntraTenantJobs()
        {
            var res = this.VbrFileReader("entraTenantJob");
            if (res != null)
            {

                return ReadAll<CEntraTenantJobs>(res);
            }


            return Enumerable.Empty<CEntraTenantJobs>();
        }

        public IEnumerable<CNasShareStats> GetNasShareStats()
        {
            var res = this.VbrFileReader(this.nasShareStats);
            return res != null ? ReadAll<CNasShareStats>(res) : Enumerable.Empty<CNasShareStats>();
        }

        public IEnumerable<CObjectShareVmcInfo> GetDynamicNasObjectSize()
        {
            var res = this.VbrFileReader(this.nasObjectSize);
            if (res != null)
            {

                return ReadAll<CObjectShareVmcInfo>(res);
            }


            return Enumerable.Empty<CObjectShareVmcInfo>();
        }

        public IEnumerable<CTapeJobInfo> GetTapeJobInfoFromCsv()
        {
            var res = this.VbrFileReader(this.tapeJobInfo);
            if (res != null)
            {

                return ReadAll<CTapeJobInfo>(res);
            }


            return Enumerable.Empty<CTapeJobInfo>();
        }

        public IEnumerable<CRegOptionsCsv> RegOptionsCsvParser()
        {
            var res = this.VbrFileReader(this.regOptions);
            if (res != null)
            {

                return ReadAll<CRegOptionsCsv>(res);
            }


            return Enumerable.Empty<CRegOptionsCsv>();
        }

        public IEnumerable<CConfigBackupCsv> ConfigBackupCsvParser()
        {
            var res = this.VbrFileReader(this.configBackup);
            if (res != null)
            {

                return ReadAll<CConfigBackupCsv>(res);
            }


            return Enumerable.Empty<CConfigBackupCsv>();
        }

        public IEnumerable<CNetTrafficRulesCsv> NetTrafficCsvParser()
        {
            var res = this.VbrFileReader(this.trafficRules);
            if (res != null)
            {

                return ReadAll<CNetTrafficRulesCsv>(res);
            }


            return Enumerable.Empty<CNetTrafficRulesCsv>();
        }

        public IEnumerable<CCapTierCsv> CapTierCsvParser()
        {
            var res = this.VbrFileReader(this.capTier);
            if (res != null)
            {

                return ReadAll<CCapTierCsv>(res);
            }


            return Enumerable.Empty<CCapTierCsv>();
        }

        public IEnumerable<CArchiveTierCsv> ArchiveTierCsvParser()
        {
            var res = this.VbrFileReader(this.archTier);
            if (res != null)
            {
                return ReadAll<CArchiveTierCsv>(res);
            }

            return Enumerable.Empty<CArchiveTierCsv>();
        }

        public IEnumerable<CPluginCsvInfo> PluginCsvParser()
        {
            var res = this.VbrFileReader(this.piReportName);
            if (res != null)
            {

                return ReadAll<CPluginCsvInfo>(res);
            }


            return Enumerable.Empty<CPluginCsvInfo>();
        }

        public IEnumerable<CWanCsvInfos> WanParser()
        {
            var res = this.VbrFileReader(this.wanReportName);
            if (res != null)
            {

                return ReadAll<CWanCsvInfos>(res);
            }


            return Enumerable.Empty<CWanCsvInfos>();
        }

        /// <summary>
        /// Job rows for the report. Rows for VBR's internal per-source Backup Copy worker
        /// (<c>SimpleBackupCopyParentWorker</c>, named "Parent\Child") are not returned as jobs:
        /// the worker is bookkeeping inside its parent Backup Copy job, and listing it inflates
        /// the job count and adds a bucket to the job summary. The restore points the sweep
        /// attributes to a worker are real copy storage, though, so its OnDiskGB is added to the
        /// parent's row. Its source size is not added here: collection already includes the worker's chains
        /// in the parent's source size, counting each protected object once (issue #268). A worker
        /// whose parent row is missing stays in the list rather than losing its data. The rows
        /// stay in the collected _Jobs.csv for diagnostics (issue #225).
        /// </summary>
        public IEnumerable<CJobCsvInfos> JobCsvParser()
        {
            var res = this.VbrFileReader(this.jobReportName);
            if (res == null)
            {
                return Enumerable.Empty<CJobCsvInfos>();
            }

            var all = ReadAll<CJobCsvInfos>(res);
            var parents = new Dictionary<string, CJobCsvInfos>(StringComparer.OrdinalIgnoreCase);
            foreach (var job in all)
            {
                if (job.JobType != BackupCopyParentWorkerJobType && job.Name != null)
                {
                    parents.TryAdd(job.Name, job);
                }
            }

            var result = new List<CJobCsvInfos>(all.Count);
            foreach (var job in all)
            {
                if (job.JobType != BackupCopyParentWorkerJobType)
                {
                    result.Add(job);
                    continue;
                }

                int split = job.Name?.IndexOf('\\') ?? -1;
                if (split > 0 && parents.TryGetValue(job.Name.Substring(0, split), out var parent))
                {
                    parent.OnDiskGB = (parent.OnDiskGB ?? 0) + (job.OnDiskGB ?? 0);
                }
                else
                {
                    result.Add(job);
                }
            }

            return result;
        }

        public IEnumerable<CBjobCsv> BJobCsvParser()
        {
            var res = this.VbrFileReader(this.bjobs);
            if (res != null)
            {

                return ReadAll<CBjobCsv>(res);
            }


            return Enumerable.Empty<CBjobCsv>();
        }

        public IEnumerable<CServerCsvInfos> ServerCsvParser()
        {
            var res = this.VbrFileReader(this.serverReportName);
            if (res != null)
            {

                return ReadAll<CServerCsvInfos>(res);
            }


            return Enumerable.Empty<CServerCsvInfos>();
        }

        public IEnumerable<CProxyCsvInfos> ProxyCsvParser()
        {
            var res = this.VbrFileReader(proxyReportName);
            if (res != null)
            {

                return ReadAll<CProxyCsvInfos>(res);
            }


            return Enumerable.Empty<CProxyCsvInfos>();
        }

        // Requirements comparison CSVs
        private IEnumerable<CRequirementsCsvInfo> RequirementsCsvParserInternal(string reportName)
        {
            var res = this.VbrFileReader(reportName);
            if (res != null)
            {
                return ReadAll<CRequirementsCsvInfo>(res);
            }

            return Enumerable.Empty<CRequirementsCsvInfo>();
        }

        public IEnumerable<CRequirementsCsvInfo> ServersRequirementsCsvParser()
        {
            return this.RequirementsCsvParserInternal(this.allServersRequirements);
        }

        public IEnumerable<CSobrCsvInfo> SobrCsvParser()
        {
            this.log.Info($"[CCsvParser] Looking for SOBR CSV file: {this.sobrReportName}");
            var res = this.VbrFileReader(this.sobrReportName);
            if (res != null)
            {
                this.log.Info($"[CCsvParser] SOBR CSV file found and opened successfully");
                return ReadAll<CSobrCsvInfo>(res);
            }

            this.log.Warning($"[CCsvParser] SOBR CSV file not found: {this.sobrReportName}");
            return Enumerable.Empty<CSobrCsvInfo>();
        }

        public IEnumerable<dynamic> RepoCsvParser()
        {
            var res = this.VbrFileReader(this.repoReportName);
            if (res != null)
            {

                return ReadAll<CRepoCsvInfos>(res);
            }


            return Enumerable.Empty<dynamic>();

            // if (String.IsNullOrEmpty(reportName))
            // {
            //    var r = FileFinder(_repoReportName, CVariables.vbrDir).GetRecords<CRepoCsvInfos>();
            //    return r;
            // }
            // else
            // {
            //    var reader = FileFinder(reportName, CVariables.vbrDir);
            //    if (reader != null)
            //        return reader.GetRecords<CRepoCsvInfos>().ToList();
            //    else throw new FileNotFoundException("Repo Csv Missing");
            // }
        }

        public IEnumerable<CCdpProxyCsvInfo> CdpProxCsvParser()
        {
            var res = this.VbrFileReader(cdpProxReportName);
            if (res != null)
            {

                return ReadAll<CCdpProxyCsvInfo>(res);
            }


            return Enumerable.Empty<CCdpProxyCsvInfo>();
        }

        public IEnumerable<CHvProxyCsvInfo> HvProxCsvParser()
        {
            var res = this.VbrFileReader(hvProxReportName);
            if (res != null)
            {

                return ReadAll<CHvProxyCsvInfo>(res);
            }


            return Enumerable.Empty<CHvProxyCsvInfo>();
        }

        public IEnumerable<CFileProxyCsvInfo> NasProxCsvParser()
        {
            var res = this.VbrFileReader(nasProxReportName);
            if (res != null)
            {

                return ReadAll<CFileProxyCsvInfo>(res);
            }


            return Enumerable.Empty<CFileProxyCsvInfo>();
        }

        #endregion

        #region localFunctions
        public void Dispose() { }

        /// <summary>
        /// GetRecords is a single pass over an open file. Returning it lazily made a later Any() swallow
        /// the first row and kept the file locked, so accessors return a list and close the file.
        /// </summary>
        private static List<T> ReadAll<T>(CsvReader reader)
        {
            using (reader)
            {
                return reader.GetRecords<T>().ToList();
            }
        }

        private static List<dynamic> ReadRows(CsvReader reader)
        {
            return ReadAll<dynamic>(reader).Select(row => (dynamic)new CCsvRow(row)).ToList();
        }

        private CsvReader VbrFileReader(string file)
        {
            var fileResult = this.vbrReader.FileFinder(file, this.outPath);
            if (fileResult != null)
            {

                return fileResult;
            }
            else
            {
                return null;
            }
        }

        private static CsvReader VbrFileReaderStatic(string file)
        {
            var fileResult = vbrReaderStatic.VbrCsvReader(file);
            if (fileResult != null)
            {

                return fileResult;
            }
            else
            {
                return null;
            }
        }

        private CsvReader VboFileReader(string file)
        {
            var fileResult = this.vbrReader.VboCsvReader(file);
            if (fileResult != null)
            {

                return fileResult;
            }
            else
            {
                return null;
            }
        }

        #endregion
    }
}
