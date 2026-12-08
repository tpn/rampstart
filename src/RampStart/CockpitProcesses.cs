using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace RampStart
{
    internal enum CockpitProcessRole { Simulator, Launcher, Companion, Target }

    internal static class CockpitProcesses
    {
        private static readonly StringComparer IgnoreCase = StringComparer.OrdinalIgnoreCase;
        private static readonly Dictionary<string, CockpitProcessRole> Stock = new Dictionary<string, CockpitProcessRole>(IgnoreCase)
        {
            ["Falcon BMS"] = CockpitProcessRole.Simulator, ["DCS"] = CockpitProcessRole.Simulator,
            ["aces"] = CockpitProcessRole.Simulator, ["FlightSimulator2024"] = CockpitProcessRole.Simulator,
            ["FalconBMS.Launcher"] = CockpitProcessRole.Launcher, ["FalconBMS_Alternative_Launcher"] = CockpitProcessRole.Launcher,
            ["BMS2Target"] = CockpitProcessRole.Companion, ["BMS Companion"] = CockpitProcessRole.Companion,
            ["TARGETGUI"] = CockpitProcessRole.Target, ["TARGETScriptEditor"] = CockpitProcessRole.Target
        };

        // Routes can point at a storefront, shell, or script host. Its identity alone
        // cannot distinguish one cockpit's work from other work in the same process.
        private static readonly HashSet<string> SharedHosts = new HashSet<string>(IgnoreCase)
        {
            "RampStart", "explorer", "cmd", "conhost", "OpenConsole", "WindowsTerminal",
            "powershell", "pwsh", "powershell_ise", "cscript", "wscript", "mshta", "rundll32",
            "dotnet", "node", "nodejs", "py", "java", "javaw", "perl", "ruby", "bash", "sh", "wsl",
            "steam", "steamwebhelper", "steamservice", "EpicGamesLauncher", "EpicWebHelper",
            "GalaxyClient", "UbisoftConnect", "EADesktop", "XboxPcApp", "GameLaunchHelper",
            "msedge", "chrome", "firefox", "TmService", "Interpreter", "HidHideCLI"
        };
        private static readonly HashSet<string> SharedFolders = new HashSet<string>(new[] {
            Environment.SpecialFolder.UserProfile, Environment.SpecialFolder.DesktopDirectory,
            Environment.SpecialFolder.CommonDesktopDirectory, Environment.SpecialFolder.MyDocuments,
            Environment.SpecialFolder.ProgramFiles, Environment.SpecialFolder.ProgramFilesX86,
            Environment.SpecialFolder.ApplicationData, Environment.SpecialFolder.LocalApplicationData,
            Environment.SpecialFolder.CommonApplicationData
        }.Select(Environment.GetFolderPath), IgnoreCase);
        private static readonly HashSet<string> LibraryFolderNames = new HashSet<string>(IgnoreCase)
        {
            "Steam", "SteamLibrary", "steamapps", "common", "Epic Games", "XboxGames", "Games",
            "Program Files", "Program Files (x86)", "Users", "Downloads"
        };

        internal static List<CockpitProcess> Scan(IEnumerable<Route> routes) => Scan(routes, true, null);

        internal static List<CockpitProcess> Scan(IEnumerable<Route> routes, Action<string> warn) => Scan(routes, true, warn);

        internal static List<CockpitProcess> Scan(IEnumerable<Route> routes, bool includeStock) => Scan(routes, includeStock, null);

        private static List<CockpitProcess> Scan(IEnumerable<Route> routes, bool includeStock, Action<string> warn)
        {
            var scripts = new CockpitScripts();
            var paths = new Dictionary<string, CockpitProcessRole>(IgnoreCase);
            var handoffFolders = new Dictionary<string, HashSet<string>>(IgnoreCase);
            var names = includeStock ? new HashSet<string>(Stock.Keys, IgnoreCase) : new HashSet<string>(IgnoreCase);
            void Include(string value, CockpitProcessRole role)
            {
                string path = LocalExecutable(value);
                if (path == null) return;
                string name = Path.GetFileNameWithoutExtension(path);
                if (IsShared(name)) return;
                if (!paths.TryGetValue(path, out var previous) || role < previous) paths[path] = role;
                names.Add(name);
            }

            foreach (var route in routes.Where(r => r != null))
            {
                string target = ReadLaunchTarget(route.Target, out var shortcutFolder);
                string finalName = (route.ProcessName ?? "").Trim();
                if (finalName.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) finalName = finalName.Substring(0, finalName.Length - 4);
                bool handoff = finalName.Length != 0 && !IgnoreCase.Equals(finalName, Path.GetFileNameWithoutExtension(target));
                Include(target, handoff ? CockpitProcessRole.Launcher : CockpitProcessRole.Simulator);
                if (handoff && !IsShared(finalName) && finalName.IndexOfAny(Path.GetInvalidFileNameChars()) < 0 && !finalName.EndsWith("."))
                {
                    // A bare handoff name can match an unrelated app. Require its image
                    // to be under a working directory or the dedicated launcher's folder.
                    string launchFolder = Path.GetDirectoryName(target);
                    bool sharedLauncher = target != null && IsShared(Path.GetFileNameWithoutExtension(target));
                    foreach (var value in new[] { launchFolder, shortcutFolder, route.WorkingDirectory })
                    {
                        string folder = LocalPath(value)?.TrimEnd('\\');
                        if (folder == null || folder.Length <= 2 || WindowsImage(folder + "\\") || SharedFolders.Contains(folder) ||
                            LibraryFolderNames.Contains(Path.GetFileName(folder)) || (sharedLauncher && IgnoreCase.Equals(folder, launchFolder))) continue;
                        if (!handoffFolders.TryGetValue(finalName, out var folders))
                            handoffFolders.Add(finalName, folders = new HashSet<string>(IgnoreCase));
                        folders.Add(folder + "\\");
                        names.Add(finalName);
                    }
                }
                Include(route.TargetProfile?.Executable, CockpitProcessRole.Target);
                Include(route.LogitechExecutable, CockpitProcessRole.Companion);
                Include(route.FoxVoxExecutable, CockpitProcessRole.Companion);
                foreach (var companion in route.Companions ?? Array.Empty<Companion>())
                {
                    Include(companion?.Path, CockpitProcessRole.Companion);
                    scripts.Include(companion?.Path);
                }
            }

            var results = new List<CockpitProcess>();
            using (var current = Process.GetCurrentProcess())
            {
                var desktop = current.SessionId;
                foreach (var process in Process.GetProcesses())
                using (process)
                {
                    string candidate = null;
                    try
                    {
                        if (process.Id == current.Id) continue;
                        string name = process.ProcessName;
                        bool scriptHost = scripts.HasCandidates && IgnoreCase.Equals(name, "powershell");
                        if (names.Contains(name)) candidate = name;
                        if (candidate == null && !scriptHost) continue;
                        if (process.SessionId != desktop)
                        {
                            if (includeStock && Stock.ContainsKey(name) && !IgnoreCase.Equals(name, "BMS Companion"))
                                warn?.Invoke($"{name} (PID {process.Id}) belongs to another Windows session. Close it in that session.");
                            continue;
                        }
                        if (scriptHost)
                        {
                            var script = scripts.Inspect(process.Id, desktop);
                            if (script != null) results.Add(script);
                            continue;
                        }
                        var match = CockpitProcess.Inspect(process.Id, desktop, image => {
                            var imageName = Path.GetFileNameWithoutExtension(image);
                            if (includeStock && Stock.TryGetValue(imageName, out var stockRole)) return stockRole;
                            if (handoffFolders.TryGetValue(imageName, out var folders) &&
                                folders.Any(folder => image.StartsWith(folder, StringComparison.OrdinalIgnoreCase)))
                                return CockpitProcessRole.Simulator;
                            if (paths.TryGetValue(image, out var role)) return role;
                            return null;
                        });
                        if (match != null) results.Add(match);
                    }
                    catch (InvalidOperationException) { } // It exited during enumeration.
                    catch (Win32Exception ex)
                    {
                        if (candidate != null && ex.NativeErrorCode != 87 && ex.NativeErrorCode != 1168)
                            warn?.Invoke($"{candidate} (PID {process.Id}) could not be verified for stopping. {ex.Message}");
                    }
                }
            }
            return results.OrderBy(p => p.Role).ThenBy(p => p.Name, IgnoreCase).ThenBy(p => p.Id).ToList();
        }

        internal static bool WindowsImage(string image) => image.StartsWith(
            Environment.GetFolderPath(Environment.SpecialFolder.Windows) + Path.DirectorySeparatorChar,
            StringComparison.OrdinalIgnoreCase);

        private static bool IsShared(string name) => SharedHosts.Contains(name) || name.StartsWith("python", StringComparison.OrdinalIgnoreCase);

        private static string LocalExecutable(string value)
        {
            string path = LocalPath(value);
            return path != null && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !WindowsImage(path) ? path : null;
        }

        private static string LocalPath(string value)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            try
            {
                string path = value.Trim();
                if (path.Length < 3 || path[1] != ':' || (path[2] != '\\' && path[2] != '/')) return null;
                return Path.GetFullPath(path);
            }
            catch (Exception ex) when (ex is ArgumentException || ex is IOException || ex is NotSupportedException)
            { return null; }
        }

        private static string ReadLaunchTarget(string value, out string shortcutFolder)
        {
            shortcutFolder = null;
            string path = LocalPath(value);
            if (path == null || !path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) return LocalExecutable(path);
            if (!File.Exists(path)) return null;
            object shell = null, link = null;
            try
            {
                var type = Type.GetTypeFromProgID("WScript.Shell", true);
                shell = Activator.CreateInstance(type);
                link = type.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { path });
                string Read(string property) => (string)link.GetType().InvokeMember(property, BindingFlags.GetProperty, null, link, null);
                shortcutFolder = Read("WorkingDirectory");
                return LocalExecutable(Read("TargetPath"));
            }
            catch (Exception ex) when (ex is COMException || ex is TargetInvocationException || ex is UnauthorizedAccessException)
            { return null; }
            finally
            {
                if (link != null) Marshal.FinalReleaseComObject(link);
                if (shell != null) Marshal.FinalReleaseComObject(shell);
            }
        }
    }

    internal sealed class CockpitProcess
    {
        private const uint Query = 0x1000, Synchronize = 0x100000, Terminate = 1;
        private readonly long creationTime;
        public int Id { get; }
        public string Name { get; }
        internal CockpitProcessRole Role { get; }
        public string Description => Role == CockpitProcessRole.Target ? "TARGET" : Role.ToString();

        private CockpitProcess(int id, string name, long created, CockpitProcessRole role)
        {
            Id = id; Name = name; creationTime = created; Role = role;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern SafeProcessHandle OpenProcess(uint access, bool inherit, int processId);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetProcessTimes(SafeProcessHandle process, out long created, out long exited, out long kernel, out long user);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool ProcessIdToSessionId(int processId, out int sessionId);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageName(SafeProcessHandle process, uint flags, StringBuilder path, ref int size);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateProcess(SafeProcessHandle process, uint code);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(SafeProcessHandle process, uint milliseconds);

        internal static CockpitProcess Inspect(int id, int desktop, Func<string, CockpitProcessRole?> classify,
            Func<string> displayName = null, bool allowWindowsHost = false)
        {
            using (var handle = OpenProcess(Query | Synchronize, false, id))
            {
                if (handle.IsInvalid) throw new Win32Exception();
                if (Exited(handle, 0)) return null;
                if (!GetProcessTimes(handle, out var created, out _, out _, out _)) throw new Win32Exception();
                if (!ProcessIdToSessionId(id, out var sessionId)) throw new Win32Exception();
                if (sessionId != desktop) return null;
                int length = 32768;
                var buffer = new StringBuilder(length);
                if (!QueryFullProcessImageName(handle, 0, buffer, ref length))
                {
                    var error = new Win32Exception();
                    if (Exited(handle, 0)) return null;
                    throw error;
                }
                string image = buffer.ToString();
                if (!allowWindowsHost && CockpitProcesses.WindowsImage(image)) return null;
                var role = classify(image);
                if (!role.HasValue) return null;
                // A higher-integrity app can expose its name and image but deny
                // termination. Check those rights before including it in the confirmation.
                using (var stopAccess = OpenProcess(Query | Synchronize | Terminate, false, id))
                {
                    if (stopAccess.IsInvalid)
                    {
                        var error = new Win32Exception();
                        if (Exited(handle, 0)) return null;
                        throw error;
                    }
                    if (Exited(stopAccess, 0)) return null;
                }
                return new CockpitProcess(id, displayName?.Invoke() ?? Path.GetFileNameWithoutExtension(image), created, role.Value);
            }
        }

        public string Stop()
        {
            string label = Name + " (PID " + Id + ")";
            string gone = label + " already exited.";
            // Check the creation time and perform the forced stop on the same kernel
            // handle. A reused PID or a newly launched copy was never approved.
            using (var handle = OpenProcess(Query | Synchronize | Terminate, false, Id))
            {
                if (handle.IsInvalid)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error == 87) return gone; // ERROR_INVALID_PARAMETER for an absent PID.
                    throw new Win32Exception(error);
                }
                if (!GetProcessTimes(handle, out var created, out _, out _, out _)) throw new Win32Exception();
                if (created != creationTime || Exited(handle, 0)) return gone;
                bool closing;
                try
                {
                    using (var process = Process.GetProcessById(Id)) closing = process.CloseMainWindow();
                    if (!closing && string.Equals(Name, "TARGETGUI", StringComparison.OrdinalIgnoreCase))
                        closing = TargetGuiWindow.CloseHiddenMainWindow(Id);
                }
                catch (ArgumentException) when (Exited(handle, 0)) { return gone; }
                catch (InvalidOperationException) when (Exited(handle, 0)) { return gone; }
                if (closing && Exited(handle, 2500)) return label + " closed.";
                if (!TerminateProcess(handle, 1))
                {
                    int error = Marshal.GetLastWin32Error();
                    if (Exited(handle, 0)) return label + " closed.";
                    throw new Win32Exception(error);
                }
                if (!Exited(handle, 5000)) throw new TimeoutException(label + " is still running.");
                return label + " force-stopped.";
            }
        }

        private static bool Exited(SafeProcessHandle handle, uint milliseconds)
        {
            uint status = WaitForSingleObject(handle, milliseconds);
            if (status == uint.MaxValue) throw new Win32Exception();
            return status == 0;
        }
    }
}
