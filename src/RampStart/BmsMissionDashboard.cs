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
using static RampStart.StyledWindow;

namespace RampStart
{
    internal partial class ToolsView
    {
        private readonly StackPanel mission = new StackPanel();
        private readonly Dictionary<Companion, TextBlock> states = new Dictionary<Companion, TextBlock>();
        private readonly HashSet<string> starting = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private readonly DispatcherTimer poll = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        private BmsSortieHistory sortieHistory;
        private TextBox tabletAddress;
        private Button copyTabletAddress;
        private Companion tabletCompanion;
        private static readonly SolidColorBrush Surface = new SolidColorBrush(Color.FromRgb(19, 32, 46));
        private string toolDirectory;
        private List<Companion> catalog;
        private static readonly Dictionary<string,string> Projects = new Dictionary<string,string> {
            { "Companion", "Scorpion-41/Falcon-BMS-Companion" }, { "Cards", "Evilangel19/BMS-Cards" },
            { "Tactical", "Amraam09th/BMS-Mission-Planner-releases" }, { "Briefing", "UOAF/bms_html_briefing" },
            { "AeroGraph", "yagiziskirik/AeroGraph" }, { "Control", "kungfoo/falcon-bms-control" }
        };
        private static readonly string[] DashboardOrder = { "Companion", "Cards", "Tactical", "Briefing", "FoxVox", "EZBoards", "AeroGraph", "Control", "TrackIR", "Bridge" };

        private static SolidColorBrush ColorBrush(string hex) => (SolidColorBrush)new BrushConverter().ConvertFromString(hex);
        private static TextBlock Caption(string text, double size, string color) => new TextBlock {
            Text = text, FontSize = size, Foreground = ColorBrush(color), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0,0,0,8)
        };
        private static Border PanelCard(UIElement content, Thickness margin, string background = "#111D2C") => new Border {
            Child = content, Background = ColorBrush(background), BorderBrush = ColorBrush("#29384B"), BorderThickness = new Thickness(1),
            Padding = new Thickness(18), CornerRadius = new CornerRadius(10), Margin = margin
        };
        private Button DashboardButton(string text, Action action, bool enabled = true)
        {
            var button = new Button { Content = text, IsEnabled = enabled, Margin = new Thickness(0,0,8,8), Padding = new Thickness(12,8,12,8),
                Background = ColorBrush("#172334"), Foreground = ColorBrush("#DDE8F5"), BorderBrush = ColorBrush("#29384B"), Cursor = System.Windows.Input.Cursors.Hand };
            button.Click += (_, __) => { try { action(); } catch (Exception ex) { Report(ex.Message, true); } };
            return button;
        }
        private void Report(string message, bool error = false)
        {
            status.Text = message;
            status.Foreground = ColorBrush(error ? "#FFBB9E" : "#9FDECD");
        }
        private void Guide(bool voice = false)
        {
            if (!voice) {
                var local = LocalToolsGuide(Launcher.DataDirectory);
                if (local != null) { Open(local); return; }
            }
            var library = new ControlLibraryWindow { Owner = Window.GetWindow(this) };
            library.ShowGuide(voice ? "docs/pilot/FoxVox.md" : "docs/pilot/BMS-Tools.md", voice ? "FoxVox" : "BmsTools");
            library.Show();
        }

        private static string LocalToolsGuide(string root) => PilotReferences.Load(root).FirstOrDefault(p =>
            string.Equals(Path.GetFileName(p),"bms-tools.txt",StringComparison.OrdinalIgnoreCase) && File.Exists(p));

        private static bool SameTool(Companion saved, Companion detected) => saved.BmsRole == detected.BmsRole ||
            (string.IsNullOrWhiteSpace(saved.BmsRole) && string.Equals(saved.Name,detected.Name,StringComparison.OrdinalIgnoreCase));

        private ScrollViewer CreateDashboard()
        {
            sortieHistory = new BmsSortieHistory();
            var viewer = new ScrollViewer { Content = mission, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Padding = new Thickness(0,0,12,0) };
            poll.Tick += (s, e) => UpdateStates();
            viewer.IsVisibleChanged += (s, e) => { if (viewer.IsVisible) poll.Start(); else poll.Stop(); };
            viewer.Unloaded += (s, e) => poll.Stop();
            return viewer;
        }

        private void RefreshDashboard()
        {
            mission.Children.Clear(); states.Clear();
            mission.Children.Add(Caption("FALCON BMS  /  YOUR SETUP", 11, "#FFCD84"));
            mission.Children.Add(Caption("Build your next sortie.", 32, "#EDF3FC"));
            mission.Children.Add(Caption("Mission planning, tablet displays and kneeboards — together in your flight deck.", 13, "#9BAFC6"));
            var toolbar = new WrapPanel { Margin = new Thickness(0,8,0,12) };
            toolbar.Children.Add(DashboardButton("Refresh status", () => {
                MergeDetected(toolDirectory, false);
                Refresh(choices.SelectedIndex);
                Report("Tool locations and running status refreshed.");
            }));
            toolbar.Children.Add(DashboardButton("Setup guide", () => Guide()));
            string radio = string.IsNullOrWhiteSpace(route.RadioReference) ? PackPath("docs","pilot","Radio-setup.pdf") : route.RadioReference;
            toolbar.Children.Add(DashboardButton(string.Equals(Path.GetFileName(radio),"Radio-setup.pdf",StringComparison.OrdinalIgnoreCase)
                ? "Radio setup · print sheet" : "Radio calls · print sheet", () => Open(radio), File.Exists(radio)));
            string folder = toolDirectory ?? Path.Combine(Path.GetPathRoot(Environment.SystemDirectory), "Apps", "BMS-Tools");
            toolbar.Children.Add(DashboardButton("Tools folder", () => Open(folder), Directory.Exists(folder)));
            mission.Children.Add(toolbar);
            mission.Children.Add(sortieHistory);
            // The startup sequence may contain only one chosen app. Other installed tools remain available on demand.
            var available = tools.Concat(catalog.Where(item => !tools.Any(saved => SameTool(saved,item)))).ToArray();
            var companion = available.FirstOrDefault(t => t.BmsRole == "Companion" || t.Name == "BMS Companion");
            tabletCompanion = companion;
            if (companion != null)
            {
                var tablet = new StackPanel();
                tablet.Children.Add(Caption("YOUR IPAD CONNECTION", 10, "#FFCD84"));
                tablet.Children.Add(Caption("Open this address in Safari on an iPad connected to the same LAN as this PC. Use Share → Add to Home Screen.", 13, "#9BAFC6"));
                var row = new WrapPanel();
                tabletAddress = new TextBox { IsReadOnly = true,
                    FontSize = 16, FontFamily = new FontFamily("Consolas"), BorderThickness = new Thickness(0),
                    Background = ColorBrush("#0B1623"), Foreground = ColorBrush("#DCEAF7"), Padding = new Thickness(10), Margin = new Thickness(0,0,0,12) };
                tablet.Children.Add(tabletAddress);
                row.Children.Add(DashboardButton("Open Companion", () => RunMissionAction(companion, true), File.Exists(companion.Path)));
                copyTabletAddress = DashboardButton("Copy iPad address", () => {
                    RefreshTabletAddress();
                    if (copyTabletAddress.IsEnabled) { Clipboard.SetText(tabletAddress.Text); Report("iPad address copied."); }
                });
                row.Children.Add(copyTabletAddress);
                row.Children.Add(DashboardButton("Connection help", () => Guide()));
                tablet.Children.Add(row);
                mission.Children.Add(PanelCard(tablet,new Thickness(0,0,0,18),"#172637"));
            }
            var cockpitRoles = new[] { "EZBoards", "AeroGraph", "Control", "TrackIR", "Bridge" };
            var missionGrid = ToolGroup("MISSION TOOLS");
            var cockpitGrid = ToolGroup("COCKPIT & KNEEBOARDS", "Choose the startup tools on the Falcon card. In BMS, save the DTC and use Briefing → Print to refresh the kneeboards, then use View status to check the briefing time.");
            foreach (var tool in available.OrderBy(t => { int rank = Array.IndexOf(DashboardOrder, t.BmsRole); return rank < 0 ? int.MaxValue : rank; }))
            {
                var card = new StackPanel();
                var header = new DockPanel();
                var options = DashboardButton("⋯", () => Configure(tool));
                options.ToolTip = "Configure " + tool.Name;
                System.Windows.Automation.AutomationProperties.SetName(options, (string)options.ToolTip);
                options.Width = 28; options.Height = 20; options.Padding = new Thickness(0);
                options.Margin = new Thickness(6,0,0,0); options.VerticalAlignment = VerticalAlignment.Top;
                DockPanel.SetDock(options,Dock.Right); header.Children.Add(options);
                var label = Caption("",10,"#9FDECD"); states.Add(tool, label); header.Children.Add(label);
                card.Children.Add(header);
                card.Children.Add(Caption(tool.Name,21,"#EDF3FC"));
                string detail = Description(tool.BmsRole);
                if (!string.IsNullOrEmpty(detail)) card.Children.Add(Caption(detail,13,"#9BAFC6"));
                var actions = new WrapPanel { Margin = new Thickness(0,6,0,0) }; card.Children.Add(actions);
                bool installed = File.Exists(tool.Path);
                void Action(string title, Action callback, bool available = true) {
                    actions.Children.Add(DashboardButton(title, callback, available));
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
                if (tool.BmsRole == "FoxVox") Action("Setup guide", () => Guide(true));
                Action("Locate app", () => Locate(tool));
                Action("Open folder", () => Open(Path.GetDirectoryName(tool.Path)), installed);
                if (Projects.TryGetValue(tool.BmsRole ?? "", out var project)) Action("Project", () => Open("https://github.com/" + project));
                var path = Caption(installed ? tool.Path : "Choose the installed file with Locate app.",10,"#71869E");
                path.ToolTip = tool.Path;
                card.Children.Add(path);
                var grid = cockpitRoles.Contains(tool.BmsRole) ? cockpitGrid : missionGrid;
                grid.Children.Add(PanelCard(card, new Thickness(0,0,12,14)));
            }
            var settings = new WrapPanel();
            settings.Children.Add(DashboardButton("Find installed tools", () => Discover()));
            settings.Children.Add(DashboardButton("Choose tools folder…", () => {
                using (var picker = new System.Windows.Forms.FolderBrowserDialog { Description = "Folder containing BMS Companion, Cards and HTML Briefing installations", ShowNewFolderButton = false })
                    if (picker.ShowDialog() == System.Windows.Forms.DialogResult.OK) Discover(picker.SelectedPath);
            }));
            settings.Children.Add(DashboardButton("Choose radio PDF…", () => {
                var picker = new OpenFileDialog { Filter = "PDF documents|*.pdf", Title = "Choose a local reference to open or print" };
                if (picker.ShowDialog(Window.GetWindow(this)) == true) { route.RadioReference = picker.FileName; Persist(); RefreshDashboard(); }
            }));
            mission.Children.Add(settings);
            UpdateStates();
        }

        private UniformGrid ToolGroup(string name, string description = null)
        {
            mission.Children.Add(Caption(name,11,"#75A9BF"));
            if (description != null) mission.Children.Add(Caption(description,13,"#9BAFC6"));
            var grid = new UniformGrid { Columns = 2 };
            mission.Children.Add(grid);
            return grid;
        }

        private void Locate(Companion tool)
        {
            var picker = new OpenFileDialog { Title = "Locate " + tool.Name,
                Filter = tool.BmsRole == "EZBoards" ? "Kneeboard script|*.ps1" : string.IsNullOrWhiteSpace(tool.BmsRole) ? "Application or PowerShell script|*.exe;*.ps1" : "Application|*.exe" };
            if (File.Exists(tool.Path)) { picker.InitialDirectory = Path.GetDirectoryName(tool.Path); picker.FileName = Path.GetFileName(tool.Path); }
            if (picker.ShowDialog(Window.GetWindow(this)) != true) return;
            var oldPath = tool.Path;
            if (!string.IsNullOrWhiteSpace(oldPath) && string.Equals(Path.GetDirectoryName(oldPath),tool.WorkingDirectory,StringComparison.OrdinalIgnoreCase))
                tool.WorkingDirectory = Path.GetDirectoryName(picker.FileName);
            if (tool.BmsRole == "FoxVox" && !string.Equals(oldPath,picker.FileName,StringComparison.OrdinalIgnoreCase))
                tool.FoxVoxShortcut = "";
            tool.Path = picker.FileName;
            if (!tools.Contains(tool)) tools.Add(tool);
            Persist(); Refresh(choices.SelectedIndex); Report(tool.Name + " location saved.");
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

        private void MergeDetected(string directory, bool addMissing)
        {
            catalog = BmsToolCatalog.Detect(route, toolsRoot: directory);
            foreach (var item in catalog)
            {
                var old = tools.FirstOrDefault(t => SameTool(t, item));
                if (old == null) {
                    if (addMissing) tools.Add(item);
                    continue;
                }
                old.BmsRole = item.BmsRole;
                if (string.IsNullOrWhiteSpace(old.Path) || (addMissing && directory != null && File.Exists(item.Path) && !File.Exists(old.Path)))
                {
                    old.Path = item.Path; old.WorkingDirectory = item.WorkingDirectory;
                    if (item.BmsRole == "FoxVox") { old.Arguments = item.Arguments; old.FoxVoxShortcut = item.FoxVoxShortcut; }
                    if (item.BmsRole == "Companion" && old.ReadyPort == 0) { old.ReadyPort = item.ReadyPort; old.FollowCompanionPort = true; }
                }
            }
        }

        private void Discover(string directory = null)
        {
            if (directory != null) toolDirectory = directory;
            MergeDetected(directory, true);
            Persist(); Refresh(choices.SelectedIndex);
            Report("Found " + tools.Count(t => File.Exists(t.Path)) + " installed tools. Choose which ones to start with Falcon.");
        }

        private void UpdateStates()
        {
            var monitor = BmsSortieMonitor.Current;
            sortieHistory.Refresh(monitor?.Tracker, monitor?.Status ?? "Open RampStart before flying to track campaign points.");
            RefreshTabletAddress();
            foreach (var pair in states)
            {
                var tool = pair.Key;
                using (var running = BmsToolCatalog.FindRunning(tool.Path))
                    pair.Value.Text = starting.Contains(ToolKey(tool)) ? "STARTING…" : !File.Exists(tool.Path) ? "LOCATE INSTALLATION" :
                        running != null ? "RUNNING" : tool.Enabled ? "INSTALLED · STARTS WITH FALCON" : "INSTALLED";
                pair.Value.Foreground = ColorBrush(File.Exists(tool.Path) ? "#9FDECD" : "#FFCD84");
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

        private static string ToolKey(Companion tool) => string.IsNullOrEmpty(tool.BmsRole) ? tool.Name + "|" + tool.Path : tool.BmsRole;
        private static bool IsCompanion(Companion tool) => tool.BmsRole == "Companion" || (string.IsNullOrWhiteSpace(tool.BmsRole) && tool.Name == "BMS Companion");
        private static string ManualArguments(Companion tool) => IsCompanion(tool) && string.Equals(tool.Arguments?.Trim(),"--tray",StringComparison.OrdinalIgnoreCase)
            ? "" : tool.Arguments;
        private static string DashboardUrl(Companion tool)
        {
            int port = BmsToolCatalog.DashboardPort(tool);
            if (port < 1 || port > 65535) throw new InvalidDataException("Configure the dashboard port first.");
            return "http://127.0.0.1:" + port + (IsCompanion(tool) ? "/?route=mission" : "/");
        }
        private async void RunMissionAction(Companion tool, bool browser = false, bool configuredArguments = false)
        {
            var key = ToolKey(tool);
            if (!starting.Add(key)) return;
            try {
                UpdateStates();
                if (!File.Exists(tool.Path)) throw new FileNotFoundException("Choose the installed file under Configure.");
                if (tool.BmsRole == "Control") {
                    Report("Waiting for the BMS Control server…");
                    await StartControl(tool);
                } else if (tool.BmsRole == "EZBoards") {
                    Report("Refreshing kneeboards…");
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
                        if (existing == null || signalTray) using (Process.Start(LaunchInfo(tool, configuredArguments ? tool.Arguments : ManualArguments(tool)))) { }
                        else if (existing.MainWindowHandle != IntPtr.Zero) {
                            ShowWindow(existing.MainWindowHandle, 9); SetForegroundWindow(existing.MainWindowHandle);
                        }
                    }
                    if (browser) {
                        string url = DashboardUrl(tool);
                        Report("Waiting for " + tool.Name + "…");
                        await WaitForHttp(url);
                        Open(url);
                    }
                }
                Report(tool.BmsRole == "EZBoards" ? "Kneeboard refresh completed. View status to check the briefing time." : tool.Name + " ready.");
            } catch (Exception ex) { Report(ex.Message,true); }
            finally { starting.Remove(key); UpdateStates(); }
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
