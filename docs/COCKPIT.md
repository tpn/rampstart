# Configure a cockpit

Start with a simulator you can launch by hand. Open the card’s **⋯** menu for **Configure**, **Cockpit**, **Tools** and **Check**. Set up the card and run **Check** to verify the saved paths. For a native stick and pedals, that can be the entire setup. Each additional option below applies to one simulator card. [First launch](../README.md#set-up-your-first-simulator)

## Logitech G13 and TARGET

1. Extract the complete Windows ZIP into a folder you plan to keep. The profile includes live beside each TARGET entry point. Leave that directory structure intact.
2. In **Cockpit → Hardware**, choose **Select the included profile** for BMS, DCS or War Thunder. Confirm the TARGET GUI location. The button selects the matching receiver port and fills empty maintenance-script fields. To bring a different profile, browse to its own `.tmc` and set its port, or use zero when the script has no listener.
3. Choose **Logitech Gaming Software** if the session should start LGS. Import the matching G13 XML in LGS and associate it with the game executable. The XML field in RampStart selects what its viewer displays. Open **G13 layouts** to switch banks and inspect each assignment. [Import instructions](../profiles/README.md)
4. Save, use **Check**, then close any previous TARGET profile or editor and try a launch. When enabled, Logitech Gaming Software starts first, followed by TARGET and the startup tools. The default working directory for its x64/x86 executable is the enclosing TARGET installation. A nonzero readiness port waits for a local listener for up to 40 seconds.

| Card | Included TARGET entry point | Telemetry |
|---|---|---|
| BMS | `profiles/target/BMS/FalconBMS.tmc` | Port 2323. Locate a compatible BMS2Target bridge in **Tools** and set it to start with this card. |
| DCS | `profiles/target/DCS/TMHotasLEDSync.tmc` | Port 29914. Add the supplied Lua hook to the active DCS Saved Games `Scripts/Hooks` folder. |
| War Thunder | `profiles/target/WarThunder/WarThunder.tmc` | Port 29915. Add `Start-TelemetryBridge.ps1` from that directory as a startup tool and enable **Close after flight**. The adjacent Python bridge is also available. |
| MSFS 2024 | Native controls by default | Use a local profile or session script if your own hardware needs one. |

## Controller visibility and recovery

By default each game sees its existing devices. For cloak-only TARGET transitions, enable **Suspend HidHide** under **Hardware**. A rig that needs different devices visible during a flight can use **Controller visibility** on any card, including native MSFS. Select the local CLI and provide the application paths, device instances and optional USB product IDs to rediscover. Choose inverse mode and Store package detection to match the pilot’s working configuration.

The full policy saves both lists and both switches before changing HidHide. RampStart applies the flight policy after TARGET becomes ready, then restores the saved state at the end. An interrupted session leaves a recovery journal in local app data. Close TARGET and the simulator, then choose **Restore controllers** in the hangar. This also recovers the previous launcher's Falcon device lists and TARGET cloak setting, in their original order. Keep the journals until recovery succeeds. The optional switching controls can close a stale BMS launcher or TARGET GUI. Closing the Script Editor requires its own setting and can discard unsaved work.

If a launch is blocked after the flight window disappears, choose **Stop cockpit apps…** beside **Restore controllers**. Review the app names and process IDs. The list includes background simulators, BMS Launcher, TARGET and matching tools from your saved cards, including companions you normally keep open. Save any open edits before confirming. RampStart asks each app to close and force-stops it if necessary.

RampStart gives the flight coordinator time to clean up after the game and launcher exit. If a blocking session script is still running, let it finish or close it and scan again. The hangar shows remaining apps, occupied readiness ports and pending controller recovery. **Details** has the individual results and **View session log** opens the saved stop report. A port can belong to a shared driver service. If the TARGET receiver port stays open, stop the profile in TARGET. Once the flight session has ended, use **Restore controllers** if the hangar shows a saved recovery state.

## Startup tools and BMS options

**Tools** manages startup order, working directories, arguments, readiness and cleanup. Open **Falcon BMS tools** for its mission dashboard. **Find installed tools** detects local applications, the FoxVox radio shortcut and Companion settings. The dashboard offers refreshed status, tablet and browser actions, an EZBoards refresh with a completion log, and AeroGraph layout and log shortcuts. The **⋯** button on each tool opens its configuration. [FoxVox setup](pilot/FoxVox.md)

- **Reuse** matches an already-running executable by path. **Close after flight** applies only to a process started for this session. A persistent app can stay open. A bridge or watcher can be session-owned. Reuse is available for executables. Supply the actual Python interpreter to track a Python bridge.
- **Ready port** waits for a TCP listener for a generic companion. The Falcon dashboard also checks that the Companion or Briefing web interface responds and that BMS Control owns its two expected UDP ports. The tablet address uses the local network and configured Companion port.
- **BMS Launcher** opens before the game. Press its own **Launch** button when ready. The standard BMS launchers keep the RampStart controller session until both launcher and game close, so they can save bindings while the virtual devices still exist.
- **Tacview** in **Cockpit → Falcon BMS** offers preserve, enable and disable. Specify the Falcon root. An actual change backs up `User/Config/Falcon BMS User.cfg` to `User/Config/BackUp/RampStart`.
- **FoxVox** can use your existing radio shortcut or a selected executable and local `.fvx` profile. Its optional SteamVR monitor follows the active headset and restores per-app microphone preferences afterwards. **Follow the FoxVox startup checkbox** couples microphone switching to that tool’s startup choice. [Setup and microphone checks](pilot/FoxVox.md)

## Bindings, lamp tests and logs

During a stock TARGET session, RampStart records the listener process and its creation time when the receiver opens. It checks that identity again before sending the final lamp-clear message. Some installations run the interpreter through the Thrustmaster service. If Windows identifies that software but cannot link its listener to the selected profile, the flight can continue with its usual bridge and RampStart logs why it skipped the clear message. Lamp tests require a verified receiver. If TARGET or its receiver remains active on exit, close the profile before using controller recovery.

Use **Cockpit → Bindings & maintenance** to select the BMS installation or DCS Saved Games folder. The HOTAS viewers read installed Warthog and Viper TQS bindings. With locally installed TARGET device models they can highlight the selected control and rotate the view. The binding list works without a compatible model. Stage the supplied sim inputs against a local export before applying them. [Simulator input staging](../profiles/simulator-input/README.md)

The **BMS lights**, **DCS lights**, **WT lights** and **Restore controllers** buttons in the hangar run the configured maintenance actions independently of a flight. BMS, DCS and War Thunder include lamp sweeps. All four cards support recovery. A saved journal also enables recovery on a saved card without a dedicated restore script. **Check** validates the route without touching devices. [Maintenance setup](../profiles/README.md)

**Session logs** opens `%LOCALAPPDATA%\RampStart\logs`. Each launch, check, lamp test and restore gets a separate file. Read the final error and check a helper's own log if its readiness port never opened. Review logs before sharing them because they can contain local paths.

## Route JSON for custom launchers

The UI writes one file per card under `%LOCALAPPDATA%\RampStart\routes`. Existing four-field routes still work. Keep the actual JSON local. These are the fields to change in a fork or a copied route.

| Fields | Meaning |
|---|---|
| `Target`, `Arguments`, `WorkingDirectory`, `ProcessName` | A local executable, shortcut, or trusted blocking PowerShell session. A shortcut supplies its own arguments and working directory. Enter the final game process for a storefront handoff. |
| `TargetProfile` | Optional object with `Executable`, `Profile`, `WorkingDirectory`, `ReadyPort`, `SuspendHidHide` and `HidHideExecutable`. Omit the object for native inputs. |
| `HidHideFlight` | Optional full policy with `Executable`, `Inverse`, `Applications`, `Devices`, `Products` and `IncludeMsfsStore`. Omit to use existing lists. |
| `CloseStaleLaunchers`, `CloseTargetEditor` | Opt-in switching preferences. Both default off on new routes. |
| `LogitechExecutable`, `LogitechProfile` | Optional LGS executable and XML for the viewer. |
| `Companions` | Ordered array of tools with paths, arguments, working directory, readiness, reuse and session ownership. `BmsRole` enables the named Falcon integration. Detected Companion tools use `FollowCompanionPort` to read the installed server port. FoxVox can store its local `FoxVoxShortcut`. |
| `FalconRoot`, `DcsSavedGames`, `TargetModelDirectory` | Pilot-supplied folders for BMS, DCS profiles and optional TARGET models. |
| `EnableBmsTacview`, `FoxVoxVrMic`, `FoxVoxMicFollowsTool`, `FoxVoxExecutable`, `RadioReference` | Falcon-only settings. An omitted Tacview value preserves BMS settings. The radio reference is a local document path. |
| `LampTestScript`, `RestoreScript` | Local scripts for independent maintenance actions. |

After saving a route, validate it from the source checkout. The coordinator defaults to **Check**. For power users, supplying **Launch**, **LampTest** or **Restore** explicitly runs the corresponding live action.

```powershell
$route = Join-Path $env:LOCALAPPDATA 'RampStart\routes\BMS.json'
powershell.exe -NoProfile -File .\runtime\Start-FlightSession.ps1 -Simulator BMS -Action Check -SettingsPath $route
```
