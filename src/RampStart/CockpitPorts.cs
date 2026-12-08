using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;

namespace RampStart
{
    internal static class CockpitPorts
    {
        // A listener can block the next launch even if its owning app has no window.
        // A port is diagnostic information only. It cannot identify a process to stop.
        internal static string[] Listening(IEnumerable<Route> routes)
        {
            var reports = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            try {
                var network = IPGlobalProperties.GetIPGlobalProperties();
                var tcp = new HashSet<int>(network.GetActiveTcpListeners().Where(e =>
                    IPAddress.IsLoopback(e.Address) || e.Address.Equals(IPAddress.Any) ||
                    e.Address.Equals(IPAddress.IPv6Any)).Select(e => e.Port));
                bool control = false;
                foreach (var route in routes) {
                    var target = route.TargetProfile;
                    if (target != null) {
                        foreach (var port in new[] { 2323, 29914, 29915, target.ReadyPort })
                            if (tcp.Contains(port)) reports.Add($"TARGET receiver port {port}/TCP is listening.");
                    }
                    foreach (var tool in route.Companions ?? Array.Empty<Companion>()) {
                        if (tool == null || !tool.Enabled) continue;
                        control |= tool.BmsRole == "Control";
                        var port = BmsToolCatalog.DashboardPort(tool);
                        if (tcp.Contains(port)) {
                            var label = string.IsNullOrWhiteSpace(tool.Name) ? "Startup tool" : tool.Name;
                            reports.Add($"{label} port {port}/TCP is listening.");
                        }
                    }
                }
                if (control)
                    foreach (var endpoint in network.GetActiveUdpListeners())
                        if (endpoint.Port == 9020 || endpoint.Port == 9022)
                            reports.Add($"BMS Control port {endpoint.Port}/UDP is in use.");
            } catch (NetworkInformationException ex) {
                reports.Add("Could not check cockpit ports. " + ex.Message);
            }
            return reports.ToArray();
        }
    }
}
