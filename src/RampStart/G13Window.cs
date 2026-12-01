using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Xml;
using System.Xml.Linq;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal sealed class G13Window : StyledWindow
    {
        private readonly ComboBox simulator = new ComboBox { ItemsSource = new[] { "BMS", "DCS", "WarThunder", "MSFS2024" }, MinWidth = 130 };
        private readonly ComboBox bank = new ComboBox { ItemsSource = new[] { "M1", "M2", "M3" }, MinWidth = 70 };
        private readonly StackPanel keys = new StackPanel();
        private readonly TextBlock source;
        private readonly Button print;
        private static readonly int[] RowSizes = { 7, 7, 5, 3, 7 };
        private readonly Dictionary<string,Dictionary<string,Dictionary<string,string[]>>> captions;
        public G13Window()
        {
            using (var stream = typeof(G13Window).Assembly.GetManifestResourceStream("RampStart.G13.Labels.json"))
            using (var reader = new StreamReader(stream))
                captions = new JavaScriptSerializer().Deserialize<Dictionary<string,Dictionary<string,Dictionary<string,string[]>>>>(reader.ReadToEnd());
            Title = "Logitech G13 layouts"; Width = 1180; Height = 790;
            var dock = new DockPanel { Margin = new Thickness(20) }; Content = dock;
            var header = new StackPanel(); DockPanel.SetDock(header, Dock.Top); dock.Children.Add(header);
            header.Children.Add(Txt("G13 layouts", 27));
            var row = new WrapPanel(); header.Children.Add(row);
            foreach (var c in new[] { simulator, bank }) { c.Margin = new Thickness(0, 0, 10, 6); row.Children.Add(c); }
            row.Children.Add(Btn("Choose profile…", () => {
                var picker = new Microsoft.Win32.OpenFileDialog { Filter = "Logitech profiles (*.xml)|*.xml" };
                if (picker.ShowDialog(this) != true) return;
                using (var input = File.OpenRead(picker.FileName)) Parse(input, bank.SelectedIndex + 1);
                var id = (string)simulator.SelectedItem; var r = Launcher.Load(id); r.LogitechProfile = picker.FileName; Launcher.Save(id, r); Display();
            }));
            row.Children.Add(Btn("Use included layout", () => {
                var id = (string)simulator.SelectedItem; var r = Launcher.Load(id); r.LogitechProfile = ""; Launcher.Save(id, r); Display();
            }));
            print = Btn("Printable sheets…", () => {
                string id = (string)simulator.SelectedItem;
                var folder = Directory.CreateDirectory(Path.Combine(Launcher.DataDirectory, "layouts"));
                var path = Path.Combine(folder.FullName, id + "-G13.html");
                File.WriteAllText(path, PrintableSheets(id, Launcher.Load(id).LogitechProfile), new UTF8Encoding(false));
                Open(path);
            });
            row.Children.Add(print);
            var zoom = new Slider { Minimum = 0.65, Maximum = 1.7, Value = 1, Width = 110, Margin = new Thickness(9, 0, 0, 0), ToolTip = "Layout zoom" };
            row.Children.Add(Txt("Zoom")); row.Children.Add(zoom);
            zoom.ValueChanged += (s,e) => keys.LayoutTransform = new ScaleTransform(zoom.Value, zoom.Value);
            source = Txt(""); header.Children.Add(source);
            dock.Children.Add(new ScrollViewer { Content = keys, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto });
            simulator.SelectedIndex = bank.SelectedIndex = 0;
            simulator.SelectionChanged += (s,e) => Display(); bank.SelectionChanged += (s,e) => Display(); Display();
        }
        private Dictionary<string,string[]> ReadBank(string id, string local, int mode, out Dictionary<string,string[]> labels)
        {
            labels = null;
            using (var input = string.IsNullOrWhiteSpace(local)
                ? typeof(G13Window).Assembly.GetManifestResourceStream("RampStart.G13." + id + ".xml") : File.OpenRead(local)) {
                if (input == null) throw new InvalidDataException("Choose a local G13 profile for this simulator.");
                var map = ParseBank(input, mode, out var signature);
                bool useCaptions = string.IsNullOrWhiteSpace(local);
                if (!useCaptions && captions.ContainsKey(id))
                    using (var original = typeof(G13Window).Assembly.GetManifestResourceStream("RampStart.G13." + id + ".xml")) {
                        ParseBank(original, mode, out var expected);
                        useCaptions = string.Equals(signature, expected, StringComparison.Ordinal);
                    }
                if (useCaptions && captions.TryGetValue(id,out var banks))
                    banks.TryGetValue(id == "WarThunder" ? "All" : "M" + mode,out labels);
                return map;
            }
        }
        internal string PrintableSheets(string id, string local)
        {
            var html = new StringBuilder();
            html.Append(@"<!doctype html><html lang=""en""><meta charset=""utf-8""><title>RampStart G13 layouts</title><style>
@page{size:landscape;margin:10mm}*{box-sizing:border-box}body{font:16px/1.25 'Segoe UI',sans-serif;color:#182e37;background:white;margin:0}
main{max-width:1120px;margin:auto;padding:8px}h1{font-size:30px;line-height:1.15;margin:0 0 15px;padding-bottom:9px;border-bottom:2px solid #345968}
.row{display:flex;justify-content:center;gap:5px;margin:5px 0}.row:last-child{margin-top:14px}
.key{width:13.7%;min-height:80px;padding:6px 8px;border:1px solid #8a9da5;border-radius:5px;overflow-wrap:anywhere}
.key b,.key small{display:block}.key small{font:600 13px Consolas,monospace;color:#3f626f;margin-bottom:4px}.key span{color:#344c56;font-size:13px}
section{margin:24px 0 36px}.help{margin:12px 0 22px}@media print{main{max-width:none;padding:0}section{margin:0;break-before:page}
section:first-of-type{break-before:auto}.help{display:none}.row{break-inside:avoid}}</style><main>
<p class=""help"">Use your browser’s Print command to print the three banks or save them as a PDF. Choose a page range to print one bank.</p>");
            for (int mode = 1; mode <= 3; mode++) {
                var map = ReadBank(id, local, mode, out var labels);
                string title = id == "WarThunder" ? "War Thunder" : id == "BMS" ? "Falcon BMS" : id == "DCS" ? "DCS World" : id;
                html.Append("<section><h1>").Append(WebUtility.HtmlEncode(title)).Append(" · Logitech G13 · M").Append(mode).Append("</h1>");
                int number = 1;
                foreach (int length in RowSizes) {
                    html.Append("<div class=\"row\">");
                    for (int i = 0; i < length; i++, number++) {
                        string key = "G" + number;
                        string[] caption = null;
                        labels?.TryGetValue(key, out caption);
                        map.TryGetValue(key, out var binding);
                        html.Append("<div class=\"key\"><small>").Append(key).Append("</small><b>")
                            .Append(WebUtility.HtmlEncode(caption?[0] ?? binding?[0] ?? "Unassigned")).Append("</b><span>")
                            .Append(WebUtility.HtmlEncode(caption?[1] ?? binding?[1] ?? "")).Append("</span></div>");
                    }
                    html.Append("</div>");
                }
                html.Append("</section>");
            }
            return html.Append("</main></html>").ToString();
        }

        internal static Dictionary<string,string[]> Parse(Stream stream, int mode) => ParseBank(stream,mode,out _);

        // The generated local XML may have different GUIDs or game associations.
        // Captions apply only to banks with the same macros, steps, bindings and Lua.
        private static XElement MacroContents(XElement element) => new XElement(element.Name,
            element.Attributes().Where(a => !a.IsNamespaceDeclaration &&
                (element.Name.LocalName != "macro" || (a.Name != "guid" && a.Name != "color" && a.Name != "hidden")))
                .OrderBy(a => a.Name.ToString(),StringComparer.Ordinal),
            element.Nodes().Select(node => node is XElement child ? MacroContents(child) : node));

        private static Dictionary<string,string[]> ParseBank(Stream stream, int mode, out string signature)
        {
            using (var reader = XmlReader.Create(stream, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 16000000 }))
            {
                XNamespace ns = "http://www.logitech.com/Cassandra/2010.7/Profile";
                var profile = XDocument.Load(reader).Root?.Element(ns + "profile") ?? throw new InvalidDataException("Choose an LGS profile export.");
                var macros = (profile.Element(ns + "macros")?.Elements(ns + "macro") ?? Enumerable.Empty<XElement>())
                    .ToDictionary(m => (string)m.Attribute("guid"), StringComparer.OrdinalIgnoreCase);
                var map = new Dictionary<string,string[]>();
                var assignments = new List<XElement>();
                foreach (var a in profile.Elements(ns+"assignments").Where(g => ((string)g.Attribute("devicecategory") ?? "").Contains("LeftHandedController"))
                    .Elements(ns+"assignment").Where(e => (string)e.Attribute("shiftstate") == mode.ToString()))
                {
                    var key = (string)a.Attribute("contextid");
                    if (key == null || !macros.TryGetValue((string)a.Attribute("macroguid") ?? "",out var macro)) continue;
                    assignments.Add(new XElement("slot",new XAttribute("key",key), (string)macro.Attribute("name") ?? ""));
                    var title = Regex.Replace((string)macro.Attribute("name") ?? "", @"^M[123]\s+G\d+:\s*", "");
                    var strokes = macro.Descendants().Where(e => e.Name.LocalName == "key" && (string)e.Attribute("direction") != "up")
                        .Select(e => (string)e.Attribute("value")).Where(k => k != null);
                    map[key] = new[] { title, string.Join(" · ", strokes) };
                }
                signature = new XElement("bank",
                    macros.Values.Select(MacroContents).OrderBy(m => (string)m.Attribute("name"),StringComparer.Ordinal),
                    assignments.OrderBy(a => (string)a.Attribute("key"),StringComparer.Ordinal),
                    new XElement("script",(string)profile.Element(ns+"script"))).ToString(SaveOptions.DisableFormatting);
                return map;
            }
        }
        private void Display()
        {
            keys.Children.Clear();
            print.IsEnabled = false;
            try
            {
                var id = (string)simulator.SelectedItem;
                var local = Launcher.Load(id).LogitechProfile;
                var map = ReadBank(id, local, bank.SelectedIndex + 1, out var labels);
                source.Text = string.IsNullOrWhiteSpace(local) ? "Included cockpit profile" : Path.GetFileName(local);
                int number = 1;
                foreach (int count in RowSizes)
                {
                    var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
                    keys.Children.Add(row);
                    for (int i = 0; i < count; i++, number++)
                    {
                        var key = "G" + number; map.TryGetValue(key, out var binding);
                        var cell = new StackPanel();
                        cell.Children.Add(Txt(key, 12));
                        string[] label = null;
                        labels?.TryGetValue(key, out label);
                        var action = Txt(label?[0] ?? binding?[0] ?? "Unassigned", 16);
                        action.Foreground = Brushes.White; action.FontWeight = FontWeights.SemiBold; cell.Children.Add(action);
                        var stroke = Txt(label?[1] ?? binding?[1] ?? "", 12);
                        stroke.MaxHeight = 36; cell.ToolTip = binding == null ? "Unassigned" : string.Join("\n", binding); cell.Children.Add(stroke);
                        row.Children.Add(new Border { Child = cell, Width = 142, MinHeight = 85, Padding = new Thickness(8),
                            CornerRadius = new CornerRadius(5), Background = new SolidColorBrush(Color.FromRgb(26, 48, 61)), Margin = new Thickness(3) });
                    }
                }
                print.IsEnabled = true;
            } catch (Exception ex) { source.Text = ex.Message; }
        }
    }
}
