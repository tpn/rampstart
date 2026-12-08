using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace RampStart
{
    public sealed class Route
    {
        public string Target { get; set; } = "";
        public string Arguments { get; set; } = "";
        public string WorkingDirectory { get; set; } = "";
        public string ProcessName { get; set; } = "";
        public TargetSetup TargetProfile { get; set; }
        public HidHideFlightSetup HidHideFlight { get; set; }
        public bool CloseStaleLaunchers { get; set; }
        public bool CloseTargetEditor { get; set; }
        public string[] LegacyHelperLocks { get; set; } = Array.Empty<string>();
        public string LogitechExecutable { get; set; } = "";
        public string LogitechProfile { get; set; } = "";
        public Companion[] Companions { get; set; } = Array.Empty<Companion>();
        public string FalconRoot { get; set; } = "";
        public string DcsSavedGames { get; set; } = "";
        public string TargetModelDirectory { get; set; } = "";
        public string LampTestScript { get; set; } = "";
        public string RestoreScript { get; set; } = "";
        public bool? EnableBmsTacview { get; set; }
        public string ActivePlanner { get; set; } = "Companion";
        public bool FoxVoxVrMic { get; set; }
        public bool FoxVoxMicFollowsTool { get; set; }
        public string FoxVoxExecutable { get; set; } = "";
        public string RadioReference { get; set; } = "";
    }

    public sealed class HidHideFlightSetup
    {
        public string Executable { get; set; } = "";
        public bool Inverse { get; set; } = true;
        public string[] Applications { get; set; } = Array.Empty<string>();
        public string[] Devices { get; set; } = Array.Empty<string>();
        public string[] Products { get; set; } = Array.Empty<string>();
        public bool IncludeMsfsStore { get; set; }
    }

    public sealed class TargetSetup
    {
        public string Executable { get; set; }
        public string Profile { get; set; }
        public string WorkingDirectory { get; set; }
        public int ReadyPort { get; set; }
        public bool SuspendHidHide { get; set; }
        public string HidHideExecutable { get; set; }
    }

    public sealed class Companion
    {
        public string BmsRole { get; set; } = "";
        public bool FollowCompanionPort { get; set; }
        public string FoxVoxShortcut { get; set; } = "";
        public string Name { get; set; } = "";
        public bool Enabled { get; set; } = true;
        public string Path { get; set; } = "";
        public string Arguments { get; set; } = "";
        public string WorkingDirectory { get; set; } = "";
        public int ReadyPort { get; set; }
        public bool ReuseExisting { get; set; }
        public bool CloseWithSession { get; set; }
    }

    internal static class Launcher
    {
        internal static readonly string DataDirectory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RampStart");
        private static readonly Encoding Utf8 = new UTF8Encoding(false);

        private static string SettingsPath(string root, string id)
        {
            switch (id)
            {
                case "BMS":
                case "DCS":
                case "WarThunder":
                case "MSFS2024":
                    return Path.Combine(root, "routes", id + ".json");
                default:
                    throw new ArgumentException("Unknown simulator.", nameof(id));
            }
        }

        public static Route Load(string id)
        {
            var path = SettingsPath(DataDirectory, id);
            if (!File.Exists(path)) return new Route();
            var settings = new JavaScriptSerializer().Deserialize<Route>(File.ReadAllText(path, Utf8));
            return settings ?? throw new InvalidDataException("The route file is empty: " + path);
        }

        public static void Save(string id, Route route) => Save(DataDirectory, id, route);

        // An import may race a pilot saving a new card. File.Move only succeeds
        // when the destination is still unused.
        internal static bool ImportNew(string root, string id, Route route)
        {
            var path = SettingsPath(root, id);
            if (File.Exists(path)) return false;
            var directory = Directory.CreateDirectory(Path.GetDirectoryName(path));
            var temporary = Path.Combine(directory.FullName, Guid.NewGuid().ToString("N") + ".tmp");
            try {
                File.WriteAllText(temporary, new JavaScriptSerializer().Serialize(route), Utf8);
                try { File.Move(temporary, path); return true; }
                catch (IOException) when (File.Exists(path)) { return false; }
            } finally { File.Delete(temporary); }
        }

        internal static void Save(string root, string id, Route route)
        {
            var json = new JavaScriptSerializer().Serialize(route);
            WriteAtomically(SettingsPath(root, id), Utf8.GetBytes(json));
        }

        internal static void WriteAtomically(string path, byte[] bytes)
        {
            var directory = Path.GetDirectoryName(path);
            Directory.CreateDirectory(directory);
            var temporary = Path.Combine(directory, Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                File.WriteAllBytes(temporary, bytes);
                try { File.Move(temporary, path); }
                catch (IOException) when (File.Exists(path)) { File.Replace(temporary, path, null); }
            }
            finally { File.Delete(temporary); }
        }

        internal static string ExtractRunner(string root)
        {
            const string prefix = "RampStart.Runtime.";
            var assembly = typeof(Launcher).Assembly;
            var names = assembly.GetManifestResourceNames().Where(n => n.StartsWith(prefix, StringComparison.Ordinal))
                .OrderBy(n => n, StringComparer.Ordinal).ToArray();
            var resources = new System.Collections.Generic.Dictionary<string, byte[]>();
            using (var sha = SHA256.Create())
            {
                var manifest = new StringBuilder();
                foreach (var name in names)
                {
                    var file = name.Substring(prefix.Length);
                    using (var stream = assembly.GetManifestResourceStream(name))
                    using (var copy = new MemoryStream())
                    {
                        stream.CopyTo(copy);
                        resources[file] = copy.ToArray();
                        manifest.AppendLine(file + " " + Convert.ToBase64String(sha.ComputeHash(resources[file])));
                    }
                }
                if (!resources.ContainsKey("Start-FlightSession.ps1")) throw new InvalidDataException("Session coordinator missing.");
                var hash = BitConverter.ToString(sha.ComputeHash(Utf8.GetBytes(manifest.ToString()))).Replace("-", "");
                var folder = Path.Combine(root, "runtime", hash);
                foreach (var entry in resources)
                {
                    var path = Path.Combine(folder, entry.Key);
                    if (!File.Exists(path) || !File.ReadAllBytes(path).SequenceEqual(entry.Value)) WriteAtomically(path, entry.Value);
                }
                return Path.Combine(folder, "Start-FlightSession.ps1");
            }
        }

        public static Task<string> RunAsync(string id, string action) => RunAsync(DataDirectory, id, action);

        internal static async Task<string> RunAsync(string root, string id, string action)
        {
            if (action != "Check" && action != "Launch" && action != "LampTest" && action != "Restore") throw new ArgumentException("Unknown action.", nameof(action));
            var settings = SettingsPath(root, id);
            var script = ExtractRunner(root);
            var system = Environment.GetFolderPath(Environment.SpecialFolder.System);
            var logFolder = Directory.CreateDirectory(Path.Combine(root, "logs")).FullName;
            var log = Path.Combine(logFolder, $"{DateTime.Now:yyyyMMdd-HHmmss-fff}-{id}-{action}-{Guid.NewGuid():N}.log");
            string Literal(string value) => "'" + value.Replace("'", "''") + "'";
            // The coordinator owns the log for its whole lifetime. Closing the
            // UI during flight must not close a pipe that cleanup still writes to.
            var command = "& { try { & " + Literal(script) + " -Simulator " + Literal(id) +
                " -Action " + Literal(action) + " -SettingsPath " + Literal(settings) +
                " } catch { Write-Output $_.Exception.Message; exit 1 } } *> " + Literal(log);
            var start = new ProcessStartInfo
            {
                FileName = Path.Combine(system, @"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " +
                    Convert.ToBase64String(Encoding.Unicode.GetBytes(command)),
                UseShellExecute = false,
                CreateNoWindow = true
            };
            start.EnvironmentVariables.Remove("PSModulePath");
            using (var process = Process.Start(start))
            {
                await Task.Run(() => process.WaitForExit()).ConfigureAwait(false);
                var output = File.Exists(log) ? File.ReadAllText(log).Trim() : "";
                if (process.ExitCode != 0)
                    throw new InvalidOperationException(output.Length > 0 ? output : $"Session coordinator exited with code {process.ExitCode}.");
                return output;
            }
        }
    }
}
