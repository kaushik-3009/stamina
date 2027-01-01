import CoreAudio
import AppKit
import IOKit
import CoreGraphics
import Darwin
import Foundation

typealias ListPIDs = @convention(c) (UInt32, UInt32, UnsafeMutableRawPointer?, Int32) -> Int32
typealias ReadUsage = @convention(c) (Int32, Int32, UnsafeMutableRawPointer?) -> Int32
typealias ReadName = @convention(c) (Int32, UnsafeMutableRawPointer?, UInt32) -> Int32

// Hold the handle for the lifetime of the process.
let libproc = dlopen("/usr/lib/libproc.dylib", RTLD_LAZY | RTLD_LOCAL)
let listPIDs: ListPIDs? = libproc.flatMap { dlsym($0, "proc_listpids") }
    .map { unsafeBitCast($0, to: ListPIDs.self) }
let readUsage: ReadUsage? = libproc.flatMap { dlsym($0, "proc_pid_rusage") }
    .map { unsafeBitCast($0, to: ReadUsage.self) }
let readName: ReadName? = libproc.flatMap { dlsym($0, "proc_name") }
    .map { unsafeBitCast($0, to: ReadName.self) }

typealias ReadInfo = @convention(c) (Int32, Int32, UInt64, UnsafeMutableRawPointer?, Int32) -> Int32
let readInfo: ReadInfo? = libproc.flatMap { dlsym($0, "proc_pidinfo") }
    .map { unsafeBitCast($0, to: ReadInfo.self) }

// SMC sensor identities vary even within one chip generation. Only apply
// the base M2 mapping (https://github.com/exelban/stats/issues/1012).
func isBaseM2() -> Bool {
    var brand = [CChar](repeating: 0, count: 128)
    var length = brand.count
    guard sysctlbyname("machdep.cpu.brand_string", &brand, &length, nil, 0) == 0 else { return false }
    return brand.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) } == Array("Apple M2".utf8)
}

func readSensors(_ temperatures: inout [String: Any]) -> [String: Any] {
    let mapped = isBaseM2()
    temperatures["status"] = mapped ? "unavailable" : "unmapped"
    let cpuKeys = mapped ? ["Tp05", "Tp0D", "Tp0j", "Tp0r", "Tp01", "Tp09", "Tp0f", "Tp0n"] : []
    let gpuKeys = mapped ? ["Tg0f", "Tg0n"] : []
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { return [:] }
    defer { IOObjectRelease(service) }
    var conn: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return [:] }
    defer { IOServiceClose(conn) }
    var values = [String: Any]()
    let batteryKeys = ["AC-W", "CHIE", "TB0T", "TB1T", "TB2T", "BC1V", "BC2V", "BC3V"]
    var cpu = [String: Float](), gpu = [String: Float]()
    for key in batteryKeys + cpuKeys + gpuKeys {
        let code = key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        var bits: UInt32 = 0, type: UInt32 = 0
        let size = sensorRead(conn, code, &bits, &type)
        guard size > 0 else { continue }
        if key == "AC-W" { values["cablePresent"] = (bits & 255) != 255 }
        else if key == "CHIE" { values["adapterControl"] = bits & 255 }
        else if key.hasPrefix("BC"), size == 2, (2000...5000).contains(bits) { values[key] = bits }
        else if key.hasPrefix("T") {
            let temp: Float
            switch (size, type) {
            case (4, 0x666c7420): temp = Float(bitPattern: bits)
            case (2, 0x73703738): temp = Float(Int16(bitPattern: UInt16(bits).byteSwapped)) / 256
            default: continue
            }
            guard temp.isFinite && temp > 0 && temp < 130 else { continue }
            if cpuKeys.contains(key) { cpu[key] = temp }
            else if gpuKeys.contains(key) { gpu[key] = temp }
            else if temp < 100 { values[key] = temp }
        }
    }
    if mapped {
        temperatures["mapping"] = "base-m2-v1"
        for (label, readings) in [("cpu", cpu), ("gpu", gpu)] {
            guard let peak = readings.values.max() else { continue }
            temperatures[label] = ["sensorsC": readings, "maxC": peak,
                                   "meanC": readings.values.reduce(0, +) / Float(readings.count)] as [String: Any]
        }
        if !cpu.isEmpty || !gpu.isEmpty {
            temperatures["status"] = cpu.count == cpuKeys.count && gpu.count == gpuKeys.count ? "ok" : "partial"
        }
    }
    return values
}

private typealias ReadBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private let brightnessFn: ReadBrightness? = {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
          let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
    return unsafeBitCast(symbol, to: ReadBrightness.self)
}()

func memoryState() -> [String: Any] {
    var data: [String: Any] = ["physicalBytes": ProcessInfo.processInfo.physicalMemory]
    var swap = xsw_usage()
    var size = MemoryLayout.size(ofValue: swap)
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
        data["swapTotalBytes"] = swap.xsu_total
        data["swapUsedBytes"] = swap.xsu_used
        data["swapFreeBytes"] = swap.xsu_avail
    }
    var level: Int32 = 0
    size = MemoryLayout.size(ofValue: level)
    if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
        data["pressureLevel"] = level
    }
    return data
}

func gpuState() -> [[String: Any]]? {
    func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    var services: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(services) }
    var devices = [[String: Any]]()
    while true {
        let device = IOIteratorNext(services)
        guard device != 0 else { break }
        defer { IOObjectRelease(device) }
        var stats = [String: Any]()
        if let raw = property(device, "PerformanceStatistics") as? [String: Any] {
            for key in ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %",
                        "Alloc system memory", "In use system memory"] {
                stats[key] = raw[key] as? NSNumber
            }
        }
        var children: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(device, kIOServicePlane, &children) == KERN_SUCCESS {
            defer { IOObjectRelease(children) }
            var times = [String: UInt64]()
            while true {
                let client = IOIteratorNext(children)
                guard client != 0 else { break }
                defer { IOObjectRelease(client) }
                guard let owner = property(client, "IOUserClientCreator") as? String, owner.hasPrefix("pid "),
                      let pid = Int32(owner.dropFirst(4).prefix { $0.isNumber }), pid > 0,
                      let usage = property(client, "AppUsage") as? [[String: Any]] else { continue }
                for item in usage {
                    if let ns = item["accumulatedGPUTime"] as? NSNumber {
                        times[String(pid), default: 0] &+= ns.uint64Value
                    }
                }
            }
            stats["clientTimeNs"] = times
        }
        devices.append(stats)
    }
    return devices
}

func environment() -> [String: Any] {
    let system = ProcessInfo.processInfo
    var data: [String: Any] = ["thermalState": system.thermalState.rawValue,
                               "lowPowerMode": system.isLowPowerModeEnabled,
                               "uptimeSeconds": system.systemUptime]
    if let anyEvent = CGEventType(rawValue: UInt32.max) {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        if idle.isFinite && idle >= 0 { data["idleSeconds"] = idle }
    }
    data["displays"] = NSScreen.screens.map { screen -> [String: Any] in
        let frame = screen.frame
        var d: [String: Any] = ["width": frame.width, "height": frame.height,
                                "scale": screen.backingScaleFactor, "maxHz": screen.maximumFramesPerSecond]
        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 {
            let bounds = CGDisplayBounds(id)
            d["x"] = bounds.minX
            d["y"] = bounds.minY
            d["internal"] = CGDisplayIsBuiltin(id) != 0
            var brightness: Float = 0
            if CGDisplayIsBuiltin(id) != 0, brightnessFn?(id, &brightness) == 0,
               (0...1).contains(brightness) { d["brightness"] = brightness }
            d["asleep"] = CGDisplayIsAsleep(id) != 0
        }
        return d
    }
    return data
}

func sampleBattery(_ sensors: [String: Any]) -> [String: Any]? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    var properties: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
          let raw = properties?.takeRetainedValue() as? [String: Any] else { return nil }
    var result = [String: Any]()
    for key in ["Voltage", "Amperage", "InstantAmperage", "CurrentCapacity", "MaxCapacity",
                "AppleRawCurrentCapacity", "AppleRawMaxCapacity", "DesignCapacity", "CycleCount",
                "Temperature", "ExternalConnected", "IsCharging", "FullyCharged", "ExternalChargeCapable"] {
        result[key] = raw[key] as? NSNumber
    }
    if let gauge = raw["BatteryData"] as? [String: Any] {
        for key in ["DesignCapacity", "RemainingCapacity", "FullChargeCapacity",
                    "NominalChargeCapacity", "Temperature", "CycleCount", "Voltage"] where result[key] == nil {
            result[key] = gauge[key] as? NSNumber
        }
    }
    if let telemetry = raw["PowerTelemetryData"] as? [String: Any] {
        for key in ["SystemPowerIn", "SystemLoad", "BatteryPower"] {
            result[key] = telemetry[key] as? NSNumber
        }
    }
    result["AdapterWatts"] = (raw["AdapterDetails"] as? [String: Any])?["Watts"] as? NSNumber
    result.merge(sensors) { current, _ in current }
    return result
}

func sampleProcesses(light: Bool) -> [[String: Any]]? {
    guard let listPIDs else { return nil }
    let allPIDs: UInt32 = 1 // PROC_ALL_PIDS
    let bytes = listPIDs(allPIDs, 0, nil, 0)
    guard bytes > 0 else { return nil }
    let stride = MemoryLayout<Int32>.stride
    var pids = [Int32](repeating: 0, count: Int(bytes) / stride + 256)
    let written = pids.withUnsafeMutableBytes {
        listPIDs(allPIDs, 0, $0.baseAddress, Int32($0.count))
    }
    guard written > 0 else { return nil }
    let runningApps = NSWorkspace.shared.runningApplications
    let apps = Dictionary(runningApps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    return Set(pids.prefix(Int(written) / stride)).filter { $0 > 0 && $0 != getpid() }.sorted().map { pid in
        var row: [String: Any] = ["pid": pid]
        if let app = apps[pid], let bundleID = app.bundleIdentifier { row["bundleId"] = bundleID }
        if let readName {
            var name = [CChar](repeating: 0, count: 256)
            let result = name.withUnsafeMutableBytes {
                readName(pid, $0.baseAddress, UInt32($0.count))
            }
            if result > 0, let value = name.withUnsafeBufferPointer({ buffer in
                buffer.baseAddress.flatMap { String(validatingUTF8: $0) }
            }) {
                row["name"] = value
            }
        }
        if let readInfo {
            var info = proc_bsdshortinfo()
            let bytes = withUnsafeMutableBytes(of: &info) {
                readInfo(pid, 13, 0, $0.baseAddress, Int32($0.count)) // PROC_PIDT_SHORTBSDINFO
            }
            if bytes == MemoryLayout<proc_bsdshortinfo>.size && info.pbsi_pid == pid {
                row["ppid"] = info.pbsi_ppid
            }
        }
        if let readUsage {
            var usage = rusage_info_v4()
            let result = withUnsafeMutableBytes(of: &usage) { readUsage(pid, 4, $0.baseAddress) }
            if result == 0 {
                row["startTicks"] = String(usage.ri_proc_start_abstime)
                row["cycles"] = String(usage.ri_cycles)
                // libproc returns one fixed-size record for identity and cycle counters.
                if light { return row }
                row["userNs"] = String(usage.ri_user_time)
                row["systemNs"] = String(usage.ri_system_time)
                row["idleWakeups"] = String(usage.ri_pkg_idle_wkups)
                row["interruptWakeups"] = String(usage.ri_interrupt_wkups)
                row["footprintBytes"] = String(usage.ri_phys_footprint)
                row["diskReadBytes"] = String(usage.ri_diskio_bytesread)
                row["diskWriteBytes"] = String(usage.ri_diskio_byteswritten)
                row["pageIns"] = String(usage.ri_pageins)
                row["instructions"] = String(usage.ri_instructions)
                row["residentBytes"] = String(usage.ri_resident_size)
            }
        }
        return row
    }
}

func sampleWindows() -> [[String: Any]]? {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
    return windows.compactMap { window in
        guard let pid = window[kCGWindowOwnerPID as String] as? NSNumber,
              let id = window[kCGWindowNumber as String] as? NSNumber,
              let layer = window[kCGWindowLayer as String] as? NSNumber,
              layer.intValue == 0,
              let bounds = window[kCGWindowBounds as String] as? [String: NSNumber],
              let x = bounds["X"], let y = bounds["Y"],
              let width = bounds["Width"], let height = bounds["Height"] else { return nil }
        return ["pid": pid, "id": id, "x": x, "y": y, "width": width, "height": height]
    }
}

private let systemAudio = AudioObjectID(kAudioObjectSystemObject)
private let outputScope = kAudioObjectPropertyScopeOutput

// All queried properties are 32-bit words, arrays of object IDs or Float32 bit patterns.
private func words(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                   _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32]? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
          size % 4 == 0, size <= 65536 else { return nil }
    if size == 0 { return [] }
    var data = [UInt32](repeating: 0, count: Int(size / 4))
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &data) == noErr,
          size == data.count * 4 else { return nil }
    return data
}

func sampleAudio() -> [String: Any] {
    let preferred = words(systemAudio, kAudioHardwarePropertyDefaultOutputDevice)?.first
    guard let devices = words(systemAudio, kAudioHardwarePropertyDevices) else { return [:] }
    var outputs = [[String: Any]]()
    var active = [UInt32: [UInt32]]()
    var complete = false
    if #available(macOS 14.2, *), let clients = words(systemAudio, kAudioHardwarePropertyProcessObjectList) {
        complete = true
        for client in clients {
            guard let running = words(client, kAudioProcessPropertyIsRunningOutput)?.first else {
                complete = false
                continue
            }
            if running == 0 { continue }
            guard let pid = words(client, kAudioProcessPropertyPID)?.first, pid > 0,
                  let routes = words(client, kAudioProcessPropertyDevices, outputScope), !routes.isEmpty else {
                complete = false
                continue
            }
            for route in routes { active[route, default: []].append(pid) }
        }
    }
    for device in devices {
        guard let streams = words(device, kAudioDevicePropertyStreams, outputScope), !streams.isEmpty else { continue }
        let terminals = streams.compactMap { words($0, kAudioStreamPropertyTerminalType)?.first }
        let transport = words(device, kAudioDevicePropertyTransportType)?.first
        // Some Apple silicon devices report a generic terminal and an "ispk" source.
        let source = words(device, kAudioDevicePropertyDataSource, outputScope)?.first
        let route: String
        if source == 0x6864706e || terminals.contains(kAudioStreamTerminalTypeHeadphones) { route = "headphones" }
        else if transport == kAudioDeviceTransportTypeBuiltIn {
            route = (source == 0x6973706b || terminals.contains(kAudioStreamTerminalTypeSpeaker)) ? "builtInSpeakers" : "builtInUnknown"
        } else if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            route = "bluetooth"
        } else { route = "other" }
        var entry: [String: Any] = ["route": route, "outputPids": active[device] ?? []]
        entry["default"] = preferred.map { $0 == device }
        entry["muted"] = words(device, kAudioDevicePropertyMute, outputScope)?.first.map { $0 != 0 }
        if let bits = words(device, kAudioDevicePropertyVolumeScalar, outputScope)?.first {
            let volume = Float(bitPattern: bits)
            if (0...1).contains(volume) { entry["volume"] = volume }
        }
        outputs.append(entry)
    }
    return ["outputs": outputs, "processCoverage": complete]
}

while let command = readLine() {
    if command == "quit" { break }
    let output: [String: Any]
    if command == "sample" || command == "light" {
        var temperatures = [String: Any]()
        let sensors = readSensors(&temperatures)
        let focusPID: Int32? = NSWorkspace.shared.frontmostApplication?.processIdentifier
        output = [
            "timestampMs": Int64(Date().timeIntervalSince1970 * 1000),
            "environment": environment(),
            "memory": memoryState(),
            "gpu": gpuState().map { $0 as Any } ?? NSNull(),
            "audio": sampleAudio(),
            "temperatures": temperatures,
            "battery": sampleBattery(sensors).map { $0 as Any } ?? NSNull(),
            "focusPid": focusPID.map { $0 as Any } ?? NSNull(),
            "processes": sampleProcesses(light: command == "light").map { $0 as Any } ?? NSNull(),
            "windows": sampleWindows().map { $0 as Any } ?? NSNull()
        ]
    } else {
        output = ["error": "unknown command"]
    }
    if let data = try? JSONSerialization.data(withJSONObject: output),
       let line = String(data: data, encoding: .utf8) {
        print(line)
    } else {
        print("{\"error\":\"serialization failed\"}")
    }
    fflush(stdout)
}
