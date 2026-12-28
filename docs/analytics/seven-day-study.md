> **Archived extended protocol.** The active study is [72 hours](../../research/pilot/README.md). Retain this longer protocol for reference only. The [current priorities](../advanced-analytics.md) supersede its proposed experiments and timing. Energy per task and deferred cost are outside the active scope.

# Seven-day telemetry and learning study

Status: proposed standalone research workflow. No daemon is installed by this document. Day zero begins on the target Mac after a successful dry run. Keep Stamina integration, UI, control changes and production model promotion out of scope.

## Data contract

Use a headless Swift collector, local SQLite for ingestion, partitioned Parquet for retained research data and Python with DuckDB for replay. Record schema, units, collector revision, feature definitions, hardware class, OS build, enabled adapters and sampling policy with each run. Keep raw inputs immutable within the study budget. Recompute features from versioned inputs.

| Dataset | Required fields beyond run ID and schema |
| --- | --- |
| capabilities | Source, field, units, permission, scope, resolution, update frequency, read latency, error and fallback |
| intervals | Boot, monotonic start/end, UTC anchors, wake epoch, power state, expected interval, actual duration, gaps, quality |
| measurements | Entity, sensor, gauge or cumulative counter, native value, normalized value, source timestamp, validity, reset or wrap |
| entities and edges | Time-bounded identities and ownership evidence from [attribution](attribution.md) |
| events and spans | Ordered source sequence, deduplication ID, event kind, parent, lifecycle, adapter latency and clock uncertainty |
| experiments | Seed, condition, treatment, pairing, workload version, fixed settings, trial order, success, output equivalence, exclusions |
| predictions | Issue time, horizon, target, frozen inputs or snapshot reference, baseline, candidate, interval, model version |
| outcomes | Matching key, actual, valid duration, censoring reason, error, scoring time |
| collector health | CPU seconds, wakeups, resident memory, bytes written, queue depth, drops, sampling drift, disk budget and last successful flush |

Apply all ten measurement families and cadence candidates in [the original inventory](original-brief.md). Probe every field before the pilot. Report measured, derived, restricted, unavailable and untested separately. Null never means zero. Reject stale repeated gauges as independent evidence. Use elapsed-time weighting for irregular samples. Keep counter deltas across valid adjacent reads only. Record sensor age, sampling probability and trigger reason so burst periods do not dominate training.

## Collection policy

1. Begin with a five-minute capability pass, then an hour containing idle, interactive, build and video periods. Compare requested versus effective rates, failures, process churn, short-lived jobs missed and on-disk growth. Replay the run before committing to seven days.
2. Use event subscriptions for transitions and periodic snapshots for reconciliation. Retain a low-rate unbiased reference stream. Add bounded high-rate bursts around launches, rapid watt changes, pressure, thermal transitions and agent tool calls. Include randomly timed control bursts to measure selection bias. Keep a short in-memory pre-event ring and persist context on triggers. Benchmark burst duration and duty cycle.
3. Ensure background operation survives ordinary relaunches. Checkpoint batches transactionally. On wake, reboot or restart record a discontinuity, reconcile live entities and rebaseline counters. Use bounded queues. Shed optional high-cost probes before core power and health data. Write loss counts even on degraded runs.
4. Keep collection local and user-controlled. Include status, pause, resume, stop, export, delete and automatic stop after seven elapsed days. Never wake the computer for this study. Do not request elevated access automatically. Keep an explicit capability report for denied probes. Store no prompts, responses, command arguments, environment variables, input contents, filenames, network destinations or raw logs. Use allowlisted fields and test exports with sentinel secrets. Keep data outside Git with user-only permissions.
5. The research trial supersedes the older 24-hour raw retention proposal. Preserve all seven days of useful detail if the measured budget allows. Estimate seven-day bytes from compressed bytes per active hour and per idle hour, including indexes, temporary space and write-ahead logs. Compare against free space and an explicit trial cap before launch. Reserve headroom for normal Mac use. Do not silently delete day one. If space gets tight, drop expensive optional streams first, record the change and stop safely before exhausting space.
6. Rotate by boot and day. Verify row counts, time ranges, schema, units and checksums before retiring staging copies. Test interrupted rotation, disk full, corrupted partitions, duplicate imports and replay from a clean environment. Stop collection at day seven and retain the local study for review. Delete on explicit reset. The 500 MB goal is for an eventual product.

## Trial schedule

| Time | Work | Evidence to retain |
| --- | --- | --- |
| Preflight | Run collector-off and collector-on paired trials using a consistent independent reference where available. Test restart, sleep, charging and permission denial | Capability matrix, budget projection, overhead bounds, replay check |
| Day 1 | Ordinary work plus idle, unplugged light use and a sustained build | Sensor freshness, clock alignment, discharge sign, missingness and component coverage |
| Day 2 | Two Chrome windows, overlap and split screen, hidden playback, editor and terminal | Scripted visibility labels and process linkage audit |
| Day 3 | Equivalent tasks with zero, one and multiple agents, sequential and parallel tools, cancellation and retry | Successful output, local Wh, elapsed time, peak pressure and post-task tail |
| Day 4 | Brightness, LPM, external display if available, CPU, GPU, memory, disk and network contrasts | Paired deltas, fixed conditions, cooldown and uncertainty |
| Day 5 | Normal mixed use and repeated anchor workload. Finalize candidate using earlier data | Drift check, frozen parameters, feature list and training cutoff |
| Days 6–7 | Untouched future evaluation on ordinary work plus a repeated anchor | Paired predictions, intervals, censored outcomes and failure examples |
| Review | Stop capture, verify partitions, rerun scoring and inspect unresolved cases | Reproducible report, next experiments and keep/drop decisions |

These are suggested labels and trials, not continuous synthetic load. Passive collection alone is useful if no controlled trials occur. Mark those comparisons unavailable. Repeat the same anchor across days to separate changes in usage from sensor drift. Randomize conditions within blocks. Keep complete sessions on one side of each split and purge forecast windows crossing boundaries. Extend only if the user chooses another study.

## Analysis sequence

- Validate timestamps, coverage by operating state, effective sample rates, duplicates, invalid counter deltas, thermal history, power-source transitions and clock skew. Compare integrated pack draw to gauge change over long uninterrupted discharge. Document disagreement. Adapter input, system draw and battery charging are different quantities.
- Build duration-weighted features at 1 s where supported, 10 s, 1 min, 5 min and session scales. Preserve extrema, work totals, quantiles, idle fractions, burstiness, concurrency, memory pressure duration, visibility and lagged thermal state. Never upsample sparse sensors into fabricated evidence.
- Fit idle/display and simple additive models before interactions. Compare regularized regression, nonlinear trees and workload-specific models with identical splits. Include matched idle, A, B and A+B trials. Estimate interaction as P(A+B) − P(A) − P(B) + P(idle). Test visibility, pressure and thermal features one family at a time. Compare attribution against interventions, never against the model's own allocations.
- Score short-horizon drain, time to a fixed charge threshold, thermal response and anomalies separately. Compare last value, moving average, exponential smoothing and the existing predictor if replayable. Freeze forecasts at issue time. Exclude mixed-source periods with reported reasons. Track bias, absolute error, interval coverage and width by workload. Use session or day blocks for uncertainty. Millions of correlated rows do not constitute millions of trials.
- Run online updates in shadow mode on resolved historical outcomes only. Replay each experiment chronologically with the same starting state. Keep a frozen evaluation track separate from adapting candidates. Version feature transforms, training intervals, parameter bounds, rollback checkpoint and drift triggers. Revalidate after OS, app or hardware changes. Never let a user dismissing an alert become a physical energy label.
- Report the cost of every additional feature family. Replay downsampled traces for accuracy loss and rerun live at lower rates for actual overhead savings. Select the least expensive configuration that preserves useful accuracy. Use the forecast gates in the earlier roadmap as proposals only. Seven days cannot validate long-term degradation, weekly seasonality or broad hardware transfer.

## Additional experiments worth prioritizing

1. **Energy per correct result.** Compare wall time, Wh, failure rate and tail energy for equivalent verified outputs. Include failed attempts in total Wh divided by successful tasks. If none succeed, report failure. Plot the time versus energy tradeoff for agent concurrency.
2. **Deferred cost.** Measure indexing, sync, compilation cleanup and thermal recovery after the visible task ends. Compare fixed post-task windows with time to baseline. Mark overlapping work as ambiguous.
3. **Observer effect.** Hold the workload constant while switching individual probes on and off. Separate measurement overhead from the cost of storing and querying data. Record whether the experiment itself prevents sleep.
4. **Negative controls.** Shuffle attribution links within matched sessions, introduce a harmless idle window, shift timestamps and remove visibility features. Investigate if a broken mapping scores as well as the real one.
5. **Value of the next experiment.** Rank uncertain estimates by frequency × potential savings × uncertainty. Prefer a short paired benchmark over another week of passive logging when the same apps always co-occur.
6. **Regression fingerprints.** Repeat a small fixed workload before and after app or OS changes. Compare resource mix, temperature-adjusted Wh and completion time before blaming the update.
7. **Upper and lower bounds.** When shared processes dominate, show the directly linked minimum and a sensitivity range under plausible allocations. Never present those bounds as a calibrated statistical interval.

## Day-seven decision

Produce a coverage matrix, storage and overhead report, energy reconciliation, application and agent linkage audit, error distributions by workload, worst misses with replay IDs, intervention results, ablation table and a ranked list of unknowns. For each candidate choose retain, simplify, collect targeted evidence or reject. If there is no measurable improvement, keep the baseline and document the failure. No automatic deployment.
