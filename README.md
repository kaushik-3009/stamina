<p align="center">
  <img src="website/img/logo.svg" width="128" height="128" alt="Stamina logo">
</p>

<h1 align="center">Stamina</h1>

<p align="center">
  <b>Battery insights and charge control for Apple silicon Macs.</b><br>
  A lightweight native menu bar app: set a charge limit, see what drains your battery, and learn your charging habits.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-111?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%E2%80%93M5-111">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="App size" src="https://img.shields.io/badge/app%20size-9%20MB-a3e95f">
  <img alt="Private" src="https://img.shields.io/badge/source-private-555">
</p>

<p align="center">
  <img src="website/img/popover-dark.png" width="340" alt="Stamina menu bar window">
  &nbsp;&nbsp;
  <img src="website/img/report-dark.png" width="440" alt="Battery Report window">
</p>

---

## Features

| | Free | Pro |
|---|:---:|:---:|
| Charge limit with a resting range | ✓ | ✓ |
| Live power, health, cycle count, temperature | ✓ | ✓ |
| Top apps by energy (%/h and watts) | ✓ | ✓ |
| Low Power Mode automation | ✓ | ✓ |
| Low-battery and limit alerts | ✓ | ✓ |
| Insights with one-tap fixes (runaway apps, background apps, brightness, sleep drain) | | ✓ |
| Battery Report: weekly drain heatmap, charging habits, charge sessions, energy share, health trend | | ✓ |
| Time-left prediction, charging advice, health forecast | | ✓ |
| Heat protection, calibration, scheduled and one-tap top-ups | | ✓ |
| Run on battery while plugged in, MagSafe light control | | ✓ |
| Desktop widgets and Shortcuts actions | | ✓ |

Everything runs locally. There is no account, and no usage data leaves the Mac.

## How it works

```
┌──────────────────────────┐   XPC (signed clients only)   ┌───────────────────────────┐
│ Stamina.app (user)       │ ────────────────────────────▶ │ batteryhelper (root)      │
│ SwiftUI menu bar + report│                               │ SMC charge cut (CHIE),    │
│ sampling, insights,      │ ◀──────── status ──────────── │ MagSafe LED (ACLC),       │
│ predictions, widgets     │                               │ pmset Low Power Mode      │
└────────────┬─────────────┘                               └───────────────────────────┘
             │ SQLite history (minute samples → hourly rollups)
             ▼
   ~/Library/Application Support/Stamina
```

- **Data sources:** `AppleSmartBattery` (IOKit), SMC reads, IOReport energy counters, per-process `proc_pid_rusage`, power assertions, DisplayServices brightness.
- **Charge control:** a small root helper registered with `SMAppService` writes SMC keys. Policy order: unplugged > safety floor > calibration > heat > discharge > top-up/boost > native limit > limit/resting.
- **Lightweight by design:** samples every second only while the popover is open, about once a minute otherwise, and reacts to power-source notifications. Roughly 25 MB of memory and ~0% CPU at idle.

## Repository layout

| Path | What it is |
|---|---|
| `App/` | App target (menu bar scene, Battery Report window, Shortcuts intents, Sparkle updater) and the WidgetKit extension |
| `Packages/BatteryCore/Sources/BatteryCore` | Readers, history store, insights, predictions, report builder, alerts |
| `Packages/BatteryCore/Sources/BatteryUI` | SwiftUI views and the live model |
| `Packages/BatteryCore/Sources/ChargeControl` | Charge config and the pure charge policy |
| `Packages/BatteryCore/Sources/batteryhelper` | Privileged helper daemon |
| `Packages/BatteryCore/Sources/Licensing`, `licensetool` | Ed25519 license keys and the issuing tool |
| `Packages/BatteryCore/Sources/btdiag` | Diagnostics CLI for SMC, IOReport and the helper |
| `Packages/BatteryCore/Sources/uipreview` | Renders UI states to PNG without Xcode |
| `Tools/` | Icon generator, helper install, embed/sign, release, Sparkle scripts |
| `website/` | Marketing site (static, deployed on Vercel) |
| `docs/LAUNCH.md` | Step-by-step release checklist |
| `PLAN.md` | Roadmap, findings and progress |

## Building

Requirements: Xcode command-line tools, [XcodeGen](https://github.com/yonaskolb/XcodeGen), an Apple silicon Mac.

```bash
make run              # build the app with xcodebuild and launch it
make helper           # build and install the charge helper (asks for your password)
make test             # run the test suite
make previews         # render every UI state to previews/*.png
make icon             # regenerate the app icon and website logo renders
make release          # Developer ID build, notarize, staple (see docs/LAUNCH.md)
```

Diagnostics:

```bash
make diag && Packages/BatteryCore/.build/release/btdiag helper status
```

## Website

`website/` is plain HTML and CSS with no build step. Preview it locally with:

```bash
python3 -m http.server 8765 -d website
```

## Status

Pre-release. Charge control, insights, predictions, the Battery Report, widgets, Shortcuts and Sparkle are in place. Remaining launch work (Developer ID signing, notarization, payments, appcast hosting) is tracked in [`docs/LAUNCH.md`](docs/LAUNCH.md) and [`PLAN.md`](PLAN.md).

---

<p align="center"><sub>© 2026 Stamina. All rights reserved.</sub></p>
