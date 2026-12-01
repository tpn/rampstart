# Pilot controls

## Logitech G13

Open **G13 layouts**, choose the simulator and select M1, M2 or M3. The rows follow the keypad’s physical layout. Hover over a tile to see the macro name and keystrokes from the selected Logitech Gaming Software export. A pilot who uses a different layout can select their own XML with **Profile & print → Choose local profile**.

**Profile & print → Printable sheets** opens a local, ink-friendly page with one bank per sheet. Use the browser’s Print command to select a printer, save a PDF or print a single bank. After editing a binding in LGS, export the XML again and reopen the sheets to see the change.

For the stock profiles, choose a simulator under **Control library → Setup guides, print sheets and personal references → Included sheets** and select **Open PDF**. The same three-page sheets are in the checkout and release ZIP. Pages 1, 2 and 3 match M1, M2 and M3. War Thunder deliberately repeats the same layout on all three banks. [Falcon BMS](g13/BMS.pdf) · [DCS World](g13/DCS.pdf) · [War Thunder](g13/WarThunder.pdf)

To update the published sheets after editing the stock profiles or their captions, rebuild the launcher, then run `.\tools\New-PrintableReferences.ps1` from the checkout. The script uses the launcher's printable layout and a local Edge or Chrome installation. It also prints the editable [FoxVox audio check](Radio-setup.html) to a [one-page PDF](Radio-setup.pdf).

## Falcon BMS

Open **BMS HOTAS** and select the stick, throttle or panel. The list reads the F-16 device bindings in the BMS installation selected on the card. The throttle diagram combines those assignments with the selected TARGET script. Select a knob on the list to check its mapping. The reference TARGET profile reverses the Viper TQS MAN RNG and ANT ELEV axes. Check their direction on the simulator’s input screen with your own calibration.

In Launcher V3, move the Warthog stick and check pitch and roll on its physical device. Move the combined throttle through idle and advance each pedal separately. Check the left and right wheel brake bars both release at rest. Save the calibration with the same devices visible that you plan to use in flight. Leave the TARGET device active until Launcher V3 exits and finishes saving.

## DCS World

Open **DCS HOTAS** and select the aircraft you are flying. The viewer reads that aircraft’s files in your active Saved Games folder. The supplied mappings cover the F-16C, F/A-18C and both F-14 pilot profiles. Check a control in both its normal and paddle layers. In the included profile the paddle changes the speed wheel to TrackIR center and pause. If a binding differs from your DCS Controls screen, check the aircraft, the device column and the TARGET profile selected on the DCS card.

### F-16C

Select **F-16C_50** in the viewer. In DCS **Options → Controls → Axis Commands**, move pitch, roll, thrust and each toe brake independently. Clear duplicate assignments in other device columns after saving your own bindings. The G13’s custom chords use this aircraft’s keyboard diff. If G1 pauses TrackIR but the keypad has no effect in the aircraft, check the active LGS game association and the F-16C keyboard diff.

### Hornet and Tomcat

Choose **FA-18C_hornet**, **F-14** or **F-14BU** in the viewer. The Tomcat layouts cover the pilot seat. In the Hornet TQS column, look up **Landing Gear Control Handle** and **FLAP Switch**. In the Tomcat TQS column, look up **Gears Up**, **Gears Down**, **Flaps Up** and **Flaps Down**. These are separate directional assignments. Test both positions, then check the paired pedal brake axes. If shifted actions fail across these modules, check that the TQS paddle produces F13 and the module has its saved modifier. Stage each module from its own Saved Games export. [Module and device staging guide](../../profiles/simulator-input/README.md)

## War Thunder

Match the **Full-real** or **Realistic-autotrim** preset to the controls you intend to use. Check steering, pitch, roll, throttle, gear and view controls in a test flight. A different device order can change an axis or button assignment. The G13 viewer and printable sheets show the keypad assignments for the selected XML.

Export your current preset in **Controls** before importing either aircraft preset. For a quick cross-check, use G1 and G2 for TrackIR pause and center. Check the gear and airbrake commands in Controls before trying them in the simulator. If a keypad shortcut works but a HOTAS button operates a different control, check the controller order and assign the button again in game. If the control moves in the simulator but its panel lamp stays dark, check the War Thunder telemetry bridge and TARGET receiver separately. [Telemetry setup](../../profiles/README.md#run-a-target-profile)

## BMS upgrade checks

Before a BMS update, export the controller bindings and save the TARGET folder and existing `User\Config` outside the installation. After updating, open Launcher V3 once, verify that the stick, throttle and pedals still appear, and check their axes in its controller settings. If BMS moved, update the Falcon folder and launcher executable in RampStart. Use **Check** before starting a session. The library opens the original installation-specific upgrade report when the pilot imports it.

## BMS speedbrake and feedback

With the pilot present and BMS closed, use **BMS lights** to check the TQS indicators. The sweep tests the TARGET connection and panel independently of simulator telemetry. In BMS, confirm the selected throttle binding moves the virtual speedbrake. If the control works but the lamp does not follow, verify the BMS2Target startup selection, its receiver port and the selected TARGET profile. The cockpit reference uses port 2323.

## Hardware and simulator support

The reference cockpit pairs Falcon BMS, DCS and War Thunder with TARGET and a Logitech G13. MSFS 2024 uses native controller inputs. Lamp tests are available for the three TARGET routes. DCS requires its Saved Games hook for in-game feedback, and War Thunder uses its local telemetry bridge. The Falcon dashboard controls the optional BMS tools and FoxVox library.

**Check** verifies configured files and settings. It cannot verify that an axis moves in the right direction, an indicator lights, a microphone recognizes speech, or a simulator releases a controller on exit. Check those on the actual rig after changing profiles or updating a simulator.

## Personal guides, TrackIR and Cougar

When migrating the reference cockpit, supply the previous checkout with the restore command's `-LegacyLibraryRoot` option. The library's simulator buttons will open the pilot's saved guide if one is available. Historical upgrade reports, installed mappings and equipment notes are kept in the local RampStart data folder.

Use **Add files** in the control library to link a trusted local guide, printable sheet, TrackIR XML or Foxy program. **Open reference** displays a text profile or opens a document in its Windows viewer. **Remove link** removes the library entry. The original file remains at its existing location. Paths are saved in the Windows user’s RampStart application data.

If you also have guides from the previous launcher, run the following from the RampStart clone and choose its local docs folder when prompted. The importer also finds the profiles in the standard TrackIR 5 user folder. Supply `-TrackIRDirectory` for another installation and `-CougarDirectory` for a folder containing your own Foxy joystick programs. You can run it again after adding profiles.

```powershell
$referenceFolder = Read-Host 'Path to the original launcher docs folder'
.\tools\Import-LocalPilotReferences.ps1 -ReferenceDirectory $referenceFolder
```

Select your active curve inside TrackIR using **Profiles** and the simulator’s **Titles** assignment. RampStart starts the TrackIR application as a companion. The reference rig uses TrackIR’s five stock profiles and two cockpit variants. To recreate the F-16 or Tornado variant from your installed factory Default, stage one of these XML files. For a custom installation, supply `-BaseProfile` with the full path to the factory `default.xml`.

```powershell
.\profiles\trackir\New-LocalTrackIRProfile.ps1 -Preset F-16
.\profiles\trackir\New-LocalTrackIRProfile.ps1 -Preset Tornado
```

The F-16 variant changes the yaw and pitch curves. The Tornado variant keeps the Default curves and drops the profile-switch hotkey. The command writes to `local\trackir` and preserves any existing file. To try a staged profile, close TrackIR, copy the new XML to its user Profiles folder, restart TrackIR and select the new profile. Re-select the original to revert.

To stage a historical Cougar program, use `profiles\foxy\New-LocalFoxyPack.ps1 -JoystickFile <your .tmj path>` with its local macro and calibration files. Review the staged pack before opening it in Foxy. [Device setup and profile instructions](../../profiles/README.md)

## Check a controller on the bench

With Python 3 installed on Windows, list the game controllers that DirectInput currently sees. To record a short sample, choose the exact name from the list and a new output file. Move one axis or press one button at a time. Use the numbered index from `--list` with `--index` if two controllers share a name.

```powershell
py -3 .\tools\Capture-Controller.py --list
$sample = Join-Path $env:TEMP ("RampStart-input-" + [guid]::NewGuid() + ".jsonl")
py -3 .\tools\Capture-Controller.py --device "Thrustmaster Combined" --seconds 20 --output $sample
Get-Content -LiteralPath $sample
```

The recorder uses nonexclusive access and writes elapsed time, eight axis slots and pressed button numbers when the state changes. Check the movement direction in both this sample and the simulator's input screen when diagnosing an inverted axis.
