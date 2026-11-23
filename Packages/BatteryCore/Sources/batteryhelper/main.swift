// Privileged helper (root, launchd daemon). Enforces the charge limit with the
// SMC and serves a narrow XPC API to the signed app.

import BatteryCore
import ChargeControl
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

guard geteuid() == 0 else {
    log("must run as root (launchd daemon)")
    exit(1)
}

// MARK: - XPC

final class Service: NSObject, HelperXPC, @unchecked Sendable {
    let controller: Controller
    init(controller: Controller) { self.controller = controller }

    func status(withReply reply: @escaping @Sendable (Data) -> Void) {
        DispatchQueue.main.async {
            let s = MainActor.assumeIsolated { self.controller.status }
            reply((try? JSONEncoder().encode(s)) ?? Data())
        }
    }

    func apply(config: Data, withReply reply: @escaping @Sendable (String?) -> Void) {
        guard let c = try? JSONDecoder().decode(ChargeConfig.self, from: config) else {
            reply("invalid config")
            return
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.controller.apply(c) }
            reply(nil)
        }
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let service: Service
    init(service: Service) { self.service = service }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        // The kernel checks the client's code signature on every message.
        c.setCodeSigningRequirement(HelperConstants.clientRequirement)
        c.exportedInterface = HelperConstants.interface()
        c.exportedObject = service
        c.resume()
        return true
    }
}

// MARK: - Notifications (C callbacks reach the controller through a global)

nonisolated(unsafe) var sharedController: Controller!
nonisolated(unsafe) var rootPort: io_connect_t = 0

func installPowerSourceNotification() {
    let cb: IOPowerSourceCallbackType = { _ in
        MainActor.assumeIsolated { sharedController.powerSourceChanged() }
    }
    if let src = IOPSNotificationCreateRunLoopSource(cb, nil)?.takeRetainedValue() {
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
    }
}

// iokit_common_msg(x) = 0xE0000000 | x — C macros, not imported into Swift.
let msgCanSystemSleep: UInt32 = 0xE000_0270
let msgSystemWillSleep: UInt32 = 0xE000_0280
let msgSystemHasPoweredOn: UInt32 = 0xE000_0300

func installSleepNotification() {
    var notifier: io_object_t = 0
    var port: IONotificationPortRef?
    let cb: IOServiceInterestCallback = { _, _, type, arg in
        let msg = UInt32(bitPattern: Int32(truncatingIfNeeded: Int(type)))
        let token = Int(bitPattern: arg)
        MainActor.assumeIsolated {
            switch msg {
            case msgCanSystemSleep:
                IOAllowPowerChange(rootPort, token)
            case msgSystemWillSleep:
                sharedController.willSleep()
                IOAllowPowerChange(rootPort, token)
            case msgSystemHasPoweredOn:
                sharedController.didWake()
            default:
                break
            }
        }
    }
    rootPort = IORegisterForSystemPower(nil, &port, cb, &notifier)
    if rootPort != 0, let port {
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
    } else {
        log("warning: could not register for sleep notifications")
    }
}

// MARK: - Signals: restore defaults on every exit path launchd uses

func installSignalHandlers() {
    for sig in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler {
            MainActor.assumeIsolated { sharedController.restoreDefaults() }
            exit(0)
        }
        src.resume()
        signalSources.append(src)
    }
}
nonisolated(unsafe) var signalSources: [DispatchSourceSignal] = []

// MARK: - Updates: when the app update replaces this binary, exit so launchd
// starts the new one (KeepAlive). Charging goes back to macOS for that second.

func executableStamp() -> [Int]? {
    var st = stat()
    guard let path = Bundle.main.executablePath, stat(path, &st) == 0 else { return nil }
    return [Int(st.st_ino), Int(st.st_size), Int(st.st_mtimespec.tv_sec)]
}

nonisolated(unsafe) var updateTimer: DispatchSourceTimer?

func watchForUpdates() {
    let start = executableStamp()
    let t = DispatchSource.makeTimerSource(queue: .main)
    t.schedule(deadline: .now() + 30, repeating: 30)
    t.setEventHandler {
        let now = executableStamp()
        // Missing mid-replace: wait for the next tick rather than exit into nothing.
        guard let now, now != start else { return }
        log("binary replaced, restarting into the new version")
        MainActor.assumeIsolated { sharedController.restoreDefaults() }
        exit(0)
    }
    t.resume()
    updateTimer = t
}

// MARK: - Start

MainActor.assumeIsolated {
    do {
        sharedController = try Controller()
    } catch {
        log("SMC unavailable: \(error)")
        exit(1)
    }
    log("batteryhelper \(HelperConstants.version) starting")
    installSignalHandlers()
    installPowerSourceNotification()
    installSleepNotification()
    watchForUpdates()
    sharedController.evaluate()
}

let delegate = ListenerDelegate(service: Service(controller: MainActor.assumeIsolated { sharedController }))
let listener = NSXPCListener(machServiceName: HelperConstants.machService)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
