using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace RampStart
{
    // Hangar edits change individual fields in saved records. Keep extension keys from other versions.
    internal static class HangarJson
    {
        internal static byte[] Edited<T>(string path, T edited)
        {
            var json = new JavaScriptSerializer();
            var update = json.Serialize(edited);
            if (!File.Exists(path)) return Encoding.UTF8.GetBytes(update);
            var saved = File.ReadAllText(path);
            var before = json.DeserializeObject(json.Serialize(json.Deserialize<T>(saved)));
            return Encoding.UTF8.GetBytes(json.Serialize(Merge(json.DeserializeObject(saved), before, json.DeserializeObject(update))));
        }

        private static object Merge(object saved, object before, object after)
        {
            if (Equals(before, after)) return saved;
            if (before is Dictionary<string, object> oldObject && after is Dictionary<string, object> newObject) {
                var result = saved as Dictionary<string, object> ?? new Dictionary<string, object>();
                foreach (var field in newObject) {
                    oldObject.TryGetValue(field.Key, out var prior);
                    string key = result.Keys.FirstOrDefault(k => string.Equals(k, field.Key, StringComparison.OrdinalIgnoreCase)) ?? field.Key;
                    result.TryGetValue(key, out var existing);
                    if (!Equals(prior, field.Value) && (existing != null || field.Value != null))
                        result[key] = Merge(existing, prior, field.Value);
                }
                return result;
            }
            if (before is object[] oldItems && after is object[] newItems && saved is object[] items && items.Length == oldItems.Length) {
                if (oldItems.Length == newItems.Length) {
                    for (int i = 0; i < items.Length; i++) items[i] = Merge(items[i], oldItems[i], newItems[i]);
                    return items;
                }
                if (newItems.Length > oldItems.Length && oldItems.Zip(newItems, SameValue).All(equal => equal))
                    return items.Concat(newItems.Skip(oldItems.Length)).ToArray();
            }
            return after;
        }

        private static bool SameValue(object left, object right)
        {
            if (left is Dictionary<string, object> a && right is Dictionary<string, object> b)
                return a.Count == b.Count && a.All(field => b.TryGetValue(field.Key, out var value) && SameValue(field.Value, value));
            if (left is object[] list && right is object[] other)
                return list.Length == other.Length && list.Zip(other, SameValue).All(equal => equal);
            return Equals(left, right);
        }
    }

    internal sealed class HangarPreferences
    {
        internal const string ReferenceHardware = "Warthog stick\nViper TQS\nDual MFDs · G13\nTrackIR · Rudder pedals";
        public string Hardware { get; set; }
        public string LogitechExecutable { get; set; }
        internal static string FileName(string root) => Path.Combine(root, "hangar.json");
        internal static HangarPreferences Load(string root = null)
        {
            var path = FileName(root ?? Launcher.DataDirectory);
            if (!File.Exists(path)) return new HangarPreferences();
            return new JavaScriptSerializer().Deserialize<HangarPreferences>(File.ReadAllText(path)) ??
                throw new InvalidDataException("Cannot read the saved hangar settings.");
        }
    }

    internal sealed class InstalledSetupWindow : StyledWindow
    {
        private readonly string root;
        private readonly string[] ids;
        private readonly Dictionary<string, string> original = new Dictionary<string, string>();
        private readonly Dictionary<string, TextBox> fields = new Dictionary<string, TextBox>();
        private readonly CheckBox startLogitech;
        private readonly bool? previousStart;
        private readonly TextBox hardware;
        private readonly string initialHardware;
        internal string Next { get; private set; }

        internal InstalledSetupWindow(string root, string[] ids, string displayedHardware)
        {
            this.root = root;
            this.ids = ids;
            var prefs = HangarPreferences.Load(root);
            var routes = ids.ToDictionary(id => id, id => Read(id) ?? new Route());
            Title = "Settings · RampStart"; Width = 760; Height = 740; MinWidth = 500; MinHeight = 420;
            var tabs = new TabControl { Margin = new Thickness(16), Background = Background, BorderBrush = new SolidColorBrush(Color.FromRgb(39, 52, 72)) };
            Content = tabs;
            var panel = new StackPanel { Margin = new Thickness(18) };
            tabs.Items.Add(new TabItem { Header = "Installed setup", Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto } });
            panel.Children.Add(Txt("Installed setup", 28));
            panel.Children.Add(Txt("Update these locations when you move an installation. Each card’s options menu opens its individual launch, hardware and tool settings."));
            void FieldFor(string key, string label, string value, bool directory) {
                original[key] = value ?? "";
                fields[key] = Field(panel, label, value, directory ? "Folder" : "Applications|*.exe");
                fields[key].Background = new SolidColorBrush(Color.FromRgb(24, 39, 57));
                fields[key].Foreground = Brushes.White;
                fields[key].BorderBrush = new SolidColorBrush(Color.FromRgb(55, 76, 100));
            }
            FieldFor("BMS", "Falcon BMS folder", routes["BMS"].FalconRoot, true);
            FieldFor("DCS", "DCS Saved Games folder", routes["DCS"].DcsSavedGames, true);
            FieldFor("WarThunder", "War Thunder HOTAS folder", WarThunderRoot(routes["WarThunder"]), true);
            FieldFor("TARGET", "TARGET GUI executable", routes.Values.Select(r => r.TargetProfile?.Executable).FirstOrDefault(s => !string.IsNullOrWhiteSpace(s)), false);
            FieldFor("Logitech", "Logitech Gaming Software executable", routes.Values.Select(r => r.LogitechExecutable).FirstOrDefault(s => !string.IsNullOrWhiteSpace(s)) ?? prefs.LogitechExecutable, false);
            var flags = routes.Values.Where(r => !string.IsNullOrWhiteSpace(r.Target)).Select(r => !string.IsNullOrWhiteSpace(r.LogitechExecutable)).Distinct().ToArray();
            previousStart = flags.Length > 1 ? (bool?)null : flags.FirstOrDefault();
            startLogitech = new CheckBox { Content = "Start Logitech Gaming Software with the simulator", IsChecked = previousStart,
                IsThreeState = flags.Length > 1, Foreground = Brushes.White, Margin = new Thickness(0, 12, 0, 16),
                ToolTip = "A mixed checkbox preserves the choices on the individual cards." };
            panel.Children.Add(startLogitech);
            panel.Children.Add(Btn("Save settings", SaveSettings));
            var more = new StackPanel { Margin = new Thickness(18) };
            tabs.Items.Add(new TabItem { Header = "Hangar & utilities", Content = new ScrollViewer { Content = more, VerticalScrollBarVisibility = ScrollBarVisibility.Auto } });
            initialHardware = prefs.Hardware ?? (displayedHardware == HangarPreferences.ReferenceHardware ? displayedHardware : "");
            hardware = Field(more, "Hardware shown in the sidebar", initialHardware);
            hardware.AcceptsReturn = true; hardware.MinHeight = 104;
            more.Children.Add(Btn("Save settings", SaveSettings));
            more.Children.Add(Btn("Lights & recovery", () => { Next = "Maintenance"; Close(); }));
            if (File.Exists(CockpitImport.SettingsFile)) more.Children.Add(Btn("Import existing cockpit", () => { Next = "Import"; Close(); }));
        }

        private string RoutePath(string id) => Path.Combine(root, "routes", id + ".json");
        private Route Read(string id)
        {
            var path = RoutePath(id);
            return File.Exists(path) ? new JavaScriptSerializer().Deserialize<Route>(File.ReadAllText(path)) ??
                throw new InvalidDataException("Cannot read the " + id + " route.") : null;
        }

        private static string WarThunderRoot(Route route)
        {
            var profile = route.TargetProfile?.Profile;
            var folder = string.IsNullOrWhiteSpace(profile) ? null : Path.GetDirectoryName(profile);
            return string.Equals(Path.GetFileName(folder), "target", StringComparison.OrdinalIgnoreCase) ? Path.GetDirectoryName(folder) : "";
        }

        private void SaveSettings()
        {
            var paths = fields.ToDictionary(pair => pair.Key, pair => Environment.ExpandEnvironmentVariables(pair.Value.Text.Trim().Trim('"')));
            bool Changed(string key) => !string.Equals(paths[key], original[key], StringComparison.OrdinalIgnoreCase);
            foreach (var pair in paths.Where(p => Changed(p.Key))) {
                if (pair.Value.Length == 0 || !Path.IsPathRooted(pair.Value) || pair.Value.Contains("\""))
                    throw new InvalidDataException("Choose a full Windows path for " + pair.Key + ".");
                if ((pair.Key == "TARGET" || pair.Key == "Logitech") && !pair.Value.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Choose the installed " + pair.Key + " executable.");
                if (ids.Contains(pair.Key) && !File.Exists(RoutePath(pair.Key)))
                    throw new InvalidDataException("Set up the " + pair.Key + " card before changing its installation folder.");
                if (pair.Key == "WarThunder" && Read(pair.Key)?.TargetProfile == null)
                    throw new InvalidDataException("Choose a TARGET profile on the War Thunder card before changing its HOTAS folder.");
                if (pair.Key == "TARGET" && !ids.Any(id => Read(id)?.TargetProfile != null))
                    throw new InvalidDataException("Choose a TARGET profile on a simulator card first.");
            }
            bool? startup = startLogitech.IsChecked;
            if (startup == true && string.IsNullOrEmpty(paths["Logitech"])) throw new InvalidDataException("Choose the Logitech executable first.");
            var json = new JavaScriptSerializer();
            var changes = new Dictionary<string, byte[]>();
            void Stage<T>(string path, T value) => changes.Add(path, HangarJson.Edited(path, value));
            foreach (var id in ids) {
                var route = Read(id);
                if (route == null) continue;
                var before = json.Serialize(route);
                foreach (var sim in new[] { "BMS", "DCS", "WarThunder" })
                    if (Changed(sim)) MoveReferencedPaths(route, original[sim], paths[sim]);
                if (id == "BMS" && Changed(id)) route.FalconRoot = paths[id];
                if (id == "DCS" && Changed(id)) route.DcsSavedGames = paths[id];
                if (id == "WarThunder" && Changed(id) && string.IsNullOrEmpty(original[id]) && route.TargetProfile != null)
                    route.TargetProfile.Profile = Path.Combine(paths[id], "target", "WarThunder.tmc");
                if (Changed("TARGET") && route.TargetProfile != null) route.TargetProfile.Executable = paths["TARGET"];
                if (startup.HasValue && startup != previousStart) route.LogitechExecutable = startup.Value ? paths["Logitech"] : "";
                else if (Changed("Logitech") && !string.IsNullOrEmpty(route.LogitechExecutable)) route.LogitechExecutable = paths["Logitech"];
                if (before != json.Serialize(route)) Stage(RoutePath(id), route);
            }
            if (changes.Count == 0 && !ids.Any(id => File.Exists(RoutePath(id))) && fields.Keys.Any(Changed))
                throw new InvalidOperationException("Set up a simulator card first, then change its installation paths.");
            var prefs = HangarPreferences.Load(root);
            var previous = json.Serialize(prefs);
            if (Changed("Logitech") || startup != previousStart) prefs.LogitechExecutable = paths["Logitech"];
            if (!string.Equals(hardware.Text.Replace("\r\n", "\n"), initialHardware.Replace("\r\n", "\n"), StringComparison.Ordinal))
                prefs.Hardware = hardware.Text.Trim();
            if (previous != json.Serialize(prefs)) Stage(HangarPreferences.FileName(root), prefs);
            var originals = changes.Keys.ToDictionary(file => file, file => File.Exists(file) ? File.ReadAllBytes(file) : null);
            var written = new List<string>();
            try {
                foreach (var pair in changes) { Launcher.WriteAtomically(pair.Key, pair.Value); written.Add(pair.Key); }
            } catch {
                foreach (var file in written) {
                    if (originals[file] == null) File.Delete(file);
                    else Launcher.WriteAtomically(file, originals[file]);
                }
                throw;
            }
            Close();
        }

        // Only relocate absolute references that were inside the former installation.
        private static void MoveReferencedPaths(Route route, string before, string after)
        {
            if (string.IsNullOrWhiteSpace(before)) return;
            before = before.TrimEnd('\\', '/');
            string Move(string path) {
                if (string.IsNullOrEmpty(path)) return path;
                if (string.Equals(path, before, StringComparison.OrdinalIgnoreCase)) return after;
                return path.StartsWith(before + "\\", StringComparison.OrdinalIgnoreCase) ? Path.Combine(after, path.Substring(before.Length + 1)) : path;
            }
            route.Target = Move(route.Target); route.WorkingDirectory = Move(route.WorkingDirectory);
            route.FalconRoot = Move(route.FalconRoot); route.DcsSavedGames = Move(route.DcsSavedGames);
            route.FoxVoxExecutable = Move(route.FoxVoxExecutable); route.TargetModelDirectory = Move(route.TargetModelDirectory);
            route.LogitechExecutable = Move(route.LogitechExecutable);
            route.LogitechProfile = Move(route.LogitechProfile); route.RadioReference = Move(route.RadioReference);
            route.RestoreScript = Move(route.RestoreScript); route.LampTestScript = Move(route.LampTestScript);
            if (route.TargetProfile != null) {
                route.TargetProfile.Executable = Move(route.TargetProfile.Executable);
                route.TargetProfile.HidHideExecutable = Move(route.TargetProfile.HidHideExecutable);
                route.TargetProfile.Profile = Move(route.TargetProfile.Profile);
                route.TargetProfile.WorkingDirectory = Move(route.TargetProfile.WorkingDirectory);
            }
            if (route.HidHideFlight != null) route.HidHideFlight.Executable = Move(route.HidHideFlight.Executable);
            if (route.HidHideFlight?.Applications != null) route.HidHideFlight.Applications = route.HidHideFlight.Applications.Select(Move).ToArray();
            foreach (var tool in route.Companions ?? Array.Empty<Companion>()) {
                tool.Path = Move(tool.Path); tool.WorkingDirectory = Move(tool.WorkingDirectory);
                tool.FoxVoxShortcut = Move(tool.FoxVoxShortcut);
                if (tool.BmsRole == "FoxVox" && !string.IsNullOrWhiteSpace(tool.Arguments)) {
                    var argument = tool.Arguments.Trim('"');
                    if (Move(argument) != argument) tool.Arguments = "\"" + Move(argument) + "\"";
                }
            }
        }
    }
}
