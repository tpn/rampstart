using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;

namespace RampStart
{
    internal static class TargetSource
    {
        internal static string Read(string path) => File.Exists(path)
            ? Regex.Replace(File.ReadAllText(path), @"//[^\r\n]*|/\*[\s\S]*?\*/", "")
            : "";

        internal static string Includes(string entryPath, string source, Func<string,bool> select)
        {
            var directory = Path.GetDirectoryName(Path.GetFullPath(entryPath)) + Path.DirectorySeparatorChar;
            var text = new List<string>();
            foreach (Match include in Regex.Matches(source, @"(?im)^\s*include\s+""([^""]+)""")) {
                string name = include.Groups[1].Value;
                if (!select(name) || Path.IsPathRooted(name) || name.Contains(":")) continue;
                string path = Path.GetFullPath(Path.Combine(directory, name));
                if (path.StartsWith(directory, StringComparison.OrdinalIgnoreCase)) text.Add(Read(path));
            }
            return string.Join("\n", text);
        }
    }
}
