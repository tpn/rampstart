using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace RampStart
{
    // The primary desktop instance owns the sampler, even with the Falcon dashboard closed.
    internal sealed class BmsSortieMonitor : IDisposable
    {
        private readonly object sampling = new object();
        private readonly CancellationTokenSource stop = new CancellationTokenSource();
        private readonly Task loop;
        private readonly string routePath = Path.Combine(Launcher.DataDirectory, "routes", "BMS.json");
        private DateTime? routeStamp;
        private string falconRoot;
        private volatile string error;

        internal static BmsSortieMonitor Current { get; private set; }
        internal BmsSortieTracker Tracker { get; }
        internal string Status => error ?? Tracker.Status;

        internal BmsSortieMonitor()
        {
            Tracker = new BmsSortieTracker(Launcher.DataDirectory);
            Current = this;
            loop = Task.Run(async () => {
                while (!stop.IsCancellationRequested) {
                    Sample(false);
                    await Task.Delay(1000, stop.Token).ConfigureAwait(false);
                }
            });
        }

        internal async Task<string> AnalyzeAsync()
        {
            await Task.Run(() => Sample(true)).ConfigureAwait(false);
            // A second sample lets a completed logbook write pass the same stability
            // check as automatic tracking before the dashboard reveals the result.
            await Task.Delay(1000).ConfigureAwait(false);
            return await Task.Run(() => Sample(false)).ConfigureAwait(false);
        }

        private string Sample(bool analyze)
        {
            lock (sampling) {
                if (stop.IsCancellationRequested) return null;
                try {
                    var stamp = File.GetLastWriteTimeUtc(routePath);
                    if (analyze || stamp != routeStamp) {
                        falconRoot = Launcher.Load("BMS").FalconRoot;
                        routeStamp = stamp;
                    }
                    if (analyze) Tracker.Analyze(falconRoot);
                    else Tracker.Poll(falconRoot);
                    error = null;
                    return Tracker.LatestSortieId;
                }
                catch (Exception ex) { error = "Unable to check Falcon sortie scores. " + ex.Message; return null; }
            }
        }

        public void Dispose()
        {
            stop.Cancel();
            try { loop.GetAwaiter().GetResult(); }
            catch (OperationCanceledException) { }
            lock (sampling) {
                Current = null;
                stop.Dispose();
            }
        }
    }
}
