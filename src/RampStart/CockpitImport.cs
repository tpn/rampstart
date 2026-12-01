using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Xml;
using System.Xml.Linq;
using Microsoft.Win32;

namespace RampStart
{
    // Import only the settings that describe a launch. All resulting paths stay in local app data.
    internal sealed class CockpitImport
    {
        internal static readonly string SettingsFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"FlightSimLauncher\settings.json");
        private readonly Dictionary<string,Route> routes = new Dictionary<string,Route>();
        private readonly List<string> notes = new List<string>();
        internal string Summary => string.Join(Environment.NewLine, routes.Select(p => p.Key + " · " +
            (p.Value.TargetProfile == null ? "native input" : "installed TARGET profile") + " · " +
            string.Join(", ", p.Value.Companions.Where(c => c.Enabled).Select(c => c.Name)))) +
            Environment.NewLine + string.Join(Environment.NewLine, notes);

        private sealed class Existing
        {
            public string FalconRoot { get; set; }
            public string DcsSavedGames { get; set; }
            public string WarThunderSetup { get; set; }
            public string TargetExecutable { get; set; }
            public string LogitechExecutable { get; set; }
            public string BmsFoxVoxShortcut { get; set; }
            public string BmsCompanionExecutable { get; set; }
            public int BmsCompanionPort { get; set; }
            public bool StartLogitech { get; set; } = true;
            public bool StartBmsCompanion { get; set; } = true;
            public bool StartBmsKneeboards { get; set; } = true;
            public bool StartBmsTrackIR { get; set; } = true;
            public bool StartBmsControl { get; set; } = true;
            public bool? StartBmsFoxVox { get; set; }
            public bool EnableBmsTacview { get; set; }
        }

        internal static CockpitImport Discover(string settingsPath = null)
        {
            var cli = At(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Nefarius Software Solutions\HidHide\x64\HidHideCLI.exe");
            var steam = (string)Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", "") ?? "";
            var companionSettings = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"BMS Companion\bridge-settings.json");
            return Read(settingsPath ?? SettingsFile, steam, Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), cli, companionSettings);
        }

        internal static CockpitImport Read(string settingsPath, string steamRoot, string home, string cli, string companionSettings)
        {
            if (!File.Exists(settingsPath)) throw new FileNotFoundException("No existing Flight Sim Launcher settings found. Use Set up on a simulator card.", settingsPath);
            var result = new CockpitImport();
            if (!File.Exists(StyledWindow.PackPath("profiles","maintenance","BMS-LampTest.ps1")) ||
                !File.Exists(StyledWindow.PackPath("profiles","target","WarThunder","Start-TelemetryBridge.ps1")))
                result.notes.Add("Some companion files are missing. To include all maintenance scripts and the War Thunder lamp bridge, unpack the full release ZIP before saving these cards.");
            var json = new JavaScriptSerializer();
            var old = json.Deserialize<Existing>(File.ReadAllText(settingsPath)) ?? throw new InvalidDataException("Empty launcher settings.");
            var overridesFile = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(settingsPath)), "bms-tools.json");
            var overrides = File.Exists(overridesFile) ? json.Deserialize<Dictionary<string,string>>(File.ReadAllText(overridesFile)) : new Dictionary<string,string>();
            overrides = overrides ?? new Dictionary<string,string>();
            var bms = old.FalconRoot ?? "";
            var dcs = old.DcsSavedGames ?? "";
            var wt = old.WarThunderSetup ?? "";
            var steam = At(steamRoot, "steam.exe");
            var dcsGame = SteamGame(steamRoot, "223750");
            var wtGame = SteamGame(steamRoot, "236390");
            var falconLauncher = At(bms, @"Launcher\FalconBMS.Launcher.exe", @"Launcher\FalconBMS_Alternative_Launcher.exe");
            var storeFamily = "Microsoft.Limitless_8wekyb3d8bbwe";
            var store = Directory.Exists(Path.Combine(home, "Packages", storeFamily));
            var shared = At(bms, @"Hotas\ViperSetup\Falcon-Session.ps1");
            var locks = new[]{At(bms,@"Hotas\ViperSetup\BMS-TQS-Lamp-Test.ps1"), At(dcs,@"Scripts\TQS-LEDs\DCS-LED-Session.ps1"), At(wt,"WarThunder-Session.ps1")}
                .Where(File.Exists).Select(LegacyLock).Where(name=>name.Length>0).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            var policy = ReadFlightPolicy(shared, cli, new[] { falconLauncher, At(bms, @"Bin\x64\Falcon BMS.exe"),
                At(dcsGame, @"bin\DCS.exe"), At(dcsGame, @"bin-mt\DCS.exe"), At(wtGame, @"win64\aces.exe") }, store);
            if (policy == null) result.notes.Add("Existing flight visibility rules could not be identified. Review Controller visibility before flying.");
            else result.notes.Add("Switching will use the existing flight visibility rules and can close old TARGET/BMS launchers and the TARGET editor. Save open editor work before launching.");

            Route Card(string id, string target, string process, string arguments, string tmc, int port) {
                var route = new Route { Target=target, ProcessName=process, Arguments=arguments, HidHideFlight=policy,
                    LegacyHelperLocks=locks,
                    CloseStaleLaunchers=policy != null, CloseTargetEditor=policy != null,
                    LogitechExecutable=old.StartLogitech && File.Exists(old.LogitechExecutable) ? old.LogitechExecutable : "",
                    LogitechProfile=FindG13(home, process), RestoreScript=ExistingFile(StyledWindow.PackPath("profiles","maintenance",id+"-Restore.ps1")) };
                if (!string.IsNullOrEmpty(tmc) && File.Exists(old.TargetExecutable)) {
                    route.TargetProfile = new TargetSetup { Executable=old.TargetExecutable, Profile=tmc, ReadyPort=port };
                    route.LampTestScript = ExistingFile(StyledWindow.PackPath("profiles","maintenance",id+"-LampTest.ps1"));
                } else if (port != 0) result.notes.Add(id + " · review missing TARGET installation/profile.");
                if (string.IsNullOrEmpty(target)) result.notes.Add(id + " · game launcher was not found; no route imported.");
                else result.routes.Add(id, route);
                return route;
            }
            var falcon = Card("BMS",falconLauncher,"Falcon BMS.exe","",At(bms,@"Hotas\TARGET\FalconBMS.tmc"),2323);
            falcon.FalconRoot = bms;
            var bundles = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(settingsPath)), "bundles");
            if (Directory.Exists(bundles))
                falcon.RadioReference = Directory.EnumerateDirectories(bundles).OrderByDescending(Directory.GetLastWriteTimeUtc)
                    .Select(dir => At(dir,@"docs\falcon-bms-radio-calls.pdf")).FirstOrDefault(file => file.Length > 0) ?? "";
            falcon.EnableBmsTacview = old.EnableBmsTacview;
            if (!string.IsNullOrWhiteSpace(old.BmsCompanionExecutable) && !overrides.ContainsKey("companion")) overrides["companion"] = old.BmsCompanionExecutable;
            falcon.Companions = BmsToolCatalog.Detect(falcon, overrides, old.BmsFoxVoxShortcut).ToArray();
            var enabled = new Dictionary<string,bool> { {"Bridge",true}, {"Companion",old.StartBmsCompanion},
                {"TrackIR",old.StartBmsTrackIR}, {"Control",old.StartBmsControl}, {"EZBoards",old.StartBmsKneeboards},
                {"FoxVox",old.StartBmsFoxVox ?? falcon.Companions.Any(t => t.BmsRole == "FoxVox" && File.Exists(t.FoxVoxShortcut))} };
            foreach (var tool in falcon.Companions) {
                bool wanted = enabled.TryGetValue(tool.BmsRole, out var startup) && startup;
                tool.Enabled = wanted && File.Exists(tool.Path);
                if (wanted && !tool.Enabled) result.notes.Add("BMS · locate " + tool.Name + " to restore its startup choice.");
                if (tool.BmsRole == "FoxVox") {
                    falcon.FoxVoxExecutable = tool.Path;
                    falcon.FoxVoxVrMic = File.Exists(tool.Path);
                    falcon.FoxVoxMicFollowsTool = true;
                }
                if (tool.BmsRole == "Companion") tool.ReadyPort = BmsToolCatalog.CompanionPort(companionSettings, old.BmsCompanionPort);
            }
            var track = falcon.Companions.FirstOrDefault(t => t.BmsRole == "TrackIR");
            Companion[] Tracking() => track != null && File.Exists(track.Path) ? new[]{new Companion {Name="TrackIR",Enabled=true,Path=track.Path,
                WorkingDirectory=track.WorkingDirectory,ReuseExisting=true}} : Array.Empty<Companion>();
            var eagle = Card("DCS", dcsGame.Length > 0 ? steam : "", "DCS.exe", "-applaunch 223750",
                At(dcs, @"Scripts\TQS-LEDs\TMHotasLEDSync.tmc"),29914);
            eagle.DcsSavedGames = dcs;
            eagle.Companions = Tracking();
            var thunder = Card("WarThunder", wtGame.Length > 0 ? steam : "", "aces.exe", "-applaunch 236390",At(wt,@"target\WarThunder.tmc"),29915);
            var companions = Tracking().ToList();
            var bridge = StyledWindow.PackPath("profiles","target","WarThunder","Start-TelemetryBridge.ps1");
            if (File.Exists(bridge) && thunder.TargetProfile != null)
                companions.Add(new Companion {Name="War Thunder lamp telemetry", Path=bridge, Enabled=true, CloseWithSession=true});
            thunder.Companions = companions.ToArray();
            var msfs = Card("MSFS2024",store ? At(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"explorer.exe") : "",
                "FlightSimulator2024.exe",@"shell:AppsFolder\" + storeFamily + "!App","",0);
            msfs.Companions = Tracking();
            return result;
        }

        private static string ExistingFile(string file) => File.Exists(file) ? file : "";

        internal static string LegacyLock(string file)
        {
            var pattern = @"(?im)^\s*\$mutex\s*=\s*\[(?:System\.)?Threading\.Mutex\]::new\(\s*\$false\s*,\s*'(Local\\[A-Za-z0-9._-]{1,96})'\s*\)";
            return Regex.Match(File.ReadAllText(file),pattern).Groups[1].Value;
        }
        internal static string At(string root, params string[] relative) => string.IsNullOrWhiteSpace(root) ? "" :
            relative.Select(p => Path.GetFullPath(Path.Combine(root,p))).FirstOrDefault(File.Exists) ?? "";

        internal static string SteamGame(string root, string id)
        {
            if (string.IsNullOrEmpty(root)) return "";
            var libraries = new List<string> {root};
            var vdf = At(root,@"steamapps\libraryfolders.vdf");
            if (vdf.Length > 0) libraries.AddRange(Regex.Matches(File.ReadAllText(vdf),"\"path\"\\s+\"([^\"]+)\"").Cast<Match>()
                .Select(m => m.Groups[1].Value.Replace(@"\\",@"\")));
            foreach (var library in libraries.Distinct(StringComparer.OrdinalIgnoreCase)) {
                var manifest = At(library, @"steamapps\appmanifest_" + id + ".acf");
                if (manifest.Length == 0) continue;
                var value = Regex.Match(File.ReadAllText(manifest),"\"installdir\"\\s+\"([^\"]+)\"").Groups[1].Value;
                if (value.Length == 0 || value != Path.GetFileName(value)) continue;
                var dir = Path.Combine(library,@"steamapps\common",value);
                if (Directory.Exists(dir)) return dir;
            }
            return "";
        }

        private static HidHideFlightSetup ReadFlightPolicy(string scriptPath, string cli, IEnumerable<string> applications, bool store)
        {
            if (cli.Length == 0 || scriptPath.Length == 0) return null;
            // Only migrate this launcher's recognized declarative rule shape. Never execute an installed script to discover settings.
            var script = File.ReadAllText(scriptPath);
            if (!Regex.IsMatch(script,@"Cloak\s*=\s*\$true;\s*Inverse\s*=\s*\$true;\s*Apps\s*=\s*\$apps;\s*Devices\s*=")) return null;
            var devices = Regex.Matches(script,@"(?im)^\s*\$devices\.Add\('((?:HID|BTHLEDEVICE)\\[^'\r\n]+)'\)").Cast<Match>().Select(m=>m.Groups[1].Value).ToArray();
            var products = Regex.Matches(script,@"(?i)VID_[0-9a-f]{4}&PID_[0-9a-f]{4}").Cast<Match>().Select(m => m.Value.ToUpperInvariant()).Distinct().ToArray();
            var explicitApps = Regex.Matches(script,@"(?im)^\s*'([A-Z]:\\[^'\r\n]+\.exe)'").Cast<Match>().Select(m=>m.Groups[1].Value);
            var apps = applications.Concat(explicitApps).Where(File.Exists).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            if ((devices.Length == 0 && products.Length == 0) || apps.Length == 0) return null;
            return new HidHideFlightSetup { Executable=cli, Inverse=true, Applications=apps, Devices=devices, Products=products, IncludeMsfsStore=store };
        }

        private static string FindG13(string home, string game) =>
            FindG13Profile(Path.Combine(home,@"Logitech\Logitech Gaming Software\profiles"), game);

        internal static string FindG13Profile(string folder, string game)
        {
            if (!Directory.Exists(folder)) return "";
            var matches = new List<string>();
            foreach (var file in Directory.GetFiles(folder, "*.xml")) {
                try {
                    using (var reader = XmlReader.Create(file, new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,MaxCharactersInDocument=16000000 })) {
                        var doc = XDocument.Load(reader);
                        if (doc.Descendants().Where(e => e.Name.LocalName == "target").Any(e => string.Equals(
                            Path.GetFileName((string)e.Attribute("path")), game, StringComparison.OrdinalIgnoreCase))) matches.Add(file);
                    }
                } catch (XmlException) { } catch (IOException) { } catch (UnauthorizedAccessException) { } catch (ArgumentException) { }
            }
            return matches.Count == 1 ? matches[0] : "";
        }

        internal string Save(string root)
        {
            var added = routes.Where(p => Launcher.ImportNew(root,p.Key,p.Value)).Select(p=>p.Key).ToList();
            return added.Count == 0 ? "No new cards imported." : "Imported " + string.Join(", ",added) + ".";
        }

        internal static int RunCommand(bool apply, string settingsPath)
        {
            var import = Discover(settingsPath);
            Console.WriteLine(import.Summary.Replace(" · ", " | "));
            if (apply) Console.WriteLine(import.Save(Launcher.DataDirectory));
            return import.routes.Count > 0 ? 0 : 1;
        }
    }
}
