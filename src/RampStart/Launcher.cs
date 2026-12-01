using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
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
    }

    internal static class Launcher
    {
        private static readonly string DataDirectory = Path.Combine(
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

        internal static void Save(string root, string id, Route route)
        {
            var json = new JavaScriptSerializer().Serialize(route);
            WriteAtomically(SettingsPath(root, id), Utf8.GetBytes(json));
        }

        private static void WriteAtomically(string path, byte[] bytes)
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

        private static string ExtractRunner(string root)
        {
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("RampStart.Start-FlightSession.ps1"))
            using (var bytes = new MemoryStream())
            using (var sha = SHA256.Create())
            {
                if (stream == null) throw new InvalidDataException("The embedded session coordinator is missing.");
                stream.CopyTo(bytes);
                var script = bytes.ToArray();
                var hash = BitConverter.ToString(sha.ComputeHash(script)).Replace("-", "");
                var path = Path.Combine(root, "runtime", hash, "Start-FlightSession.ps1");
                if (File.Exists(path))
                {
                    var actual = BitConverter.ToString(sha.ComputeHash(File.ReadAllBytes(path))).Replace("-", "");
                    if (actual == hash) return path;
                }
                WriteAtomically(path, script);
                return path;
            }
        }

        public static Task<string> RunAsync(string id, string action) => RunAsync(DataDirectory, id, action);

        internal static async Task<string> RunAsync(string root, string id, string action)
        {
            if (action != "Check" && action != "Launch") throw new ArgumentException("Unknown action.", nameof(action));
            var settings = SettingsPath(root, id);
            var script = ExtractRunner(root);
            var system = Environment.GetFolderPath(Environment.SpecialFolder.System);
            var start = new ProcessStartInfo
            {
                FileName = Path.Combine(system, @"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments = $"-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"{script}\" -Simulator {id} -Action {action} -SettingsPath \"{settings}\"",
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Utf8,
                StandardErrorEncoding = Utf8
            };
            using (var process = Process.Start(start))
            {
                var stdout = process.StandardOutput.ReadToEndAsync();
                var stderr = process.StandardError.ReadToEndAsync();
                await Task.WhenAll(stdout, stderr, Task.Run(() => process.WaitForExit())).ConfigureAwait(false);
                var output = stdout.Result.Trim();
                var error = stderr.Result.Trim();
                if (process.ExitCode != 0)
                    throw new InvalidOperationException(error.Length > 0 ? error :
                        (output.Length > 0 ? output : $"Session coordinator exited with code {process.ExitCode}."));
                return output;
            }
        }
    }
}
