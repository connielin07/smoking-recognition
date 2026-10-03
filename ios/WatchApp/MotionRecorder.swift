import Combine
import CoreMotion
import Foundation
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
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Recordings", isDirectory: true)

    override init() {
        super.init()
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { status = error.localizedDescription }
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
            if let error { self.stop(); self.status = error.localizedDescription; self.publishStatus(); return }
            guard let data else { return }
            let a = data.userAcceleration, g = data.gravity, r = data.rotationRate
            let values = [(a.x + g.x) * 9.80665, (a.y + g.y) * 9.80665, (a.z + g.z) * 9.80665,
                          r.x * 180 / .pi, r.y * 180 / .pi, r.z * 180 / .pi]
            let timestamp = self.anchor + data.timestamp
            let sample: [String: Any] = ["timestamp": timestamp, "uptime": data.timestamp,
                "sequence": self.sequence, "ax": values[0], "ay": values[1], "az": values[2],
                "gx": values[3], "gy": values[4], "gz": values[5]]
            let row = "\(self.sessionID),\(self.sequence),\(timestamp),\(data.timestamp)," + values.map { String($0) }.joined(separator: ",") + "\n"
            do { try self.file?.write(contentsOf: Data(row.utf8)) }
            catch { self.stop(); self.status = "儲存失敗：\(error.localizedDescription)"; self.publishStatus(); return }
            self.sequence += 1
            self.count += 1
            self.batch.append(sample)
            if self.batch.count >= 20 { self.flushLive() }
        }
        publishStatus()
        return nil
    }

    func stop() {
        guard recording else { return }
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
                session.transferFile(url, metadata: ["type": "motionCSV", "schema": 1])
            }
        } catch { status = error.localizedDescription }
    }

    private func publishStatus() {
        guard session.activationState == .activated else { return }
        try? session.updateApplicationContext(["recording": recording, "count": count,
                                              "sessionID": sessionID, "status": status])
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
                if let error = self.start() { replyHandler(["error": error]) }
                else { replyHandler(["recording": self.recording, "sessionID": self.sessionID]) }
            case "stop": self.stop(); replyHandler(["recording": false])
            default: replyHandler(["error": "Unknown command"])
            }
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
