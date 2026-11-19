# Battery Toolkit — Build Plan

A native macOS menu bar app for battery health, charge control and
"why is my battery draining" insights. Lightweight by design:
**< 30 MB RAM, < 0.1% CPU when idle.**

- **Platform:** Apple Silicon only, macOS 15+
- **Distribution:** Developer ID + notarization, `.dmg` + Sparkle updates
  (Homebrew / Setapp later)
- **Business model:** Free tier + Pro (see bottom)

---

## Architecture

```
┌────────────────────────┐   XPC (signed-client check)   ┌──────────────────────────┐
│  BatteryToolkit.app    │ ────────────────────────────▶ │  Helper daemon (root)    │
│  menu bar UI, sampler, │  narrow commands only:        │  SMC writes, charge-     │
│  insights, predictions │  setLimit, setLED, …          │  limit state machine,    │
│  (user, unprivileged)  │ ◀──────────────────────────── │  root-only process stats │
└──────────┬─────────────┘        state / events         └──────────┬───────────────┘
           │                                                       │
           └──────────────► BatteryCore (Swift package) ◄──────────┘
                            IOKit battery, SMC, IOReport, process energy,
                            models, SQLite history, prediction math
```

**Rules**
- The helper exposes *specific* commands (never "write arbitrary SMC key").
- Fail-safe: if the helper stops or is uninstalled, charging returns to normal.
- Every private API / SMC key is probed at startup; unsupported → feature
  disabled with a clear message, never a crash.
- Sampling is adaptive: 1 Hz while the popover is open, 30–60 s otherwise,
  plus event-driven updates (power source change notifications).
- All data stays on the Mac.

**Repo layout**
```
Packages/BatteryCore/      Swift package — all hardware + logic, testable from CLI
  Sources/CSMC/            C structs + IOKit calls for the SMC
  Sources/BatteryCore/     Swift API
  Sources/BatteryUI/       SwiftUI views (pure functions of DashboardState) + LiveModel
  Sources/btdiag/          Diagnostic CLI (dev tool)
  Sources/uipreview/       Renders every UI state to PNG
App/                       Menu bar app: Sources/ + Package.swift (SwiftPM build)
Helper/                    Privileged daemon                        [M3]
Tools/bundle.sh            Wraps the SwiftPM binary into a signed .app
project.yml                XcodeGen spec (same sources; signing/profiling)
Makefile                   run · previews · live · test · stats · xcbuild
```

**Dev workflow (no Xcode window needed):** edit in Zed / Claude Code →
`make run` (SwiftPM release build + bundle, ~18 s) → `make previews` /
`make live` render UI snapshots to PNG → `make stats` for RAM/CPU →
`make xcbuild` / `xctrace` when signing or profiling.

---

## Milestones

### M0 — Foundation
- [x] Repo, plan
- [x] `BatteryCore` package: battery reader (IOKit `AppleSmartBattery`)
- [x] SMC reader (read-only) + charge-control key probe, temperature, cell voltages
- [x] `btdiag` CLI: `battery`, `watch`, `json`, `smc probe`, `smc read`, `smc list`
- [x] Unit tests written — run once Xcode is set up (`swift test`; CLT lacks `Testing`)
- [ ] **Find the macOS 27 charge-inhibit key** (CHTE is gone — see findings)

### M1 — Monitoring core
- [x] IOReport sampler (runtime-loaded `libIOReport`) — GPU energy works;
      **CPU/ANE/DRAM/DISP energy read 0 unprivileged on macOS 27** (root check pending)
- [x] Live system power from SMC: `PSTR` total, `PDTR` adapter, `B0AC` battery mA (~1 Hz)
- [x] Per-process energy (`proc_pid_rusage` v6: `ri_energy_nj`, wakeups, disk I/O),
      rolled up to apps via the responsible-PID API — works unprivileged
- [x] Power assertions (who is keeping the Mac / display awake)
- [x] Brightness (DisplayServices), displays, lid, thermal state, Low Power Mode,
      last wake/sleep reason
- [x] SQLite store: minute rows → hourly rollups, app energy merge, tests
- [x] `Recorder`: ties it together (≈12 MB RSS, ≈0.26% CPU in a debug build at 5 s ticks)
- [ ] Keyboard backlight (CoreBrightness, private)
- [ ] Sleep/wake events + overnight drain (NSWorkspace notifications in the app, M2)
- [ ] CPU/GPU frequencies & residency (IOReport state channels)
- [ ] Root-only process visibility via the helper (M3)
- [x] Native charge limit read (powerd `ChargeCtrlPolicy` archive, unprivileged)

### M2 — Menu bar app
- [x] XcodeGen `project.yml` + SwiftPM app build (`make run`), ad-hoc signing
- [x] Menu bar item (%, W, both, icon), popover: status, power tiles, 24 h chart
      with limit line, top apps (Now / 24 h), "keeping awake", health footer
- [x] Snapshot previews (`make previews` → 19 PNGs, light + dark; `make live`)
- [x] Settings window (menu bar style, open at login, charge limit, about)
- [x] Adaptive sampling: 10 s background, 2 s + live per-app while open.
      **Measured: 19 MB footprint, 0.0% CPU idle** (release)
- [ ] Sleep/wake + overnight drain (NSWorkspace notifications)
- [ ] App icon
- [ ] Product name — "Battery Toolkit" clashes with mhaeuser's app; pick before launch

### M3 — Charge control (helper)
- [ ] Helper daemon via `SMAppService`, XPC with code-signing requirement
- [ ] Dev install script (launchd plist) until signing is set up
- [ ] Charge limit with sailing range (e.g. stop at 80, resume at 75)
- [ ] Hold on adapter / force discharge
- [ ] Sleep handling (delay sleep until limit reached / set before sleep)
- [ ] MagSafe LED control
- [ ] Fail-safe + clean uninstall

### M4 — Insights
- [ ] Drain attribution: measured system power vs CPU/GPU/ANE/display/other
- [ ] Per-app "% battery per hour"
- [ ] "What's different today" vs baseline
- [ ] Overnight drain + wake reasons
- [ ] Alerts: runaway app, hot battery, weak charger

### M5 — Predictions
- [ ] Time remaining (recent rate + learned rate for current app mix)
- [ ] Weekly usage profile (hour-of-week)
- [ ] Charging advice ("charge to 90% tonight")
- [ ] Health forecast (date capacity hits 80%)

### M6 — Product
- [ ] Onboarding (helper approval walkthrough)
- [ ] Heat protection, calibration, top-up schedules
- [ ] Shortcuts (App Intents), widgets, CLI
- [ ] Licensing (Paddle / Lemon Squeezy, offline verification), Pro gating
- [ ] Sparkle, Developer ID signing, notarization, DMG, website

---

## Free vs Pro (draft)

| Free | Pro |
|---|---|
| Live stats, health, cycle count | Drain analysis, "what's different today" |
| Charge limit | Heat protection, sailing, calibration, schedules |
| Top apps by energy (24 h) | Full history, predictions, charging advice |
| Menu bar watts | MagSafe LED, Shortcuts, widgets, CLI |

---

## Findings on the dev Mac (M2, macOS 27)

- `AppleSmartBattery` (unprivileged) **no longer exposes** `Temperature`,
  `CellVoltage`, `AppleRawMaxCapacity` at top level. Capacity data lives in
  `BatteryData` (`DesignCapacity`, `FullChargeCapacity`,
  `NominalChargeCapacity`). Temperature must come from SMC (or the helper).
- `PowerTelemetryData.SystemLoad` / `SystemPowerIn` (mW) give real total
  system power — the ground truth for drain attribution.
- `AdapterDetails` gives charger watts, voltage, PD profiles.
- `ChargerData.NotChargingReason` explains why charging is paused
  (observed `0x1000000` at 80% while plugged in — likely macOS's own
  charge management; to be decoded).
- **SMC, read unprivileged (`btdiag smc probe`):**
  - Battery temperature: `TB0T`/`TB1T`/`TB2T` (`flt`, °C) ✅
  - Cell voltages: `BC1V`/`BC2V`/`BC3V` (`ui16`, mV) ✅
  - MagSafe LED: `ACLC` (`ui8`, currently 3) ✅
  - Adapter disable: `CHIE` (`hex_`, 1 byte) ✅
  - Charge inhibit: **`CHTE`, `CH0B`, `CH0C` all absent on macOS 27 —
    confirmed as root too** (`sudo btdiag smc probe` shows the same set), so
    they are removed, not hidden from unprivileged readers.
    Public reports say Apple moved charge control into `powerd` behind a
    private entitlement that third-party apps can't get. Never write unknown
    keys blindly.

## Charge control on macOS 27 — what actually works

- **macOS 26.4+ has a native Charge Limit (80–100%)** in System Settings.
  On this Mac it's active: `/Library/Preferences/com.apple.powerd.charging.plist`
  holds a `ChargeCtrlPolicy` with `reason = manualChargeLimit`,
  `soclimit = 80`, owned by `PowerUIAgent`. User prefs
  `com.apple.batteryui.charging.mac` remember `prior.limit = 80`.
- **AlDente 1.39+ drives this native limit** on Apple Silicon / macOS 26.4+
  instead of writing SMC keys (per its FAQ).
- **Battery Toolkit upstream is archived** (Mar 2026). The installed copy
  here is 1.8 (pre-macOS 27). A community fork sets the native limit by
  writing `mclLimitValue` in `com.apple.smartcharging.topoffprotection`, which
  `PowerUIAgent` passes to `powerd` (private, undocumented).
- macOS 27 does its own periodic "micro-calibration" to 100% that no
  third-party app can block.

**Root write tests on this Mac (2026-11-18, `btdiag test …`):**
- **`CHIE = 0x08` cuts adapter power — WORKS.** Adapter draw fell 7.1 W →
  0.18 W within ~2 s, battery took over at ≈ −550 mA, restored to `00`
  cleanly. This gives us sub-80% limits, sailing and discharge-while-plugged.
- **`ACLC` writes are accepted** (no SMC error); read-back lags one write
  behind (the SMC applies writes asynchronously). **LED change confirmed by
  eye — WORKS** (off / orange / green / system control).
- **IOReport CPU/ANE/DRAM/DISP energy is 0 even as root** on macOS 27; only
  GPU Energy reports. CPU power must come from summed per-process energy
  (`ri_energy_nj`, all processes via the helper) — candidate SMC rails
  (`PHPC`, `PHPS`, `PHPM`) to be correlated against load.

**Our M3 strategy (in order):**
1. **Native limit (80–100%)** — read/set Apple's charge limit the way
   System Settings does. Investigate the PowerUIAgent / smartcharging path.
   Most robust: Apple-supported behaviour, survives sleep, no root SMC writes.
2. **Adapter cutoff via `CHIE`** (root, helper) — for limits below 80%,
   sailing ranges and "discharge while plugged in". Only enforceable while
   awake. Verify `CHIE` is actually writable as root on macOS 27 first.
3. **MagSafe LED via `ACLC`** (root) — verified: 01 off, 04 orange, 03 green,
   00 system control.
4. Our value-add on top: heat protection, schedules, top-up, insights —
   these are logic layered on 1–3, not new hardware access.
- Battery registry values refresh every few seconds, not per second; 1 Hz
  power readings will come from IOReport in M1.
