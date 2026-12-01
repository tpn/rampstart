# RampStart

A Windows flight sim launcher you can adapt to your own cockpit. Start with the executable or shortcut you already use. Add a Logitech G13 layout, a TARGET profile, a lamp bridge, and the tools you want for each simulator. RampStart checks the selected files, starts the tools in order, and follows the game until you exit.

<a href="docs/hangar.png?raw=1"><img src="docs/hangar.png" width="900" alt="Public RampStart hangar with example configured startup tools, per-simulator cockpit settings, and navigation"></a>

## A configured cockpit

The launcher that RampStart grew out of runs a Warthog stick, Viper TQS, dual MFDs, G13, TrackIR and pedals. Its Falcon card controls Companion, kneeboards, head tracking, Tacview and voice recognition. Select the image to open the 4101 × 2924 screenshot and zoom in on those controls.

<a href="docs/showcase/hangar.png?raw=1"><img src="docs/showcase/hangar.png" width="900" alt="Configured reference launcher with Falcon startup choices, four simulators, lamp tests, and controller recovery"></a>

[See the G13 keypad, HOTAS bindings and BMS mission tools in the screenshot gallery.](docs/showcase/README.md)

## Set up your first simulator

1. Download **RampStart-windows.zip** from the [latest release](https://github.com/tpn/rampstart/releases/latest), extract it, and open `RampStart.exe`. You'll need Windows 10 or 11, .NET Framework 4.8, and Windows PowerShell 5.1.
2. Choose **Set up** on a simulator card. Browse to the local `.exe` or Windows `.lnk` you normally open. If you already use a trusted PowerShell session helper, select its `.ps1` instead. Executables and scripts can take arguments and a working directory. A shortcut supplies its own.
3. If the target hands off to a different process, enter the game's name from Task Manager's **Details** tab. This is required for shortcuts. For a game executable you launch directly, leave the field empty to follow that executable.
4. **Save**, then **Check**. A successful check verifies the saved file locations and settings. Choose **Launch** when you're ready to fly. RampStart allows one launch at a time and leaves the session running if you close its window.

| Simulator | Example setup |
|---|---|
| Falcon BMS | Select your BMS Launcher executable and choose **Launch** there as usual. With the standard BMS Launcher executable, RampStart keeps the controller session alive until both launcher and game have exited. |
| DCS World | Point a standalone install at its DCS executable. For Steam, choose `steam.exe`, use `-applaunch 223750` as arguments, and set the game process to `DCS.exe`. |
| War Thunder | For Steam, choose `steam.exe`, use `-applaunch 236390`, and enter `aces.exe` as the game process. |
| Microsoft Flight Simulator 2024 | Choose a working Windows shortcut and enter `FlightSimulator2024.exe` as the game process. |

For Steam desktop shortcuts ending in `.url`, use the `steam.exe` method above. For a storefront handoff, the coordinator waits up to five minutes for the configured game process. An existing supported simulator or another RampStart session blocks a second launch.

The Windows executable is unsigned. To verify the downloaded ZIP, run `Get-FileHash .\RampStart-windows.zip -Algorithm SHA256` and compare the result with `SHA256SUMS.txt` on the release page.

## Make it yours

- **Cockpit** selects TARGET, the G13 software and layout, local simulator bindings, and maintenance scripts. **Tools** sets the startup order, arguments, readiness port, and which newly started helpers to close. [Cockpit setup and route settings](docs/COCKPIT.md)
- **Control library** opens the setup guides. **G13 layouts** shows three banks from an included or local LGS export. **BMS HOTAS** and **DCS HOTAS** read local bindings and can highlight controls on models installed with TARGET. [Controller profiles and import instructions](profiles/README.md)
- The reference pack includes G13 XML, TARGET scripts for BMS, DCS and War Thunder, telemetry companions, simulator bindings, a TrackIR profile and a Cougar example. [Simulator input staging](profiles/simulator-input/README.md)
- To have a coding agent customize the launcher, start with its discovery prompt, source map and hardware-free checks. [AGENTS.md](AGENTS.md)

The four aircraft illustrations and application icon were generated for this project. Simulator names identify the software each card can launch.

## Build from source

Install the .NET SDK and the .NET Framework 4.8 targeting pack on Windows. Run these commands from the checkout root.

```powershell
.\build.ps1
$test = Start-Process .\dist\RampStart.exe -ArgumentList '--self-test' -Wait -PassThru
if ($test.ExitCode -ne 0) { throw 'RampStart self-test failed.' }
powershell.exe -NoProfile -File .\tests\Test-FlightSession.ps1
```

The executable embeds the artwork, the three G13 reference layouts, the launcher license, and its runtime scripts. The release ZIP includes the profile pack and editable source. Extract the full ZIP so the control library and profile pickers can find their files. Routes, runtime cache and session logs live under `%LOCALAPPDATA%\RampStart`.

The launcher and BMS TARGET pack use the [MIT license](LICENSE). The separately distributed DCS and War Thunder TARGET receiver packs and their companion exporters use GPLv3. [Profile credits and license scope](profiles/target/NOTICE.md)
