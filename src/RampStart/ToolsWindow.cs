using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace RampStart
{
    internal sealed partial class ToolsWindow : StyledWindow
    {
        private readonly string id;
        private readonly Route route;
        private readonly List<Companion> tools;
        private readonly ListBox choices = new ListBox { MinWidth = 165, Margin = new Thickness(0, 0, 14, 0) };
        private readonly StackPanel editor = new StackPanel();
        private readonly TextBlock status;
        private TextBox name, path, args, folder, port;
        private CheckBox enabled, reuse, close, followPort;
        private Companion selected;
        private TabControl tabs;

        internal ToolsWindow(string simulator, string title)
        {
            id = simulator; route = Launcher.Load(id);
            tools = new List<Companion>(route.Companions ?? Array.Empty<Companion>());
            if (tools.Count == 0 && id == "BMS") tools.AddRange(BmsToolCatalog.Detect(route));
            Title = title + " · startup tools"; Width = id == "BMS" ? 1080 : 850; Height = 750; MinWidth = 590; MinHeight = 480;
            var shell = new DockPanel { Margin = new Thickness(22) }; Content = shell;
            var heading = Txt(id == "BMS" ? "Falcon BMS tools" : title + " startup tools", 28);
            DockPanel.SetDock(heading, Dock.Top); shell.Children.Add(heading);
            status = Txt(id == "BMS" ? "Select a tool to use now, or edit its startup settings." : "The startup sequence runs from top to bottom. Save each tool after editing.");
            DockPanel.SetDock(status, Dock.Bottom); shell.Children.Add(status);
            var sequence = new DockPanel { Margin = new Thickness(8), Background = Surface };
            if (id == "BMS")
            {
                tabs = new TabControl(); shell.Children.Add(tabs);
                tabs.Items.Add(new TabItem { Header = "Mission dashboard", Content = CreateDashboard() });
                tabs.Items.Add(new TabItem { Header = "Startup tools & order", Content = sequence });
            }
            else shell.Children.Add(sequence);
            var nav = new DockPanel();
            var commands = new WrapPanel { MaxWidth = 240 };
            commands.Children.Add(Btn("Add", () => { tools.Add(new Companion { Name = "New tool", Enabled = false }); Refresh(tools.Count - 1); }));
            commands.Children.Add(Btn("Remove", () => { if (selected == null) return; int index = tools.IndexOf(selected); tools.RemoveAt(index); Persist(); Refresh(Math.Min(index, tools.Count - 1)); }));
            commands.Children.Add(Btn("Move up", () => Move(-1)));
            commands.Children.Add(Btn("Move down", () => Move(1)));
            DockPanel.SetDock(commands, Dock.Bottom); nav.Children.Add(commands);
            choices.SelectionChanged += (s, e) => ShowTool(); nav.Children.Add(choices);
            DockPanel.SetDock(nav, Dock.Left); sequence.Children.Add(nav);
            sequence.Children.Add(new ScrollViewer { Content = editor, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            Refresh(0);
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
        }
        private void Refresh(int index)
        {
            choices.ItemsSource = tools.Select(t => (t.Enabled ? "✓  " : "") + t.Name).ToArray();
            choices.SelectedIndex = tools.Count == 0 ? -1 : Math.Max(0, index);
            ShowTool();
            if (tabs != null) RefreshDashboard();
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
            if (selected == null) { editor.Children.Add(Txt("Add the first tool to this route.")); return; }
            editor.Children.Add(Txt(selected.Name, 23));
            string state = File.Exists(selected.Path) ? "Installed" : "Choose the installed application or local script.";
            using (var process = BmsToolCatalog.FindRunning(selected.Path))
                if (process != null) state = "Running";
            editor.Children.Add(Txt(state));
            name = Field(editor, "Display name", selected.Name);
            path = Field(editor, "Application or PowerShell script", selected.Path, "Applications and scripts|*.exe;*.ps1");
            args = Field(editor, "Arguments", selected.Arguments);
            folder = Field(editor, "Working directory (optional)", selected.WorkingDirectory, "Folder");
            followPort = selected.BmsRole == "Companion" ? Flag("Follow the HTTP port in BMS Companion’s bridge settings", selected.FollowCompanionPort) : null;
            port = Field(editor, followPort == null ? "Wait for local TCP port (0 to skip)" : "HTTP port (also used when bridge settings are unavailable)", selected.ReadyPort.ToString());
            enabled = Flag("Start with the simulator", selected.Enabled);
            reuse = Flag("Reuse this executable if already running", selected.ReuseExisting);
            close = Flag("Close the session-owned instance after flight", selected.CloseWithSession);
            var actions = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) }; editor.Children.Add(actions);
            actions.Children.Add(Btn("Save tool", () => { int index = choices.SelectedIndex; ReadForm(); Persist(); Refresh(index); status.Text = "Saved " + selected.Name; }));
            actions.Children.Add(Btn("Start tool now", StartTool));
            actions.Children.Add(Btn("Open folder", () => Open(Path.GetDirectoryName(path.Text))));
            if (selected.BmsRole == "FoxVox")
            {
                actions.Children.Add(Btn("Select radio shortcut…", ChooseFoxShortcut));
                actions.Children.Add(Btn("Select .fvx profile…", () => {
                    var picker = new OpenFileDialog { Title = "Select the installed radio profile", Filter = "FoxVox profiles|*.fvx" };
                    if (picker.ShowDialog(this) == true) args.Text = "\"" + picker.FileName + "\"";
                }));
                if (!string.IsNullOrEmpty(selected.FoxVoxShortcut)) editor.Children.Add(Txt("Radio shortcut: " + selected.FoxVoxShortcut));
            }
            if (selected.BmsRole == "Control") editor.Children.Add(Txt("The server must own its UDP sockets on ports 9020 and 9022."));
            if (selected.BmsRole == "Companion" || selected.BmsRole == "Briefing") editor.Children.Add(Txt("RampStart waits for the web server to return HTTP 200 on its local port."));
            // Existing v0.2.0 named dashboard presets can still be used before assigning a BMS role.
            if (id == "BMS" && (selected.Name == "BMS Companion" || selected.Name == "HTML Briefing" ||
                selected.BmsRole == "Companion" || selected.BmsRole == "Briefing"))
                actions.Children.Add(Btn("Open local dashboard", () => { ReadForm(); RunMissionAction(selected, true); }));
        }

        private void ChooseFoxShortcut()
        {
            var picker = new OpenFileDialog { Title = "Select the FoxVox radio shortcut", Filter = "Windows shortcut|*.lnk", DereferenceLinks = false };
            if (picker.ShowDialog(this) != true) return;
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
            RunMissionAction(selected);
        }
    }
}
