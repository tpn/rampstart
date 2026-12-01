# Cockpit profiles

These optional files reproduce the controller side of the reference cockpit. You can use an individual device profile with a simulator you already launch by hand. RampStart's stock simulator buttons leave installed profiles and device visibility settings alone. Export your current controls before importing replacements. Keep the receiver, input bindings and game edition paired when testing.

| Software | Profile to open | What it controls |
|---|---|---|
| Logitech Gaming Software 9.x, G13 | [BMS](logitech-g13/BMS.xml), [DCS F-16C](logitech-g13/DCS.xml), [War Thunder](logitech-g13/WarThunder.xml) | 29 positions in each of three banks, including the thumb controls |
| Thrustmaster TARGET Script Editor | [BMS](target/BMS/FalconBMS.tmc) | Combined Viper TQS and MFD mappings, paddle shift, axes and panel lighting |
| Thrustmaster TARGET Script Editor | [DCS](target/DCS/TMHotasLEDSync.tmc) | Native joystick inputs, paddle modifier, keyboard shortcuts and aircraft lamps |
| Thrustmaster TARGET Script Editor | [War Thunder](target/WarThunder/WarThunder.tmc) | Native joystick inputs and a gear/airbrake LED receiver |
| NaturalPoint TrackIR 5 | [RampStart Cockpit](trackir/RampStart%20Cockpit.xml) | An original six-axis curve, F9 pause, F12 center and F7 precision |
| Foxy for HOTAS Cougar | [View hat joystick program](foxy/RampStart-View.tmj) and [macro file](foxy/RampStart-View.tmm) | An original four-direction head-tracking hat for pause and center |

## Import and check a G13 layout

Use Logitech Gaming Software's G13 profile view and choose **Import**. Select one of the three XML files. On the profile's **Properties** screen add the actual game executable as its association. You can also generate a copy with the executable association already set. Run from the folder containing `profiles`. Replace the example executable path with yours.

```powershell
.\profiles\logitech-g13\New-LocalG13Profile.ps1 -Simulator DCS -GameExe 'C:\Games\DCS World\bin\DCS.exe'
```

Import the path the command prints. It writes to `local\logitech-g13\` by default. An executable association lets LGS switch automatically when the game receives focus. Test the three M buttons and the thumb directions. Use the RampStart G13 viewer or LGS's assignment editor to inspect each button's command before trying it in the sim.

The BMS and DCS layouts use M1 primarily for the keypad, M2 for systems and M3 for auxiliary controls. Unused positions send no keystroke. DCS uses its F-16C keyboard diff for the custom chords. Its LGS script cycles explicit switch detents and distinguishes a tap from a 400 ms hold for panel brightness. The cycle resets when the LGS profile switches. War Thunder repeats the same 29 assignments in all three banks. Its in-game preset must recognize the emitted chords. [Companion simulator bindings](simulator-input/)

## Run a TARGET profile

Keep each simulator's directory together. Install Thrustmaster TARGET locally. The DCS and War Thunder receivers check for version 3.0.25.603 or newer. In TARGET Script Editor, open the selected `.tmc` and compile it. Start it with **Run** and check the device list in the TARGET console, then start the simulator. Stop the profile in TARGET when you finish. Only one TARGET profile should control a device at a time.

The included exporters and lamp tests connect on this PC. TARGET's callback API takes a port and the vendor runtime chooses the listening interface. Keep inbound connections from other machines blocked for these ports in Windows Firewall.

- **BMS** uses its own `FalconBMS.ttm` and `usb_keyboard.ttm` alongside the main script. The physical Warthog stick is excluded from the combined device. In BMS Launcher check which axes use the native stick, combined device and pedals on your machine. Use a compatible BMS2Target installation configured for this profile's port 2323 if you want simulator-driven lamps. Control mapping can be checked separately.
- **DCS** uses a virtual keyboard for selected TQS gestures. The other physical button and axis bindings remain native. The TQS paddle sends F13, so the DCS modifier must match. To add lamp telemetry, copy [the Lua hook](target/DCS/RampStart-TQS-LEDs.lua) into the `Scripts\Hooks` directory of your DCS Saved Games folder. Use one lamp exporter on port 29914. Where an older copy of this hook exists, back it up and remove the duplicate before enabling this one. The hook supplies F-16, Hornet and Tomcat lamp data when the module and session allow telemetry.
- **War Thunder** uses a separate receiver on port 29915. Add the [Windows PowerShell bridge](target/WarThunder/Start-TelemetryBridge.ps1) as a startup tool with **Close after flight** or use the [Python version](target/WarThunder/telemetry_bridge.py). Both read the game’s local map, gear and airbrake state. Try gear and airbrake in a test flight.

## Connect the maintenance buttons

In a simulator card's cockpit settings select your installed `TARGETGUI.exe` and its TARGET profile. For the **Lamp test script** and **Controller restore script** fields, browse to the corresponding scripts below. Save the settings. Start **Lamp test** with the simulators, flight bridges, TARGET profile and Script Editor closed.

| Simulator card | Lamp test script | Controller restore script |
|---|---|---|
| BMS | [BMS-LampTest.ps1](maintenance/BMS-LampTest.ps1) | [BMS-Restore.ps1](maintenance/BMS-Restore.ps1) |
| DCS | [DCS-LampTest.ps1](maintenance/DCS-LampTest.ps1) | [DCS-Restore.ps1](maintenance/DCS-Restore.ps1) |
| War Thunder | [WarThunder-LampTest.ps1](maintenance/WarThunder-LampTest.ps1) | [WarThunder-Restore.ps1](maintenance/WarThunder-Restore.ps1) |
| MSFS 2024 | No supplied lamp test | [MSFS2024-Restore.ps1](maintenance/MSFS2024-Restore.ps1) |

Each test opens the card's selected TARGET profile, verifies that the listener on its configured port belongs to that receiver, then clears the lamps and closes TARGET. Older cards without a selected profile use the shipped entry point. The BMS test cycles the bar for 90 seconds. DCS sweeps in 20% steps and shows the final indicator pattern for two seconds. War Thunder uses 25% steps. Check the physical lamps during the sweep. A custom receiver must understand the same lamp messages or supply its own maintenance script. If TARGET remains open, choose **STOP PROFILE** and close its window.

**Controller restore** reads the local recovery journal. Cloak-only transitions restore the saved switch. Full flight policies restore inverse mode and the device and application lists too. Close TARGET and the simulator before restoring. A clean session has no pending journal.

You can also run the configured card action through the coordinator in a source checkout. Selecting `Restore` in place of `LampTest` uses the same route and session lock.

```powershell
$route = Join-Path $env:LOCALAPPDATA 'RampStart\routes\DCS.json'
powershell.exe -NoProfile -File .\runtime\Start-FlightSession.ps1 -Simulator DCS -Action LampTest -SettingsPath $route
```

## TrackIR and legacy Cougar

To recreate the reference cockpit’s custom F-16 or Tornado settings, run the [TrackIR profile generator](trackir/New-LocalTrackIRProfile.ps1) with `-Preset F-16` or `-Preset Tornado`. It builds the new file from your installed factory Default. [Pilot guide and local reference library](../docs/pilot/Controls.md)

Close TrackIR and copy `RampStart Cockpit.xml` into your TrackIR 5 user `Profiles` folder, normally `%APPDATA%\NaturalPoint\TrackIR 5\Profiles`. Restart TrackIR, select **RampStart Cockpit** in the profile list, and assign it to the simulator in **Titles** if desired. Check F12 centering and F9 pause in the head preview.

For a Cougar, open `RampStart-View.tmj` in Foxy alongside `RampStart-View.tmm`. Compile in Foxy first. The H4 hat's up/left directions send F9 and down/right send F12. Select the program in the Cougar software only when ready to replace the active controller program.

Two historical Cougar families used Red Dog's Real F-16 HOTAS and Jagstang's F4AF programs. Their third-party headers identify the authors. If you already have one of these full profiles, build a local copy from your joystick file. The builder follows the program's sibling `USE MDEF` macro and `USE PROFILE` calibration references. Pass a support folder when those files are stored separately. It includes adjacent optional Foxy illustrations and readmes when available and writes a new folder under `local\foxy`. Open the resulting joystick file in Foxy.

```powershell
.\profiles\foxy\New-LocalFoxyPack.ps1 -JoystickFile 'C:\Cougar\Programs\f4-bms.tmj' -SupportDirectory 'C:\Cougar\Calibration'
```

## Verification and licensing

The hardware-free profile tests check the G13 banks, keys and script references, TARGET includes, TrackIR curves, local profile builders and Foxy companion files. The maintenance fixtures check lamp frames over loopback, process ownership and recovery with a fake HidHide CLI. On an installed rig, test one view control and one axis before checking the rest of a layout. The DCS and War Thunder TARGET packs use GPLv3. The BMS TARGET sources, G13 layouts, TrackIR and view-hat profiles, maintenance scripts and local builders use the repository's MIT license. [Profile tests](../tests/Test-Profiles.ps1) · [Maintenance tests](../tests/Test-Maintenance.ps1) · [TARGET credits and licenses](target/NOTICE.md)
