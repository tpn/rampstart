using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using static RampStart.StyledWindow;

namespace RampStart
{
    internal sealed class ToolsWindow : StyledWindow
    {
        internal ToolsWindow(string simulator, string title)
        {
            Title = title + " · startup tools";
            Width = simulator == "BMS" ? 1080 : 850; Height = 750; MinWidth = 590; MinHeight = 480;
            Content = new ToolsView(simulator, title);
        }
    }

    internal sealed class BmsDashboardPage : ToolsView
    {
        public BmsDashboardPage(Action configurationChanged) : base("BMS", "Falcon BMS", true, configurationChanged) { }
        public void Refresh() => Reload();
    }

    internal partial class ToolsView : UserControl
    {
        private readonly string id;
        private Route route;
        private readonly List<Companion> tools = new List<Companion>();
        private readonly Action configurationChanged;
        private readonly ListBox choices = new ListBox { MinWidth = 165, Margin = new Thickness(0, 0, 14, 0) };
        private readonly StackPanel editor = new StackPanel();
        private readonly TextBlock status;
        private TextBox name, path, args, folder, port;
        private CheckBox enabled, reuse, close, followPort;
        private Companion selected;
        private TabControl tabs;
        private readonly DockPanel sequence;
        private readonly ScrollViewer dashboard;

        internal ToolsView(string simulator, string title, bool embedded = false, Action configurationChanged = null)
        {
            id = simulator; this.configurationChanged = configurationChanged;
            var shell = new DockPanel { Margin = embedded ? new Thickness(34,28,28,24) : new Thickness(22) }; Content = shell;
            if (!embedded) {
                var heading = LabelText(id == "BMS" ? "Falcon BMS tools" : title + " startup tools", 28);
                DockPanel.SetDock(heading, Dock.Top); shell.Children.Add(heading);
            }
            status = Caption(id == "BMS" ? "Ready. Open a tool or prepare your next flight." : "The startup sequence runs from top to bottom. Save each tool after editing.", 12, "#9FDECD");
            var footer = new Border { Background = ColorBrush("#111D2C"), Padding = new Thickness(14), CornerRadius = new CornerRadius(8), Margin = new Thickness(0,12,0,0), Child=status };
            DockPanel.SetDock(footer, Dock.Bottom); shell.Children.Add(footer);
            sequence = new DockPanel { Margin = new Thickness(8), Background = Surface };
            if (id == "BMS")
            {
                dashboard = CreateDashboard();
                if (embedded) {
                    var views = new Grid(); shell.Children.Add(views);
                    views.Children.Add(dashboard); views.Children.Add(sequence);
                    var back = ActionButton("Back to Falcon BMS tools", Reload);
                    back.HorizontalAlignment = HorizontalAlignment.Left;
                    DockPanel.SetDock(back, Dock.Top); sequence.Children.Add(back);
                    sequence.Visibility = Visibility.Collapsed;
                } else {
                    tabs = new TabControl(); shell.Children.Add(tabs);
                    tabs.Items.Add(new TabItem { Header = "Mission dashboard", Content = dashboard });
                    tabs.Items.Add(new TabItem { Header = "Startup tools & order", Content = sequence });
                }
            }
            else shell.Children.Add(sequence);
            var nav = new DockPanel();
            var commands = new WrapPanel { MaxWidth = 240 };
            commands.Children.Add(ActionButton("Add", () => { tools.Add(new Companion { Name = "New tool", Enabled = false }); Refresh(tools.Count - 1); }));
            commands.Children.Add(ActionButton("Remove", () => { if (selected == null) return; int index = tools.IndexOf(selected); tools.RemoveAt(index); Persist(); Refresh(Math.Min(index, tools.Count - 1)); }));
            commands.Children.Add(ActionButton("Move up", () => Move(-1)));
            commands.Children.Add(ActionButton("Move down", () => Move(1)));
            DockPanel.SetDock(commands, Dock.Bottom); nav.Children.Add(commands);
            choices.SelectionChanged += (s, e) => ShowTool(); nav.Children.Add(choices);
            DockPanel.SetDock(nav, Dock.Left); sequence.Children.Add(nav);
            sequence.Children.Add(new ScrollViewer { Content = editor, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            Reload();
        }

        protected void Reload()
        {
            route = Launcher.Load(id);
            tools.Clear();
            tools.AddRange(route.Companions ?? Array.Empty<Companion>());
            if (id == "BMS") {
                catalog = BmsToolCatalog.Detect(route, toolsRoot: toolDirectory);
                if (tools.Count == 0) tools.AddRange(catalog);
                else foreach (var saved in tools.Where(t => string.IsNullOrWhiteSpace(t.BmsRole))) {
                    var match = catalog.FirstOrDefault(item => SameTool(saved,item));
                    if (match != null) saved.BmsRole = match.BmsRole;
                }
            }
            Refresh(0);
            if (dashboard != null) ShowDashboard();
        }

        private void ShowDashboard()
        {
            if (tabs != null) tabs.SelectedIndex = 0;
            else { sequence.Visibility = Visibility.Collapsed; dashboard.Visibility = Visibility.Visible; }
        }

        private void Configure(Companion tool)
        {
            if (!tools.Contains(tool)) {
                tools.Add(tool);
                Refresh(tools.Count - 1);
            }
            if (tabs != null) tabs.SelectedIndex = 1;
            else { dashboard.Visibility = Visibility.Collapsed; sequence.Visibility = Visibility.Visible; }
            choices.SelectedIndex = tools.IndexOf(tool);
        }

        private void Move(int offset)
        {
            int current = choices.SelectedIndex, next = current + offset;
            if (current < 0 || next < 0 || next >= tools.Count) return;
            ReadForm(); var item = tools[current]; tools.RemoveAt(current); tools.Insert(next, item); Persist(); Refresh(next);
        }
        private void Persist()
        {
            route.Companions = tools.ToArray();
            var fox = tools.FirstOrDefault(t => t.BmsRole == "FoxVox" && File.Exists(t.Path));
            if (fox != null) route.FoxVoxExecutable = fox.Path;
            Launcher.Save(id, route);
            configurationChanged?.Invoke();
        }
        private void Refresh(int index)
        {
            choices.ItemsSource = tools.Select(t => (t.Enabled ? "✓  " : "") + t.Name).ToArray();
            choices.SelectedIndex = tools.Count == 0 ? -1 : Math.Max(0, index);
            ShowTool();
            if (dashboard != null) RefreshDashboard();
        }
        private CheckBox Flag(string label, bool value)
        {
            var flag = new CheckBox { Content = label, IsChecked = value, Foreground = Brushes.White, Margin = new Thickness(0, 4, 0, 4) };
            editor.Children.Add(flag); return flag;
        }
        private void ShowTool()
        {
            editor.Children.Clear();
            selected = choices.SelectedIndex < 0 ? null : tools[choices.SelectedIndex];
            if (selected == null) { editor.Children.Add(LabelText("Add the first tool to this route.")); return; }
            editor.Children.Add(LabelText(selected.Name, 23));
            string state = File.Exists(selected.Path) ? "Installed" : "Choose the installed application or local script.";
            using (var process = BmsToolCatalog.FindRunning(selected.Path))
                if (process != null) state = "Running";
            editor.Children.Add(LabelText(state));
            name = PathField(editor, "Display name", selected.Name);
            path = PathField(editor, "Application or PowerShell script", selected.Path, "Applications and scripts|*.exe;*.ps1");
            args = PathField(editor, "Arguments", selected.Arguments);
            folder = PathField(editor, "Working directory (optional)", selected.WorkingDirectory, "Folder");
            followPort = selected.BmsRole == "Companion" ? Flag("Follow the HTTP port in BMS Companion’s bridge settings", selected.FollowCompanionPort) : null;
            port = PathField(editor, followPort == null ? "Wait for local TCP port (0 to skip)" : "HTTP port (also used when bridge settings are unavailable)", selected.ReadyPort.ToString());
            enabled = Flag("Start with the simulator", selected.Enabled);
            reuse = Flag("Reuse this executable if already running", selected.ReuseExisting);
            close = Flag("Close the session-owned instance after flight", selected.CloseWithSession);
            var actions = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) }; editor.Children.Add(actions);
            actions.Children.Add(ActionButton("Save tool", () => { int index = choices.SelectedIndex; ReadForm(); Persist(); Refresh(index); status.Text = "Saved " + selected.Name; }));
            actions.Children.Add(ActionButton("Start tool now", StartTool));
            actions.Children.Add(ActionButton("Open folder", () => Open(Path.GetDirectoryName(path.Text))));
            if (selected.BmsRole == "FoxVox")
            {
                actions.Children.Add(ActionButton("Select radio shortcut…", ChooseFoxShortcut));
                actions.Children.Add(ActionButton("Select .fvx profile…", () => {
                    var picker = new OpenFileDialog { Title = "Select the installed radio profile", Filter = "FoxVox profiles|*.fvx" };
                    if (picker.ShowDialog(Window.GetWindow(this)) == true) args.Text = "\"" + picker.FileName + "\"";
                }));
                if (!string.IsNullOrEmpty(selected.FoxVoxShortcut)) editor.Children.Add(LabelText("Radio shortcut: " + selected.FoxVoxShortcut));
            }
            if (selected.BmsRole == "Control") editor.Children.Add(LabelText("The server must own its UDP sockets on ports 9020 and 9022."));
            if (selected.BmsRole == "Companion" || selected.BmsRole == "Briefing") editor.Children.Add(LabelText("RampStart waits for the web server to return HTTP 200 on its local port."));
            // Existing v0.2.0 named dashboard presets can still be used before assigning a BMS role.
            if (id == "BMS" && (selected.Name == "BMS Companion" || selected.Name == "HTML Briefing" ||
                selected.BmsRole == "Companion" || selected.BmsRole == "Briefing"))
                actions.Children.Add(ActionButton("Open local dashboard", () => { ReadForm(); RunMissionAction(selected, true); }));
        }

        private void ChooseFoxShortcut()
        {
            var picker = new OpenFileDialog { Title = "Select the FoxVox radio shortcut", Filter = "Windows shortcut|*.lnk", DereferenceLinks = false };
            if (picker.ShowDialog(Window.GetWindow(this)) != true) return;
            BmsToolCatalog.SelectFoxShortcut(selected, picker.FileName);
            path.Text = selected.Path; args.Text = selected.Arguments; folder.Text = selected.WorkingDirectory;
            ReadForm(); Persist(); Refresh(choices.SelectedIndex);
            status.Text = "Saved FoxVox and its radio profile.";
        }
        private void ReadForm()
        {
            if (!int.TryParse(port.Text, out int number) || number < 0 || number > 65535) throw new InvalidDataException("Use a port from 0 to 65535.");
            if (followPort != null && followPort.IsChecked != true && number == 0) throw new InvalidDataException("Enter the HTTP port used by BMS Companion.");
            if (string.IsNullOrWhiteSpace(name.Text)) throw new InvalidDataException("Enter a tool name.");
            string file = path.Text.Trim();
            if (enabled.IsChecked == true && !File.Exists(file)) throw new FileNotFoundException("Choose the installed file before enabling startup.", file);
            if (file.Length > 0 && !(file.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || file.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase)))
                throw new InvalidDataException("Choose an executable or PowerShell script.");
            if (selected.BmsRole == "FoxVox")
            {
                if (enabled.IsChecked == true) BmsToolCatalog.RadioProfile(args.Text, string.IsNullOrWhiteSpace(folder.Text) ? Path.GetDirectoryName(file) : folder.Text);
                if (file != selected.Path || args.Text != selected.Arguments || folder.Text.Trim() != selected.WorkingDirectory)
                    selected.FoxVoxShortcut = "";
            }
            selected.Name = name.Text.Trim(); selected.Path = file; selected.Arguments = args.Text;
            selected.WorkingDirectory = folder.Text.Trim(); selected.ReadyPort = number;
            if (followPort != null) selected.FollowCompanionPort = followPort.IsChecked == true;
            selected.Enabled = enabled.IsChecked == true; selected.CloseWithSession = close.IsChecked == true;
            selected.ReuseExisting = !file.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase) && reuse.IsChecked == true;
        }
        private void StartTool()
        {
            ReadForm();
            RunMissionAction(selected, configuredArguments: true);
        }
    }
}
