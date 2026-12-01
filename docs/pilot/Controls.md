# Pilot controls

## Logitech G13

Open **G13 layouts**, choose the simulator and select M1, M2 or M3. The rows follow the keypad’s physical layout. Hover over a tile to see the macro name and keystrokes from the selected Logitech Gaming Software export. A pilot who uses a different layout can select their own XML with **Choose profile**.

**Printable sheets** opens a local, ink-friendly page with one bank per sheet. Use the browser’s Print command to select a printer, save a PDF or print a single bank. After editing a binding in LGS, export the XML again and reopen the sheets to see the change.

## Falcon BMS

Open **BMS HOTAS** and select the stick, throttle or panel. The list reads the F-16 device bindings in the BMS installation selected on the card. The throttle diagram combines those assignments with the selected TARGET script. Select a knob on the list to check its mapping. The reference TARGET profile reverses the Viper TQS MAN RNG and ANT ELEV axes. Check their direction on the simulator’s input screen with your own calibration.

## DCS World

Open **DCS HOTAS** and select the aircraft you are flying. The viewer reads that aircraft’s files in your active Saved Games folder. The supplied mappings cover the F-16C, F/A-18C and both F-14 pilot profiles. Check a control in both its normal and paddle layers. In the included profile the paddle changes the speed wheel to TrackIR center and pause. If a binding differs from your DCS Controls screen, check the aircraft, the device column and the TARGET profile selected on the DCS card.

## War Thunder

Match the **Full-real** or **Realistic-autotrim** preset to the controls you intend to use. Check steering, pitch, roll, throttle, gear and view controls in a test flight. A different device order can change an axis or button assignment. The G13 viewer and printable sheets show the keypad assignments for the selected XML.

## Personal guides, TrackIR and Cougar

Use **Add files** in the control library to link a trusted local guide, printable sheet, TrackIR XML or Foxy program. **Open reference** displays a text profile or opens a document in its Windows viewer. **Remove link** removes the library entry. The original file remains at its existing location. Paths are saved in the Windows user’s RampStart application data.

To link the previous launcher’s pilot guides and sheets, run the following from the RampStart clone and choose its local docs folder when prompted. The importer also finds the profiles in the standard TrackIR 5 user folder. Supply `-TrackIRDirectory` for another installation and `-CougarDirectory` for a folder containing your own Foxy joystick programs. You can run it again after adding profiles.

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
