import Combine
import CoreMotion
import Foundation
import WatchKit
import WatchConnectivity

// A foreground research recorder. No workout or background execution is claimed.
final class MotionRecorder: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var recording = false
    @Published private(set) var count = 0
    @Published private(set) var status = "在 iPhone 開啟 App，或在手錶開始。"
    private let motion = CMMotionManager()
    private let session = WCSession.default
    private var file: FileHandle?
    private var activeURL: URL?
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
    private var reasons: [String: [String: Any]] = [:]
    func lifecycle(_ value: String) {
        diagnostics.append(["event": value, "unix_s": Date().timeIntervalSince1970, "recording": recording])
        if diagnostics.count > 100 { diagnostics.removeFirst() }
    }
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Recordings", isDirectory: true)

    override init() {
        super.init()
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { status = error.localizedDescription }
        if let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in urls where url.pathExtension == "csv" {
                if let file = try? FileHandle(forUpdating: url) {
                    defer { try? file.close() }
                    if let length = try? file.seekToEnd(), length > 0 {
                        let offset = length > 65536 ? length - 65536 : 0
                        try? file.seek(toOffset: offset)
                        if let tail = try? file.read(upToCount: 65536), tail.last != 10, let newline = tail.lastIndex(of: 10) {
                            try? file.truncate(atOffset: offset + UInt64(tail.distance(from: tail.startIndex, to: newline)) + 1)
                        }
                    }
                }
            }
        }
        session.delegate = self
        session.activate()
    }

    // Device motion supplies synchronized gravity-inclusive acceleration and
    // bias-corrected angular velocity. These are not raw gyro ADC readings.
    func start() -> String? {
        if recording { return nil }
        guard motion.isDeviceMotionAvailable else {
            status = "此裝置沒有可用的動作感測器（需實體 Apple Watch）。"
            return status
        }
        do {
            sessionID = UUID().uuidString
            diagnostics = []; previousUptime = nil; discontinuities = 0; maxInterval = 0
            startWall = Date().timeIntervalSince1970
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            startBattery = WKInterfaceDevice.current().batteryLevel
            lifecycle("start_manual")
            let url = directory.appendingPathComponent(sessionID + ".csv")
            try Data("session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n".utf8).write(to: url)
            file = try FileHandle(forWritingTo: url)
            try file?.seekToEnd()
            activeURL = url
        } catch { status = error.localizedDescription; return status }
        count = 0
        sequence = 0
        batch = []
        anchor = Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        recording = true
        status = "請保持手錶畫面開啟。"
        motion.deviceMotionUpdateInterval = 1.0 / 20.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, error in
            guard let self, self.recording else { return }
            if let error { self.stop(reason: "sensor_error"); self.status = error.localizedDescription; self.publishStatus(); return }
            guard let data else { return }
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
                if interval > 0.1 { self.discontinuities += 1 }
            }
            self.previousUptime = data.timestamp
            let row = "\(self.sessionID),\(self.sequence),\(timestamp),\(data.timestamp)," + values.map { String($0) }.joined(separator: ",") + "\n"
            do { try self.file?.write(contentsOf: Data(row.utf8)) }
            catch { self.stop(reason: "storage_error"); self.status = "儲存失敗：\(error.localizedDescription)"; self.publishStatus(); return }
            self.sequence += 1
            self.count += 1
            self.batch.append(sample)
            if self.batch.count >= 20 { self.flushLive() }
        }
        publishStatus()
        return nil
    }

    func stop(reason: String = "user_stop") {
        guard recording else { return }
        lifecycle("stop_" + reason)
        let summary: [String: Any] = ["mode": "manual", "background_validated": false, "start_unix_s": startWall,
            "end_unix_s": Date().timeIntervalSince1970, "start_battery": startBattery,
            "end_battery": WKInterfaceDevice.current().batteryLevel, "max_interval_s": maxInterval,
            "discontinuities": discontinuities, "lifecycle": diagnostics]
        reasons[sessionID] = ["stop_reason": reason, "diagnostics": summary]
        let diagnosticDir = directory.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: diagnosticDir, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: reasons[sessionID]!) {
            try? data.write(to: diagnosticDir.appendingPathComponent(sessionID + ".json"), options: .atomic)
        }
        motion.stopDeviceMotionUpdates()
        recording = false
        flushLive()
        do { try file?.synchronize(); try file?.close() }
        catch { status = "檔案關閉失敗：\(error.localizedDescription)" }
        file = nil
        activeURL = nil
        status = "已儲存 \(count) 筆；等待傳送至 iPhone。"
        transferPending()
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
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where url.pathExtension == "csv" && url != activeURL && !queued.contains(url.lastPathComponent) {
                let id = url.deletingPathExtension().lastPathComponent
                var metadata: [String: Any] = ["type": "motionCSV", "schema": 1]
                if let stored = try? Data(contentsOf: directory.appendingPathComponent("Diagnostics/" + id + ".json")),
                   let value = try? JSONSerialization.jsonObject(with: stored) as? [String: Any] { metadata.merge(value) { _, new in new } }
                session.transferFile(url, metadata: metadata)
            }
        } catch { status = error.localizedDescription }
    }

    private func publishStatus() {
        guard session.activationState == .activated else { return }
        let state: [String: Any] = ["recording": recording, "count": count,
            "sessionID": sessionID, "status": status,
            "stop_reason": reasons[sessionID]?["stop_reason"] ?? ""]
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
                let alreadyRecording = self.recording
                if let error = self.start() { replyHandler(["error": error]) }
                else { replyHandler(["recording": self.recording, "sessionID": self.sessionID,
                                     "alreadyRecording": alreadyRecording]) }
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
            guard userInfo["command"] as? String == "stop",
                  let target = userInfo["sessionID"] as? String,
                  target == self.sessionID else { return }
            self.stop(); self.publishStatus()
        }
    }
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        DispatchQueue.main.async {
            if let error { self.status = "傳送失敗，可重試：\(error.localizedDescription)" }
            else {
                // Keep a local backup outside the pending transfer directory.
                let backups = self.directory.appendingPathComponent("Sent", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: fileTransfer.file.fileURL, to: backups.appendingPathComponent(fileTransfer.file.fileURL.lastPathComponent))
                } catch { self.status = error.localizedDescription; return }
                self.status = "資料已傳送至 iPhone。"
            }
        }
    }
}
