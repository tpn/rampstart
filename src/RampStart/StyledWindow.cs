using System;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace RampStart
{
    public class StyledWindow : Window
    {
        protected StyledWindow()
        {
            Background = new SolidColorBrush(Color.FromRgb(14, 23, 36));
            Foreground = Brushes.White;
            FontFamily = new FontFamily("Segoe UI");
            FontSize = 14;
            UseLayoutRounding = true;
            SnapsToDevicePixels = true;
            RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
        }

        protected Button Btn(string text, Action action)
        {
            var button = new Button { Content = text, Padding = new Thickness(11, 6, 11, 6),
                Margin = new Thickness(0, 0, 8, 6), Background = Brushes.DarkSlateGray, Foreground = Brushes.White };
            button.Click += (s, e) => {
                try { action(); } catch (Exception ex) { MessageBox.Show(this, ex.Message, Title); }
            };
            return button;
        }

        protected TextBlock Txt(string text, double size = 14) => new TextBlock {
            Text = text, FontSize = size, Foreground = size >= 18 ? Brushes.White : Brushes.LightSteelBlue,
            TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 7)
        };

        protected TextBox Field(Panel parent, string title, string value, string filter = null)
        {
            var box = new TextBox { Text = value ?? "", Padding = new Thickness(6, 4, 6, 4) };
            var label = new Label { Content = title, Target = box, Foreground = Brushes.White, Padding = new Thickness(0, 8, 0, 3) };
            var row = new DockPanel();
            if (filter != null)
            {
                var browse = Btn("Browse…", () => {
                    if (filter == "Folder")
                    {
                        using (var picker = new System.Windows.Forms.FolderBrowserDialog { Description = title, ShowNewFolderButton = false })
                            if (picker.ShowDialog() == System.Windows.Forms.DialogResult.OK) box.Text = picker.SelectedPath;
                    }
                    else
                    {
                        var picker = new OpenFileDialog { Title = title, Filter = filter, DereferenceLinks = false };
                        if (picker.ShowDialog(this) == true) box.Text = picker.FileName;
                    }
                });
                browse.Margin = new Thickness(8, 0, 0, 0);
                DockPanel.SetDock(browse, Dock.Right);
                row.Children.Add(browse);
            }
            row.Children.Add(box);
            parent.Children.Add(label);
            parent.Children.Add(row);
            return box;
        }

        internal static void Open(string target)
        {
            if (string.IsNullOrWhiteSpace(target)) throw new InvalidOperationException("Choose a location first.");
            using (Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })) { }
        }

        internal static string PackPath(params string[] relative)
        {
            var path = Path.Combine(relative);
            var root = Path.GetDirectoryName(typeof(StyledWindow).Assembly.Location);
            var sidecar = Path.Combine(root, path);
            if (File.Exists(sidecar) || Directory.Exists(sidecar)) return sidecar;
            // In a source checkout the build output lives in dist/.
            var parent = Directory.GetParent(root.TrimEnd(Path.DirectorySeparatorChar));
            if (parent != null && File.Exists(Path.Combine(parent.FullName, "build.ps1")))
                return Path.Combine(parent.FullName, path);
            return sidecar;
        }
    }
}
