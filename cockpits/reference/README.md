# Restore the reference cockpit

From a clean Windows clone or the extracted Windows release, open PowerShell in the folder containing `Restore-Cockpit.ps1`. Keep that folder in a stable location. The cards and the pilot library point to files inside it.

```powershell
.\Restore-Cockpit.ps1
.\Restore-Cockpit.ps1 -Apply
```

The preview reads installed applications, simulator paths, locally associated G13 layouts and the selected FoxVox shortcut. From a clone it obtains the matching prebuilt executable using the release checksum. The apply step saves missing cards and indexes the [offline pilot library](library.json) in `%LOCALAPPDATA%\RampStart`. Close RampStart before applying. Local simulator bindings, TARGET, LGS and HidHide settings are only read during discovery. **Check** each card in RampStart, then verify one simulator at a time with the pilot present.

| Card | Reference startup choices |
|---|---|
| Falcon BMS | BMS Launcher, TARGET, Logitech Gaming Software, BMS Companion, FoxVox, TrackIR and BMS2Target. Tacview is enabled. The VR microphone setting follows FoxVox. BMS Control and EZBoards are available in the dashboard and start on demand. |
| DCS World | The installed Steam or standalone game, TARGET receiver, G13 and TrackIR. An existing DCS Saved Games hook supplies lamp data. |
| War Thunder | The installed game, TARGET receiver, G13, TrackIR and the packaged PowerShell lamp bridge. |
| MSFS 2024 | The installed edition, native controllers, Logitech Gaming Software and TrackIR. |

The [manifest](cockpit.json) records the selected tools, receiver ports, simulator profile assets, three USB product IDs and controller visibility preferences. The reference rig uses inverse HidHide and enables closing stale launcher and TARGET processes. Review those choices before the first flight. The [profile guide](../../profiles/README.md) covers the separate LGS import, DCS hook, TrackIR setup and simulator binding exports. For FoxVox, select the working local library together with its plugins and audio. The [voice setup guide](../../docs/pilot/FoxVox.md) covers the reference library and the included example.

## Adapt the paths or hardware

For nonstandard installs, create `local\cockpit-paths.json` inside the clone. Supply only the keys you need. For example, the following JSON selects a standalone DCS install and its active Saved Games folder.

```json
{
  "DcsRoot": "E:\\Games\\DCS World",
  "DcsSavedGames": "%USERPROFILE%\\Saved Games\\DCS"
}
```

```powershell
.\Restore-Cockpit.ps1 -OverridesPath .\local\cockpit-paths.json
```

Common overrides include `FalconRoot`, `SteamRoot`, `WarThunderRoot`, `MsfsRoot`, `TargetGui`, `LogitechExecutable`, `LogitechProfiles`, `HidHideCli`, `FoxVoxShortcut` and `FoxVoxProfile`. Use absolute Windows paths or `%VARIABLE%` expressions. The override for an individual TARGET or G13 file starts with the card ID, for example `DCSTargetProfile` or `BMSLogitechProfile`. Keep those files on the PC. Edit the manifest in your own clone to share different startup choices, USB products or bundled profiles. For a native card remove its TARGET profile and any associated telemetry tool. Omit the root `HidHide` section if the cockpit uses the existing device visibility.

To compare new definitions with saved cards, run a trial in a separate directory. Review the resulting `routes\*.json` and each tool path. Missing optional tools appear in the discovery output and can be enabled from the dashboard after installation. The normal apply step preserves an existing pilot's selections.

```powershell
$trial = Join-Path $env:TEMP ('RampStart-trial-' + [guid]::NewGuid())
.\Restore-Cockpit.ps1 -DataDirectory $trial -Apply
```

## Move a previous installation

From the new release folder, run the preview and apply there. Recognized RampStart asset paths move to the new package and pilot-selected game executables, FoxVox profile, tools and device settings stay in place. Pass `-LegacyLibraryRoot` with the original launcher's checkout path if its documents are already linked in the library. The restore replaces recognized document links with their public equivalents. For linked Cougar programs in that tree it copies the selected program and dependencies to `%LOCALAPPDATA%\RampStart\personal\foxy`. Supply `-FoxySupportDirectory` if a dependency lives beside another program. Other personal library entries keep their paths. The former launcher can stay installed for side-by-side testing.

Each apply that changes settings prints its backup folder under `backups\cockpit-*`. To undo it, close RampStart, restore the saved route and reference JSON files to the same relative paths in the data folder, and remove files listed in `created.json` if they are still the newly added versions. Logs, runtime caches and pending controller recovery journals remain on the PC.

If the previous release folder has already moved or been deleted, pass its original absolute path with `-PreviousPackRoot` so the restore can recognize its links. Installed TrackIR profile XML files appear alongside the packaged reference materials.

If the pilot selected the original launcher's Falcon/FoxVox voice-menu PDF, this migration keeps a byte-for-byte local copy in `personal\documents` and reconnects its dashboard button. The public audio setup sheet is available separately.

Passing `-LegacyLibraryRoot` also restores the original stand-alone cockpit and BMS tools guides when present. The control library opens those local documents from its named simulator buttons, including the pilot's upgrade report and support notes. A fresh installation can open the included guides and generate the complete BMS/DCS G13 comparison from its selected Logitech profiles.
