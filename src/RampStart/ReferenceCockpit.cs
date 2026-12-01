using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace RampStart
{
    // Resolve a portable description into ordinary RampStart routes. Discovery reads files
    // and registry values only. The caller owns the stage and the decision to apply it.
    public sealed class ReferenceCockpit
    {
        private const string StoreFamily = "Microsoft.Limitless_8wekyb3d8bbwe";
        private sealed class Manifest
        {
            public int SchemaVersion { get; set; }
            public Card[] Routes { get; set; }
            public Visibility HidHide { get; set; }
            public string FoxVoxProfile { get; set; }
            public string RadioReference { get; set; }
        }
        private sealed class Card
        {
            public string Id { get; set; }
            public string TargetProfile { get; set; }
            public string LogitechProfile { get; set; }
            public int ReadyPort { get; set; }
            public string[] Start { get; set; } = Array.Empty<string>();
            public bool StartLogitech { get; set; } = true;
            public bool EnableBmsTacview { get; set; }
            public bool FoxVoxVrMic { get; set; }
            public bool CloseStaleLaunchers { get; set; }
            public bool CloseTargetEditor { get; set; }
            public bool Starts(string role) => Start.Contains(role, StringComparer.OrdinalIgnoreCase);
        }
        private sealed class Visibility
        {
            public string[] Products { get; set; }
            public bool Inverse { get; set; }
            public bool IncludeMsfsStore { get; set; }
        }

        private readonly Dictionary<string,string> paths;
        private readonly string packRoot;
        private readonly Manifest manifest;
        private readonly List<string> notes = new List<string>();

        private ReferenceCockpit(string manifestPath, string overridesPath)
        {
            var json = new JavaScriptSerializer();
            manifest = json.Deserialize<Manifest>(File.ReadAllText(manifestPath));
            var ids = new HashSet<string> { "BMS", "DCS", "WarThunder", "MSFS2024" };
            if (manifest?.SchemaVersion != 1 || manifest.Routes?.Length != 4 ||
                manifest.Routes.Any(r => r == null || !ids.Remove(r.Id) || r.Start == null || r.ReadyPort < 0 || r.ReadyPort > 65535))
                throw new InvalidDataException("Expected reference cockpit schema 1 with four distinct simulator cards and valid startup settings.");
            var visibility = manifest.HidHide;
            if (visibility != null && (visibility.Products == null || visibility.Products.Length == 0 ||
                visibility.Products.Any(p => p == null || !Regex.IsMatch(p, @"^VID_[A-F0-9]{4}&PID_[A-F0-9]{4}$", RegexOptions.IgnoreCase))))
                throw new InvalidDataException("HidHide.Products must contain VID_1234&PID_ABCD identifiers.");
            packRoot = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(manifestPath)), @"..\.."));
            paths = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            if (!string.IsNullOrWhiteSpace(overridesPath)) {
                var values = json.Deserialize<Dictionary<string,string>>(File.ReadAllText(overridesPath)) ??
                    throw new InvalidDataException("Expected a JSON object with local path overrides.");
                foreach (var pair in values) {
                    var path = Environment.ExpandEnvironmentVariables(pair.Value ?? "").Trim();
                    if (path.Length > 0 && !Path.IsPathRooted(path))
                        throw new InvalidDataException("Use an absolute local path for " + pair.Key + ".");
                    paths.Add(pair.Key, path.Length > 0 ? Path.GetFullPath(path) : "");
                    if (path.Length > 0 && !File.Exists(path) && !Directory.Exists(path))
                        notes.Add(pair.Key + " override was not found: " + path);
                }
            }
        }

        public static string[] Stage(string manifestPath, string outputFolder, string overridesPath)
        {
            if (string.IsNullOrWhiteSpace(outputFolder)) throw new ArgumentException("Choose a staging directory.");
            var cockpit = new ReferenceCockpit(manifestPath, overridesPath);
            var routes = cockpit.Resolve();
            foreach (var item in routes) Launcher.Save(outputFolder, item.Key, item.Value);
            return cockpit.notes.ToArray();
        }

        private string PathFor(string key, string fallback = null) => paths.TryGetValue(key, out var path) ? path : fallback;
        private static string FileAt(params string[] possibilities) => possibilities.FirstOrDefault(File.Exists) ?? "";
        private static string DirAt(params string[] possibilities) => possibilities.FirstOrDefault(Directory.Exists) ?? "";
        private string Asset(string relative)
        {
            if (string.IsNullOrEmpty(relative)) return "";
            var full = Path.GetFullPath(Path.Combine(packRoot, relative));
            if (Path.IsPathRooted(relative) || !full.StartsWith(packRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Reference cockpit assets must be relative to the RampStart distribution.");
            if (!File.Exists(full)) notes.Add("Distribution file missing: " + relative);
            return FileAt(full);
        }

        private static string RegisteredFalcon()
        {
            foreach (var view in new[] { RegistryView.Registry32, RegistryView.Registry64 })
                using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, view))
                using (var sims = machine.OpenSubKey(@"SOFTWARE\Benchmark Sims")) {
                    if (sims == null) continue;
                    foreach (var name in sims.GetSubKeyNames().Where(n => n.StartsWith("Falcon BMS ", StringComparison.OrdinalIgnoreCase))
                        .OrderByDescending(n => Version.TryParse(n.Substring(10), out var v) ? v : new Version())) {
                        using (var version = sims.OpenSubKey(name)) {
                            var dir = version?.GetValue("baseDir") as string;
                            if (Directory.Exists(dir)) return dir;
                        }
                    }
                }
            return "";
        }

        private Dictionary<string,Route> Resolve()
        {
            var local = PathFor("LocalAppData", Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));
            var programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            var x86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
            var savedGames = PathFor("SavedGames", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Saved Games"));
            var steamRoot = PathFor("SteamRoot", (Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null) as string) ??
                Path.Combine(x86, "Steam"));
            var steam = CockpitImport.At(steamRoot, "steam.exe");
            var bms = DirAt(PathFor("FalconRoot", RegisteredFalcon()));
            var savedDcs = DirAt(PathFor("DcsSavedGames", DirAt(Path.Combine(savedGames, "DCS"), Path.Combine(savedGames, "DCS.openbeta"))));
            var wtSetup = DirAt(PathFor("WarThunderSetup", Path.Combine(savedGames, "WarThunder-HOTAS")));
            var steamDcs = CockpitImport.SteamGame(steamRoot, "223750");
            var dcs = DirAt(PathFor("DcsRoot", DirAt(steamDcs, Registry.GetValue(@"HKEY_CURRENT_USER\Software\Eagle Dynamics\DCS World", "Path", null) as string,
                Path.Combine(programFiles, @"Eagle Dynamics\DCS World"))));
            var steamWt = CockpitImport.SteamGame(steamRoot, "236390");
            var wt = DirAt(PathFor("WarThunderRoot", steamWt));
            var steamMsfs = CockpitImport.SteamGame(steamRoot, "2537590");
            var store = Directory.Exists(Path.Combine(local, "Packages", StoreFamily));
            var msfs = DirAt(PathFor("MsfsRoot", DirAt(Path.Combine(Path.GetPathRoot(Environment.SystemDirectory), @"XboxGames\Microsoft Flight Simulator 2024"), steamMsfs)));
            var explorer = FileAt(PathFor("ExplorerExecutable", CockpitImport.At(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe")));

            var launcher = CockpitImport.At(bms, @"Launcher\FalconBMS.Launcher.exe", @"Launcher\FalconBMS_Alternative_Launcher.exe");
            var dcsExe = CockpitImport.At(dcs, @"bin\DCS.exe", @"bin-mt\DCS.exe");
            var wtExe = CockpitImport.At(wt, @"win64\aces.exe");
            var msfsExe = FileAt(PathFor("MsfsExecutable", CockpitImport.At(msfs, @"Content\FlightSimulator2024.exe", "FlightSimulator2024.exe")));
            var cli = FileAt(PathFor("HidHideCli", CockpitImport.At(programFiles, @"Nefarius Software Solutions\HidHide\x64\HidHideCLI.exe")));
            var apps = new[] { launcher, CockpitImport.At(bms, @"Bin\x64\Falcon BMS.exe"), dcsExe, CockpitImport.At(dcs, @"bin-mt\DCS.exe"),
                wtExe, msfsExe, CockpitImport.At(msfs, @"Content\gamelaunchhelper.exe", "gamelaunchhelper.exe") };
            var policy = manifest.HidHide == null ? null : new HidHideFlightSetup {
                Executable = cli, Inverse = manifest.HidHide.Inverse, Products = manifest.HidHide.Products,
                Applications = apps.Where(File.Exists).Distinct(StringComparer.OrdinalIgnoreCase).ToArray(),
                IncludeMsfsStore = store && manifest.HidHide.IncludeMsfsStore
            };
            if (policy != null && cli.Length == 0) notes.Add("Controller visibility requires installed HidHide. Set HidHideCli or disable flight visibility in Cockpit.");
            if (policy != null && policy.Applications.Length == 0 && !policy.IncludeMsfsStore) {
                notes.Add("No installed flight applications found for HidHide. Review controller visibility after locating your simulators.");
                policy = null;
            }
            // Coordinate with installed legacy helpers during cutover when present.
            var locks = new[] { CockpitImport.At(bms, @"Hotas\ViperSetup\BMS-TQS-Lamp-Test.ps1"),
                CockpitImport.At(savedDcs, @"Scripts\TQS-LEDs\DCS-LED-Session.ps1"), CockpitImport.At(wtSetup, "WarThunder-Session.ps1") }
                .Where(File.Exists).Select(CockpitImport.LegacyLock).Where(s => s.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            var target = FileAt(PathFor("TargetGui", CockpitImport.At(x86, @"Thrustmaster\TARGET\x64\TARGETGUI.exe")));
            var lgs = FileAt(PathFor("LogitechExecutable", CockpitImport.At(programFiles, @"Logitech Gaming Software\LCore.exe")));
            if (manifest.Routes.Any(r => r.StartLogitech) && lgs.Length == 0) notes.Add("Logitech Gaming Software was not found. Set LogitechExecutable to restore automatic startup.");
            var g13 = PathFor("LogitechProfiles", Path.Combine(local, @"Logitech\Logitech Gaming Software\profiles"));
            var routes = new Dictionary<string,Route>();
            bool SteamInstall(string folder, string discovered) => steam.Length > 0 && folder.Length > 0 &&
                string.Equals(folder.TrimEnd('\\', '/'), discovered.TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase);
            foreach (var card in manifest.Routes) {
                var route = new Route { CloseStaleLaunchers = card.CloseStaleLaunchers, CloseTargetEditor = card.CloseTargetEditor,
                    HidHideFlight = policy, LegacyHelperLocks = locks, LogitechExecutable = card.StartLogitech ? lgs : "",
                    RestoreScript = Asset("profiles/maintenance/" + card.Id + "-Restore.ps1") };
                string installedProfile = "", steamId = null;
                switch (card.Id) {
                    case "BMS":
                        route.Target = launcher;
                        route.ProcessName = "Falcon BMS.exe";
                        route.FalconRoot = bms;
                        route.EnableBmsTacview = card.EnableBmsTacview;
                        route.RadioReference = FileAt(PathFor("RadioReference", Asset(manifest.RadioReference)));
                        installedProfile = CockpitImport.At(bms, @"Hotas\TARGET\FalconBMS.tmc");
                        break;
                    case "DCS":
                        route.Target = dcsExe;
                        route.ProcessName = "DCS.exe";
                        if (dcsExe.Length > 0 && SteamInstall(dcs, steamDcs)) steamId = "223750";
                        route.DcsSavedGames = savedDcs;
                        if (savedDcs.Length == 0) notes.Add("DCS Saved Games folder not found. Set DcsSavedGames for installed hooks and bindings.");
                        installedProfile = CockpitImport.At(savedDcs, @"Scripts\TQS-LEDs\TMHotasLEDSync.tmc");
                        break;
                    case "WarThunder":
                        route.Target = CockpitImport.At(wt, "launcher.exe", @"win64\aces.exe");
                        route.ProcessName = "aces.exe";
                        if (wtExe.Length > 0 && SteamInstall(wt, steamWt)) steamId = "236390";
                        installedProfile = CockpitImport.At(wtSetup, @"target\WarThunder.tmc");
                        break;
                    case "MSFS2024":
                        route.ProcessName = "FlightSimulator2024.exe";
                        if (paths.ContainsKey("MsfsExecutable")) route.Target = msfsExe;
                        else if (paths.ContainsKey("MsfsRoot") && SteamInstall(msfs, steamMsfs)) steamId = "2537590";
                        else if (store) {
                            route.Target = explorer;
                            route.Arguments = @"shell:AppsFolder\" + StoreFamily + "!App";
                        } else if (steam.Length > 0 && steamMsfs.Length > 0) steamId = "2537590";
                        else route.Target = msfsExe;
                        break;
                }
                if (steamId != null) { route.Target = steam; route.Arguments = "-applaunch " + steamId; }
                if (route.Target.Length == 0) notes.Add(card.Id + " launcher not found. Locate the installed edition in Cockpit before flying.");
                if (!string.IsNullOrEmpty(card.TargetProfile)) {
                    var profile = FileAt(PathFor(card.Id + "TargetProfile", FileAt(installedProfile, Asset(card.TargetProfile))));
                    route.TargetProfile = new TargetSetup { Executable = target, Profile = profile, ReadyPort = card.ReadyPort };
                    route.TargetModelDirectory = DirAt(PathFor("TargetModelDirectory"));
                    route.LampTestScript = Asset("profiles/maintenance/" + card.Id + "-LampTest.ps1");
                    if (target.Length == 0 || profile.Length == 0) notes.Add(card.Id + " requires installed TARGET GUI and a .tmc profile. Set TargetGui and " + card.Id + "TargetProfile as needed.");
                    if (installedProfile.Length == 0 && !paths.ContainsKey(card.Id + "TargetProfile") && profile.Length > 0)
                        notes.Add(card.Id + " uses the distributed TARGET profile. Review simulator bindings and any installed telemetry hooks before flight.");
                }
                if (!string.IsNullOrEmpty(card.LogitechProfile)) {
                    var installed = CockpitImport.FindG13Profile(g13, route.ProcessName);
                    route.LogitechProfile = FileAt(PathFor(card.Id + "LogitechProfile", FileAt(installed, Asset(card.LogitechProfile))));
                    if (installed.Length == 0 && !paths.ContainsKey(card.Id + "LogitechProfile")) notes.Add(card.Id +
                        " has no unique installed G13 association. The distributed layout is available in the viewer; import a locally associated XML in LGS for automatic switching.");
                }
                routes.Add(card.Id, route);
            }
            ConfigureCompanions(routes, local);
            return routes;
        }

        private void ConfigureCompanions(Dictionary<string,Route> routes, string local)
        {
            var bms = routes["BMS"];
            var card = manifest.Routes.Single(r => r.Id == "BMS");
            var data = PathFor("RampStartData", Path.Combine(local, "RampStart"));
            var saved = CockpitImport.At(data, @"routes\BMS.json");
            Companion savedVoice = null;
            if (saved.Length > 0) {
                try {
                    savedVoice = new JavaScriptSerializer().Deserialize<Route>(File.ReadAllText(saved))?.Companions?.FirstOrDefault(c => c?.BmsRole == "FoxVox");
                } catch (Exception ex) when (ex is ArgumentException || ex is InvalidOperationException || ex is IOException) {
                    notes.Add("Existing BMS voice selection could not be read. Set FoxVoxProfile to select a local .fvx.");
                }
            }
            bms.FoxVoxExecutable = FileAt(savedVoice?.Path);
            string shortcut = PathFor("FoxVoxShortcut", FileAt(savedVoice?.FoxVoxShortcut));
            if (shortcut == "" && !paths.ContainsKey("FoxVoxShortcut")) shortcut = null;
            bms.Companions = BmsToolCatalog.Detect(bms, paths, shortcut, PathFor("ToolsRoot")).ToArray();
            var voice = bms.Companions.Single(t => t.BmsRole == "FoxVox");
            var selected = VoiceProfile(savedVoice);
            var fromShortcut = VoiceProfile(voice);
            var profile = FileAt(PathFor("FoxVoxProfile", FileAt(
                !string.IsNullOrEmpty(PathFor("FoxVoxShortcut")) ? fromShortcut : selected, fromShortcut, Asset(manifest.FoxVoxProfile))));
            if (!string.Equals(Path.GetExtension(profile), ".fvx", StringComparison.OrdinalIgnoreCase)) profile = "";
            var voiceExe = FileAt(PathFor("foxvox", voice.Path));
            if (!string.Equals(voiceExe, voice.Path, StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(profile, fromShortcut, StringComparison.OrdinalIgnoreCase) || fromShortcut.Length == 0) voice.FoxVoxShortcut = "";
            voice.Path = voiceExe;
            if (string.IsNullOrEmpty(voice.FoxVoxShortcut)) voice.WorkingDirectory = voiceExe.Length > 0 ? Path.GetDirectoryName(voiceExe) : "";
            voice.Arguments = profile.Length > 0 ? "\"" + profile + "\"" : "";
            bms.FoxVoxExecutable = voiceExe;
            bms.FoxVoxVrMic = card.FoxVoxVrMic;
            bms.FoxVoxMicFollowsTool = true;
            foreach (var tool in bms.Companions) {
                tool.Enabled = card.Starts(tool.BmsRole) && File.Exists(tool.Path) && (tool != voice || profile.Length > 0);
                if (card.Starts(tool.BmsRole) && !tool.Enabled) notes.Add("BMS: locate " + tool.Name +
                    (tool == voice ? " and select an installed local .fvx via FoxVoxShortcut or FoxVoxProfile" : "") + " to enable its saved startup choice.");
                if (tool.BmsRole == "Companion") tool.ReadyPort = BmsToolCatalog.CompanionPort(PathFor("CompanionSettings"));
            }
            var track = bms.Companions.Single(t => t.BmsRole == "TrackIR");
            foreach (var other in manifest.Routes.Where(r => r.Id != "BMS")) {
                var tools = new List<Companion>();
                if (other.Starts("TrackIR")) {
                    tools.Add(new Companion { Name = "TrackIR", Path = track.Path, Enabled = File.Exists(track.Path), ReuseExisting = true });
                    if (!File.Exists(track.Path)) notes.Add(other.Id + ": set trackir to enable the saved tracking choice.");
                }
                if (other.Id == "WarThunder" && other.Starts("Telemetry")) {
                    var bridge = Asset("profiles/target/WarThunder/Start-TelemetryBridge.ps1");
                    tools.Add(new Companion { Name = "War Thunder lamp telemetry", Path = bridge, Enabled = bridge.Length > 0 && routes[other.Id].TargetProfile != null,
                        Arguments = other.ReadyPort == 29915 ? "" : "-ReceiverPort " + other.ReadyPort, CloseWithSession = true });
                }
                routes[other.Id].Companions = tools.ToArray();
            }
        }

        private static string VoiceProfile(Companion tool)
        {
            if (tool == null || string.IsNullOrEmpty(tool.Arguments) || !File.Exists(tool.Path)) return "";
            try {
                return BmsToolCatalog.RadioProfile(tool.Arguments, string.IsNullOrEmpty(tool.WorkingDirectory) ? Path.GetDirectoryName(tool.Path) : tool.WorkingDirectory);
            } catch (Exception ex) when (ex is IOException || ex is ArgumentException || ex is InvalidDataException) { return ""; }
        }
    }
}
