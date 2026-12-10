# Fox ESS Solar Monitor (macOS Menu Bar)

A lightweight native macOS menu bar utility that displays live **solar production** and **house power consumption** from a **Fox ESS H1-5.0-E-G2** inverter right next to your clock and date.

Example menu bar readout (compact auto-units):

```text
☀ 2.4 kW  ⚡ 850 W
```

## Features

- **Direct Modbus TCP (default)**: Read-only Function Code `0x03` client built on Apple's `Network.framework` (zero third-party dependencies). Opens a short-lived connection per poll and closes it immediately to avoid holding port `502`.
- **Optional ESP32 Web API mode**: Can alternatively poll `http://fox-monitor.local/api/status` (or your ESP32's IP) if your `fox-esp32-monitor` ESP32 is already polling port `502` and your WL logger only allows one Modbus TCP client.
- **Compact auto-units**: Displays watts below `1000 W` (`850 W`) and kilowatts at or above `1000 W` (`2.4 kW`) with monospaced digits so the menu bar never jitters.
- **Popover details**: Click the menu bar item for Solar PV1 (W / V / A), House Consumption, Grid Export/Import, Inverter State, Faults, and inline Settings.
- **Menu-bar-only (`LSUIElement`)** with optional **Launch at Login**.

## Build & Run

```bash
cd /Users/henryk/dev/fox-mac-menubar
./scripts/build-app.sh
open dist/FoxSolarMonitor.app
```

To install permanently (and enable **Launch at Login**):

```bash
cp -R dist/FoxSolarMonitor.app /Applications/
open /Applications/FoxSolarMonitor.app
```

## First-Time Setup

1. Click `☀ Setup` in the macOS menu bar.
2. Choose **Direct Modbus TCP** (enter your inverter's IP, port `502`, unit ID `247`) or **ESP32 Web API** (default `fox-monitor.local`).
3. Click **Save & Test**.

## Tests

```bash
swift test
```
