# Three-day Mac telemetry pilot

See the [pipeline overview](../../docs/analytics/pipeline.md) for memory and disk estimates, browser coverage, storage schemas, development history and download availability.

Standalone experiment for an Apple silicon Mac. Runs independently of Stamina. Reads saved numeric charge settings if present. No root helper, charging changes or remote control. Collection is local. A separate, opt-in private backup is described below. Python 3.9+ is required. Xcode command line tools are recommended for the optional Swift probe. Review [what is collected](../../docs/analytics/telemetry.md) before running. The pilot reads process and app activity and may request Automation permission. A local-only listener accepts optional tab updates. From the repository root on feature/advanced-analytics run

```sh
python3 research/pilot/pilot.py start
```

Check for a nonzero sample count, a recent timestamp and a deadline. If you see probe_error or ps_pid_ppid_cpu_rssKB_name instead of probe, detailed Swift measurements may be unavailable. Verify the first report before committing the full three days. Repeating start with an installed job prints status. If there is no fresh sample while awake, check errors.log, stop and restart. No administrator password needed.

```sh
python3 research/pilot/pilot.py status
python3 research/pilot/pilot.py report
python3 research/pilot/review.py --health "$HOME/Library/Application Support/StaminaPilot/study.sqlite"
python3 research/pilot/pilot.py stop
```

The user LaunchAgent copies the scripts to ~/Library/Application Support/StaminaPilot, samples about every 10 seconds (15 on earlier builds) while logged in and awake, and resumes after login against the original deadline. It never requests wake. Sampling ends 72 elapsed hours after the first stored sample, including nights and sleep. If asleep at the deadline, finalization runs on next wake or login. Stop removes the job, including the login entry, and retains data. After completion run stop to remove the inactive login entry. To start a fresh study, stop first and move the whole study folder to a private archive. Delete the folder after stop to discard all records. Keep the Python installation available throughout.

## Use your Mac normally

All charge levels and power states are recorded. A 70% to 20% run and short partial discharges count too. Charge whenever needed. The report follows actual battery sessions across midnight and splits at power changes, missing state or gaps over 30 seconds. Review observed energy alongside valid seconds.

See [the complete telemetry guide](../../docs/analytics/telemetry.md) for the field inventory, reporting rules and privacy limits.

## What is collected

- SQLite samples contain battery percentage, signed discharge watts (positive on discharge), adapter and charging flags, battery sensor mean in °C with a centidegree gauge fallback, and allowlisted raw gauge fields. The parser checks both top-level and nested BatteryData fields for temperature and capacities. Confirm scale and sign on hardware. Unknown readings can be null.
- details.json_zlib contains zlib-compressed JSON with VM counters, aggregate en interface bytes when parseable, PID-parent snapshots, collection duration and the collector Python process CPU time. The Swift probe uses sensors.h for read-only SMC measurements and reads battery fields from IOKit and parent IDs alongside process counters. Missing data can trigger separate ioreg and ps calls. Parent snapshots are asynchronous. Confirm identity across samples before linking. The separate `nettop` object stores PID to [bytes received, bytes sent] pairs and `nettop_ts` is the read time. `ram` converts VM page counts to bytes. `probe.memory` supplies physical RAM, swap usage and the kernel pressure level. The Python and completed child CPU counters are cumulative seconds per collector process. The health command combines them across adjacent samples up to 30 seconds apart with matching collector PIDs and nondecreasing totals. This includes completed reports. Peak RSS values are separate lifetime high-water marks in bytes on macOS. These measurements do not establish incremental watts.
- Swift attempts to collect process names, bundle IDs, PID, process start ticks, cumulative user and system time, wakeups, resident bytes, frontmost PID and on-screen window IDs, order and bounds. Access can vary. The ps fallback records PID, parent, CPU percent, RSS and executable basename. No prompt text, arguments, URLs, window titles or screenshots are saved by design. Names and timestamps still reveal usage. Keep study.sqlite private and review report.txt before sharing.
- On the base Apple M2, `probe.temperatures` records CPU and GPU sensor readings, mean and maximum °C independently from battery temperature. Other chips report an unmapped status.
- Core Audio metadata appears in `probe.audio.outputs` as route, default, muted, volume (0–1) and outputPids. The processCoverage flag indicates whether the process queries completed. Active streams can carry silence. Missing fields and older samples remain unknown. No audio is captured.
- `probe.gpu` contains per-accelerator utilization, memory and `clientTimeNs` by PID. Built-in brightness is under `probe.environment.displays` when the read-only DisplayServices call succeeds.
- `browsers.py` records per-browser status in `details.browsers` using bundle IDs. `windows.applescript` reads regular tabs in compatible browsers. Optional generated WebExtensions use `tabs.js` and the credential-checked loopback receiver on port 49672. See [browser setup and validation](../../docs/analytics/telemetry.md#browser-setup). Keep the generated Browsers directory private. No tab URLs or titles are collected.
- No reliable per-tab resource attribution, agent identity, precise sleep-event or privileged measurements yet. Polling can miss short jobs and source transitions. Electrical draw is estimated from the gauge. This is a first instrument test, not a validated attribution model or a measured low-overhead implementation.
- Detailed records pause at 95% of a 2 GiB database guard. Collection stops if the main database reaches that guard or free space drops below 3 GiB. Limits are checked between samples. Inspect finished for the reason. Keep data out of the public source repository.

## Optional raw backup

**Disabled by default.** Skip this section for local-only studies. This transfers sensitive process, window and browser metadata to GitHub. Use a new, empty private repository that you control. Ensure Git and GitHub CLI are installed and authenticated. Start the collector first. Replace OWNER/REPOSITORY with your destination only if you intend to upload raw data.

```sh
python3 research/pilot/backup.py install --upload-raw-to OWNER/REPOSITORY
```

The installation stores its repository binding, study start and CLI path in a local `backup-settings.json` under the study directory. Never share this directory. There is no default repository. A changed identity, public repository or mismatched study fails closed. Keep the repository private after the study, too.

The separate backup LaunchAgent is bound to the approved repository and study start. It exports raw rows in batches of up to 360, plus errors and study metadata. A private bare Git cache in the study folder holds another copy. The job checks visibility and repository identity, pushes hourly while awake, verifies remote HEAD, and retries after errors. It reserves 4 GiB free space. After completion it attempts a final push, with retries limited to the first day past the deadline. Inspect backup.log, backup-errors.log and backup.finished. Successful Git pushes also write to stderr.

Run `python3 research/pilot/backup.py stop` to remove the backup job independently. Stop both jobs before archiving the study folder. Local deletion does not delete the remote history. The pilot itself never pushes to the public source repository.

## Review

report.txt is regenerated locally approximately hourly and on normal completion. It gives coverage, gaps, per-day observed Wh and hours, actual battery sessions, speaker activity, and one suggested comparison based on window coverage. The report command regenerates it on demand. The deadline is local to this computer. There is no automatic delivery to chat. Use the aggregate report for an initial review. Keep raw process histories on the Mac.

Run `python3 -B -m unittest -v` from this directory for synthetic checks. Tests require Node.js, Git, macOS and a temporary loopback port. Run from a full checkout so documentation tests can find the guide. Hardware acceptance still requires a real unplugged test, adapter transition, sleep and wake, permission checks, resource cost measurement, and comparison against independent readings. If overhead is significant, stop and review before continuing.

## Offline pilot experiments

Run `python3 research/pilot/experiments.py` from the repository root during or after collection. Repeat with `--cutoff N` using the printed sample number and the same append-only study. The runner opens SQLite read-only. Keep the output private because it identifies apps.

- Compare integrated battery discharge with the change in remaining mAh multiplied by average interval voltage. Both use the same gauge. Exclude gaps over 30 seconds and power transitions.
- Forecast the next 30 minutes using the current battery draw. Compare a bounded correction learned on the first 12 complete windows against this simple forecast. Freeze the correction for later windows. Positive bias means overprediction. Sessions may contribute multiple windows. This pilot benchmark uses instantaneous power and has no Stamina predictor dependency.
- Pick the two apps with the most linked foreground time. Count stable window combinations within unplugged sessions. Skip intervals where either app changes visibility. Windows may be covered. Use sparse conditions to plan matched trials before attributing energy to an app.

Treat later samples as prospective evaluation data. Keep the cutoff and benchmark fixed when comparing changes.

The session report also compares signed BatteryPower, average and instantaneous current, and capacity loss. Check coverage before comparing totals. The five-minute forecast uses time-weighted prior readings and scores both predictors on the same windows with sufficient history. Its matched subset can differ from the full forecast report.

For the foreground comparison, both apps need on-screen windows. Match within each battery session by Low Power Mode and brightness rounded to five percentage points. Use one awake internal screen, input within the last minute, and stable foreground identity at both ends of each interval. Require a minute per app in each group and weight each group by the shorter exposure. The result describes whole-machine power under those conditions. Background work and changes in content can still explain differences.

### Workload, temperature and application experiments

Use the same cutoff across runs. The workload replay trains ridge regression on the earlier two thirds of sessions with complete half-hour windows. Compare against the training mean and current draw on the same later sessions. The extended version adds observed CPU cycles and network traffic per second for processes matched by PID and start time, with a flag for unavailable history. A small holdout needs prospective replication.

Thermal analysis compares starting power or GPU use with temperature changes over 1, 5 and 10 minutes. Starting temperature and subsequent activity can influence those correlations.

Application analysis follows parent PIDs to the nearest bundle when available. It compares above-median foreground CPU cycle rates to lower rates within sessions, matching brightness, Low Power Mode, GPU utilization bands and approximate background cycle rates. It excludes inactive displays and long idle periods. Only groups with at least a minute on each side contribute. Shared services, missing counters and task changes limit interpretation.

### Follow-up experiments

Run `python3 research/pilot/experiments.py --follow-up` from the repository root. Add `--cutoff N` to replay a prefix. The report includes local app identifiers.

- Compare the first four usable training sessions against the intermediate sessions and the last usable session. The retrospective workload groups use GPU utilization of at least 20%, or at least 60 seconds since input and GPU utilization at most 5%, with remaining windows grouped as other. Labels describe the starting snapshot. Mean feature contributions describe the fitted model. They cannot isolate physical causes.
- Compare current power, regression, an equal blend and an adaptive blend. Regression refits between sessions. The adaptive blend starts equal and weights each predictor by the inverse of its cumulative absolute errors plus 0.1 Wh. Only completed windows update weights. These are retrospective comparisons on previously examined data.
- Compare five-minute temperature predictions with carrying forward the current temperature. GPU endpoints below 10 °C are screened as suspect for this experiment. The original power replay retains its original inputs for reproducibility and separately checks the effect of removing GPU temperature.
- Repeat app activity comparisons with different background matching and session weights. Check whether the direction is stable across these choices before interpreting differences.

### Forecast uncertainty and telemetry cost

Run `python3 research/pilot/experiments.py --efficiency` from the repository root. This offline replay uses the same optional cutoff and requires no live jobs. Python 3.14 with zstd enables an additional lossless compression trial.

- Use earlier session opening errors to initialize blend weights. Report both window and session averages. Prediction intervals use the original adaptive blend and earlier absolute errors only. A nominal level describes a target. Sparse, correlated windows limit calibration.
- Flag paired 4.608 °C GPU sensor readings for exclusion in temperature analysis. Preserve the raw observations for historical forecast comparisons.
- Keep battery and power-mode measurements every tick. Retain detailed snapshots at a fixed stride, at gap recovery, at eligible session starts and during the last 30 seconds before each forecast boundary through the next issuance. This preserves the immediately preceding activity counters. Compare exact input and outcome tuples against full cadence. This replay assumes a separate lightweight battery path.
- Count a focus episode when any retained observation catches that contiguous foreground PID. Count short process identities by PID plus start ticks seen in one to three reference samples. These are observed lifetimes. The first sample anchors each stride.
- Compare compressed detail payload bytes only. The optional block trial checks byte-exact recovery of 30 length-prefixed JSON records every 600 samples. CPU timing covers compression alone. Database, backup, indexing and live sensor costs require separate measurement.

### Hybrid replay

Use Python 3.14 with standard-library Zstandard support. From the repository root run
`python3 research/pilot/experiments.py --hybrid`. The optional `--cutoff N` limits the read-only replay. Blocks are measured in memory. The experiment never starts a collector or modifies the database.

Each 60-record block begins with a state checkpoint. Later records encode changes to the foreground PID, ordered windows, browser snapshots, process identity and parent relationships. Each tick carries CPU cycle counters and system signals, including GPU activity, temperatures, memory, display and audio. Battery rows stay on their original schedule. Complete counters, including per-process network, disk and memory readings, are retained every third, fourth or sixth tick plus gap and forecast snapshots. A full snapshot marks the start of each eligible session and the last 30 seconds leading up to the next forecast. The original 10-second reference determines what events are observable.

Block framing includes lengths and checksums. The trial compares compressed block bytes including events and headers against existing compressed detail bytes. It verifies byte recovery, reconstructs event state against the source and compares every forecast input and outcome with the dense replay. A missing per-process counter between full samples means unknown. A short job can have an identity and CPU cycles with no network reading.

This is a storage experiment. CPU, wakeups and battery savings require a separate live benchmark. Capture of changes between original ticks and the cost of native event callbacks remain unmeasured.

### Opt-in standalone hybrid collector

The live hybrid mode requires Python 3.14 with Zstandard, a recent macOS SDK and Swift. It uses a separate LaunchAgent and a local study under `~/Library/Application Support/StaminaPilotHybrid`. It shares the legacy browser bridge port. Run one study at a time. Hybrid backups use the separate opt-in schedule below.

From the repository root, explicitly use `python3 research/pilot/pilot.py hybrid-start` to compile, install and start a seven-day study. Sleep counts toward the deadline. Hybrid sampling pauses below 3 GiB free and retries every minute. The 2 GiB database cap ends the run. Use `hybrid-status`, `hybrid-report` and `hybrid-stop` in place of `hybrid-start` for the other actions. The stop action retains stored records. The offline replay command above is independent.

A compact probe runs every 10 seconds with a full sample every fourth tick. On unplugging, the collector promotes the sample to full detail. It also takes full snapshots after gaps, on restart and around eligible 30-minute forecast boundaries. Compact ticks skip nettop and preserve process identity and cycles. The probe still reads the macOS resource record. A restart begins a fresh forecast schedule within the original study deadline.

The Swift event helper listens for app activation, deactivation, launch and exit, sleep, wake and display changes. When macOS already grants Accessibility access, it also attempts window lifecycle, focus, movement, resizing and minimization notifications. Apps vary in notification support. The helper records event kind, time, PID and optional geometry. The ready event records Accessibility trust. Extension callbacks include validated regular-tab IDs, positions and selection. Automation readers still poll. Use the generated extensions in the hybrid study folder for this run.

Callback records live in the next sample's callbacks array. The queue holds up to 2,048 events or about 512 KiB between writes and reports overflow. A crash or stop can lose uncommitted events. The listener exits when its parent closes stdin. Snapshots provide periodic state even if callbacks are unavailable.

SQLite stores the battery row and pending detail in one transaction. Every 60 observations become a checksummed Zstandard block. The report reader includes partial blocks. Use hybrid_store.read(db) for chronological access to timestamp, detail and full flag. Historical experiments that query the legacy details table directly still require the original study format. Hybrid live overhead and storage savings including callbacks await a separate trial.

### Private hourly hybrid backup

Before starting a fresh hybrid study, use `python3 research/pilot/backup.py hybrid-prepare --upload-raw-to OWNER/REPOSITORY` with a private GitHub repository you control. This reserves a new `hybrid-study` branch containing only a zero cursor. It installs a separate hourly LaunchAgent and leaves collection off. The destination, repository ID and eventual study binding live in the private hybrid folder. Keep this folder out of source control.

The job checks on login and every 3,600 seconds while awake. It exits immediately without a study. On the first eligible check it binds to the study start. Each run catches up in batches of at most 360 samples, verifies the repository identity and privacy before pushing, and checks the remote commit. A failure retries at the next scheduled check. The first successful sync after study completion writes `backup.finished`. Use `backup.py hybrid-stop` to unload the backup schedule.

Schema 2 gzip JSON Lines batches preserve the original battery payload, callbacks and reconstructed details, including records still pending block compression. Each sample has a boolean `fullDetail`. Compact records omit unavailable counters. The private Git cache and remote store expanded records compressed independently of the local Zstandard blocks. Their sizes may differ. The original pilot retains its separate schema 1 export.
