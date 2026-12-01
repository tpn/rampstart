using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal static class PilotReferences
    {
        internal const string Filter = "Pilot documents and profiles|*.pdf;*.html;*.htm;*.md;*.txt;*.png;*.jpg;*.jpeg;*.xml;*.tmj;*.tmm";
        private static readonly HashSet<string> Extensions = new HashSet<string>(
            new[] { ".pdf", ".html", ".htm", ".md", ".txt", ".png", ".jpg", ".jpeg", ".xml", ".tmj", ".tmm" },
            StringComparer.OrdinalIgnoreCase);

        internal static string[] Load(string root)
        {
            string path = Path.Combine(root, "references.json");
            if (!File.Exists(path)) return Array.Empty<string>();
            var entries = new JavaScriptSerializer().Deserialize<string[]>(File.ReadAllText(path, Encoding.UTF8));
            return (entries ?? Array.Empty<string>()).Where(Supported).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        }

        private static bool Supported(string path) => !string.IsNullOrWhiteSpace(path)
            && Path.IsPathRooted(path) && Extensions.Contains(Path.GetExtension(path));

        internal static string[] Update(string root, string[] additions, string remove)
        {
            using (var gate = new Mutex(false, @"Local\RampStart.PilotReferences")) {
                try { if (!gate.WaitOne(TimeSpan.FromSeconds(5))) throw new IOException("The reference library is busy. Try again."); }
                catch (AbandonedMutexException) { }
                try {
                    var items = new List<string>(Load(root));
                    if (remove != null) items.RemoveAll(p => string.Equals(p, remove, StringComparison.OrdinalIgnoreCase));
                    foreach (string file in additions) {
                        if (!Supported(file) || !File.Exists(file)) throw new IOException("Choose an existing document or device profile.");
                        if (!items.Contains(file, StringComparer.OrdinalIgnoreCase)) items.Add(file);
                    }
                    Launcher.WriteAtomically(Path.Combine(root, "references.json"),
                        Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(items)));
                    return items.ToArray();
                } finally { gate.ReleaseMutex(); }
            }
        }
    }
}
