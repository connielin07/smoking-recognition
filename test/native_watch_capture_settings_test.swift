import Foundation

@main
struct WatchCaptureSettingsTests {
    static func main() {
        let suite = "WatchCaptureSettingsTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = WatchCaptureSettings(defaults: defaults)
        precondition(fresh.requestedHz == 20 && fresh.trialCondition == "stationary")
        precondition(fresh.trialDuration == 60 && fresh.chunkDuration == 1800)

        var selected = fresh
        selected.requestedHz = 50
        selected.trialCondition = "online_chunks"
        selected.trialDuration = 3900
        selected.chunkDuration = 3600
        selected.save(to: defaults)
        // A new preferences reader models a remote start after Watch app relaunch.
        let restored = WatchCaptureSettings(defaults: UserDefaults(suiteName: suite)!)
        precondition(restored == selected, "Remote starts must retain all Watch selections")
        precondition(WatchCaptureSettings(defaults: defaults, defaultChunkDuration: 1800).chunkDuration == 3600)
        for hz in [20.0, 30.0, 50.0, 60.0] {
            selected.requestedHz = hz
            selected.save(to: defaults)
            precondition(WatchCaptureSettings(defaults: defaults).requestedHz == hz)
        }

        defaults.removePersistentDomain(forName: suite)
        // Preserve the chunk preference used by older builds without other saved settings.
        defaults.set(3600.0, forKey: "researchChunkDuration")
        let legacy = WatchCaptureSettings(defaults: defaults)
        precondition(legacy.chunkDuration == 3600 && legacy.requestedHz == 20)
        defaults.set(-1, forKey: "researchRequestedHz")
        defaults.set("unknown", forKey: "researchTrialCondition")
        defaults.set(-1, forKey: "researchTrialDuration")
        defaults.set(-1, forKey: "researchChunkDuration")
        precondition(WatchCaptureSettings(defaults: defaults) == fresh, "Invalid settings must fall back to defaults")
        precondition(WatchCaptureSettings(defaults: defaults, defaultChunkDuration: 3600).chunkDuration == 3600)
        print("Watch capture settings passed: relaunch, all rates, defaults, legacy preferences and invalid values")
    }
}
