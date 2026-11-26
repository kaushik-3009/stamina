<p align="center">
  <img src="website/img/logo.svg" width="128" height="128" alt="Stamina logo">
</p>

<h1 align="center">Stamina</h1>

<p align="center">
  <b>Battery insights and charge control for Apple silicon Macs.</b><br>
  A free, open source menu bar app: set a charge limit, see what drains your battery, and learn your charging habits.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-111?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%E2%80%93M5-111">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="App size" src="https://img.shields.io/badge/app%20size-9%20MB-a3e95f">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-a3e95f"></a>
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
  <a href="CONTRIBUTING.md">Contributing</a>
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

Free and open source, with every feature included:

- **Charge limit, held on the charger:** at 80–95% the Mac runs from the adapter and the battery rests at the limit. Lower limits use a resting range.
- **Menu bar battery** showing the real level, your limit and charging state.
- **Live power, health, cycle count and temperature**, plus energy per app in %/h and watts, and cost per hour of use.
- **Insights with one-tap fixes:** runaway and background apps, brightness, what woke the Mac during sleep, a Mac working harder than usual (on battery or the charger).
- **Battery Report:** weekly drain heatmap, charging habits, charge sessions, where the energy goes, health over time.
- **Predictions:** time left, charging advice, health forecast, and a top-up learned from when you usually unplug.
- **Weekly summary** of battery used, the biggest app, hours held below full and health.
- **Automation:** Low Power Mode rules, keyboard light on battery, heat protection, calibration, scheduled top-ups, calendar advice before trips, run on battery while plugged in, MagSafe light control.
- **Chargers you've used** and whether each one keeps up, plus a screen power measurement for your Mac.
- **Widgets, Shortcuts actions** and a `stamina` command for Terminal.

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
| `Packages/BatteryCore/Sources/stamina` | The `stamina` command-line tool (shipped in the app) |
| `Packages/BatteryCore/Sources/btdiag` | Diagnostics CLI for SMC, IOReport and the helper |
| `Packages/BatteryCore/Sources/uipreview` | Renders UI states to PNG without Xcode |
| `Tools/` | Icon and diagram generators, helper install, embed/sign, release, Sparkle scripts |
| `website/` | Website (static, deployed on Vercel via the root `vercel.json`) |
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
    <td colspan="2"><a href="https://stamina-mac.vercel.app#report"><img src="docs/images/website-report.jpg" alt="Battery Report section"></a></td>
  </tr>
</table>

## Is the helper safe?

Charge control needs root, because the SMC keys that stop charging can only be written by a privileged process. That part is kept small and readable:

- `Packages/BatteryCore/Sources/batteryhelper` is the whole daemon. It talks only to the Stamina app over XPC and checks the caller's code signature.
- `Packages/BatteryCore/Sources/ChargeControl/ChargePolicy.swift` is a pure function from battery state and settings to "cut the adapter or not". It's covered by `ChargePolicyTests`.
- When the helper exits or is removed, it restores the SMC defaults, so the Mac charges normally.
- Nothing leaves your Mac. There's no account, analytics or network access apart from update checks.

## Status

Beta. Charge control, insights, predictions, the Battery Report, widgets, Shortcuts and Sparkle updates work. Releases aren't notarized yet, so macOS asks you to confirm the first launch (right-click the app → Open). Plans and progress are in [`PLAN.md`](PLAN.md).

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to build and test.

## License

[MIT](LICENSE)
