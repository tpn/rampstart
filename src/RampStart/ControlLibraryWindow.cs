using System;
using System.IO;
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
                new[] { "Cockpit setup", "docs/COCKPIT.md" }, new[] { "Controller profiles", "profiles/README.md" },
                new[] { "Simulator bindings", "profiles/simulator-input/README.md" }, new[] { "Customize with an agent", "AGENTS.md" }
            })
                tools.Children.Add(Btn(guide[0], () => ShowGuide(guide[1])));
            tools.Children.Add(Btn("Open profiles folder", () => {
                var folder = PackPath("profiles");
                if (!Directory.Exists(folder)) throw new DirectoryNotFoundException("Extract the complete RampStart ZIP to open the profiles folder.");
                Open(folder);
            }));
            dock.Children.Add(reader); ShowGuide("docs/COCKPIT.md");
        }

        private void ShowGuide(string relative)
        {
            var doc = new FlowDocument { FontFamily = FontFamily, FontSize = 15, PagePadding = new Thickness(18), Foreground = Brushes.Black };
            var path = PackPath(relative);
            if (File.Exists(path))
            {
                bool code = false;
                foreach (var line in File.ReadLines(path))
                {
                    if (line.StartsWith("```")) { code = !code; continue; }
                    if (line.Length == 0) continue;
                    var value = line.StartsWith("#") ? line.TrimStart('#',' ') : line;
                    var p = new Paragraph(new Run(value)) { Margin = new Thickness(0, 3, 0, 4) };
                    if (line.StartsWith("#")) { p.FontSize = line.StartsWith("##") ? 20 : 28; p.FontWeight = FontWeights.SemiBold; }
                    if (code) { p.FontFamily = new FontFamily("Consolas"); p.FontSize = 13; }
                    doc.Blocks.Add(p);
                }
            }
            else doc.Blocks.Add(new Paragraph(new Run("Extract the complete release ZIP to read the guide offline.")));
            var link = new Hyperlink(new Run("Read this guide on GitHub"));
            link.Click += (s,e) => Open("https://github.com/tpn/rampstart/blob/main/" + relative);
            doc.Blocks.Add(new Paragraph(link)); reader.Document = doc;
        }
    }
}
