import Foundation

/// Watch selections survive process restarts, including a start requested by iPhone.
struct WatchCaptureSettings: Equatable {
    var requestedHz = 20.0
    var trialCondition = "stationary"
    var trialDuration = 60.0
    var chunkDuration = 1800.0

    init(defaults: UserDefaults, defaultChunkDuration: Double = 1800) {
        let hz = defaults.double(forKey: "researchRequestedHz")
        if [20.0, 30.0, 50.0, 60.0].contains(hz) { requestedHz = hz }
        let condition = defaults.string(forKey: "researchTrialCondition") ?? ""
        if ["stationary", "wrist_motion", "hand_to_mouth", "wrist_lowering",
            "online_chunks", "offline_chunks", "labels", "interruptions"].contains(condition) {
            trialCondition = condition
        }
        let duration = defaults.double(forKey: "researchTrialDuration")
        if [60.0, 3900.0].contains(duration) { trialDuration = duration }
        let chunk = defaults.double(forKey: "researchChunkDuration")
        chunkDuration = [1800.0, 3600.0].contains(chunk) ? chunk : (defaultChunkDuration == 3600 ? 3600 : 1800)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(requestedHz, forKey: "researchRequestedHz")
        defaults.set(trialCondition, forKey: "researchTrialCondition")
        defaults.set(trialDuration, forKey: "researchTrialDuration")
        defaults.set(chunkDuration, forKey: "researchChunkDuration")
    }
}
