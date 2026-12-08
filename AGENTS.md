# Adapt RampStart to a cockpit

Plan for the pilot's whole cockpit, then implement one simulator at a time. The pilot starts a local agent session in the cloned repository, enables Plan mode, and pastes the [first-session prompt](README.md#start-here-with-your-agent).

## Plan the whole cockpit

1. **Inventory the PC together.** Read the repository and use read-only discovery on the Windows PC. Start with the pilot's usual shortcuts, game libraries, simulator user folders and connected devices. Ask about custom library locations, other editions, disconnected gear, VR, and tools launched by hand. If the agent can see only the checkout, ask the pilot to share the relevant paths or device names.
2. **Show one row per simulator.** Include the edition/store, known-working launch command, final game process, user bindings folder, physical and virtual devices, and companion apps. Ask which bindings to keep, which tools own a virtual controller or hide a physical one, and which helpers should stay open after exit. Mark inferred paths and missing answers. Have the pilot correct the inventory and choose the first simulator.
3. **Return the proposed plan in chat.** Identify the settings the released app already supports and any code changes needed for other simulators or devices. The stock cards are Falcon BMS, DCS World, War Thunder and MSFS 2024. For each proposed change, name the affected files or settings, the backup and restore steps, and how to test it. Keep machine paths and device IDs local.
4. **Wait for the pilot to approve the plan.** Defer downloads, builds, profile imports, controller changes and launches until then. Start implementation with the selected simulator's usual launch target and existing bindings. Use a self-test, fake helpers and the card's **Check** before asking the pilot to try a flight. Confirm any change to installed bindings or controller visibility, and verify the original state on exit.

## Run the Windows release

For a settings or profile setup, use the prebuilt launcher. This path works on Windows 10 or 11 with .NET Framework 4.8 and Windows PowerShell 5.1. It requires no Visual Studio, SDK, targeting pack, GitHub account or GitHub CLI.

After plan approval, run these lines in the same PowerShell session at the **clone root**.

```powershell
$launcher = & .\tools\Get-RampStartRelease.ps1 -ErrorAction Stop
$test = Start-Process -FilePath $launcher -ArgumentList '--self-test' -Wait -PassThru
if ($test.ExitCode -ne 0) { throw "RampStart self-test failed ($($test.ExitCode))." }
$launcher
```

The helper reads the application version from the project and downloads **RampStart-windows.zip** and **SHA256SUMS.txt** from its GitHub release tag. It checks the ZIP's SHA256 before extracting the complete package to the checkout's ignored `local\releases\v<version>\` folder. It returns the full path to `RampStart.exe` and reuses that installation on later runs. The self-test checks the bundled artwork, G13 layouts and coordinator against a disposable route. [Download helper](tools/Get-RampStartRelease.ps1) · [Release assets](https://github.com/tpn/rampstart/releases)

If the checkout's version has no published binary, use a published tag's full ZIP for the supported features and report that version to the pilot. Keep working from the clone and keep each executable beside its matching profiles and guides. A change to WPF code or an embedded coordinator script needs a source build with the .NET SDK and .NET Framework 4.8 targeting pack. [Build from source](README.md#build-from-source)

## Configure before changing code

When the pilot wants the demonstrated cockpit, start with the [reference manifest and restore guide](cockpits/reference/README.md). Review the four cards, startup tools, HidHide product list and TARGET editor-close setting with the pilot. For another rig, adapt the manifest or configure a single native card. After plan approval, run `.\Restore-Cockpit.ps1` for discovery and preview. Use `-DataDirectory` for a separate trial and `-OverridesPath` for the pilot's local install paths. Review the output before `-Apply`. The restore downloads the matching binary on a source-only clone. On a new installation, verify every intended card with **Check**, then test one simulator with the pilot present. Export bindings and record controller visibility before importing device profiles or starting a live session.

Prefer an installed FoxVox shortcut or the pilot's working `.fvx` alongside its own plugins and audio. The [FoxVox example](profiles/foxvox/README.md) is for testing profile loading. Install the original radio library separately when reproducing the reference rig. The public [pilot library index](cockpits/reference/library.json) contains the guides and printable sheets. Keep local install overrides, Foxy packs made from a pilot's own files, and runtime state under their Windows account.

### Import an existing cockpit

If the pilot already uses Flight Sim Launcher, read its saved settings and preview the migration from the new **RampStart** executable. In its extracted release folder run the first command. Use the second after the pilot approves the preview.

```powershell
.\RampStart.exe --preview-import | Out-Host
.\RampStart.exe --import-cockpit | Out-Host
```

Both commands accept an optional final argument pointing at the old `settings.json`. **Settings → Hangar & utilities → Import existing cockpit** offers the same preview and import. The importer reads local settings, game installations, G13 associations, and the installed profile paths. It creates only missing cards under the current Windows account. Check all imported cards, the FoxVox shortcut and its local `.fvx`, the Tacview choice, and both HidHide lists. The reference rig closes old launchers and the TARGET editor when switching. Review these options with the pilot and save open TARGET edits before a live test. [Cockpit setup](docs/COCKPIT.md) · [FoxVox](docs/pilot/FoxVox.md)

Use **Control library** to attach the pilot's own guides. The optional [reference importer](tools/Import-LocalPilotReferences.ps1) takes the old launcher's docs folder with `-ReferenceDirectory`. It stores links in local app data. Keep radio profiles, local reference PDFs, device assignments, personal paths, logs and backups out of public commits.

### Set up a card

1. Record the pilot's known-working launch target, arguments, working directory, and final process name. Distinguish the simulator install folder from its user configuration folder. For example, DCS stores per-user controls in its active Saved Games tree. Keep the local paths and device identifiers in the pilot's settings.
2. Run the self-test for the executable you will use. For a release installation, open the path returned above. For a source build, open `dist\RampStart.exe`.
3. Use **Set up** on the chosen card. A standalone DCS install with a native stick, for example, only needs the pilot's DCS executable. Select **Save**, then choose **Check** from the card’s **⋯** menu. The same menu provides **Configure**, **Cockpit** and **Tools**. Use a confirmed final process name for a launcher that hands off to the game. Windows shortcut routes require that name. Direct executable routes can use their own process lifetime.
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
| Hangar, launch cards or status | [MainWindow.xaml](src/RampStart/MainWindow.xaml), [MainWindow.xaml.cs](src/RampStart/MainWindow.xaml.cs) and [hangar commands](src/RampStart/HangarCommands.cs) |
| Installation paths, hardware or startup tools | [Installed setup](src/RampStart/InstalledSetupWindow.cs) manages shared paths. [CockpitWindow.cs](src/RampStart/CockpitWindow.cs) and [ToolsWindow.cs](src/RampStart/ToolsWindow.cs) edit individual cards. [BmsMissionDashboard.cs](src/RampStart/BmsMissionDashboard.cs) provides the Falcon tools page. |
| G13 layout or HOTAS diagram | [G13Window.cs](src/RampStart/G13Window.cs) reads LGS XML. [G13Sheet.cs](src/RampStart/G13Sheet.cs) positions the keys. [HotasWindow.cs](src/RampStart/HotasWindow.cs) uses BMS/DCS bindings and optional installed TARGET models. |
| Saved fields or how WPF invokes PowerShell | The `Route` model, JSON storage, and coordinator invocation in [Launcher.cs](src/RampStart/Launcher.cs) |
| Prerequisites, arguments, active-game guard, session lock, process handoff, or exit handling | [Start-FlightSession.ps1](runtime/Start-FlightSession.ps1) and the [session fixtures](tests/Test-FlightSession.ps1) |
| Files shipped inside the executable | The explicit resource list in [RampStart.csproj](src/RampStart/RampStart.csproj). Rebuild the executable after editing the embedded script. |

To add a simulator, give it a stable ID in the card list, local settings path switch, and coordinator parameter list. Add its game process to the active-game guard and exercise both checking and launching through a synthetic executable. Use local settings for each installation's paths. The repository's `local/` directory is ignored if you need workspace scratch files.

## Verify optional integrations

Fresh routes leave hardware integration fields empty. Only enable features the pilot selected.

- [BMS Tacview](examples/BmsTacview.ps1) updates `g_bTacviewRealTime` and backs up the BMS user configuration when a change is needed. The Cockpit menu has separate choices to preserve, enable, or disable it. Its [test](tests/Test-BmsTacview.ps1) uses a temporary BMS tree.
- [TARGET and HidHide](examples/TargetHidHide.ps1) supports cloak-only transitions and an optional full flight policy. The full policy snapshots and restores inverse mode and both lists, rediscovers chosen USB products, and works with native MSFS inputs. Its [test](tests/Test-TargetHidHide.ps1) substitutes a fake driver.
- [FoxVox VR microphone switching](runtime/FoxVoxVrMic.ps1) follows BMS and applies per-app capture preferences only when selected. Its [test](tests/Test-FoxVoxVrMic.ps1) substitutes mock audio endpoints.

Run the full coordinator fixtures with simulators, BMS Launcher and TARGET closed. Run the relevant pack and viewer tests after changes.

```powershell
powershell.exe -NoProfile -File .\tests\Test-BmsTacview.ps1
powershell.exe -NoProfile -File .\tests\Test-TargetHidHide.ps1
powershell.exe -NoProfile -File .\tests\Test-FoxVoxVrMic.ps1
powershell.exe -NoProfile -File .\tests\Test-FoxVoxProfile.ps1
powershell.exe -NoProfile -File .\tests\Test-ReferenceCockpit.ps1
powershell.exe -NoProfile -File .\tests\Test-RestoreCockpit.ps1
powershell.exe -NoProfile -File .\tests\Test-FlightSession.ps1
powershell.exe -NoProfile -File .\tests\Test-Profiles.ps1
powershell.exe -NoProfile -File .\tests\Test-Hangar.ps1
powershell.exe -NoProfile -File .\tests\Test-MissionDashboard.ps1
powershell.exe -NoProfile -File .\tests\Test-BmsSorties.ps1
powershell.exe -NoProfile -File .\tests\Test-SimulatorInputs.ps1
powershell.exe -NoProfile -File .\tests\Test-Maintenance.ps1
powershell.exe -NoProfile -File .\tests\Test-WarThunderBridge.ps1
```

Use the assembly-path option on [cockpit import](tests/Test-CockpitImport.ps1) and [BMS tool](tests/Test-BmsTools.ps1) fixtures when testing a released executable.

The HOTAS viewer test loads the executable. For a release, use its matching test script and the `$launcher` path from the download step. For a source build, run `.\tests\Test-HotasViewer.ps1` after building.

```powershell
$viewerTest = Join-Path (Split-Path $launcher -Parent) 'tests\Test-HotasViewer.ps1'
powershell.exe -NoProfile -File $viewerTest -AssemblyPath $launcher
```
