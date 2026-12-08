using System;
using System.IO;
using System.IO.MemoryMappedFiles;
using System.Security.AccessControl;
using System.Threading;

namespace RampStart
{
    internal sealed class FlightStopRequest : IDisposable
    {
        private const string DiscoveryName = @"Local\RampStart.ActiveLaunch";
        private const string FlightLock = @"Local\RampStart.FlightSession";
        private const string MaintenanceLock = @"Local\RampStart.TargetMaintenance";
        private readonly Guid launchId;
        private readonly EventWaitHandle stop;

        private FlightStopRequest(Guid launchId, EventWaitHandle stop)
        {
            this.launchId = launchId;
            this.stop = stop;
        }

        private static Guid ReadLaunchId()
        {
            try
            {
                using (var map = MemoryMappedFile.OpenExisting(DiscoveryName, MemoryMappedFileRights.Read))
                using (var view = map.CreateViewAccessor(0, 16, MemoryMappedFileAccess.Read))
                {
                    var bytes = new byte[16];
                    view.ReadArray(0, bytes, 0, bytes.Length);
                    return new Guid(bytes);
                }
            }
            catch (FileNotFoundException) { return Guid.Empty; }
        }

        internal static FlightStopRequest Find()
        {
            var id = ReadLaunchId();
            EventWaitHandle handle;
            if (id == Guid.Empty || !EventWaitHandle.TryOpenExisting(DiscoveryName + "." + id.ToString("N"), out handle))
                return null;
            return new FlightStopRequest(id, handle);
        }

        internal void Request() { stop.Set(); }
        internal bool IsFinished { get { return ReadLaunchId() != launchId; } }
        public void Dispose() { stop.Dispose(); }

        // Both mutexes are owned by the calling thread until it disposes the scope.
        internal static IDisposable TryBeginCleanup()
        {
            var scope = new CleanupScope();
            try
            {
                scope.Flight = TryAcquire(FlightLock);
                if (scope.Flight != null) scope.Maintenance = TryAcquire(MaintenanceLock);
                return scope.Maintenance == null ? null : scope;
            }
            finally { if (scope.Maintenance == null) scope.Dispose(); }
        }

        private static Mutex TryAcquire(string name)
        {
            var mutex = new Mutex(false, name);
            bool held = false;
            try
            {
                try { held = mutex.WaitOne(0); }
                catch (AbandonedMutexException) { held = true; }
                return held ? mutex : null;
            }
            finally { if (!held) mutex.Dispose(); }
        }

        private sealed class CleanupScope : IDisposable
        {
            public Mutex Flight, Maintenance;

            private static void Release(ref Mutex handle)
            {
                var mutex = handle;
                handle = null;
                if (mutex != null) using (mutex) mutex.ReleaseMutex();
            }

            public void Dispose()
            {
                try { Release(ref Maintenance); }
                finally { Release(ref Flight); }
            }
        }

        // Opening an existing lock briefly cannot compete with a coordinator acquiring it.
        // The coordinator and the previous launcher's helpers dispose their locks on exit.
        internal static bool SessionBusy()
        {
            foreach (var name in new[] { FlightLock, MaintenanceLock,
                @"Local\FlightSimLauncher.Session", @"Local\ViperFalconHidHideSession" })
            {
                try {
                    Mutex mutex;
                    if (Mutex.TryOpenExisting(name, MutexRights.Synchronize, out mutex)) {
                        mutex.Dispose();
                        return true;
                    }
                } catch (UnauthorizedAccessException) { return true; }
            }
            return false;
        }
    }
}
