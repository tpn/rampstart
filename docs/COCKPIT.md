# Configure a cockpit

Start with a simulator you can launch by hand. Set up its card and run **Check** to verify the saved paths. For a native stick and pedals, that can be the entire setup. Each additional option below applies to one simulator card. [First launch](../README.md#set-up-your-first-simulator)

## Logitech G13 and TARGET

1. Extract the complete Windows ZIP into a folder you plan to keep. The profile includes live beside each TARGET entry point. Leave that directory structure intact.
2. In **Cockpit → Hardware**, choose **Select the included profile** for BMS, DCS or War Thunder. Confirm the TARGET GUI location. The button selects the matching receiver port and fills empty maintenance-script fields. To bring a different profile, browse to its own `.tmc` and set its port, or use zero when the script has no listener.
3. Choose **Logitech Gaming Software** if the session should start LGS. Import the matching G13 XML in LGS and associate it with the game executable. The XML field in RampStart selects what its viewer displays. Open **G13 layouts** to switch banks and inspect each assignment. [Import instructions](../profiles/README.md)
4. Save, use **Check**, then close any previous TARGET profile or editor and try a launch. TARGET starts before the other helpers. The default working directory for its x64/x86 executable is the enclosing TARGET installation. A nonzero readiness port waits for a local listener for up to 40 seconds.

| Card | Included TARGET entry point | Telemetry |
|---|---|---|
| BMS | `profiles/target/BMS/FalconBMS.tmc` | Port 2323. Locate a compatible BMS2Target bridge in **Tools** and set it to start with this card. |
| DCS | `profiles/target/DCS/TMHotasLEDSync.tmc` | Port 29914. Add the supplied Lua hook to the active DCS Saved Games `Scripts/Hooks` folder. |
| War Thunder | `profiles/target/WarThunder/WarThunder.tmc` | Port 29915. Add your Python 3 executable as a tool with the quoted full path to `telemetry_bridge.py` as its argument. Enable **Close the session-owned instance after flight**. |
| MSFS 2024 | Native controls by default | Use a local profile or session script if your own hardware needs one. |

Stock native routes leave visibility settings alone. For a rig that already uses HidHide, select its CLI and explicitly enable suspension. RampStart saves the cloak switch before TARGET starts, reapplies the original switch for flight and suspends it during teardown. It uses the pilot's existing device and application lists. If TARGET is still open, use **STOP PROFILE**, close it, and run the matching recovery action. Keep `%LOCALAPPDATA%\RampStart\target-hidhide-restore.json` until recovery succeeds.

## Startup tools and BMS options

**Tools** on each card manages an ordered list. The Falcon list offers BMS Companion, EZBoards, TrackIR, BMS Control, FoxVox, BMS2Target, BMS Cards, Tactical Vector, AeroGraph and HTML Briefing. Locate the installed program or trusted local PowerShell wrapper, enter its usual arguments, then **Save tool**. Items with a path appear as quick startup switches on the hangar card. **Start tool now** is a separate manual launch.

- **Reuse** matches an already-running executable by path. **Close after flight** applies only to a process started for this session. A persistent app can stay open. A bridge or watcher can be session-owned. Reuse is available for executables. Supply the actual Python interpreter to track a Python bridge.
- **Ready port** gates the next tool on a local TCP listener. Use zero to continue immediately. For BMS Companion, use the port in the installed Companion settings. Its preset uses 47474. After enabling browser access in Companion, **Copy tablet address** gives the LAN URL for a tablet on the same network.
- **BMS Launcher** opens before the game. Press its own **Launch** button when ready. The standard BMS launchers keep the RampStart controller session until both launcher and game close, so they can save bindings while the virtual devices still exist.
- **Tacview** in **Cockpit → Falcon BMS** offers preserve, enable and disable. Specify the Falcon root. An actual change backs up `User/Config/Falcon BMS User.cfg` to `User/Config/BackUp/RampStart`.
- **FoxVox** can be added as an executable companion. Supply the radio profile as a quoted argument and the FoxVox installation as its working directory. For opt-in SteamVR microphone switching, also select the FoxVox executable under **Cockpit → Falcon BMS**. The monitor supports PS VR2, Reverb G2 and Steam Frame, follows the configured BMS installation and restores the previous per-app capture preferences after the flight.

## Bindings, lamp tests and logs

Use **Cockpit → Bindings & maintenance** to select the BMS installation or DCS Saved Games folder. The HOTAS viewers read installed Warthog and Viper TQS bindings. With locally installed TARGET device models they can highlight the selected control and rotate the view. The binding list works without a compatible model. Stage the supplied sim inputs against a local export before applying them. [Simulator input staging](../profiles/simulator-input/README.md)

**Lights & recovery** runs the selected card's trusted blocking `.ps1` script as its own session. Close the simulator and TARGET first. The supplied BMS, DCS and War Thunder maintenance wrappers live in `profiles/maintenance`. These actions can change physical lamps or the saved cloak switch. **Check** only validates a launch route. [Maintenance setup](../profiles/README.md)

**Session logs** opens `%LOCALAPPDATA%\RampStart\logs`. Each launch, check, lamp test and restore gets a separate file. Read the final error and check a helper's own log if its readiness port never opened. Review logs before sharing them because they can contain local paths.

## Route JSON for custom launchers

The UI writes one file per card under `%LOCALAPPDATA%\RampStart\routes`. Existing four-field routes still work. Keep the actual JSON local. These are the fields to change in a fork or a copied route.

| Fields | Meaning |
|---|---|
| `Target`, `Arguments`, `WorkingDirectory`, `ProcessName` | A local executable, shortcut, or trusted blocking PowerShell session. A shortcut supplies its own arguments and working directory. Enter the final game process for a storefront handoff. |
| `TargetProfile` | Optional object with `Executable`, `Profile`, `WorkingDirectory`, `ReadyPort`, `SuspendHidHide` and `HidHideExecutable`. Omit the object for native inputs. |
| `LogitechExecutable`, `LogitechProfile` | Optional LGS executable and XML for the viewer. |
| `Companions` | Ordered array. Each entry accepts `Name`, `Enabled`, `Path`, `Arguments`, `WorkingDirectory`, `ReadyPort`, `ReuseExisting` and `CloseWithSession`. Disabled entries can be unconfigured. |
| `FalconRoot`, `DcsSavedGames`, `TargetModelDirectory` | Pilot-supplied folders for BMS, DCS profiles and optional TARGET models. |
| `EnableBmsTacview`, `FoxVoxVrMic`, `FoxVoxExecutable` | BMS-only settings. An omitted or null Tacview value preserves the pilot's setting. The mic monitor defaults off. |
| `LampTestScript`, `RestoreScript` | Local scripts for independent maintenance actions. |

After saving a route, validate it from the source checkout. The coordinator defaults to **Check**. For power users, supplying **Launch**, **LampTest** or **Restore** explicitly runs the corresponding live action.

```powershell
$route = Join-Path $env:LOCALAPPDATA 'RampStart\routes\BMS.json'
powershell.exe -NoProfile -File .\runtime\Start-FlightSession.ps1 -Simulator BMS -Action Check -SettingsPath $route
```
