import Combine
import CoreMotion
import Foundation
import WatchKit
import WatchConnectivity
#if RESEARCH_DIAGNOSTICS
import HealthKit
#endif

// Research builds use a real walking workout; normal builds remain foreground only.
final class MotionRecorder: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var recording = false
    @Published private var lifecycleState = CaptureLifecycle()
    var busy: Bool { lifecycleState.busy }
    var preparing: Bool { lifecycleState.phase == .preparing }
    var phase: String { lifecycleState.phase.rawValue }
    private var startWaiters: [(String?) -> Void] = []
    #if RESEARCH_DIAGNOSTICS
    private let healthStore = HKHealthStore()
    private var workout: HKWorkoutSession?
    private var startupTimer: Timer?
    private var deadline: Double?
    var backgroundRecordingActive: Bool { recording && workout?.state == .running }
    var workoutAuthorized: Bool {
        HKHealthStore.isHealthDataAvailable() && healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }
    private var workoutBuildConfigured: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "WKBackgroundModes") as? [String])?.contains("workout-processing") == true &&
        Bundle.main.object(forInfoDictionaryKey: "NSHealthUpdateUsageDescription") != nil
    }
    func authorizeWorkout() {
        guard !busy else { return }
        guard workoutBuildConfigured, HKHealthStore.isHealthDataAvailable() else {
            status = "此版本未設定步行背景試驗能力；請安裝簽署的研究版。"; publishStatus(); return
        }
        healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: []) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self, !self.busy else { return }
                self.status = self.workoutAuthorized ? "步行試驗已授權；可開始記錄。" : (error?.localizedDescription ?? "請在健康設定允許運動權限。")
                self.publishStatus()
            }
        }
    }
    #else
    var backgroundRecordingActive: Bool { false }
    #endif
    @Published private(set) var count = 0
    @Published private(set) var status = "在 iPhone 開啟 App，或在手錶開始。"
    private let motion = CMMotionManager()
    private let session = WCSession.default
    private var chunks: MotionChunkStore?
    private var retryTimer: Timer?
    @Published var requestedHz = 20.0 {
        didSet { saveCaptureSettings() }
    }
    #if RESEARCH_DIAGNOSTICS
    @Published var trialCondition = "stationary" {
        didSet { saveCaptureSettings() }
    }
    @Published var trialDuration = 60.0 {
        didSet { saveCaptureSettings() }
    }
    @Published var chunkDuration = 1800.0 {
        didSet { saveCaptureSettings() }
    }
    private var trialID = ""
    private var trialTimer: Timer?
    private var resourceTimer: Timer?
    #endif
    private var sessionID = ""
    private var batch: [[String: Any]] = []
    private var anchor = 0.0
    private var sequence = 0
    private var diagnostics: [[String: Any]] = []
    private var startWall = 0.0
    private var startBattery: Float = -1
    private var previousUptime: Double?
    private var discontinuities = 0
    private var maxInterval = 0.0
    private var sampleRate = MotionSampleRate(requestedHz: 20)
    private var stopReason = ""
    func lifecycle(_ value: String) {
        diagnostics.append(["event": value, "unix_s": Date().timeIntervalSince1970, "recording": recording])
        #if RESEARCH_DIAGNOSTICS
        try? ResearchTrace.record("lifecycle_" + value, fields: ["collection_id": sessionID, "phase": phase, "runtime_mode": "walking_workout"])
        #endif
        if diagnostics.count > 100 { diagnostics.removeFirst() }
    }
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Recordings", isDirectory: true)

    private func saveCaptureSettings() {
        var settings = WatchCaptureSettings(defaults: .standard)
        settings.requestedHz = requestedHz
        #if RESEARCH_DIAGNOSTICS
        settings.trialCondition = trialCondition
        settings.trialDuration = trialDuration
        settings.chunkDuration = chunkDuration
        #endif
        settings.save(to: .standard)
        publishStatus()
    }

    override init() {
        super.init()
        let seconds = Bundle.main.object(forInfoDictionaryKey: "ResearchChunkSeconds") as? String
        let settings = WatchCaptureSettings(defaults: .standard, defaultChunkDuration: seconds == "3600" ? 3600 : 1800)
        requestedHz = settings.requestedHz
        #if RESEARCH_DIAGNOSTICS
        trialCondition = settings.trialCondition
        trialDuration = settings.trialDuration
        chunkDuration = settings.chunkDuration
        #endif
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { status = error.localizedDescription }
        do {
            #if RESEARCH_DIAGNOSTICS
            chunks = try MotionChunkStore(directory: directory, chunkSeconds: chunkDuration)
            #else
            chunks = try MotionChunkStore(directory: directory)
            #endif
            if let recovered = chunks?.recoveryState {
                sessionID = recovered["collection_id"] as? String ?? ""
                stopReason = recovered["stop_reason"] as? String ?? "process_restart"
            }
        }
        catch { status = "資料復原失敗：\(error.localizedDescription)" }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.transferPending()
        }
        session.delegate = self
        session.activate()
    }

    // Device motion supplies synchronized gravity-inclusive acceleration and
    // bias-corrected angular velocity. These are not raw gyro ADC readings.
    func start(allowAuthorization: Bool = true, completion: @escaping (String?) -> Void = { _ in }) {
        if recording { completion(nil); return }
        if preparing {
            #if RESEARCH_DIAGNOSTICS
            if !allowAuthorization && !workoutAuthorized { completion("請先在手錶完成步行授權。"); return }
            #endif
            startWaiters.append(completion); return
        }
        guard let attempt = lifecycleState.begin() else { completion("正在停止，請稍後重試。"); return }
        sessionID = UUID().uuidString
        count = 0; stopReason = ""
        startWaiters = [completion]
        status = "準備中"; publishStatus()
        #if RESEARCH_DIAGNOSTICS
        guard workoutBuildConfigured else { failStartup("此版本未設定步行背景試驗能力。", attempt: attempt); return }
        guard HKHealthStore.isHealthDataAvailable() else { failStartup("此手錶無法使用健康運動工作階段。", attempt: attempt); return }
        if !workoutAuthorized {
            guard allowAuthorization else { failStartup("請先在手錶按「授權步行試驗」，再從 iPhone 開始。", attempt: attempt); return }
            healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: []) { [weak self] _, error in
                DispatchQueue.main.async {
                    guard let self, self.lifecycleState.attempt == attempt else { return }
                    guard self.workoutAuthorized else { self.failStartup(error?.localizedDescription ?? "未授權運動權限；無法背景記錄。", attempt: attempt); return }
                    self.startWorkout(attempt: attempt)
                }
            }
        } else { startWorkout(attempt: attempt) }
        #else
        if let error = beginCapture() { failStartup(error, attempt: attempt) }
        else { _ = lifecycleState.running(attempt); finishStart(nil) }
        #endif
    }

    private func finishStart(_ error: String?) {
        let waiters = startWaiters; startWaiters = []
        publishStatus(); waiters.forEach { $0(error) }
    }
    private func failStartup(_ error: String, attempt: UUID) {
        guard lifecycleState.attempt == attempt, preparing else { return }
        #if RESEARCH_DIAGNOSTICS
        startupTimer?.invalidate(); let active = workout; workout = nil; active?.end()
        #endif
        _ = lifecycleState.fail(attempt); stopReason = "workout_start_failed"; status = error
        finishStart(error)
    }
    #if RESEARCH_DIAGNOSTICS
    private func startWorkout(attempt: UUID) {
        guard lifecycleState.attempt == attempt else { return }
        do {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .walking; configuration.locationType = .unknown
            let active = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            workout = active; active.delegate = self
            startupTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
                self?.failStartup("步行工作階段啟動逾時；未開始記錄。", attempt: attempt)
            }
            active.startActivity(with: Date())
        } catch { failStartup(error.localizedDescription, attempt: attempt) }
    }
    #endif

    private func beginCapture() -> String? {
        guard motion.isDeviceMotionAvailable else {
            status = "此裝置沒有可用的動作感測器（需實體 Apple Watch）。"
            return status
        }
        do {
            diagnostics = []; previousUptime = nil; discontinuities = 0; maxInterval = 0
            startWall = Date().timeIntervalSince1970
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            startBattery = WKInterfaceDevice.current().batteryLevel
            stopReason = ""
            lifecycle("start_manual")
            guard let chunks else { return "資料儲存尚未準備好。" }
            guard [20.0, 30.0, 50.0, 60.0].contains(requestedHz) else { return "取樣率必須為 20、30、50 或 60 Hz。" }
            sampleRate = MotionSampleRate(requestedHz: requestedHz)
            #if RESEARCH_DIAGNOSTICS
            try chunks.configureChunkSeconds(chunkDuration)
            #endif
            var captureMetadata: [String: Any] = [
                "requested_hz": requestedHz, "sensor_requested_hz": sampleRate.sensorRequestedHz,
                "sampling_method": sampleRate.method, "watch_model": WKInterfaceDevice.current().model,
                "watch_os": WKInterfaceDevice.current().systemVersion, "sensor_source": "CMDeviceMotion",
                "acceleration_unit": "m/s^2", "angular_velocity_unit": "deg/s",
                "coordinate_frame": "watch_device", "mode": captureMode,
                "software_revision": (Bundle.main.object(forInfoDictionaryKey: "ResearchRevision") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown",
                "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            ]
            #if RESEARCH_DIAGNOSTICS
            trialID = UUID().uuidString
            captureMetadata["runtime_mode"] = "walking_workout"
            captureMetadata["background_validated"] = false
            captureMetadata["trial_id"] = trialID; captureMetadata["trial_condition"] = trialCondition
            captureMetadata["planned_duration_s"] = trialDuration
            try ResearchTrace.record("trial_started", fields: captureMetadata.merging(["collection_id": sessionID]) { _, new in new }, durable: true)
            #endif
            try chunks.start(collectionID: sessionID, metadata: captureMetadata)
        } catch { status = error.localizedDescription; return status }
        count = 0
        sequence = 0
        batch = []
        anchor = Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        recording = true
        #if RESEARCH_DIAGNOSTICS
        status = "步行試驗記錄中；可放下手腕或切換 App。"
        #else
        status = "請保持手錶畫面開啟。"
        #endif
        // This Watch delivers 30/60 Hz requests at ~16.72/~33.44 Hz. Acquire
        // at 100 Hz for those modes and retain real samples on the target grid.
        motion.deviceMotionUpdateInterval = 1.0 / sampleRate.sensorRequestedHz
        let captureID = sessionID
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, error in
            guard let self, self.recording, self.sessionID == captureID else { return }
            if let error { self.stop(reason: "sensor_error"); self.status = error.localizedDescription; self.publishStatus(); return }
            guard let data else { return }
            #if RESEARCH_DIAGNOSTICS
            if let deadline = self.deadline, ProcessInfo.processInfo.systemUptime >= deadline {
                self.stop(reason: "trial_duration"); return
            }
            #endif
            let selected = self.sampleRate.accept(uptime: data.timestamp)
            if self.sampleRate.sourceRateInsufficient {
                self.stop(reason: "sampling_rate_unavailable")
                self.status = "感測器實際速率不足以記錄 \(Int(self.requestedHz)) Hz；已儲存部分資料。"
                self.publishStatus()
                return
            }
            guard selected else { return }
            let a = data.userAcceleration, g = data.gravity, r = data.rotationRate
            let values = [(a.x + g.x) * 9.80665, (a.y + g.y) * 9.80665, (a.z + g.z) * 9.80665,
                          r.x * 180 / .pi, r.y * 180 / .pi, r.z * 180 / .pi]
            let timestamp = self.anchor + data.timestamp
            let sample: [String: Any] = ["timestamp": timestamp, "uptime": data.timestamp,
                "sequence": self.sequence, "ax": values[0], "ay": values[1], "az": values[2],
                "gx": values[3], "gy": values[4], "gz": values[5]]
            if let previous = self.previousUptime {
                let interval = data.timestamp - previous
                self.maxInterval = max(self.maxInterval, interval)
                if interval > 2.0 / self.requestedHz { self.discontinuities += 1 }
            }
            self.previousUptime = data.timestamp
            let previousChunk = self.chunks?.chunkID
            do { try self.chunks?.append(wall: timestamp, uptime: data.timestamp, axes: values, rotationDiagnostics: { self.diagnosticSummary() }) }
            catch { self.stop(reason: "storage_error"); self.status = "儲存失敗：\(error.localizedDescription)"; self.publishStatus(); return }
            if self.chunks?.chunkID != previousChunk { self.transferPending() }
            self.sequence += 1
            self.count += 1
            self.batch.append(sample)
            if self.batch.count >= Int(self.requestedHz) { self.flushLive() }
        }
        #if RESEARCH_DIAGNOSTICS
        deadline = ProcessInfo.processInfo.systemUptime + trialDuration
        trialTimer = Timer.scheduledTimer(withTimeInterval: trialDuration, repeats: false) { [weak self] _ in
            guard let self, self.sessionID == captureID else { return }
            self.stop(reason: "trial_duration")
        }
        resourceTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.traceResources() }
        traceResources()
        #endif
        publishStatus()
        return nil
    }

    #if RESEARCH_DIAGNOSTICS
    private func traceResources() {
        var fields = ResearchTrace.resources(at: directory.path)
        fields.merge(["collection_id": sessionID, "trial_id": trialID, "battery": WKInterfaceDevice.current().batteryLevel,
                      "pending_bytes": chunks?.pendingBytes ?? 0, "queued_transfers": session.outstandingFileTransfers.count,
                      "reachable": session.isReachable]) { _, new in new }
        try? ResearchTrace.record("resources", fields: fields)
    }
    func exportDiagnostics() {
        guard session.activationState == .activated else { return }
        do { session.transferFile(try ResearchTrace.snapshot(), metadata: ["type": "researchTrace"]) }
        catch { status = "診斷匯出失敗：\(error.localizedDescription)" }
    }
    #endif

    private var captureMode: String {
        #if RESEARCH_DIAGNOSTICS
        return "walking_workout"
        #else
        return "manual"
        #endif
    }
    private func diagnosticSummary() -> [String: Any] {
        ["mode": captureMode, "background_validated": false, "start_unix_s": startWall,
         "end_unix_s": Date().timeIntervalSince1970, "start_battery": startBattery,
         "end_battery": WKInterfaceDevice.current().batteryLevel, "max_interval_s": maxInterval,
         "requested_hz": requestedHz, "pending_bytes": chunks?.pendingBytes ?? 0,
         "queued_transfers": session.outstandingFileTransfers.count,
         "discontinuities": discontinuities, "lifecycle": diagnostics]
            .merging(sampleRate.diagnostics) { _, new in new }
    }

    func stop(reason: String = "user_stop") {
        guard busy else { return }
        let wasRecording = recording
        lifecycleState.stop()
        #if RESEARCH_DIAGNOSTICS
        startupTimer?.invalidate(); deadline = nil
        let active = workout; workout = nil
        active?.end()
        #endif
        guard wasRecording else {
            lifecycleState.finish(); stopReason = reason; status = "已取消啟動。"
            finishStart("錄製啟動已取消。"); return
        }
        lifecycle("stop_" + reason)
        let summary = diagnosticSummary()
        stopReason = reason
        #if RESEARCH_DIAGNOSTICS
        trialTimer?.invalidate(); resourceTimer?.invalidate(); traceResources()
        #endif
        motion.stopDeviceMotionUpdates()
        recording = false
        flushLive()
        var closeFailed = false
        do {
            try chunks?.close(reason: reason, diagnostics: summary)
            status = "已儲存 \(count) 筆；等待 iPhone 確認收件。"
        } catch { closeFailed = true; status = "檔案關閉失敗：\(error.localizedDescription)" }
        lifecycleState.finish(failed: closeFailed || !["user_stop", "trial_duration", "scene_background"].contains(reason))
        transferPending()
        #if RESEARCH_DIAGNOSTICS
        try? ResearchTrace.record("trial_stopped", fields: ["collection_id": sessionID, "trial_id": trialID, "stop_reason": reason, "sample_count": count], durable: true)
        exportDiagnostics()
        #endif
        publishStatus()
    }

    private func flushLive() {
        guard !batch.isEmpty else { return }
        let payload: [String: Any] = ["type": "samples", "sessionID": sessionID, "samples": batch]
        batch.removeAll(keepingCapacity: true)
        if session.activationState == .activated && session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { [weak self] _ in
                DispatchQueue.main.async { self?.status = "即時連線中斷；完整資料仍儲存在手錶。" }
            }
        }
    }

    func transferPending() {
        guard session.activationState == .activated else { return }
        do {
            let queued = Set(session.outstandingFileTransfers.map { $0.file.fileURL.lastPathComponent })
            for (url, metadata) in try chunks?.pending() ?? [] where !queued.contains(url.lastPathComponent) {
                #if RESEARCH_DIAGNOSTICS
                try ResearchTrace.record("transfer_queued", fields: metadata, durable: true)
                #endif
                session.transferFile(url, metadata: metadata)
            }
        } catch { status = error.localizedDescription }
    }

    private func publishStatus() {
        guard session.activationState == .activated else { return }
        let state: [String: Any] = ["recording": recording, "count": count,
            "sessionID": sessionID, "status": status, "phase": phase, "requested_hz": requestedHz,
            "chunk_index": chunks?.chunkIndex ?? 0,
            "chunk_seconds": chunks?.chunkSeconds ?? 1800,
            "stop_reason": stopReason]
        try? session.updateApplicationContext(state)
        if session.isReachable { session.sendMessage(["type": "watchState", "state": state], replyHandler: nil, errorHandler: nil) }

    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let error { self.status = error.localizedDescription }
            self.transferPending()
            self.publishStatus()
        }
    }
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.transferPending(); self.publishStatus() }
    }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            switch message["command"] as? String {
            case "start":
                let alreadyRecording = self.busy
                self.start(allowAuthorization: false) { error in
                    if let error { replyHandler(["error": error]) }
                    else { replyHandler(["recording": self.recording, "sessionID": self.sessionID,
                                         "alreadyRecording": alreadyRecording]) }
                }
            case "stop":
                guard let target = message["sessionID"] as? String, target == self.sessionID else {
                    replyHandler(["error": "錄製編號已變更，請重新同步手錶狀態。"]); return
                }
                self.stop(); self.publishStatus()
                replyHandler(["recording": false, "sessionID": self.sessionID])
            default: replyHandler(["error": "Unknown command"])
            }
        }
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        DispatchQueue.main.async {
            if userInfo["command"] as? String == "chunk_receipt" {
                do {
                    if try self.chunks?.acknowledge(userInfo) == true {
                        self.status = "iPhone 已確認儲存；手錶區塊已釋放。"
                        #if RESEARCH_DIAGNOSTICS
                        if !self.recording { self.exportDiagnostics() }
                        #endif
                    }
                } catch { self.status = error.localizedDescription }
                return
            }
            guard userInfo["command"] as? String == "stop",
                  let target = userInfo["sessionID"] as? String,
                  target == self.sessionID else { return }
            self.stop(); self.publishStatus()
        }
    }
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        DispatchQueue.main.async {
            #if RESEARCH_DIAGNOSTICS
            if fileTransfer.file.metadata?["type"] as? String == "researchTrace" {
                if error == nil { try? FileManager.default.removeItem(at: fileTransfer.file.fileURL) }
                return
            }
            try? ResearchTrace.record(error == nil ? "transport_finished" : "transport_failed", fields: fileTransfer.file.metadata ?? [:])
            #endif
            if let error { self.status = "傳送失敗，可重試：\(error.localizedDescription)" }
            else {
                // Transport completion is not durable application receipt.
                self.status = "傳輸完成；等待 iPhone 儲存確認。"
            }
        }
    }
}

#if RESEARCH_DIAGNOSTICS
extension MotionRecorder: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.workout === workoutSession else { return }
            self.lifecycle("workout_\(toState.rawValue)")
            if toState == .running, let attempt = self.lifecycleState.attempt, self.preparing {
                self.startupTimer?.invalidate()
                if let error = self.beginCapture() { self.failStartup(error, attempt: attempt) }
                else { _ = self.lifecycleState.running(attempt); self.finishStart(nil) }
            } else if toState == .ended || toState == .stopped || toState == .paused {
                if self.preparing, let attempt = self.lifecycleState.attempt {
                    self.failStartup("步行工作階段在啟動時結束。", attempt: attempt)
                } else {
                    self.stop(reason: "workout_terminated")
                    self.status = "步行工作階段已中斷；已儲存部分資料。"; self.publishStatus()
                }
            }
        }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.workout === workoutSession else { return }
            if self.preparing, let attempt = self.lifecycleState.attempt { self.failStartup(error.localizedDescription, attempt: attempt) }
            else { self.stop(reason: "workout_error"); self.status = error.localizedDescription; self.publishStatus() }
        }
    }
}
#endif
