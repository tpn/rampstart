# TARGET profile credits and licenses

The War Thunder Windows PowerShell bridge added in RampStart 0.3.0 implements the same local lamp protocol as the Python bridge and is distributed under GPLv3 with the receiver. [PowerShell bridge](WarThunder/Start-TelemetryBridge.ps1)

The complete source in the DCS and WarThunder directories, including their companion exporters, is distributed under the GNU General Public License, version 3. A copy of the license accompanies this pack. The BMS directory contains the owner's TARGET script, macros and keyboard definitions, distributed under the repository's MIT license. Thrustmaster supplies the standard TARGET runtime and `target.tmh` with its own software. [GNU GPL v3](COPYING) · [RampStart MIT license](../../LICENSE)

The DCS and War Thunder receivers and their helper headers adapt **TMHotasLEDSync** by slughead (iknowkungfutoo), with Tigershark2005 credited on the JF-17 helper. The base is revision `d7e688d678fed09f30e146a906ba2035c04b91c4`. Upstream author and warranty notices remain in the source. [Pinned source](https://github.com/iknowkungfutoo/TMHotasLEDSync/tree/d7e688d678fed09f30e146a906ba2035c04b91c4) · [Upstream license](https://github.com/iknowkungfutoo/TMHotasLEDSync/blob/d7e688d678fed09f30e146a906ba2035c04b91c4/LICENSE)

The RampStart adaptations released on 2026-11-30 include separate simulator receivers, native-input device configuration, the DCS paddle/keyboard coordinator, Tomcat identification, revised speed-brake bar output and coordinator cleanup. The receivers check field lengths and numeric lamp values before dispatch and use a separate buffer for printable text. Each game directory contains the complete local include set for opening its entry point in TARGET Script Editor.

The DCS hook uses DCS2Target's documented protocol and lamp references from revision `744172a48e00758903044d4ee6de6993c6ff2931`. The hook also uses lamp argument numbers from the Hornet module and DCS-BIOS's F-14 module. The War Thunder bridge reads the game's local gear and airbrake data. [DCS2Target protocol](https://github.com/iknowkungfutoo/DCS2Target/blob/744172a48e00758903044d4ee6de6993c6ff2931/WIRE_PROTOCOL.md)
