using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;

namespace RampStart
{
    public partial class MainWindow : Window
    {
        private const string HangarHelp = "Choose a launch target for each simulator you fly. Check verifies the saved settings.";
        private readonly SimulatorCard[] cards =
        {
            new SimulatorCard("BMS", "Falcon BMS", "bms", "Falcon BMS.exe"),
            new SimulatorCard("DCS", "DCS World", "dcs", "DCS.exe"),
            new SimulatorCard("WarThunder", "War Thunder", "war-thunder", "aces.exe"),
            new SimulatorCard("MSFS2024", "Microsoft Flight Simulator 2024", "msfs", "FlightSimulator2024.exe")
        };
        private SimulatorCard editing;
        private SimulatorCard active;

        public MainWindow()
        {
            InitializeComponent();
            Width = Math.Min(Width, SystemParameters.WorkArea.Width);
            Height = Math.Min(Height, SystemParameters.WorkArea.Height);
            PageHelp.Text = HangarHelp;
            var errors = new List<string>();
            foreach (var card in cards)
            {
                try
                {
                    card.HasTarget = !string.IsNullOrWhiteSpace(Launcher.Load(card.Id)?.Target);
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
            TargetInput.Text = route.Target ?? "";
            ArgumentsInput.Text = route.Arguments ?? "";
            DirectoryInput.Text = route.WorkingDirectory ?? "";
            ProcessInput.Text = route.ProcessName ?? "";
            UpdateTargetFields();
            FormError.Visibility = Visibility.Collapsed;
            if (active == null)
                StatusPanel.Visibility = Visibility.Collapsed;
            PageTitle.Text = card.Title;
            PageHelp.Text = "Choose the local executable or Windows shortcut you use to start this simulator.";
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
                Filter = "Executables and shortcuts (*.exe, *.lnk)|*.exe;*.lnk",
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
            if (!IsShortcut && !target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            {
                ShowFormError("Choose a local .exe or .lnk file.", TargetInput);
                return;
            }
            if (IsShortcut && processName.Length == 0)
            {
                ShowFormError("Enter the game process to follow after the shortcut opens.", ProcessInput);
                return;
            }
            try
            {
                Launcher.Save(editing.Id, new Route
                {
                    Target = target,
                    Arguments = IsShortcut ? "" : ArgumentsInput.Text,
                    WorkingDirectory = IsShortcut ? "" : PathText(DirectoryInput.Text),
                    ProcessName = processName
                });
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
            ShowStatus(checking ? "Checking " + card.Title + "…" : "Starting and monitoring " + card.Title + "…");
            try
            {
                string result = await Launcher.RunAsync(card.Id, action);
                ShowStatus(checking ? card.Title + " settings passed." : card.Title + " session finished.", result);
            }
            catch (Exception ex)
            {
                ShowStatus((checking ? "Check failed for " : "Launch failed for ") + card.Title + ".", ex.Message);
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
