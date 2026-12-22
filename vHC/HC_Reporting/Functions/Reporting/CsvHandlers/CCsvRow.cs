using System;
using System.Collections;
using System.Collections.Generic;
using System.Dynamic;

namespace VeeamHealthCheck.Functions.Reporting.CsvHandlers
{
    /// <summary>
    /// A dynamic CSV row with case-insensitive column names. A column the file does not have reads
    /// as an empty string, the same as a column that is present and blank. CsvHelper's FastDynamicObject
    /// throws CsvHelperException for a missing column, and collectors from older VBR versions leave columns out
    /// (ab8d967, aa89b59, 4f991ad, 6cd7bf7).
    /// </summary>
    internal sealed class CCsvRow : DynamicObject, IDictionary<string, object>
    {
        private readonly IDictionary<string, object> fields;

        internal CCsvRow(object record)
        {
            this.fields = new Dictionary<string, object>(
                record as IDictionary<string, object> ?? new Dictionary<string, object>(),
                StringComparer.OrdinalIgnoreCase);
        }

        public override bool TryGetMember(GetMemberBinder binder, out object result)
        {
            if (!this.fields.TryGetValue(binder.Name, out result))
            {
                result = string.Empty;
            }

            return true;
        }

        public override IEnumerable<string> GetDynamicMemberNames() => this.fields.Keys;

        object IDictionary<string, object>.this[string key]
        {
            get => this.fields[key];
            set => this.fields[key] = value;
        }

        ICollection<string> IDictionary<string, object>.Keys => this.fields.Keys;

        ICollection<object> IDictionary<string, object>.Values => this.fields.Values;

        int ICollection<KeyValuePair<string, object>>.Count => this.fields.Count;

        bool ICollection<KeyValuePair<string, object>>.IsReadOnly => this.fields.IsReadOnly;

        void IDictionary<string, object>.Add(string key, object value) => this.fields.Add(key, value);

        void ICollection<KeyValuePair<string, object>>.Add(KeyValuePair<string, object> item) => this.fields.Add(item);

        void ICollection<KeyValuePair<string, object>>.Clear() => this.fields.Clear();

        bool ICollection<KeyValuePair<string, object>>.Contains(KeyValuePair<string, object> item) => this.fields.Contains(item);

        bool IDictionary<string, object>.ContainsKey(string key) => this.fields.ContainsKey(key);

        void ICollection<KeyValuePair<string, object>>.CopyTo(KeyValuePair<string, object>[] array, int arrayIndex) => this.fields.CopyTo(array, arrayIndex);

        IEnumerator<KeyValuePair<string, object>> IEnumerable<KeyValuePair<string, object>>.GetEnumerator() => this.fields.GetEnumerator();

        IEnumerator IEnumerable.GetEnumerator() => this.fields.GetEnumerator();

        bool IDictionary<string, object>.Remove(string key) => this.fields.Remove(key);

        bool ICollection<KeyValuePair<string, object>>.Remove(KeyValuePair<string, object> item) => this.fields.Remove(item);

        bool IDictionary<string, object>.TryGetValue(string key, out object value) => this.fields.TryGetValue(key, out value);
    }
}
