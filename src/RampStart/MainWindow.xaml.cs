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
using System.Windows.Media;
using System.Windows.Interop;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace RampStart
{
    public partial class MainWindow : Window
    {
        private const string HangarHelp = "Choose a simulator. Your profiles and helpers come along.";
        private const string RecoveryMessage = "Controller recovery state is saved.";
        private const string RecoveryHelp = "An active flight restores controller visibility on exit. After an interrupted flight, close the simulator and TARGET, then choose Restore controllers.";
        private readonly SimulatorCard[] cards =
        {
            new SimulatorCard("BMS", "Falcon BMS", "bms", "Falcon BMS.exe", "01", "THE VIPER EXPERIENCE", "F-16 · Dynamic campaign", "#FFCD84"),
            new SimulatorCard("DCS", "DCS World", "dcs", "DCS.exe", "02", "STUDY-LEVEL COMBAT", "F-16 · F/A-18 · F-14 + Jester", "#82DCFF"),
            new SimulatorCard("WarThunder", "War Thunder", "war-thunder", "aces.exe", "03", "TAKE THE FIGHT ONLINE", "Simulator Battles · Full HOTAS", "#F6B194"),
            new SimulatorCard("MSFS2024", "Flight Simulator 2024", "msfs", "FlightSimulator2024.exe", "04", "A DIFFERENT KIND OF FLIGHT", "Explore the world · Flight mode", "#92E8D8")
        };
        private SimulatorCard editing;
        private SimulatorCard active;
        private string activeAction;
        private bool stoppingCockpit;
        private bool interruptedLaunch;
        private Route editingRoute;
        private readonly Dictionary<string,Window> viewers = new Dictionary<string,Window>();
        private BmsDashboardPage dashboard;
        public static readonly DependencyProperty CompactSidebarProperty = DependencyProperty.Register(
            nameof(CompactSidebar), typeof(bool), typeof(MainWindow), new PropertyMetadata(false));
        public bool CompactSidebar {
            get => (bool)GetValue(CompactSidebarProperty);
            private set => SetValue(CompactSidebarProperty, value);
        }
        public static readonly DependencyProperty CardColumnsProperty = DependencyProperty.Register(
            nameof(CardColumns), typeof(int), typeof(MainWindow), new PropertyMetadata(2));
        public int CardColumns {
            get => (int)GetValue(CardColumnsProperty);
            private set => SetValue(CardColumnsProperty, value);
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        public MainWindow()
        {
            InitializeComponent();
            Width = Math.Min(Width, SystemParameters.WorkArea.Width);
            Height = Math.Min(Height, SystemParameters.WorkArea.Height);
            CompactSidebar = Height < 960;
            SizeChanged += (_, __) => {
                CompactSidebar = ActualHeight < 960;
                CardColumns = ActualWidth < 1070 ? 1 : 2;
            };
            SourceInitialized += (_, __) => {
                int enabled = 1;
                DwmSetWindowAttribute(new WindowInteropHelper(this).Handle, 20, ref enabled, sizeof(int));
            };
            PageHelp.Text = HangarHelp;
            BuildText.Text = DesktopSession.BuildLabel;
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
            RefreshActions();
            try { RefreshHardware(); }
            catch (Exception ex) { errors.Add(ex.Message); }
            bool recovery = RecoveryPending();
            if (errors.Count > 0 || recovery)
                ShowStatus(errors.Count > 0 ? "Some saved settings could not be read." : RecoveryMessage,
                    string.Join(Environment.NewLine, errors), recovery ? RecoveryHelp : "");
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
            BuildTime.Text = stamp.ToLocalTime().ToString("g");
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
            void CheckBuild(object sender, EventArgs args) {
                try {
                    var modified = File.GetLastWriteTimeUtc(DesktopSession.Executable);
                    if (modified == stamp) return;
                    BuildUpdate.Visibility = DesktopSession.Fingerprint() == original ? Visibility.Collapsed : Visibility.Visible;
                    stamp = modified;
                } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
            timer.Tick += CheckBuild;
            Activated += CheckBuild;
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
        private void FalconToolsClick(object s, RoutedEventArgs e)
        {
            if (editing != null) { ShowStatus("Finish editing the simulator card before opening Falcon tools."); return; }
            try {
                if (dashboard == null) {
                    dashboard = new BmsDashboardPage(() => { cards[0].ReadRoute(); RefreshActions(); });
                    BmsToolsHost.Content = dashboard;
                }
                dashboard.Refresh();
                SetDashboardVisible(true);
            } catch (Exception ex) { ShowStatus("Unable to load BMS tools.", ex.Message); }
        }
        private void LayoutsClick(object s, RoutedEventArgs e) => View("G13", () => new G13Window());
        private void LibraryClick(object s, RoutedEventArgs e) => View("Library", () => new ControlLibraryWindow());
        private void HangarClick(object s, RoutedEventArgs e)
        {
            SetDashboardVisible(false);
            if (editing != null) ReturnToHangar();
        }

        private void SetDashboardVisible(bool visible)
        {
            BmsToolsHost.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            HangarPage.Visibility = visible ? Visibility.Collapsed : Visibility.Visible;
            var current = new SolidColorBrush(Color.FromRgb(26, 48, 66));
            var border = new SolidColorBrush(Color.FromRgb(39, 73, 90));
            HangarNav.Background = visible ? Brushes.Transparent : current;
            HangarNav.BorderBrush = visible ? Brushes.Transparent : border;
            BmsNav.Background = visible ? current : Brushes.Transparent;
            BmsNav.BorderBrush = visible ? border : Brushes.Transparent;
        }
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
                        bool recover = mode == "Restore" && RecoveryPending()
                            && File.Exists(Path.Combine(Launcher.DataDirectory,"routes",card.Id + ".json"));
                        var b = new Button { Content = card.Title + (mode == "Restore" ? " · restore" : " · lights"),
                            Margin = new Thickness(2), Padding = new Thickness(8), IsEnabled = File.Exists(path) || recover, ToolTip = path };
                        b.Click += (sender, args) => { selected = card; action = mode; window.DialogResult = true; }; row.Children.Add(b);
                    }
                }
                if (window.ShowDialog() == true) await RunAsync(selected, action);
            } catch (Exception ex) { ShowStatus("Maintenance action failed.", ex.Message); }
        }
        private void QuickToolClick(object s, RoutedEventArgs e) =>
            SetStartupChoice((ToolToggle)((CheckBox)s).DataContext, ((CheckBox)s).IsChecked == true);

        private void PlannerChanged(object sender, SelectionChangedEventArgs e)
        {
            var selector = (ComboBox)sender;
            if (!(selector.DataContext is SimulatorCard card) || card.Id != "BMS" || !card.CanChoosePlanner ||
                e.AddedItems.Count != 1 || !(e.AddedItems[0] is ComboBoxItem choice) || !(choice.Tag is string planner) || planner == card.ActivePlanner) return;
            try {
                SaveActivePlanner(planner);
                ShowStatus("Active planner saved.", summary: choice.Content + " selected for the next Falcon flight.");
            } catch (Exception ex) {
                ShowStatus("Could not save the active planner.", summary: ex.Message);
                selector.Dispatcher.BeginInvoke(DispatcherPriority.DataBind, new Action(() =>
                    selector.GetBindingExpression(ComboBox.SelectedValueProperty)?.UpdateTarget()));
            }
            try { card.ReadRoute(); } catch (Exception ex) { ShowStatus("Could not read the active planner.", ex.Message); }
            RefreshActions();
        }

        private static void SaveActivePlanner(string planner, string toolsRoot = null)
        {
            var route = Launcher.Load("BMS");
            if (planner == "Tactical") {
                var tools = route.Companions ?? Array.Empty<Companion>();
                var saved = tools.FirstOrDefault(t => t.BmsRole == "Tactical" ||
                    (string.IsNullOrWhiteSpace(t.BmsRole) && string.Equals(t.Name, "Tactical Vector", StringComparison.OrdinalIgnoreCase)));
                var tactical = saved ?? BmsToolCatalog.Detect(route, toolsRoot: toolsRoot).First(t => t.BmsRole == "Tactical");
                if (!File.Exists(tactical.Path)) throw new FileNotFoundException("Open Falcon BMS tools and choose Locate app on the Tactical Vector card.");
                tactical.BmsRole = "Tactical";
                if (saved == null) route.Companions = tools.Concat(new[] { tactical }).ToArray();
            }
            route.ActivePlanner = planner;
            var path = Path.Combine(Launcher.DataDirectory, "routes", "BMS.json");
            Launcher.WriteAtomically(path, HangarJson.Edited(path, route));
        }

        private void SetStartupChoice(ToolToggle quick, bool enabled)
        {
            var card = cards.First(c => c.Id == quick.Id);
            try {
                var r = Launcher.Load(card.Id);
                if (quick.Index == -1) {
                    r.EnableBmsTacview = enabled;
                } else {
                    if (quick.Index < 0 || quick.Index >= (r.Companions?.Length ?? 0)) throw new InvalidOperationException("Tool configuration changed. Reopen Tools.");
                    var tool = r.Companions[quick.Index];
                    if (tool.Name != quick.Name || tool.Path != quick.Path) throw new InvalidOperationException("Tool configuration changed. Reopen Tools.");
                    tool.Enabled = enabled;
                }
                var path = Path.Combine(Launcher.DataDirectory, "routes", card.Id + ".json");
                Launcher.WriteAtomically(path, HangarJson.Edited(path, r));
                ShowStatus(card.Title + " startup choices saved.", summary: quick.DisplayName + (enabled ? " enabled" : " disabled") + " for the next launch.");
            } catch (Exception ex) { ShowStatus("Could not save startup choice.", ex.Message); }
            try { card.ReadRoute(); } catch (Exception ex) { ShowStatus("Could not read startup choices.", ex.Message); }
            RefreshActions();
        }

        private void OpenSetup(SimulatorCard card)
        {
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
            Preflight.Visibility = SimulatorCount.Visibility = RecoveryActions.Visibility = Visibility.Collapsed;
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
                editing.ReadRoute();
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
            PageTitle.Text = "Where are we flying?";
            PageHelp.Text = HangarHelp;
            Preflight.Visibility = SimulatorCount.Visibility = RecoveryActions.Visibility = Visibility.Visible;
            StatusPanel.Visibility = Visibility.Visible;
            Cards.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
        }

        private async Task RunAsync(SimulatorCard card, string action)
        {
            if (active != null || stoppingCockpit)
                return;
            active = card;
            activeAction = action;
            interruptedLaunch = false;
            RefreshActions();
            bool checking = action == "Check";
            string starting = checking ? "Checking " + card.Title + "…" : action == "LampTest" ? "Lamp test running · " + card.Id
                : action == "Restore" ? "Restoring controllers…" : "Preparing " + card.Title + "…";
            ShowStatus(starting, summary: action == "Launch" && card.Id == "BMS"
                ? "Choose LAUNCH in BMS Launcher when your configured helpers are ready." : "");
            try
            {
                string result = await Launcher.RunAsync(card.Id, action);
                if (!interruptedLaunch) ShowCompletedAction(card.Title, action, result);
            }
            catch (Exception ex)
            {
                if (!interruptedLaunch) {
                    ShowStatus(action + " failed for " + card.Title + ".", ex.Message, RecoveryPending() ? RecoveryHelp : "");
                    DetailsPanel.IsExpanded = true;
                }
            }
            finally
            {
                active = null;
                activeAction = null;
                RefreshActions();
            }
        }

        private void ShowCompletedAction(string simulator, string action, string output)
        {
            bool pending = RecoveryPending();
            if (action == "Check")
                ShowStatus(simulator + " settings passed.", output, "The configured files passed the pre-flight check." + (pending ? " " + RecoveryHelp : ""));
            else if (pending) ShowStatus(RecoveryMessage, output, RecoveryHelp);
            else ShowStatus("Ready for your next flight", output, simulator + " · " + action + " finished.");
        }

        private void RefreshActions()
        {
            HangarInterface.IsEnabled = !stoppingCockpit;
            StopCockpitButton.IsEnabled = !stoppingCockpit && (active == null || activeAction == "Launch");
            foreach (var card in cards)
                card.UpdateAvailability(active);
            BmsLights.IsEnabled = active == null && cards[0].HasLampTest;
            DcsLights.IsEnabled = active == null && cards[1].HasLampTest;
            WtLights.IsEnabled = active == null && cards[2].HasLampTest;
            RestoreButton.IsEnabled = active == null && (cards.Any(c => c.HasRestore) || RecoveryPending());
        }

        private void ShowStatus(string message, string detail = "", string summary = "")
        {
            StatusPanel.Visibility = Visibility.Visible;
            StatusText.Text = message;
            StatusDetail.Text = summary;
            StatusDetail.Visibility = string.IsNullOrWhiteSpace(summary) ? Visibility.Collapsed : Visibility.Visible;
            OutputText.Text = (detail ?? "").Trim();
            DetailsPanel.IsExpanded = false;
            DetailsPanel.Visibility = OutputText.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        private sealed class ToolToggle
        {
            public string Id, Path;
            public int Index;
            public string Name { get; set; }
            public string Role { get; set; }
            public string DisplayName { get; set; }
            public bool Enabled { get; set; }
            public bool Available { get; set; }
            public string Hint { get; set; }
        }
        private sealed class SimulatorCard : INotifyPropertyChanged
        {
            public string Id { get; }
            public string Title { get; }
            public Uri Artwork { get; }
            public string ProcessExample { get; }
            public string Number { get; }
            public string Eyebrow { get; }
            public string Subtitle { get; }
            public string Accent { get; }
            public bool HasTarget { get; private set; }
            public bool HasLampTest { get; private set; }
            public bool HasRestore { get; private set; }
            public string Readiness { get; private set; } = "SETUP NEEDED";
            public bool CanEdit { get; private set; } = true;
            public bool CanChoosePlanner => CanEdit && HasTarget;
            private bool sessionBusy;
            public bool CanRun => HasTarget && !sessionBusy;
            public bool CanActivate => !sessionBusy;
            public string PrimaryAction => HasTarget ? "LAUNCH" : "SET UP";
            public string OptionsName => Title + " options";
            public string ActionName => (HasTarget ? "Launch " : "Set up ") + Title;
            public string SetupLabel => HasTarget ? "Configure" : "Set up";
            public event PropertyChangedEventHandler PropertyChanged;
            public ToolToggle[] QuickTools { get; private set; } = Array.Empty<ToolToggle>();
            public ToolToggle[] BmsOptions { get; private set; } = Array.Empty<ToolToggle>();
            public string ActivePlanner { get; private set; } = "Companion";
            public void ReadRoute()
            {
                var route = Launcher.Load(Id);
                HasTarget = !string.IsNullOrWhiteSpace(route.Target);
                HasLampTest = File.Exists(route.LampTestScript);
                HasRestore = File.Exists(route.RestoreScript);
                Readiness = File.Exists(route.Target) ? "CONFIGURED" : "SETUP NEEDED";
                QuickTools = (route.Companions ?? Array.Empty<Companion>()).Select((tool, index) =>
                    new ToolToggle { Id = Id, Index = index, Role = tool.BmsRole, Name = tool.Name, DisplayName = tool.Name,
                        Path = tool.Path, Available = tool.Enabled || File.Exists(tool.Path), Enabled = tool.Enabled,
                        Hint = "Start " + tool.Name + " with " + Title + "." }).ToArray();
                if (Id == "BMS") {
                    ActivePlanner = string.Equals(route.ActivePlanner, "Tactical", StringComparison.OrdinalIgnoreCase) ? "Tactical" : "Companion";
                    ToolToggle For(string role, string name) => QuickTools.FirstOrDefault(t => t.Role == role || (string.IsNullOrEmpty(t.Role) && t.Name == name))
                        ?? new ToolToggle { Id = Id, Index = -2, DisplayName = name, Hint = "Locate this application in Falcon BMS tools first." };
                    BmsOptions = new[] { For("Companion", "BMS Companion"), For("EZBoards", "EZBoards"),
                        For("TrackIR", "TrackIR"), For("Control", "BMS Control"),
                        new ToolToggle { Id=Id, Index=-1, DisplayName="Tacview real-time output", Enabled=route.EnableBmsTacview == true,
                            Available=!string.IsNullOrEmpty(route.FalconRoot), Hint="Enable or disable BMS real-time output on the next launch." },
                        For("FoxVox", "FoxVox") };
                }
            }

            public SimulatorCard(string id, string title, string artwork, string processExample, string number, string eyebrow, string subtitle, string accent)
            {
                Id = id;
                Title = title;
                Artwork = new Uri("pack://application:,,,/Art/" + artwork + ".png");
                ProcessExample = processExample;
                Number = number;
                Eyebrow = eyebrow;
                Subtitle = subtitle;
                Accent = accent;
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
