using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace RampStart
{
    internal sealed class ToolsWindow : StyledWindow
    {
        private readonly string id;
        private readonly Route route;
        private readonly List<Companion> tools;
        private readonly ListBox choices = new ListBox { MinWidth = 165, Margin = new Thickness(0, 0, 14, 0) };
        private readonly StackPanel editor = new StackPanel();
        private readonly TextBlock status;
        private TextBox name, path, args, folder, port;
        private CheckBox enabled, reuse, close;
        private Companion selected;

        internal ToolsWindow(string simulator, string title)
        {
            id = simulator; route = Launcher.Load(id);
            tools = new List<Companion>(route.Companions ?? Array.Empty<Companion>());
            if (tools.Count == 0 && id == "BMS") tools.AddRange(FalconTools());
            Title = title + " · startup tools"; Width = 850; Height = 750; MinWidth = 590; MinHeight = 480;
            var shell = new DockPanel { Margin = new Thickness(22) }; Content = shell;
            var heading = Txt(id == "BMS" ? "Falcon BMS tools" : title + " startup tools", 28);
            DockPanel.SetDock(heading, Dock.Top); shell.Children.Add(heading);
            status = Txt("The startup sequence runs from top to bottom. Save each tool after editing.");
            DockPanel.SetDock(status, Dock.Bottom); shell.Children.Add(status);
            var nav = new DockPanel();
            var commands = new WrapPanel { MaxWidth = 240 };
            commands.Children.Add(Btn("Add", () => { tools.Add(new Companion { Name = "New tool", Enabled = false }); Refresh(tools.Count - 1); }));
            commands.Children.Add(Btn("Remove", () => { if (selected == null) return; int index = tools.IndexOf(selected); tools.RemoveAt(index); Persist(); Refresh(Math.Min(index, tools.Count - 1)); }));
            commands.Children.Add(Btn("Move up", () => Move(-1)));
            commands.Children.Add(Btn("Move down", () => Move(1)));
            DockPanel.SetDock(commands, Dock.Bottom); nav.Children.Add(commands);
            choices.SelectionChanged += (s, e) => ShowTool(); nav.Children.Add(choices);
            DockPanel.SetDock(nav, Dock.Left); shell.Children.Add(nav);
            shell.Children.Add(new ScrollViewer { Content = editor, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            Refresh(0);
        }

        private static IEnumerable<Companion> FalconTools()
        {
            yield return Preset("BMS Companion", "--tray", port: 47474);
            yield return Preset("EZBoards", "-Watch", reuse: false, close: true);
            yield return Preset("TrackIR");
            yield return Preset("BMS Control", close: true);
            yield return Preset("FoxVox");
            yield return Preset("BMS2Target", close: true);
            yield return Preset("BMS Cards");
            yield return Preset("Tactical Vector");
            yield return Preset("AeroGraph");
            yield return Preset("HTML Briefing", "--no-browser", port: 8000);
        }

        private static Companion Preset(string label, string arguments = "", int port = 0, bool reuse = true, bool close = false)
            => new Companion { Name = label, Arguments = arguments, ReadyPort = port, ReuseExisting = reuse, CloseWithSession = close, Enabled = false };

        private void Move(int offset)
        {
            int current = choices.SelectedIndex, next = current + offset;
            if (current < 0 || next < 0 || next >= tools.Count) return;
            ReadForm(); var item = tools[current]; tools.RemoveAt(current); tools.Insert(next, item); Persist(); Refresh(next);
        }
        private void Persist() { route.Companions = tools.ToArray(); Launcher.Save(id, route); }
        private void Refresh(int index)
        {
            choices.ItemsSource = tools.Select(t => (t.Enabled ? "✓  " : "") + t.Name).ToArray();
            choices.SelectedIndex = tools.Count == 0 ? -1 : Math.Max(0, index);
            ShowTool();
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
            if (File.Exists(selected.Path) && FindRunning(selected.Path)) state = "Running";
            editor.Children.Add(Txt(state));
            name = Field(editor, "Display name", selected.Name);
            path = Field(editor, "Application or PowerShell script", selected.Path, "Applications and scripts|*.exe;*.ps1");
            args = Field(editor, "Arguments", selected.Arguments);
            folder = Field(editor, "Working directory (optional)", selected.WorkingDirectory, "Folder");
            port = Field(editor, "Wait for local TCP port (0 to skip)", selected.ReadyPort.ToString());
            enabled = Flag("Start with the simulator", selected.Enabled);
            reuse = Flag("Reuse this executable if already running", selected.ReuseExisting);
            close = Flag("Close the session-owned instance after flight", selected.CloseWithSession);
            var actions = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) }; editor.Children.Add(actions);
            actions.Children.Add(Btn("Save tool", () => { int index = choices.SelectedIndex; ReadForm(); Persist(); Refresh(index); status.Text = "Saved " + selected.Name; }));
            actions.Children.Add(Btn("Start tool now", StartTool));
            actions.Children.Add(Btn("Open folder", () => Open(Path.GetDirectoryName(path.Text))));
            if (selected.Name == "BMS Companion" || selected.Name == "HTML Briefing")
                actions.Children.Add(Btn("Open local dashboard", () => { ReadForm(); if (selected.ReadyPort == 0) throw new InvalidOperationException("Set the local dashboard port."); Open("http://127.0.0.1:" + selected.ReadyPort + "/"); }));
            if (selected.Name == "BMS Companion")
                actions.Children.Add(Btn("Copy tablet address", () => {
                    ReadForm();
                    if (selected.ReadyPort == 0) throw new InvalidOperationException("Set the Companion port.");
                    var ip = System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()
                        .Where(n => n.OperationalStatus == System.Net.NetworkInformation.OperationalStatus.Up)
                        .Select(n => n.GetIPProperties()).Where(n => n.GatewayAddresses.Count > 0)
                        .SelectMany(n => n.UnicastAddresses).Select(n => n.Address)
                        .FirstOrDefault(a => a.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork && !System.Net.IPAddress.IsLoopback(a));
                    if (ip == null) throw new InvalidOperationException("No active LAN address found.");
                    Clipboard.SetText("http://" + ip + ":" + selected.ReadyPort + "/?route=mission"); status.Text = "Tablet address copied.";
                }));
        }
        private void ReadForm()
        {
            if (!int.TryParse(port.Text, out int number) || number < 0 || number > 65535) throw new InvalidDataException("Use a port from 0 to 65535.");
            if (string.IsNullOrWhiteSpace(name.Text)) throw new InvalidDataException("Enter a tool name.");
            string file = path.Text.Trim();
            if (enabled.IsChecked == true && !File.Exists(file)) throw new FileNotFoundException("Choose the installed file before enabling startup.", file);
            if (file.Length > 0 && !(file.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || file.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase)))
                throw new InvalidDataException("Choose an executable or PowerShell script.");
            selected.Name = name.Text.Trim(); selected.Path = file; selected.Arguments = args.Text;
            selected.WorkingDirectory = folder.Text.Trim(); selected.ReadyPort = number;
            selected.Enabled = enabled.IsChecked == true; selected.CloseWithSession = close.IsChecked == true;
            selected.ReuseExisting = !file.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase) && reuse.IsChecked == true;
        }
        private static bool FindRunning(string file)
        {
            foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(file)))
                using (process) { try { if (string.Equals(process.MainModule.FileName, file, StringComparison.OrdinalIgnoreCase)) return true; } catch (System.ComponentModel.Win32Exception) { } catch (InvalidOperationException) { } }
            return false;
        }
        private void StartTool()
        {
            ReadForm();
            if (!File.Exists(selected.Path)) throw new FileNotFoundException("Locate the tool first.", selected.Path);
            if (selected.ReuseExisting && FindRunning(selected.Path)) { status.Text = selected.Name + " is already running."; return; }
            var start = new ProcessStartInfo(selected.Path, selected.Arguments) { UseShellExecute = true,
                WorkingDirectory = string.IsNullOrWhiteSpace(selected.WorkingDirectory) ? Path.GetDirectoryName(selected.Path) : selected.WorkingDirectory };
            if (selected.Path.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase))
            {
                start.FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
                start.Arguments = "-NoProfile -File \"" + selected.Path + "\" " + selected.Arguments;
                start.UseShellExecute = false;
                start.EnvironmentVariables.Remove("PSModulePath");
            }
            using (Process.Start(start)) { }
            status.Text = "Started " + selected.Name + " manually.";
        }
    }
}
