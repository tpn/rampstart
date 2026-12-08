using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace RampStart
{
    public partial class MainWindow
    {
        private bool finishingStop;

        protected override void OnClosing(CancelEventArgs e)
        {
            base.OnClosing(e);
            if (finishingStop) e.Cancel = true;
        }

        private static string StopProcessLabel(CockpitProcess app) => $"{app.Name} (PID {app.Id}) — {app.Description}";

        private List<Route> ReadStopRoutes(List<string> warnings)
        {
            var routes = new List<Route>();
            foreach (var card in cards) {
                try { routes.Add(Launcher.Load(card.Id)); }
                catch (Exception ex) { warnings.Add("Could not read " + card.Title + " settings. " + ex.Message); }
            }
            return routes;
        }

        private async void StopCockpitClick(object sender, RoutedEventArgs e)
        {
            if (stoppingCockpit || (active != null && activeAction != "Launch")) return;
            stoppingCockpit = true;
            RefreshActions();
            var report = new List<string>();
            try {
                var routes = ReadStopRoutes(report);
                FlightStopRequest activeFlight = null;
                try { activeFlight = FlightStopRequest.Find(); }
                catch (Exception ex) { report.Add("Could not identify the flight coordinator. " + ex.Message); }
                bool incomplete = report.Count != 0;
                using (var flight = activeFlight) {
                    bool sessionWasBusy = FlightStopRequest.SessionBusy();
                    var apps = await Task.Run(() => CockpitProcesses.Scan(routes, report.Add));
                    incomplete |= report.Count != 0;
                    if (!IsLoaded) return;
                    if (apps.Count == 0 && flight == null) {
                        var ports = await Task.Run(() => CockpitPorts.Listening(routes));
                        ShowStopResult(report, apps, ports, FlightStopRequest.SessionBusy(), incomplete);
                        return;
                    }

                    var preview = apps.Select(StopProcessLabel).ToList();
                    if (flight != null) preview.Insert(0, "End the active RampStart flight session and run its cleanup.");
                    preview.AddRange(report);
                    var dialog = new StopCockpitDialog(preview) { Owner = this };
                    if (dialog.ShowDialog() != true) return;
                    if (FlightChanged(flight, sessionWasBusy)) {
                        ShowStatus("The active flight session changed.", summary: "Choose Stop cockpit apps to review the current session.");
                        return;
                    }
                    finishingStop = true;
                    interruptedLaunch = activeAction == "Launch";
                    ShowStatus("Stopping cockpit apps…");
                    bool completed = await Task.Run(() => StopConfirmedApps(apps, routes, flight, sessionWasBusy, report));
                    incomplete |= !completed;
                    var warnings = new List<string>();
                    var remaining = await Task.Run(() => CockpitProcesses.Scan(routes, warnings.Add));
                    incomplete |= warnings.Count != 0;
                    report.AddRange(warnings.Except(report).ToArray());
                    var listeners = await Task.Run(() => CockpitPorts.Listening(routes));
                    ShowStopResult(report, remaining, listeners, FlightStopRequest.SessionBusy(), incomplete);
                }
            } catch (Exception ex) {
                report.Add(ex.Message);
                ShowStatus("Could not finish checking cockpit apps.", string.Join(Environment.NewLine, report));
                DetailsPanel.IsExpanded = true;
            } finally {
                try {
                    if (finishingStop) {
                        var directory = Directory.CreateDirectory(Path.Combine(Launcher.DataDirectory, "logs"));
                        var name = $"{DateTime.Now:yyyyMMdd-HHmmss-fff}-StopCockpit-{Guid.NewGuid():N}.log";
                        File.WriteAllLines(Path.Combine(directory.FullName, name), report);
                    }
                } catch (Exception ex) {
                    OutputText.AppendText(Environment.NewLine + "Could not save the stop log. " + ex.Message);
                    DetailsPanel.Visibility = Visibility.Visible;
                    DetailsPanel.IsExpanded = true;
                }
                finishingStop = false;
                stoppingCockpit = false;
                RefreshActions();
            }
        }

        private static bool FlightChanged(FlightStopRequest reviewed, bool sessionWasBusy)
        {
            if (reviewed != null && !reviewed.IsFinished) return false;
            using (var current = FlightStopRequest.Find())
                return current != null || ((reviewed != null || !sessionWasBusy) && FlightStopRequest.SessionBusy());
        }

        private static bool IsFlightProgram(CockpitProcess app) =>
            app.Role == CockpitProcessRole.Simulator || app.Role == CockpitProcessRole.Launcher;

        private static bool StopConfirmedApps(List<CockpitProcess> apps, List<Route> routes, FlightStopRequest flight,
            bool sessionWasBusy, List<string> report)
        {
            bool completed = true;
            if (flight != null) {
                try {
                    flight.Request();
                    report.Add("Requested flight session cleanup.");
                } catch (Exception ex) {
                    completed = false;
                    report.Add("Could not request flight session cleanup. " + ex.Message);
                }
            }
            // BMS Launcher writes bindings on exit. Let it and the simulator finish while TARGET is available.
            bool flightProgramsStopped = StopReviewedProcesses(apps.Where(IsFlightProgram), report);
            if (flightProgramsStopped && (flight != null || sessionWasBusy)) {
                var timer = Stopwatch.StartNew();
                // TARGET's normal hidden-window close can take up to 20 seconds.
                while (timer.Elapsed < TimeSpan.FromSeconds(25) && (flight != null ? !flight.IsFinished : FlightStopRequest.SessionBusy()))
                    Thread.Sleep(150);
            }
            var helpers = apps.Where(app => !IsFlightProgram(app)).ToList();
            if (helpers.Count == 0) return completed && flightProgramsStopped;
            if (flightProgramsStopped && !FlightChanged(flight, sessionWasBusy) && !FlightStopRequest.SessionBusy()) {
                // A blocking session script can outlive its game. Take the same locks
                // as Launch/Restore before closing anything that session could still use.
                using (var cleanup = FlightStopRequest.TryBeginCleanup()) {
                    if (cleanup != null) {
                        var warnings = new List<string>();
                        var running = CockpitProcesses.Scan(routes, warnings.Add);
                        if (warnings.Count == 0 && !running.Any(IsFlightProgram))
                            return StopReviewedProcesses(helpers, report) && completed;
                        report.AddRange(warnings.Except(report).ToArray());
                    }
                }
            }
            report.Add("A simulator, launcher or controller session may still be using these apps. Let it finish or close the blocking session script, then scan again.");
            foreach (var app in helpers) report.Add("Skipped " + StopProcessLabel(app));
            return false;
        }

        private static bool StopReviewedProcesses(IEnumerable<CockpitProcess> apps, List<string> report)
        {
            bool completed = true;
            foreach (var app in apps) {
                try { report.Add(app.Stop()); }
                catch (Exception ex) { completed = false; report.Add(StopProcessLabel(app) + " — " + ex.Message); }
            }
            return completed;
        }

        private void ShowStopResult(List<string> report, List<CockpitProcess> remaining, string[] ports, bool busy, bool incomplete)
        {
            var help = new List<string>();
            foreach (var app in remaining) report.Add(StopProcessLabel(app) + " is running.");
            if (remaining.Count > 0) help.Add("Review the remaining processes in Details. Choose Stop cockpit apps to scan again.");
            if (ports.Length > 0) {
                report.AddRange(ports);
                help.Add("Review the port check in Details before launching.");
            }
            if (busy) help.Add("A flight or controller operation still holds a session lock. Scan again after it exits.");
            if (incomplete) help.Add("See Details for the errors.");
            if (RecoveryPending()) help.Add("After the session, simulator and TARGET exit, choose Restore controllers.");
            string status = remaining.Count > 0 ? "Cockpit apps are still running."
                : busy ? "A flight session is still active."
                : ports.Length > 0 ? "Cockpit readiness ports need attention."
                : incomplete ? "Cockpit scan finished with errors." : "No matching cockpit apps are running.";
            report.Add(status);
            if (help.Count > 0) report.Add(string.Join(" ", help));
            ShowStatus(status, string.Join(Environment.NewLine, report), string.Join(" ", help));
            DetailsPanel.IsExpanded = incomplete || remaining.Count > 0 || ports.Length > 0;
        }
    }

    internal sealed class StopCockpitDialog : StyledWindow
    {
        internal StopCockpitDialog(IEnumerable<string> preview)
        {
            Title = "Stop cockpit apps?";
            Width = Math.Min(600, SystemParameters.WorkArea.Width);
            Height = Math.Min(400, SystemParameters.WorkArea.Height);
            var panel = new DockPanel { Margin = new Thickness(20) };
            Content = panel;
            var instructions = Txt("Ending a flight or force-stopping an app can discard unsaved flights, profiles and edits. Review the items below before continuing.");
            DockPanel.SetDock(instructions, Dock.Top);
            panel.Children.Add(instructions);
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 14, 0, 0) };
            DockPanel.SetDock(actions, Dock.Bottom);
            panel.Children.Add(actions);
            var cancel = Btn("Cancel", () => DialogResult = false);
            cancel.IsDefault = cancel.IsCancel = true;
            actions.Children.Add(cancel);
            actions.Children.Add(Btn("Stop cockpit apps", () => DialogResult = true));
            Loaded += (_, __) => cancel.Focus();
            var entries = new TextBox {
                Text = string.Join(Environment.NewLine, preview), IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(10),
                Background = new SolidColorBrush(Color.FromRgb(24, 39, 57)), Foreground = Brushes.White
            };
            panel.Children.Add(entries);
        }
    }
}
