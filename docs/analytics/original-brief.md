I'd approach this as building a **system-wide energy observability platform for macOS**, with a battery management application as the user-facing product.

The interesting engineering problem here is figuring out exactly *why* your battery drains, how applications interact with each other, and how much battery you could save by changing something about your usage.

For example, imagine opening your application and seeing something like this, with illustrative numbers.

> Your MacBook consumed 18.4 Wh over the last 3 hours.
>
> - Chrome consumed an estimated 32% of your energy, despite being focused for only 18% of the time.
> - Running VS Code alongside Chrome increased consumption by 14% due to memory pressure and swapping.
> - Your external monitor increased laptop power consumption by 1.8 W.
> - Poor Wi-Fi signal contributed an estimated 0.4 W of additional consumption.
> - Reducing brightness from 85% to 60% could extend your remaining battery life by 47 minutes.
> - A background application has been waking your CPU 380 times per second.
> - Your current workload is predicted to exhaust your battery at 6:42 PM, with a 90% prediction interval of ±24 minutes.

Getting reliable estimates like these would involve systems programming, time-series analytics, machine learning, causal inference and experimental design.

I'd personally build and calibrate the first version specifically for your **MacBook Air M2, 8 GB RAM, 256 GB SSD**, before generalizing to other Macs.

# 1. What data would I collect?

I'd divide data collection into several categories. Collect as much useful raw information as possible initially, then determine experimentally which features justify their collection overhead.

The following classifications are important throughout.

- 🟢 **Direct** — Generally obtainable through macOS APIs or system counters.
- 🟡 **Restricted** — May require privileges, additional permissions, undocumented interfaces or hardware-specific support.
- 🔵 **Derived** — Computed or estimated from other measurements.
- 🔴 **Indirect** — Difficult to attribute accurately without controlled experiments.

## 1.1 Battery and power consumption

This is your primary source of ground truth.

| Metric | Availability | Sampling |
|---|---|---|
| Battery percentage | 🟢 | 10s |
| Battery voltage | 🟡 | 2–5s |
| Battery current (mA) | 🟡 | 2–5s |
| Instantaneous power (W) | 🔵 | 2–5s |
| Cumulative energy consumed (Wh) | 🔵 | 5s |
| Battery temperature | 🟡 | 10s |
| Design capacity | 🟡 | Daily |
| Actual full charge capacity | 🟡 | Daily |
| Battery health | 🔵 | Daily |
| Cycle count | 🟡 | Daily |
| Charging/discharging state | 🟢 | Event |
| Charger wattage | 🟡 | Event |
| Charging speed | 🔵 | 10s |
| Low Power Mode | 🟢 | Event |
| Time since unplugged | 🔵 | Event |
| Time since last full charge | 🔵 | Event |
| Sleep discharge | 🔵 | Wake event |
| Battery drain acceleration | 🔵 | 60s |
| Time spent above 80% charge | 🔵 | 60s |
| Time spent at elevated battery temperature | 🔵 | 60s |

**Data sources**

- `IOKit`
- `IOPowerSources`
- `AppleSmartBattery` registry entries, where available
- `pmset`
- `powermetrics`

Apple provides the IOPowerSources APIs for power-source information. Lower-level battery telemetry requires additional implementation and validation across hardware and macOS versions. [Apple Developer Documentation](https://developer.apple.com/documentation/iokit/1523839-iopscopypowersourcesinfo?preferredLanguage=occ\&utm_source=chatgpt.com)

Given voltage in mV and discharging current in mA, accounting for the device's current sign convention:

\[
P(t)=\frac{V(t)\times |I(t)|}{10^6}
\]

Then integrate power over time to obtain energy consumption.

\[
E_{\text{Wh}}=\sum_{i=1}^{n}
\frac{P_i+P_{i-1}}{2}
\frac{\Delta t_i}{3600}
\]

This becomes the reference measurement against which you evaluate your energy attribution algorithms.

Battery controller readings may update more slowly than your polling interval, so I'd validate their actual update frequency and use longer windows for training.

## 1.2 CPU usage per application

CPU percentage alone is insufficient, particularly on Apple Silicon, where performance and efficiency cores have different power characteristics.

| Metric | Availability |
|---|---|
| CPU utilization | 🟢 |
| User CPU time | 🟢 |
| Kernel CPU time | 🟢 |
| Active thread count | 🟢 |
| Total thread count | 🟢 |
| CPU instructions executed | 🟡 |
| CPU cycles | 🟡 |
| Instructions per cycle | 🔵 |
| Performance-core residency | 🟡 |
| Efficiency-core residency | 🟡 |
| CPU frequency by cluster | 🟡 |
| Context switches | 🟡 |
| Interrupt wakeups | 🟡 |
| Timer wakeups | 🟡 |
| CPU idle exits | 🟡 |
| Process priority | 🟢 |
| Quality of Service (QoS) | 🟡 |
| CPU energy counters | 🟡 |
| Background CPU usage | 🔵 |
| CPU burst frequency | 🔵 |
| CPU burst duration | 🔵 |
| CPU usage variance | 🔵 |
| Sustained CPU load | 🔵 |

**Data sources**

- `libproc`
- `proc_pidinfo()`
- `proc_pid_rusage()`
- Mach host statistics
- `powermetrics`

Apple's XNU implementation includes task resource accounting for CPU time, physical memory footprint and energy-related counters. I'd investigate which counters are populated and accessible on your M2 before depending on them. [GitHub](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/bsd_kern.c?utm_source=chatgpt.com)

One particularly useful example:

| Application | Average CPU | Wakeups/sec |
|---|---:|---:|
| App A | 5% | 12 |
| App B | 5% | 1,200 |

App B could consume considerably more energy because it repeatedly interferes with the CPU entering low-power idle states.

This is something a basic CPU usage monitor would miss.

## 1.3 GPU and graphics processing

| Metric | Availability |
|---|---|
| Overall GPU utilization | 🟡 |
| GPU power consumption | 🟡 |
| GPU frequency | 🟡 |
| GPU active residency | 🟡 |
| Per-process GPU time | 🟡 |
| GPU memory utilization | 🟡 |
| Hardware video decoding activity | 🟡 |
| Hardware video encoding activity | 🟡 |
| Neural Engine activity | 🟡 |
| WindowServer CPU and GPU activity | 🟡 |
| Animation activity | 🔵 |
| Rendering frequency per application | 🔴 |
| Frames presented per application | 🔴 |
| Hardware acceleration usage | 🔴 |
| Software rendering fallback | 🔴 |
| GPU energy per application | 🔵 |

This would be particularly interesting for comparing:

- Chrome vs Safari.
- Electron vs native applications.
- YouTube playback at different resolutions.
- Hardware vs software video decoding.
- Local LLM inference.
- Video conferencing.
- External monitor usage.
- Rendering a website in a visible vs hidden window.

I'd initially use `powermetrics` for experimental GPU telemetry and Instruments for targeted validation. Its per-process energy impact metric is explicitly a platform-specific proxy, so I wouldn't treat it as measured joules. [keith.github.io](https://keith.github.io/xcode-man-pages/powermetrics.1.html?utm_source=chatgpt.com)

## 1.4 Memory usage and memory pressure

This is especially relevant to your 8 GB MacBook Air.

| Metric | Availability |
|---|---|
| Physical memory footprint per process | 🟢 |
| Resident memory | 🟢 |
| Virtual memory | 🟢 |
| Compressed memory | 🟡 |
| Shared memory | 🟡 |
| Private memory | 🟡 |
| Memory pressure | 🟢 |
| Swap usage | 🟢 |
| Swap-in rate | 🟢 |
| Swap-out rate | 🟢 |
| Page faults | 🟡 |
| Page-ins | 🟡 |
| Memory allocation rate | 🔵 |
| Memory growth over time | 🔵 |
| Peak memory consumption | 🔵 |
| Memory bandwidth | 🟡 |
| Memory compression activity | 🟡 |
| Suspected memory leaks | 🔵 |
| Memory contention between apps | 🔵 |

You could identify situations where an application indirectly causes other applications to consume more power.

For example:

```text
Chrome opens 30 tabs
        ↓
Memory pressure increases
        ↓
macOS compresses memory
        ↓
CPU activity increases
        ↓
SSD swapping increases
        ↓
System power consumption increases
```

The interesting question is how much of that additional CPU and SSD energy should be attributed to Chrome.

That becomes a causal attribution problem.

## 1.5 Network and Wi-Fi usage

I'd collect both application-level and network-interface-level measurements.

| Metric | Availability |
|---|---|
| Bytes downloaded per application | 🟡 |
| Bytes uploaded per application | 🟡 |
| Download and upload rates | 🔵 |
| Number of active connections | 🟡 |
| TCP vs UDP traffic | 🟡 |
| Connection duration | 🟡 |
| Connection establishment frequency | 🟡 |
| Network burst frequency | 🔵 |
| Average burst size | 🔵 |
| Background network usage | 🔵 |
| TCP retransmissions | 🟡 |
| Network latency | 🟡 |
| Wi-Fi RSSI | 🟢 |
| Wi-Fi noise level | 🟢 |
| Signal-to-noise ratio | 🔵 |
| Wi-Fi transmission rate | 🟢 |
| Frequency band and channel | 🟡 |
| Wi-Fi standard | 🟡 |
| Wi-Fi roaming events | 🟡 |
| Interface type | 🟢 |
| VPN status | 🟡 |
| Bluetooth status | 🟡 |
| Connected Bluetooth devices | 🟡 |
| Network energy per application | 🔵 |

**Data sources**

- `CoreWLAN`
- `Network.framework`
- `nettop`
- `NetworkExtension`, where appropriate and authorized
- Interface statistics

CoreWLAN exposes signal measurements, while `nettop` provides socket and network statistics. Network Extension can supply source application metadata for supported flows, although deployment and entitlement requirements make it a more complex option. [Apple Developer Documentation](https://developer.apple.com/documentation/corewlan/cwnetwork/rssivalue?utm_source=chatgpt.com)

### Why this is more complicated than measuring MB

Consider three applications that download 100 MB.

| Scenario | Data | Duration | Signal |
|---|---:|---:|---|
| A | 100 MB | 5 seconds | Excellent |
| B | 100 MB | 10 minutes | Excellent |
| C | 100 MB | 10 minutes | Poor |

The energy consumed can differ across all three.

You want to model:

\[
E_{\text{network}} =
f(\text{bytes},\text{bursts},\text{RSSI},
\text{retries},\text{active time},\text{link rate})
\]

You also need to account for shared radio activity. If two applications are downloading simultaneously, the incremental energy of the second application may be considerably lower.

I'd avoid collecting packet contents, URLs or browsing history. Traffic metadata should be sufficient for most of this analysis.

## 1.6 Display, windows and application visibility

This is one of the most interesting parts of your idea.

| Metric | Availability |
|---|---|
| Screen brightness | 🟡 |
| Automatic brightness state | 🟡 |
| Display resolution | 🟢 |
| Effective display scaling | 🟢 |
| Display refresh rate | 🟢 |
| Number of connected displays | 🟢 |
| Internal vs external display | 🟢 |
| HDR configuration | 🟡 |
| Display sleep state | 🟢 |
| Focused application | 🟢 |
| Focused window | 🟡 |
| Window position | 🟢 |
| Window width and height | 🟢 |
| Window stacking order | 🟢 |
| Visible window area | 🔵 |
| Occluded window area | 🔵 |
| Percentage of screen occupied | 🔵 |
| Split-screen ratio | 🔵 |
| Full-screen state | 🟡 |
| Minimized state | 🟡 |
| Number of visible windows | 🔵 |
| Number of hidden windows | 🟡 |
| Window resizing frequency | 🔵 |
| Application switching frequency | 🔵 |
| Time spent in focus | 🔵 |
| Time spent visible but unfocused | 🔵 |
| Time spent completely hidden | 🔵 |
| Screen content change frequency | 🟡 |
| Average screen luminance | 🟡 |
| Dark vs light mode | 🟢 |
| Keyboard backlight intensity | 🟡 |

**Data sources**

- `NSWorkspace`
- `CGWindowListCopyWindowInfo`
- `AXUIElement`
- `AXObserver`
- `NSScreen`
- `CoreGraphics`
- `ScreenCaptureKit`, optionally

macOS provides application activation notifications and window information through NSWorkspace and CoreGraphics. More detailed window inspection can require Accessibility or Screen Recording permissions. Brightness tracking on Apple Silicon may require undocumented interfaces such as DisplayServices, which creates compatibility and distribution concerns. [Apple Developer Documentation](https://developer.apple.com/documentation/AppKit/NSWorkspace/didActivateApplicationNotification?changes=latest_major\&language=obj_2\&utm_source=chatgpt.com)

### How I'd calculate actual window visibility

Suppose you have this arrangement.

| Application | Window area | Actually visible | Focused |
|---|---:|---:|---|
| VS Code | 60% | 60% | Yes |
| Chrome | 70% | 35% | No |
| Spotify | 30% | 5% | No |
| Slack | 100% | 0% | No |

Simply multiplying window width by height gives misleading results because windows overlap.

Instead, process windows from front to back.

```python
covered_region = Region.empty()

for window in windows_front_to_back:

    bounds = window.bounds.intersect(display_bounds)

    visible_region = bounds.subtract(covered_region)

    app_visible_area[window.app] += visible_region.area

    if window.is_opaque:
        covered_region = covered_region.union(bounds)
```

Then calculate two separate metrics.

\[
\text{ScreenShare}_i =
\frac{\text{VisibleArea}_i}{\text{DisplayArea}}
\]

\[
\text{Visibility}_i =
\frac{\text{VisibleArea}_i}{\text{WindowArea}_i}
\]

You can use polygon or rectangle region subtraction for this. Account for multiple displays, scaling, overlapping windows belonging to the same app, transparent windows and macOS Spaces.

For performance, I'd also test an approximate grid-based solution. A 128 × 80 grid contains only 10,240 cells and could provide sufficiently accurate visibility estimates at low computational cost.

**An important distinction for your M2 Air:** its LCD backlight consumes energy even if the displayed content is black. A window occupying 70% of the screen doesn't necessarily cause 70% of display power consumption.

Window size is more useful for predicting rendering, compositing and video workload. You could separately offer a usage-based allocation of shared display energy, clearly identified as an accounting choice.

## 1.7 Thermal measurements

| Metric | Availability |
|---|---|
| CPU temperature | 🟡 |
| GPU temperature | 🟡 |
| Battery temperature | 🟡 |
| SSD temperature | 🟡 |
| Other internal temperature sensors | 🟡 |
| System thermal state | 🟢 |
| Thermal throttling indicators | 🟡 |
| Temperature rate of change | 🔵 |
| Thermal recovery time | 🔵 |
| Sustained thermal load | 🔵 |
| Estimated ambient temperature | 🔴 |
| Per-application heat contribution | 🔵 |
| Thermal saturation point | 🔵 |
| Performance loss due to temperature | 🔵 |

Apple provides a public system thermal state through `ProcessInfo.thermalState`, with nominal, fair, serious and critical states. Exact physical sensor readings are a separate, hardware-dependent problem. [Apple Developer Documentation](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum?changes=_2\&language=objc\&utm_source=chatgpt.com)

Your M2 Air is particularly interesting because it is fanless. You can study passive heat accumulation, thermal saturation and cooling without having to model changing fan speeds.

I'll explain how I'd attribute heat to applications later.

## 1.8 Storage and disk activity

| Metric | Availability |
|---|---|
| Disk bytes read per process | 🟡 |
| Disk bytes written per process | 🟡 |
| Read/write operations per second | 🟡 |
| Average I/O size | 🔵 |
| Sequential vs random access | 🔴 |
| Cache activity | 🟡 |
| Swap-related disk activity | 🟡 |
| Background file indexing | 🔵 |
| Cloud synchronization activity | 🔵 |
| SSD free space | 🟢 |
| External drive activity | 🟡 |
| Disk energy contribution | 🔵 |

This could help detect battery drain from Spotlight indexing, iCloud synchronization, Docker, development servers, package managers and excessive logging.

## 1.9 User activity and application behaviour

I'd also collect contextual information, because the same application can consume very different amounts of energy depending on what the user is doing.

| Metric | Availability |
|---|---|
| Time since last user interaction | 🟢 |
| Aggregate keyboard activity rate | 🟡 |
| Mouse movement frequency | 🟡 |
| Scroll frequency | 🟡 |
| Application switch frequency | 🟢 |
| Active vs idle time | 🔵 |
| Application launch and termination | 🟢 |
| Application version | 🟢 |
| Process uptime | 🟢 |
| Child and helper processes | 🟢 |
| Background task activity | 🔵 |
| Audio playback activity | 🟡 |
| Microphone activity | 🟡 |
| Camera activity | 🟡 |
| Screen sharing activity | 🟡 |
| Sleep prevention assertions | 🟡 |
| Application Nap status | 🟡 |
| Login and startup applications | 🟡 |
| Application co-occurrence | 🔵 |
| Time of day | 🟢 |
| Day of week | 🟢 |

I'd collect activity counts and durations only. No keystroke contents, clipboard contents, screenshots or window titles by default.

## 1.10 Hardware and environmental context

Some additional factors that are easy to overlook:

- Connected USB devices.
- USB-powered accessories.
- External SSDs and HDDs.
- USB hubs and docking stations.
- External monitors and their resolution.
- External monitor refresh rate.
- Bluetooth headphones.
- Audio output device and volume.
- Keyboard illumination.
- Laptop lid state.
- Clamshell mode.
- Power adapter connection.
- AirDrop and Continuity activity.
- Time since boot.
- Time since waking.
- macOS version and recent updates.
- Spotlight indexing after updates.
- Background backups.
- Battery age.
- Low Power Mode.
- Thermal state at the beginning of a workload.
- Whether an application is running through Rosetta.
- Virtual machines and containers.
- Scheduled background maintenance.

You could realistically end up with **150–250 candidate raw and derived features**, although a production version should retain only those that provide useful predictive value or diagnostic information.

# 2. How I'd architect the application

I'd separate the telemetry collection engine, analytics engine and user interface.

```mermaid
flowchart TD
    A["macOS system APIs"] --> E["Telemetry collector"]
    B["Process statistics"] --> E
    C["Window and activity events"] --> E
    D["Hardware and power sensors"] --> E

    E --> F["Timestamp alignment and process mapping"]
    F --> G["In-memory buffer"]
    G --> H["Local SQLite database"]

    H --> I["Feature engineering"]
    I --> J["Energy attribution"]
    I --> K["Battery forecasting"]
    I --> L["Thermal modelling"]
    I --> M["Anomaly detection"]

    J --> N["Analytics and recommendations"]
    K --> N
    L --> N
    M --> N

    N --> O["SwiftUI dashboard"]
    N --> P["Menu bar application"]
```

### Technology stack

| Component | Technology I'd use |
|---|---|
| Native application | Swift + SwiftUI |
| Low-level telemetry | Swift, C |
| Background collector | LaunchAgent |
| Privileged collection | Optional privileged helper |
| Interprocess communication | XPC |
| Local database | SQLite + GRDB |
| Time-series queries | SQLite initially |
| Experimental analytics | Python + Polars |
| Statistical modelling | SciPy + statsmodels |
| Machine learning | scikit-learn, LightGBM |
| Model deployment | Core ML or native Swift |
| Visualizations | Swift Charts |
| Performance profiling | Instruments |
| Research data exports | Parquet |
| Testing | XCTest + Python automation |

I'd distribute the initial research version directly, outside the Mac App Store, because sandbox restrictions and undocumented APIs could significantly limit the telemetry you can collect.

I'd also keep the application functional without administrator privileges, with an optional advanced telemetry mode for users who explicitly enable it.

# 3. Designing the data collection engine

## 3.1 Adaptive polling

The biggest irony would be creating a battery monitoring application that itself substantially drains the battery.

I would use a combination of event-driven collection and adaptive sampling.

| Data | Normal | Idle | Diagnostic mode |
|---|---:|---:|---:|
| Battery power | 5s | 15s | 1s |
| CPU per process | 3s | 15s | 1s |
| Memory per process | 10s | 30s | 2s |
| Network | 5s | 15s | 1s |
| Disk activity | 5s | 15s | 1s |
| Temperature | 10s | 30s | 2s |
| GPU | 5s | 15s | 1s |
| Window geometry | 2s + events | Events | 500ms |
| Application focus | Event | Event | Event |
| Display configuration | Event | Event | Event |
| Brightness | 5s | 30s | 1s |
| Battery health | Daily | Daily | Daily |

An adaptive sampling algorithm could look like this.

```python
if system_is_sleeping:
    suspend_collection()

elif user_is_idle and power_is_stable:
    sampling_interval = 15

elif power_spike or application_launched:
    sampling_interval = 1

elif thermal_state_changed:
    sampling_interval = 2

else:
    sampling_interval = 5
```

I'd temporarily increase collection frequency around interesting events, such as an unexplained power spike, and return to the baseline afterwards.

The collector should also measure its own CPU, memory, disk activity and wakeups.

## 3.2 Process-to-application mapping

This is one of the hardest systems problems in the entire project.

Chrome isn't a single process.

```mermaid
flowchart TD
    A["Google Chrome"] --> B["Browser process"]
    A --> C["Renderer processes"]
    A --> D["GPU process"]
    A --> E["Network service"]
    A --> F["Other helpers"]
    C --> G["Renderer 1"]
    C --> H["Renderer 2"]
    C --> I["Renderer 3"]
```

The same problem occurs with VS Code, Slack, Discord, Docker, Safari, Spotify and many other applications.

I'd build an application identity graph using:

- PID and process start time.
- Parent PID.
- Bundle identifier.
- Executable path.
- Application bundle ownership.
- Code signing identity.
- Process coalition identifiers, where accessible.
- Responsible process information, where accessible.
- Process creation and termination events.

You cannot rely exclusively on parent PID because processes can be reparented and services can be shared between applications.

The basic aggregation becomes:

\[
CPU_{\text{Chrome}} =
\sum_{p\in Processes(\text{Chrome})} CPU_p
\]

I'd maintain an attribution confidence score for each relationship.

| Process | Assigned application | Confidence |
|---|---|---:|
| Chrome Helper Renderer | Chrome | 99% |
| Code Helper | VS Code | 99% |
| Node development server | VS Code | 65% |
| WindowServer | Shared system resource | Unassigned |
| kernel_task | System | Unassigned |

A node server started through VS Code's terminal may continue running independently. You should preserve that ambiguity and allow the user to inspect it.

For browser tab-level attribution, I'd eventually build an optional browser extension with its own explicit permissions.

## 3.3 Database design

I'd use several tables instead of one massive telemetry table.

| Table | Contents |
|---|---|
| `devices` | Hardware model and configuration |
| `sessions` | Charging, discharging and sleep sessions |
| `applications` | Bundle identifiers, names, versions |
| `processes` | PID, start time, executable, parent |
| `system_samples` | CPU, GPU, memory, swap, thermal |
| `battery_samples` | Voltage, current, capacity, power |
| `process_samples` | Process-level resource counters |
| `network_samples` | Traffic and connection metrics |
| `display_samples` | Brightness, refresh rate, resolution |
| `window_events` | Geometry and visibility changes |
| `focus_events` | Application focus transitions |
| `thermal_samples` | Individual temperature sensors |
| `hardware_events` | Peripheral connections |
| `energy_estimates` | Estimated energy contributions |
| `anomalies` | Detected abnormal behaviour |
| `experiments` | Controlled benchmark metadata |
| `model_versions` | Model configuration and validation results |

Every measurement should include a monotonic timestamp, wall-clock timestamp, measurement source and validity information.

Use differences between cumulative counters to calculate utilization. Handle processes disappearing, PID reuse, counter resets, sleep transitions and unavailable measurements explicitly.

### Storage optimization

Imagine tracking 200 processes every five seconds.

\[
200\times\frac{86400}{5}
=3,456,000
\]

That's **3.45 million process samples per day** if the machine runs continuously.

Even at 100 bytes per sample, you're looking at roughly 346 MB per day before database overhead.

On your 256 GB MacBook, that adds up quickly.

I'd implement a retention strategy.

| Age | Resolution |
|---|---|
| Last 24 hours | Raw samples |
| 1–7 days | 30-second aggregates |
| 7–30 days | 1-minute aggregates |
| 1–6 months | 15-minute aggregates |
| Older | Hourly/daily summaries |

Additionally:

- Skip unchanged counters for inactive processes.
- Batch writes every 30–60 seconds.
- Store application metadata once.
- Use numerical IDs instead of repeated strings.
- Preserve sums, counts, maxima, variance and meaningful percentiles during aggregation.
- Archive controlled experiment data separately.
- Maintain a configurable storage limit.

# 4. The actual energy attribution algorithm

This is where I'd spend most of the research effort.

You know the total system energy consumption. You have hundreds of measurements describing what every application is doing. What you generally don't have is a reliable ground-truth label for exactly how many watts each application is consuming.

This is a **weakly supervised energy disaggregation problem**.

I'd model the system as:

\[
\begin{aligned}
P_{\text{total}}(t) ={}&
P_{\text{baseline}}(t)\\
&+P_{\text{display}}(t)\\
&+P_{\text{CPU}}(t)\\
&+P_{\text{GPU}}(t)\\
&+P_{\text{memory}}(t)\\
&+P_{\text{network}}(t)\\
&+P_{\text{storage}}(t)\\
&+P_{\text{peripherals}}(t)\\
&+P_{\text{interactions}}(t)\\
&+\epsilon(t)
\end{aligned}
\]

The residual \(\epsilon\) accounts for measurement noise, missing features and unexplained energy.

I'd develop this in five stages.

## Stage 1. Establish baseline power consumption

Run controlled experiments to measure how much power the Mac consumes at different idle configurations.

| Experiment | Brightness | Wi-Fi | Bluetooth | External display |
|---|---:|---|---|---|
| 1 | 0% | Off | Off | No |
| 2 | 25% | Off | Off | No |
| 3 | 50% | Off | Off | No |
| 4 | 75% | Off | Off | No |
| 5 | 100% | Off | Off | No |
| 6 | 50% | On | Off | No |
| 7 | 50% | On | On | No |
| 8 | 50% | On | On | Yes |

Repeat experiments under different thermal conditions and power modes.

Fit a baseline model:

\[
P_{\text{base}} =
\beta_0+
f(B)+
\beta_1 W+
\beta_2 BT+
\beta_3 D+
f(T)
\]

Where \(B\) is brightness, \(W\) is Wi-Fi state, \(BT\) is Bluetooth state, \(D\) represents display configuration and \(T\) represents temperature.

I'd use a spline for brightness because the relationship between the brightness slider and energy consumption may be nonlinear.

## Stage 2. Build an interpretable component model

Start with non-negative ridge regression or generalized additive models.

A simplified application-level model:

\[
\begin{aligned}
\hat P_i={}&
\beta_1 CPU_i+
\beta_2 GPU_i\\
&+\beta_3 Wakeups_i+
\beta_4 DiskRead_i\\
&+\beta_5 DiskWrite_i+
\beta_6 NetworkRX_i\\
&+\beta_7 NetworkTX_i+
\beta_8 PageFaults_i
\end{aligned}
\]

Train against total measured system power:

\[
\min_{\beta\geq0}
\sum_t
\left(
P_t^{measured}-
P_t^{base}-
\sum_i\hat P_{i,t}
\right)^2
+\lambda\|\beta\|_2^2
\]

Advantages:

- Interpretable coefficients.
- Low computational cost.
- Easy debugging.
- Works with relatively little training data.
- Provides a useful baseline for more complex models.

For shared parameters, aggregate training features across applications before fitting. Otherwise, hundreds of correlated application-specific coefficients will be difficult to identify from a single system-wide energy measurement.

Also avoid counting a hardware energy counter and its underlying CPU or GPU activity twice.

## Stage 3. Introduce nonlinear models

The problem with linear regression is that power consumption involves many nonlinear relationships.

For example:

- CPU power depends on frequency and voltage.
- Memory pressure can introduce sudden compression and swapping.
- Simultaneous downloads share network hardware.
- Hardware video decoding can reduce CPU usage.
- Sustained CPU usage changes thermal conditions.
- Background windows may receive reduced rendering priority.

I'd compare the following models.

| Model | Purpose |
|---|---|
| Linear regression | Basic baseline |
| Ridge regression | Correlated measurements |
| Elastic Net | Feature selection |
| Non-negative regression | Physically plausible contributions |
| Generalized additive models | Interpretable nonlinear relationships |
| Random Forest | Nonlinear baseline |
| LightGBM | Efficient nonlinear prediction |
| XGBoost | Alternative boosted model |
| Bayesian regression | Prediction uncertainty |
| State-space models | Temporal dynamics |
| Neural networks | Complex interactions, later |

My initial recommendation would be **GAM + LightGBM + a physical baseline model**.

I'd avoid jumping straight into LSTMs or Transformers. You may find that a relatively small gradient-boosted model with good feature engineering performs extremely well.

### Feature engineering

I'd create features across multiple time windows.

```python
windows = [5, 15, 30, 60, 300, 900]

for window in windows:
    cpu_mean
    cpu_max
    cpu_std
    cpu_trend
    gpu_mean
    network_burst_count
    wakeup_rate
    memory_growth
    temperature_change
    visible_area_mean
    focus_duration
    swap_rate
```

Then introduce interactions.

```python
cpu_usage * cpu_frequency
cpu_usage * thermal_state
network_bytes * weak_signal
memory_pressure * swap_rate
window_visibility * gpu_time
screen_area * rendering_activity
background_state * wakeup_rate
external_display * gpu_usage
video_playback * hardware_decode
```

The model learns which relationships actually matter on your hardware.

## Stage 4. Handle interactions between applications

This is where the project becomes substantially more interesting than a regular monitoring application.

Suppose you measure the following hypothetical results.

| Running applications | System power |
|---|---:|
| Idle | 3 W |
| Chrome | 6 W |
| VS Code | 5 W |
| Chrome + VS Code | 10 W |

Chrome independently adds 3 W.

VS Code independently adds 2 W.

Together, they add 7 W beyond idle, leaving 2 W of interaction energy.

This could come from memory pressure, scheduling contention, increased swapping or other shared resource costs.

### Use Shapley values

For this example, calculate Chrome's contribution as its average marginal contribution across both application orderings.

\[
\phi_C=
\frac{(6-3)+(10-5)}{2}=4W
\]

Similarly:

\[
\phi_V=
\frac{(5-3)+(10-6)}{2}=3W
\]

The final allocation becomes:

| Component | Power |
|---|---:|
| Baseline | 3 W |
| Chrome | 4 W |
| VS Code | 3 W |
| Total | 10 W |

For \(n\) applications:

\[
\phi_i =
\sum_{S\subseteq N\setminus\{i\}}
\frac{|S|!(n-|S|-1)!}{n!}
\left[v(S\cup\{i\})-v(S)\right]
\]

Exact Shapley computation becomes expensive as the number of applications increases.

I'd use:

- Monte Carlo permutation sampling.
- Grouping insignificant background applications.
- Cached predictions.
- Top 5–10 energy-consuming applications.
- Periodic computation every few minutes.

However, ordinary feature SHAP values from a predictive model do not automatically tell you how much energy closing an application would save. You need credible counterfactual estimates, ideally validated through interventions.

## Stage 5. Develop a causal attribution model

Eventually, I'd distinguish three genuinely different questions.

| Question | Method |
|---|---|
| How much energy should be allocated to Chrome? | Energy disaggregation and Shapley allocation |
| How much energy would I save by closing Chrome? | Counterfactual prediction |
| Why did Chrome consume more energy today? | Feature analysis and controlled comparisons |

For the second question:

\[
\Delta P_i =
P(\text{current system})-
P(\text{system without app }i)
\]

You can't simply zero out Chrome's CPU usage while retaining its memory pressure, swap activity and WindowServer rendering costs. Those downstream variables may also change.

I'd learn these effects through controlled application launches, suspensions, workload changes and closures during benchmarking.

In normal usage, the application would make predictions without automatically terminating anything.

# 5. How to calculate heat caused by each application

This deserves its own algorithm because temperature has memory.

Imagine you run a CPU-intensive compilation for five minutes, close your IDE and open Safari. Your laptop may continue heating briefly or remain hot for several minutes.

A naive correlation algorithm might blame Safari.

I'd begin with a **thermal resistance-capacitance model**, commonly called an RC thermal model.

\[
C\frac{dT}{dt}
=
P_{\text{heat}}-
\frac{T-T_{\text{ambient}}}{R}
\]

Where:

- \(T\) is the laptop's measured temperature.
- \(T_{\text{ambient}}\) is ambient temperature.
- \(R\) is thermal resistance.
- \(C\) is thermal capacitance.
- \(P_{\text{heat}}\) is heat-generating power.

A discrete version:

\[
T_{t+1}=
T_{\text{ambient}}+
a(T_t-T_{\text{ambient}})
+bP_t
\]

You can estimate \(a\) and \(b\) experimentally by heating the laptop under controlled workloads and observing its cooling behaviour.

Then track each application's estimated thermal contribution.

\[
H_{i,t+1}=aH_{i,t}+bP_{i,t}
\]

For a more sophisticated model, use separate thermal nodes.

```mermaid
flowchart TD
    A["CPU workload"] --> D["SoC temperature"]
    B["GPU workload"] --> D
    C["Memory workload"] --> D
    D --> E["Chassis temperature"]
    F["Battery and charging"] --> G["Battery temperature"]
    G <--> E
    E --> H["Ambient environment"]
```

This would allow you to produce an estimated breakdown like:

| Source | Estimated contribution to temperature rise |
|---|---:|
| Previous compilation | 8.2°C |
| Chrome video playback | 4.1°C |
| Background Docker | 3.4°C |
| Other activity | 1.8°C |

These are illustrative model outputs. Per-application heat cannot be measured directly using an ordinary laptop temperature sensor.

I'd also test whether a Kalman filter improves the temperature estimates by accounting for sensor noise, delayed effects and unobserved ambient conditions.

# 6. Battery life prediction algorithm

Most basic battery estimators struggle because recent consumption may be completely different from future consumption.

I'd implement four increasingly sophisticated forecasting models.

### Model A — Simple moving average

\[
T_{\text{remaining}}=
\frac{E_{\text{remaining}}}
{\overline{P}_{15min}}
\]

This is the baseline that every advanced model must beat.

### Model B — Exponentially weighted moving average

\[
\hat P_t=
\alpha P_t+(1-\alpha)\hat P_{t-1}
\]

This responds more quickly to changes in workload while suppressing short spikes.

### Model C — Workload classification

Automatically classify the current activity.

| Workload | Example indicators |
|---|---|
| Idle | Minimal CPU and user interaction |
| Reading | Static visible windows, occasional scrolling |
| Browsing | Browser focus, intermittent network bursts |
| Video playback | Sustained media activity |
| Programming | IDE focus, intermittent compilation |
| Video meeting | Camera, microphone, network and encoding |
| Gaming | Sustained CPU and GPU activity |
| Local AI inference | Sustained compute and memory activity |
| Background download | Network activity with low interaction |
| Multitasking | Frequent switching and concurrent workloads |

Train separate consumption distributions for each workload.

You could then show:

- Remaining battery if you continue coding.
- Remaining battery if you switch to watching videos.
- Remaining battery if you start a Zoom call.
- Remaining battery if you disconnect your external monitor.

### Model D — Personalized probabilistic forecasting

Learn the user's application usage patterns based on time of day, previous activities, session duration and day of week.

You could use a Markov model for workload transitions:

\[
P(S_{t+1}\mid S_t,\text{hour},\text{day})
\]

Then perform Monte Carlo simulation.

```python
for simulation in range(1000):

    energy = remaining_energy
    state = current_workload
    elapsed = 0

    while energy > 0:

        state = sample_next_workload(state, elapsed)

        power = sample_power_distribution(state)

        energy -= power * (60 / 3600)

        elapsed += 60

    predictions.append(elapsed)
```

This provides a distribution of possible battery exhaustion times.

| Forecast | Illustrative result |
|---|---:|
| Conservative | 3h 42m |
| Most likely | 4h 21m |
| Optimistic | 5h 07m |

You could also calculate:

> There is an estimated 87% probability that your battery will last until 6 PM.

I'd validate the calibration of these probabilities against actual discharge sessions.

# 7. Anomaly detection and recommendations

Once you have several weeks of historical data, you can start identifying unusual behaviour.

I'd use a combination of:

- Rolling median and median absolute deviation.
- EWMA control charts.
- CUSUM change detection.
- Isolation Forest.
- Application-specific historical baselines.
- Prediction residual monitoring.

For example, compare Chrome's current consumption to its historical consumption under similar conditions.

\[
z_{\text{robust}}=
\frac{x-\operatorname{median}(X)}
{1.4826\operatorname{MAD}(X)}
\]

Compare workloads with similar visibility, CPU activity, network activity and brightness.

Potential notifications could include:

| Detection | Recommendation |
|---|---|
| Hidden application consuming excessive CPU | Inspect background processes |
| Excessive timer wakeups | Identify application preventing idle sleep |
| High swap activity | Close memory-intensive applications |
| Unexpected overnight drain | Inspect sleep assertions and wake events |
| Increased consumption after an update | Compare application versions |
| Excessive Wi-Fi retransmissions | Improve connection quality |
| Persistent background synchronization | Reschedule synchronization |
| High WindowServer activity | Inspect animated or frequently updating windows |
| Battery degradation trend | Review capacity and thermal history |
| External accessory power drain | Disconnect unused accessories |

I'd rank recommendations using something like:

\[
Score =
\frac{\text{Expected energy savings}\times
\text{confidence}}
{\text{user disruption}+\epsilon}
\]

This prevents the application from constantly telling you to close the application you are actively using just because it's consuming the most energy.

# 8. How I'd test everything

This is arguably the most important part of the project. It's easy to build a dashboard that produces plausible-looking numbers. Establishing that those numbers are accurate is considerably harder.

## 8.1 Build an automated benchmark harness

I'd create a separate Python-based benchmarking framework that can execute controlled workloads, record environmental conditions and collect telemetry.

```text
benchmarks/
    cpu/
    gpu/
    memory/
    disk/
    network/
    display/
    thermal/
    applications/
    interactions/
    sleep/
    collector_overhead/
    reports/
```

Each benchmark should record:

- Hardware model.
- macOS version.
- Application version.
- Initial battery percentage.
- Initial temperature.
- Brightness.
- Display configuration.
- Power mode.
- Network conditions.
- Workload configuration.
- Start and end timestamps.
- Battery energy consumed.
- Model predictions.

## 8.2 Component-level experiments

| Experiment | Variables |
|---|---|
| CPU load | 1, 2, 4, 6, 8 worker threads |
| CPU duty cycle | 10%, 25%, 50%, 75%, 100% |
| CPU workload type | Integer, floating point, compression, compilation |
| GPU load | Metal workloads of varying intensity |
| Memory allocation | 0.5, 1, 2, 4 GB with pressure limits |
| Memory bandwidth | Repeated reads, writes, copies |
| Display brightness | 0–100% in 10% increments |
| External display | Connected, disconnected, different resolutions |
| Window size | 0%, 25%, 50%, 75%, 100% |
| Window focus | Focused, unfocused, hidden, minimized |
| Video resolution | 480p, 720p, 1080p, 1440p, 4K |
| Network throughput | 1, 5, 10, 50, 100 Mbps |
| Network burst type | Continuous vs intermittent |
| Disk access | Sequential vs random bounded workloads |
| Bluetooth | Off, idle, audio playback |
| Thermal | Sustained workload followed by cooldown |
| Sleep | Different background applications and peripherals |

For network tests, use a local server with `iperf3` to avoid internet speed variability.

For video tests, begin with local video files to isolate decoding and rendering. Then repeat with streaming to quantify network-related differences.

For CPU experiments, use reproducible workloads with fixed inputs and record completed work as well as energy. A slower workload can draw fewer watts yet consume more total energy.

## 8.3 Application-level experiments

I'd specifically run comparisons like these on your Mac.

| Experiment | Applications |
|---|---|
| Browser efficiency | Safari vs Chrome vs Firefox |
| IDE efficiency | VS Code vs Zed vs Xcode |
| Music | Spotify desktop vs browser |
| Video | YouTube in Safari vs Chrome |
| Development | Native Python vs Docker |
| Document editing | Google Docs vs native editor |
| Meetings | Zoom vs Google Meet |
| Local inference | Different quantized models |
| Window visibility | Visible vs hidden video playback |
| Memory pressure | Chrome tabs at 5, 10, 20, 40 |
| External display | Internal vs your 1440p 75 Hz monitor |

### Example experiment for split screen

Keep the webpage, video resolution, brightness, volume and other applications constant.

| Test | Chrome area | VS Code area | Focus |
|---|---:|---:|---|
| A | 100% | 0% | Chrome |
| B | 75% | 25% | Chrome |
| C | 50% | 50% | Chrome |
| D | 50% | 50% | VS Code |
| E | 25% | 75% | VS Code |
| F | 0% | 100% | VS Code |

Record:

- System power.
- Chrome CPU and GPU activity.
- VS Code CPU and GPU activity.
- WindowServer utilization.
- Memory consumption.
- Temperature.
- Network traffic.
- Video decoding behaviour.

Repeat with static web content, scrolling, video playback and animated web content.

This would establish whether your window visibility feature actually improves energy prediction and under which workloads.

## 8.4 Use proper experimental design

You don't want to test everything sequentially, where the laptop progressively gets hotter and the final experiments always start under worse conditions.

I'd use:

- Randomized experiment ordering.
- Warm-up periods.
- Thermal cooldown periods.
- Repeated measurements.
- Fixed brightness and disabled automatic brightness during tests.
- Consistent battery charge ranges.
- Controlled ambient conditions.
- Recorded background processes.
- Paired comparisons.
- Confidence intervals.
- Factorial experimental designs.

An initial experimental protocol could be:

| Phase | Duration |
|---|---:|
| Stabilization | Until thermally stable |
| Idle baseline | 5 minutes |
| Workload warm-up | 2 minutes |
| Measurement | 10 minutes |
| Recovery | Until near baseline |
| Repetitions | 5 initially |

You can adjust measurement durations and repetition counts after estimating measurement noise.

For hundreds of combinations, use fractional factorial designs or Latin hypercube sampling to reduce the total benchmark time.

# 9. How do you know your algorithm is accurate?

I'd have separate validation pipelines for each problem.

| Problem | Evaluation metrics |
|---|---|
| Total power prediction | MAE, RMSE, \(R^2\) |
| Cumulative energy prediction | Absolute and percentage Wh error |
| Application attribution | Intervention error, contribution ranking |
| Battery life prediction | MAE in minutes, median absolute error |
| Thermal prediction | MAE in °C |
| Anomaly detection | Precision, recall, F1 |
| Recommendation accuracy | Predicted vs realized savings |
| Confidence intervals | Empirical coverage |
| Application grouping | Precision and recall |
| Visible window area | Intersection over Union |
| Collector efficiency | Additional watts, CPU, RAM, wakeups |

### Initial engineering targets

These are targets I'd set for the project, not claims about achievable accuracy.

| Metric | Target |
|---|---:|
| System power MAE over 1-minute windows | <0.5 W |
| Energy error over 1 hour | <5% |
| Application incremental energy error on controlled workloads | <15% |
| Battery life prediction error over stable workloads | <10% |
| Temperature prediction MAE | <2°C |
| Window visibility accuracy | >97% |
| Collector average CPU usage | <0.5% of one core |
| Collector memory usage | <75 MB |
| Collector additional average power | <0.1 W |
| Long-term database size | <500 MB |

The per-app attribution and collector power targets are especially ambitious.

### Validate the monitoring application itself

Run three conditions:

1. Monitoring application disabled.
2. Monitoring application running with its UI closed.
3. Monitoring application running with the dashboard open.

Repeat the same workloads in randomized order.

For example, if your laptop otherwise consumes 5 W and the collector adds 0.2 W, the collector increases consumption by 4%. That would be substantial for a battery management product.

I'd treat the monitoring overhead as a first-class optimization objective from day one.

### Avoid data leakage

Don't randomly divide individual five-second samples into training and testing datasets. Adjacent measurements are highly correlated.

Instead:

- Train on earlier days and test on later days.
- Hold out entire discharge sessions.
- Hold out application combinations.
- Test application versions unseen during training.
- Hold out complete workload types.
- Eventually hold out entire MacBook models.

Also compare models through feature ablation.

| Model | Features included |
|---|---|
| M1 | CPU |
| M2 | CPU + GPU |
| M3 | M2 + memory |
| M4 | M3 + network |
| M5 | M4 + brightness |
| M6 | M5 + window visibility |
| M7 | M6 + thermal history |
| M8 | M7 + application interactions |

This gives you a research-backed answer to whether tracking something as granular as window size or mouse activity is worth the energy required to collect it.

# 10. What I'd eventually show in the application

I'd organize the product into eight main views.

| View | Functionality |
|---|---|
| Overview | Live watts, remaining energy, runtime forecasts |
| Applications | Energy consumption, background drain, efficiency |
| Timeline | Correlate power spikes with system and application events |
| Hardware | CPU, GPU, temperatures, memory, network, displays |
| Battery health | Capacity, cycles, charging habits, degradation trends |
| Insights | Personalized recommendations and anomaly detection |
| Simulator | Predict energy savings from hypothetical changes |
| Diagnostics | Raw telemetry, confidence scores, benchmark exports |

The **simulator** would be my favourite feature.

Imagine changing a few controls and getting model-based estimates like these.

| Proposed change | Estimated savings | Extra runtime |
|---|---:|---:|
| Brightness 90% → 50% | 1.6 W | 48 min |
| Close Docker | 0.9 W | 24 min |
| Disconnect external display | 1.2 W | 34 min |
| Stop background synchronization | 0.3 W | 7 min |
| Enable Low Power Mode | 0.8 W | 21 min |

All numbers above are illustrative. Combined recommendations would require a fresh joint prediction because their savings may overlap.

# 11. How I'd actually build it

I'd break development into approximately 12–16 weeks of part-time work for a serious research prototype.

| Phase | Duration | Deliverable |
|---|---|---|
| 1. API feasibility | Week 1 | CLI probing accessible metrics on M2 |
| 2. Telemetry collector | Weeks 2–3 | CPU, memory, battery, network, disk logging |
| 3. Application mapping | Week 4 | Helper process aggregation |
| 4. Window tracking | Week 5 | Focus, visibility, split-screen tracking |
| 5. Benchmark framework | Weeks 6–7 | Automated reproducible experiments |
| 6. Energy modelling | Weeks 8–9 | Baseline, regression, nonlinear models |
| 7. Thermal modelling | Week 10 | RC model and heat attribution |
| 8. Runtime forecasting | Week 11 | Personalized battery predictions |
| 9. Native UI | Weeks 12–13 | Dashboard and menu bar |
| 10. Advanced attribution | Weeks 14–15 | Interactions and counterfactuals |
| 11. Optimization | Week 16 | Calibration, overhead reduction, evaluation |

A polished commercial application supporting multiple generations of Macs would take considerably longer.

## 12. Research directions worth exploring

Given your MS CS background and interest in AI engineering and systems, I think this could be a genuinely strong research and portfolio project.

I'd formulate the research questions as follows.

1. **Can system-wide battery telemetry accurately estimate application-level energy consumption using weak supervision?**
2. Does incorporating window visibility and foreground interaction improve application energy attribution?
3. How accurately can shared resource consumption be distributed across concurrent applications?
4. Can thermal dynamics improve short-term energy and battery runtime forecasting?
5. How much does personalized workload modelling improve predictions over conventional moving averages?
6. Can adaptive telemetry sampling retain prediction accuracy while significantly reducing monitoring overhead?
7. Can counterfactual energy models produce reliable, actionable battery-saving recommendations?
8. How well do energy attribution models transfer across different Apple Silicon generations?

The most promising research contribution, in my opinion, is combining **application-level energy disaggregation, window visibility, shared-resource interactions and counterfactual prediction under a strict monitoring energy budget**.

That gives you a meaningful systems and ML problem with measurable outcomes.

I'd start with a headless Swift telemetry collector and a Python experimentation framework. Spend the first couple of weeks determining exactly what macOS lets you measure reliably on your M2 Air. Once you have several days of clean telemetry and controlled benchmarks, you'll have a much better foundation for deciding which algorithms and product features are actually worth building.