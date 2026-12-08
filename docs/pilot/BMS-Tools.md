# Falcon BMS tools

Open **Falcon BMS tools** in the sidebar to use the apps installed on your flight sim PC. **Locate app** repairs a moved installation. The **⋯** button in the upper-right corner of each tool card opens its startup options. Use **Back to Falcon BMS tools** to return to the dashboard.

The dashboard lists the known tools even when you use only a few at startup. If you brought the previous launcher's `bms-tools.txt` into your local control library, **Setup guide** and **Connection help** open that copy.

## Compare campaign sortie scores

Open RampStart before flying and leave it open between sorties. Tracking follows the Falcon installation on your BMS card and works when you launch Falcon from another shortcut. Under **Falcon BMS tools → Campaign sortie history**, the newest observed campaign sortie appears first. **Analyze last sortie** checks the files now and highlights the latest observed campaign sortie for the current pilot and Falcon installation.

Find your flight by its debrief time, callsign, flight ID and mission type. **Career points** shows the change in the pilot’s campaign total for that sortie. A measured **0** means the total stayed the same. **Unknown** means RampStart could not attribute a score change to that flight.

RampStart pairs a new campaign debrief with a stable logbook update for exactly one campaign mission. It allows either file to arrive first and waits up to two minutes for its counterpart. Flights observed across a restart or a jump of several missions can appear with **Unknown** points. You can still grade those flights. If one file update never arrives, leave RampStart open as you exit Falcon so it can establish a fresh baseline for the next session.

The history shows every tracked campaign sortie, including ungraded flights. The text debrief omits the flight grade. To record it, click **Horrible**, **Poor**, **Average**, **Good** or **Excellent** on the sortie. Click another grade to correct it. RampStart stores scores and grades in `%LOCALAPPDATA%\RampStart\bms-sorties.json` and reads the Falcon files without changing them.

## Choose the planner for a flight

On a fresh setup, RampStart looks for `C:\Apps\Tactical Vector\mission-planner-rampstart.exe` first, then the standard Tactical Vector install. To select a custom build on an existing setup, choose **Locate app** on the Tactical Vector tool card. The flight card uses that saved executable.

On the Falcon BMS hangar card, choose **Active planner → Tactical Vector** and leave **BMS Companion** checked to use the iPad. When you launch the card, RampStart opens or reuses Tactical Vector and turns off Companion’s automatic EZBoards refresh before opening BMS. You can use **Briefing → Print** with the iPad connected and your Tactical Vector kneeboards in place. RampStart also skips starting its standalone EZBoards watcher for that flight.

RampStart restores Companion’s previous Print preference when the Falcon session ends, after both BMS and its launcher close. If the coordinator is interrupted, the next Falcon launch retries the restoration. The selector remembers your choice. Choose **Companion / WDP** to use your usual startup and Print settings on subsequent flights. Manual kneeboard exports in either planner still write to the cockpit pages.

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
