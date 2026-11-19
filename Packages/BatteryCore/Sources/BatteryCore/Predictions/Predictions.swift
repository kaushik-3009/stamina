import Foundation

/// One hour of history, from hourly rollups or recent minute rows.
public struct HourSummary: Sendable, Equatable {
    public var start: Date
    public var minutes: Int              // minutes with data
    public var batteryMinutes: Int       // minutes unplugged
    public var dischargeWh: Double       // energy drawn from the battery while unplugged
    public init(start: Date, minutes: Int, batteryMinutes: Int, dischargeWh: Double) {
        self.start = start; self.minutes = minutes; self.batteryMinutes = batteryMinutes; self.dischargeWh = dischargeWh
    }
}

/// Typical behaviour per hour of the week (168 slots, local time, Monday 00:00 = 0).
public struct UsageProfile: Sendable, Equatable {
    public struct Slot: Sendable, Equatable {
        public var observedHours = 0          // how many weeks this slot has data
        public var unpluggedFraction = 0.0    // 0–1
        public var dischargeWatts: Double?    // average draw when unplugged
    }

    public var slots: [Slot]
    public var daysOfData: Double

    public static func slotIndex(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.weekday, .hour], from: date)
        let mondayBased = ((c.weekday ?? 1) + 5) % 7      // Mon=0 … Sun=6
        return mondayBased * 24 + (c.hour ?? 0)
    }

    public static func build(_ hours: [HourSummary], calendar: Calendar = .current) -> UsageProfile {
        var unpl = [Double](repeating: 0, count: 168)
        var wh = [Double](repeating: 0, count: 168)
        var batMin = [Double](repeating: 0, count: 168)
        var count = [Int](repeating: 0, count: 168)
        for h in hours where h.minutes >= 20 {
            let i = slotIndex(h.start, calendar: calendar)
            count[i] += 1
            unpl[i] += Double(h.batteryMinutes) / Double(h.minutes)
            wh[i] += h.dischargeWh
            batMin[i] += Double(h.batteryMinutes)
        }
        let slots = (0..<168).map { i -> Slot in
            guard count[i] > 0 else { return Slot() }
            return Slot(observedHours: count[i], unpluggedFraction: unpl[i] / Double(count[i]),
                        dischargeWatts: batMin[i] >= 10 ? wh[i] / (batMin[i] / 60) : nil)
        }
        let span = hours.isEmpty ? 0 : (hours.map(\.start).max()!.timeIntervalSince(hours.map(\.start).min()!) / 86_400 + 1 / 24)
        return UsageProfile(slots: slots, daysOfData: span)
    }

    /// Typical on-battery draw across all slots with data.
    public var overallDischargeWatts: Double? {
        let ws = slots.compactMap(\.dischargeWatts)
        return ws.isEmpty ? nil : ws.reduce(0, +) / Double(ws.count)
    }
}

// MARK: - Time remaining

public struct TimeEstimate: Sendable, Equatable {
    public var minutes: Int
    public var low: Int
    public var high: Int
    public var basis: String           // shown as a footnote
    public init(minutes: Int, low: Int, high: Int, basis: String) {
        self.minutes = minutes; self.low = low; self.high = high; self.basis = basis
    }
}

public enum Predictor {
    /// Energy left (Wh) from the gauge.
    static func remainingWh(_ b: BatterySnapshot) -> Double? {
        guard let mAh = b.remainingCapacity, b.voltage > 0 else { return nil }
        return Double(mAh) * Double(b.voltage) / 1_000_000
    }

    public static func fullWh(_ b: BatterySnapshot) -> Double? {
        guard let mAh = b.fullChargeCapacity ?? b.nominalChargeCapacity, b.voltage > 0 else { return nil }
        return Double(mAh) * Double(b.voltage) / 1_000_000
    }

    /// Time to empty. Blends the instant draw (jumpy), the last ~15 min
    /// (current task) and what this hour of the week usually costs (habit).
    /// When plugged in, answers "if you unplugged now".
    public static func timeToEmpty(battery b: BatterySnapshot, instantWatts: Double?, recentWatts: Double?,
                                   profile: UsageProfile?, now: Date = Date()) -> TimeEstimate? {
        guard let wh = remainingWh(b), wh > 0.5 else { return nil }
        var parts: [(w: Double, weight: Double, name: String)] = []
        if !b.externalConnected, let w = instantWatts, w > 0.3 { parts.append((w, 0.2, "now")) }
        if let w = recentWatts, w > 0.3 { parts.append((w, 0.5, "last 15 min")) }
        if let p = profile {
            let slot = p.slots[UsageProfile.slotIndex(now)]
            if let w = slot.dischargeWatts, slot.observedHours >= 2 { parts.append((w, 0.3, "your usual")) }
            else if let w = p.overallDischargeWatts, p.daysOfData >= 2 { parts.append((w, 0.2, "your average")) }
        }
        if parts.isEmpty, let w = instantWatts, w > 0.3 { parts.append((w, 1, "now")) }
        guard !parts.isEmpty else { return nil }

        let total = parts.reduce(0) { $0 + $1.weight }
        let blended = parts.reduce(0) { $0 + $1.w * $1.weight } / total
        let ws = parts.map(\.w)
        // Range: at least ±10%, wider when the signals disagree.
        let hiW = max(ws.max()!, blended * 1.1), loW = min(ws.min()!, blended * 0.9)
        func mins(_ w: Double) -> Int { Int((wh / w * 60).rounded()) }
        return TimeEstimate(minutes: mins(blended), low: mins(hiW), high: mins(loW),
                            basis: parts.map(\.name).joined(separator: " + "))
    }

    /// Time to reach `target`% while charging. Charging slows above ~80%.
    public static func timeToTarget(battery b: BatterySnapshot, target: Int) -> Int? {
        guard b.isCharging, b.batteryWatts > 0.5, let full = fullWh(b), b.percent < target else { return nil }
        let w = b.batteryWatts
        let fast = Double(max(0, min(target, 80) - b.percent)) / 100 * full
        let slow = Double(max(0, target - max(b.percent, 80))) / 100 * full
        let hours = fast / w + slow / (w * 0.45)
        return Int((hours * 60).rounded())
    }
}

// MARK: - Charging advice

public struct ChargingAdvice: Sendable, Equatable {
    public var title: String
    public var detail: String
    public var suggestedLimit: Int?
    public var neededPercent: Int?
    public init(title: String, detail: String, suggestedLimit: Int?, neededPercent: Int?) {
        self.title = title; self.detail = detail; self.suggestedLimit = suggestedLimit; self.neededPercent = neededPercent
    }
}

public enum ChargingAdvisor {
    /// Looks at the next 24 h of the usual week: the first stretch where you're
    /// typically unplugged, and how much battery it usually takes.
    public static func advise(profile: UsageProfile, battery b: BatterySnapshot?, limit: Int,
                              now: Date = Date(), calendar: Calendar = .current) -> ChargingAdvice {
        guard profile.daysOfData >= 3 else {
            let left = max(1, Int((3 - profile.daysOfData).rounded(.up)))
            return ChargingAdvice(title: "Learning your routine",
                                  detail: "Charging advice appears after about \(left) more day\(left == 1 ? "" : "s") of use.",
                                  suggestedLimit: nil, neededPercent: nil)
        }
        guard let b, let full = Predictor.fullWh(b), full > 1 else {
            return ChargingAdvice(title: "No battery data", detail: "", suggestedLimit: nil, neededPercent: nil)
        }

        // Find the first unplugged stretch in the next 24 h.
        var start: Date?, wh = 0.0, hours = 0
        for h in 0..<24 {
            let t = now.addingTimeInterval(Double(h) * 3600)
            let slot = profile.slots[UsageProfile.slotIndex(t, calendar: calendar)]
            let unplugged = slot.observedHours >= 1 && slot.unpluggedFraction >= 0.5
            if unplugged {
                if start == nil { start = t }
                wh += (slot.dischargeWatts ?? profile.overallDischargeWatts ?? 6) * slot.unpluggedFraction
                hours += 1
            } else if start != nil {
                break
            }
        }

        guard let s = start, hours > 0 else {
            return ChargingAdvice(title: "Mostly plugged in for the next day",
                                  detail: limit < 100 ? "Keeping the \(limit)% limit is ideal — the battery stays out of the stressful top range."
                                                      : "A charge limit of 80% would reduce wear while you're plugged in.",
                                  suggestedLimit: limit < 100 ? nil : 80, neededPercent: nil)
        }

        let needed = Int((wh / full * 100 + 10).rounded())          // +10% reserve
        let fmt = DateFormatter()
        fmt.dateFormat = calendar.isDate(s, inSameDayAs: now) ? "h a" : "EEE h a"
        let when = s.timeIntervalSince(now) < 1800 ? "now" : "from \(fmt.string(from: s))"
        let stretch = "Your usual \(hours) h unplugged \(when) takes about \(needed - 10)% (+10% spare)"

        if needed <= limit {
            return ChargingAdvice(title: "\(limit)% is plenty", detail: "\(stretch).", suggestedLimit: nil, neededPercent: needed)
        }
        let suggest = min(100, Int((Double(needed) / 5).rounded(.up)) * 5)
        return ChargingAdvice(title: "Charge to \(suggest)% before then",
                              detail: "\(stretch) — more than your \(limit)% limit. Raise it for this stretch, then go back.",
                              suggestedLimit: suggest, neededPercent: needed)
    }
}

// MARK: - Health forecast

public struct HealthPoint: Sendable, Equatable {
    public var day: Date
    public var health: Double        // 0–1
    public var cycles: Int
    public init(day: Date, health: Double, cycles: Int) { self.day = day; self.health = health; self.cycles = cycles }
}

public struct HealthForecast: Sendable, Equatable {
    public var health: Double
    public var cyclesTo80: Int?
    public var date80: Date?
    public var lossPerMonth: Double?   // fraction
    public var basis: String
    public init(health: Double, cyclesTo80: Int?, date80: Date?, lossPerMonth: Double?, basis: String) {
        self.health = health; self.cyclesTo80 = cyclesTo80; self.date80 = date80
        self.lossPerMonth = lossPerMonth; self.basis = basis
    }
}

public enum HealthForecaster {
    public static func forecast(history: [HealthPoint], current: BatterySnapshot, now: Date = Date()) -> HealthForecast? {
        guard let health = current.health else { return nil }
        let cycles = current.cycleCount

        // Cycles left: wear per cycle so far (Apple rates ~80% at 1000 cycles).
        let perCycle = cycles >= 50 ? max(0.00005, (1 - health) / Double(cycles)) : 0.2 / 1000
        let cyclesTo80 = health > 0.8 ? Int(((health - 0.8) / perCycle).rounded()) : 0

        // Calendar rate: cycles/day from history (needs ≥ 14 days), else trend unknown.
        let sorted = history.sorted { $0.day < $1.day }
        if let first = sorted.first, let last = sorted.last {
            let days = last.day.timeIntervalSince(first.day) / 86_400
            if days >= 14 {
                let cyclesPerDay = Double(last.cycles - first.cycles) / days
                // Health from the gauge is noisy; fit a line rather than end-to-end.
                let slope = regressionSlope(sorted.map { ($0.day.timeIntervalSince(first.day) / 86_400, $0.health) })
                let perDay = max(slope.map { -$0 } ?? 0, cyclesPerDay * perCycle)
                let date80 = health > 0.8 && perDay > 0 ? now.addingTimeInterval((health - 0.8) / perDay * 86_400) : nil
                return HealthForecast(health: health, cyclesTo80: cyclesTo80, date80: date80,
                                      lossPerMonth: perDay * 30, basis: "\(Int(days)) days of history")
            }
        }
        return HealthForecast(health: health, cyclesTo80: cyclesTo80, date80: nil, lossPerMonth: nil,
                              basis: "\(cycles) cycles so far")
    }

    static func regressionSlope(_ pts: [(Double, Double)]) -> Double? {
        guard pts.count >= 5 else { return nil }
        let n = Double(pts.count)
        let mx = pts.reduce(0) { $0 + $1.0 } / n, my = pts.reduce(0) { $0 + $1.1 } / n
        let num = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let den = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        return den > 0 ? num / den : nil
    }
}
