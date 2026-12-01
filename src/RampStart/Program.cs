using System;
using System.Collections.Generic;
using System.IO;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Media.Imaging;

namespace RampStart
{
    internal static class Program
    {
        [STAThread]
        public static int Main(string[] args)
        {
            bool selfTest = args.Length == 1 && args[0] == "--self-test";
            bool stageReference = args.Length > 0 && args[0] == "--stage-reference";
            try
            {
                if (stageReference) {
                    if (args.Length < 3 || args.Length > 4)
                        throw new ArgumentException("Pass a reference manifest, staging folder and optional local path overrides file.");
                    foreach (var message in ReferenceCockpit.Stage(args[1], args[2], args.Length == 4 ? args[3] : null))
                        Console.WriteLine(message);
                    return 0;
                }
                var app = new Application();
                if (args.Length > 0 && (args[0] == "--preview-import" || args[0] == "--import-cockpit")) {
                    if (args.Length > 2) throw new ArgumentException("Pass one optional path to the original settings.json.");
                    return CockpitImport.RunCommand(args[0] == "--import-cockpit", args.Length == 2 ? args[1] : null);
                }
                if (!selfTest) return DesktopSession.Run(app, Array.IndexOf(args, "--relaunch") >= 0);
                CheckBuild();
                Console.WriteLine("PASS: artwork, embedded coordinator, local route and file check.");
                return 0;
            }
            catch (Exception ex)
            {
                if (selfTest || stageReference || Array.Exists(args, a => a.EndsWith("import") || a == "--import-cockpit")) Console.Error.WriteLine(ex.ToString());
                else MessageBox.Show(ex.Message, "RampStart", MessageBoxButton.OK, MessageBoxImage.Error);
                return 1;
            }
        }

        private static void CheckBuild()
        {
            foreach (var name in new[] { "bms", "dcs", "war-thunder", "msfs" })
            {
                var image = new BitmapImage(new Uri($"pack://application:,,,/Art/{name}.png"));
                if (image.PixelWidth < 1) throw new InvalidDataException("Unreadable artwork: " + name);
            }
            foreach (var sim in new[] { "BMS", "DCS", "WarThunder" })
                for (int bank = 1; bank <= 3; bank++)
                    using (var input = typeof(Program).Assembly.GetManifestResourceStream("RampStart.G13." + sim + ".xml"))
                        if (input == null || G13Window.Parse(input, bank).Count != 29)
                            throw new InvalidDataException("Incomplete G13 layout: " + sim + " M" + bank);
            var temporary = Path.Combine(Path.GetTempPath(), "RampStart-self-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(temporary);
            try
            {
                var route = new Route { Target = typeof(Program).Assembly.Location };
                Launcher.Save(temporary, "DCS", route);
                var report = Launcher.RunAsync(temporary, "DCS", "Check").GetAwaiter().GetResult();
                var result = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(report);
                if (!Equals(result["Status"], "Ready") || !Equals(result["Mutated"], false))
                    throw new InvalidDataException("Unexpected coordinator response: " + report);
            }
            finally { Directory.Delete(temporary, true); }
        }
    }
}
