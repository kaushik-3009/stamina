# From battery discharge to individual work

Research specification. Every adapter below is a proposed experiment. Access, fidelity and cost must be demonstrated for each host version. The [original brief](original-brief.md) supplies the full sensor inventory. This document defines how to join it without inventing precision.

## Questions the dataset must support

- During a Codex or Claude task, how much local work came from the interface, individual subagents, tool invocations, builds, tests, indexing and background services? What continued after cancellation?
- Did parallel agents finish sooner while consuming less total energy per successful task? Did peak pressure, swap, heat or time until the machine settled increase?
- Of Chrome's activity, which window, tab, frame, extension, worker, media session or common service can we identify? What changes when the same tab is focused, partially visible, fully covered, minimized, discarded or playing audio?
- Can we explain a spike down to a specific subprocess or only a group of plausible contributors? What evidence is missing? How much does that ambiguity change the answer?

## Identity model

Keep separate time-varying graphs for OS ownership, visible surfaces and logical work. A single tree loses shared services and asynchronous work. Every node has a local opaque ID, kind, start, end, clock domain, source and coverage. Every edge has a validity interval, relationship, provenance, quality and optional allocation weight. Preserve successive mappings rather than rewriting history.

| Entity | Identity and relationships | Failure to test |
| --- | --- | --- |
| Machine and session | Local installation, boot, login, wake epoch, power segment | Reboot, clock change, fast user switch |
| App family and instance | Bundle or executable class plus launch identity, host and helper role | Multiple instances, unsigned tools, reused helper |
| Process and thread | Boot + PID + process start, parent at birth if observed, thread lifetime if available | PID reuse, reparenting, missed exits, recycled thread IDs |
| Service | Client, request interval, daemon, worker pool, responsible app evidence | One daemon serving multiple clients |
| Surface | Display, desktop if available, owner, window ID + generation, visible regions | ID reuse, mirrored displays, occlusion, overlays |
| Browser object | Local profile alias, window, tab, document generation, frame, worker and renderer lifetimes | Tab move, navigation, split renderer, worker outliving tab |
| Agent work | Host, session, task, parent span, attempt, delegated child, tool call, spawned job | Shared process, parallel turns, retries, detached work, remote execution |

Never use PID, executable name, foreground app or timestamp proximity alone as proof of ownership. Missing birth time means provisional identity. Break the counter series on ambiguity. Never backfill a vanished process as idle.

## Codex and Claude instrumentation

Start with the same neutral event contract for both. Independently test each desktop, editor and CLI integration. Record the actual capability matrix per build. Do not assume that a subagent has a PID, that a host emits lifecycle events or that a local client executes inference locally.

1. OS-only mode observes host instances, process lifetimes and resource deltas. Classify UI, renderer, language server, shell, compiler, test runner, local inference, transport and unknown where evidence permits. Report host totals when agent identity is unavailable.
2. Optional cooperative mode accepts documented local lifecycle events from an explicitly enabled adapter. Map session, task, parent, agent, turn, tool and attempt identifiers to random local aliases before writing. Accept only allowlisted event kinds and numeric counters. Reject unknown fields. Do not scrape conversations or parse private databases.
3. For controlled benchmarks, a launcher can assign a trace ID to a specific local job and record its child PID and start time. Propagate context only to participating tools. Distinguish direct execution, descendants, pooled workers and work continuing after a span closes. A launch link establishes provenance, not exclusive energy ownership.
4. Separate queued, active local work, waiting for a remote response, streaming/rendering, approval waits, retry, cancelled and completed intervals when observable. Concurrent spans may overlap. Compute wall time by interval union, CPU work by counter delta and task latency along the dependency path. Keep unobservable states unknown.
5. Evaluate local client, tools and any verified local model separately. Never infer server energy from token counts, remote duration or the Mac's power. Optional numerical usage counts can normalize client overhead when provided without content. Keep network activity measured during waits separate from inference.
6. Preserve failed attempts and cancellation tails. Measure until the process exits or returns to a matched baseline, with a declared timeout. Count timeout as censored. Distinguish one-time setup, cache hits, duplicated work and reusable build products.

Proposed event fixture with invented IDs, not a vendor payload

```json
{"v":1,"boot":"b1","mono_ns":9000000000,"source":"fixture","event":"tool_start","session":"s1","task":"t1","agent":"a2","parent_span":"p1","span":"p2","attempt":1,"job":"j4","pid":412,"process_start_ns":8900000000}
```

**Worked example.** Two agents overlap for 20 seconds. A launches a uniquely traced test process. B waits on a remote response. Both share a renderer and a daemon. Assign the test process counters to A. Keep the renderer and daemon shared unless finer evidence exists. A concurrent increase in pack power cannot be assigned wholesale to A. If only the host is visible, show one host interval with unknown child count. Test all three evidence levels using the same workload.

## Chrome and other browsers

- Collect window creation, focus, stacking, display intersection, geometry, active space when available, minimize, full screen, picture-in-picture and close events. Calculate visible fraction of the window and share of the display separately. Track focus duration, visible seconds and visible pixel-seconds. Give occlusion estimates quality flags for transparency, animations, virtual desktops and missing windows.
- An optional local browser adapter may supply opaque window and tab IDs, active tab changes, navigation generations, pinned, discarded, frozen, audible and media state where exposed. Exclude private browsing from adapter collection. If OS totals include private activity, retain only the inseparable aggregate. Never collect URLs, page titles, DOM, screenshots, browsing history or site labels.
- Match browser windows to native windows using explicit identity where available. Otherwise test geometry, focus and lifecycle agreement. Preserve ambiguous candidates when two windows coincide. Moving a tab changes its parent edge. Navigation starts a new document generation even when the tab survives.
- Test renderer reuse, multiple frames, background workers, extension processes, GPU, video decode, audio, networking and browser-wide services independently. Require evidence to map frames to processes. A tab can have multiple candidate processes and a process can serve multiple tabs. Keep unresolved costs in the browser pool.
- Benchmark two identical windows, different visible ratios, moving playback between windows, hidden audio, static versus scrolling, background refresh, extension on/off, tab discard and restore. Compare OS-only and adapter-assisted results with scripted labels. Test the adapter's own overhead.

## Other application families

| Workload | Detail worth separating | Confounder |
| --- | --- | --- |
| VS Code or another editor | Window, extension host, language server, indexing, integrated terminal, build and test jobs | One server shared across windows |
| Terminal and notebooks | Shell, pipeline stage, kernel, cell interval with consent, child worker, output rendering | Persistent kernel and asynchronous jobs |
| Containers and VMs | Host virtualization process, guest workload ID from an optional guest adapter, file sharing | Counting guest counters again on top of host consumption |
| Local AI | Model loading, prompt processing, generation, memory residency, idle loaded state | Unified memory, cache warmth, concurrent GPU use |
| Meetings and media | Capture, encode, decode, audio, screen sharing, display composition | Remote quality adaptation and device changes |
| Sync and system services | File watcher, backup, indexing, notifications, wake assertions and deferred activity | Delayed work from several clients |
| External devices | Display link, hub, storage, audio path, bus power and charger state | Laptop draw versus independently powered peripherals |

## Accounting rules

Maintain separate ledgers for physical measurements, resource counters, estimated allocations and counterfactual changes. Use the same underlying interval for every view. A task and a process are alternative ways to group the same work.

- Partition time at ownership changes. For counters straddling a boundary, preserve the original interval and mark any proportional split as estimated. Keep direct resource ownership separate from estimated watts.
- Evidence classes are observed, explicitly linked, inferred, shared and unknown. Calibrate inferred links against labeled runs before showing numerical confidence. Report identity coverage separately from power error.
- At each level allocate exclusive contributions once. Sum fractional assignments for each resource to at most one. Carry the remainder as shared or unknown. Inclusive parent totals already contain descendants. Do not add parent and child totals.
- Reconcile measured Wh = baseline + allocated modeled Wh + shared modeled Wh + signed residual. Preserve negative residuals as model overprediction. Example with 10 Wh measured, 3 baseline, 4 assigned and 2 shared leaves 1 unexplained. A 1 Wh child already inside the 4 does not increase the total.
- Compare incremental cost against matched runs with and without the intervention. Shared allocation, marginal savings and observed energy answer different questions. Never distribute all unexplained energy to foreground work.
- Report link precision and recall, energy-weighted unresolved share, missed short jobs, timing skew, duplicate assignments and reconciliation error. Test fabricated bad links, missing events, reordered events, reused IDs, orphan jobs, shared workers and permission loss. Fail closed to coarser attribution when evidence disappears.
