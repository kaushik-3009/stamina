# Advanced battery analytics

Proposed implementation and test plan • feature/advanced-analytics

Keep the menu bar, widget, notifications and charge controls unchanged. Add an optional Advanced section inside Battery Report. Start with one question we can check on a single Mac. How much energy will the next 30 minutes of unplugged use consume, and does learning from past errors help? Other features below are proposals pending the detailed wishlist.

## 1. Establish a trustworthy baseline

Paths below are relative to Packages/BatteryCore/Sources.

- BatteryCore/Recorder.swift writes minute PowerSample rows. BatteryUI/LiveModel.swift also refreshes when the UI changes. Use one successful minute write as the event source. Never count a view refresh as another observation. Keep existing sampling rates.
- BatteryCore/Predictions/Predictions.swift blends current system power, recent battery drain and historical usage. Extract the unrounded blended watts and component weights into a pure helper shared with Predictor.timeToEmpty. Preserve every current fallback and rounding rule. Freeze baseline parity in tests before adding a candidate.
- BatteryCore/Storage/HistoryStore.swift rolls detailed history into hourly summaries after about 48 hours. Score promptly, before rollup. Older hourly summaries can inform the existing usage profile but cannot reconstruct past live forecasts.
- Keep the experiment opt-in and local. No network, new permissions, helper changes or app names in the forecast log. Disabling stops new collection. Reset deletes experiment rows and learned state without touching normal history.

## 2. First implementation PR — record and score only

1. Add a versioned SQLite migration for forecast windows. Key by UTC start, horizon and experiment version. Save baseline W, candidate W if available, model version, signal availability, starting charge, session ID, LPM and display count. Store end time, coverage, observed Wh and status (pending, scored or excluded with reason). Index pending windows. Retain resolved rows for 30 days initially. Persist model parameters and previous version separately.
2. Open a non-overlapping 30-minute window on an awake, unplugged minute with a valid baseline. Snapshot inputs at issuance. Observe the following 30 one-minute intervals. Close early on sleep, power-source change, restart or clock discontinuity. Invalidate on a missing minute, absent/nonfinite pack power or charging. Record explicit reasons. Handle duplicate callbacks and repeated completion transactionally. Expire unresolved windows on launch.
3. For each accepted interval use negative batteryWatts as positive draw and integrate by duration in hours. Confirm interval boundaries against Recorder.flush and discard mixed-source intervals. Compare observed Wh with frozen forecast W × 0.5 h. Track mean absolute error (MAE), signed bias (forecast minus actual), eligible count and exclusion rate. Never use future data to rebuild inputs. Keep instantaneous system power distinct from measured battery draw.
4. Run scoring off the UI thread through serialized database access. A failed experiment write must leave normal recording and estimates working. Add an aggregate-only local diagnostic summary with version, counts, errors and exclusion reasons.

A 30-minute energy score does not establish time-to-empty accuracy. Separately freeze a time-to-20% forecast at the start of eligible sessions above 20%. Compare minutes only when the Mac actually crosses 20% during continuous awake discharge. Report interrupted sessions separately. Never ask someone to drain to zero.

## 3. Second PR — learn in shadow mode

Use a transparent correction first. After each scored window update a smoothed actual/baseline energy ratio with weight 0.1, initialized at 1 and bounded to 0.8–1.2. Skip tiny denominators below 0.1 Wh. Apply only to future windows. Freeze each prediction before observing its outcome. Log both predictions for identical windows. Start globally per Mac. Investigate errors by LPM, external display and workload changes before splitting into smaller groups.

Proposed thresholds for testing, subject to telemetry review

- Warm up on 12 valid windows. Then freeze a candidate for a separate chronological evaluation of at least 24 additional paired windows across at least five days and three discharge sessions. Compare with both the original predictor and recent draw alone.
- Require at least 10% lower MAE than the original, no worse absolute bias and no worse MAE than recent draw alone. Check per-session results for outliers. If evidence is sparse or inconsistent, keep collecting. Show sample size and date range.
- Promote only within Advanced for the 30-minute estimate. Keep the baseline running. Revert if candidate MAE exceeds baseline by 10% over the latest 12 paired windows, on invalid parameters or after an incompatible model change. Start a fresh evaluation after retraining. Keep runtime changes gated on independent time-to-20% evidence.
- Later estimate uncertainty from held-out residuals and measure empirical coverage. Until then label existing ranges as estimates. Keep battery health trends separate and evaluate over months.

## 4. Third PR — Advanced report

In BatteryUI/ReportView.swift, expose via DashboardState and LiveModel.refreshReport. Show upcoming energy use, predicted versus measured history, typical miss in Wh, direction of bias, data gaps, and which signals contributed. Include collecting, sparse, paused, learning, improved and reverted fixtures. Explain exclusions in plain language.

Next candidates in priority order

1. Compare similar discharge sessions by brightness, display count and LPM. Show observations and sample counts without claiming causality.
2. Break down unexplained drain using existing app energy, system load and sleep sessions. Keep unattributed energy visible and avoid adding overlapping power counters.
3. Track charger shortfalls and time-to-limit error separately. Exclude holds, target changes and interrupted charges. Never let analytics modify charge policy.

## Verification and field trial

Run make test on macOS for each behavior change and make previews for UI changes. Put deterministic tests in Packages/BatteryCore/Tests/BatteryCoreTests. Inject timestamps and use temporary SQLite databases.

| Check | Expected outcome |
| --- | --- |
| 30 minutes at −6 W, baseline 8 W | 3 Wh observed, 4 Wh forecast, +1 Wh bias |
| 15 minutes each at −4 and −12 W | 4 Wh observed, no look-ahead |
| Menu open vs closed, repeated refresh, duplicate minute | Same window count and score for equivalent readings |
| Sleep, brief AC connection, missing data, restart, clock jump | Excluded with reason, zero learning updates |
| Old database upgrade, second launch, rollup, reset | Normal history intact, no duplicate scores, resolved scores survive rollup until expiry or reset |
| Cold start, repeated bias, reversal, corrupt state | Baseline fallback, bounded correction, promotion and rollback gates tested |
| Experiment disabled or storage failure | Existing outputs and charge behavior unchanged |

### First 48–72 hours on an Apple silicon Mac

The clock starts when the instrumented build runs with the experiment enabled. Record model, macOS, build and starting memory/CPU with the feature off. Keep the usual charge limit.

- Day 1 — Aim for two uninterrupted 30-minute battery windows with light use and two under heavier work. Open and close the menu. Plug in mid-window once. Check counters and signed errors against a manual integration of local samples.
- Overnight — Sleep and wake normally. Verify no phantom discharge windows. Check that adapter hold time contributes no training data.
- Day 2 — Repeat light use, change LPM or display setup if available, relaunch during a window and inspect persistence. Compare idle CPU, memory, database growth and wakeups against the disabled run.
- At 48–72 hours — Review issued, scored, pending and excluded counts by reason. Reconcile totals, inspect largest misses, verify the earliest scores survived rollup and check for duplicate updates. Stop rollout on data loss, false scoring, charge-control changes or sustained overhead. Extend if too few windows qualified. This review checks measurement quality. Model promotion requires the longer evaluation above.
