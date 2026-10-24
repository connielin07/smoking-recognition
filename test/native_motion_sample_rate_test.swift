import Foundation

@main
struct MotionSampleRateTests {
    static func main() {
        for target in [30.0, 60.0] {
            for sourceHz in [100.0, 100.326, 120.0] {
                var rate = MotionSampleRate(requestedHz: target)
                var selected: [Double] = []
                let source = (0...Int(sourceHz * 60)).map { 12345.0 + Double($0) / sourceHz }
                for timestamp in source where rate.accept(uptime: timestamp) { selected.append(timestamp) }
                let actual = Double(selected.count - 1) / (selected.last! - selected.first!)
                precondition(abs(actual - target) < 0.02, "Output rate drifted: \(actual)")
                precondition(selected.count == Set(selected).count, "Samples must never be duplicated")
                precondition(Set(selected).isSubset(of: Set(source)), "Preserve original timestamps")
                precondition(rate.sensorRequestedHz == 100 && !rate.sourceRateInsufficient)
                precondition(rate.sourceCount == source.count && rate.selectedCount == selected.count)
            }
        }
        for target in [20.0, 50.0] {
            var rate = MotionSampleRate(requestedHz: target)
            for i in 0...1000 { precondition(rate.accept(uptime: Double(i) / (target * 1.0033))) }
            precondition(rate.method == "native" && rate.sensorRequestedHz == target)
        }
        var interrupted = MotionSampleRate(requestedHz: 60)
        precondition(interrupted.accept(uptime: 10))
        precondition(!interrupted.accept(uptime: 10))
        precondition(!interrupted.accept(uptime: 9))
        precondition(!interrupted.accept(uptime: .nan))
        precondition(!interrupted.accept(uptime: .infinity))
        precondition(interrupted.accept(uptime: 10.5))
        precondition(!interrupted.accept(uptime: 10.501), "Never burst to fill a gap")
        precondition(interrupted.accept(uptime: 10.52))
        precondition(!interrupted.accept(uptime: 10.521))
        var tooSlow = MotionSampleRate(requestedHz: 60)
        for i in 0...200 { _ = tooSlow.accept(uptime: Double(i) / 50) }
        precondition(tooSlow.sourceRateInsufficient, "Cannot synthesize 60 Hz from a 50 Hz stream")
        print("Motion sample rate passed: 30/60 Hz, real timestamps, native modes, gaps and insufficient input")
    }
}
