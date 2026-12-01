# FoxVox for Falcon BMS

Use the FoxVox installation and radio profile that already work on your Windows PC. Start FoxVox once by hand, select your microphone and load your own `.fvx` file. Use Windows **Settings → System → Sound → Input** to check the input level and device selection. Confirm FoxVox recognizes a familiar entry in its own recognition display before starting a flight.

The reference cockpit runs a personalized copy of Foxster's **Falcon BMS 4.38 v1.3.1** library. On a fresh PC, obtain the matching library from the author and keep its plugins and media beside your edited profile in their original relative locations. RampStart's staging helper preserves an existing profile byte for byte, can relocate its Windows feedback sounds, and can generate an independent microphone-check example for a first installation. [Foxster's downloads](https://foxster.itch.io/foxvox-libraries) · [Profile staging and customization](../../profiles/foxvox/README.md)

## Connect FoxVox to the Falcon card

1. Open **Falcon BMS tools** and select **Find installed tools**. RampStart looks for a local **FoxVox BMS Radios** shortcut in the desktop’s **BMS Tools** folder, directly on the desktop, or in the user’s **Start Menu → Programs → BMS Tools** folder.
2. Open **⋯** on the FoxVox card and use **Select radio shortcut** for another location. The shortcut’s target should be your installed FoxVox executable with one quoted `.fvx` path as its argument. **Start in** supplies the working folder for a relative profile path. RampStart reads these fields, checks that the profile exists and saves the resolved paths in the local Falcon route.
3. If you start FoxVox without a shortcut, browse to the executable, choose **Select .fvx profile**, and enter the usual working directory. Select **Start with the simulator** and **Reuse this executable if already running**, then **Save tool**. Leave **Close the session-owned instance after flight** unchecked if you normally keep FoxVox open between flights.
4. Run **Check** on the Falcon card. Use **Launch** on the FoxVox dashboard card to test the radio profile by itself. When reusing an open instance, check its active profile in FoxVox. The launcher passes the profile argument when it starts a new process. To change the command layout, edit the local profile in FoxVox. To change the downloaded or installed profile’s location, choose it again in RampStart.

**Choose radio PDF** on the mission dashboard attaches your own printable reference. It stays on your PC. A pilot setting up a second PC should install FoxVox there, provide a local radio profile they can use, check the microphone on that machine, then select those local files in RampStart.

## Use a SteamVR headset microphone

For the reference cockpit, **Follow the FoxVox startup checkbox** runs headset switching only on flights with FoxVox selected. A pilot who opens FoxVox independently can leave this option off and enable the microphone monitor on its own.

Open **Cockpit → Falcon BMS** and enable **Use the active headset microphone during BMS VR flights**. Enter the Falcon installation root and verify the FoxVox executable. Saving the discovered FoxVox tool fills in that executable for you.

During a BMS SteamVR flight, RampStart can switch FoxVox to the active PS VR2, Reverb G2 or Steam Frame capture device. Steam Frame uses the Steam Streaming Microphone. Verify the selected headset is active in SteamVR and that Windows can record from its microphone. Speak a familiar profile entry in FoxVox and check the input again after leaving VR. RampStart restores the previous per-app capture preference for roles it changed.

The Falcon route, microphone recovery data and logs live under `%LOCALAPPDATA%\RampStart`. Keep the radio profile, speech preferences, local paths and diagnostic logs on the pilot’s PC. [Cockpit setup](../COCKPIT.md)
