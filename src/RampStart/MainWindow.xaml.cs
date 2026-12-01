using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.IO;
using System.Diagnostics;
using System.Windows.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;

namespace RampStart
{
    public partial class MainWindow : Window
    {
        private const string HangarHelp = "Set up a simulator, then choose its cockpit hardware and startup tools.";
        private readonly SimulatorCard[] cards =
        {
            new SimulatorCard("BMS", "Falcon BMS", "bms", "Falcon BMS.exe"),
            new SimulatorCard("DCS", "DCS World", "dcs", "DCS.exe"),
            new SimulatorCard("WarThunder", "War Thunder", "war-thunder", "aces.exe"),
            new SimulatorCard("MSFS2024", "Microsoft Flight Simulator 2024", "msfs", "FlightSimulator2024.exe")
        };
        private SimulatorCard editing;
        private SimulatorCard active;
        private Route editingRoute;
        private readonly Dictionary<string,Window> viewers = new Dictionary<string,Window>();

        public MainWindow()
        {
            InitializeComponent();
            Width = Math.Min(Width, SystemParameters.WorkArea.Width);
            Height = Math.Min(Height, SystemParameters.WorkArea.Height);
            PageHelp.Text = HangarHelp;
            BuildText.Text = DesktopSession.BuildLabel;
            ImportButton.Visibility = File.Exists(CockpitImport.SettingsFile) ? Visibility.Visible : Visibility.Collapsed;
            WatchBuild();
            var errors = new List<string>();
            foreach (var card in cards)
            {
                try
                {
                    card.ReadRoute();
                }
                catch (Exception ex)
                {
                    errors.Add(card.Title + " — " + ex.Message);
                }
            }
            Cards.ItemsSource = cards;
            if (errors.Count > 0)
                ShowStatus("Some saved settings could not be read.", string.Join(Environment.NewLine, errors));
        }

        private static SimulatorCard CardFor(object sender) => (SimulatorCard)((Button)sender).DataContext;

        private void Dialog(Func<Window> create)
        {
            try { var window = create(); window.Owner = this; window.ShowDialog(); }
            catch (Exception ex) { ShowStatus("Could not open this view.", ex.Message); DetailsPanel.IsExpanded = true; }
        }

        private void View(string key, Func<Window> create)
        {
            try {
                if (viewers.TryGetValue(key, out var open)) { open.WindowState = WindowState.Normal; open.Activate(); return; }
                var window = create(); window.Owner = this;
                window.Closed += (_, __) => viewers.Remove(key);
                viewers.Add(key, window); window.Show();
            } catch (Exception ex) { ShowStatus("Could not open this view.", ex.Message); }
        }

        private void WatchBuild()
        {
            var stamp = File.GetLastWriteTimeUtc(DesktopSession.Executable);
            var original = DesktopSession.Fingerprint();
            BuildText.ToolTip = "Executable updated " + stamp.ToLocalTime().ToString("g");
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
            timer.Tick += (_, __) => {
                try {
                    var modified = File.GetLastWriteTimeUtc(DesktopSession.Executable);
                    if (modified == stamp) return;
                    RelaunchButton.Visibility = DesktopSession.Fingerprint() == original ? Visibility.Collapsed : Visibility.Visible;
                    stamp = modified;
                } catch (IOException) { } catch (UnauthorizedAccessException) { }
            };
            Closed += (_, __) => timer.Stop();
            timer.Start();
        }

        private void RelaunchClick(object s, RoutedEventArgs e)
        {
            if (editing != null) { ShowStatus("Save or cancel the open setup before relaunching."); return; }
            try { using (Process.Start(DesktopSession.Executable, "--relaunch")) { } Close(); }
            catch (Exception ex) { ShowStatus("Could not relaunch RampStart.", ex.Message); }
        }

        private void ImportClick(object s, RoutedEventArgs e)
        {
            if (active != null || editing != null) { ShowStatus("Finish this session or setup before importing."); return; }
            try {
                var import = CockpitImport.Discover();
                if (MessageBox.Show(this, import.Summary + "\n\nAdd the missing cards to this Windows account?", "Import existing cockpit",
                    MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
                var result = import.Save(Launcher.DataDirectory);
                foreach (var card in cards) card.ReadRoute();
                RefreshActions(); ShowStatus(result);
            } catch (Exception ex) { ShowStatus("Could not import the cockpit.", ex.Message); }
        }
        private void EditCockpit(SimulatorCard card, bool tools)
        {
            if (active == card || editing != null) { ShowStatus("Finish the current setup or session first."); return; }
            Dialog(() => tools ? (Window)new ToolsWindow(card.Id, card.Title) : new CockpitWindow(card.Id, card.Title));
            try { card.ReadRoute(); RefreshActions(); } catch (Exception ex) { ShowStatus("Unable to load the route.", ex.Message); }
        }
        private void CockpitClick(object s, RoutedEventArgs e) => EditCockpit(CardFor(s), false);
        private void ToolsClick(object s, RoutedEventArgs e) => EditCockpit(CardFor(s), true);
        private void FalconToolsClick(object s, RoutedEventArgs e)
        {
            if (editing != null) { ShowStatus("Finish editing the simulator card before opening Falcon tools."); return; }
            Dialog(() => new ToolsWindow("BMS", cards[0].Title));
            try { cards[0].ReadRoute(); RefreshActions(); } catch (Exception ex) { ShowStatus("Unable to load BMS settings.", ex.Message); }
        }
        private void LayoutsClick(object s, RoutedEventArgs e) => View("G13", () => new G13Window());
        private void LibraryClick(object s, RoutedEventArgs e) => View("Library", () => new ControlLibraryWindow());
        private void HangarClick(object s, RoutedEventArgs e) { if (editing != null) ReturnToHangar(); }
        private void LogsClick(object s, RoutedEventArgs e)
        {
            try { StyledWindow.Open(Directory.CreateDirectory(Path.Combine(Launcher.DataDirectory, "logs")).FullName); }
            catch (Exception ex) { ShowStatus("Could not open session logs.", ex.Message); }
        }
        private void HotasClick(object s, RoutedEventArgs e)
        {
            string id = (string)((Button)s).Tag;
            View(id + " HOTAS", () => {
                var r = Launcher.Load(id);
                if (string.IsNullOrWhiteSpace(id == "BMS" ? r.FalconRoot : r.DcsSavedGames))
                    throw new InvalidOperationException("Choose the simulator folder under Cockpit → Bindings & maintenance on the " + id + " card.");
                var models = r.TargetModelDirectory;
                if (string.IsNullOrEmpty(models) && !string.IsNullOrEmpty(r.TargetProfile?.Executable))
                {
                    var bin = Directory.GetParent(r.TargetProfile.Executable);
                    if (bin != null) models = Path.Combine((bin.Name.Equals("x64", StringComparison.OrdinalIgnoreCase) || bin.Name.Equals("x86", StringComparison.OrdinalIgnoreCase)) ? bin.Parent.FullName : bin.FullName, "DevCfg");
                }
                return new HotasWindow(r.FalconRoot, r.DcsSavedGames, models, id == "DCS", r.TargetProfile?.Profile);
            });
        }
        private async void UtilitiesClick(object s, RoutedEventArgs e)
        {
            if (active != null) { ShowStatus("Finish the active session before a maintenance action."); return; }
            var panel = new StackPanel { Margin = new Thickness(18) };
            var window = new Window { Owner = this, Title = "Lights & recovery", Content = panel, Width = 580,
                SizeToContent = SizeToContent.Height, WindowStartupLocation = WindowStartupLocation.CenterOwner };
            SimulatorCard selected = null; string action = null;
            panel.Children.Add(new TextBlock { Text = "Choose a trusted script in each card’s Cockpit settings. Running a test or restore can change physical equipment.",
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0,0,0,10) });
            try {
                foreach (var card in cards)
                {
                    var route = Launcher.Load(card.Id);
                    var row = new WrapPanel(); panel.Children.Add(row);
                    foreach (var mode in new[]{"LampTest","Restore"})
                    {
                        var path = mode == "Restore" ? route.RestoreScript : route.LampTestScript;
                        bool recover = mode == "Restore" && File.Exists(Path.Combine(Launcher.DataDirectory,"target-hidhide-restore.json"))
                            && File.Exists(Path.Combine(Launcher.DataDirectory,"routes",card.Id + ".json"));
                        var b = new Button { Content = card.Title + (mode == "Restore" ? " · restore" : " · lights"),
                            Margin = new Thickness(2), Padding = new Thickness(8), IsEnabled = File.Exists(path) || recover, ToolTip = path };
                        b.Click += (sender, args) => { selected = card; action = mode; window.DialogResult = true; }; row.Children.Add(b);
                    }
                }
                if (window.ShowDialog() == true) await RunAsync(selected, action);
            } catch (Exception ex) { ShowStatus("Maintenance action failed.", ex.Message); }
        }
        private void QuickToolClick(object s, RoutedEventArgs e)
        {
            var box = (CheckBox)s; var quick = (ToolToggle)box.DataContext; var card = cards.First(c => c.Id == quick.Id);
            try {
                var r = Launcher.Load(card.Id);
                if (quick.Index == -1) {
                    r.EnableBmsTacview = box.IsChecked == true;
                    Launcher.Save(card.Id, r); card.ReadRoute(); RefreshActions();
                    ShowStatus("Tacview real-time output will be " + (r.EnableBmsTacview == true ? "enabled" : "disabled") + " on the next BMS launch.");
                    return;
                }
                var tool = r.Companions[quick.Index];
                if (tool.Name != quick.Name || tool.Path != quick.Path) throw new InvalidOperationException("Tool configuration changed. Reopen Tools.");
                tool.Enabled = box.IsChecked == true;
                Launcher.Save(card.Id, r);
                ShowStatus(tool.Name + (tool.Enabled ? " will start with " : " will be skipped for ") + card.Title + ".");
                card.ReadRoute();
            } catch (Exception ex) { ShowStatus("Could not save startup choice.", ex.Message); }
            RefreshActions();
        }

        private void SetupClick(object sender, RoutedEventArgs e)
        {
            var card = CardFor(sender);
            Route route;
            try
            {
                route = Launcher.Load(card.Id) ?? new Route();
                LoadWarning.Visibility = Visibility.Collapsed;
            }
            catch (Exception ex)
            {
                route = new Route();
                LoadWarning.Text = "RampStart could not read the saved settings. Save replaces them with this setup. " +
                    "Cancel keeps the existing file." + Environment.NewLine + ex.Message;
                LoadWarning.Visibility = Visibility.Visible;
            }
            editing = card;
            editingRoute = route;
            TargetInput.Text = route.Target ?? "";
            ArgumentsInput.Text = route.Arguments ?? "";
            DirectoryInput.Text = route.WorkingDirectory ?? "";
            ProcessInput.Text = route.ProcessName ?? "";
            UpdateTargetFields();
            FormError.Visibility = Visibility.Collapsed;
            if (active == null)
                StatusPanel.Visibility = Visibility.Collapsed;
            PageTitle.Text = card.Title;
            PageHelp.Text = "Choose the executable, Windows shortcut or trusted session script you use to launch.";
            Hangar.Visibility = Visibility.Collapsed;
            SetupPage.Visibility = Visibility.Visible;
            SetupPage.ScrollToTop();
            TargetInput.Focus();
        }

        private void BrowseClick(object sender, RoutedEventArgs e)
        {
            var picker = new OpenFileDialog
            {
                Title = "Choose a simulator launch target",
                Filter = "Applications, shortcuts and PowerShell sessions|*.exe;*.lnk;*.ps1",
                CheckFileExists = true,
                DereferenceLinks = false
            };
            if (picker.ShowDialog(this) == true)
                TargetInput.Text = picker.FileName;
        }

        private static string PathText(string text)
        {
            string path = text.Trim();
            if (path.Length >= 2 && path[0] == '"' && path[path.Length - 1] == '"')
                return path.Substring(1, path.Length - 2);
            return path;
        }

        private bool IsShortcut => PathText(TargetInput.Text).EndsWith(".lnk", StringComparison.OrdinalIgnoreCase);

        private void TargetChanged(object sender, TextChangedEventArgs e)
        {
            if (editing != null)
                UpdateTargetFields();
        }

        private void UpdateTargetFields()
        {
            ExecutableFields.Visibility = IsShortcut ? Visibility.Collapsed : Visibility.Visible;
            ProcessLabel.Content = IsShortcut ? "Game _process" : "Game _process (optional)";
            string example = " (for example, " + editing.ProcessExample + ").";
            ProcessHelp.Text = IsShortcut
                ? "Enter the game's process name from Task Manager" + example + " The shortcut supplies its arguments and working directory."
                : "If this executable opens a separate game process, enter its name from Task Manager" + example;
        }

        private void SaveClick(object sender, RoutedEventArgs e)
        {
            var target = PathText(TargetInput.Text);
            var processName = ProcessInput.Text.Trim();
            if (!IsShortcut && !target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !target.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase))
            {
                ShowFormError("Choose a local .exe, .lnk or trusted .ps1 file.", TargetInput);
                return;
            }
            if (IsShortcut && processName.Length == 0)
            {
                ShowFormError("Enter the game process to follow after the shortcut opens.", ProcessInput);
                return;
            }
            try
            {
                if (LoadWarning.Visibility != Visibility.Visible) editingRoute = Launcher.Load(editing.Id);
                editingRoute.Target = target;
                editingRoute.Arguments = IsShortcut ? "" : ArgumentsInput.Text;
                editingRoute.WorkingDirectory = IsShortcut ? "" : PathText(DirectoryInput.Text);
                editingRoute.ProcessName = processName;
                Launcher.Save(editing.Id, editingRoute);
                editing.HasTarget = true;
                string message = "Saved launch settings for " + editing.Title + ".";
                if (active != null)
                    message += " " + active.Title + " is still active.";
                ShowStatus(message);
                ReturnToHangar();
                RefreshActions();
            }
            catch (Exception ex)
            {
                ShowFormError(ex.Message, TargetInput);
            }
        }

        private void ShowFormError(string message, TextBox field)
        {
            FormError.Text = message;
            FormError.Visibility = Visibility.Visible;
            field.Focus();
        }

        private void CancelClick(object sender, RoutedEventArgs e) => ReturnToHangar();

        private void WindowKeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Escape && editing != null)
            {
                ReturnToHangar();
                e.Handled = true;
            }
        }

        private void ReturnToHangar()
        {
            editing = null;
            editingRoute = null;
            SetupPage.Visibility = Visibility.Collapsed;
            Hangar.Visibility = Visibility.Visible;
            PageTitle.Text = "Your hangar";
            PageHelp.Text = HangarHelp;
            Cards.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
        }

        private async void CheckClick(object sender, RoutedEventArgs e) => await RunAsync(CardFor(sender), "Check");
        private async void LaunchClick(object sender, RoutedEventArgs e) => await RunAsync(CardFor(sender), "Launch");

        private async Task RunAsync(SimulatorCard card, string action)
        {
            if (active != null)
                return;
            active = card;
            RefreshActions();
            bool checking = action == "Check";
            ShowStatus(checking ? "Checking " + card.Title + "…" : action + " · " + card.Title + "…");
            try
            {
                string result = await Launcher.RunAsync(card.Id, action);
                ShowStatus(checking ? card.Title + " settings passed." : card.Title + " · " + action + " finished.", result);
            }
            catch (Exception ex)
            {
                ShowStatus(action + " failed for " + card.Title + ".", ex.Message);
                DetailsPanel.IsExpanded = true;
            }
            finally
            {
                active = null;
                RefreshActions();
            }
        }

        private void RefreshActions()
        {
            foreach (var card in cards)
                card.UpdateAvailability(active);
        }

        private void ShowStatus(string message, string detail = "")
        {
            StatusPanel.Visibility = Visibility.Visible;
            StatusText.Text = message;
            OutputText.Text = (detail ?? "").Trim();
            DetailsPanel.IsExpanded = false;
            DetailsPanel.Visibility = OutputText.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        private sealed class ToolToggle
        {
            public string Id, Path;
            public int Index;
            public string Name { get; set; }
            public bool Enabled { get; set; }
        }
        private sealed class SimulatorCard : INotifyPropertyChanged
        {
            public string Id { get; }
            public string Title { get; }
            public Uri Artwork { get; }
            public string ProcessExample { get; }
            public bool HasTarget { get; set; }
            public bool CanEdit { get; private set; } = true;
            private bool sessionBusy;
            public bool CanRun => HasTarget && !sessionBusy;
            public string SetupLabel => HasTarget ? "Configure" : "Set up";
            public string SetupName => SetupLabel + " " + Title;
            public string LaunchName => "Launch " + Title;
            public string CheckName => "Check " + Title;
            public event PropertyChangedEventHandler PropertyChanged;
            public ToolToggle[] QuickTools { get; private set; } = Array.Empty<ToolToggle>();
            public void ReadRoute()
            {
                var route = Launcher.Load(Id);
                HasTarget = !string.IsNullOrWhiteSpace(route.Target);
                var quick = (route.Companions ?? Array.Empty<Companion>()).Select((t,i) => new { Tool=t, Index=i })
                    .Where(x => !string.IsNullOrWhiteSpace(x.Tool.Path))
                    .Where(x => !new[]{"Cards","Tactical","AeroGraph","Briefing","Bridge"}.Contains(x.Tool.BmsRole) || x.Tool.Enabled && x.Tool.BmsRole != "Bridge")
                    .Select(x => new ToolToggle { Id=Id, Index=x.Index, Name=x.Tool.Name, Path=x.Tool.Path, Enabled=x.Tool.Enabled }).ToList();
                if (Id == "BMS" && !string.IsNullOrEmpty(route.FalconRoot))
                    quick.Add(new ToolToggle { Id=Id, Index=-1, Name="Tacview real-time", Enabled=route.EnableBmsTacview == true });
                QuickTools = quick.ToArray();
            }

            public SimulatorCard(string id, string title, string artwork, string processExample)
            {
                Id = id;
                Title = title;
                Artwork = new Uri("pack://application:,,,/Art/" + artwork + ".png");
                ProcessExample = processExample;
            }

            public void UpdateAvailability(SimulatorCard running)
            {
                sessionBusy = running != null;
                CanEdit = running != this;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(""));
            }
        }
    }
}
