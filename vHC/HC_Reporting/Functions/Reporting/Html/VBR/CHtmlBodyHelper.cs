// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using VeeamHealthCheck.Functions.Reporting.DataTypes;
using VeeamHealthCheck.Html.VBR;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;

namespace VeeamHealthCheck.Functions.Reporting.Html.VBR
{
    internal class CHtmlBodyHelper
    {
        private string HTMLSTRING;
        private readonly CHtmlTables tables;
        private bool SCRUB;
        private readonly CLogger log = CGlobals.Logger;
        private readonly string logStart = "[VbrHtmlBodyHelper]\t";

        public CHtmlBodyHelper()
        {
            this.log.Info(this.logStart + ">>> ENTERING CHtmlBodyHelper constructor <<<");
            this.log.Info(this.logStart + "Creating CHtmlTables instance...");
            this.tables = new CHtmlTables();
            this.log.Info(this.logStart + "About to call PopulateCsvToMemory()...");
            this.PopulateCsvToMemory();
            this.log.Info(this.logStart + "CHtmlBodyHelper constructor completed.");
        }

        public string FormVbrFullReport(string htmlString, bool scrub)
        {
            this.log.Info(this.logStart + ">>> ENTERING FormVbrFullReport() method <<<");
            this.log.Info(this.logStart + "Scrub mode: " + scrub);

            this.SCRUB = scrub;
            this.HTMLSTRING = htmlString;
            this.HTMLSTRING += this.tables.AddKpiRow(scrub);
            this.HTMLSTRING += this.tables.AddToolbar();

            this.log.Info(this.logStart + "Generating LicenseTable...");
            this.LicenseTable();
            this.log.Info(this.logStart + "LicenseTable completed.");
            
            // this.log.Info(this.logStart + "Generating DataCollectionSummaryTable...");
            // this.DataCollectionSummaryTable();
            // this.log.Info(this.logStart + "DataCollectionSummaryTable completed.");
            
            this.log.Info(this.logStart + "Generating BackupServerTable...");
            this.BackupServerTable();
            this.log.Info(this.logStart + "BackupServerTable completed.");
            
            this.HTMLSTRING += "<div class=\"two-col\">";

            this.log.Info(this.logStart + "Generating SecuritySummaryTable...");
            this.SecuritySummaryTable();
            this.log.Info(this.logStart + "SecuritySummaryTable completed.");

            this.log.Info(this.logStart + "Generating ServerSummaryTable...");
            this.ServerSummaryTable();
            this.log.Info(this.logStart + "ServerSummaryTable completed.");

            this.HTMLSTRING += "</div>";

            this.log.Info(this.logStart + "Generating ComplianceSummaryTable...");
            this.ComplianceSummaryTable();
            this.log.Info(this.logStart + "ComplianceSummaryTable completed.");

            this.log.Info(this.logStart + "Generating ComplianceDetailTable...");
            this.ComplianceDetailTable();
            this.log.Info(this.logStart + "ComplianceDetailTable completed.");

            this.log.Info(this.logStart + "Generating Configuration Tables section...");
            this.ConfigurationTablesSection();
            this.log.Info(this.logStart + "Configuration Tables section completed.");

            this.log.Info(this.logStart + "Generating Proxy Info section...");
            this.ProxyInfoSection();
            this.log.Info(this.logStart + "Proxy Info section completed.");

            this.log.Info(this.logStart + "Generating Repository Info section...");
            this.RepositoryInfoSection();
            this.log.Info(this.logStart + "Repository Info section completed.");

            this.HTMLSTRING += this.tables.AddLocationsTable(this.SCRUB);

            this.log.Info(this.logStart + "Generating Cloud Connect section...");
            this.CloudConnectSection();
            this.log.Info(this.logStart + "Cloud Connect section completed.");

            this.log.Info(this.logStart + "Generating Job Tables section...");
            this.JobTablesSection();
            this.log.Info(this.logStart + "Job Tables section completed.");

            // General Settings (credentials/roles/email) and Registry Keys are
            // reference/appendix material. Emit them after the job tables so the body
            // flows Overview -> Infrastructure -> Cloud -> Jobs -> Misc, matching the
            // sidebar grouping; Registry Keys map to the sidebar "Misc" group, which is
            // last (issue #146). Previously these sat between Configuration Tables and
            // Proxy Info, interrupting the Infrastructure -> Cloud -> Jobs flow.
            this.log.Info(this.logStart + "Generating General Settings section...");
            this.GeneralSettingsSection();
            this.log.Info(this.logStart + "General Settings section completed.");

            this.log.Info(this.logStart + "Generating RegistryKeyTable...");
            this.RegistryKeyTable();
            this.log.Info(this.logStart + "RegistryKeyTable completed.");

            if (CGlobals.EXPORTINDIVIDUALJOBHTMLS)
            {
                this.log.Info(this.logStart + "EXPORTINDIVIDUALJOBHTMLS is enabled (skipping IndividualJobHtmlBuilder for now).");

                // IndividualJobHtmlBuilder();
            }

            this.log.Info(this.logStart + "FormVbrFullReport() completed successfully.");
            return this.HTMLSTRING;
        }

        private void PopulateCsvToMemory(){
            this.log.Info(this.logStart + "Creating CDataTypesParser instance...");
            CGlobals.DtParser = new();
            this.log.Info(this.logStart + "CDataTypesParser instance created successfully.");
            this.log.Info(this.logStart + "Accessing ServerInfos property...");
            CGlobals.ServerInfo = CGlobals.DtParser.ServerInfos;
            this.log.Info(this.logStart + "PopulateCsvToMemory completed.");
        }

        public string FormSecurityReport(string htmlString)
        {
            this.HTMLSTRING = htmlString;

            // SecuritySummaryTable();
            this.FullSecurityTable();
            this.BackupServerTable();
            this.JobSummaryTable();
            this.ManagedServersTable();
            this.RegistryKeyTable();
            this.ProxyTable();
            this.SobrTable();
            this.ExtentTable();
            this.CapacityTierExtentTable();
            this.ArchiveTierExtentTable();
            this.RepoTable();
            this.JobInfoTable();

            return this.HTMLSTRING;
        }

        private void LicenseTable()
        {
            this.HTMLSTRING += this.tables.LicTable(this.SCRUB);
        }

        private void DataCollectionSummaryTable()
        {
            this.HTMLSTRING += this.tables.DataCollectionSummaryTable();
        }

        private void BackupServerTable()
        {
            this.HTMLSTRING += this.tables.AddBkpSrvTable(this.SCRUB);
        }

        private void SecuritySummaryTable()
        {
            this.HTMLSTRING += this.tables.AddSecSummaryTable(this.SCRUB);
        }

        private void FullSecurityTable()
        {
            this.HTMLSTRING += this.tables.AddSecurityReportSecuritySummaryTable();
        }

        private void ServerSummaryTable()
        {
            this.HTMLSTRING += this.tables.AddSrvSummaryTable(this.SCRUB);
        }

        private void JobSummaryTable()
        {
            this.HTMLSTRING += this.tables.AddJobSummaryTable(this.SCRUB);
        }

        private void ConfigurationTablesSection()
        {
            // Add parent header for Configuration Tables
            this.HTMLSTRING += this.tables.AddConfigurationTablesHeader();
            
            // Add child configuration tables
            this.JobSummaryTable();
            this.MissingJobsTable();
            this.ProtectedWorkloadsTable();
            this.ManagedServersTable();
            
            // Close the parent section
            this.HTMLSTRING += this.tables.AddConfigurationTablesFooter();
        }


        private void ProxyInfoSection()
        {
            this.HTMLSTRING += this.tables.AddProxyInfoHeader();

            this.ProxyTable();
            this.ServersRequirementsTable();

            this.HTMLSTRING += this.tables.AddProxyInfoFooter();
        }

        private void RepositoryInfoSection()
        {
            this.HTMLSTRING += this.tables.AddRepositoryInfoHeader();

            this.SobrTable();
            this.ExtentTable();
            this.CapacityTierExtentTable();
            this.ArchiveTierExtentTable();
            this.ObjectStorageReposTable();
            this.RepoTable();

            this.HTMLSTRING += this.tables.AddRepositoryInfoFooter();

            this.OrphanedSupersededBackupsTable();
        }

        private void CloudConnectSection()
        {
            // Render the Cloud Connect section only when its collection data exists.
            // CHtmlCompiler.BuildSidebar gates the matching nav links on the same
            // condition so navigation never points at an unrendered section.
            if (!CVariables.HasCloudConnectData())
                return;

            this.HTMLSTRING += this.tables.AddCloudConnectHeader();
            this.CloudGatewaysTable();
            this.CloudGatewayPoolsTable();
            this.CloudTenantPerformanceTable();
            this.CloudTenantsTable();
            this.CloudTenantBackupResourcesTable();
            this.CloudTenantReplicationResourcesTable();
            this.CloudHardwarePlansTable();
            this.CloudHardwarePlanDatastoresTable();
            this.CloudReplicasTable();
            this.CloudFailoverPlansTable();
            this.CloudFailoverPlanObjectsTable();
            this.HTMLSTRING += this.tables.AddCloudConnectFooter();
        }

        private void CloudGatewaysTable()
        {
            this.HTMLSTRING += this.tables.AddCloudGatewaysTable(this.SCRUB);
        }

        private void CloudGatewayPoolsTable()
        {
            this.HTMLSTRING += this.tables.AddCloudGatewayPoolsTable(this.SCRUB);
        }

        private void CloudTenantPerformanceTable()
        {
            this.HTMLSTRING += this.tables.AddCloudTenantPerformanceTable(this.SCRUB);
        }

        private void CloudTenantsTable()
        {
            this.HTMLSTRING += this.tables.AddCloudTenantsTable(this.SCRUB);
        }

        private void CloudTenantBackupResourcesTable()
        {
            this.HTMLSTRING += this.tables.AddCloudTenantBackupResourcesTable(this.SCRUB);
        }

        private void CloudTenantReplicationResourcesTable()
        {
            this.HTMLSTRING += this.tables.AddCloudTenantReplicationResourcesTable(this.SCRUB);
        }

        private void CloudHardwarePlansTable()
        {
            this.HTMLSTRING += this.tables.AddCloudHardwarePlansTable(this.SCRUB);
        }

        private void CloudHardwarePlanDatastoresTable()
        {
            this.HTMLSTRING += this.tables.AddCloudHardwarePlanDatastoresTable(this.SCRUB);
        }

        private void CloudReplicasTable()
        {
            this.HTMLSTRING += this.tables.AddCloudReplicasTable(this.SCRUB);
        }

        private void CloudFailoverPlansTable()
        {
            this.HTMLSTRING += this.tables.AddCloudFailoverPlansTable(this.SCRUB);
        }

        private void CloudFailoverPlanObjectsTable()
        {
            this.HTMLSTRING += this.tables.AddCloudFailoverPlanObjectsTable(this.SCRUB);
        }

        private void JobTablesSection()
        {
            this.HTMLSTRING += this.tables.AddJobTablesHeader();

            this.JobConcurrencyTable();
            this.TaskConcurrencyTable();
            this.JobSessionSummaryTable();
            this.JobInfoTable();
            this.HTMLSTRING += this.tables.AddJobTablesFooter();
        }

        private void ServersRequirementsTable()
        {
            this.HTMLSTRING += this.tables.AddServersRequirementsTable(this.SCRUB);
        }

        private void MissingJobsTable()
        {
            this.HTMLSTRING += this.tables.AddMissingJobsTable(this.SCRUB);
        }

        private void ProtectedWorkloadsTable()
        {
            this.HTMLSTRING += this.tables.AddProtectedWorkLoadsTable(this.SCRUB);
        }

        private void OrphanedSupersededBackupsTable()
        {
            // Ships dark behind VHC_EXPERIMENTS. Skipping the call also skips the
            // CGlobals.FullReportJson fill inside AddOrphanedSupersededBackupsTable.
            // CHtmlCompiler.BuildSidebar gates the nav link on the same flag.
            if (!CFeatureFlags.ExperimentsEnabled)
                return;

            this.HTMLSTRING += this.tables.AddOrphanedSupersededBackupsTable(this.SCRUB);
        }

        private void ManagedServersTable()
        {
            this.HTMLSTRING += this.tables.AddManagedServersTable(this.SCRUB);
        }

        private void RegistryKeyTable()
        {
            this.HTMLSTRING += this.tables.AddRegKeysTable(this.SCRUB);
        }

        private void ProxyTable()
        {
            this.HTMLSTRING += this.tables.AddProxyTable(this.SCRUB);
        }

        private void SobrTable()
        {
            this.HTMLSTRING += this.tables.AddSobrTable(this.SCRUB);
        }

        private void ExtentTable()
        {
            this.HTMLSTRING += this.tables.AddSobrExtTable(this.SCRUB);
        }

        private void CapacityTierExtentTable()
        {
            this.HTMLSTRING += this.tables.AddCapacityTierExtTable(this.SCRUB);
        }

        private void ArchiveTierExtentTable()
        {
            this.HTMLSTRING += this.tables.AddArchiveTierExtTable(this.SCRUB);
        }

        private void RepoTable()
        {
            this.HTMLSTRING += this.tables.AddRepoTable(this.SCRUB);
        }

        private void GeneralSettingsSection()
        {
            this.HTMLSTRING += this.tables.AddGeneralSettingsHeader();

            this.CredentialsTable();
            this.UserRolesTable();
            this.EmailNotificationTable();

            this.HTMLSTRING += this.tables.AddGeneralSettingsFooter();
        }

        private void CredentialsTable()
        {
            this.HTMLSTRING += this.tables.AddCredentialsTable(this.SCRUB);
        }

        private void UserRolesTable()
        {
            this.HTMLSTRING += this.tables.AddUserRolesTable(this.SCRUB);
        }

        private void EmailNotificationTable()
        {
            this.HTMLSTRING += this.tables.AddEmailNotificationTable(this.SCRUB);
        }

        private void ComplianceSummaryTable()
        {
            this.HTMLSTRING += this.tables.AddComplianceSummaryTable();
        }

        private void ComplianceDetailTable()
        {
            this.HTMLSTRING += this.tables.AddComplianceDetailTable();
        }

        private void ObjectStorageReposTable()
        {
            this.HTMLSTRING += this.tables.AddObjectStorageReposTable(this.SCRUB);
        }

        private void JobConcurrencyTable()
        {
            this.HTMLSTRING += this.tables.AddJobConTable(this.SCRUB);
        }

        private void TaskConcurrencyTable()
        {
            this.HTMLSTRING += this.tables.AddTaskConTable(this.SCRUB);
        }

        private void JobSessionSummaryTable()
        {
            // HTMLSTRING += _tables.AddJobSessSummTable(SCRUB);
            this.HTMLSTRING += this.tables.AddJobSessSummTableByJob(this.SCRUB);
        }

        private void JobInfoTable()
        {
            this.HTMLSTRING += this.tables.AddJobInfoTable(this.SCRUB);
        }

        public void IndividualJobHtmlBuilder()
        {
            this.tables.AddSessionsFiles(this.SCRUB);
        }

    }
}
