# Adapt RampStart to a cockpit

Start with one simulator the pilot can already launch by hand. The first milestone is a button that opens it with the pilot's existing bindings and releases the session when they exit. Add one optional tool or controller integration at a time once that works.

## A prompt for your first session

> Read AGENTS.md. Help me set up RampStart for [simulator, edition and storefront]. I normally open it with [shortcut or executable]. My controls are [devices], and I use [native inputs, TARGET, HidHide, or other tools]. Build and self-test the launcher, then trace my first route. Use fake processes to test any code changes before we try my simulator.

## Configure before changing code

1. Record the pilot's known-working launch target, arguments, working directory, and final process name. Distinguish the simulator install folder from its user configuration folder. For example, DCS stores per-user controls in its active Saved Games tree. Keep the local paths and device identifiers in the pilot's settings.
2. Follow the [build and self-test instructions](README.md#build-from-source). The executable self-test verifies the embedded artwork and the real coordinator's file check against a disposable route. It requires neither a simulator nor connected hardware.
3. Use **Set up** on the chosen card. A standalone DCS install with a native stick, for example, only needs the pilot's DCS executable. Select **Save**, then **Check**. Use a confirmed final process name for a launcher that hands off to the game. Windows shortcut routes require that name. Direct executable routes can use their own process lifetime.
4. Try a live launch with the pilot. Check an axis and a button in the simulator's input screen, then exit and verify a second session can start. The stock routes use native launch commands and leave controller settings alone.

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
| Saved fields or how WPF invokes PowerShell | The `Route` model, JSON storage, and coordinator invocation in [Launcher.cs](src/RampStart/Launcher.cs) |
| Prerequisites, arguments, active-game guard, session lock, process handoff, or exit handling | [Start-FlightSession.ps1](runtime/Start-FlightSession.ps1) and the [session fixtures](tests/Test-FlightSession.ps1) |
| Files shipped inside the executable | The explicit resource list in [RampStart.csproj](src/RampStart/RampStart.csproj). Rebuild the executable after editing the embedded script. |

To add a simulator, give it a stable ID in the card list, local settings path switch, and coordinator parameter list. Add its game process to the active-game guard and exercise both checking and launching through a synthetic executable. Use local settings for each installation's paths. The repository's `local/` directory is ignored if you need workspace scratch files.

## Optional integrations from the original cockpit

These PowerShell files define functions for use in a custom route. Stock cards do not load them.

- [BMS Tacview](examples/BmsTacview.ps1) updates `g_bTacviewRealTime` in the supplied BMS root's user configuration and keeps a byte-for-byte backup when the setting changes. Add an explicit pilot preference before wiring it into a live route. Its [test](tests/Test-BmsTacview.ps1) uses a temporary BMS tree.
- [TARGET and HidHide](examples/TargetHidHide.ps1) snapshots the global hiding switch, suspends it during a TARGET transition, and verifies restoration. The saved state supports recovery after interruption. Only integrate it for a rig that already uses both tools. Preserve the session lock for the entire transition, wait for TARGET to exit before restoration, and keep the recovery file on failure. Its [test](tests/Test-TargetHidHide.ps1) substitutes a fake driver.

Before editing installed profiles, export the pilot's working bindings and save dated copies of the affected files outside the checkout. For HidHide changes, also record the current application list, device list, inverse mode, and cloak status. Add a fixture for the new behavior, including its cleanup path, before trying the real integration.

```powershell
powershell.exe -NoProfile -File .\tests\Test-BmsTacview.ps1
powershell.exe -NoProfile -File .\tests\Test-TargetHidHide.ps1
```
