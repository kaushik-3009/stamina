# What the Mac battery pilot records

See the [pipeline overview](pipeline.md) for memory and disk estimates, browser coverage, storage schemas, development history and download availability.

**Use your Mac normally.** Every charge level counts. A drop from 70% to 20%, a short 55% to 52% session, and time spent plugged in are all recorded. You can charge whenever you like.

The standalone collector takes a snapshot about every **10 seconds** (15 seconds before the upgrade) while you’re logged in and the Mac is awake. It stops after **72 elapsed hours** from the first saved sample. Sleep counts toward the deadline. The collector never wakes the Mac or changes audio or charging settings. Records stay local unless you separately enable private GitHub backup.

## What’s in each snapshot

| Area | What gets saved | What it tells us |
| --- | --- | --- |
| Battery | Time, charge percentage, voltage in mV, average and instantaneous current in mA when available, and calculated pack power in watts | Positive watts indicate discharge. Negative watts indicate charging. Gauge readings can repeat or lag a transition. |
| Charging | External power connected, charge capability, charging and fully charged flags | Helps separate battery use from charging and holds. The flags alone cannot prove the cable was physically removed. |
| Battery condition | Cycle count, raw temperature and estimated °C when available, normalized capacity scale, raw current and maximum capacity, remaining, nominal, full and design capacities when exposed | Shows how the gauge changes. The current probe averages available battery sensors TB0T, TB1T and TB2T in °C and preserves each reading. It falls back to the registry gauge. BC1V, BC2V and BC3V are individual cell voltages in mV. |
| CPU and GPU temperature | Base M2 sensor values in °C, mean and maximum per group, status and mapping version | Distinguishes chip temperatures from the battery sensor and overall macOS thermal state. |
| Processes | Process ID (PID), parent PID, executable name, app bundle ID when available, process start ticks | Helps group apps and helpers. A PID can be reused. Start ticks help distinguish launches. |
| Process activity | Cumulative user and system CPU time, interrupt and idle wakeups, resident memory and physical footprint in bytes, disk bytes read and written, page-ins, instructions and cycles | Changes between snapshots show work and memory use. macOS restricts some counters. These cannot directly measure app watts. |
| Power source | Physical cable signal, adapter cutoff, adapter rating when available, charger input, system load, signed battery power, inferred mode, saved charge limit, sail range, native hold and discharge target | Separates a physically unplugged Mac from one running on battery with the charger attached. |
| Environment | System thermal state, Low Power Mode, uptime, seconds since input, display position, size, scale, maximum refresh rate, internal and sleep flags | Helps compare conditions. Maximum refresh is a capability. No input contents are saved. |
| GPU | Device, renderer and tiler utilization percentages, allocated and in-use shared memory, and cumulative GPU time by client PID | Tracks graphics load and which processes used GPU time. These counters cannot directly measure app watts. |
| Screen brightness | Built-in display brightness setting from 0 to 1 when readable | A reading of 0.5 means a 50% setting. Actual luminance and power can differ. |
| Browser tabs | Browser family, process ID, reader status, numeric window and tab IDs, position and selection for regular tabs | Shows tab changes and selection in each window when supported. See [browser setup](#browser-setup). |
| Windows | Frontmost app PID, on-screen layer-zero window IDs, owner PIDs, front-to-back order, x/y coordinates, width and height | Shows focus and window arrangement. A listed window can be covered by another window. |
| Audio output | Output route category, default status, volume, mute, active output PIDs and whether process queries completed | Shows when an app has an output stream associated with the built-in speakers. See below. |
| RAM | Physical capacity and free, active, inactive, wired, compressed, anonymous, file-backed and purgeable bytes | These categories overlap. Low free RAM alone does not establish memory pressure. |
| Swap and pressure | Allocated, used and free swap bytes, and the kernel memory pressure level | Distinguishes swap occupancy from swap traffic. Pressure codes 1, 2 and 4 correspond to normal, warning and critical. Missing levels stay unknown. |
| VM counters | Page size, free, active, inactive, speculative, throttled, wired, purgeable, anonymous and file-backed pages, compressor usage, faults, copy-on-write, zero fills, reactivations, purges, compression, decompression, page and swap transfers | Shows system-wide memory activity. The available VM counters vary by macOS version. |
| Network | Received and sent byte counters by PID from nettop, plus summed counters on matching en interfaces | Differences estimate traffic. Counters can reset or miss interfaces. The interface total can be zero when no rows match. No remote addresses, ports or payloads are collected. |

If the Swift probe fails, a fallback can still capture PID, parent PID, CPU percentage, resident memory in KB and executable basename. Other unavailable readings can be absent or null.

## Reading chip temperatures

The Swift probe reads the base Apple M2’s SMC temperature keys using the [community sensor mapping](https://github.com/exelban/stats/issues/1012). Keys can mean different things on other chips, including M2 Pro and Max. The collector checks the chip before applying this mapping. Values are readings at individual sensor locations. They do not establish exact per-core junction temperatures or app-specific heat.

- In decoded details, `probe.temperatures.cpu` and `probe.temperatures.gpu` each contain `sensorsC`, `meanC` and `maxC` when readings exist. The base M2 mapping expects eight CPU and two GPU sensors.
- `ok` means all expected keys returned plausible values. `partial` means some are missing. `unavailable` means no readings were usable. `unmapped` means the probe could not select a supported mapping. Earlier samples and the Python fallback have no chip-temperature field.
- Compare only like sensor sets. The separate SQLite `temp` column remains battery temperature. The health report counts successful CPU and GPU snapshots separately.

## What can be attributed to a process or tab?

- **GPU** — The overall device percentage and the renderer and tiler percentages can overlap. Do not add them. GPU client time is cumulative in nanoseconds for the currently reported clients. A client disappearing can lower the total even if the process continues running. GPU memory is shared with system RAM.
- **Network** — The network snapshot has its own timestamp. Each PID maps to received and sent bytes in that order. Compare adjacent readings only when both PID and process start ticks match, neither counter decreases and there is no sleep gap. Missing processes and resets are unknown. These totals can include local traffic and differ from physical interface bytes.
- **Browser tabs** — Each row holds a window ID, tab ID, one-based position and selection. IDs can change across browser launches and reader types. A selected tab in a background window need not have focus. Shared renderers and network services prevent reliable per-tab CPU, GPU, RAM, network or energy estimates. Private browsing activity may contribute to aggregate process counters.

## Browser setup

Process, resource and window snapshots work independently of tab access. The pilot recognizes the following desktop browser families by macOS bundle ID. Actual coverage depends on the installed version, permissions and browser profile.

| Browser | Regular tab reader | Validation |
| --- | --- | --- |
| Helium | Automatic with macOS Automation permission | Verified in saved pilot samples |
| Chrome, Edge, Brave, Chromium | Chrome-style Automation where available, optional extension | Reader tested with fixtures |
| Dia, Opera, Vivaldi | Attempts compatible Automation, extension fallback where supported | Browser compatibility unverified |
| Safari | Safari Web Extension | Requires enabling the extension |
| Firefox, Zen | Firefox-compatible WebExtension | Requires enabling the extension |
| Arc | Chromium extension | Requires enabling the extension |

Allow macOS Automation if prompted for an automatic reader. For extension-based access, open Finder, press Shift-Command-G and enter `~/Library/Application Support/StaminaPilot/Browsers`. Use only the folder matching the browser. Load it in one regular profile per browser. Keep private-window access disabled. Generated folders contain a local credential. Do not share or commit them.

- **Safari** — Enable developer features if needed. In the Develop menu, use the web extension developer settings to add a temporary extension and select the Safari folder. Enable it under Extensions. See [Apple’s Safari extension instructions](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension).
- **Firefox and Zen** — Open `about:debugging#/runtime/this-firefox`, choose Load Temporary Add-on and select the matching manifest.json. Temporary add-ons may need reloading after restart. See [Mozilla’s temporary installation guide](https://extensionworkshop.com/documentation/develop/temporary-installation-in-firefox/).
- **Chromium family** — If the browser offers Load unpacked in its extension manager, enable developer mode there and select the matching folder. Some browsers restrict unpacked extensions.

The extension requests alarms and access to 127.0.0.1. It sends numeric snapshots only to the credential-checked pilot listener on this Mac, on tab changes and approximately once a minute. It skips private tabs and tabs with unknown privacy status. It does not request access to page contents, titles, URLs or browsing history. If backup is enabled, raw batches include tab rows. The extension stops sending at the study deadline. Remove it afterward.

A fresh extension snapshot takes precedence for up to 90 seconds. The received timestamp distinguishes repeated snapshots. Automation queries run during normal collection with a retry delay after failures. A missing browser entry indicates no matching process was observed. Only `ok` supplies a tab list. `extension-required`, `unavailable` and `skipped` indicate missing coverage. The health check reports counts per browser. Earlier data may have a Chrome-only entry.

## Where the power comes from

**All modes keep the same detailed sampling.** Stamina can temporarily disable adapter power even with the cable attached. The pilot reads the controller’s AC-W cable signal and CHIE adapter flag without writing to either. It reads four numeric settings from the saved helper configuration. A saved limit can differ from the current effective target during boosts, schedules or other overrides.

| Report label | Evidence |
| --- | --- |
| battery-only | Cable absent, cutoff off, macOS on battery |
| adapter-cut | Cable attached, adapter power disabled, macOS on battery. This is consistent with Stamina sailing or deliberate discharge. |
| adapter-only | External input supplying power, no charging, zero reported battery power. This can happen at a charge hold. |
| charging | External power and charging flag with no conflicting battery power reading |
| adapter-plus-battery | Both adapter input and battery discharge reported |
| transition or unknown | Conflicting or missing evidence. Older records lack cable verification. |

A hold is inferred from power flow and the configured target. It cannot establish which policy caused the hold. Power readings can lag controller switches. The report separates modes and estimates system load and input Wh per mode where available. SystemPowerIn, SystemLoad and BatteryPower are raw mW with positive BatteryPower indicating charging. The separate calculated pack watts use positive for discharge. Never add these measurements together or treat adapter rating as measured consumption.

## How to read speaker activity

The probe asks Core Audio about output devices and processes. It checks the actual output device list for each active process, including routes other than the default. Categories are built-in speakers, headphones, Bluetooth, unidentified built-in output and other. A Bluetooth device may be a headset or a speaker.

| Report state | Meaning |
| --- | --- |
| Active | At least one process has an active output stream associated with the built-in speakers. A muted or silent stream still counts. |
| Idle | Built-in speakers were identified and the process queries completed without finding an active speaker stream. |
| Unknown | Earlier sample, missing probe, unidentified or absent speakers, or incomplete process coverage without a positive match. |

Volume is the output control value from 0 to 1 when available. For example, 0.25 means a 25% setting. It does not measure loudness. Mute is recorded separately. An app can use several devices, and short sounds can fall between samples. We cannot determine a song, browser tab, actual sound level or speaker energy from these fields.

## How discharge sessions are counted

- The report shows each session’s local start and end times, actual percentages, sample count, measured seconds and estimated watt-hours (Wh). Sessions can cross midnight or begin and end at the same percentage.
- A source-mode change, charging or external-power reading, an unknown power state or a gap longer than 30 seconds splits the session. Earlier samples remain saved.
- Energy uses the mean of two adjacent valid discharge readings multiplied by elapsed hours. Missing or conflicting power readings are excluded from Wh. Daily totals skip intervals crossing midnight. Session totals include valid midnight crossings.
- The hourly report counts speaker states during verified battery-only positive discharge. The health check includes all samples, including charging and records made before audio was added.

## Collector diagnostics and privacy

The study stores the macOS version, CPU architecture, study start, wall-clock and monotonic timestamps, probe timestamp, collection duration, collector PID, cumulative Python and child CPU seconds, peak resident memory for Python and its largest child, read error types and reduced-detail flags. Local files also include the generated report, an error log and the completion reason. Detailed capture pauses at 95% of the 2 GiB database limit. The pilot stops at the limit or below 3 GiB free space.

**No audio recordings, microphone samples, device names or audio device IDs, media titles, window titles, screenshots, typed text, prompts, command arguments, URLs, network addresses or packet contents are stored by the telemetry probe.** App names, process relationships, timestamps and focus history can still reveal private activity.

## Private hourly backup

The optional backup sends compressed raw records to the owner’s private GitHub repository. It includes app names, process and window data, timing and the rest of the fields above. Each batch is gzip-compressed JSON Lines with study metadata first, then sample records and read errors. The backup checks the repository ID and private visibility, retries failures, and attempts a final sync after collection ends. Sleeping, signing out, low free space, loss of network access or expired GitHub credentials can delay backups. New data stays local until a successful sync. There is no automatic deletion from Git history.

Data lives in `~/Library/Application Support/StaminaPilot/`. Keep `study.sqlite` private. Read `report.txt` for the aggregate summary. The [pilot instructions](../../research/pilot/README.md) include status, health, report and stop commands. Stopping preserves existing records.
