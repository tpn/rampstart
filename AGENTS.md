# Adapt RampStart to a cockpit

Start with one simulator the pilot can already launch by hand. The first milestone is a button that opens it with the pilot's existing bindings and releases the session when they exit. Add one optional tool or controller integration at a time once that works.

## A prompt for your first session

> Read AGENTS.md. Help me set up RampStart for [simulator, edition and storefront]. I normally open it with [shortcut or executable]. My controls are [devices], and I use [native inputs, TARGET, HidHide, or other tools]. Build and self-test the launcher, then trace my first route. Use fake processes to test any code changes before we try my simulator.

## Configure before changing code

1. Record the pilot's known-working launch target, arguments, working directory, and final process name. Distinguish the simulator install folder from its user configuration folder. For example, DCS stores per-user controls in its active Saved Games tree. Keep the local paths and device identifiers in the pilot's settings.
2. Follow the [build and self-test instructions](README.md#build-from-source). The executable self-test verifies the embedded artwork and the real coordinator's file check against a disposable route. It requires neither a simulator nor connected hardware.
3. Use **Set up** on the chosen card. A standalone DCS install with a native stick, for example, only needs the pilot's DCS executable. Select **Save**, then **Check**. Use a confirmed final process name for a launcher that hands off to the game. Windows shortcut routes require that name. Direct executable routes can use their own process lifetime.
4. Try the native route with the pilot. Check an axis and a button in the simulator's input screen, then exit and verify a second session can start. Establish this baseline before enabling hardware integrations.

## Adapt the supplied controller pack

Work on one simulator and one device at a time. If the pilot uses the reference hardware, use the supplied pack as a starting point. For other hardware, retain their working native bindings and add only the integrations they need. [Pack contents and licenses](profiles/README.md)

1. **Map the local rig.** Record the simulator version, storefront, installation and per-user config folders, hardware models, and whether the game sees physical devices, a TARGET combined device, or both. Ask what the pilot wants to preserve. Back up the affected files outside the checkout. If HidHide is used, record its cloak state, inverse mode, device list and application list.
2. **Stage simulator bindings.** Start with an export from this PC. For DCS or BMS, run the included staging tool into a fresh folder, inspect its output, then have the pilot import or copy the approved files with the simulator and its launcher closed. DCS needs local device GUIDs. BMS needs the correct device capabilities and axis assignments for this installation. War Thunder provides separate full-real and autotrim presets. [Per-simulator procedure](profiles/simulator-input/README.md)
3. **Configure the G13.** Pick the matching BMS, DCS or War Thunder XML. Generate a local copy associated with the pilot's game executable, import it in Logitech Gaming Software, then select that XML under **Cockpit → Hardware**. The layout viewer reads assignments from XML; LGS runs the macros. For a DCS custom chord, change the matching simulator keyboard assignment as well. Test all three banks and thumb controls. [G13 setup](profiles/README.md#import-and-check-a-g13-layout)
4. **Configure TARGET.** Keep each simulator's complete TARGET directory together so its includes resolve. Compile the chosen `.tmc` with the pilot’s installed Script Editor. Under **Cockpit → Hardware**, choose **Select the included profile** and locate the local TARGET GUI. BMS, DCS and War Thunder use different receiver ports and telemetry producers. A custom lighting profile can leave the readiness port at zero if it has no listener. Close any active TARGET profile/editor before handing control to RampStart. [TARGET setup](profiles/README.md#run-a-target-profile)
5. **Add companion tools.** In **Tools**, locate each executable or trusted script. Supply the pilot's usual arguments, working directory, and the port their own server actually opens. Enable one tool, run **Check**, and test its startup and cleanup before enabling the next. A configured checkbox on a card controls that tool on the next launch. Use **Falcon BMS tools** for the supplied BMS presets. [Settings and lifetime rules](docs/COCKPIT.md)
6. **Verify with the pilot.** Save open controller edits, then try one axis, one button, a G13 bank change and any configured lamp action. Exit both the game and its launcher, compare controller visibility to the baseline, and inspect the session log. A passed file check or mock test cannot confirm a physical device mapping.

If the pilot already has a working blocking session script, the card accepts it as its `.ps1` launch target. Leave overlapping TARGET, Logitech and companion fields blank when that script already owns them. Keep custom files, device identifiers, screenshots with local paths, and route JSON in local storage.

For diagnosis, the coordinator can check a saved route independently of the UI. Use the route created by the selected card. The four IDs are `BMS`, `DCS`, `WarThunder`, and `MSFS2024`.

```powershell
$route = Join-Path $env:LOCALAPPDATA 'RampStart\routes\DCS.json'
powershell.exe -NoProfile -File .\runtime\Start-FlightSession.ps1 -Simulator DCS -SettingsPath $route -Action Check
```

Look for `"Status":"Ready"` and `"Mutated":false`. This confirms the coordinator can read and validate the local route. The pilot verifies any platform handoff and in-game input during the first live session.

## Where a change belongs

| Change | Files |
|---|---|
| Card, setup form, or UI feedback | [MainWindow.xaml](src/RampStart/MainWindow.xaml) and [MainWindow.xaml.cs](src/RampStart/MainWindow.xaml.cs) |
| Cockpit hardware and ordered startup tools | [CockpitWindow.cs](src/RampStart/CockpitWindow.cs) and [ToolsWindow.cs](src/RampStart/ToolsWindow.cs) |
| G13 layout or HOTAS diagram | [G13Window.cs](src/RampStart/G13Window.cs) reads LGS XML. [HotasWindow.cs](src/RampStart/HotasWindow.cs) uses BMS/DCS readers and optional local TARGET model data. |
| Saved fields or how WPF invokes PowerShell | The `Route` model, JSON storage, and coordinator invocation in [Launcher.cs](src/RampStart/Launcher.cs) |
| Prerequisites, arguments, active-game guard, session lock, process handoff, or exit handling | [Start-FlightSession.ps1](runtime/Start-FlightSession.ps1) and the [session fixtures](tests/Test-FlightSession.ps1) |
| Files shipped inside the executable | The explicit resource list in [RampStart.csproj](src/RampStart/RampStart.csproj). Rebuild the executable after editing the embedded script. |

To add a simulator, give it a stable ID in the card list, local settings path switch, and coordinator parameter list. Add its game process to the active-game guard and exercise both checking and launching through a synthetic executable. Use local settings for each installation's paths. The repository's `local/` directory is ignored if you need workspace scratch files.

## Verify optional integrations

Fresh routes leave hardware integration fields empty. Only enable features the pilot selected.

- [BMS Tacview](examples/BmsTacview.ps1) updates `g_bTacviewRealTime` and backs up the BMS user configuration when a change is needed. The Cockpit menu has separate choices to preserve, enable, or disable it. Its [test](tests/Test-BmsTacview.ps1) uses a temporary BMS tree.
- [TARGET and HidHide](examples/TargetHidHide.ps1) snapshots the global hiding switch, suspends it during TARGET transitions, and verifies restoration. Its [test](tests/Test-TargetHidHide.ps1) substitutes a fake driver. The route uses the pilot's existing flight-device lists.
- [FoxVox VR microphone switching](runtime/FoxVoxVrMic.ps1) follows BMS and applies per-app capture preferences only when selected. Its [test](tests/Test-FoxVoxVrMic.ps1) substitutes mock audio endpoints.

Run the full coordinator fixtures with simulators, BMS Launcher and TARGET closed. Run the relevant pack and viewer tests after changes.

```powershell
powershell.exe -NoProfile -File .\tests\Test-BmsTacview.ps1
powershell.exe -NoProfile -File .\tests\Test-TargetHidHide.ps1
powershell.exe -NoProfile -File .\tests\Test-FoxVoxVrMic.ps1
powershell.exe -NoProfile -File .\tests\Test-FlightSession.ps1
powershell.exe -NoProfile -File .\tests\Test-Profiles.ps1
powershell.exe -NoProfile -File .\tests\Test-SimulatorInputs.ps1
powershell.exe -NoProfile -File .\tests\Test-Maintenance.ps1
powershell.exe -NoProfile -File .\tests\Test-HotasViewer.ps1
```
