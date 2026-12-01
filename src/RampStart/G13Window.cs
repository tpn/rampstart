using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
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
            var zoom = new Slider { Minimum = 0.65, Maximum = 1.7, Value = 1, Width = 110, Margin = new Thickness(9, 0, 0, 0), ToolTip = "Layout zoom" };
            row.Children.Add(Txt("Zoom")); row.Children.Add(zoom);
            zoom.ValueChanged += (s,e) => keys.LayoutTransform = new ScaleTransform(zoom.Value, zoom.Value);
            source = Txt(""); header.Children.Add(source);
            dock.Children.Add(new ScrollViewer { Content = keys, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto });
            simulator.SelectedIndex = bank.SelectedIndex = 0;
            simulator.SelectionChanged += (s,e) => Display(); bank.SelectionChanged += (s,e) => Display(); Display();
        }

        internal static Dictionary<string,string[]> Parse(Stream stream, int mode)
        {
            using (var reader = XmlReader.Create(stream, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 16000000 }))
            {
                XNamespace ns = "http://www.logitech.com/Cassandra/2010.7/Profile";
                var profile = XDocument.Load(reader).Root?.Element(ns + "profile") ?? throw new InvalidDataException("Choose an LGS profile export.");
                var macros = (profile.Element(ns + "macros")?.Elements(ns + "macro") ?? Enumerable.Empty<XElement>())
                    .ToDictionary(m => (string)m.Attribute("guid"), StringComparer.OrdinalIgnoreCase);
                var map = new Dictionary<string,string[]>();
                foreach (var a in profile.Elements(ns+"assignments").Where(g => ((string)g.Attribute("devicecategory") ?? "").Contains("LeftHandedController"))
                    .Elements(ns+"assignment").Where(e => (string)e.Attribute("shiftstate") == mode.ToString()))
                {
                    var key = (string)a.Attribute("contextid");
                    if (key == null || !macros.TryGetValue((string)a.Attribute("macroguid") ?? "",out var macro)) continue;
                    var title = Regex.Replace((string)macro.Attribute("name") ?? "", @"^M[123]\s+G\d+:\s*", "");
                    var strokes = macro.Descendants().Where(e => e.Name.LocalName == "key" && (string)e.Attribute("direction") != "up")
                        .Select(e => (string)e.Attribute("value")).Where(k => k != null);
                    map[key] = new[] { title, string.Join(" · ", strokes) };
                }
                return map;
            }
        }
        private void Display()
        {
            keys.Children.Clear();
            try
            {
                var id = (string)simulator.SelectedItem;
                var local = Launcher.Load(id).LogitechProfile;
                using (var input = string.IsNullOrWhiteSpace(local)
                    ? typeof(G13Window).Assembly.GetManifestResourceStream("RampStart.G13." + id + ".xml") : File.OpenRead(local))
                {
                    if (input == null) { source.Text = "Choose a local G13 profile for this simulator."; return; }
                    var map = Parse(input, bank.SelectedIndex + 1);
                    Dictionary<string,string[]> labels = null;
                    if (string.IsNullOrWhiteSpace(local) && captions.TryGetValue(id, out var banks))
                        banks.TryGetValue(id == "WarThunder" ? "All" : "M" + (bank.SelectedIndex + 1), out labels);
                    source.Text = string.IsNullOrWhiteSpace(local) ? "Included cockpit profile" : Path.GetFileName(local);
                    int number = 1;
                    foreach (int count in new[] { 7, 7, 5, 3, 7 })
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
                }
            } catch (Exception ex) { source.Text = ex.Message; }
        }
    }
}
