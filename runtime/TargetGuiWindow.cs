using System;
using System.Runtime.InteropServices;

namespace RampStart
{
    public static class TargetGuiWindow
    {
        private delegate bool EnumCallback(IntPtr window, IntPtr state);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumCallback callback, IntPtr state);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
        [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr window);
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);

        public static bool CloseHiddenMainWindow(int processId)
        {
            const uint gwOwner = 4, wmClose = 0x10;
            const int style = -16, caption = 0x00c00000, extendedStyle = -20, toolWindow = 0x80;
            IntPtr candidate = IntPtr.Zero;
            int count = 0;
            EnumWindows((window, state) => {
                uint owner;
                GetWindowThreadProcessId(window, out owner);
                if (owner == processId && !IsWindowVisible(window) && IsWindowEnabled(window) &&
                    GetWindow(window, gwOwner) == IntPtr.Zero && GetWindowTextLength(window) > 0 &&
                    (GetWindowLong(window, style) & caption) == caption &&
                    (GetWindowLong(window, extendedStyle) & toolWindow) == 0) {
                    candidate = window;
                    count++;
                }
                return count < 2;
            }, IntPtr.Zero);
            uint confirmed;
            return count == 1 && GetWindowThreadProcessId(candidate, out confirmed) != 0 && confirmed == processId &&
                IsWindowEnabled(candidate) && PostMessage(candidate, wmClose, IntPtr.Zero, IntPtr.Zero);
        }
    }
}
