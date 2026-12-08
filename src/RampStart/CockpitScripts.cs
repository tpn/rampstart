using System;
using System.Collections.Generic;
using System.IO;
using System.Management;
using System.Text.RegularExpressions;

namespace RampStart
{
    internal sealed class CockpitScripts
    {
        private readonly HashSet<string> paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        // Start-LocalApp uses this invocation for .ps1 tools. Anchor the entire host
        // prefix so an argument to -Command or to another script cannot be mistaken for -File.
        private static readonly Regex CompanionCommand = new Regex(
            @"^\s*(?:""[^""]+""|[^\s""]+)\s+-NoLogo\s+-NoProfile\s+-NonInteractive\s+-File\s+""([^""]+)""(?:\s|$)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        internal bool HasCandidates => paths.Count != 0;

        internal void Include(string path)
        {
            if (string.IsNullOrWhiteSpace(path) || !path.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase)) return;
            path = path.Trim();
            if (path.Length < 3 || path[1] != ':' || (path[2] != '\\' && path[2] != '/')) return;
            try { paths.Add(Path.GetFullPath(path)); }
            catch (ArgumentException) { }
            catch (NotSupportedException) { }
            catch (IOException) { }
        }

        internal CockpitProcess Inspect(int id, int desktop)
        {
            string scriptLabel = null;
            return CockpitProcess.Inspect(id, desktop, image => {
                const string host = @"WindowsPowerShell\v1.0\powershell.exe";
                if (!string.Equals(image, Path.Combine(Environment.SystemDirectory, host), StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(image, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.SystemX86), host), StringComparison.OrdinalIgnoreCase))
                    return null;
                // The caller holds a handle to this PID while we read its command line.
                // Only a process with a verified configured script gets into the stop preview.
                try {
                    using (var process = new ManagementObject($"Win32_Process.Handle='{id}'")) {
                        var command = process["CommandLine"] as string;
                        var match = CompanionCommand.Match(command ?? "");
                        if (!match.Success || !paths.Contains(match.Groups[1].Value)) return null;
                        scriptLabel = Path.GetFileName(match.Groups[1].Value) + " (PowerShell)";
                        return CockpitProcessRole.Companion;
                    }
                } catch (ManagementException) { return null; }
                  catch (UnauthorizedAccessException) { return null; }
                  catch (System.Runtime.InteropServices.COMException) { return null; }
            }, () => scriptLabel, allowWindowsHost: true);
        }
    }
}
