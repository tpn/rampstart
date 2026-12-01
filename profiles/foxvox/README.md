# Stage a FoxVox profile

For a working cockpit, keep the Falcon card pointed at the installed `.fvx` in its original library directory. This preserves the pilot's edited commands and the relative paths to the library's companion files. On a new PC, install FoxVox and the matching library, then select the pilot's profile in **Falcon BMS tools → FoxVox → Configure**. Foxster publishes the version used on the reference rig and its associated resources. [FoxVox Libraries](https://foxster.itch.io/foxvox-libraries) · [RampStart setup](../../docs/pilot/FoxVox.md)

## Make an exact copy

Run from the clone root. Substitute the actual installed profile path. The checkout's ignored `local` folder is convenient for local staging. To carry edits to another PC, keep a backup on a drive or other storage you control.

```powershell
.\profiles\foxvox\New-LocalFoxVoxProfile.ps1 -SourceProfile 'D:\My cockpit\My library.fvx' -Destination '.\local\foxvox\My library.fvx'
```

The command validates the file and preserves every byte. Repeating it accepts an identical destination. Choose a new filename for an edited version. The profile is only one part of the reference installation. Its relative plugin and media entries resolve beside the profile, including the vendor's `VCC` directory. Restore that directory layout from the same vendor package before opening a relocated copy. Also carry any personal media or plugins you added.

## Relocate Windows feedback sounds

The reference profile has five absolute WAV paths for alias-ready, complete and failed feedback, new-alias feedback and spelling feedback. If their location differs on the destination PC, stage another copy beside the matching vendor library files. Supply a directory containing the same WAV filenames.

```powershell
.\profiles\foxvox\New-LocalFoxVoxProfile.ps1 -SourceProfile '.\local\foxvox\My library.fvx' -SoundDirectory (Join-Path $env:WINDIR 'Media') -Destination 'D:\My cockpit\My restored library.fvx'
```

The helper updates these five fields by filename when present. A missing referenced WAV stops the write. Commands, plugin paths, relative media references and other settings retain their original values. The pilot can review their own plugin and command choices in FoxVox before enabling recognition.

## Start with a microphone check

The repository includes a small independent [English recognition profile](Microphone-check.json). Build it if you want to check a microphone before setting up your library.

```powershell
.\profiles\foxvox\New-LocalFoxVoxProfile.ps1 -Destination '.\local\foxvox\Microphone check.fvx'
```

Open the result in FoxVox and say **ramp start microphone check**. Look for the phrase in FoxVox's recognition display. The example uses voice recognition only and emits no simulator inputs. To adapt it, change the spoken text under `CommandGroups[0].Commands[0].VoiceCommandKeys`, select the speech recognizer's culture in `Culture`, then generate a new filename. The fixture exercises encoding, exact staging and relocation without starting FoxVox. [Test](../../tests/Test-FoxVoxProfile.ps1)
