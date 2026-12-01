using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace RampStart
{
    internal sealed class CockpitWindow : StyledWindow
    {
        private const string Exe = "Applications (*.exe)|*.exe";
        private const string Script = "PowerShell scripts (*.ps1)|*.ps1";
        private readonly string id;
        private readonly Route route;
        private readonly TextBox target, profile, targetDirectory, port, hidHide, logitech, layout, root, dcs, models, lamps, restore, fox;
        private readonly CheckBox suspend, monitor, micFollowsTool;
        private readonly CheckBox flight, inverse, msfsPackage, closeStale, closeEditor;
        private readonly TextBox flightCli, applications, devices, products;
        private readonly ComboBox tacview;

        internal CockpitWindow(string simulator, string title)
        {
            id = simulator;
            route = Launcher.Load(id);
            Title = title + " · cockpit setup";
            Width = 760; Height = 780; MinWidth = 540; MinHeight = 470;
            var shell = new DockPanel { Margin = new Thickness(22) };
            Content = shell;
            var buttons = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 12, 0, 0) };
            buttons.Children.Add(Btn("Cancel", Close));
            buttons.Children.Add(Btn("Save cockpit", Save));
            DockPanel.SetDock(buttons, Dock.Bottom); shell.Children.Add(buttons);
            var tabs = new TabControl(); shell.Children.Add(tabs);
            var hardware = Tab(tabs, "Hardware");
            hardware.Children.Add(Txt("TARGET profile", 22));
            hardware.Children.Add(Txt("Choose TARGET GUI and a .tmc to start the profile before the simulator. Leave both blank for native inputs."));
            var config = route.TargetProfile ?? new TargetSetup();
            target = Field(hardware, "TARGET GUI executable", config.Executable, Exe);
            profile = Field(hardware, "TARGET script", config.Profile, "TARGET scripts (*.tmc)|*.tmc");
            targetDirectory = Field(hardware, "TARGET working directory (optional)", config.WorkingDirectory, "Folder");
            port = Field(hardware, "Receiver port (0 for no receiver)", config.ReadyPort.ToString());
            if (id != "MSFS2024")
                hardware.Children.Add(Btn("Select the included " + id + " profile", () => {
                    var script = id == "BMS" ? "FalconBMS.tmc" : id == "DCS" ? "TMHotasLEDSync.tmc" : "WarThunder.tmc";
                    var file = PackPath("profiles", "target", id, script);
                    if (!File.Exists(file)) throw new FileNotFoundException("Extract the full release ZIP to use its profile pack.", file);
                    profile.Text = file;
                    port.Text = id == "BMS" ? "2323" : id == "DCS" ? "29914" : "29915";
                    var installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), @"Thrustmaster\TARGET\x64\TARGETGUI.exe");
                    if (target.Text.Trim().Length == 0 && File.Exists(installed)) target.Text = installed;
                    var lamp = PackPath("profiles", "maintenance", id + "-LampTest.ps1");
                    var recover = PackPath("profiles", "maintenance", id + "-Restore.ps1");
                    if (lamps.Text.Trim().Length == 0 && File.Exists(lamp)) lamps.Text = lamp;
                    if (restore.Text.Trim().Length == 0 && File.Exists(recover)) restore.Text = recover;
                }));
            suspend = Toggle(hardware, "Suspend HidHide during TARGET startup and shutdown", config.SuspendHidHide);
            hidHide = Field(hardware, "HidHide CLI for this option", config.HidHideExecutable, Exe);
            hardware.Children.Add(Txt("Logitech G13", 22));
            logitech = Field(hardware, "Logitech Gaming Software to start or reuse", route.LogitechExecutable, Exe);
            layout = Field(hardware, "LGS XML for the layout viewer (optional)", route.LogitechProfile, "Logitech profiles (*.xml)|*.xml");
            hardware.Children.Add(Btn("Open Logitech Gaming Software", () => {
                var file = logitech.Text.Trim();
                if (!File.Exists(file) || !file.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) throw new FileNotFoundException("Choose the installed LGS executable first.");
                Open(file);
            }));

            var visibility = Tab(tabs, "Controller visibility");
            var policy = route.HidHideFlight ?? new HidHideFlightSetup();
            flight = Toggle(visibility, "Apply a HidHide flight configuration and restore it on exit", route.HidHideFlight != null);
            visibility.Children.Add(Txt("RampStart saves the current cloak switch, inverse mode, application list and device list before applying this card's configuration."));
            flightCli = Field(visibility, "HidHide CLI", policy.Executable, Exe);
            inverse = Toggle(visibility, "Use HidHide inverse application mode", policy.Inverse);
            applications = Lines(visibility, "Application executable paths (one per line)", policy.Applications);
            devices = Lines(visibility, "Device instance paths (one per line)", policy.Devices);
            products = Lines(visibility, "Rediscover gaming interfaces by product, e.g. VID_046D&PID_C26E (one per line)", policy.Products);
            msfsPackage = Toggle(visibility, "Include the installed MSFS 2024 Store executable paths", policy.IncludeMsfsStore);
            visibility.Children.Add(Txt("Switching simulators", 22));
            closeStale = Toggle(visibility, "Close a previous TARGET GUI or BMS Launcher before switching", route.CloseStaleLaunchers);
            closeEditor = Toggle(visibility, "Also close TARGET Script Editor, including unsaved edits", route.CloseTargetEditor);

            var views = Tab(tabs, "Bindings & maintenance");
            views.Children.Add(Txt("Local simulator installations", 22));
            root = id == "BMS" ? Field(views, "Falcon BMS install folder", route.FalconRoot, "Folder") : null;
            dcs = id == "DCS" ? Field(views, "DCS Saved Games folder", route.DcsSavedGames, "Folder") : null;
            models = Field(views, "Installed TARGET DevCfg models folder (optional)", route.TargetModelDirectory, "Folder");
            views.Children.Add(Txt("Maintenance scripts", 22));
            views.Children.Add(Txt("Use trusted local scripts that perform one action and exit. These buttons run separately from a flight."));
            lamps = Field(views, "Lamp test script", route.LampTestScript, Script);
            restore = Field(views, "Controller restore script", route.RestoreScript, Script);
            if (id == "BMS")
            {
                var bms = Tab(tabs, "Falcon BMS");
                bms.Children.Add(Txt("Tacview real-time output", 22));
                bms.Children.Add(Txt("Apply a setting on the next launch. Changes back up Falcon BMS User.cfg."));
                tacview = new ComboBox { ItemsSource = new[] { "Use existing BMS setting", "Enable on launch", "Disable on launch" },
                    SelectedIndex = route.EnableBmsTacview == null ? 0 : route.EnableBmsTacview == true ? 1 : 2 };
                bms.Children.Add(tacview);
                bms.Children.Add(Txt("FoxVox in SteamVR", 22));
                monitor = Toggle(bms, "Use the active headset microphone during BMS VR flights", route.FoxVoxVrMic);
                micFollowsTool = Toggle(bms, "Follow the FoxVox startup checkbox on the Falcon card", route.FoxVoxMicFollowsTool);
                bms.Children.Add(Txt("Add FoxVox and its radio profile under Startup tools if RampStart should also start it."));
                fox = Field(bms, "Installed FoxVox executable", route.FoxVoxExecutable, Exe);
            }
        }

        private static StackPanel Tab(TabControl tabs, string label)
        {
            var panel = new StackPanel { Margin = new Thickness(18) };
            var scroller = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                Background = new SolidColorBrush(Color.FromRgb(19, 32, 46)) };
            tabs.Items.Add(new TabItem { Header = label, Content = scroller, Padding = new Thickness(12, 6, 12, 6) });
            return panel;
        }

        private TextBox Lines(Panel panel, string label, string[] values)
        {
            var box = Field(panel, label, string.Join(Environment.NewLine, values ?? Array.Empty<string>()));
            box.AcceptsReturn = true; box.MinLines = 2; box.MaxLines = 5;
            box.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            return box;
        }

        private static string[] Entries(TextBox box) => box.Text.Split(new[] {'\r','\n'}, StringSplitOptions.RemoveEmptyEntries)
            .Select(s => s.Trim()).Where(s => s.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();

        private static CheckBox Toggle(Panel panel, string label, bool value)
        {
            var box = new CheckBox { Content = label, IsChecked = value, Foreground = Brushes.White, Margin = new Thickness(0, 10, 0, 5) };
            panel.Children.Add(box);
            return box;
        }

        private void Save()
        {
            string gui = target.Text.Trim(), tmc = profile.Text.Trim();
            if ((gui.Length == 0) != (tmc.Length == 0)) throw new InvalidDataException("Select both the TARGET executable and its .tmc profile.");
            if (!int.TryParse(port.Text, out var readyPort) || readyPort < 0 || readyPort > 65535)
                throw new InvalidDataException("Enter a receiver port from 0 to 65535.");
            if (suspend.IsChecked == true && (gui.Length == 0 || string.IsNullOrWhiteSpace(hidHide.Text)))
                throw new InvalidDataException("Select a TARGET profile and HidHide CLI to enable cloak suspension.");
            route.TargetProfile = gui.Length == 0 ? null : new TargetSetup { Executable = gui, Profile = tmc, WorkingDirectory = targetDirectory.Text.Trim(),
                ReadyPort = readyPort, SuspendHidHide = suspend.IsChecked == true, HidHideExecutable = hidHide.Text.Trim() };
            route.LogitechExecutable = logitech.Text.Trim();
            route.LogitechProfile = layout.Text.Trim();
            route.TargetModelDirectory = models.Text.Trim();
            route.LampTestScript = lamps.Text.Trim();
            route.RestoreScript = restore.Text.Trim();
            route.CloseStaleLaunchers = closeStale.IsChecked == true;
            route.CloseTargetEditor = closeEditor.IsChecked == true;
            if (route.CloseTargetEditor && !route.CloseStaleLaunchers)
                throw new InvalidDataException("Enable closing previous launchers to include TARGET Script Editor.");
            route.HidHideFlight = null;
            if (flight.IsChecked == true) {
                if (!File.Exists(flightCli.Text.Trim())) throw new InvalidDataException("Choose the installed HidHide CLI.");
                route.HidHideFlight = new HidHideFlightSetup { Executable = flightCli.Text.Trim(), Inverse = inverse.IsChecked == true,
                    Applications = Entries(applications), Devices = Entries(devices), Products = Entries(products), IncludeMsfsStore = msfsPackage.IsChecked == true };
                if (route.RestoreScript.Length == 0) {
                    var wrapper = PackPath("profiles", "maintenance", id + "-Restore.ps1");
                    if (File.Exists(wrapper)) route.RestoreScript = wrapper;
                }
            }
            if (dcs != null) route.DcsSavedGames = dcs.Text.Trim();
            if (root != null)
            {
                route.FalconRoot = root.Text.Trim();
                route.EnableBmsTacview = tacview.SelectedIndex == 0 ? (bool?)null : tacview.SelectedIndex == 1;
                route.FoxVoxVrMic = monitor.IsChecked == true;
                route.FoxVoxMicFollowsTool = micFollowsTool.IsChecked == true;
                route.FoxVoxExecutable = fox.Text.Trim();
                if ((route.EnableBmsTacview.HasValue || route.FoxVoxVrMic) && route.FalconRoot.Length == 0)
                    throw new InvalidDataException("Choose the Falcon BMS install folder under Bindings & maintenance.");
            }
            Launcher.Save(id, route);
            DialogResult = true;
        }
    }
}
