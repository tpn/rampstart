# RampStart

A Windows flight sim launcher you can adapt to your own cockpit. Give each simulator the executable or shortcut you already use. RampStart checks the target, starts it, and follows the simulator until you exit. Your existing bindings work as they do when you launch by hand.

![RampStart showing the four simulator cards](docs/hangar.png)

## Set up your first simulator

1. Download **RampStart-windows.zip** from the [latest release](https://github.com/tpn/rampstart/releases/latest), extract it, and open `RampStart.exe`. You'll need Windows 10 or 11, .NET Framework 4.8, and Windows PowerShell 5.1.
2. Choose **Set up** on a simulator card. Browse to the local `.exe` or Windows `.lnk` you normally open. With an executable, you can also enter arguments and a working directory. A shortcut supplies its own.
3. If the target hands off to a different process, enter the game's name from Task Manager's **Details** tab. This is required for shortcuts. For a game executable you launch directly, leave the field empty to follow that executable.
4. **Save**, then **Check**. A successful check verifies the saved file locations and settings. Choose **Launch** when you're ready to fly. RampStart allows one launch at a time and leaves the session running if you close its window.

| Simulator | Example setup |
|---|---|
| Falcon BMS | Select your BMS Launcher executable. Use `Falcon BMS.exe` as the game process if you want the session to follow the flight. Choose **Launch** in BMS Launcher as usual. |
| DCS World | Point a standalone install at its DCS executable. For Steam, choose `steam.exe`, use `-applaunch 223750` as arguments, and set the game process to `DCS.exe`. |
| War Thunder | For Steam, choose `steam.exe`, use `-applaunch 236390`, and enter `aces.exe` as the game process. |
| Microsoft Flight Simulator 2024 | Choose a working Windows shortcut and enter `FlightSimulator2024.exe` as the game process. |

For Steam desktop shortcuts ending in `.url`, use the `steam.exe` method above. If you specify a separate game process, the coordinator waits up to five minutes for it to appear. An existing supported simulator or another RampStart session will block a second launch.

The Windows executable is unsigned. To verify the downloaded ZIP, run `Get-FileHash .\RampStart-windows.zip -Algorithm SHA256` and compare the result with `SHA256SUMS.txt` on the release page.

## Make it yours

The [cockpit bootstrap guide](AGENTS.md) includes a prompt for a coding agent, a hardware-free test, and the path from a simulator card to the session coordinator. It also explains two opt-in examples from the original cockpit, BMS Tacview configuration and restoring HidHide state around TARGET transitions.

The four aircraft illustrations and application icon were generated for this project. Simulator names identify the software each card can launch.

## Build from source

Install the .NET SDK and the .NET Framework 4.8 targeting pack on Windows. Run these commands from the checkout root.

```powershell
.\build.ps1
$test = Start-Process .\dist\RampStart.exe -ArgumentList '--self-test' -Wait -PassThru
if ($test.ExitCode -ne 0) { throw 'RampStart self-test failed.' }
powershell.exe -NoProfile -File .\tests\Test-FlightSession.ps1
```

The executable embeds the four illustrations, icon, MIT license, and session script. Simulator routes live in `%LOCALAPPDATA%\RampStart\routes`. The executable extracts its coordinator under `%LOCALAPPDATA%\RampStart\runtime`. Rebuild after editing the coordinator.

RampStart is released under the [MIT license](LICENSE).
