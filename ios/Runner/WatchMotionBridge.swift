import Flutter
import UIKit
import WatchConnectivity

final class WatchMotionBridge: NSObject, WCSessionDelegate, FlutterStreamHandler {
    static let shared = WatchMotionBridge()
    private var sink: FlutterEventSink?
    private var activationWaiters: [FlutterResult] = []
    private var methodChannel: FlutterMethodChannel?
    private var eventChannel: FlutterEventChannel?
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WatchRecordings", isDirectory: true)

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func register(messenger: FlutterBinaryMessenger) {
        methodChannel = FlutterMethodChannel(name: "smoking/watch_motion", binaryMessenger: messenger)
        eventChannel = FlutterEventChannel(name: "smoking/watch_samples", binaryMessenger: messenger)
        eventChannel?.setStreamHandler(self)
        methodChannel?.setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) }
    }

    private func state() -> [String: Any] {
        guard WCSession.isSupported() else { return ["paired": false, "installed": false, "reachable": false] }
        let session = WCSession.default
        return ["paired": session.isPaired, "installed": session.isWatchAppInstalled,
                "reachable": session.isReachable, "activated": session.activationState == .activated,
                "watchState": session.receivedApplicationContext]
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "status":
            guard WCSession.isSupported() else { result(state()); return }
            if WCSession.default.activationState == .activated { result(state()) }
            else { activationWaiters.append(result); activate() }
        case "start", "stop":
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isReachable else {
                result(FlutterError(code: "watch_unreachable", message: "請在已配對的 Apple Watch 開啟腕部動作記錄 App。若要停止離線記錄，請在手錶按停止。", details: nil)); return
            }
            WCSession.default.sendMessage(["command": call.method], replyHandler: { reply in
                DispatchQueue.main.async {
                    if let error = reply["error"] as? String {
                        result(FlutterError(code: "watch_sensor", message: error, details: nil))
                    } else { result(reply) }
                }
            }, errorHandler: { error in
                DispatchQueue.main.async { result(FlutterError(code: "watch_command", message: error.localizedDescription, details: nil)) }
            })
        case "recordings":
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
                let files = try urls.filter { $0.pathExtension == "csv" }.map { url -> [String: Any] in
                    let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                    return ["name": url.lastPathComponent, "bytes": values.fileSize ?? 0,
                            "modified": values.contentModificationDate?.timeIntervalSince1970 ?? 0]
                }.sorted { ($0["modified"] as! Double) > ($1["modified"] as! Double) }
                result(files)
            } catch { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) }
        case "share":
            guard let name = call.arguments as? String, name == URL(fileURLWithPath: name).lastPathComponent,
                  name.hasSuffix(".csv"), FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path),
                  let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
                  var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
                result(FlutterError(code: "export", message: "找不到已接收的檔案或分享畫面。", details: nil)); return
            }
            while let presented = presenter.presentedViewController { presenter = presented }
            let sheet = UIActivityViewController(activityItems: [directory.appendingPathComponent(name)], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = presenter.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            presenter.present(sheet, animated: true)
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        events(["type": "status", "state": state()])
        return nil
    }
    func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }
    private func emit(_ event: [String: Any]) { DispatchQueue.main.async { self.sink?(event) } }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            for result in self.activationWaiters {
                if let error { result(FlutterError(code: "activation", message: error.localizedDescription, details: nil)) }
                else { result(self.state()) }
            }
            self.activationWaiters.removeAll()
            self.sink?(["type": "status", "state": self.state()])
        }
    }
    func sessionDidBecomeInactive(_ session: WCSession) { emit(["type": "status", "state": state()]) }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionReachabilityDidChange(_ session: WCSession) { emit(["type": "status", "state": state()]) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if message["type"] as? String == "samples" { emit(message) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        emit(["type": "watchState", "state": applicationContext])
    }
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["type"] as? String == "motionCSV" else { return }
        // Copy before returning: WatchConnectivity removes its temporary file afterwards.
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stem = file.fileURL.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem) else { return }
            let name = id.uuidString + ".csv"
            let destination = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.copyItem(at: file.fileURL, to: destination)
            }
            emit(["type": "file", "name": name])
        } catch {
            emit(["type": "error", "message": "CSV 儲存失敗：\(error.localizedDescription)"])
        }
    }
}
