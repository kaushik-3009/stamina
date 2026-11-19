// Root-only hardware write tests. Each one saves the original SMC value,
// arms a signal handler that restores it on Ctrl-C / kill, and restores it
// on the normal exit path.

import BatteryCore
import Foundation

/// CHIE value that cuts power from the adapter (what batt / Battery Toolkit use).
let chieAdapterOff: UInt8 = 0x08

/// ACLC values for the MagSafe LED.
let ledModes: [(UInt8, String)] = [
    (0x01, "off"),
    (0x04, "orange"),
    (0x03, "green"),
    (0x00, "system control"),
]

func requireRoot() {
    guard geteuid() == 0 else { fail("this test writes to the SMC and must run with sudo") }
}

struct LivePower {
    var systemW: Double?
    var adapterW: Double?
    var batteryMA: Double?

    init(_ smc: SMC) {
        systemW = smc.readIfPresent("PSTR")?.number
        adapterW = smc.readIfPresent("PDTR")?.number
        batteryMA = smc.readIfPresent("B0AC")?.number
    }
}

func testAdapter(seconds: Int) {
    requireRoot()
    guard let smc = openSMC() else { fail("SMC unavailable") }
    guard let original = smc.readIfPresent("CHIE") else { fail("CHIE not present on this Mac") }
    let snap = takeSnapshot(smc: smc)
    guard snap.externalConnected else { fail("plug in the charger first") }

    print("CHIE original = \(original.hex). Cutting adapter power for \(seconds) s (Ctrl-C restores).")
    // Plug-detection candidates: which still say "plugged in" while CHIE cuts the adapter?
    let plugKeys: [SMCKey] = ["AC-W", "AC-I", "AC-N", "AC-S", "ACAP", "AC-C", "AC-M"]
    print("sec  CHIE  system W  adapter W  battery mA  ExtConn Raw AdW  " + plugKeys.map { "\($0)" }.joined(separator: " "))

    func row(_ label: String) {
        let p = LivePower(smc)
        let chie = smc.readIfPresent("CHIE")?.hex ?? "??"
        let raw = (try? BatteryReader().rawProperties()) ?? [:]
        let ext = (raw["ExternalConnected"] as? Bool).map { $0 ? "Y" : "n" } ?? "?"
        let rawExt = (raw["AppleRawExternalConnected"] as? Bool).map { $0 ? "Y" : "n" } ?? "?"
        let adw = ((raw["AdapterDetails"] as? [String: Any])?["Watts"] as? Int).map(String.init) ?? "-"
        let keys = plugKeys.map { smc.readIfPresent($0)?.hex ?? "--" }.joined(separator: " ")
        print("\(pad(label, 3))  \(pad(chie, 4))  \(pad(fmt(p.systemW, 2), 8))  "
            + "\(pad(fmt(p.adapterW, 2), 9))  \(pad(fmt(p.batteryMA, 0), 10))  "
            + "\(pad(ext, 7)) \(pad(rawExt, 3)) \(pad(adw, 3))  \(keys)")
    }

    row("pre")
    smc.armRestore(original)
    do {
        try smc.write("CHIE", bytes: [chieAdapterOff])
    } catch {
        SMC.restoreArmed()
        fail("write failed: \(error)")
    }

    var sawBatteryDrain = false
    for s in 1...max(1, seconds) {
        Thread.sleep(forTimeInterval: 1)
        row("\(s)")
        let p = LivePower(smc)
        if (p.batteryMA ?? 0) < -100 || (p.adapterW ?? 99) < 1 { sawBatteryDrain = true }
    }

    let restored = SMC.restoreArmed()
    Thread.sleep(forTimeInterval: 2)
    row("end")
    print(restored ? "CHIE restored to \(original.hex)." : "WARNING: restore failed — run: sudo btdiag restore adapter")
    print(sawBatteryDrain
        ? "RESULT: adapter cutoff WORKS — the Mac ran from the battery while plugged in."
        : "RESULT: no change seen — CHIE write accepted but adapter power did not drop.")
}

func testLED(secondsPerMode: Double = 6) {
    requireRoot()
    guard let smc = openSMC() else { fail("SMC unavailable") }
    guard let original = smc.readIfPresent("ACLC") else { fail("ACLC not present on this Mac") }
    print("ACLC original = \(original.hex). Watch the MagSafe connector LED (Ctrl-C restores).")
    print("Each colour holds for \(Int(secondsPerMode)) s. Starting in 3 s…")
    Thread.sleep(forTimeInterval: 3)
    smc.armRestore(original)

    for (value, name) in ledModes {
        do {
            try smc.write("ACLC", bytes: [value])
            print("\n>>> NOW: \(name.uppercased())  (wrote \(String(format: "%02x", value)))")
            Thread.sleep(forTimeInterval: 1)
            print("    reads back \(smc.readIfPresent("ACLC")?.hex ?? "??") after 1 s")
        } catch {
            print("  set \(String(format: "%02x", value)) (\(name)) failed: \(error)")
        }
        Thread.sleep(forTimeInterval: secondsPerMode - 1)
    }
    print("")

    print(SMC.restoreArmed() ? "ACLC restored to \(original.hex)." : "WARNING: restore failed — run: sudo btdiag restore led")
}

/// Manual recovery if a test was killed with SIGKILL (which can't be caught).
func restoreDefaults(_ what: String?) {
    requireRoot()
    guard let smc = openSMC() else { fail("SMC unavailable") }
    do {
        switch what {
        case "adapter": try smc.write("CHIE", bytes: [0x00]); print("CHIE = 00 (adapter enabled)")
        case "led": try smc.write("ACLC", bytes: [0x00]); print("ACLC = 00 (system control)")
        default: usage()
        }
    } catch { fail("\(error)") }
}
