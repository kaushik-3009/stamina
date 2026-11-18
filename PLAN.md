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
  Sources/btdiag/          Diagnostic CLI (dev tool)
App/                       Menu bar app (XcodeGen project)          [M2]
Helper/                    Privileged daemon                        [M3]
Tools/                     build, sign, snapshot-preview scripts    [M2]
project.yml                XcodeGen spec                            [M2]
```

**Dev workflow (no Xcode window needed):** edit in Zed / Claude Code →
`xcodebuild` from the terminal → `make previews` renders UI snapshots to PNG →
`xctrace` for profiling.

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
- [ ] IOReport sampler: CPU (E/P clusters), GPU, ANE power + frequencies
- [ ] Per-process energy (`proc_pid_rusage` v6: energy, wakeups, disk I/O)
- [ ] Power assertions (who is keeping the Mac awake)
- [ ] Display brightness, keyboard backlight, external displays, thermal state
- [ ] Sleep/wake log + overnight drain
- [ ] SQLite store: in-memory ring buffer → 1-min aggregates → hourly rollups

### M2 — Menu bar app
- [ ] XcodeGen `project.yml`, app target, build/sign scripts
- [ ] Menu bar item (live watts / %), popover with stats + top apps
- [ ] Snapshot previews (`make previews` → PNGs of every UI state)
- [ ] Settings window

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

**Our M3 strategy (in order):**
1. **Native limit (80–100%)** — read/set Apple's charge limit the way
   System Settings does. Investigate the PowerUIAgent / smartcharging path.
   Most robust: Apple-supported behaviour, survives sleep, no root SMC writes.
2. **Adapter cutoff via `CHIE`** (root, helper) — for limits below 80%,
   sailing ranges and "discharge while plugged in". Only enforceable while
   awake. Verify `CHIE` is actually writable as root on macOS 27 first.
3. **MagSafe LED via `ACLC`** (root) — verify writability as root.
4. Our value-add on top: heat protection, schedules, top-up, insights —
   these are logic layered on 1–3, not new hardware access.
- Battery registry values refresh every few seconds, not per second; 1 Hz
  power readings will come from IOReport in M1.
