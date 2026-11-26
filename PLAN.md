# Stamina (working name was Battery Toolkit) — Build Plan

A native macOS menu bar app for battery health, charge control and
"why is my battery draining" insights. Lightweight by design:
**< 30 MB RAM, < 0.1% CPU when idle.**

- **Platform:** Apple Silicon only, macOS 15+
- **Distribution:** Developer ID + notarization, `.dmg` + Sparkle updates
  (Homebrew / Setapp later)
- **Business model:** free and open source, MIT License (changed from free + Pro on 2026-11-26)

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
- [x] Keyboard backlight (CoreBrightness, private): reader, insight, on-battery automation, `stamina keyboard`
- [x] Sleep/wake events + overnight drain (done in M4)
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
- [x] Sleep/wake + overnight drain (done in M4)
- [x] App icon (Tools/icon, `make icon`)
- [x] Product name: Stamina

### M3 — Charge control (helper)
- [x] `ChargeControl` target: `ChargeConfig` (sanitised server-side), pure
      `ChargePolicy.decide` state machine + 7 tests, JSON-over-XPC contract
- [x] `batteryhelper` root daemon: NSXPCListener with per-connection
      code-signing requirement, power-source + sleep/wake notifications,
      adaptive re-check (10 s near a threshold, 60 s otherwise)
- [x] Dev install: `make helper` (launchd plist, KeepAlive, log at
      /var/log/dev.batterytoolkit.helper.log), `make helper-uninstall`
- [x] Charge limit 20–95% with sailing range (adapter cut via `CHIE`);
      defers to macOS's native limit when that is lower or equal
- [x] Discharge-while-plugged-in to a target (one-shot)
- [x] MagSafe LED: automatic / off (re-applied on plug events)
- [x] Fail-safe: SIGTERM/INT/HUP restore `CHIE=00 ACLC=00`; unplugged or
      ≤10% always charges; asleep with <30% headroom → adapter back on
- [x] App: Charging settings tab, "Sailing" state in popover, `btdiag helper …`
- [x] Verified on hardware: 75% limit at 80% → adapter cut, held steady
      (PDTR 0.18 W, battery −500 mA), XPC rejects unsigned clients, `off` restores
- [x] **Bug found & fixed — flapping.** With `CHIE=08`, macOS reports
      `ExternalConnected = No` ~1 s later; the helper read that as "unplugged",
      restored the adapter, and re-cut every second (screen dimmed/undimmed via
      macOS's on-battery brightness). Fix: plug state while cut comes from
      `AdapterDetails.Watts` (USB-PD contract survives the cut); 5 s settle
      after each switch; flap guard pauses the limit 10 min after >3 switches
      in 2 min. SMC `AC-*` keys don't reflect the cut (AC-M just cycles).
- [x] Verify full sail cycle — 2026-11-19: limit 78 / range 2 → OFF at 78, ON at 76, OFF at 78.
      While cut, IOKit reports ExternalConnected=No; AdapterDetails still present (fallback works)
- [ ] Verify: sleep with adapter cut, LED-off persistence, AdapterDetails on physical unplug
- Note: while sailing the Mac *is* on battery, so macOS applies on-battery
  display settings once per transition ("Slightly dim the display on battery").
  Mention in onboarding.
- Note: the helper owns `CHIE`; it will undo other tools' writes (e.g. AlDente
  if both installed). Detect & warn in M6 onboarding.
- [ ] `SMAppService.daemon` registration + onboarding (needs Developer ID, M6)
- [ ] Release code-signing requirement (team ID) instead of dev identifiers
- [ ] True "hold" below 80% (charge inhibit without draining) — no known key on
      macOS 27; investigate setting powerd's native limit below 80

### M4 — Insights
- [x] `InsightEngine` (pure, 8 tests): 10 rules → ranked `Insight`s
      (warning / tip / info) with "quit it → +X min" style estimates
- [x] Live power breakdown: Display (brightness model, ~0.6–5 W) / Apps
      (measured process energy) / System (remainder), recomputed every tick
- [x] "What's different today": on-battery W today vs the past 7 days, names
      the app with the biggest increase; per-app spikes (≥2× its usual day)
- [x] Overnight drain: app records sleep sessions (NSWorkspace) with wake
      reason; >1%/h flagged
- [x] Alerts: runaway app (≥2.5 W over 10 min), hot / warm-while-charging
      battery, charger can't keep up / slow charger, screen kept awake, high
      brightness on battery, Low Power Mode at ≤25%, busy GPU
- [x] Store schema v2 (migrates in place): on-battery minutes in hourly
      rollups, `sleep_sessions`, range queries, `dischargeWatts`
- [x] System notifications for warnings (opt-in; Settings → Notifications)
- [x] Per-app "% battery per hour" in the app list
- [ ] Root processes (WindowServer, kernel_task) in Apps via the helper
- [ ] Per-model display power curve (calibrate by sweeping brightness)

### M5 — Predictions
- [x] Time remaining: blend of instant draw (0.2), last 15 min (0.5) and this
      hour-of-week's usual draw (0.3), with a range; "if unplugged now" when
      plugged; time to limit with slower charging above 80%
- [x] Weekly usage profile: 168 hour-of-week slots (unplugged fraction,
      on-battery W) from the last 28 days of hourly + minute rows
- [x] Charging advice: next usual unplugged stretch in 24 h → % needed
      (+10% spare) vs current limit → "80% is plenty" / "charge to 90%
      before 9 AM"; learns for 3 days first
- [x] Health forecast: daily health log (schema v3); cycles to 80% from wear
      per cycle; date when ≥14 days of history (regression on health)
- [x] Popover split into Insights / Apps / History tabs (max ≈660 pt tall)
- [x] One-click boost from charging advice (helper `boost`), "Quit app" on runaway insight
- [ ] Per-app-mix learned rate (needs weeks of data)
- [x] Weekly profile view (heatmap) in the Battery Report window

### M6 — Product
- [x] Onboarding window (4 steps): welcome, helper install/approval status,
      "good to know" (conflicting tools detected: AlDente, Battery Toolkit,
      batt; macOS limit; screen dimming; sleep), open at login
- [x] Heat protection (pause charging ≥ N °C, 3 °C hysteresis), top-up
      schedule (weekdays + time → raise limit 3 h before, 1 h grace),
      calibration (15% → 100% → rest 1 h; waits if macOS limit blocks 100%).
      Policy tests; old config files still decode
- [x] Licensing: Ed25519-signed offline keys (`BTK1-…`), `licensetool`
      (`make license EMAIL=…`), private key at ~/.config/battery-toolkit
      (**back it up**), 14-day trial (prefs + file), Pro gating (insights,
      predictions, sailing range, heat, schedules, calibration, discharge, LED)
- [x] Helper bundled in the .app for `SMAppService.daemon` + install/approval UI
- [x] `Tools/release.sh`: team-pinned XPC requirement (`-DRELEASE`), Developer
      ID signing, notarization, stapled DMG
- [ ] **Needs Apple Developer account:** run release.sh; test SMAppService path
- [~] Payment provider: dropped, the app is free and open source (2026-11-26)
- [x] Sparkle 2 integrated (SPM, About → Check for Updates, nested code re-signed in embed-helper.sh);
      inert until SUPublicEDKey is set — `Tools/sparkle.sh keys`, then `Tools/sparkle.sh appcast <dir>`
- [x] Battery Report window (Pro): weekly drain heatmap, charging habits, recent charge sessions,
      energy share (screen vs apps), daily use, health trend; habit + background-app insights
- [x] Low Power Mode automation (helper runs pmset on rule transitions only) — needs `make helper`
- [x] Settings → General → Remove charge helper
- [x] Keyboard backlight power (private CoreBrightness), signature-checked calls
- [x] Calendar-aware charging advice (EventKit, opt-in): top-up before trips and long days
- [x] Today vs usual card (per awake hour, apps, brightness, sleep)
- [x] Menu bar glyph: real fill, limit notch, charging/plugged badge, red when low
- [x] `stamina` CLI in Contents/Helpers, linked from Settings
- [x] Download page, privacy page, DMG + Sparkle appcast via Tools/package.sh (unnotarized beta)
- [x] Shortcuts (App Intents: status, set limit, charge to full, discharge, MagSafe light) + desktop widget (small/medium). App now builds with xcodebuild (`make app`); widget reads ~/Library/Application Support/Stamina/Widget/snapshot.json via a read-only sandbox exception
      (`sudo xcodebuild -runFirstLaunch` still pending)
- [x] Full window (Overview / Apps / History / Report / Battery / Charging), GPU energy split per app by GPU time
- [x] App detail page: 7-day energy, share on battery, hour-of-day pattern, CPU time, wake-ups
- [x] Charger & cable check (`ChargerCheck`): non-PD, phone chargers (<20 V), 60 W cable cap, slow, can't keep up
- [x] Accessory batteries: HID `BatteryPercent` (Magic devices) + `system_profiler` (AirPods L/R/case), `stamina devices`
- [x] Watched apps: notify once per unplug when a named app uses power on battery
- [x] CSV export (minutes / hours / apps) from the window and `stamina export`; Battery Report share image (1200×630)
- [x] More Shortcuts (charge to 100% once, time left, health, heat protection, calibrate)
- [x] Control Center controls (macOS 26+): limit toggle, charge to 100% once, open. They open `stamina://` links
      the app runs (the sandboxed extension can't reach the helper). Links verified; controls not yet added by hand
- [x] Menu bar styles: time left, percentage inside the battery; glyph redrawn (lighter outline, rounded cap)
- [ ] Translations (String Catalog) once the copy settles
- [x] Product name (Stamina) + app icon; one-page website in website/ (Cloudflare Pages-ready; price placeholder $12)

---

## Free vs Pro

Dropped on 2026-11-26: every feature is free, and the Licensing module was removed.

---|---|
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
