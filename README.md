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
  <a href="https://github.com/kaushik-3009/stamina/releases/latest"><b>Download the latest release</b></a> ·
  <a href="https://stamina-mac.vercel.app">Website</a>
</p>

<p align="center">
  <a href="https://stamina-mac.vercel.app"><b>Website</b></a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
  <a href="#building">Building</a> &nbsp;·&nbsp;
  <a href="docs/LAUNCH.md">Launch checklist</a>
</p>

<p align="center">
  <a href="https://stamina-mac.vercel.app"><img src="docs/images/website-hero.jpg" width="900" alt="Stamina website hero"></a>
</p>

---

## Features

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/images/app-insights.png" alt="Insights with a one-tap fix"></td>
    <td width="33%" valign="top"><img src="docs/images/app-apps.png" alt="Energy use per app"></td>
    <td width="33%" valign="top"><img src="docs/images/app-limit.png" alt="Held at the 80% limit"><br><br><img src="docs/images/app-charging.png" alt="Charging toward the limit"></td>
  </tr>
  <tr>
    <td align="center"><sub>What is draining the battery, and the fix</sub></td>
    <td align="center"><sub>Energy per app, in %/h and watts</sub></td>
    <td align="center"><sub>Held at 80% while running on the charger</sub></td>
  </tr>
</table>

| | Free | Pro |
|---|:---:|:---:|
| Charge limit, held on the charger: at 80–95% the Mac runs from the adapter and the battery stays put | ✓ | ✓ |
| Menu bar battery showing the real level, your limit and charging state | ✓ | ✓ |
| Live power, health, cycle count, temperature | ✓ | ✓ |
| Top apps by energy (%/h and watts) | ✓ | ✓ |
| Low Power Mode automation | ✓ | ✓ |
| Low-battery and limit alerts | ✓ | ✓ |
| `stamina` command for Terminal | ✓ | ✓ |
| Insights with one-tap fixes (runaway apps, background apps, brightness, sleep drain) | | ✓ |
| Battery Report: weekly drain heatmap, charging habits, charge sessions, energy share, health trend | | ✓ |
| Time-left prediction, charging advice, health forecast | | ✓ |
| Today vs usual: what changed when the battery drains faster | | ✓ |
| Calendar advice: a full charge before trips and long days | | ✓ |
| Keyboard light off or dimmed on battery | | ✓ |
| Heat protection, calibration, scheduled and one-tap top-ups | | ✓ |
| Run on battery while plugged in, MagSafe light control | | ✓ |
| Desktop widgets and Shortcuts actions | | ✓ |

Everything runs locally. There is no account, and no usage data leaves the Mac.

<details>
<summary><b>The Battery Report</b>: when the battery drains, how it gets charged, and where the energy goes</summary>
<br>
<p align="center"><img src="docs/images/app-report.png" width="620" alt="Battery Report window"></p>
</details>

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.png">
  <img src="docs/images/architecture-light.png" alt="Architecture: the Stamina app reads battery and energy data, keeps history and runs analysis; a root helper applies the charge policy over XPC by writing SMC keys and Low Power Mode">
</picture>

- **Data sources:** `AppleSmartBattery` (IOKit), SMC reads, IOReport energy counters, per-process `proc_pid_rusage`, power assertions, DisplayServices brightness.
- **Charge control:** a small root helper registered with `SMAppService` writes SMC keys. Policy order: unplugged > safety floor > calibration > heat > discharge > top-up/boost > native limit > limit/resting.
- **Holding on the charger:** SMC can only cut the adapter, which makes the battery drain and recharge (80 → 75 → 80). For limits of 80, 85, 90 or 95%, the app sets macOS's own Charge Limit through PowerUI (`PowerUISmartChargeClient`), so the Mac runs from the adapter and the battery stays at the limit. The helper then only cuts the adapter to bring a fuller battery down to the limit. Boosts, top-ups and calibration lift the macOS limit and put it back. Limits below 80% keep the resting range.
- **Helper updates:** with `SMAppService` the helper runs from inside the app and restarts itself when an update replaces it. A developer install (`make helper`) is a copy, so the app offers to update it with one password prompt when it differs.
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
| `Packages/BatteryCore/Sources/stamina` | The `stamina` command-line tool (shipped in the app) |
| `Packages/BatteryCore/Sources/btdiag` | Diagnostics CLI for SMC, IOReport and the helper |
| `Packages/BatteryCore/Sources/uipreview` | Renders UI states to PNG without Xcode |
| `Tools/` | Icon and diagram generators, helper install, embed/sign, release, Sparkle scripts |
| `website/` | Marketing site (static, deployed on Vercel via the root `vercel.json`) |
| `docs/images/` | README images and the architecture diagram (`Tools/diagram/render.sh`) |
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
Tools/package.sh      # DMG + Sparkle appcast into website/, then push to publish
```

Diagnostics:

```bash
make diag && Packages/BatteryCore/.build/release/btdiag helper status
```

## Website

`website/` is plain HTML and CSS with no build step. It is live at **https://stamina-mac.vercel.app** and redeploys on every push to `main` (the root `vercel.json` serves `website/`). Preview it locally with:

```bash
python3 -m http.server 8765 -d website
```

<table>
  <tr>
    <td width="50%"><a href="https://stamina-mac.vercel.app"><img src="docs/images/website-limit.jpg" alt="Charge limit section"></a></td>
    <td width="50%"><a href="https://stamina-mac.vercel.app#features"><img src="docs/images/website-features.jpg" alt="Features section"></a></td>
  </tr>
  <tr>
    <td><a href="https://stamina-mac.vercel.app#report"><img src="docs/images/website-report.jpg" alt="Battery Report section"></a></td>
    <td><a href="https://stamina-mac.vercel.app#pricing"><img src="docs/images/website-pricing.jpg" alt="Pricing section"></a></td>
  </tr>
</table>

## Status

Pre-release. Charge control, insights, predictions, the Battery Report, widgets, Shortcuts and Sparkle are in place. Remaining launch work (Developer ID signing, notarization, payments, appcast hosting) is tracked in [`docs/LAUNCH.md`](docs/LAUNCH.md) and [`PLAN.md`](PLAN.md).

---

<p align="center"><sub>© 2026 Stamina. All rights reserved.</sub></p>
