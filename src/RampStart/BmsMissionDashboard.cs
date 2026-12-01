using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace RampStart
{
    internal sealed partial class ToolsWindow
    {
        private readonly StackPanel mission = new StackPanel { Margin = new Thickness(18) };
        private readonly Dictionary<Companion, TextBlock> states = new Dictionary<Companion, TextBlock>();
        private readonly HashSet<Companion> starting = new HashSet<Companion>();
        private readonly DispatcherTimer poll = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        private TextBox tabletAddress;
        private Button copyTabletAddress;
        private Companion tabletCompanion;
        private static readonly SolidColorBrush Surface = new SolidColorBrush(Color.FromRgb(19, 32, 46));

        private ScrollViewer CreateDashboard()
        {
            poll.Tick += (s, e) => { if (tabs.SelectedIndex == 0) UpdateStates(); };
            Loaded += (s, e) => poll.Start();
            Closed += (s, e) => poll.Stop();
            return new ScrollViewer { Content = mission, Background = Surface, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        }

        private void RefreshDashboard()
        {
            mission.Children.Clear(); states.Clear();
            var toolbar = new WrapPanel();
            toolbar.Children.Add(Btn("Find installed tools", () => Discover()));
            toolbar.Children.Add(Btn("Choose tools folder…", () => {
                using (var picker = new System.Windows.Forms.FolderBrowserDialog { Description = "Folder containing BMS Companion, Cards and HTML Briefing installations", ShowNewFolderButton = false })
                    if (picker.ShowDialog() == System.Windows.Forms.DialogResult.OK) Discover(picker.SelectedPath);
            }));
            toolbar.Children.Add(Btn("Setup guide", () => Open("https://github.com/tpn/rampstart/blob/main/docs/COCKPIT.md")));
            if (File.Exists(route.RadioReference)) toolbar.Children.Add(Btn("Open radio reference", () => Open(route.RadioReference)));
            toolbar.Children.Add(Btn("Choose radio PDF…", () => {
                var picker = new OpenFileDialog { Filter = "PDF documents|*.pdf", Title = "Choose a local reference to open or print" };
                if (picker.ShowDialog(this) == true) { route.RadioReference = picker.FileName; Persist(); RefreshDashboard(); }
            }));
            mission.Children.Add(toolbar);
            var companion = tools.FirstOrDefault(t => t.BmsRole == "Companion" || t.Name == "BMS Companion");
            tabletCompanion = companion;
            if (companion != null)
            {
                mission.Children.Add(Txt("Tablet connection", 21));
                var row = new WrapPanel();
                tabletAddress = new TextBox { IsReadOnly = true,
                    VerticalContentAlignment = VerticalAlignment.Center, MinWidth = 285, Padding = new Thickness(8), Margin = new Thickness(0, 0, 8, 6) };
                row.Children.Add(tabletAddress);
                copyTabletAddress = Btn("Copy address", () => { RefreshTabletAddress(); if (copyTabletAddress.IsEnabled) Clipboard.SetText(tabletAddress.Text); });
                row.Children.Add(copyTabletAddress);
                var open = Btn("Open Companion", () => RunMissionAction(companion, true)); open.IsEnabled = File.Exists(companion.Path); row.Children.Add(open);
                mission.Children.Add(row);
            }
            var cockpitRoles = new[] { "EZBoards", "AeroGraph", "Control", "TrackIR", "Bridge" };
            var missionGrid = ToolGroup("Mission tools");
            var cockpitGrid = ToolGroup("Cockpit & kneeboards");
            foreach (var tool in tools)
            {
                var card = new StackPanel();
                var label = Txt(""); states.Add(tool, label); card.Children.Add(label);
                card.Children.Add(Txt(tool.Name, 20));
                string detail = Description(tool.BmsRole);
                if (!string.IsNullOrEmpty(detail)) card.Children.Add(Txt(detail));
                var actions = new WrapPanel(); card.Children.Add(actions);
                bool installed = File.Exists(tool.Path);
                void Action(string title, Action callback, bool available = true) {
                    var button = Btn(title, callback); button.IsEnabled = available; actions.Children.Add(button);
                }
                string launch = tool.BmsRole == "EZBoards" ? "Refresh kneeboards" : tool.BmsRole == "AeroGraph" ? "Open binder" : "Launch";
                Action(launch, () => RunMissionAction(tool), installed);
                if (tool.BmsRole == "Companion" || tool.BmsRole == "Briefing")
                    Action("Open browser", () => RunMissionAction(tool, true), installed);
                if (tool.BmsRole == "EZBoards")
                {
                    Action("View status", () => OpenSibling(tool, "status.txt", false), installed);
                    Action("Edit layout", () => OpenSibling(tool, "CONFIG_USER.BAT", true), installed);
                }
                if (tool.BmsRole == "AeroGraph")
                {
                    Action("View log", () => OpenExisting(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"ygz\AeroGraph\config\aerograph.log")), installed);
                    Action("Edit layout", () => OpenSibling(tool, "kneeboards.json", true), installed);
                }
                if (tool.BmsRole == "Control") Action("Server log", () => OpenExisting(Path.Combine(Launcher.DataDirectory, "logs", "BMS-Control", "server.log")), installed);
                if (tool.BmsRole == "FoxVox") Action("Setup guide", () => Open("https://github.com/tpn/rampstart/blob/main/docs/pilot/FoxVox.md"));
                Action("Configure…", () => { tabs.SelectedIndex = 1; choices.SelectedIndex = tools.IndexOf(tool); });
                if (installed) Action("Open folder", () => Open(Path.GetDirectoryName(tool.Path)));
                var grid = cockpitRoles.Contains(tool.BmsRole) ? cockpitGrid : missionGrid;
                grid.Children.Add(new Border { Child = card, Background = new SolidColorBrush(Color.FromRgb(27, 44, 60)),
                    CornerRadius = new CornerRadius(7), Padding = new Thickness(13), Margin = new Thickness(0, 8, 9, 1) });
            }
            UpdateStates();
        }

        private UniformGrid ToolGroup(string name)
        {
            mission.Children.Add(Txt(name, 21));
            var grid = new UniformGrid { Columns = 2 };
            mission.Children.Add(grid);
            return grid;
        }

        private static string Description(string role)
        {
            switch (role) {
                case "Companion": return "Open the local mission dashboard and connect your tablet.";
                case "FoxVox": return "Use the radio profile and microphone configured for this cockpit.";
                case "Cards": return "Prepare mission cards from your Falcon flight.";
                case "Tactical": return "Review the flight route on a planning map.";
                case "Briefing": return "Open the briefing editor and export pages for your tablet.";
                case "Control": return "Serve the cockpit controls on your tablet.";
                case "EZBoards": return "Refresh the in-game kneeboards and check the latest generation status.";
                case "AeroGraph": return "Open your cockpit binder, layout and generation log.";
                case "TrackIR": return "Start the head-tracking software before Falcon.";
                case "Bridge": return "Connect Falcon telemetry to the active TARGET lamp profile.";
                default: return "";
            }
        }

        private void Discover(string directory = null)
        {
            var found = BmsToolCatalog.Detect(route, toolsRoot: directory);
            foreach (var item in found)
            {
                var old = tools.FirstOrDefault(t => t.BmsRole == item.BmsRole ||
                    (string.IsNullOrEmpty(t.BmsRole) && string.Equals(t.Name, item.Name, StringComparison.OrdinalIgnoreCase)));
                if (old == null) { tools.Add(item); continue; }
                old.BmsRole = item.BmsRole;
                if (string.IsNullOrWhiteSpace(old.Path) || (directory != null && File.Exists(item.Path) && !File.Exists(old.Path)))
                {
                    old.Path = item.Path; old.WorkingDirectory = item.WorkingDirectory;
                    if (item.BmsRole == "FoxVox") { old.Arguments = item.Arguments; old.FoxVoxShortcut = item.FoxVoxShortcut; }
                    if (item.BmsRole == "Companion" && old.ReadyPort == 0) { old.ReadyPort = item.ReadyPort; old.FollowCompanionPort = true; }
                }
            }
            Persist(); Refresh(choices.SelectedIndex);
            status.Text = "Found " + tools.Count(t => File.Exists(t.Path)) + " installed tools. Choose which ones to start with Falcon.";
        }

        private void UpdateStates()
        {
            RefreshTabletAddress();
            foreach (var pair in states)
            {
                var tool = pair.Key;
                using (var running = BmsToolCatalog.FindRunning(tool.Path))
                    pair.Value.Text = starting.Contains(tool) ? "Starting…" : !File.Exists(tool.Path) ? "Choose installation" :
                        running != null ? "Running" : tool.Enabled ? "Installed · starts with Falcon" : "Installed";
            }
        }

        private void RefreshTabletAddress()
        {
            if (tabletCompanion == null || tabletAddress == null) return;
            var address = BmsToolCatalog.TabletAddress(BmsToolCatalog.DashboardPort(tabletCompanion));
            tabletAddress.Text = address ?? "Check your LAN connection and Companion port.";
            copyTabletAddress.IsEnabled = address != null;
        }

        private static void OpenExisting(string file)
        {
            if (!File.Exists(file)) throw new FileNotFoundException("File not available yet: " + Path.GetFileName(file));
            Open(file);
        }

        private static void OpenSibling(Companion tool, string name, bool edit)
        {
            var file = Path.Combine(Path.GetDirectoryName(tool.Path), name);
            if (!File.Exists(file)) throw new FileNotFoundException("File not found in the installed tool directory: " + name);
            if (edit)
            {
                using (Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "notepad.exe"), "\"" + file + "\"") { UseShellExecute = true })) { }
            }
            else OpenExisting(file);
        }

        private async void RunMissionAction(Companion tool, bool browser = false)
        {
            if (!starting.Add(tool)) return;
            try {
                UpdateStates();
                if (!File.Exists(tool.Path)) throw new FileNotFoundException("Choose the installed file under Configure.");
                if (tool.BmsRole == "Control") {
                    status.Text = "Waiting for the BMS Control server…";
                    await StartControl(tool);
                } else if (tool.BmsRole == "EZBoards") {
                    status.Text = "Refreshing kneeboards…";
                    await RefreshKneeboards(tool);
                } else {
                    if (tool.BmsRole == "FoxVox") {
                        if (!string.IsNullOrEmpty(tool.FoxVoxShortcut)) {
                            // Resolve a temporary copy. A manual launch must not quietly persist shortcut changes.
                            var resolved = new Companion();
                            BmsToolCatalog.SelectFoxShortcut(resolved, tool.FoxVoxShortcut);
                            if (resolved.Path != tool.Path || resolved.Arguments != tool.Arguments || resolved.WorkingDirectory != tool.WorkingDirectory)
                                throw new InvalidDataException("The radio shortcut changed. Select it again under Configure.");
                        }
                        BmsToolCatalog.RadioProfile(tool.Arguments, string.IsNullOrWhiteSpace(tool.WorkingDirectory) ? Path.GetDirectoryName(tool.Path) : tool.WorkingDirectory);
                    }
                    using (var existing = tool.ReuseExisting ? BmsToolCatalog.FindRunning(tool.Path) : null) {
                        bool signalTray = tool.BmsRole == "AeroGraph" && existing != null && string.IsNullOrWhiteSpace(existing.MainWindowTitle);
                        if (existing == null || signalTray) using (Process.Start(LaunchInfo(tool, tool.Arguments))) { }
                        else if (existing.MainWindowHandle != IntPtr.Zero) {
                            ShowWindow(existing.MainWindowHandle, 9); SetForegroundWindow(existing.MainWindowHandle);
                        }
                    }
                    if (browser) {
                        int port = BmsToolCatalog.DashboardPort(tool);
                        if (port < 1 || port > 65535) throw new InvalidDataException("Configure the dashboard port first.");
                        string url = "http://127.0.0.1:" + port + "/";
                        status.Text = "Waiting for " + tool.Name + "…";
                        await WaitForHttp(url);
                        Open(tool.BmsRole == "Companion" || tool.Name == "BMS Companion" ? url + "?route=mission" : url);
                    }
                }
                status.Text = tool.BmsRole == "EZBoards" ? "Kneeboard refresh completed. View status to check the briefing time." : tool.Name + " ready.";
            } catch (Exception ex) { status.Text = ex.Message; }
            finally { starting.Remove(tool); UpdateStates(); }
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);
        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);

        private static ProcessStartInfo LaunchInfo(Companion tool, string arguments)
        {
            var start = new ProcessStartInfo(tool.Path, arguments) { UseShellExecute = true,
                WorkingDirectory = string.IsNullOrWhiteSpace(tool.WorkingDirectory) ? Path.GetDirectoryName(tool.Path) : tool.WorkingDirectory };
            if (string.Equals(Path.GetExtension(tool.Path), ".ps1", StringComparison.OrdinalIgnoreCase))
            {
                start.FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
                start.Arguments = "-NoLogo -NoProfile -NonInteractive -File \"" + tool.Path + "\" " + arguments;
                start.UseShellExecute = false; start.CreateNoWindow = true;
                start.EnvironmentVariables.Remove("PSModulePath");
            }
            return start;
        }

        private static async Task WaitForHttp(string url)
        {
            var clock = Stopwatch.StartNew();
            do {
                bool ready = await Task.Run(() => {
                    var req = WebRequest.CreateHttp(url); req.Proxy = null; req.Timeout = 800; req.AllowAutoRedirect = false;
                    try { using (var reply = (HttpWebResponse)req.GetResponse()) return reply.StatusCode == HttpStatusCode.OK; }
                    catch (WebException ex) { ex.Response?.Dispose(); return false; }
                });
                if (ready) return;
                await Task.Delay(300);
            } while (clock.Elapsed.TotalSeconds < 18);
            throw new IOException("The dashboard has not responded. Check the tool's browser access setting and configured port.");
        }

        private static async Task RefreshKneeboards(Companion tool)
        {
            var info = LaunchInfo(tool, "");
            if (info.UseShellExecute) throw new InvalidDataException("Choose the installed EZBoards update PowerShell script.");
            info.RedirectStandardError = info.RedirectStandardOutput = true;
            using (var p = Process.Start(info))
            {
                var stdout = p.StandardOutput.ReadToEndAsync(); var stderr = p.StandardError.ReadToEndAsync();
                await Task.Run(() => p.WaitForExit());
                var log = Path.Combine(Directory.CreateDirectory(Path.Combine(Launcher.DataDirectory, "logs")).FullName, "kneeboard-refresh.log");
                var detail = (await stdout) + Environment.NewLine + (await stderr);
                File.WriteAllText(log, detail);
                if (p.ExitCode != 0) throw new IOException(detail.IndexOf("already running", StringComparison.OrdinalIgnoreCase) >= 0
                    ? "The EZBoards watcher is active. Refresh through Briefing > Print in the simulator."
                    : "Kneeboard refresh failed. Check kneeboard-refresh.log under Session logs.");
            }
        }

        private static async Task StartControl(Companion tool)
        {
            // The desktop and flight coordinator share the UDP owner check and server logging.
            string library = Path.Combine(Path.GetDirectoryName(Launcher.ExtractRunner(Launcher.DataDirectory)), "BmsTools.ps1");
            const string command = "$ErrorActionPreference='Stop'; . $env:RAMPSTART_BMS_LIBRARY; Start-ManualBmsControl (ConvertFrom-Json $env:RAMPSTART_BMS_TOOL)";
            var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                "-NoLogo -NoProfile -NonInteractive -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(command))) {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true };
            start.EnvironmentVariables.Remove("PSModulePath");
            start.EnvironmentVariables["RAMPSTART_BMS_LIBRARY"] = library;
            start.EnvironmentVariables["RAMPSTART_BMS_TOOL"] = new JavaScriptSerializer().Serialize(tool);
            using (var p = Process.Start(start))
            {
                var stderr = p.StandardError.ReadToEndAsync();
                await Task.Run(() => p.WaitForExit());
                var detail = await stderr;
                if (p.ExitCode != 0) throw new IOException("BMS Control could not start. " + detail.Split('\n').FirstOrDefault());
            }
        }
    }
}
