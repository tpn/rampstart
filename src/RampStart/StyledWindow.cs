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
            FontSize = SystemFonts.MessageFontSize;
            UseLayoutRounding = true;
            SnapsToDevicePixels = true;
            RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
        }

        protected Button Btn(string text, Action action) => ActionButton(text, action);
        protected TextBlock Txt(string text, double size = 14) => LabelText(text, size);
        protected TextBox Field(Panel parent, string title, string value, string filter = null) => PathField(parent, title, value, filter);

        internal static Button ActionButton(string text, Action action)
        {
            var button = new Button { Content = text, Padding = new Thickness(14, 9, 14, 9),
                Margin = new Thickness(0, 0, 10, 10), Cursor = System.Windows.Input.Cursors.Hand,
                Background = new SolidColorBrush(Color.FromRgb(29, 48, 68)), Foreground = Brushes.White,
                BorderBrush = new SolidColorBrush(Color.FromRgb(62, 92, 119)) };
            button.Click += (s, e) => {
                try { action(); } catch (Exception ex) {
                    var owner = GetWindow(button);
                    MessageBox.Show(owner, ex.Message, owner?.Title ?? "RampStart");
                }
            };
            return button;
        }

        internal static TextBlock LabelText(string text, double size = 14) => new TextBlock {
            Text = text, FontSize = size, Foreground = size >= 16 ? Brushes.White : new SolidColorBrush(Color.FromRgb(158, 179, 201)),
            TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 12)
        };

        internal static TextBox PathField(Panel parent, string title, string value, string filter = null)
        {
            var box = new TextBox { Text = value ?? "", Padding = new Thickness(10, 7, 10, 7),
                Foreground = Brushes.White, Background = new SolidColorBrush(Color.FromRgb(24, 39, 57)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(55, 76, 100)), VerticalContentAlignment = VerticalAlignment.Center };
            var label = new Label { Content = title, Target = box, Foreground = Brushes.White, Padding = new Thickness(0, 8, 0, 3) };
            var row = new DockPanel();
            if (filter != null)
            {
                var browse = ActionButton("Browse…", () => {
                    if (filter == "Folder")
                    {
                        using (var picker = new System.Windows.Forms.FolderBrowserDialog { Description = title, ShowNewFolderButton = false })
                            if (picker.ShowDialog() == System.Windows.Forms.DialogResult.OK) box.Text = picker.SelectedPath;
                    }
                    else
                    {
                        var picker = new OpenFileDialog { Title = title, Filter = filter, DereferenceLinks = false };
                        if (picker.ShowDialog(GetWindow(parent)) == true) box.Text = picker.FileName;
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
