// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using System;
using System.Linq;
using System.Net;
using VeeamHealthCheck.Functions.Reporting.CsvHandlers;
using VeeamHealthCheck.Functions.Reporting.Html.Shared;
using VeeamHealthCheck.Functions.Reporting.Html.VBR;
using VeeamHealthCheck.Resources.Localization;
using VeeamHealthCheck.Resources.Localization.VB365;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;

namespace VeeamHealthCheck.Functions.Reporting.Html.VB365
{
    internal class CVb365HtmlCompiler
    {
        readonly CHtmlFormatting form = new();
        readonly CM365Tables tables = new CM365Tables();

        private string htmldoc = string.Empty;
        private readonly CLogger log = CGlobals.Logger;

        public CVb365HtmlCompiler()
        {
            this.log.Info("[VB365] HTML complier init...");
            this.RunCompiler();
            this.log.Info("[VB365] HTML complier complete!");
        }

        public void Dispose() { }

        private void RunCompiler()
        {
            this.log.Info("[VB365][HTML] forming header...");
            this.htmldoc += this.form.Header();
            this.log.Info("[VB365][HTML] forming header...done!");

            this.log.Info("[VB365][HTML] forming body...");
            this.FormVb365Body();
            this.log.Info("[VB365][HTML] forming body...done!");
        }

        internal const string ProductName = "Veeam Backup for Microsoft 365";

        private void FormVb365Body()
        {
            try
            {
                this.htmldoc += this.FormBodyStartVb365();

                this.htmldoc += this.tables.Globals();
                this.htmldoc += this.tables.Vb365ProtStat();

                this.htmldoc += this.tables.Vb365Controllers();
                this.htmldoc += this.tables.Vb365ControllerDrives();
                this.htmldoc += this.tables.Vb365Proxies();
                this.htmldoc += this.tables.Vb365Repos();
                this.htmldoc += this.tables.Vb365ObjectRepos();

                this.htmldoc += this.tables.Vb365Security();

                this.htmldoc += this.tables.Vb365Orgs();
                this.htmldoc += this.tables.Jobs();
                this.htmldoc += this.tables.Vb365JobStats();
                this.htmldoc += this.tables.Vb365ProcStats();
                this.htmldoc += this.tables.Vb365JobSessions();

                this.htmldoc += this.form.ReportFooter();

                this.ExportHtml();
            }
            catch (System.Exception e)
            {
                this.log.Error("[VB365][HTML] Error: " + e.Message);
            }
        }

        private string FormBodyStartVb365()
        {
            string h = this.form.body;
            h += this.form.FormHtmlButtonGoToTop();
            h += this.BuildSidebar();
            h += this.form.MainContentStart();
            string licHolder = CGlobals.Scrub ? " " : this.SetLicHolder();
            h += this.form.PageHeader(licHolder, CGlobals.ReportDays, ProductName);
            h += this.form.KpiRow(CVb365KpiRow.Build(new CCsvParser(CVariables.vb365dir)));
            h += this.form.Toolbar();
            return h;
        }

        internal string BuildSidebar()
        {
            string nav = this.form.NavSection("Overview",
                this.form.NavLink("global", Vb365ResourceHandler.v365NavTitle0, true) +
                this.form.NavLink("protstat", Vb365ResourceHandler.v365NavTitle1));
            nav += this.form.NavSection("Backup Infrastructure",
                this.form.NavLink("controller", Vb365ResourceHandler.v365NavTitle2) +
                this.form.NavLink("controllerdrives", Vb365ResourceHandler.v365NavTitle3) +
                this.form.NavLink("proxies", Vb365ResourceHandler.v365NavTitle4) +
                this.form.NavLink("repos", Vb365ResourceHandler.v365NavTitle5) +
                this.form.NavLink("objrepo", Vb365ResourceHandler.v365NavTitle6));
            nav += this.form.NavSection("Security",
                this.form.NavLink("sec", Vb365ResourceHandler.v365NavTitle7));
            nav += this.form.NavSection("M365 Backups",
                this.form.NavLink("orgs", Vb365ResourceHandler.v365NavTitle10) +
                this.form.NavLink("jobs", Vb365ResourceHandler.v365NavTitle11) +
                this.form.NavLink("jobstats", Vb365ResourceHandler.v365NavTitle12) +
                this.form.NavLink("procstats", Vb365ResourceHandler.v365NavTitle14) +
                this.form.NavLink("jobsessions", Vb365ResourceHandler.v365NavTitle13));
            return this.form.Sidebar(nav, CHtmlCompiler.SidebarIconTag());
        }

        private void ExportHtml()
        {
            this.log.Info("[VB365][HTML] exporting HTML file...");
            CHtmlExporter exporter = new(this.GetServerName());

            // exporter.ExportVb365Html(_htmldoc);
            // exporter.ExportVb365Html(_htmldocScrubbed);
            if (CGlobals.Scrub)
            {
                exporter.ExportHtmlVb365(this.htmldoc, true);
            }
            else
            {
                exporter.ExportHtmlVb365(this.htmldoc, false);
            }


            this.log.Info("[VB365][HTML] exporting HTML...done!");
        }

        private string GetServerName()
        {
            this.log.Info("[VB365][HTML] >>> ENTERING GetServerName() method <<<");
            this.log.Info("[VB365][HTML] Checking for server name...");

            // Priority 1: Use remote host if executing remotely
            if (CGlobals.REMOTEEXEC && !string.IsNullOrEmpty(CGlobals.REMOTEHOST))
            {
                this.log.Info("[VB365][HTML] Using REMOTEHOST: " + CGlobals.REMOTEHOST);
                return CGlobals.REMOTEHOST;
            }

            // Priority 2: Extract VB365 server name from Proxies CSV (works for import and local)
            try
            {
                this.log.Info("[VB365][HTML] Attempting to read VB365 server name from Proxies.csv...");
                CCsvParser parser = new(CVariables.vb365dir);
                var proxies = parser.GetDynamicVboProxies()?.ToList();

                if (proxies != null && proxies.Count > 0)
                {
                    // Get first proxy's hostname - typically the VB365 server itself or primary proxy
                    string serverName = proxies[0].Name?.ToString();

                    if (!string.IsNullOrEmpty(serverName))
                    {
                        this.log.Info("[VB365][HTML] VB365 server name from Proxies CSV: " + serverName);
                        return serverName;
                    }
            }
            else
            {
                    this.log.Warning("[VB365][HTML] Proxies.csv not found or empty");
                }
            }
            catch (Exception ex)
            {
                this.log.Warning("[VB365][HTML] Failed to read VB365 server name from CSV: " + ex.Message);
            }

            // Priority 3: Fallback to local hostname
            this.log.Info("[VB365][HTML] Falling back to Dns.GetHostName()...");
            string hostname = Dns.GetHostName();
            this.log.Info("[VB365][HTML] Using local hostname: " + hostname);
            return hostname;
        }

        private string SetLicHolder()
        {
            CCsvParser csv = new(CVariables.vb365dir);
            var lic = csv.GetDynamicVboGlobal().ToList();
            foreach (var l in lic)
            {

                return l.LicensedTo;
            }


            return string.Empty;
        }
    }
}
