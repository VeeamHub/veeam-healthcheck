using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace VeeamHealthCheck.Functions.Reporting.DataTypes.NAS
{
    /// <summary>
    /// Matched by column name: the column order differs between CSVs written by earlier releases.
    /// </summary>
    public class CObjectShareVmcInfo
    {
        public string ParentObjectStorageID { get; set; }

        public string AvgObjectsCountPerInc { get; set; }

        public string ObjectStorageBucketID { get; set; }

        public string TotalObjectStorageSize { get; set; }

        public string TotalObjectsCount { get; set; }

        public string AvgIncrementSize { get; set; }
    }
}
