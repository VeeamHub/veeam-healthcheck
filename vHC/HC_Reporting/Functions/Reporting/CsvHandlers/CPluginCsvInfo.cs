// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using CsvHelper.Configuration.Attributes;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    public class CPluginCsvInfo
    {
        // Get-VBRPluginJob exports raw properties, whose order and presence vary across versions.
        [Optional]
        public string Id { get; set; }

        [Optional]
        public string Name { get; set; }

        [Optional]
        public string Type { get; set; }

        [Optional]
        public string LastRun { get; set; }

        [Optional]
        public string LastResult { get; set; }

        [Optional]
        public string LastState { get; set; }

        [Optional]
        public string NextRun { get; set; }

        [Optional]
        public string TargetRepositoryId { get; set; }

        [Optional]
        public string Description { get; set; }

        [Optional]
        [Name("IsEnabled", "ScheduleEnabled")]
        public string IsEnabled { get; set; }
    }
}
