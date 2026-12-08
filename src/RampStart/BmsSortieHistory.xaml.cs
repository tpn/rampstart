using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;

namespace RampStart
{
    internal partial class BmsSortieHistory : UserControl
    {
        private BmsSortieTracker tracker;
        private int revision = -1;

        internal BmsSortieHistory() => InitializeComponent();

        internal void Refresh(BmsSortieTracker source, string status)
        {
            TrackingStatus.Text = status;
            if (source == tracker && Sorties.ItemsSource != null && (source?.Revision ?? -1) == revision) return;
            tracker = source;
            ShowRows();
        }

        private void ShowRows()
        {
            revision = tracker?.Revision ?? -1;
            bool excellent = ExcellentOnly.IsChecked == true;
            var rows = (tracker?.Rows ?? Array.Empty<BmsSortieRow>()).Reverse()
                .Where(row => !excellent || row.Grade == "Excellent").ToArray();
            Sorties.ItemsSource = rows;
            Sorties.Visibility = rows.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            EmptyHistory.Visibility = rows.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            EmptyHistory.Text = excellent ? "No sorties graded Excellent." : "No campaign sorties observed yet.";
        }

        private void FilterChanged(object sender, RoutedEventArgs e) => ShowRows();

        private void GradeClick(object sender, RoutedEventArgs e)
        {
            if (!(e.Source is Button button) || !(button.DataContext is BmsSortieRow row) || tracker == null) return;
            try {
                tracker.SetGrade(row.Id, (string)button.Content);
                ShowRows();
            }
            catch (Exception ex) { MessageBox.Show(Window.GetWindow(this), ex.Message, "Save sortie grade"); }
        }

        private async void AnalyzeClick(object sender, RoutedEventArgs e)
        {
            var monitor = BmsSortieMonitor.Current;
            Analyze.IsEnabled = false;
            try {
                var id = monitor == null ? null : await monitor.AnalyzeAsync();
                if (monitor != null) Refresh(monitor.Tracker, monitor.Status);
                RevealLatestSortie(id);
            }
            catch (Exception ex) { MessageBox.Show(Window.GetWindow(this), ex.Message, "Analyze last sortie"); }
            finally { Analyze.IsEnabled = true; }
        }

        private void RevealLatestSortie(string id)
        {
            if (id != null) {
                ExcellentOnly.IsChecked = false;
                var row = Sorties.Items.Cast<BmsSortieRow>().FirstOrDefault(item => item.Id == id);
                if (row != null) {
                    EmptyHistory.Visibility = Visibility.Collapsed;
                    Sorties.SelectedItem = row;
                    Sorties.ScrollIntoView(row);
                    return;
                }
            }
            Sorties.SelectedItem = null;
            EmptyHistory.Text = "No campaign sortie is available for the current BMS pilot and installation.";
            EmptyHistory.Visibility = Visibility.Visible;
        }
    }
}
