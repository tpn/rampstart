using System;
using System.Runtime.InteropServices;
using System.Text;

namespace RampStart
{
    // Single-threaded client owned by the microphone watcher.
    public static class SteamVrHeadset
    {
        [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryEx(string path, IntPtr reserved, uint flags);

        [DllImport("openvr_api.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern uint VR_InitInternal(out int error, int applicationType);
        [DllImport("openvr_api.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern void VR_ShutdownInternal();
        [DllImport("openvr_api.dll", CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Ansi, ExactSpelling = true)]
        private static extern IntPtr VR_GetGenericInterface(string version, out int error);

        // OpenVR function table entries use stdcall on Windows (the delegate default).
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool Connected(uint device);
        private delegate uint SceneProcess();
        private delegate uint StringProperty(uint device, int property, StringBuilder buffer, uint capacity, out int error);
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool PollEvent(out VrEvent vrEvent, uint size);
        private delegate void AcknowledgeQuit();

        // Windows VREvent_t for IVRSystem_022. Only its first field is needed.
        [StructLayout(LayoutKind.Sequential, Size = 64)]
        private struct VrEvent { public uint Type; }

        private static IntPtr library;
        private static int serverId;
        private static Connected connected;
        private static SceneProcess currentScene;
        private static StringProperty getProperty;
        private static PollEvent poll;
        private static AcknowledgeQuit acknowledgeQuit;

        private static T Entry<T>(IntPtr table, int index) where T : class
        {
            var pointer = Marshal.ReadIntPtr(table, index * IntPtr.Size);
            return (T)(object)Marshal.GetDelegateForFunctionPointer(pointer, typeof(T));
        }

        public static string GetSceneHeadset(string libraryPath, int currentServer, uint gameId)
        {
            string driver;
            return GetSceneHeadset(libraryPath, currentServer, gameId, out driver);
        }

        public static string GetSceneHeadset(string libraryPath, int currentServer, uint gameId, out string driver)
        {
            driver = null;
            if (currentServer != serverId)
            {
                Close();
                if (library == IntPtr.Zero)
                    library = LoadLibraryEx(libraryPath, IntPtr.Zero, 0x1100); // DLL directory and default directories.
                if (library == IntPtr.Zero) return null;
                int error;
                VR_InitInternal(out error, 3); // VRApplication_Background cannot start SteamVR or claim the scene.
                if (error != 0) return null;
                serverId = currentServer;
                var system = VR_GetGenericInterface("FnTable:IVRSystem_022", out error);
                var apps = VR_GetGenericInterface("FnTable:IVRApplications_007", out error);
                if (system == IntPtr.Zero || apps == IntPtr.Zero)
                {
                    Close();
                    return null;
                }
                // Slot numbers correspond to these specific, versioned openvr_capi.h tables.
                connected = Entry<Connected>(system, 20);
                getProperty = Entry<StringProperty>(system, 27);
                poll = Entry<PollEvent>(system, 29);
                acknowledgeQuit = Entry<AcknowledgeQuit>(system, 43);
                currentScene = Entry<SceneProcess>(apps, 29);
            }

            VrEvent ev;
            while (poll(out ev, 64))
            {
                if (ev.Type == 700) // VREvent_Quit
                {
                    acknowledgeQuit();
                    Close();
                    return null;
                }
            }
            if (currentScene() != gameId || !connected(0)) return null;
            driver = ReadHmdProperty(1054); // Prop_ActualTrackingSystemName_String (the local driver).
            return ReadHmdProperty(1001); // Prop_ModelNumber_String.
        }

        private static string ReadHmdProperty(int property)
        {
            var value = new StringBuilder(256);
            int propertyError;
            getProperty(0, property, value, (uint)value.Capacity, out propertyError);
            return propertyError == 0 ? value.ToString() : null;
        }

        public static void Close()
        {
            if (serverId == 0) return;
            serverId = 0;
            VR_ShutdownInternal();
        }
    }
}
