using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace RampStart
{
    internal sealed class ControlLibraryWindow : StyledWindow
    {
        private readonly FlowDocumentScrollViewer reader = new FlowDocumentScrollViewer {
            Background = Brushes.WhiteSmoke, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, IsToolBarVisible = true };
        public ControlLibraryWindow()
        {
            Title = "Cockpit control library"; Width = 920; Height = 740;
            var dock = new DockPanel { Margin = new Thickness(18) }; Content = dock;
            var tools = new WrapPanel(); DockPanel.SetDock(tools, Dock.Top); dock.Children.Add(tools);
            foreach (var guide in new[] {
                new[] { "Pilot controls", "docs/pilot/Controls.md", "Controls" },
                new[] { "FoxVox", "docs/pilot/FoxVox.md", "FoxVox" },
                new[] { "Cockpit setup", "docs/COCKPIT.md", "Cockpit" }, new[] { "Controller profiles", "profiles/README.md", "Profiles" },
                new[] { "Simulator bindings", "profiles/simulator-input/README.md", "Bindings" }, new[] { "Customize with an agent", "AGENTS.md", "Agents" }
            })
                tools.Children.Add(Btn(guide[0], () => ShowGuide(guide[1],guide[2])));
            tools.Children.Add(Btn("Open profiles folder", () => {
                var folder = PackPath("profiles");
                if (!Directory.Exists(folder)) throw new DirectoryNotFoundException("Extract the complete RampStart ZIP to open the profiles folder.");
                Open(folder);
            }));
            var print = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
            DockPanel.SetDock(print, Dock.Top); dock.Children.Add(print);
            var sheets = new ComboBox { MinWidth = 180, Margin = new Thickness(0,0,8,6), DisplayMemberPath = "Name", SelectedValuePath = "Path" };
            sheets.ItemsSource = new[] {
                new { Name = "Falcon BMS · G13", Path = "g13/BMS.pdf" },
                new { Name = "DCS World · G13", Path = "g13/DCS.pdf" },
                new { Name = "War Thunder · G13", Path = "g13/WarThunder.pdf" },
                new { Name = "FoxVox audio setup", Path = "Radio-setup.pdf" }
            };
            sheets.SelectedIndex = 0;
            print.Children.Add(new Label { Content = "Included sheets", Target = sheets, Foreground = Brushes.White });
            print.Children.Add(sheets);
            print.Children.Add(Btn("Open PDF", () => {
                var path = PackPath("docs", "pilot", (string)sheets.SelectedValue);
                if (!File.Exists(path)) throw new FileNotFoundException("Extract the complete RampStart ZIP to open the included PDF.");
                Open(path);
            }));
            var local = new WrapPanel { Margin = new Thickness(0, 4, 0, 6) };
            DockPanel.SetDock(local, Dock.Top); dock.Children.Add(local);
            var items = new ComboBox { MinWidth = 180, MaxWidth = 360, Margin = new Thickness(0,0,8,6) };
            System.Windows.Automation.AutomationProperties.SetName(items,"Your local references");
            var open = Btn("Open reference", () => {
                string path = items.SelectedValue as string;
                if (!File.Exists(path)) throw new FileNotFoundException("This file has moved. Locate its new copy with Add files.");
                if (new[] { ".xml", ".tmj", ".tmm", ".md", ".txt" }.Contains(Path.GetExtension(path),StringComparer.OrdinalIgnoreCase)) {
                    var doc = new FlowDocument { FontFamily = new FontFamily("Consolas"), FontSize = 13, Foreground = Brushes.Black };
                    doc.Blocks.Add(new Paragraph(new Run(File.ReadAllText(path))));
                    reader.Document = doc;
                } else Open(path);
            });
            Button remove = null;
            remove = Btn("Remove link", () => Refresh(PilotReferences.Update(Launcher.DataDirectory,Array.Empty<string>(),items.SelectedValue as string),null));
            void Refresh(string[] entries,string selected) {
                items.ItemsSource = entries.Select(path => new { Name=Path.GetFileName(path), Path=path }).ToArray();
                items.DisplayMemberPath="Name"; items.SelectedValuePath="Path";
                if (selected != null) items.SelectedValue=selected;
                if (items.SelectedIndex < 0 && entries.Length > 0) items.SelectedIndex=0;
                open.IsEnabled=remove.IsEnabled=entries.Length>0;
            }
            items.SelectionChanged += (s,e) => items.ToolTip=items.SelectedValue;
            local.Children.Add(items); local.Children.Add(open);
            local.Children.Add(Btn("Add files…", () => {
                var picker=new Microsoft.Win32.OpenFileDialog { Filter=PilotReferences.Filter, Multiselect=true, Title="Add local pilot documents or device profiles" };
                if (picker.ShowDialog(this)==true) Refresh(PilotReferences.Update(Launcher.DataDirectory,picker.FileNames,null),picker.FileNames[0]);
            }));
            local.Children.Add(remove);
            Refresh(PilotReferences.Load(Launcher.DataDirectory),null);
            dock.Children.Add(reader); ShowGuide("docs/pilot/Controls.md","Controls");
        }

        private void ShowGuide(string relative, string resource)
        {
            var doc = new FlowDocument { FontFamily = FontFamily, FontSize = 15, PagePadding = new Thickness(18), Foreground = Brushes.Black };
            var path = PackPath(relative);
            using (var input = File.Exists(path) ? File.OpenRead(path)
                : typeof(ControlLibraryWindow).Assembly.GetManifestResourceStream("RampStart.Guide." + resource))
            {
                if (input == null) doc.Blocks.Add(new Paragraph(new Run("Extract the complete release ZIP to read this guide offline.")));
                else using (var lines = new StreamReader(input)) {
                    bool code = false;
                    string line;
                    while ((line = lines.ReadLine()) != null) {
                        if (line.StartsWith("```")) { code = !code; continue; }
                        if (line.Length == 0) continue;
                        var value = line.StartsWith("#") ? line.TrimStart('#',' ') : line;
                        var p = new Paragraph(new Run(value)) { Margin = new Thickness(0, 3, 0, 4) };
                        if (line.StartsWith("#")) { p.FontSize = line.StartsWith("##") ? 20 : 28; p.FontWeight = FontWeights.SemiBold; }
                        if (code) { p.FontFamily = new FontFamily("Consolas"); p.FontSize = 13; }
                        doc.Blocks.Add(p);
                    }
                }
            }
            var link = new Hyperlink(new Run("Read this guide on GitHub"));
            link.Click += (s,e) => Open("https://github.com/tpn/rampstart/blob/main/" + relative);
            doc.Blocks.Add(new Paragraph(link)); reader.Document = doc;
        }
    }
}
