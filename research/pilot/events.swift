// Standalone callback stream. The owner holds stdin open and reads one JSON object per line.
import AppKit
import ApplicationServices
import Foundation

private func emit(_ kind: String, pid: pid_t = 0, window: AXUIElement? = nil,
                  trusted: Bool? = nil) {
    var event: [String: Any] = ["kind": kind, "pid": pid, "ts": Date().timeIntervalSince1970]
    if let trusted { event["axTrusted"] = trusted }
    if let window {
        var position: CFTypeRef?
        var size: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
           AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
           let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
           CFGetTypeID(size) == AXValueGetTypeID() {
            var point = CGPoint.zero
            var dimensions = CGSize.zero
            if AXValueGetValue(position as! AXValue, .cgPoint, &point),
               AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
               [point.x, point.y, dimensions.width, dimensions.height].allSatisfy({ $0.isFinite }) {
                event["x"] = point.x
                event["y"] = point.y
                event["width"] = dimensions.width
                event["height"] = dimensions.height
            }
        }
    }
    guard var line = try? JSONSerialization.data(withJSONObject: event) else { return }
    line.append(10)
    FileHandle.standardOutput.write(line)
}

private let notifications = [
    kAXWindowCreatedNotification: "windowCreated",
    kAXUIElementDestroyedNotification: "windowClosed",
    kAXWindowMovedNotification: "windowMoved",
    kAXWindowResizedNotification: "windowResized",
    kAXFocusedWindowChangedNotification: "windowFocused",
    kAXWindowMiniaturizedNotification: "windowMinimized",
    kAXWindowDeminiaturizedNotification: "windowRestored"
]

private func observeWindow(_ observer: AXObserver, _ window: AXUIElement, _ context: UnsafeMutableRawPointer?) {
    for name in [kAXUIElementDestroyedNotification, kAXWindowMovedNotification,
                 kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
                 kAXWindowDeminiaturizedNotification] {
        AXObserverAddNotification(observer, window, name as CFString, context)
    }
}

private func windowChanged(_ observer: AXObserver, _ element: AXUIElement,
                           _ name: CFString, _ context: UnsafeMutableRawPointer?) {
    guard let kind = notifications[name as String], let context else { return }
    let pid = pid_t(Int(bitPattern: context))
    if kind == "windowCreated" { observeWindow(observer, element, context) }
    emit(kind, pid: pid, window: kind == "windowClosed" ? nil : element)
}

private final class Listener {
    let workspace = NSWorkspace.shared
    // This query never opens a permission prompt.
    let trusted = AXIsProcessTrusted()
    var observers: [pid_t: AXObserver] = [:]
    var tokens: [NSObjectProtocol] = []

    func attach(_ pid: pid_t) {
        guard trusted, pid > 0, pid != getpid(), observers[pid] == nil else { return }
        var observer: AXObserver?
        guard AXObserverCreate(pid, windowChanged, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let context = UnsafeMutableRawPointer(bitPattern: Int(pid))
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
        for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
            AXObserverAddNotification(observer, app, name as CFString, context)
        }
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement] {
            for window in windows { observeWindow(observer, window, context) }
        }
    }

    func start() {
        let center = workspace.notificationCenter
        let appEvents: [(Notification.Name, String)] = [
            (NSWorkspace.didLaunchApplicationNotification, "launch"),
            (NSWorkspace.didTerminateApplicationNotification, "terminate"),
            (NSWorkspace.didActivateApplicationNotification, "activate"),
            (NSWorkspace.didDeactivateApplicationNotification, "deactivate")
        ]
        for (name, kind) in appEvents {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                guard pid > 0 else { return }
                emit(kind, pid: pid)
                if kind == "terminate", let observer = self?.observers.removeValue(forKey: pid) {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
                } else if kind == "launch" || kind == "activate" {
                    self?.attach(pid)
                }
            })
        }
        for (name, kind) in [(NSWorkspace.willSleepNotification, "sleep"),
                             (NSWorkspace.didWakeNotification, "wake")] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in emit(kind) })
        }
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            guard !flags.contains(.beginConfigurationFlag) else { return }
            DispatchQueue.main.async { emit("display") }
        }, nil)
        for app in workspace.runningApplications where app.activationPolicy == .regular {
            attach(app.processIdentifier)
        }
        emit("ready", trusted: trusted)
    }
}

private let listener = Listener()
DispatchQueue.global(qos: .utility).async {
    while readLine() != nil {}
    exit(0)
}
listener.start()
CFRunLoopRun()
