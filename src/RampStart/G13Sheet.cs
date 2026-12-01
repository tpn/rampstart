using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace RampStart
{
    internal static class G13Sheet
    {
        private static readonly Dictionary<string, (string Fill, string Edge)> Palette =
            new Dictionary<string, (string, string)> {
                ["normal"] = ("#E8F0F8", "#3873A3"), ["icp"] = ("#E1F4F5", "#147A83"),
                ["view"] = ("#EEEAFA", "#7861AC"), ["sensor"] = ("#FCF0D9", "#AC7621"),
                ["unused"] = ("#EDF0F2", "#74818D"), ["unavailable"] = ("#F9E7E4", "#B15C4F")
            };

        internal static readonly (int Key, int Row, int Column, string Position)[] Thumb = {
            (26, 0, 2, "↑  Up"), (29, 1, 1, "←  Left"), (25, 1, 2, "Press / click"), (27, 1, 3, "→  Right"),
            (23, 2, 0, "Side button"), (28, 2, 2, "↓  Down"), (24, 3, 2, "Lower button")
        };
        private static Brush Color(string hex) => (Brush)new BrushConverter().ConvertFromString(hex);
        private static TextBlock Text(string content, double size, string color, bool bold = false) => new TextBlock {
            Text = content, FontSize = size, Foreground = Color(color), TextWrapping = TextWrapping.Wrap,
            FontWeight = bold ? FontWeights.Bold : FontWeights.Normal
        };
        internal static FrameworkElement Draw(string id, int bank, string mode, Dictionary<string,string[]> bindings,
            Dictionary<string,string[]> captions)
        {
            const string ink = "#182A3E", muted = "#52677B";
            string accent = id == "DCS" ? "#166F87" : id == "WarThunder" ? "#96733C" : "#31669C";
            string title = id == "BMS" ? (captions != null ? "Falcon BMS 4.38" : "Falcon BMS") : id == "DCS" && captions != null ? "DCS F-16C" :
                id == "WarThunder" ? "War Thunder" : id == "MSFS2024" ? "MSFS 2024" : id;
            var paper = new StackPanel { Margin = new Thickness(32,17,32,24) };
            var heading = new DockPanel();
            var modes = new StackPanel { Orientation = Orientation.Horizontal };
            DockPanel.SetDock(modes, Dock.Right); heading.Children.Add(modes);
            for (int i = 1; i <= 3; i++) {
                bool active = bank == i || mode.Contains("·");
                var text = Text("M" + i, 13, active ? "White" : muted, true);
                text.HorizontalAlignment = HorizontalAlignment.Center;
                modes.Children.Add(new Border { Width = 80, Margin = new Thickness(0,0,10,0), CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(0,5,0,5), Background = Color(active ? accent : "#E4EAF0"), Child = text });
            }
            heading.Children.Add(Text(title + "  /  " + mode, 23, ink, true)); paper.Children.Add(heading);
            var bankName = captions == null ? "Custom layout" : id == "WarThunder" ? "Game controls" : new[] { "ICP / DED", "Systems", "Auxiliary" }[bank-1];
            paper.Children.Add(Text("LOGITECH G13   •   " + bankName + "   •   Physical key positions", 11, muted));
            var help = Text("Read each key from its G-number to its action and behavior. The keypad uses 7 / 7 / 5 / 3 rows.", 10, muted);
            help.Margin = new Thickness(0,11,0,6); paper.Children.Add(help);

            Border Key(int n, string position = null) {
                string key = "G" + n;
                bindings.TryGetValue(key, out var binding);
                string[] caption = null;
                captions?.TryGetValue(key, out caption);
                string titleText = caption?[0] ?? binding?[0] ?? "Unassigned";
                string detail = caption?[1] ?? binding?[1] ?? "";
                string category = caption?.Length >= 3 ? caption[2] : binding == null ? "unused" : "normal";
                var colors = Palette[category];
                var cell = new StackPanel();
                var badge = new Border { Background = Color(colors.Edge), CornerRadius = new CornerRadius(2), HorizontalAlignment = HorizontalAlignment.Left,
                    Padding = new Thickness(4,0,4,1), Child = Text(key, 10, "White", true) };
                var top = new DockPanel();
                DockPanel.SetDock(badge, Dock.Left); top.Children.Add(badge);
                if (position != null) {
                    var hint = Text(position, 9, muted); hint.Margin = new Thickness(4,0,0,0); top.Children.Add(hint);
                }
                cell.Children.Add(top);
                var label = Text(titleText, 13, ink, true); label.Margin = new Thickness(0,4,0,1); cell.Children.Add(label);
                cell.Children.Add(Text(detail, 10, muted));
                var border = new Border { Width = 132, MinHeight = 67, Margin = new Thickness(3), Padding = new Thickness(6,5,6,4),
                    Background = Color(colors.Fill), BorderBrush = Color("#D1DBE5"), BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6), Child = cell, ToolTip = binding == null ? titleText : string.Join("\n",binding) };
                AutomationProperties.SetName(border, key + " " + titleText); return border;
            }
            int number = 1;
            foreach (int count in new[] { 7, 7, 5, 3 }) {
                var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
                for (int i = 0; i < count; i++) row.Children.Add(Key(number++));
                paper.Children.Add(row);
            }
            paper.Children.Add(new Separator { Margin = new Thickness(0,10,0,12) });
            var bottom = new DockPanel();
            var thumb = new Grid { HorizontalAlignment = HorizontalAlignment.Right };
            for (int i = 0; i < 4; i++) { thumb.ColumnDefinitions.Add(new ColumnDefinition()); thumb.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); }
            foreach (var part in Thumb) {
                var key = Key(part.Key, part.Position); Grid.SetRow(key, part.Row); Grid.SetColumn(key, part.Column); thumb.Children.Add(key);
            }
            DockPanel.SetDock(thumb,Dock.Right); bottom.Children.Add(thumb);
            var notes = new StackPanel { Margin = new Thickness(0,0,24,0) };
            notes.Children.Add(Text("HOW TO USE THIS BANK", 12, ink, true));
            notes.Children.Add(Text("Select the simulator profile in Logitech Gaming Software and press M" + bank + " on the keypad.", 12, muted));
            notes.Children.Add(Text("G23 and G24 are the side and lower thumb buttons. G25 is the thumb-stick click. The four surrounding keys show the stick directions.", 12, muted));
            bottom.Children.Add(notes); paper.Children.Add(bottom);
            if (captions != null) {
                var legend = new WrapPanel { Margin = new Thickness(0,12,0,0) };
                foreach (var entry in new[] { ("icp","ICP / DED"), ("sensor","Sensors / comms"), ("view","HUD / view"),
                    ("normal","Systems"), ("unused","Unused"), ("unavailable","Unavailable") }) {
                    var label = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0,0,18,0) };
                    label.Children.Add(new Border { Width = 9, Height = 9, CornerRadius = new CornerRadius(2),
                        Background = Color(Palette[entry.Item1].Edge), Margin = new Thickness(0,0,4,0) });
                    label.Children.Add(Text(entry.Item2, 10, muted)); legend.Children.Add(label);
                }
                paper.Children.Add(legend);
            }
            return new Border { BorderThickness = new Thickness(0,5,0,0), BorderBrush = Color(accent),
                Background = Color("#F7F9FC"), Child = paper };
        }
    }
}
