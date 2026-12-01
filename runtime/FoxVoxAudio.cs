using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace RampStart
{
    public static class FoxVoxAudio
    {
        private const string CapturePrefix = @"\\?\SWD#MMDEVAPI#";
        private const string CaptureInterface = "#{2eef81be-33fa-4800-9670-1cd474972c3f}";
        private const int CaptureFlow = 1;
        private enum MicrophoneProfile { ReverbG2, PsVr2, SteamFrame }

        // Windows persists a separate preference for console (0), multimedia (1), and
        // communications (2). A null HSTRING means the application follows the default.
        public static string GetCaptureEndpoint(int processId, int role)
        {
            return CaptureEndpoint(processId, role, false, null);
        }

        public static void SetCaptureEndpoint(int processId, int role, string endpointId)
        {
            if (!String.IsNullOrEmpty(endpointId) &&
                !(endpointId.StartsWith(CapturePrefix, StringComparison.OrdinalIgnoreCase) &&
                  endpointId.EndsWith(CaptureInterface, StringComparison.OrdinalIgnoreCase)))
                throw new ArgumentException("Expected a Windows capture endpoint interface path.", "endpointId");

            CaptureEndpoint(processId, role, true, endpointId);
        }

        // Windows.Media.Internal.AudioPolicyConfig uses the 21H2+ IInspectable ABI.
        // Slots 0..5 are IInspectable and 6..24 are audio policy methods preceding
        // Set/GetPersistedDefaultAudioEndpoint. Only the requested process and role are addressed.
        private static string CaptureEndpoint(int processId, int role, bool write, string endpointId)
        {
            if (processId <= 0) throw new ArgumentOutOfRangeException("processId");
            if (role < 0 || role > 2) throw new ArgumentOutOfRangeException("role");
            var iid = new Guid("ab3d4648-e242-459f-b02f-541c70306324");
            IntPtr className = IntPtr.Zero, factory = IntPtr.Zero, device = IntPtr.Zero;
            int init = RoInitialize(Thread.CurrentThread.GetApartmentState() == ApartmentState.STA ? 0 : 1);
            if (init != unchecked((int)0x80010106)) Marshal.ThrowExceptionForHR(init);
            try
            {
                const string classId = "Windows.Media.Internal.AudioPolicyConfig";
                Marshal.ThrowExceptionForHR(WindowsCreateString(classId, classId.Length, out className));
                Marshal.ThrowExceptionForHR(RoGetActivationFactory(className, ref iid, out factory));
                IntPtr table = Marshal.ReadIntPtr(factory);
                if (write)
                {
                    if (!String.IsNullOrEmpty(endpointId))
                        Marshal.ThrowExceptionForHR(WindowsCreateString(endpointId, endpointId.Length, out device));
                    var set = (SetPolicy)Marshal.GetDelegateForFunctionPointer(
                        Marshal.ReadIntPtr(table, 25 * IntPtr.Size), typeof(SetPolicy));
                    Marshal.ThrowExceptionForHR(set(factory, processId, CaptureFlow, role, device));
                    return null;
                }

                var get = (GetPolicy)Marshal.GetDelegateForFunctionPointer(
                    Marshal.ReadIntPtr(table, 26 * IntPtr.Size), typeof(GetPolicy));
                Marshal.ThrowExceptionForHR(get(factory, processId, CaptureFlow, role, out device));
                if (device == IntPtr.Zero) return null;
                int length;
                IntPtr chars = WindowsGetStringRawBuffer(device, out length);
                return length == 0 ? null : Marshal.PtrToStringUni(chars, length);
            }
            finally
            {
                if (device != IntPtr.Zero) WindowsDeleteString(device);
                if (factory != IntPtr.Zero) Marshal.Release(factory);
                if (className != IntPtr.Zero) WindowsDeleteString(className);
                if (init >= 0) RoUninitialize();
            }
        }

        public static string ResolveReverbG2CaptureEndpoint()
        {
            return ResolveHeadsetCaptureEndpoint("Reverb G2");
        }

        public static string ResolveHeadsetCaptureEndpoint(string headset)
        {
            MicrophoneProfile profile;
            if (String.Equals(headset, "Steam Frame", StringComparison.OrdinalIgnoreCase)) profile = MicrophoneProfile.SteamFrame;
            else if (String.Equals(headset, "PS VR2", StringComparison.OrdinalIgnoreCase)) profile = MicrophoneProfile.PsVr2;
            else if (String.Equals(headset, "Reverb G2", StringComparison.OrdinalIgnoreCase)) profile = MicrophoneProfile.ReverbG2;
            else return null;
            const string captureKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture";
            using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
            using (var capture = machine.OpenSubKey(captureKey))
            {
                if (capture == null) return null;
                string match = null;
                foreach (string endpointGuid in capture.GetSubKeyNames())
                {
                    using (var key = capture.OpenSubKey(endpointGuid))
                    {
                        // DEVICE_STATE_ACTIVE. Also check the live PnP tree because endpoint records persist.
                        if (key == null || !Object.Equals(key.GetValue("DeviceState"), 1)) continue;
                    }
                    string endpoint = "{0.0.1.00000000}." + endpointGuid;
                    if (!IsHeadsetMicrophone(endpoint, profile)) continue;
                    if (match != null) return null;
                    match = CapturePrefix + endpoint + CaptureInterface;
                }
                return match;
            }
        }

        private static bool IsHeadsetMicrophone(string endpoint, MicrophoneProfile profile)
        {
            uint node, audio, composite;
            if (CM_Locate_DevNodeW(out node, @"SWD\MMDEVAPI\" + endpoint, 0) != 0 ||
                CM_Get_Parent(out audio, node, 0) != 0) return false;

            // SteamVR delivers the wireless headset's input through Valve's virtual capture device.
            if (profile == MicrophoneProfile.SteamFrame) return DeviceIdStartsWith(audio, @"ROOT\SteamStreamingMicrophone\");
            if (CM_Get_Parent(out composite, audio, 0) != 0) return false;

            // Sony's PS VR2 exposes its microphone on interface 01 of the headset's USB composite device.
            if (profile == MicrophoneProfile.PsVr2) return DeviceIdStartsWith(audio, @"USB\VID_054C&PID_0CDE&MI_01\") &&
                DeviceIdStartsWith(composite, @"USB\VID_054C&PID_0CDE\");

            // The G2's audio function and OEM control interface share its physical USB 2 hub.
            // Checking both distinguishes this microphone from another Realtek device on the PC.
            uint hub;
            if (!DeviceIdStartsWith(audio, @"USB\VID_0BDA&PID_4C15&MI_00\") ||
                CM_Get_Parent(out hub, composite, 0) != 0 ||
                !DeviceIdStartsWith(hub, @"USB\VID_04B4&PID_6506\")) return false;

            uint child;
            if (CM_Get_Child(out child, hub, 0) != 0) return false;
            do
            {
                if (DeviceIdStartsWith(child, @"USB\VID_03F0&PID_0580\")) return true;
            } while (CM_Get_Sibling(out child, child, 0) == 0);
            return false;
        }

        private static bool DeviceIdStartsWith(uint node, string prefix)
        {
            var id = new StringBuilder(200); // MAX_DEVICE_ID_LEN, including the terminator
            return CM_Get_Device_IDW(node, id, id.Capacity, 0) == 0 &&
                id.ToString().StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
        }

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int GetPolicy(IntPtr factory, int processId, int flow, int role, out IntPtr device);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int SetPolicy(IntPtr factory, int processId, int flow, int role, IntPtr device);

        [DllImport("combase.dll")] private static extern int RoInitialize(int type);
        [DllImport("combase.dll")] private static extern void RoUninitialize();
        [DllImport("combase.dll")] private static extern int RoGetActivationFactory(IntPtr name, ref Guid iid, out IntPtr factory);
        [DllImport("combase.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int WindowsCreateString(string text, int length, out IntPtr hstring);
        [DllImport("combase.dll")] private static extern int WindowsDeleteString(IntPtr hstring);
        [DllImport("combase.dll")] private static extern IntPtr WindowsGetStringRawBuffer(IntPtr hstring, out int length);

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int CM_Locate_DevNodeW(out uint node, string instanceId, int flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int CM_Get_Device_IDW(uint node, StringBuilder buffer, int length, int flags);
        [DllImport("cfgmgr32.dll")] private static extern int CM_Get_Parent(out uint parent, uint node, int flags);
        [DllImport("cfgmgr32.dll")] private static extern int CM_Get_Child(out uint child, uint node, int flags);
        [DllImport("cfgmgr32.dll")] private static extern int CM_Get_Sibling(out uint sibling, uint node, int flags);
    }
}
