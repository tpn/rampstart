using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using System.Windows;

namespace RampStart
{
    internal static class DesktopSession
    {
        private static readonly Assembly AppAssembly = typeof(DesktopSession).Assembly;
        internal static string Executable => AppAssembly.Location;
        internal static string BuildLabel {
            get {
                var parts = AppAssembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>().InformationalVersion.Split('+');
                return "v" + parts[0] + (parts.Length > 1 ? " · " + parts[1].Substring(0, Math.Min(8, parts[1].Length)) : "");
            }
        }

        internal static string Fingerprint()
        {
            using (var file = new FileStream(Executable, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var hash = SHA256.Create()) return Convert.ToBase64String(hash.ComputeHash(file));
        }

        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr window, int command);

        internal static int Run(Application app, bool relaunch)
        {
            using (var mutex = new Mutex(false, @"Local\RampStart.UI")) {
                bool first;
                try { first = mutex.WaitOne(relaunch ? 15000 : 0); }
                catch (AbandonedMutexException) { first = true; }
                if (!first) {
                    using (var self = Process.GetCurrentProcess()) {
                        foreach (var process in Process.GetProcessesByName(self.ProcessName))
                            using (process) {
                                if (process.Id == self.Id || process.SessionId != self.SessionId || process.MainWindowHandle == IntPtr.Zero) continue;
                                ShowWindowAsync(process.MainWindowHandle, 9); SetForegroundWindow(process.MainWindowHandle); break;
                            }
                    }
                    return 0;
                }
                try {
                    using (new BmsSortieMonitor()) {
                        app.ShutdownMode = ShutdownMode.OnMainWindowClose;
                        return app.Run(new MainWindow());
                    }
                }
                finally { mutex.ReleaseMutex(); }
            }
        }
    }
}
