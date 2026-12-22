// Copyright (c) 2021, Adam Congdon <adam.congdon2@gmail.com>
// MIT License
using CsvHelper.Configuration.Attributes;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    // _ProtectedStatus.csv: Collected, Partial or Failed per platform.
    public class CProtectedStatus
    {
        [Index(0)]
        public string Platform { get; set; }

        [Index(1)]
        public string Status { get; set; }
    }

    // _OtherProtected.csv: protected workloads on platforms without an inventory cmdlet.
    public class COtherProtected
    {
        [Index(0)]
        public string Platform { get; set; }

        [Index(1)]
        public string Name { get; set; }
    }

    // _LicUsage.csv: used license instances per workload type and, for VMs, per platform.
    public class CLicenseUse
    {
        [Index(0)]
        public string Type { get; set; }

        [Index(1)]
        public string Platform { get; set; }

        [Index(2)]
        public string Workloads { get; set; }

        [Index(3)]
        public string UsedInstances { get; set; }
    }
}
