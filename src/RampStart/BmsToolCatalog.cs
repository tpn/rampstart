using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal static class BmsToolCatalog
    {
        internal static List<Companion> Detect(Route route, IDictionary<string, string> overrides = null,
            string foxShortcut = null, string toolsRoot = null)
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var apps = Path.Combine(Path.GetPathRoot(Environment.SystemDirectory), "Apps");
            bool useDefaultTools = string.IsNullOrWhiteSpace(toolsRoot);
            if (useDefaultTools) toolsRoot = Path.Combine(apps, "BMS-Tools");
            else apps = Path.GetDirectoryName(Path.GetFullPath(toolsRoot).TrimEnd(Path.DirectorySeparatorChar)) ?? apps;

            Companion Tool(string key, string role, string name, string candidate, string args = "", int port = 0, bool close = false)
            {
                var path = candidate;
                if (overrides != null && overrides.TryGetValue(key, out var file) && !string.IsNullOrWhiteSpace(file))
                    path = file;
                return new Companion { BmsRole = role, FollowCompanionPort = role == "Companion", Name = name, Path = path ?? "", Arguments = args,
                    ReadyPort = port, Enabled = false, ReuseExisting = role != "EZBoards", CloseWithSession = close };
            }

            var fox = Tool("foxvox", "FoxVox", "FoxVox", Existing(route.FoxVoxExecutable, Path.Combine(toolsRoot, "FoxVox", "FoxVox.exe")));
            if (foxShortcut == null)
            {
                var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                foxShortcut = Existing(Path.Combine(desktop, "BMS Tools", "FoxVox BMS Radios.lnk"),
                    Path.Combine(desktop, "FoxVox BMS Radios.lnk"),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "BMS Tools", "FoxVox BMS Radios.lnk"));
            }
            if (!string.IsNullOrWhiteSpace(foxShortcut))
            {
                fox.FoxVoxShortcut = foxShortcut;
                if (File.Exists(foxShortcut))
                {
                    try { SelectFoxShortcut(fox, foxShortcut); }
                    catch (Exception ex) when (ex is IOException || ex is ArgumentException ||
                        ex is InvalidDataException || ex is UnauthorizedAccessException || ex is COMException ||
                        ex is TargetInvocationException) { /* Keep the shortcut visible for repair in the tool editor. */ }
                }
            }
            string bridge = string.IsNullOrWhiteSpace(route.FalconRoot) ? null :
                Existing(Path.Combine(route.FalconRoot, "Hotas", "TARGET", "BMS2Target.exe"));
            return new List<Companion> {
                Tool("companion", "Companion", "BMS Companion", Existing(
                    useDefaultTools ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"BMS Companion\BMS Companion.exe") : null,
                    Versioned(toolsRoot, "BMS-Companion-", @"BMS Companion\BMS Companion.exe")), "--tray", CompanionPort()),
                fox,
                Tool("trackir", "TrackIR", "TrackIR", Existing(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "TrackIR5", "TrackIR5.exe"))),
                Tool("bms2target", "Bridge", "BMS2Target", bridge, close: true),
                Tool("control", "Control", "BMS Control", Versioned(Path.Combine(apps, "FalconBMSControl"), "", "falcon-bms-control-server.exe"), close: true),
                Tool("ezboards", "EZBoards", "EZBoards", Versioned(Path.Combine(apps, "EZBoards"), "v", "Update-Kneeboards.ps1"), "-Watch", close: true),
                Tool("cards", "Cards", "BMS Cards", Versioned(toolsRoot, "BMS-Cards-", @"BMS-Cards\BMS-Cards.exe")),
                Tool("tactical", "Tactical", "Tactical Vector", Existing(Path.Combine(apps, "Tactical Vector", "mission-planner-rampstart.exe"),
                    Path.Combine(apps, "Tactical Vector", "mission-planner.exe"), Path.Combine(local, "Tactical Vector", "Tactical Vector.exe"),
                    Path.Combine(local, "Programs", "Tactical Vector", "Tactical Vector.exe"))),
                Tool("aerograph", "AeroGraph", "AeroGraph", Existing(Path.Combine(local, "Programs", "AeroGraph", "AeroGraph.exe"))),
                Tool("html", "Briefing", "HTML Briefing", Versioned(toolsRoot, "HTML-Briefing-", @"html_brief_win\html_brief.exe"), "--no-browser", 8000)
            };
        }

        private static string Existing(params string[] files) => files.FirstOrDefault(File.Exists);

        private static string Versioned(string directory, string prefix, string relative)
        {
            if (!Directory.Exists(directory)) return null;
            Version ParseVersion(string folder)
            {
                string version = Path.GetFileName(folder).Substring(prefix.Length);
                if (int.TryParse(version, out int major) && major >= 0) return new Version(major, 0);
                return Version.TryParse(version, out var value) ? value : new Version();
            }
            try {
                return Directory.EnumerateDirectories(directory, prefix + "*").OrderByDescending(ParseVersion)
                    .Select(folder => Path.Combine(folder, relative)).Concat(new[] { Path.Combine(directory, relative) })
                    .FirstOrDefault(File.Exists);
            } catch (UnauthorizedAccessException) { return null; }
              catch (IOException) { return null; }
        }

        internal static int CompanionPort(string settings = null, int fallback = 47474)
        {
            if (fallback < 1 || fallback > 65535) fallback = 47474;
            settings = settings ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "BMS Companion", "bridge-settings.json");
            if (!File.Exists(settings)) return fallback;
            try {
                var data = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(settings));
                if (data != null && data.TryGetValue("Port", out var value) && int.TryParse(value?.ToString(), out int port) && port > 0 && port <= 65535)
                    return port;
            } catch (IOException) { }
              catch (UnauthorizedAccessException) { }
              catch (ArgumentException) { }
              catch (InvalidOperationException) { }
            return fallback;
        }

        internal static int DashboardPort(Companion tool) => tool.BmsRole == "Companion" && tool.FollowCompanionPort
            ? CompanionPort(fallback: tool.ReadyPort) : tool.ReadyPort;

        internal static string TabletAddress(int port)
        {
            if (port < 1 || port > 65535) return null;
            try {
                var ip = NetworkInterface.GetAllNetworkInterfaces()
                    .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                    .Select(n => n.GetIPProperties()).Where(p => p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork))
                    .SelectMany(n => n.UnicastAddresses).Select(n => n.Address)
                    .FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(a) && !a.ToString().StartsWith("169.254."));
                return ip == null ? null : $"http://{ip}:{port}/?route=mission";
            } catch (NetworkInformationException) { return null; }
        }

        internal static string RadioProfile(string arguments, string folder)
        {
            string profile = (arguments ?? "").Trim();
            if (profile.Length > 1 && profile[0] == '"' && profile[profile.Length - 1] == '"') profile = profile.Substring(1, profile.Length - 2);
            if (profile.Contains("\"") || !string.Equals(Path.GetExtension(profile), ".fvx", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Choose one local .fvx radio profile.");
            profile = Path.GetFullPath(Path.IsPathRooted(profile) ? profile : Path.Combine(folder, profile));
            if (!File.Exists(profile)) throw new FileNotFoundException("FoxVox radio profile not found.", profile);
            return profile;
        }

        internal static void SelectFoxShortcut(Companion tool, string shortcut)
        {
            if (!File.Exists(shortcut) || !string.Equals(Path.GetExtension(shortcut), ".lnk", StringComparison.OrdinalIgnoreCase))
                throw new FileNotFoundException("Choose a local Windows shortcut for FoxVox.", shortcut);
            var type = Type.GetTypeFromProgID("WScript.Shell", true);
            object shell = Activator.CreateInstance(type), link = null;
            try {
                link = type.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { Path.GetFullPath(shortcut) });
                string Get(string property) => (string)link.GetType().InvokeMember(property, BindingFlags.GetProperty, null, link, null);
                string exe = Get("TargetPath"), cwd = Get("WorkingDirectory");
                if (!File.Exists(exe) || !string.Equals(Path.GetExtension(exe), ".exe", StringComparison.OrdinalIgnoreCase))
                    throw new FileNotFoundException("The radio shortcut needs an installed FoxVox executable.", exe);
                if (string.IsNullOrWhiteSpace(cwd)) cwd = Path.GetDirectoryName(exe);
                if (!Directory.Exists(cwd)) throw new DirectoryNotFoundException("The radio shortcut's working directory is missing.");
                string profile = RadioProfile(Get("Arguments"), cwd);
                tool.Path = exe; tool.WorkingDirectory = cwd; tool.Arguments = "\"" + profile + "\""; tool.FoxVoxShortcut = shortcut;
            } finally {
                if (link != null) Marshal.FinalReleaseComObject(link);
                Marshal.FinalReleaseComObject(shell);
            }
        }

        internal static Process FindRunning(string file)
        {
            if (!File.Exists(file) || !string.Equals(Path.GetExtension(file), ".exe", StringComparison.OrdinalIgnoreCase)) return null;
            Process result = null;
            foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(file)))
            {
                try {
                    if (result == null && string.Equals(p.MainModule.FileName, file, StringComparison.OrdinalIgnoreCase)) result = p;
                } catch (InvalidOperationException) { } catch (System.ComponentModel.Win32Exception) { }
                if (result != p) p.Dispose();
            }
            return result;
        }
    }
}
