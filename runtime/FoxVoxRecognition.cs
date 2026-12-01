using System;
using System.Diagnostics;
using System.Threading;
using System.Windows.Automation;

namespace RampStart
{
    public static class FoxVoxRecognition
    {
        // Each microphone monitor runs on one thread. Retain the pilot's state if
        // FoxVox stops responding between disabling, enabling and restoring pause.
        private static int pendingProcess;
        private static long pendingStart;
        private static bool pendingPause;

        // FoxVox opens the selected recording device when voice recognition is enabled.
        // Invoking its own toolbar commands leaves the open library and game focus intact.
        public static string Refresh(int processId)
        {
            using (var process = Process.GetProcessById(processId))
            {
                IntPtr handle = process.MainWindowHandle;
                if (handle == IntPtr.Zero)
                    throw new InvalidOperationException("FoxVox has no accessible main window.");
                var window = AutomationElement.FromHandle(handle);
                if (window.Current.ProcessId != processId)
                    throw new InvalidOperationException("The FoxVox window changed.");

                var voice = new VoiceButton(window, "BtnToggleVoiceRecognition", "disable", "enable");
                var pause = new VoiceButton(window, "BtnPauseRecognition", "resume", "pause");
                long start = process.StartTime.ToUniversalTime().Ticks;
                if (pendingProcess != processId || pendingStart != start)
                {
                    if (!voice.IsOn())
                        return "Voice recognition is disabled. FoxVox will use the selected microphone when enabled.";
                    pendingPause = pause.IsOn();
                    pendingProcess = processId;
                    pendingStart = start;
                }
                try
                {
                    voice.Set(false);
                }
                finally
                {
                    voice.Set(true);
                    pause.Set(pendingPause);
                }
                pendingProcess = 0;
                return pendingPause ? "FoxVox refreshed its microphone and is paused." : "FoxVox refreshed its microphone.";
            }
        }

        private sealed class VoiceButton
        {
            private readonly AutomationElement window;
            private readonly PropertyCondition condition;
            private readonly string whenOn;
            private readonly string whenOff;

            internal VoiceButton(AutomationElement window, string id, string whenOn, string whenOff)
            {
                this.window = window;
                condition = new PropertyCondition(AutomationElement.AutomationIdProperty, id);
                this.whenOn = "Click to " + whenOn + " Voice Recognition";
                this.whenOff = "Click to " + whenOff + " Voice Recognition";
            }

            // The pause button is recreated when recognition starts. Read the current
            // element, including its state, before invoking either action.
            private AutomationElement Find()
            {
                var button = window.FindFirst(TreeScope.Descendants, condition);
                if (button == null)
                    throw new InvalidOperationException("FoxVox's voice recognition toolbar is unavailable.");
                return button;
            }

            private bool ReadState(AutomationElement button)
            {
                string help = button.Current.HelpText;
                if (String.Equals(help, whenOn, StringComparison.OrdinalIgnoreCase)) return true;
                if (String.Equals(help, whenOff, StringComparison.OrdinalIgnoreCase)) return false;
                throw new InvalidOperationException("Unrecognized FoxVox toolbar state: " + help);
            }

            internal bool IsOn() { return ReadState(Find()); }

            internal void Set(bool on)
            {
                var button = Find();
                if (ReadState(button) == on) return;
                ((InvokePattern)button.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
                var wait = Stopwatch.StartNew();
                do
                {
                    Thread.Sleep(60);
                    if (IsOn() == on) return;
                } while (wait.ElapsedMilliseconds < 2500);
                throw new TimeoutException("FoxVox did not acknowledge its voice recognition command.");
            }
        }
    }
}
