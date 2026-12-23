# Zachypoo Telemetry

A flight display for EdgeTX and OpenTX radios that works with **ArduPilot, PX4 and INAV**.
It is inspired by [Yaapu Telemetry](https://github.com/yaapu/FrskyTelemetryScript), which supports ArduPilot only.

<img src="docs/images/flight_ardupilot.png" width="400" alt="Flight page: horizon, speed and altitude tapes, heading, battery, home"> <img src="docs/images/map_ardupilot.png" width="400" alt="Map page: mission route, flown track, home and aircraft">
<img src="docs/images/bw_flight.png" width="300" alt="Flight page on a black and white radio"> <img src="docs/images/bw_map.png" width="300" alt="Map page on a black and white radio">

> **Not yet flown.** It has only been tested on a simulated radio. Try it on the bench with propellers off first,
> and never rely on it as your only source of flight information.

## What is new compared with Yaapu

- **PX4 and INAV** as well as ArduPilot. The autopilot is recognised by itself in most setups.
- **A HUD like the one in [MCS](https://github.com/Mat-Map-Lab/MCS)** on color radios, with speed and altitude tapes, heading, roll and pitch scales.
- **Mission map.** Shows files saved by Mission Planner, MCS, QGroundControl, INAV Configurator
  and mwp.
- **One set of files for every radio**, color or black and white, any screen size, OpenTX or EdgeTX.
- **Honest display.** Old numbers are flagged when the autopilot goes quiet, and an unknown arm state shows `ARM ?`.
- **Setup tool on the radio**, with separate settings for each model.

## Install

1. Copy the folders inside `SDCARD` to the root of the radio's SD card and merge them.
2. Power the aircraft, then on the radio open the model's **Telemetry** page and choose **Discover new sensors**.
3. Add the display:
   - **Color radio:** add a full-screen widget called **ZTelem**.
   - **Black and white radio:** model settings > **Display** > a screen > **Script** > `ztelem`.
     In flight, hold the page or telemetry key to open it.
4. Open **SYS > Tools > ZTelem Setup**. Set **Battery cells** at least: the automatic guess is wrong for a part-used pack.

## Set up the autopilot

### ArduPilot (Plane, Copter, Rover)

| Radio link | Parameters |
|---|---|
| ExpressLRS or Crossfire | `SERIALx_PROTOCOL = 23`, and add 256 to `RC_OPTIONS`. For ExpressLRS add 8192 too |
| FrSky S.Port | `SERIALx_PROTOCOL = 10` |

Without the 256 you still get the basics, but no messages, waypoints, wind or home data from the autopilot.

### PX4

| Radio link | Parameters |
|---|---|
| ExpressLRS or Crossfire | `RC_CRSF_PRT_CFG` = the receiver's port, `RC_CRSF_TEL_EN = 1` |
| FrSky S.Port | `TEL_FRSKY_CONFIG` = the port |

PX4 sends less than ArduPilot, so:

- **Arm state** is not sent. Choose your **Arm switch** in ZTelem Setup, or the display shows `ARM ?`. It then shows the
  switch position, not proof that the motors are armed.
- **Home** is where the aircraft was after 5 seconds of good GPS, and is set again when the arm switch is turned on.
  Hold ENTER on the map page to set it by hand.
- **Messages, waypoint number and climb rate** are not available over CRSF.
- PX4 calls takeoff, land, hold and follow all `Auto` over CRSF.
- **S.Port:** there is no horizon, and PX4 sends two speed values. If speed looks wrong, delete the other `GSpd` sensor.

### INAV

Turn on **Telemetry** in the Configurator and choose CRSF or SmartPort. Leave `report_cell_voltage` off.

### ExpressLRS in MAVLink mode

Needs ExpressLRS 4 or later. **With PX4, set Firmware to PX4 in ZTelem Setup.** ExpressLRS drops PX4's mode number, so
every PX4 mode would otherwise look like Manual or Stabilize. If this might be happening the mode is shown with a `?`.

## Ground stations

ZTelem only listens and never transmits to the aircraft, so any ground station can be connected at the same time over its
own link (or over ExpressLRS MAVLink mode).

To see a mission on the radio, save it from the ground station and copy it to `SCRIPTS/ZTELEM/MISSION` on the SD card.
Name it after the model (`My Plane.waypoints`), or `mission` to use it for every model. The first 100 waypoints are shown.

| Ground station | File |
|---|---|
| Mission Planner, APM Planner, MAVProxy | `.waypoints` or `.txt` |
| MCS (Mission Control System) | `.mission` or `.waypoints` |
| QGroundControl | `.plan` |
| INAV Configurator, mwp | `.mission` |

Only the mission is drawn. Fences and rally points are not shown.

The radio shows the file, not what is loaded on the aircraft. Copy it again after changing the mission.

## Controls

| | Color radio (full screen) | Black and white radio |
|---|---|---|
| Change page | Page keys, wheel, or tap the screen | Page keys or wheel |
| Set home here | Hold ENTER on the map page | Hold ENTER on the map page |

Outside full screen, set **Page** in the widget's options (1 flight, 2 map, 3 messages, 4 details), or pick a switch as
**NextPage**.

## Tests

```
pip install lupa pillow
python tests/test_ztelem.py
python tests/screenshots.py
```

The tests run the real scripts under Lua 5.2 (OpenTX, EdgeTX up to 2.10) and 5.3 (EdgeTX 2.11+), with packets built
the way each autopilot's source code builds them. They also check EdgeTX's limit of 20,000 instructions per redraw.
The mock radio does not reproduce the 32-bit numbers of EdgeTX 2.11+ or the memory limits of small radios.

## License and credits

GPL-3.0, see [LICENSE](LICENSE). The passthrough decoding builds on Alessandro Apostoli's Yaapu Telemetry, and the voice
files in `SCRIPTS/ZTELEM/en` come from that project. The color HUD follows the layout, scales and colors of
[MCS - Mission Control System](https://github.com/Mat-Map-Lab/MCS), also GPL-3.0.
