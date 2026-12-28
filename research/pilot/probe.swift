import AppKit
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

func sampleProcesses() -> [[String: Any]]? {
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
        if let readUsage {
            var usage = rusage_info_v0()
            let result = withUnsafeMutableBytes(of: &usage) { readUsage(pid, 0, $0.baseAddress) }
            if result == 0 {
                row["startTicks"] = String(usage.ri_proc_start_abstime)
                row["userNs"] = String(usage.ri_user_time)
                row["systemNs"] = String(usage.ri_system_time)
                row["idleWakeups"] = String(usage.ri_pkg_idle_wkups)
                row["interruptWakeups"] = String(usage.ri_interrupt_wkups)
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

while let command = readLine() {
    if command == "quit" { break }
    let output: [String: Any]
    if command == "sample" {
        let focusPID: Int32? = NSWorkspace.shared.frontmostApplication?.processIdentifier
        output = [
            "timestampMs": Int64(Date().timeIntervalSince1970 * 1000),
            "focusPid": focusPID.map { $0 as Any } ?? NSNull(),
            "processes": sampleProcesses().map { $0 as Any } ?? NSNull(),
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
