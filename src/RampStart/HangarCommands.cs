using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace RampStart
{
    public partial class MainWindow
    {
        private async void ActivateCardClick(object sender, RoutedEventArgs e)
        {
            var card = CardFor(sender);
            if (card.HasTarget) await RunAsync(card, "Launch");
            else OpenSetup(card);
        }

        private void CardMenuClick(object sender, RoutedEventArgs e)
        {
            var card = CardFor(sender);
            var anchor = (Button)sender;
            var menu = new ContextMenu { PlacementTarget = anchor, Placement = PlacementMode.Bottom };
            void Add(string label, Action callback, bool enabled) {
                var item = new MenuItem { Header = label, IsEnabled = enabled };
                item.Click += (_, __) => callback();
                menu.Items.Add(item);
            }
            Add(card.SetupLabel, () => OpenSetup(card), card.CanEdit);
            Add("Cockpit", () => EditCockpit(card, false), card.CanEdit);
            Add("Tools", () => EditCockpit(card, true), card.CanEdit);
            var check = new MenuItem { Header = "Check", IsEnabled = card.CanRun };
            check.Click += async (_, __) => await RunAsync(card, "Check");
            menu.Items.Add(check);
            if (card.QuickTools.Length > 0) {
                var startup = new MenuItem { Header = "Startup options", IsEnabled = card.CanEdit };
                foreach (var tool in card.QuickTools) {
                    var item = new MenuItem { Header = tool.DisplayName, IsCheckable = true, IsChecked = tool.Enabled, IsEnabled = tool.Available };
                    item.Click += (_, __) => SetStartupChoice(tool, item.IsChecked);
                    startup.Items.Add(item);
                }
                menu.Items.Add(startup);
            }
            menu.IsOpen = true;
        }

        private static bool RecoveryPending()
        {
            if (File.Exists(Path.Combine(Launcher.DataDirectory, "target-hidhide-restore.json"))) return true;
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return string.Equals(Launcher.DataDirectory, Path.Combine(local, "RampStart"), StringComparison.OrdinalIgnoreCase)
                && (File.Exists(Path.Combine(local, @"FlightSimLauncher\target-hidhide-restore.json")) ||
                    File.Exists(Path.Combine(local, @"FalconBMS-HidHide\restore.json")));
        }

        private async void LampClick(object sender, RoutedEventArgs e)
        {
            var id = (string)((Button)sender).Tag;
            await RunAsync(cards.First(card => card.Id == id), "LampTest");
        }

        private async void RestoreClick(object sender, RoutedEventArgs e)
        {
            var card = cards.FirstOrDefault(c => c.HasRestore);
            if (card == null && RecoveryPending())
                card = cards.FirstOrDefault(c => File.Exists(Path.Combine(Launcher.DataDirectory, "routes", c.Id + ".json")));
            if (card != null) await RunAsync(card, "Restore");
            else ShowStatus("Choose a restore script under Cockpit → Bindings & maintenance first.");
        }

        private void RefreshHardware()
        {
            var prefs = HangarPreferences.Load();
            var route = Launcher.Load("BMS");
            var reference = string.Equals(Path.GetFileName(route.TargetProfile?.Profile), "FalconBMS.tmc", StringComparison.OrdinalIgnoreCase)
                && !string.IsNullOrEmpty(route.LogitechProfile);
            HardwareText.Text = prefs.Hardware ?? (reference ? HangarPreferences.ReferenceHardware : "Add your devices in Settings.");
            StatusDetail.Text = cards.Any(c => c.HasTarget) ? "Configured controls and helpers start with your simulator." : "Choose a simulator card to set up its launch target.";
        }

        private void SettingsClick(object sender, RoutedEventArgs e)
        {
            if (active != null || editing != null) { ShowStatus("Finish the current session or setup before changing settings."); return; }
            try {
                var window = new InstalledSetupWindow(Launcher.DataDirectory, cards.Select(c => c.Id).ToArray(), HardwareText.Text) { Owner = this };
                window.ShowDialog();
                foreach (var card in cards) card.ReadRoute();
                RefreshHardware();
                RefreshActions();
                if (BmsToolsHost.IsVisible) dashboard?.Refresh();
                if (window.Next == "Import") { SetDashboardVisible(false); ImportClick(sender, e); }
                if (window.Next == "Maintenance") { SetDashboardVisible(false); UtilitiesClick(sender, e); }
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "RampStart settings"); }
        }

        private void LogitechClick(object sender, RoutedEventArgs e)
        {
            try {
                var path = cards.Select(c => Launcher.Load(c.Id).LogitechExecutable).FirstOrDefault(File.Exists);
                var prefs = HangarPreferences.Load();
                if (!File.Exists(path)) path = prefs.LogitechExecutable;
                if (!File.Exists(path)) path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Logitech Gaming Software\LCore.exe");
                if (File.Exists(path)) StyledWindow.Open(path);
                else MessageBox.Show(this, "Choose the Logitech Gaming Software executable in Settings.", "Logitech profiles");
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "Logitech profiles"); }
        }
    }
}
