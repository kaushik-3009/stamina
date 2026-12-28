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
