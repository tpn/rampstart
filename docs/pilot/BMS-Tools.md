# Falcon BMS tools

Open **Falcon BMS tools** in the sidebar to use the apps installed on your flight sim PC. **Locate app** repairs a moved installation. The **⋯** button in the upper-right corner of each tool card opens its startup options. Use **Back to Falcon BMS tools** to return to the dashboard.

The dashboard lists the known tools even when you use only a few at startup. If you brought the previous launcher's `bms-tools.txt` into your local control library, **Setup guide** and **Connection help** open that copy.

## Connect an iPad to BMS Companion

1. Choose **Open Companion**. RampStart starts or reuses the configured Companion executable and waits for its local web interface. Confirm that the mission dashboard opens in the PC browser.
2. Connect the tablet to the same local network as the flight sim PC. Open the address shown under **Your iPad connection** in Safari. The address bar in the PC browser may show a loopback address that works only on the PC. **Copy iPad address** copies the network address displayed in RampStart.
3. Use Safari’s **Share → Add to Home Screen** for quick access. The PC needs to be awake with Companion running while the tablet is connected.

If the PC browser cannot connect, open **⋯** on the Companion card and check its executable, then compare the port with Companion’s bridge settings. Enable **Follow the HTTP port in BMS Companion’s bridge settings** when Companion controls the port. If the PC browser works and the tablet cannot connect, check that Companion allows LAN access, the selected address belongs to the active LAN adapter, and the tablet’s Wi-Fi network allows it to reach the PC. Choose **Refresh status** after a network change.

## Open apps and check their output

**Launch** opens the tool on demand. Its startup checkbox determines whether the Falcon card starts it automatically. **Open browser** on HTML Briefing starts its local web interface. **Project** opens the publisher’s project page. **Open folder** opens the selected installation directory.

For EZBoards, **Refresh kneeboards** runs a one-time update. With the watcher already running, save the DTC and use **Briefing → Print** inside BMS. **View status** opens the generator’s status file. **Edit layout** opens its configuration in a text editor.

For AeroGraph, **Open binder** brings its desktop binder forward. **View log** and **Edit layout** open the local generation log and layout file. For BMS Control, **Server log** opens the output from the locally launched server.

**Radio calls · print sheet** opens the PDF selected for your cockpit. Use **Choose radio PDF** to attach a different local reference. With the included audio setup sheet, the button reads **Radio setup · print sheet**.
