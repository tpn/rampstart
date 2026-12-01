# Simulator input profiles

Use these bindings with the Warthog stick, Viper TQS, Saitek Pro Flight Rudder Pedals and two Cougar MFDs. BMS also has bindings for the Thrustmaster Combined virtual device. The DCS and BMS builder uses device identities from your simulator and writes the result to a new directory for review. You can stage the subset of devices and aircraft you own. For a different stick or throttle model, use the reference assignments as a control list and bind its axes and buttons in the simulator.

Run the examples from the root of the RampStart checkout in Windows PowerShell. Choose unused destination names under an existing parent directory. The builder rejects existing destinations and ambiguous device matches. If you have exports from several controllers with the same product name, make a copy of the export directory and keep only the active device's file in that copy.

## DCS World

The supported module folders are **F-16C_50**, **FA-18C_hornet**, **F-14** and **F-14BU**. Each reference has five joystick diffs, one keyboard diff and a modifier table. The F-14 mappings cover the pilot seat.

1. In DCS, open **Options → Controls**, choose an aircraft and save your current bindings for each device you intend to use. A saved change to a device column also gives DCS a reason to write its device-specific diff. Close DCS. Find the active Saved Games directory containing **Config\Input** and back up the aircraft folders.
2. Stage one module using your actual Saved Games directory. Omit **-Aircraft** to process all supported modules with matching local exports.

   ~~~powershell
   $dcs = Join-Path $env:USERPROFILE 'Saved Games\DCS'
   $stage = Join-Path $env:TEMP 'RampStart DCS F16 review'
   .\profiles\simulator-input\New-LocalSimulatorInput.ps1 -Simulator DCS -Aircraft F-16C_50 -SourceDirectory $dcs -Destination $stage
   Get-ChildItem -LiteralPath $stage -Recurse -File
   ~~~

3. Inspect **Config\Input\F-16C_50** under the staging directory. Each staged joystick filename uses the device GUID from the corresponding local module export. The F-16 encoder modifier uses the same local TQS identity. The builder omits that modifier if no TQS export matches. It stages a keyboard diff only when your module has a keyboard export.
4. To try a single joystick or keyboard diff, select its device column in **Options → Controls** and choose **Load profile**. For the complete reference including modifiers, close DCS and copy the reviewed files under the staged **Config\Input** into the corresponding folders in Saved Games. Each copied diff and modifier table replaces the file at that path. Keep your originals for rollback.
5. Reopen Controls. Verify pitch, roll, throttle and pedals move only their intended axes. Test the normal and shifted assignments. The TQS paddle's F13 keyboard output depends on the matching DCS TARGET profile. [TARGET profiles](../README.md)

## Falcon BMS 4.38 and Launcher V3

The two aircraft maps cover **F-16** and **F-15ABCD**. The F-16 reference uses both physical and virtual devices. The F-15 reference supplies axes and five modified keyboard callbacks. Its reference button and POV lists are empty. Examine the staged files before adopting those lists on an existing F-15 setup.

1. With your usual controllers connected, open BMS Launcher V3, save your control setup and close both BMS and its launcher. If using the reference combined-device layout, keep that TARGET profile active until the launcher exits so the virtual device is included in the save. Back up **User\Config\JSON**.
2. Set the first path below to your BMS installation or a copy containing the Launcher V3 exports. This example stages both aircraft. Add **-Aircraft F-16** to limit the output.

   ~~~powershell
   $bms = 'C:\Games\Falcon BMS 4.38'
   $json = Join-Path $bms 'User\Config\JSON'
   $stage = Join-Path $env:TEMP 'RampStart BMS input review'
   .\profiles\simulator-input\New-LocalSimulatorInput.ps1 -Simulator BMS -SourceDirectory $json -Destination $stage
   Get-ChildItem -LiteralPath (Join-Path $stage 'User\Config\JSON') -File
   ~~~

3. Compare the staged JSON with your backup. The builder matches each device by aircraft, product name and PID/VID. It keeps your filename, device key, instance GUID, capability counts and additional export fields. It replaces the matched device's button and POV lists and assigns the reference physical indices to its logical axes. Your calibration fields stay in the output, including throttle detents, deadzones and curves. A newly assigned axis takes its reference inversion. Keyboard changes apply to the six modified F-16 callbacks or five F-15 callbacks by name, preserving your local keyboard catalog and other rows.
4. With the game and launcher closed, copy the reviewed files from the staged **User\Config\JSON** into the matching BMS folder. Open the launcher with the same physical and virtual devices visible. Verify axis directions, toe-brake inversion, throttle detents and one mapped control. Close the launcher before restoring files from your backup.

## War Thunder

Open **Controls** and export your existing preset, including any ground or naval assignments. Choose **Import from file** and select one aircraft preset. **Full-real** uses manual trim. **Realistic-autotrim** enables automatic trim. Both files identify devices by product ID and name and use the five-device axis/button offsets from the reference cockpit. With different product ordering or hardware, use the axis assignment dialog to verify the stick, throttle and pedals, then try a test flight. Import your original export to revert. [Full-real](war-thunder/Full-real.blk) · [Realistic-autotrim](war-thunder/Realistic-autotrim.blk)

## TrackIR

You can select your own saved curve in TrackIR 5 and assign it to the simulator under **Titles**. To try the supplied six-axis RampStart curve, close TrackIR, copy the profile to your TrackIR user Profiles directory, restart TrackIR and choose **RampStart Cockpit**. The curve and its installation steps live with the device profiles. [TrackIR profile](../trackir/RampStart%20Cockpit.xml) · [Device setup](../README.md)

The hardware-free tests generate synthetic local identities and catalogs, stage both simulators, and verify file contents, input preservation and rejection of ambiguous matches. [Simulator input tests](../../tests/Test-SimulatorInputs.ps1)
