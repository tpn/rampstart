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
        private readonly DockPanel readingPage = new DockPanel { Visibility = Visibility.Collapsed };
        private readonly ScrollViewer homeScroll;
        private readonly FlowDocumentScrollViewer reader = new FlowDocumentScrollViewer {
            Background = Brushes.WhiteSmoke, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, IsToolBarVisible = true };
        public ControlLibraryWindow()
        {
            Title = "Control library · RampStart"; Width = 760; Height = 650;
            var pages = new Grid { Margin = new Thickness(30) }; Content = pages;
            var home = new StackPanel();
            homeScroll = new ScrollViewer { Content = home, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            pages.Children.Add(homeScroll); pages.Children.Add(readingPage);
            var back = Btn("‹  Reference library", () => { homeScroll.Visibility = Visibility.Visible; readingPage.Visibility = Visibility.Collapsed; });
            back.HorizontalAlignment = HorizontalAlignment.Left;
            DockPanel.SetDock(back,Dock.Top); readingPage.Children.Add(back); readingPage.Children.Add(reader);
            home.Children.Add(Txt("Your cockpit reference library",28));
            home.Children.Add(Txt("Open the keypad layouts, simulator controls, and setup notes for your cockpit."));
            home.Children.Add(Btn("G13 — large button layouts", () => new G13Window { Owner = this }.Show()));
            void Guide(string title, string legacy, string section, Action fallback = null) {
                home.Children.Add(Btn(title, () => {
                    var local = PilotReferences.Load(Launcher.DataDirectory).LastOrDefault(file =>
                        Path.GetFileName(file).Equals(legacy, StringComparison.OrdinalIgnoreCase) && File.Exists(file));
                    if (local != null) OpenLocal(local);
                    else if (fallback != null) fallback();
                    else ReadSection("docs/pilot/Controls.md", "Controls", section);
                }));
            }
            Guide("G13 — complete BMS / DCS mapping", "g13-reference.html", null, () => {
                var layout = new G13Window();
                try { ShowDocument(layout.CompareLayouts()); } finally { layout.Close(); }
            });
            Guide("DCS F-16 — controls and launch guide", "dcs-f16-controls.txt", "F-16C");
            Guide("DCS F/A-18 & F-14 — pilot controls", "dcs-naval-controls.html", "Hornet and Tomcat");
            Guide("War Thunder — full HOTAS guide", "war-thunder-controls.html", "War Thunder");
            Guide("BMS — simulator upgrade notes", "bms-4.38.2-upgrade-20261116.html", "BMS upgrade checks");
            Guide("BMS — speedbrake and feedback", "bms-feedback.txt", "BMS speedbrake and feedback");
            Guide("What is supported / known gaps", "support-matrix.html", "Hardware and simulator support");
            home.Children.Add(Btn("Open RampStart on GitHub", () => Open("https://github.com/tpn/rampstart")));
            var dock = new StackPanel { Margin = new Thickness(0,10,0,0) };
            home.Children.Add(new Expander { Header = "Setup guides, print sheets and personal references", Foreground = Foreground, Content = dock });
            var tools = new WrapPanel(); DockPanel.SetDock(tools, Dock.Top); dock.Children.Add(tools);
            foreach (var guide in new[] {
                new[] { "Pilot controls", "docs/pilot/Controls.md", "Controls" },
                new[] { "BMS tools", "docs/pilot/BMS-Tools.md", "BmsTools" },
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
            var open = Btn("Open reference", () => OpenLocal(items.SelectedValue as string));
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
        }

        private void OpenLocal(string path)
        {
            if (!File.Exists(path)) throw new FileNotFoundException("This file has moved. Locate its new copy with Add files.");
            if (new[] { ".xml", ".tmj", ".tmm", ".md", ".txt" }.Contains(Path.GetExtension(path),StringComparer.OrdinalIgnoreCase)) {
                var doc = new FlowDocument { FontFamily = new FontFamily("Consolas"), FontSize = 13, Foreground = Brushes.Black };
                doc.Blocks.Add(new Paragraph(new Run(File.ReadAllText(path)))); ShowDocument(doc);
            } else Open(path);
        }
        private void ShowDocument(FlowDocument document)
        {
            reader.Document = document; homeScroll.Visibility = Visibility.Collapsed; readingPage.Visibility = Visibility.Visible;
        }
        internal void ShowGuide(string relative, string resource) => ReadSection(relative, resource, null);
        private void ReadSection(string relative, string resource, string section)
        {
            var doc = new FlowDocument { FontFamily = FontFamily, FontSize = 15, PagePadding = new Thickness(18), Foreground = Brushes.Black };
            var path = PackPath(relative);
            using (var input = File.Exists(path) ? File.OpenRead(path)
                : typeof(ControlLibraryWindow).Assembly.GetManifestResourceStream("RampStart.Guide." + resource))
            {
                if (input == null) doc.Blocks.Add(new Paragraph(new Run("Extract the complete release ZIP to read this guide offline.")));
                else using (var lines = new StreamReader(input)) {
                    bool code = false, visible = section == null;
                    int level = 0;
                    string line;
                    while ((line = lines.ReadLine()) != null) {
                        if (line.Length == 0) continue;
                        if (!code && line.StartsWith("#")) {
                            int heading = line.Length - line.TrimStart('#').Length;
                            if (visible && level > 0 && heading <= level) break;
                            if (line.TrimStart('#',' ') == section) { visible = true; level = heading; }
                        }
                        if (line.StartsWith("```")) { code = !code; continue; }
                        if (!visible) continue;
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
            doc.Blocks.Add(new Paragraph(link)); ShowDocument(doc);
        }
    }
}
