using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using System.Windows.Documents;
using System.Windows.Media;
using System.Xml;
using System.Xml.Linq;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal sealed class G13Window : StyledWindow
    {
        private string simulator = "BMS";
        private int bank = 1;
        private readonly StackPanel keys = new StackPanel { Width = 1030, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top };
        private readonly TextBlock source;
        private readonly MenuItem print;
        private static readonly int[] RowSizes = { 7, 7, 5, 3 };
        private readonly Dictionary<string,Dictionary<string,Dictionary<string,string[]>>> captions;
        public G13Window()
        {
            using (var stream = typeof(G13Window).Assembly.GetManifestResourceStream("RampStart.G13.Labels.json"))
            using (var reader = new StreamReader(stream))
                captions = new JavaScriptSerializer().Deserialize<Dictionary<string,Dictionary<string,Dictionary<string,string[]>>>>(reader.ReadToEnd());
            Title = "G13 layouts · RampStart"; Width = 1180; Height = 900; MinWidth = 750; MinHeight = 600;
            var dock = new DockPanel { Margin = new Thickness(24) }; Content = dock;
            var header = new StackPanel(); DockPanel.SetDock(header, Dock.Top); dock.Children.Add(header);
            header.Children.Add(Txt("Every key. At a glance.", 28));
            var row = new WrapPanel(); header.Children.Add(row);
            foreach (string id in new[] { "BMS", "DCS", "WarThunder" })
                row.Children.Add(Btn(id == "WarThunder" ? "War Thunder" : id, () => { simulator = id; Display(); }));
            foreach (int mode in new[] { 1, 2, 3 })
                row.Children.Add(Btn("M" + mode, () => { bank = mode; Display(); }));
            var menu = new ContextMenu();
            var options = Btn("Profile & print ▾", () => { menu.IsOpen = true; });
            options.ContextMenu = menu; menu.PlacementTarget = options; menu.Placement = PlacementMode.Bottom;
            row.Children.Add(options);
            MenuItem Command(string label, Action action) {
                var item = new MenuItem { Header = label };
                item.Click += (s,e) => { try { action(); } catch (Exception ex) { MessageBox.Show(this, ex.Message, Title); } };
                menu.Items.Add(item); return item;
            }
            Command("MSFS 2024 layout", () => { simulator = "MSFS2024"; Display(); });
            Command("Choose local profile…", () => {
                var picker = new Microsoft.Win32.OpenFileDialog { Filter = "Logitech profiles (*.xml)|*.xml" };
                if (picker.ShowDialog(this) != true) return;
                using (var input = File.OpenRead(picker.FileName)) Parse(input, bank);
                var r = Launcher.Load(simulator); r.LogitechProfile = picker.FileName; Launcher.Save(simulator, r); Display();
            });
            Command("Clear local profile selection", () => {
                var r = Launcher.Load(simulator); r.LogitechProfile = ""; Launcher.Save(simulator, r); Display();
            });
            print = Command("Printable sheets…", () => {
                var folder = Directory.CreateDirectory(Path.Combine(Launcher.DataDirectory, "layouts"));
                var path = Path.Combine(folder.FullName, simulator + "-G13.html");
                File.WriteAllText(path, PrintableSheets(simulator, Launcher.Load(simulator).LogitechProfile), new UTF8Encoding(false));
                Open(path);
            });
            source = Txt(""); header.Children.Add(source);
            var zoomRow = new StackPanel { Orientation = Orientation.Horizontal };
            var zoom = new Slider { Minimum = 60, Maximum = 200, Value = 100, Width = 200, Margin = new Thickness(12,0,0,12) };
            AutomationProperties.SetName(zoom,"Layout zoom");
            zoomRow.Children.Add(Txt("Zoom")); zoomRow.Children.Add(zoom); header.Children.Add(zoomRow);
            zoom.ValueChanged += (s,e) => keys.LayoutTransform = new ScaleTransform(zoom.Value / 100, zoom.Value / 100);
            dock.Children.Add(new ScrollViewer { Content = keys, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto });
            Display();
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
.row{display:flex;justify-content:center;gap:5px;margin:4px 0}.row>.key{width:13.7%}
.key{min-height:50px;padding:3px 6px;border:1px solid #8a9da5;border-radius:5px;overflow-wrap:anywhere}
.thumb{display:grid;grid-template-columns:repeat(4,1fr);gap:3px;max-width:70%;margin-left:auto}
.thumb .key{height:100%}.thumb em{font:12px 'Segoe UI',sans-serif;float:right}h2{font-size:14px;margin:8px 0 2px}
.key b,.key small{display:block}.key small{font:600 13px Consolas,monospace;color:#3f626f;margin-bottom:4px}.key span{color:#344c56;font-size:13px}
section{margin:24px 0 36px}.help{margin:12px 0 22px}@media print{main{max-width:none;padding:0}section{margin:0;break-before:page}
section:first-of-type{break-before:auto}.help{display:none}.row{break-inside:avoid}
body{font-size:14px;line-height:1.15}h1{font-size:23px;margin-bottom:7px;padding-bottom:4px}
.key{min-height:45px}.key small{font-size:11px;margin-bottom:2px}.key span{font-size:12px}
.thumb{max-width:78%}.thumb .key{height:auto}.thumb em{font-size:10px}}</style><main>
<p class=""help"">Use your browser’s Print command to print the three banks or save them as a PDF. Choose a page range to print one bank.</p>");
            for (int mode = 1; mode <= 3; mode++) {
                var map = ReadBank(id, local, mode, out var labels);
                string title = id == "WarThunder" ? "War Thunder" : id == "BMS" ? "Falcon BMS" : id == "DCS" ? "DCS World" : id;
                html.Append("<section><h1>").Append(WebUtility.HtmlEncode(title)).Append(" · Logitech G13 · M").Append(mode).Append("</h1>");
                void WriteKey(int number, string position = null) {
                    string key = "G" + number;
                    string[] caption = null;
                    labels?.TryGetValue(key, out caption);
                    map.TryGetValue(key, out var binding);
                    html.Append("<div class=\"key\">");
                    if (position != null) html.Append("<em>").Append(WebUtility.HtmlEncode(position)).Append("</em>");
                    html.Append("<small>").Append(key).Append("</small><b>")
                        .Append(WebUtility.HtmlEncode(caption?[0] ?? binding?[0] ?? "Unassigned")).Append("</b><span>")
                        .Append(WebUtility.HtmlEncode(caption?[1] ?? binding?[1] ?? "")).Append("</span></div>");
                }
                int number = 1;
                foreach (int length in RowSizes) {
                    html.Append("<div class=\"row\">");
                    for (int i = 0; i < length; i++, number++) WriteKey(number);
                    html.Append("</div>");
                }
                html.Append("<h2>Thumb controls</h2><div class=\"thumb\">");
                foreach (var part in G13Sheet.Thumb) {
                    html.Append("<div style=\"grid-area:").Append(part.Row + 1).Append('/').Append(part.Column + 1).Append("\">");
                    WriteKey(part.Key, part.Position); html.Append("</div>");
                }
                html.Append("</div></section>");
            }
            return html.Append("</main></html>").ToString();
        }

        internal FlowDocument CompareLayouts()
        {
            var document = new FlowDocument { FontFamily = FontFamily, FontSize = 14, Foreground = Brushes.Black, PagePadding = new Thickness(18) };
            document.Blocks.Add(new Paragraph(new Run("G13 assignments · Falcon BMS and DCS")) { FontSize = 24 });
            var bms = Launcher.Load("BMS").LogitechProfile;
            var dcs = Launcher.Load("DCS").LogitechProfile;
            for (int mode = 1; mode <= 3; mode++) {
                document.Blocks.Add(new Paragraph(new Bold(new Run("M" + mode))) { FontSize = 18 });
                var table = new Table { CellSpacing = 4 };
                table.Columns.Add(new TableColumn { Width = new GridLength(43) });
                table.Columns.Add(new TableColumn()); table.Columns.Add(new TableColumn());
                var rows = new TableRowGroup(); table.RowGroups.Add(rows);
                var bm = ReadBank("BMS", bms, mode, out var bl);
                var dm = ReadBank("DCS", dcs, mode, out var dl);
                void Row(string key, string left, string right) {
                    var row = new TableRow();
                    foreach (var value in new[] {key,left,right})
                        row.Cells.Add(new TableCell(new Paragraph(new Run(value)) { Margin = new Thickness(2) }));
                    rows.Rows.Add(row);
                }
                string Label(string key, Dictionary<string,string[]> map, Dictionary<string,string[]> labels) {
                    if (labels != null && labels.TryGetValue(key,out var label)) return string.Join(" · ",label.Take(2).Where(s => s.Length != 0));
                    return map.TryGetValue(key,out var value) ? string.Join(" · ",value.Where(s => s.Length != 0)) : "Unassigned";
                }
                Row("Key", "Falcon BMS", "DCS");
                for (int n = 1; n <= 29; n++) {
                    string key = "G" + n; Row(key, Label(key,bm,bl), Label(key,dm,dl));
                }
                document.Blocks.Add(table);
            }
            return document;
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
                    .Elements(ns+"assignment").Where(e => (string)e.Attribute("shiftstate") == mode.ToString() && (string)e.Attribute("backup") != "true"))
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
                string local = Launcher.Load(simulator).LogitechProfile;
                var map = ReadBank(simulator, local, bank, out var labels);
                bool sameBanks = simulator == "WarThunder" && labels != null;
                if (sameBanks && !string.IsNullOrWhiteSpace(local)) {
                    foreach (int other in new[] { 1, 2, 3 }.Where(n => n != bank)) {
                        ReadBank(simulator, local, other, out var otherLabels);
                        if (otherLabels == null) { sameBanks = false; break; }
                    }
                }
                string mode = sameBanks ? "M1 · M2 · M3" : "M" + bank;
                source.Text = (simulator == "WarThunder" ? "War Thunder" : simulator) + "  /  " + mode + "  — scroll or zoom to inspect the complete layout";
                source.ToolTip = string.IsNullOrWhiteSpace(local) ? "Included cockpit profile" : local;
                keys.Children.Add(G13Sheet.Draw(simulator, bank, mode, map, labels));
                print.IsEnabled = true;
            } catch (Exception ex) { source.Text = ex.Message; }
        }
    }
}
