# Three-day Mac telemetry pilot

Standalone experiment for an Apple silicon Mac. No Stamina integration, root helper, charging changes, uploads or remote access. Python 3.9+ is required. Xcode command line tools are recommended for the optional Swift probe. Inspect the source before running. From the repository root on feature/advanced-analytics run

```sh
python3 research/pilot/pilot.py start
```

Check for a nonzero sample count, a recent timestamp and a deadline. If you see probe_error or ps_pid_ppid_cpu_rssKB_name instead of probe, detailed Swift measurements may be unavailable. Verify the first report before committing the full three days. Repeating start with an installed job prints status. If there is no fresh sample while awake, check errors.log, stop and restart. No administrator password needed.

```sh
python3 research/pilot/pilot.py status
python3 research/pilot/pilot.py report
python3 research/pilot/pilot.py stop
```

The user LaunchAgent copies the scripts to ~/Library/Application Support/StaminaPilot, samples about every 15 seconds while logged in and awake, and resumes after login against the original deadline. It never requests wake. Sampling ends 72 elapsed hours after the first stored sample, including nights and sleep. If asleep at the deadline, finalization runs on next wake or login. Stop removes the job, including the login entry, and retains data. After completion run stop to remove the inactive login entry. To start a fresh study, stop first and move the whole study folder to a private archive. Delete the folder after stop to discard all records. Keep the Python installation available throughout.

## Use your Mac normally

Aim for one roughly 80% to 30% unplugged period each day. No requirement to stay awake or drain past 30%. Use your normal workloads. Leave charging and sleep behavior unchanged. The strict report counter requires observed readings at or beyond both thresholds with no gap over 30 seconds in a local day. A missed endpoint, sleep or midnight can split the counter even when the data is useful. Review battery range and measured hours alongside it. Day one checks signal quality, day two adds natural variation, day three supplies a later comparison. Stop and assess at 72 hours even if a run is incomplete.

## What is collected

- SQLite samples contain battery percentage, signed discharge watts (positive on discharge), adapter and charging flags, estimated temperature in °C assuming hundredths, and allowlisted raw gauge fields. Confirm scale and sign on hardware. Unknown readings can be null.
- details.json_zlib contains zlib-compressed JSON with VM counters, aggregate en interface bytes when parseable, PID-parent snapshots, collection duration and the collector Python process CPU time. Parent snapshots are asynchronous. Confirm identity across samples before linking. Network parsing is provisional and CPU time excludes child commands.
- Swift attempts to collect process names, bundle IDs, PID, process start ticks, cumulative user and system time, wakeups, resident bytes, frontmost PID and on-screen window IDs, order and bounds. Access can vary. The ps fallback records PID, parent, CPU percent, RSS and executable basename. No prompt text, arguments, URLs, window titles or screenshots are saved by design. Names and timestamps still reveal usage. Keep study.sqlite private and review report.txt before sharing.
- No reliable per-tab, agent, GPU, display brightness, thermal-zone, precise sleep-event or privileged measurements yet. Polling can miss short jobs and source transitions. Electrical draw is estimated from the gauge. This is a first instrument test, not a validated attribution model or a measured low-overhead implementation.
- Detailed records pause at 95% of a 2 GiB database guard. Collection stops if the main database reaches that guard or free space drops below 3 GiB. Limits are checked between samples. Inspect finished for the reason. Do not commit data to Git.

## Review

report.txt is regenerated locally approximately hourly and on normal completion. It gives coverage, gaps, per-day observed Wh and hours, threshold runs, and one suggested comparison based on window coverage. The report command regenerates it on demand. The deadline is local to this computer. There is no automatic delivery to chat. Use the aggregate report for an initial review. Keep raw process histories on the Mac.

Run python3 -m unittest -v from this directory for synthetic checks. Hardware acceptance still requires a real unplugged test, adapter transition, sleep and wake, permission checks, resource cost measurement, and comparison against independent readings. If overhead is significant, stop and review before continuing.
