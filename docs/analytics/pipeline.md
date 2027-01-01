# Stamina telemetry architecture and field guide

**The pilot records what the Mac was doing when its power use changed.** It can tell us that the battery drained faster while the GPU was busy and a browser was visible. It cannot yet tell us how many watts a particular tab caused or how much closing it would save.

This is the living architecture guide for the standalone 72-hour research pilot. All example readings and workload sizes below are synthetic. For individual sensors see [what gets recorded](telemetry.md). For commands see [running the pilot](../../research/pilot/README.md).

The questions behind the pilot are practical. Why did the battery drain faster today? What changed when two apps shared the screen? Did higher brightness, swapping, audio playback or a busy GPU coincide with the change? A controlled comparison is still needed to estimate savings.

## From the Mac to the report

```mermaid
flowchart TD
    A[macOS user LaunchAgent] --> B[Python collector]
    B --> C[Swift probe]
    B --> D[System counters and browser readers]
    C --> E[Battery, power, temperatures, processes, GPU, displays and audio]
    D --> F[Memory, network and tab metadata]
    E --> G[Snapshot about every 10 seconds]
    F --> G
    G --> H[(Private local SQLite)]
    H --> I[Hourly and final local report]
    H --> J[Optional separate backup job]
    J --> K[Compressed raw batches in a private repository]
    I --> L[Review coverage and gaps at 72 hours]
    L -.-> M[Future controlled comparisons and models]
    M -.-> N[Possible future Stamina integration]
```

### A snapshot in plain language

Imagine playing a video while a coding tool runs tests. One snapshot might show 65% battery, 9 W of discharge, a 45% brightness setting, 30% GPU utilization, 2 GiB of swap in use and speaker output at 25% volume. A later sample might show different counters. The collector records the context for comparison, including background processes. Polling alone cannot tell whether the video, tests or another activity caused the difference.

1. **Start once.** A per-user macOS background job runs the Python collector. It copies its own files into `~/Library/Application Support/StaminaPilot/`, so closing Terminal or editing the checkout does not interrupt the installed copy.
2. **Take a snapshot about every 10 seconds.** A short-lived Swift program reads battery and power sensors, processes, GPU, memory, displays, windows and audio. Python adds system memory counters, network bytes, browser metadata and collector costs. These readings are taken close together. A short job or tab switch between snapshots can be missed.
3. **Identify the power source.** The pilot compares cable presence, adapter cutoff, charging state and power flow. All percentages count. It keeps battery-only use, charging, adapter-only use, mixed power, attached-but-disabled adapter and uncertain readings separate. It reads Stamina's saved settings when available and makes no control changes.
4. **Save locally.** Each successful snapshot goes into SQLite. Frequent battery fields stay easy to query. The larger details are compressed. Failed main reads and unavailable optional sensors are recorded separately.
5. **Summarize and back up independently.** The collector refreshes a local report about hourly and at completion. If explicitly enabled, a second job sends compressed raw batches to a private GitHub repository. Collection can continue offline.
6. **Stop after 72 elapsed hours.** The first saved sample fixes the deadline. The clock continues through sleep, logout and restarts. Collection resumes when awake and logged in. An asleep Mac finalizes on wake or login. Gaps over 30 seconds split sessions. No energy is invented for missing time.

### Charging and charge holds

```mermaid
flowchart TD
    A[Power and controller readings] --> B{Consistent evidence?}
    B -->|No| C[Uncertain or transition]
    B -->|Yes| D{Cable present?}
    D -->|No| E[Battery only]
    D -->|Yes| F{Adapter cut off?}
    F -->|Yes| G[Adapter cut, battery supplying power]
    F -->|No| H{Battery flow}
    H -->|Charging| I[Charger powering Mac and battery]
    H -->|Zero| J[Adapter only]
    H -->|Discharging| K[Adapter plus battery]
```

A charge hold is useful data. For example, with an attached charger supplying 8 W and zero battery flow, the computer is still consuming energy. With Stamina disabling the adapter while the cable remains connected, the battery can discharge. The report separates those situations from a physically unplugged session. A configured limit alone cannot establish which controller action occurred.

## How much RAM and disk space?

Use these **planning examples**, then measure your Mac. Process count, browser access, graphics activity and the selected probes affect both CPU and storage. For example, a 20 MiB resident collector plus a 5 MiB backup job and a 30 MiB probe alive at the same instant use roughly 55 MiB in summed resident memory. Shared pages can be counted twice. Peaks taken at different times cannot establish a simultaneous peak.

| Question | How to check |
| --- | --- |
| How much RAM? | In Activity Monitor, check the Python jobs, Swift probe and short-lived commands together. Observe an hourly backup separately. The health report lists the collector and largest child peaks independently. |
| How much CPU? | Divide the increase in collector and completed child CPU seconds by eligible elapsed seconds, then multiply by 100. One CPU second over 50 seconds means 2% of one core. The separate backup is excluded. |
| How much battery does tracking cost? | Compare matched sessions with and without the pilot using an independent meter. CPU and RAM alone cannot answer this. |
| What should I optimize first? | Measure the costs of battery-only reads, then add process, graphics, network and browser queries one family at a time. The provisional target is below 0.5% of one core. |

At 10 seconds per snapshot, one awake hour produces roughly 360 records. The table assumes 40 KiB per SQLite snapshot and 38 KiB per optional compressed backup record. Multiply each by 360 and by the total awake hours. These are example budgets, independent of any private dataset.

| Hours awake per day | SQLite for three days | Optional local Git cache | Combined local budget |
| ---: | ---: | ---: | ---: |
| 8 | 338 MiB | 321 MiB | 658 MiB |
| 12 | 506 MiB | 481 MiB | 987 MiB |
| 16 | 675 MiB | 641 MiB | 1,316 MiB |
| 24 | 1,012 MiB | 962 MiB | 1,974 MiB |

At 12 awake hours daily, allow roughly 1 GiB over three days in this example. The remote copy takes no additional local space. Leave headroom for temporary files, Git metadata and changing workloads. With backups disabled only the SQLite column applies, plus local logs, reports and program files.

The database guard covers SQLite alone. The pilot sheds details near 1.9 GiB and stops at 2 GiB or below 3 GiB free space. Backups pause below 4 GiB free. Deleting local data does not remove Git history.

## What happens if I switch browsers?

**The Mac keeps recording when you switch.** Process and window data come from macOS. A separate reader is needed for individual tabs. Lack of tab access does not interrupt battery measurement.

| Browser | What the collector attempts |
| --- | --- |
| Helium | Regular window IDs and tab selections verified with macOS Automation. |
| Chrome, Edge, Brave, Chromium | Tries the regular-window Automation query. An optional extension can supply tabs. Compatibility needs verification per build. |
| Dia, Opera, Vivaldi | Tries the same query. Scripting compatibility varies. Use the extension where supported. |
| Safari, Firefox, Zen, Arc | Requires the matching extension for tabs. Extension data handling was tested with fixtures. Live browser compatibility remains unverified. |
| Other browsers | Ordinary process and window observations where macOS allows them. No dedicated tab reader. |

### What a browser looks like to the collector

```text
Browser application
├── Main process
├── Renderer processes
├── GPU and network services
├── Extension processes
└── Windows and selected tabs (separate observation)
```

| Example regular window | Tab ID | Position | Selected |
| --- | ---: | ---: | --- |
| A | 101 | 1 | Yes |
| A | 102 | 2 | No |
| B | 201 | 1 | Yes |

Two windows can each have a selected tab. Only one app has keyboard focus. A browser window may cover 60% of a display beside an editor covering 40%, or it may be partly hidden. The pilot stores geometry and stacking order. Calculating the true visible area requires an occlusion analysis.

The collector recognizes the browser by its macOS bundle ID. The extension sends regular-tab updates to a credential-checked listener on this Mac when tabs change and about once a minute. The latest extension reading is reused for up to 90 seconds. A repeated reading is not a new observation. When no fresh extension reading exists, compatible browsers are queried with AppleScript. Failed queries back off. See [setup and permissions](telemetry.md#browser-setup).

For each regular tab the pilot stores the window ID, tab ID, position and whether it is selected in its window. Selection differs from keyboard focus. A background window still has a selected tab. Browser IDs and macOS window IDs are separate identifiers. Treat tab IDs as local to one browser, reader and session. Use one profile per extension. Shared browser processes prevent reliable per-tab CPU, memory, GPU, traffic or energy attribution.

Only a successful tab read with a list establishes tab coverage. An absent browser, denied access or missing extension must not be counted as zero tabs. The health command shows cumulative status counts. For a switch, check whether the new browser's successful count increases. The existing four-way Chrome and VS Code comparison is still Chrome-specific.

## Storage schemas in plain language

The local file is `study.sqlite`. Two tables share a timestamp, so a battery reading can be joined to what was running at the same time. Times are Unix seconds unless stated otherwise.

```mermaid
erDiagram
    samples ||--o| details : "same timestamp"
    samples {
        REAL ts PK
        REAL pct
        REAL watts
        INTEGER ac
        INTEGER charging
        REAL temp
        TEXT payload
    }
    details {
        REAL ts PK
        BLOB json_zlib
    }
    errors {
        REAL ts
        TEXT kind
    }
    meta {
        TEXT key PK
        TEXT value
    }
```

| SQLite table | One row means | Columns |
| --- | --- | --- |
| `samples` | One successful battery snapshot | `ts` REAL primary key, `pct`, `watts`, `temp` REAL, `ac`, `charging` INTEGER flags, `payload` TEXT containing JSON |
| `details` | Optional extra observations for the same snapshot | `ts` REAL primary key, `json_zlib` BLOB containing compressed JSON |
| `errors` | A failed collection attempt | `ts` REAL, `kind` TEXT |
| `meta` | A study setting | `key` TEXT primary key, `value` TEXT. Current keys include start and platform. |

The following is an **illustrative, abbreviated** sample after decoding the two JSON fields. Values and IDs are invented. The backup adds the SQLite row ID.

```json
{
  "id": 501, "ts": 1800000000, "pct": 70, "watts": 6.0,
  "ac": 0, "charging": 0, "temp": 32.5,
  "payload": {
    "powerMode": "battery-only", "intervalSeconds": 10,
    "Voltage": 12000, "Amperage": -500, "BatteryPower": -6000,
    "cablePresent": false, "adapterControl": 0,
    "stamina": {"limit": 75, "sailRange": 3}
  },
  "details": {
    "probe": {
      "focusPid": 42,
      "processes": [{"pid": 42, "startTicks": "98123", "residentBytes": "104857600"}],
      "windows": [{"pid": 42, "id": 17, "x": 0, "y": 0, "width": 1200, "height": 800}],
      "gpu": [{"Device Utilization %": 18, "clientTimeNs": {"42": 123456}}],
      "environment": {"displays": [{"brightness": 0.5}]},
      "memory": {"pressureLevel": 1},
      "temperatures": {
        "mapping": "base-m2-v1", "status": "partial",
        "cpu": {"sensorsC": {"Tp01": 52.0}, "meanC": 52.0, "maxC": 52.0},
        "gpu": {"sensorsC": {"Tg0f": 48.0}, "meanC": 48.0, "maxC": 48.0}
      },
      "audio": {"outputs": [{"route": "builtInSpeakers", "outputPids": [42]}]}
    },
    "parents": [[42, 1]],
    "nettop": {"42": [12000, 3500]},
    "browsers": {
      "Helium": {"pid": 42, "status": "ok", "source": "automation",
                 "tabs": [[7, 101, 1, true], [7, 102, 2, false]]}
    }
  }
}
```

- **Power** — Positive calculated watts mean battery discharge. Raw BatteryPower is in mW with the opposite sign. The raw AC flag can be false while a cable is attached. Check powerMode.
- **Temperatures** — The battery column and CPU and GPU sensor groups describe different components. Each chip group stores the available sensor readings, their arithmetic mean and the hottest reading. Missing groups remain absent. The mapping is specific to the base Apple M2.
- **Processes** — Pair PID with start ticks before comparing counters. Some large integer counters are stored as strings. Skip resets, missing identities and long gaps. Parent pairs are child PID then parent PID.
- **Network** — Each PID maps to received and sent byte counters. Compare consecutive valid readings to get traffic. Interface counters are a separate measurement.
- **Other detail fields** — VM pages, RAM bytes, interface bytes, sensor timestamps, collection duration, CPU and RAM diagnostics, fallback data and optional sensor errors live alongside the probe. Missing fields are unknown. The [sensor inventory](telemetry.md) covers units and limits.

### Why split battery data from compressed details?

Battery queries can scan a small table without decoding every process. New optional detail fields can appear without migrating the older snapshots. For analysis, a future export could turn this into separate battery, process, GPU, memory, network, browser, window, audio and charging-session Parquet datasets. SQLite remains the source of record.

### Private backup format

```text
Private repository (illustrative)
├── batch-000360-000000.jsonl.gz
├── batch-000720-000000.jsonl.gz
└── cursor.json
```

The two numbers in a filename are the last sample and error row IDs included so far. The first line of a batch might look like this.

```json
{"schema":1,"meta":{"start":"1800000000.0","platform":"example"},"after":{"samples":0,"errors":0},"through":{"samples":360,"errors":0}}
```

Each `batch-*.jsonl.gz` is a compressed sequence of JSON documents, one per line. A header gives the format version, study metadata and previous and ending row IDs. Up to 360 sample records follow, then any new error records. A sample contains decoded payload and details as shown above. Error records contain errorId, ts and kind. `cursor.json` tracks the last locally committed sample and error IDs. The backup checks repository identity and private visibility, pushes, and compares the remote commit with the local commit. Compare a downloaded batch against the source rows before relying on a deployment. A matching commit ID alone verifies the push, not the decoded contents.

The pilot stores app names, numeric identifiers, timing, focus and window geometry. It excludes tab titles, URLs, page content, audio recordings, screenshots and typed input. Private activity may still affect process totals. Keep the database, backup history and generated browser folders private.

## How this pipeline evolved

| Stage | Change | What it made possible |
| --- | --- | --- |
| Research proposal | Broad sensor inventory, attribution ideas and a seven-day plan | Define questions and identify missing measurements |
| Public three-day pilot | 15-second local snapshots, battery, processes, windows and basic reports | Verify collection before integrating anything into Stamina |
| Mac compatibility and audio | Nested battery fields, child CPU and memory measurement, speaker routes and arbitrary charge ranges | Follow real sessions such as 70% to 20% and identify audio streams |
| Higher detail | 10-second sampling, cable and cutoff signals, temperatures, cell voltages, displays and private backups | Separate physically unplugged use from charge management |
| Graphics and memory | GPU, brightness, RAM, pressure, swap and per-process network bytes | Compare resource changes during discharge |
| Browser coverage | Chrome reader expanded to 12 recognized families and optional extensions | Track selection in regular windows where permission and browser support allow it |
| Chip temperatures | Model-specific CPU and GPU sensor groups, means and maxima | Separate local hot spots from battery temperature and the OS thermal state |
| Standalone hybrid mode | Compact 10-second snapshots, 40-second full counters, native events and compressed blocks | Compare collection cost while retaining forecast inputs and changes between samples |

Earlier rows are preserved. Compare only periods with the required sensors. Use actual timestamps rather than assuming every sample is ten seconds apart. No predictive model or app-level energy estimate has been validated.

## Can somebody else download and run it?

The expanded collector is available as source on the `feature/advanced-analytics` branch. The default branch may differ. Use a compatible Apple silicon Mac laptop with Python 3.9+ and recent Xcode Command Line Tools. Stamina is optional. There is no packaged one-click scanner. Sensor availability varies by model, OS and permissions. Cross-machine compatibility remains to be tested.

```sh
git clone --branch feature/advanced-analytics https://github.com/kaushik-3009/stamina.git
cd stamina
python3 research/pilot/pilot.py start
python3 research/pilot/pilot.py status
```

Read the [pilot instructions](../../research/pilot/README.md) before starting. The default study writes locally. It has no configured remote destination. Optional backup requires a separate explicit command for a private repository you control. Never distribute study folders, generated extensions, settings, logs or credentials.

## How the optional hybrid collector works

The original 72-hour study and the seven-day hybrid pilot use separate folders and jobs. The [hybrid instructions](../../research/pilot/README.md#opt-in-standalone-hybrid-collector) cover installation, permissions and data access.

```mermaid
flowchart LR
    A[10 second snapshots] --> D[One SQLite transaction]
    B[40 second full counters and forecast bursts] --> D
    C[App, window, display and tab events] --> Q[Bounded queue]
    Q --> D
    D --> S[Battery samples]
    D --> P[Pending detail records]
    P --> Z[Independent 60-record Zstandard blocks]
    P --> R[Hybrid report]
    Z --> R
```

The compact path preserves battery and system readings, app identities and CPU cycles. Full ticks add process resource and network counters. Native callbacks supplement the sampled state where macOS permits. Their live cost and coverage need measurement. The optional [hybrid backup](../../research/pilot/README.md#private-hourly-hybrid-backup) exports both completed blocks and pending records as schema 2 gzip JSON Lines batches to a dedicated private branch. Its hourly job can be armed before collection starts.

## What comes next?

1. Audit sensor availability, repeated values, gap lengths and process identity coverage.
2. Compare integrated battery energy with the capacity change over uninterrupted discharge.
3. Find missing comparisons, such as one browser alone, an editor alone and both together.
4. Repeat matched workloads while varying one condition. Separate battery-only and attached power modes.
5. Measure the cost of the collector itself, then evaluate predictive models on later sessions. Keep Stamina integration deferred.

Useful additional measurements to evaluate include explicit sleep/wake boundaries, CPU cluster frequency and residency, video decoder activity, display refresh changes, Wi-Fi signal quality without network identity, and hardware energy counters where available. Check each source for overhead, permissions and accuracy before enabling it.

## Keeping this guide current

When the collector changes, update the affected diagram, field inventory, examples, setup instructions and evolution table in the same change. Run the documentation contract tests alongside the collector tests. Use fabricated examples for public documentation. Never paste live snapshots, local paths containing usernames, study start times or backup destinations.
