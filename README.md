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
  <img alt="Download size" src="https://img.shields.io/badge/download-5%20MB-a3e95f">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-a3e95f"></a>
</p>

<p align="center">
  <a href="https://github.com/kaushik-3009/stamina/releases/latest"><b>Download</b></a> &nbsp;·&nbsp;
  <a href="https://stamina-mac.vercel.app">Website</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#footprint">Footprint</a> &nbsp;·&nbsp;
  <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

<table align="center">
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

---

## Features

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

## Footprint

| | |
|---|---|
| Download | 5 MB DMG (0.9.5) |
| Memory | about 25 MB once settled |
| CPU at idle | about 0% |
| Sampling | every second with the menu open, about once a minute otherwise |
| Tests | 85 (`make test`) |

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.png">
  <img src="docs/images/architecture-light.png" alt="Architecture: the Stamina app reads battery and energy data, keeps history and runs analysis; a root helper applies the charge policy over XPC by writing SMC keys and Low Power Mode">
</picture>

- **Data sources:** `AppleSmartBattery` (IOKit), SMC reads, IOReport energy counters, per-process `proc_pid_rusage`, power assertions, DisplayServices brightness.
- **Charge control:** a small root helper registered with `SMAppService` writes SMC keys. Policy order: unplugged > safety floor > calibration > heat > discharge > top-up/boost > native limit > limit/resting.
- **Holding on the charger:** SMC can only cut the adapter, which makes the battery drain and recharge (80 → 75 → 80). For limits of 80, 85, 90 or 95%, the app sets macOS's own Charge Limit through PowerUI (`PowerUISmartChargeClient`), so the Mac runs from the adapter and the battery stays at the limit. The helper then only cuts the adapter to bring a fuller battery down to the limit. Boosts, top-ups and calibration lift the macOS limit and put it back. Limits below 80% keep the resting range.
- **Helper updates:** with `SMAppService` the helper runs from inside the app and restarts itself when an update replaces it.
- **Sampling:** the app also reacts to power-source notifications, so plugging in or unplugging shows up at once.

## Is the helper safe?

Charge control needs root, because the SMC keys that stop charging can only be written by a privileged process. That part is small:

- `Packages/BatteryCore/Sources/batteryhelper` is the whole daemon. It talks only to the Stamina app over XPC and checks the caller's code signature.
- `Packages/BatteryCore/Sources/ChargeControl/ChargePolicy.swift` is a pure function from battery state and settings to "cut the adapter or not". It's covered by `ChargePolicyTests`.
- When the helper exits or is removed, it restores the SMC defaults, so the Mac charges normally.
- The only network request is the update check. There's no account or analytics.

## Status

Beta. Charge control, insights, predictions, the Battery Report, widgets, Shortcuts and Sparkle updates work. Releases aren't notarized yet, so macOS asks you to confirm the first launch (right-click the app → Open). Plans and progress are in [`PLAN.md`](PLAN.md).

## Contributing

Setup, building, the repository layout and the release steps: see [CONTRIBUTING.md](CONTRIBUTING.md). Issues and pull requests are welcome.

## License

[MIT](LICENSE)
