# RampStart

A Windows flight sim launcher you adapt to your own cockpit with a coding agent. Each simulator card can start the game you already fly, load its controller profile and open the companion tools you use with it.

**[Start here with your agent](#start-here-with-your-agent)** to configure your own cockpit. [Explore the cockpit views](#a-configured-cockpit) to see what you can build.

<a href="docs/hangar.png?raw=1"><img src="docs/hangar.png" width="960" alt="RampStart 0.5.0 hangar with Falcon BMS, DCS World, War Thunder and Flight Simulator 2024. The Falcon card shows six saved startup choices."></a>

## Start here with your agent

1. **Clone RampStart on your flight sim PC.** Run these commands in PowerShell from the folder where you keep projects.

   ```powershell
   git clone https://github.com/tpn/rampstart.git
   cd rampstart
   ```

2. **Open the cloned `rampstart` folder in your agent and turn on Plan mode.** Use a local session so the agent can inspect the installs you point it to. Choose a frontier reasoning model available in your app. In the **ChatGPT desktop app**, use Codex and enter `/plan`. In **Claude Desktop**, open the Code tab and select **Plan**. In **Google Antigravity**, use `/plan`. [ChatGPT guide](https://learn.chatgpt.com/docs/prompting) · [Claude Desktop guide](https://code.claude.com/docs/en/desktop) · [Antigravity guide](https://antigravity.google/docs/plan)

   **Paste this as your first prompt.**

   ```text
   Read AGENTS.md and plan a RampStart setup for every flight sim and peripheral
   I use on this Windows PC. Start with read-only discovery. Ask where to look
   for other installs and about gear that is unplugged or used only in VR.

   Show me one row per sim. Ask me to confirm its edition/store, how I launch
   it, where my working bindings live, and which devices and apps I use with it.
   Ask about native vs. virtual controllers, TARGET, Logitech software, HidHide,
   head tracking, and which helpers should start or close with each game.

   Let me correct the inventory and choose the first sim to try. Show what we
   can configure with the released launcher, what needs code, and what is still
   unknown. Plan a backup, a test with fake helpers, a first flight using my
   existing bindings, and how to undo each change. If I lack build tools, use
   the Windows release. Wait for me to approve the plan before making changes.
   ```

3. **Review the plan and start with one working simulator.** Once you approve, your agent can run `.\tools\Get-RampStartRelease.ps1` and self-test the launcher. **You can do this without Visual Studio.** The helper downloads the matching release ZIP, verifies its SHA256 checksum, and extracts the executable, profiles and guides together. [Agent instructions and commands](AGENTS.md#run-the-windows-release) · [GitHub Releases](https://github.com/tpn/rampstart/releases/latest)

**To reproduce the cockpit shown above**, run the preview from the clone or the extracted Windows release. It discovers installed games and tools, reports missing paths, and shows what it would save. Run it again with `-Apply` to add the four reference cards and the offline pilot library. Existing cards keep their startup choices.

```powershell
.\Restore-Cockpit.ps1
.\Restore-Cockpit.ps1 -Apply
```

The [reference cockpit](cockpits/reference/README.md) includes the card definitions, printable G13 layouts, and instructions for reconnecting your FoxVox library. The restore works on a PC that has never run the original launcher.

## A configured cockpit

The hangar above launches four simulators with a Warthog stick, Viper TQS, dual MFDs, Logitech G13, TrackIR and pedals. Its Falcon checkboxes control which helpers start on the next flight. Select any screenshot to open the full-resolution PNG.

### Falcon BMS tools

Open BMS Companion’s mission dashboard on a tablet, launch a briefing tool or pull up your FoxVox radio reference. The dashboard below uses sample installation paths and a demonstration tablet address.

<a href="docs/mission-tools.png?raw=1"><img src="docs/mission-tools.png" width="960" alt="Falcon BMS tools selected in the sidebar, with a tablet connection address and cards for Companion, BMS Cards, Tactical Vector and HTML Briefing."></a>

### Logitech G13 layouts

Select a simulator and a bank to see what each key does in its physical position. This is the DCS F-16C’s M2 systems bank. The thumb controls sit below the main keypad, in the same arrangement used on the printable sheets.

<a href="docs/readme/g13-layout.png?raw=1"><img src="docs/readme/g13-layout.png" width="900" alt="DCS F-16C M2 bank showing the Logitech G13 key assignments, directional thumb controls and color legend."></a>

### HOTAS bindings

The DCS viewer reads bindings for the aircraft you select. In this detail from the F/A-18C Hornet’s Viper throttle, rolling the wheel forward moves the heading setting right. Holding the throttle paddle changes the same input to TrackIR center.

<a href="docs/readme/dcs-hotas.png?raw=1"><img src="docs/readme/dcs-hotas.png" width="575" alt="Hornet throttle binding list with Wheel forward selected, showing its normal action and its TrackIR action with TQS Paddle Shift."></a>

[Compare these views with the original Flight Sim Launcher.](docs/showcase/README.md)

### Moving an existing Flight Sim Launcher cockpit

Choose **Settings → Hangar & utilities → Import existing cockpit** to preview the four reference routes from the previous launcher's local settings. RampStart can reuse installed TARGET and Logitech profiles, Steam and Store launches, the pilot's saved Falcon tool choices, and the FoxVox shortcut and microphone preference. Approving the import adds cards that have no saved RampStart configuration. The original launcher and simulator bindings stay in place. Review **Cockpit → Controller visibility** and run **Check** on each imported card before flying. [Migration and agent commands](AGENTS.md#import-an-existing-cockpit) · [FoxVox setup](docs/pilot/FoxVox.md)

## Set up your first simulator

1. Open `RampStart.exe` from the folder your agent prepared. For manual setup, download **RampStart-windows.zip** from the [latest release](https://github.com/tpn/rampstart/releases/latest) and extract the whole ZIP first. You'll need Windows 10 or 11, .NET Framework 4.8, and Windows PowerShell 5.1.
2. Click an unconfigured simulator card, or choose **⋯ → Configure** on a saved card. Browse to the local `.exe` or Windows `.lnk` you normally open. If you already use a trusted PowerShell session helper, select its `.ps1` instead. Executables and scripts can take arguments and a working directory. A shortcut supplies its own.
3. If the target hands off to a different process, enter the game's name from Task Manager's **Details** tab. This is required for shortcuts. For a game executable you launch directly, leave the field empty to follow that executable.
4. **Save**, then open the card’s **⋯** menu and select **Check**. The menu also opens **Configure**, **Cockpit**, and **Tools**. A successful check verifies the saved file locations and settings. Choose **Launch** when you're ready to fly. RampStart allows one launch at a time and leaves the session running if you close its window.

| Simulator | Example setup |
|---|---|
| Falcon BMS | Select your BMS Launcher executable and choose **Launch** there as usual. With the standard BMS Launcher executable, RampStart keeps the controller session alive until both launcher and game have exited. |
| DCS World | Point a standalone install at its DCS executable. For Steam, choose `steam.exe`, use `-applaunch 223750` as arguments, and set the game process to `DCS.exe`. |
| War Thunder | For Steam, choose `steam.exe`, use `-applaunch 236390`, and enter `aces.exe` as the game process. |
| Microsoft Flight Simulator 2024 | Choose a working Windows shortcut and enter `FlightSimulator2024.exe` as the game process. |

For Steam desktop shortcuts ending in `.url`, use the `steam.exe` method above. For a storefront handoff, the coordinator waits up to five minutes for the configured game process. An existing supported simulator or another RampStart session blocks a second launch.

<details>
<summary>See the DCS World setup form for Steam</summary>

The launch target and working directory point to Steam. The arguments start DCS, and the game process field tells RampStart to follow `DCS.exe` for the session.

<a href="docs/readme/dcs-setup.png?raw=1"><img src="docs/readme/dcs-setup.png" width="820" alt="DCS World setup form with steam.exe, launch arguments -applaunch 223750, the Steam working directory and DCS.exe as the game process."></a>

</details>

The Windows executable is unsigned. To verify the downloaded ZIP, run `Get-FileHash .\RampStart-windows.zip -Algorithm SHA256` and compare the result with `SHA256SUMS.txt` on the release page.

## Make it yours

- **Cockpit** selects TARGET, the G13 software and layout, local simulator bindings, and maintenance scripts. **Tools** sets the startup order, arguments, readiness port, and which newly started helpers to close. [Cockpit setup and route settings](docs/COCKPIT.md)
- **Control library** opens the setup guides. **G13 layouts** shows three banks from an included or local LGS export. **BMS HOTAS** and **DCS HOTAS** read local bindings and can highlight controls on models installed with TARGET. [Controller profiles and import instructions](profiles/README.md)
- The reference pack includes G13 XML, TARGET scripts for BMS, DCS and War Thunder, telemetry companions, simulator bindings, a TrackIR profile and a Cougar example. [Simulator input staging](profiles/simulator-input/README.md)
- The agent guide maps launcher features to their source files and lists the hardware-free checks for each integration. [AGENTS.md](AGENTS.md)

The four aircraft illustrations and application icon were generated for this project. Simulator names identify the software each card can launch.

## Build from source

Install the .NET SDK and the .NET Framework 4.8 targeting pack on Windows. Run these commands from the checkout root.

```powershell
.\build.ps1
$test = Start-Process .\dist\RampStart.exe -ArgumentList '--self-test' -Wait -PassThru
if ($test.ExitCode -ne 0) { throw 'RampStart self-test failed.' }
powershell.exe -NoProfile -File .\tests\Test-FlightSession.ps1
```

For a taskbar pin that follows local builds, pin `dist\RampStart.exe` in the checkout. Each build replaces that file. A running RampStart detects the replacement and shows **Relaunch** in the sidebar.

The executable embeds the artwork, G13 layouts, pilot and setup guides, launcher license and runtime scripts. Extract the full release ZIP to access editable profiles, maintenance scripts, source and import tools. Routes, reference links, runtime cache and session logs live under `%LOCALAPPDATA%\RampStart`.

The launcher and BMS TARGET pack use the [MIT license](LICENSE). The separately distributed DCS and War Thunder TARGET receiver packs and their companion exporters use GPLv3. [Profile credits and license scope](profiles/target/NOTICE.md)
