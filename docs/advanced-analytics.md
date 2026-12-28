# Stamina analytics research

See the [pipeline overview](analytics/pipeline.md) for memory and disk estimates, browser coverage, storage schemas, development history and download availability.

## Current decision — three days of standalone collection

Start with the [72-hour pilot](../research/pilot/README.md). Record all charge levels and power states. The 80% to 30% example is optional. See [what the pilot records](analytics/telemetry.md) for the complete inventory and session rules. Collect during ordinary use, check early for missing sensors, and analyze after three days. Do not wait for a full week. Leave Stamina and charge control untouched. The original wording and earlier proposals are preserved below or in the linked research records. Earlier schedules and proposals do not override this decision.

### Power and sampling during the pilot

The standalone pilot moved from 15 to 10 seconds per detailed snapshot. Keep battery-only use, adapter cutoff, charging, adapter-only holds, mixed supply and ambiguous states separate. Read saved Stamina limits and controller evidence passively. Keep every mode for comparison. Only verified battery-only discharge qualifies for the unplugged experiment counts. Collection is local by default. A separate opt-in job can back up raw data to a private GitHub repository. Never add study artifacts to the public app repository.

### Graphics, memory and browser coverage

Use the [telemetry guide](analytics/telemetry.md) for sensor availability and units. The standalone pilot reads CPU and GPU temperatures on the base M2. It samples accelerator utilization and GPU client time, built-in brightness, RAM categories, kernel memory pressure, swap capacity and per-process network bytes. Treat resets, missing birth times and gaps as attribution boundaries. The [browser adapters](analytics/telemetry.md#browser-setup) collect regular-window tab selection and ordering where available. Measure successful tab reads separately for each browser and source. Keep browser-wide energy and network activity shared unless a separate experiment establishes a tab link.

### Speaker playback during the pilot

Track Core Audio output streams, process IDs, device category, default route, mute and scalar volume alongside battery observations. Keep unknown and muted observations distinct. For later comparisons, match workload, display settings and power state across idle, muted and unmuted speaker intervals. Compare output routes separately. An open stream can carry silence, and concurrent decoding or video can confound estimates of speaker power. No audio capture or automatic playback.

### Priorities for this iteration

1. Energy per completed task is out of scope. Keep process and agent observations for attribution.
2. Deferred energy cost is out of scope. Keep time ordering and normal sleep-gap handling.
3. **Application update regression detection is deferred.** After initial data review, design a version-aware baseline per app, OS and hardware. Record version changes only through an allowlisted inventory. Compare matched task, visibility, charge state, thermal start, brightness, peripheral state and time since update. Separate one-time indexing and cold caches from persistent changes. Use paired repeated runs, uncertainty intervals, a minimum meaningful effect and negative controls. Require persistence before flagging a regression. If multiple versions changed or no comparable pre-update data exists, mark the result inconclusive. The initial pilot does not collect app version histories.
4. **Intelligent experiment selection is the first analysis priority.** The pilot implements a small coverage heuristic. First check missing or stale sources, then inspect which combinations are absent. Chrome and VS Code visible together for most samples would leave their individual effects uncertain. Recommend a short randomized comparison with neither, each alone and both. Match brightness, content and ambient conditions. Rotate focus and split ratios in later blocks. Never launch workloads or change settings automatically.
   
   After the pilot, estimate independent session counts, collinearity, prediction uncertainty, exposure frequency and plausible savings. Rank candidate experiments by expected reduction in decision uncertainty times exposure and potential impact, divided by user effort and measurement cost. Prefer missing contrasts over repeating redundant samples. Show the question, supporting counts, confounders, protocol, estimated effort and stopping rule. Repeat only while evidence improves. Evaluate selection against random and fixed schedules by held-out error reduction per minute. Log rejected suggestions to avoid repeated prompts. A high model error can indicate missing instrumentation rather than a need for more training.
5. **Self-optimizing telemetry comes last.** First freeze and validate a high-detail reference dataset and attribution benchmarks. Replay reduced cadences and remove one feature family at a time. Measure prediction error, calibration, linkage coverage, missed short jobs and rare-event recall. Replay alone cannot measure collector energy. Run matched live trials with probes enabled and disabled, measuring CPU, wakeups, memory, writes, storage and incremental Wh. Choose the least expensive policy within agreed accuracy and coverage tolerances. Only then test idle backoff, bounded event bursts and random control samples. Preserve a minimum reference stream, record policy versions and inclusion probabilities, detect drift and revert to a known fixed schedule when accuracy or coverage degrades. Storage guards during the pilot are separate from learned scheduling.

**At 72 hours** review sensor coverage, gaps, measured discharge, identity quality and storage cost before fitting anything. Compare a simple baseline on the first two days with a chronological day-three check if sufficient comparable windows exist. Keep the result exploratory. Do not auto-promote models or infer update effects from three days.

| Read in order | Purpose |
| --- | --- |
| [Original research brief](analytics/original-brief.md) | Verbatim source, including the full signal inventory, algorithms, examples and long-term vision |
| [Process, agent and browser attribution](analytics/attribution.md) | Codex and Claude subagents, tool jobs, Chrome windows and tabs, shared processes, evidence and accounting |
| [Archived seven-day study](analytics/seven-day-study.md) | Extended reference plan, storage, telemetry, benchmarks, learning protocol and additional experiments |
| Earlier roadmap below | Historical implementation ideas, metrics and forecast test cases for later evaluation |

The current three-day pilot takes precedence. The original examples and proposed thresholds are not measurements.

## Earlier integration roadmap (deferred)


Design and test plan for feature/advanced-analytics. First target is the M2 Air with 8 GB RAM and 256 GB storage. All proposed metrics, budgets and timelines require validation. The examples in the feature brief are illustrative.

The first end-to-end demonstration should explain a Chrome and VS Code session. Show measured battery Wh, estimated contributions, foreground and visible time, shared costs, unexplained energy and a tested estimate of what changing brightness would save. Keep the existing popover, Battery Report defaults, widget, alerts and charge policy intact. Advanced is opt-in, local and read-only with respect to system settings.

## Build order and acceptance criteria

| Proposed sprint | Deliverable | Exit check |
| --- | --- | --- |
| Week 1 | Extend btdiag with a headless Swift capability probe and versioned export | Each signal reports availability, units, update cadence, missingness, cost and permission state on the M2 |
| Weeks 2–3 | Opt-in event and interval collection, bounded storage, replay and coverage report | Pass the 48–72 hour collection trial below and measure overhead before increasing rates |
| Weeks 4–5 | App families, foreground time and visible window area | Verify helper ownership and labeled multi-window scenes |
| Weeks 6–7 | Local Python benchmark runner and repeatable workload fixtures | Reproduce matched baseline and treatment runs from a manifest |
| Weeks 8–9 | System model, app estimates and energy reconciliation | Beat simple baselines on unseen sessions and report residuals |
| Weeks 10–11 | Thermal response, runtime scoring and personalization | Compare with persistence and moving averages on future days |
| Weeks 12–13 | Native Advanced report and simulator | Every estimate shows evidence, uncertainty or an explicit unavailable state |
| Weeks 14–16 | Joint effects, validated recommendations and optimization | Verify interventions, sampling tradeoffs and fallback behavior |

These are planning estimates. Begin logging baseline forecasts as soon as the collector is reliable. No need to wait until week 11 for labels.

## First pull request — capability probe

Reuse BatteryCore readers through a separate btdiag command. Proposed interface is `btdiag probe --duration 300 --format json`. Emit a schema version, hardware and OS, requested and effective intervals, distinct sensor updates, cost per read, and status per field. Report unavailable, denied, stale and invalid separately. Compare a short idle run with a light workload. Test with injected sensors and a fake clock. Do not install or extend the charge helper.

| Signal group | Capture or probe | Validation and fallback |
| --- | --- | --- |
| Battery and adapter | Voltage, signed current, pack W, capacity, cycles, temperature, source, charge speed, limit, LPM | Check units and sign on plug/unplug. Track high-charge and heat exposure, sleep drain and time since charge. Separate helper-cut operation from true unplugging |
| CPU and GPU | Per-process CPU time, wakeups, threads, available instruction counters, GPU energy, graphics and media activity | Check monotonic deltas. Keep unsupported core or GPU detail system-wide or unknown |
| Memory and storage | Footprint, pressure, compression, swap and disk byte deltas | Separate system pressure from app footprint. Flag resets, cache effects and missing counters |
| Network and Wi-Fi | Byte rates, burst timing, interface, signal and link quality when available | Compare identical local transfers. Do not collect SSIDs, addresses, destinations or payloads |
| Display and activity | Brightness, displays, geometry, scale, refresh, focus, visibility, idle duration, audio and peripheral state | Prefer events. No keystrokes, window titles, screenshots or content. Fall back to focus only if geometry is unavailable |
| Thermal and environment | Sensor identity, thermal state, workload, power source, optional manually logged ambient temperature | Distinguish battery and chip readings. Never substitute an unavailable sensor silently |

Treat restricted interfaces as optional experiments. Start unprivileged. Log only coarse activity and local app identifiers. Explicit export defaults to pseudonyms and relative times. Keep raw data out of Git.

## Collection and storage

- Keep normal Stamina sampling unchanged. In Advanced, benchmark the brief's candidate intervals against the existing cadence. Try 5 s for power, GPU, network and disk, 3 s CPU, 10 s memory and thermal, 2 s geometry plus events. Back off to 15–30 s or events when idle. Limit 0.5–2 s diagnostics to timed runs. Coalesce timers, batch writes and skip stale reads. Remove signals that cost more than their measured benefit.
- Keep one owner for each counter. Fan out immutable observations to Recorder and a separate bounded Advanced store. Use monotonic elapsed time for integration, UTC for joins, a boot/session ID and quality flags. Split intervals at sleep, wake, source and helper transitions. Never bridge gaps. Integrate raw watts by trapezoid over elapsed seconds divided by 3600. Use interval means directly when already averaged.
- Store runs, system intervals, app intervals, visibility events, experiment assignments, model versions and predictions separately. Key process deltas by PID plus start time. Use bundle identity, ancestry and helper evidence to group renderers and child tools. Keep ambiguous work shared or unknown. Test PID reuse, reparenting, app relaunch and disappearing processes.
- Compute visible region by clipping windows to each display and subtracting the union of opaque windows above them. Union regions per app before counting area. Keep focus independent. Test overlaps, minimized windows, Spaces, scaling, transparency and split screen. Mark uncertain scenes. Never assign WindowServer entirely to the focused app.
- Aggregate process deltas in memory. Target raw intervals for 24 h, 30 s through day 7, 1 min through day 30, 15 min through month 6, then hourly or daily. Enforce a 500 MB budget including SQLite sidecars by compacting early. Preserve duration, valid counts and energy sums. Existing HistoryStore retention is independent. Reset clears all Advanced data.

## Controlled experiments and evaluation

Build a local Python runner under benchmarks/ with a seeded randomized order, workload scripts, a manifest and a report per run. Log build, Mac, OS, app versions, starting charge, display state, thermal state, ambient conditions if known, warm-up, cooldown, workload duration and exclusions. Use matched charge ranges and fixed brightness. Restore any test settings. Start with five paired repetitions per condition and expand when uncertainty is high.

1. Compare Stamina off, existing Stamina, Advanced closed and Advanced open. Use the same independent low-rate reference in each run so the off condition remains measurable. Report paired differences and confidence intervals. If resolution cannot distinguish 0.1 W, report inconclusive.
2. Sweep brightness, external display, CPU, GPU, memory pressure, disk, local network, video decode and sleep individually. Compare idle, A, B and A+B. Estimate interaction as P(A+B) − P(A) − P(B) + P(idle). Repeat with matched temperatures.
3. Replay Chrome/VS Code area ratios 100/0, 75/25, 50/50 with each app focused, 25/75 and 0/100. Repeat static, scrolling, video and animation inputs. Hold content, resolution, volume and other apps fixed. Compare predictions with and without visibility features.
4. Split by whole session and chronological day before preprocessing. Reserve unseen workloads and later a second Mac for transfer tests. Report paired session-level intervals, coverage, missingness and regressions by workload. Never train on future rows or use contemporaneous pack power as a feature to explain itself.

Provisional targets from the brief, not achieved results

| Measure | Goal |
| --- | --- |
| One-minute mean absolute power error / hourly energy error | <0.5 W / <5% |
| Incremental app energy error in controlled runs / stable runtime error | <15% / <10% |
| Temperature MAE / labeled visibility accuracy | <2°C / >97% |
| Collector CPU / memory / incremental power / database | <0.5% of one core / <75 MB / <0.1 W / <500 MB |

Define visibility accuracy as the fraction of labeled scenes within five percentage points of visible area per app. Report absolute Wh when incremental energy is near zero. Distinguish total Stamina overhead from incremental Advanced overhead.

## Models and self-correction

1. Fit idle and display baselines first. Add regularized regression over CPU time, GPU, wakeups, disk, network bursts, pressure and thermal lags. Compare with nonlinear trees only on held-out workloads. Keep Python for experiments and ship a versioned Swift evaluator with shared golden fixtures.
2. Use measured discharge as the system reference. Show baseline, app estimates, shared costs and signed residual. Never sum overlapping counters or force a perfect fit. Validate app increments with paired interventions. Use approximate Shapley allocations for supported interactions only, labeled as model allocations. Observational correlations cannot establish savings.
3. Fit a first-order thermal model on heating and cooling runs. Compare against last-temperature persistence. Attribute lagged contributions only where power estimates are supported. Check stability across starting temperatures.
4. Compare moving average, exponential smoothing, current Predictor, workload-conditioned and personalized forecasts. Track empirical coverage and width for a proposed 90% interval. Detect sustained anomalies against comparable workloads using robust residuals, with cooldown and duplicate suppression.
5. Score every model against its own evidence. System and thermal models use future measured outcomes. App and simulator updates require matched experiments. User feedback can suppress noisy suggestions but cannot establish wattage. Keep versioned candidates in shadow mode, evaluate on later sessions, retain the last good model and reset on drift or incompatible hardware. The detailed forecast protocol below is the first learning loop.

## Advanced report

| View | Primary question |
| --- | --- |
| Overview | How many Wh remain and how uncertain is runtime? |
| Applications | What did each app family use while focused, visible or in the background? |
| Timeline | Which events coincided with a power spike, wake or pressure increase? |
| Hardware | Which components were active and which readings are missing? |
| Battery health | How are capacity, cycles, charging patterns and heat exposure changing? |
| Insights | What changed relative to similar sessions and what evidence supports a recommendation? |
| Simulator | What happens if I change brightness, close an app, disconnect a display, pause sync or enable LPM? |
| Diagnostics | Which samples, model versions, exclusions, accuracy and overhead support these answers? |

For the simulator, recompute the full joint scenario. Extra minutes = 60 × remaining Wh × (1 / scenario W − 1 / current W). Require positive supported power estimates. Show uncertainty and decline unsupported combinations. Do not add individual savings or automatically change settings.

## Forecast implementation and field protocol

## 1. Establish a trustworthy baseline

Paths below are relative to Packages/BatteryCore/Sources.

- BatteryCore/Recorder.swift writes minute PowerSample rows. BatteryUI/LiveModel.swift also refreshes when the UI changes. Use one successful minute write as the event source. Never count a view refresh as another observation. Use the existing minute cadence for forecast issuance.
- BatteryCore/Predictions/Predictions.swift blends current system power, recent battery drain and historical usage. Extract the unrounded blended watts and component weights into a pure helper shared with Predictor.timeToEmpty. Preserve every current fallback and rounding rule. Freeze baseline parity in tests before adding a candidate.
- BatteryCore/Storage/HistoryStore.swift rolls detailed history into hourly summaries after about 48 hours. Score promptly, before rollup. Older hourly summaries can inform the existing usage profile but cannot reconstruct past live forecasts.
- Keep the experiment opt-in and local. No network, new permissions, helper changes or app names in the forecast log. Disabling stops new collection. Reset deletes experiment rows and learned state without touching normal history.

### 2. Forecast PR 1 — record and score only

1. Add a versioned SQLite migration for forecast windows. Key by UTC start, horizon and experiment version. Save baseline W, candidate W if available, model version, signal availability, starting charge, session ID, LPM and display count. Store end time, coverage, observed Wh and status (pending, scored or excluded with reason). Index pending windows. Retain resolved rows for 30 days initially. Persist model parameters and previous version separately.
2. Open a non-overlapping 30-minute window on an awake, physically unplugged minute outside helper-controlled discharge with a valid baseline. Snapshot inputs at issuance. Observe the following 30 one-minute intervals. Close early on sleep, power-source change, restart or clock discontinuity. Invalidate on a missing minute, absent/nonfinite pack power or charging. Record explicit reasons. Handle duplicate callbacks and repeated completion transactionally. Expire unresolved windows on launch.
3. For each accepted interval use negative batteryWatts as positive draw and integrate by duration in hours. Confirm interval boundaries against Recorder.flush and discard mixed-source intervals. Compare observed Wh with frozen forecast W × 0.5 h. Track mean absolute error (MAE), signed bias (forecast minus actual), eligible count and exclusion rate. Never use future data to rebuild inputs. Keep instantaneous system power distinct from measured battery draw.
4. Run scoring off the UI thread through serialized database access. A failed experiment write must leave normal recording and estimates working. Add an aggregate-only local diagnostic summary with version, counts, errors and exclusion reasons.

A 30-minute energy score does not establish time-to-empty accuracy. Separately freeze a time-to-20% forecast at the start of eligible sessions above 20%. Compare minutes only when the Mac actually crosses 20% during continuous awake discharge. Report interrupted sessions separately. Never ask someone to drain to zero.

### 3. Forecast PR 2 — learn in shadow mode

Use a transparent correction first. After each scored window update a smoothed actual/baseline energy ratio with weight 0.1, initialized at 1 and bounded to 0.8–1.2. Skip tiny denominators below 0.1 Wh. Apply only to future windows. Freeze each prediction before observing its outcome. Log both predictions for identical windows. Start globally per Mac. Investigate errors by LPM, external display and workload changes before splitting into smaller groups.

Proposed thresholds for testing, subject to telemetry review

- Warm up on 12 valid windows. Then freeze a candidate for a separate chronological evaluation of at least 24 additional paired windows across at least five days and three discharge sessions. Compare with both the original predictor and recent draw alone.
- Require at least 10% lower MAE than the original, no worse absolute bias and no worse MAE than recent draw alone. Check per-session results for outliers. If evidence is sparse or inconsistent, keep collecting. Show sample size and date range.
- Promote only within Advanced for the 30-minute estimate. Keep the baseline running. Revert if candidate MAE exceeds baseline by 10% over the latest 12 paired windows, on invalid parameters or after an incompatible model change. Start a fresh evaluation after retraining. Keep runtime changes gated on independent time-to-20% evidence.
- Later estimate uncertainty from held-out residuals and measure empirical coverage. Until then label existing ranges as estimates. Keep battery health trends separate and evaluate over months.

### 4. Forecast PR 3 — Advanced report

In BatteryUI/ReportView.swift, expose via DashboardState and LiveModel.refreshReport. Show upcoming energy use, predicted versus measured history, typical miss in Wh, direction of bias, data gaps, and which signals contributed. Include collecting, sparse, paused, learning, improved and reverted fixtures. Explain exclusions in plain language.

Next candidates in priority order

1. Compare similar discharge sessions by brightness, display count and LPM. Show observations and sample counts without claiming causality.
2. Break down unexplained drain using existing app energy, system load and sleep sessions. Keep unattributed energy visible and avoid adding overlapping power counters.
3. Track charger shortfalls and time-to-limit error separately. Exclude holds, target changes and interrupted charges. Never let analytics modify charge policy.

### Verification and field trial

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
