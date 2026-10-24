import Foundation

/// Selects actual sensor samples using their monotonic timestamps. No interpolation,
/// duplicate samples, replacement timestamps, or catch-up samples after a gap.
struct MotionSampleRate {
    let requestedHz: Double
    var sensorRequestedHz: Double { usesSelection ? 100 : requestedHz }
    var usesSelection: Bool { requestedHz == 30 || requestedHz == 60 }
    var method: String { usesSelection ? "timestamp_selection" : "native" }
    private(set) var sourceCount = 0
    private(set) var selectedCount = 0
    private(set) var firstSourceUptime: Double?
    private(set) var lastSourceUptime: Double?
    private var nextSlot = 0.0

    init(requestedHz: Double) {
        precondition([20.0, 30.0, 50.0, 60.0].contains(requestedHz))
        self.requestedHz = requestedHz
    }

    var measuredSourceHz: Double? {
        guard let first = firstSourceUptime, let last = lastSourceUptime,
              sourceCount > 1, last > first else { return nil }
        return Double(sourceCount - 1) / (last - first)
    }

    /// Fail explicitly if the hardware cannot supply enough real samples.
    var sourceRateInsufficient: Bool {
        guard usesSelection, let first = firstSourceUptime, let last = lastSourceUptime,
              last - first >= 2, let measured = measuredSourceHz else { return false }
        return measured < requestedHz * 0.95
    }

    mutating func accept(uptime: Double) -> Bool {
        guard uptime.isFinite, lastSourceUptime.map({ uptime > $0 }) ?? true else { return false }
        if firstSourceUptime == nil { firstSourceUptime = uptime }
        lastSourceUptime = uptime
        sourceCount += 1
        if usesSelection {
            let slot = (uptime - firstSourceUptime!) * requestedHz
            guard slot + 1e-7 >= nextSlot else { return false }
            // Advance relative to the sensor clock, avoiding accumulated rounding
            // error and skipping deadlines missed during a sensor interruption.
            nextSlot = floor(slot + 1e-7) + 1
        }
        selectedCount += 1
        return true
    }

    var diagnostics: [String: Any] {
        var value: [String: Any] = [
            "sensor_requested_hz": sensorRequestedHz, "sampling_method": method,
            "source_sample_count": sourceCount, "selected_sample_count": selectedCount
        ]
        if let measured = measuredSourceHz { value["sensor_measured_hz"] = measured }
        return value
    }
}
