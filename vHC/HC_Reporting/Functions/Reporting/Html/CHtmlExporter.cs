// <copyright file="CHtmlExporter.cs" company="adamcongdon.net">
// Copyright (c) 2024 adamcongdon.net. All rights reserved.
// </copyright>

using System;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using VeeamHealthCheck.Functions.Collection.LogParser;
using VeeamHealthCheck.Functions.Reporting.Html.Exportables;
using VeeamHealthCheck.Scrubber;
using VeeamHealthCheck.Shared;
using VeeamHealthCheck.Shared.Logging;

namespace VeeamHealthCheck.Functions.Reporting.Html
{
    /// <summary>
    /// Provides methods for exporting Veeam Health Check reports in HTML, PDF, and JSON formats.
    /// </summary>
        public class CHtmlExporter
        {
        internal static string OpenSectionCards(string html)
        {
            return html?.Replace("class=\"section-card\"", "class=\"section-card open\"");
        }

        private readonly string htmlName = "Veeam Health Check Report";
        private readonly CLogger log = CGlobals.Logger;

        // path settings
        private readonly string basePath = CGlobals.desiredPath;
        private readonly string anonPath = CCrossPlatformPath.Combine(CGlobals.desiredPath, CVariables.safeSuffix);
        private readonly string origPath = CCrossPlatformPath.Combine(CGlobals.desiredPath, CVariables.unsafeSuffix);

        private readonly string backupServerName;

        // Test seams: when set, replace the real converters (the PDF engine is unavailable off Windows).
        internal Action<string, string> PdfConverter { get; set; }

        internal Action<string, string> PptxConverter { get; set; }
        private string latestReport;

        public CHtmlExporter(string serverName)
        {
            this.CheckOutputDirsExist();

            // _testFile = xmlFileName;
            this.backupServerName = serverName;
        }

        private void CheckOutputDirsExist()
        {
            if (!Directory.Exists(this.basePath))
            {
                Directory.CreateDirectory(this.basePath);
            }

            if (!Directory.Exists(this.anonPath))
            {
                Directory.CreateDirectory(this.anonPath);
            }

            if (!Directory.Exists(this.origPath))
            {
                Directory.CreateDirectory(this.origPath);
            }
        }

        public int ExportHtmlVb365(string htmlString, bool scrub)
        {
            try
            {
                this.log.Info("exporting xml to html");
                this.latestReport = this.SetReportNameAndPath(scrub, "VB365", VmcLogMode.Vb365);
                if (scrub)
                {
                    htmlString = CGlobals.Scrubber.FinalizeScrubbedText(htmlString);
                }

                this.WriteHtmlToFile(htmlString);
                this.log.Info("exporting xml to html..done!");

                this.WarnIfExportsSkippedForScrub(scrub);

                this.RunOptionalExports(htmlString, scrub);

                this.OpenHtmlIfEnabled(CGlobals.OpenHtml);
                return 0;
            }
            catch (Exception e)
            {
                this.log.Error("Failed at HTML Export:");
                this.log.Error("\t" + e.Message); return 1;
            }
        }

        public int ExportVbrHtml(string htmlString, bool scrub)
        {
            try
            {
                this.log.Info("exporting xml to html");
                this.latestReport = this.SetReportNameAndPath(scrub, "VBR", VmcLogMode.Vbr);
                if (scrub)
                {
                    htmlString = CGlobals.Scrubber.FinalizeScrubbedText(htmlString);
                }

                this.WriteHtmlToFile(htmlString);
                this.log.Info("exporting xml to html..done!");

                // Export JSON report alongside HTML
                this.ExportJsonReport(scrub);

                this.WarnIfExportsSkippedForScrub(scrub);

                this.RunOptionalExports(htmlString, scrub);

                this.OpenHtmlIfEnabled(CGlobals.OpenHtml);
                return 0;
            }
            catch (Exception e)
            {
                this.log.Error("Failed at HTML Export:");
                this.log.Error("\t" + e.Message); return 1;
            }
        }

        // PDF and PowerPoint are optional exports of an HTML report that is already on disk, so each one
        // fails on its own: it logs an ERROR naming the format, and neither the other export nor
        // OpenHtmlIfEnabled is skipped. The HTML export itself still returns 0, because the report the
        // run exists to produce was written and callers read a non-zero result as "no report" (the
        // PowerPoint export has always behaved this way). The failure is not silent: it is logged at
        // ERROR per format, plus a closing summary naming every format that did not come out.
        private void RunOptionalExports(string htmlString, bool scrub)
        {
            if (scrub)
            {
                return;
            }

            var failed = new System.Collections.Generic.List<string>();
            if (CGlobals.EXPORTPDF && !this.TryExport("PDF", () => this.ExportHtmlStringToPDF(htmlString)))
            {
                failed.Add("PDF");
            }

            if (CGlobals.EXPORTPPTX && !this.TryExport("PowerPoint", () => this.ExportHtmlStringToPptx(htmlString)))
            {
                failed.Add("PowerPoint");
            }

            if (failed.Count > 0)
            {
                this.log.Error($"HTML report written, but these requested exports failed: {string.Join(", ", failed)}. See the errors above.");
            }
        }

        private bool TryExport(string format, Action export)
        {
            try
            {
                export();
                return true;
            }
            catch (Exception ex)
            {
                this.log.Error($"Failed to export {format}: {ex.Message}");
                this.log.Debug(ex.ToString());
                return false;
            }
        }

        // PDF and PowerPoint are only generated for the original report (see ScrubbedExportPolicy),
        // so say so instead of skipping them silently (#261).
        private void WarnIfExportsSkippedForScrub(bool scrub)
        {
            foreach (string format in ScrubbedExportPolicy.SkippedFormats(scrub, CGlobals.EXPORTPDF, CGlobals.EXPORTPPTX))
            {
                this.log.Warning($"{format} export skipped: it is not available for scrubbed reports. Run without scrubbing to export a {format}.");
            }
        }

        // Throws on failure; RunOptionalExports logs it as a PDF failure and carries on.
        private void ExportHtmlStringToPDF(string htmlString)
        {
            this.log.Info("Exporting HTML to PDF...");

            // find all instances of "display: none;" and replace with "display: block;" in the htmlString
            string htmlShowAll = htmlString.Replace("style=\"display: none\">", "style=\"display: block\">");

            // find all instances of class="collapsible classBtn" and replace with class="collapsible classBtn active"
            htmlShowAll = htmlShowAll.Replace("collapsible classBtn", "collapsible classBtn active");
            htmlShowAll = OpenSectionCards(htmlShowAll);

            // Orphaned & Superseded Backups' per-object detail rows are hidden
            // via the .detail-row CSS class (css.css), not an inline style, so
            // the "display: none" replace above never matches them. An inline
            // style here wins over the class rule's specificity and forces the
            // row visible for this export copy only - the saved .html report
            // (htmlString, untouched) still hides it by default.
            htmlShowAll = htmlShowAll.Replace("<tr class=\"detail-row\">", "<tr class=\"detail-row\" style=\"display: table-row\">");

            // find all instance of overflow: scroll; and replace with overflow: visible;
            htmlShowAll = htmlShowAll.Replace("overflow: scroll;", "overflow: visible;");

            htmlShowAll = htmlShowAll.Replace("overflow: hidden;", "overflow: visible;");

            // replace font-family: Tahoma with font-family: noto sans symbols
            // htmlShowAll = htmlShowAll.Replace("font-family: Tahoma !important;", "font-family: 'NotoSansSymbols';\r\n            src: url('https://fonts.googleapis.com/css2?family=Noto+Sans+Symbols&display=swap');");

            // replace green checkmark with checkmark:
            htmlShowAll = htmlShowAll.Replace("&#9989;", "✓");
            htmlShowAll = htmlShowAll.Replace("&#9744;", string.Empty);
            htmlShowAll = htmlShowAll.Replace("⚠️", "(!)");
            htmlShowAll = htmlShowAll.Replace("&#9432;", "ℹ️");

            string pdfPath = this.latestReport.Replace(".html", ".pdf");
            if (this.PdfConverter != null)
            {
                this.PdfConverter(htmlShowAll, pdfPath);
            }
            else
            {
                HtmlToPdfConverter pdf = new HtmlToPdfConverter();
                try
                {
                    pdf.ConvertHtmlToPdf(htmlShowAll, pdfPath);
                }
                finally
                {
                    pdf.Dispose();
                }
            }

            this.log.Info("PDF export completed: " + pdfPath);

            // var htmlToDocx = new CHtmlToDocx();
            // htmlToDocx.ExportHtmlToDocx(htmlShowAll, _latestReport.Replace(".html", ".docx"));
        }

        // Throws on failure; RunOptionalExports logs it as a PowerPoint failure.
        private void ExportHtmlStringToPptx(string htmlString)
        {
            this.log.Info("Exporting HTML to PowerPoint...");

            // Expand all collapsed sections for export
            string htmlShowAll = htmlString.Replace("style=\"display: none\">", "style=\"display: block\">");
            htmlShowAll = htmlShowAll.Replace("collapsible classBtn", "collapsible classBtn active");
            htmlShowAll = OpenSectionCards(htmlShowAll);

            // See the identical fix/comment in ExportHtmlStringToPDF:
            // .detail-row is hidden via a CSS class, not an inline style,
            // so it needs its own explicit replace here too.
            htmlShowAll = htmlShowAll.Replace("<tr class=\"detail-row\">", "<tr class=\"detail-row\" style=\"display: table-row\">");

            string pptxPath = this.latestReport.Replace(".html", ".pptx");
            if (this.PptxConverter != null)
            {
                this.PptxConverter(htmlShowAll, pptxPath);
            }
            else
            {
                HtmlToPptxConverter pptx = new HtmlToPptxConverter();
                try
                {
                    pptx.ConvertHtmlToPptx(htmlShowAll, pptxPath);
                }
                finally
                {
                    pptx.Dispose();
                }
            }

            this.log.Info("PowerPoint export completed: " + pptxPath);
        }

        public int ExportVbrSecurityHtml(string htmlString, bool scrub)
        {
            this.log.Info("exporting xml to html");
            this.latestReport = this.SetReportNameAndPath(scrub, "VBR_Security", VmcLogMode.Vbr);
            if (scrub)
            {
                htmlString = CGlobals.Scrubber.FinalizeScrubbedText(htmlString);
            }

            this.WriteHtmlToFile(htmlString);
            this.log.Info("exporting xml to html..done!");

            this.OpenHtmlIfEnabled(CGlobals.OpenHtml);

            return 0;
        }

        private void WriteHtmlToFile(string htmlString)
        {
            using (StreamWriter sw = new StreamWriter(this.latestReport))
            {
                sw.Write(htmlString); // codeql[cs/exposure-of-sensitive-information] - Intentional: VHC is a config health-check report generator; SMTP/email fields are the audited data. Scrub mode (CGlobals.Scrubber) anonymizes them when sharing externally.
            }
        }

        private void ExportJsonReport(bool scrub)
        {
            try
            {
                if (CGlobals.FullReportJson == null)
                {
                    this.log.Warning("JSON report data not available, skipping JSON export");
                    return;
                }

                string jsonPath = this.latestReport.Replace(".html", ".json");
                this.log.Info("Exporting JSON report to: " + jsonPath);

                CGlobals.FullReportJson.VhcVersion = CGlobals.VHCVERSION;

                var options = new JsonSerializerOptions { WriteIndented = true };
                string json = JsonSerializer.Serialize(CGlobals.FullReportJson, options);
                if (scrub)
                {
                    json = CGlobals.Scrubber.FinalizeScrubbedJson(json);
                }

                File.WriteAllText(jsonPath, json);

                this.log.Info("JSON report exported successfully");
            }
            catch (Exception ex)
            {
                this.log.Error("Failed to export JSON report: " + ex.Message);
            }
        }

        private string SetReportNameAndPath(bool scrub, string vbrOrVb365, VmcLogMode vmcMode)
        {
            string installID = null;
            string htmlCore = string.Empty;

            try
            {
                DateTime dateTime = DateTime.Now;

                if (scrub)
                {
                    installID = this.TrySetInstallId(CLogOptions.GetInstallId(vmcMode));

                    htmlCore = Path.Combine(this.anonPath, this.htmlName + "_" + vbrOrVb365 + "_" + installID + dateTime.ToString("_yyyy.MM.dd.HHmmss") + ".html");
                }
                else if (!scrub)
                {
                    htmlCore = Path.Combine(this.origPath, this.htmlName + "_" + vbrOrVb365 + "_" + this.backupServerName + dateTime.ToString("_yyyy.MM.dd.HHmmss") + ".html");

                    // log.Warning("htmlcore = " + htmlCore, false);
                }

                return htmlCore;
            }
            catch (Exception)
            {
                // log.Debug("Failed to set report name & path");
                // log.Debug(ex.Message);
                // log.Debug("variables below:");
                // log.Debug("\t" + scrub.ToString());
                // log.Debug("\t" + vbrOrVb365);
                // log.Debug("\t" + htmlCore);
                // log.Debug("\t" + installID);
                // log.Debug("\t" + _anonPath);
                // log.Debug("\t" + _htmlName);
                // log.Debug("\t" + _origPath);
                // log.Debug("\t" + _backupServerName);
                // log.Debug("\t" + _anonPath);
                // log.Debug("\t" + _anonPath);
                // log.Debug("\t" + );
                return null;
            }
        }

        private string TrySetInstallId(string id)
        {
            this.log.Debug("InstallID String = " + id);
            try
            {
                if (!string.IsNullOrEmpty(id) && id.Length >= 7)
                {
                    return id.Substring(0, 7);
                }
                else
                {
                    return "anon";
                }
            }
            catch (Exception ex)
            {
                this.log.Error("Failed to get install ID.");
                this.log.Error(ex.Message);
                return "anon";
            }
        }

        public void OpenExplorer()
        {
            if (CGlobals.OpenExplorer)
            {
                Process.Start("explorer.exe", CGlobals.desiredPath);
            }
        }

        public int OpenHtmlIfEnabled(bool open)
        {
            if (open)
            {
                this.log.Info("opening html");
                this.ExecBrowser();

                this.log.Info("opening html..done!");
                return 0;
            }
            else
            {
                this.log.Warning("HTML not opened. Option not enabled");
                return 1;
            }
        }

        private void ExecBrowser()
        {
            var p = new Process();
            p.StartInfo = new ProcessStartInfo(this.latestReport)
            {
                UseShellExecute = true
            };
            p.Start();
        }
    }
}
