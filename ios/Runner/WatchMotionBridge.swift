import Flutter
import UIKit
import WatchConnectivity
import Security
import Network

final class WatchMotionBridge: NSObject, WCSessionDelegate, FlutterStreamHandler {
    static let shared = WatchMotionBridge()
    private var sink: FlutterEventSink?
    private var methodChannel: FlutterMethodChannel?
    private var eventChannel: FlutterEventChannel?
    #if RESEARCH_DIAGNOSTICS
    private var resourceTimer: Timer?
    #endif
    private let storageQueue = DispatchQueue(label: "smoking.research.storage", qos: .utility)
    private lazy var research = ResearchStorage(directory: directory)
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WatchRecordings", isDirectory: true)

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        ResearchSync.shared.onChange = { [weak self] in self?.emit(["type": "upload"]) }
        ResearchSync.shared.activate()
        #if RESEARCH_DIAGNOSTICS
        UIDevice.current.isBatteryMonitoringEnabled = true
        if resourceTimer == nil {
            resourceTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                var fields = ResearchTrace.resources(at: self.directory.path)
                fields["battery"] = UIDevice.current.batteryLevel
                fields["collection_id"] = WCSession.default.receivedApplicationContext["sessionID"]
                try? ResearchTrace.record("resources", fields: fields)
            }
        }
        #endif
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
        case "accountState":
            DispatchQueue.global(qos: .userInitiated).async {
                let state = ResearchSync.shared.state()
                DispatchQueue.main.async { result(state) }
            }
        case "accountRequest":
            guard let a = call.arguments as? [String: Any], let op = a["op"] as? String else { result(FlutterError(code: "account", message: "帳號格式錯誤", details: nil)); return }
            ResearchSync.shared.request(op: op, body: a["body"] as? [String: Any]) { reply in
                DispatchQueue.main.async { switch reply { case .success(let json): result(json); case .failure(let error): result(FlutterError(code: "account", message: error.localizedDescription, details: nil)) } }
            }
        case "saveUserRecord":
            guard let a = call.arguments as? [String: Any], let r = a["record"] as? [String: Any] else { result(FlutterError(code: "record", message: "錄製格式錯誤", details: nil)); return }
            storageQueue.async { do { try ResearchSync.shared.saveRecord(r, claim: a["claim"] as? Bool == true); DispatchQueue.main.async { result(nil) } } catch { DispatchQueue.main.async { result(FlutterError(code: "record", message: error.localizedDescription, details: nil)) } } }
        case "userRecords":
            storageQueue.async { do { let records = try ResearchSync.shared.records(); DispatchQueue.main.async { result(records) } } catch { DispatchQueue.main.async { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) } } }
        case "uploadSettings": ResearchSync.shared.settings((call.arguments as? [String: Any])?["cellular"] as? Bool == true); result(nil)
        case "retryUploads": ResearchSync.shared.retry(); result(nil)
        case "status":
            guard WCSession.isSupported() else { result(state()); return }
            // Connection progress must not delay local account/history or the first screen.
            result(state())
        case "stop":
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else {
                result(FlutterError(code: "watch_unreachable", message: "手錶尚未連線，請開啟 Apple Watch App 後重試。", details: nil)); return
            }
            let session = WCSession.default
            let target = (call.arguments as? [String: Any])?["session_id"] as? String ?? session.receivedApplicationContext["sessionID"] as? String
            guard let target, UUID(uuidString: target) != nil else {
                result(FlutterError(code: "watch_session", message: "無法確認正在錄製的編號，請開啟手錶 App 同步後重試。", details: nil)); return
            }
            let command: [String: Any] = ["command": "stop", "sessionID": target]
            let deferStop = {
                if !session.outstandingUserInfoTransfers.contains(where: { $0.userInfo["command"] as? String == "stop" && $0.userInfo["sessionID"] as? String == target }) {
                    session.transferUserInfo(command)
                }
                result(FlutterError(code: "watch_stop_pending", message: "停止指令已排入佇列，等待手錶確認。請抬腕開啟手錶 App；尚未確認停止前仍可能繼續錄製。", details: nil))
            }
            if !session.isReachable { deferStop(); return }
            session.sendMessage(command, replyHandler: { reply in
                DispatchQueue.main.async {
                    if let error = reply["error"] as? String { result(FlutterError(code: "watch_command", message: error, details: nil)) }
                    else if reply["recording"] as? Bool == false && reply["sessionID"] as? String == target { result(nil) }
                    else { deferStop() }
                }
            }, errorHandler: { _ in DispatchQueue.main.async { deferStop() } })
        case "start":
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isReachable else {
                result(FlutterError(code: "watch_unreachable", message: "請在已配對的 Apple Watch 開啟腕部動作記錄 App。若要停止離線記錄，請在手錶按停止。", details: nil)); return
            }
            WCSession.default.sendMessage(["command": call.method], replyHandler: { reply in
                DispatchQueue.main.async {
                    if let error = reply["error"] as? String {
                        result(FlutterError(code: "watch_sensor", message: error, details: nil))
                    } else if reply["recording"] as? Bool == true { result(reply) }
                    else { result(FlutterError(code: "watch_start", message: "手錶尚未開始記錄。", details: nil)) }
                }
            }, errorHandler: { error in
                DispatchQueue.main.async { result(FlutterError(code: "watch_command", message: error.localizedDescription, details: nil)) }
            })
        case "shareCollection":
            guard let id = call.arguments as? String else { result(FlutterError(code: "export", message: "缺少錄製編號", details: nil)); return }
            storageQueue.async {
                do {
                    guard let record = try ResearchSync.shared.records().first(where: { $0["session_id"] as? String == id }) else { throw NSError(domain: "Export", code: 1, userInfo: [NSLocalizedDescriptionKey: "錄製不屬於目前帳號"]) }
                    let col = record["collection_id"] as? String ?? id
                    let urls = try self.research.exportCollection(id: col)
                    DispatchQueue.main.async { self.presentShare(urls, result: result) }
                } catch { DispatchQueue.main.async { result(FlutterError(code: "export", message: error.localizedDescription, details: nil)) } }
            }
        case "researchSessions":
            storageQueue.async {
                do {
                    let records = try self.research.records()
                    DispatchQueue.main.async { result(records) }
                } catch { DispatchQueue.main.async { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) } }
            }
        case "saveResearch":
            guard let record = call.arguments as? [String: Any] else {
                result(FlutterError(code: "annotation", message: "研究標注格式錯誤。", details: nil)); return
            }
            storageQueue.async {
                do {
                    try self.research.save(record)
                    DispatchQueue.main.async { result(nil) }
                } catch { DispatchQueue.main.async { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) } }
            }
        case "shareResearch":
            guard let args = call.arguments as? [String: Any], let id = args["session_id"] as? String,
                  let sessionCSV = args["session_csv"] as? String, let annotationsCSV = args["annotations_csv"] as? String else {
                result(FlutterError(code: "export", message: "研究匯出格式錯誤。", details: nil)); return
            }
            storageQueue.async {
                do {
                    let urls = try self.research.export(id: id, sessionCSV: sessionCSV, annotationsCSV: annotationsCSV)
                    DispatchQueue.main.async { self.presentShare(urls, result: result) }
                } catch { DispatchQueue.main.async { result(FlutterError(code: "export", message: error.localizedDescription, details: nil)) } }
            }
        case "recordings":
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
                let files = try urls.filter { ["csv", "bin"].contains($0.pathExtension) }.map { url -> [String: Any] in
                    let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                    return ["name": url.lastPathComponent, "bytes": values.fileSize ?? 0,
                            "modified": values.contentModificationDate?.timeIntervalSince1970 ?? 0]
                }.sorted { ($0["modified"] as! Double) > ($1["modified"] as! Double) }
                result(files)
            } catch { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) }
        case "share":
            guard let name = call.arguments as? String, name == URL(fileURLWithPath: name).lastPathComponent,
                  ["csv", "bin"].contains(URL(fileURLWithPath: name).pathExtension), FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) else {
                result(FlutterError(code: "export", message: "找不到已接收的檔案。", details: nil)); return
            }
            storageQueue.async {
                do {
                    let csv = try self.research.csvURL(self.directory.appendingPathComponent(name))
                    DispatchQueue.main.async { self.presentShare([csv], result: result) }
                } catch { DispatchQueue.main.async { result(FlutterError(code: "export", message: error.localizedDescription, details: nil)) } }
            }
        default: result(FlutterMethodNotImplemented)
        }
    }

    private func presentShare(_ urls: [URL], result: @escaping FlutterResult) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            result(FlutterError(code: "export", message: "找不到分享畫面。", details: nil)); return
        }
        while let presented = presenter.presentedViewController { presenter = presented }
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        presenter.present(sheet, animated: true)
        result(nil)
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
            if let error { self.sink?(["type": "error", "message": error.localizedDescription]) }
            self.sink?(["type": "status", "state": self.state()])
        }
    }
    func sessionDidBecomeInactive(_ session: WCSession) { emit(["type": "status", "state": state()]) }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionReachabilityDidChange(_ session: WCSession) { emit(["type": "status", "state": state()]) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if ["samples", "watchState"].contains(message["type"] as? String ?? "") { emit(message) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        emit(["type": "watchState", "state": applicationContext])
    }
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        #if RESEARCH_DIAGNOSTICS
        if file.metadata?["type"] as? String == "researchTrace" {
            do {
                let name = file.fileURL.lastPathComponent
                guard name.hasPrefix("watch-trace-"), name.hasSuffix(".jsonl") else { return }
                let target = self.directory.appendingPathComponent("WatchDiagnostics")
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file.fileURL, to: target.appendingPathComponent(name))
                emit(["type": "diagnostics", "name": name])
            } catch { emit(["type": "error", "message": "診斷收件失敗：\(error.localizedDescription)"]) }
            return
        }
        #endif
        guard ["motionCSV", "motionBinary"].contains(file.metadata?["type"] as? String ?? "") else { return }
        // WC removes its temporary file after this callback: finish durable receipt synchronously.
        do {
            #if RESEARCH_DIAGNOSTICS
            if ResearchFaults.consume("--research-fail-next-storage") {
                try ResearchTrace.record("injected_storage_failure", fields: (file.metadata ?? [:]).merging(["injected": true]) { _, new in new }, durable: true)
                throw NSError(domain: "ResearchFault", code: 1, userInfo: [NSLocalizedDescriptionKey: "研究試驗：模擬儲存失敗，未送出 receipt"])
            }
            #endif
            let receipt = try storageQueue.sync {
                try self.research.receive(url: file.fileURL, metadata: file.metadata ?? [:])
            }
            #if RESEARCH_DIAGNOSTICS
            try ResearchTrace.record("receipt_durable", fields: receipt, durable: true)
            if ResearchFaults.consume("--research-duplicate-next-delivery") {
                let duplicate = try storageQueue.sync { try self.research.receive(url: file.fileURL, metadata: file.metadata ?? [:]) }
                guard ChunkIntegrity.matches(receipt, duplicate) else { throw NSError(domain: "ResearchFault", code: 2) }
                try ResearchTrace.record("injected_duplicate_delivery", fields: receipt.merging(["injected": true]) { _, new in new }, durable: true)
            }
            let suppressReceipt = ResearchFaults.consume("--research-drop-next-receipt")
            if suppressReceipt { try ResearchTrace.record("injected_receipt_drop", fields: receipt.merging(["injected": true]) { _, new in new }, durable: true) }
            #else
            let suppressReceipt = false
            #endif
            DispatchQueue.main.async {
                let session = WCSession.default
                if !suppressReceipt && !session.outstandingUserInfoTransfers.contains(where: {
                    $0.userInfo["command"] as? String == "chunk_receipt" &&
                    $0.userInfo["session_id"] as? String == receipt["session_id"] as? String &&
                    ChunkIntegrity.matches($0.userInfo, receipt)
                }) { session.transferUserInfo(receipt) }
            }
            ResearchSync.shared.schedule()
            emit(["type": "file", "name": file.fileURL.lastPathComponent])
        } catch {
            emit(["type": "error", "message": "原始資料儲存失敗：\(error.localizedDescription)"])
        }
    }
}

// Account credentials and disk-backed uploads stay native, outside Flutter preferences.
final class ResearchSync: NSObject, URLSessionDataDelegate {
    static let shared = ResearchSync()
    static let endpoint = "https://service.cocotoget.com/index.php"
    private let queue = DispatchQueue(label: "smoking.account.upload")
    private let monitor = NWPathMonitor()
    private var online = false, wifi = false
    private var responses: [Int: Data] = [:]
    private var inflight = Set<String>()
    private var binarySupported = false
    private var capabilityCheckInFlight = false
    private var capabilityCheckedAt = Date.distantPast
    private func checkBinarySupport() {
        guard !binarySupported, !capabilityCheckInFlight, Date().timeIntervalSince(capabilityCheckedAt) > 60 else { return }
        capabilityCheckInFlight = true; capabilityCheckedAt = Date()
        request(op: "status", body: nil) { result in
            self.queue.async {
                self.capabilityCheckInFlight = false
                if case .success(let response) = result {
                    self.binarySupported = (response["raw_formats"] as? [String])?.contains("SMKRAW03") == true
                    if self.binarySupported { self.scan() }
                }
            }
        }
    }
    var backgroundCompletion: (() -> Void)?
    var onChange: (() -> Void)?
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("WatchRecordings", isDirectory: true)
    private var jobs: [String: [String: Any]] { get { UserDefaults.standard.dictionary(forKey: "research_upload_jobs_v1") as? [String: [String: Any]] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "research_upload_jobs_v1") } }
    private var cellular: Bool { UserDefaults.standard.bool(forKey: "research_cellular") }
    private lazy var uploads: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "com.smoking.research.upload.v1")
        config.sessionSendsLaunchEvents = true; config.isDiscretionary = false
        config.allowsCellularAccess = true // Per-request policy applies when each task is created.
        config.timeoutIntervalForResource = 86400
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    private let keyQuery: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "smoking.account.v1", kSecAttrAccount as String: "current"]
    func credentials() -> [String: Any]? {
        var query = keyQuery; query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
    private func saveCredentials(_ value: [String: Any]?) throws {
        guard let value else { SecItemDelete(keyQuery as CFDictionary); return }
        let data = try JSONSerialization.data(withJSONObject: value)
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var result = SecItemUpdate(keyQuery as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound { var item = keyQuery; item.merge(attributes) { _, new in new }; result = SecItemAdd(item as CFDictionary, nil) }
        guard result == errSecSuccess else { throw NSError(domain: "Keychain", code: Int(result), userInfo: [NSLocalizedDescriptionKey: "登入憑證儲存失敗"]) }
    }
    override init() {
        super.init()
        monitor.pathUpdateHandler = { [weak self] path in self?.queue.async { guard let self else { return }; self.online = path.status == .satisfied; self.wifi = path.usesInterfaceType(.wifi); self.scan() } }
        monitor.start(queue: queue)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in self?.schedule() }
    }
    func activate() { queue.async { _ = self.uploads; self.scan() } }
    func schedule() { queue.async { self.scan() } }
    func state() -> [String: Any] {
        var result: [String: Any] = ["cellular": cellular, "background_enabled": false]
        if let c = credentials(), let u = c["user"] { result["user"] = u }
        result["needs_login"] = UserDefaults.standard.bool(forKey: "research_needs_login")
        return result
    }
    func records() throws -> [[String: Any]] {
        let owner = ResearchAccountIdentity.id((credentials()?["user"] as? [String: Any])?["id"])
        var merged: [String: [String: Any]] = [:]
        if let owner, let data = UserDefaults.standard.data(forKey: "research_server_history_data_" + owner), let cached = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for r in cached { guard let id = r["id"] as? String, String(describing: r["account_id"] ?? "") == owner else { continue }
                var item = r["summary"] as? [String: Any] ?? [:]
                item["session_id"] = id; item["account_id"] = owner; item["record_source"] = r["source"]
                item["collection_id"] = r["collection_id"] ?? id
                item["server_annotation"] = r["annotation"]; item["upload_state"] = "uploaded"; merged[id] = item
            }
        }
        for r in try ResearchStorage(directory: directory).records() {
            guard let id = r["session_id"] as? String else { continue }
            var item = merged[id] ?? [:]; item.merge(r) { _, new in new }; merged[id] = item
        }
        return merged.values.sorted { ($0["start_unix_s"] as? Double ?? $0["created_unix_s"] as? Double ?? 0) > ($1["start_unix_s"] as? Double ?? $1["created_unix_s"] as? Double ?? 0) }.filter { record in
            guard let id = record["account_id"] as? String else { return true }
            return id == owner
        }.map { record in
            var r = record; if let id = record["session_id"] as? String, let job = jobs[id] { r["upload_state"] = job["state"]; r["upload_error"] = job["error"] }
            return r
        }
    }
    func settings(_ enabled: Bool) {
        queue.async {
            UserDefaults.standard.set(enabled, forKey: "research_cellular")
            self.uploads.getAllTasks { tasks in
                for task in tasks where task.state == .running { task.cancel() }
                self.queue.async { self.scan() }
            }
        }
    }
    func saveRecord(_ record: [String: Any], claim: Bool) throws {
        guard let raw = record["session_id"] as? String, let uuid = UUID(uuidString: raw) else { throw failure("錄製編號錯誤") }
        let id = uuid.uuidString, storage = ResearchStorage(directory: directory)
        let old = try storage.records().first { $0["session_id"] as? String == id }
        let user = credentials()?["user"] as? [String: Any], owner = ResearchAccountIdentity.id(user?["id"])
        if claim && owner == nil { throw failure("登入憑證無效，請重新登入後再確認歸屬") }
        if let previous = old?["account_id"] as? String, previous != owner { throw failure("此錄製屬於其他帳號") }
        if old != nil && old?["account_id"] == nil && !claim { throw failure("既有錄製需要確認歸屬，未套用新設定") }
        var value = old ?? [:]
        value.merge(record) { _, new in new }
        for key in ["file_name", "file_error", "storage_error", "upload_state", "upload_error", "sample_count", "sampling_hz", "start_unix_s", "end_unix_s"] { value.removeValue(forKey: key) }
        value["session_id"] = id
        if let owner { value["account_id"] = owner; value["participant_id"] = user?["participant_id"] }
        else { value.removeValue(forKey: "account_id"); value["participant_id"] = "" }
        value["collection_id"] = value["collection_id"] ?? id
        value["collection_mode"] = "manual"
        if claim && value["record_source"] == nil { value["record_source"] = value["activity"] as? String == "simulated_straw" ? "simulation" : "unknown" }
        try storage.save(value)
        try storage.propagateCollectionProfile(value)
        schedule()
    }
    private func failure(_ message: String) -> NSError { NSError(domain: "ResearchAccount", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    private var revocationQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "smoking.account.v1", kSecAttrAccount as String: "revocations"]
    }
    private func revocations() -> [String] {
        var query = revocationQuery; query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let tokens = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return tokens
    }
    private func saveRevocations(_ tokens: [String]) throws {
        let data = try JSONSerialization.data(withJSONObject: tokens)
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(revocationQuery as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { var item = revocationQuery; item.merge(attrs) { _, new in new }; status = SecItemAdd(item as CFDictionary, nil) }
        guard status == errSecSuccess else { throw failure("登出排程儲存失敗") }
    }
    private func flushRevocations() {
        guard online else { return }
        for token in revocations() {
            var req = URLRequest(url: URL(string: Self.endpoint + "?op=logout")!)
            req.httpMethod = "POST"; req.httpBody = Data("{}".utf8); req.timeoutInterval = 15
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req) { _, response, _ in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 || status == 401 { self.queue.async { try? self.saveRevocations(self.revocations().filter { $0 != token }) } }
            }.resume()
        }
    }

    func request(op: String, body: [String: Any]?, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        if op == "logout" {
            queue.async {
                do {
                    if let token = self.credentials()?["token"] as? String { try self.saveRevocations(Array(Set(self.revocations() + [token]))) }
                    try self.saveCredentials(nil)
                    UserDefaults.standard.set(false, forKey: "research_needs_login")
                    self.uploads.getAllTasks { $0.forEach { $0.cancel() } }
                    self.flushRevocations(); completion(.success(["ok": true])); self.onChange?()
                } catch { completion(.failure(error)) }
            }; return
        }
        if op == "local-stop" {
            queue.async {
                do {
                    guard let id = body?["session_id"] as? String else { throw self.failure("缺少錄製編號") }
                    let storage = ResearchStorage(directory: self.directory)
                    if var r = try storage.records().first(where: { $0["session_id"] as? String == id }) {
                        let owner = ResearchAccountIdentity.id((self.credentials()?["user"] as? [String: Any])?["id"])
                        guard (r["account_id"] as? String) == owner else { throw self.failure("錄製不屬於目前帳號") }
                        r["stop_reason"] = body?["stop_reason"] ?? "unknown"; try storage.save(r)
                    }
                    self.scan(); completion(.success(["ok": true]))
                } catch { completion(.failure(error)) }
            }; return
        }
        guard ["register", "resend", "verify", "login", "forgot", "reset", "logout", "list", "status"].contains(op) else { completion(.failure(failure("未知帳號操作"))); return }
        let requestToken = credentials()?["token"] as? String
        var request = URLRequest(url: URL(string: Self.endpoint + "?op=" + op)!)
        request.timeoutInterval = 25; request.setValue("ios", forHTTPHeaderField: "X-App-Client")
        if let token = credentials()?["token"] as? String { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body { request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error { completion(.failure(error)); return }
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                UserDefaults.standard.set(true, forKey: "research_needs_login")
                if op == "logout" { self.queue.async { try? self.saveCredentials(nil); self.uploads.getAllTasks { $0.forEach { $0.cancel() } }; completion(.success(["ok": true])); self.onChange?() }; return }
            }
            guard (200..<300).contains(status) else { completion(.failure(self.failure(json["error"] as? String ?? "網站暫時無法使用"))); return }
            self.queue.async {
                do {
                    if !["login", "register", "resend", "verify", "forgot", "reset"].contains(op), self.credentials()?["token"] as? String != requestToken { throw self.failure("帳號已變更，請重新整理") }
                    var result = json
                    if op == "list", let records = json["records"] as? [[String: Any]], let owner = ResearchAccountIdentity.id((self.credentials()?["user"] as? [String: Any])?["id"]) {
                        if let user = json["user"] as? [String: Any], var credentials = self.credentials() {
                            credentials["user"] = user; try self.saveCredentials(credentials)
                        }
                        // JSON nulls cannot be persisted in UserDefaults property lists.
                        let data = try JSONSerialization.data(withJSONObject: records)
                        UserDefaults.standard.set(data, forKey: "research_server_history_data_" + owner)
                    }
                    if op == "login" {
                        guard let token = json["token"] as? String, let user = json["user"] as? [String: Any] else { throw self.failure("登入回應無效") }
                        try self.saveCredentials(["token": token, "user": user]); result.removeValue(forKey: "token")
                        UserDefaults.standard.set(false, forKey: "research_needs_login"); self.scan()
                    }
                    if op == "logout" { try self.saveCredentials(nil); self.uploads.getAllTasks { $0.forEach { $0.cancel() } } }
                    completion(.success(result))
                    // A history read must not trigger another history read.
                    if op == "login" || op == "logout" { self.onChange?() }
                } catch { completion(.failure(error)) }
            }
        }.resume()
    }
    private func scan() {
        flushRevocations()
        guard online, wifi || cellular, let c = credentials(), let token = c["token"] as? String,
              let owner = ResearchAccountIdentity.id((c["user"] as? [String: Any])?["id"]),
              !UserDefaults.standard.bool(forKey: "research_needs_login") else { return }
        uploads.getAllTasks { tasks in
            self.queue.async {
                guard self.credentials()?["token"] as? String == token else { return }
                let active = Set(tasks.filter { $0.state == .running || $0.state == .suspended }.compactMap { $0.taskDescription }).union(self.inflight)
                guard let records = try? ResearchStorage(directory: self.directory).records() else { return }
                for r in records {
                    guard r["account_id"] as? String == owner, let id = r["session_id"] as? String,
                          let name = r["file_name"] as? String, r["file_error"] == nil, r["storage_error"] == nil else { continue }
                    let key = owner + ":" + id, old = self.jobs[id] ?? [:]
                    guard !active.contains(key), old["state"] as? String != "uploaded", old["state"] as? String != "error",
                          (old["next"] as? Double ?? 0) <= Date().timeIntervalSince1970 else { continue }
                    do {
                        // Older servers cannot parse binary. Keep original bytes locally until the server upgrade.
                        if name.hasSuffix(".bin"), !self.binarySupported { self.checkBinarySupport(); continue }
                        let raw = self.directory.appendingPathComponent(name)
                        let spool = self.directory.appendingPathComponent("Uploads", isDirectory: true)
                        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: true)
                        let bodyURL = spool.appendingPathComponent(id + ".multipart")
                        let boundary = "Research-" + UUID().uuidString
                        var context: [String: Any] = ["mode": "manual", "source": r["record_source"] ?? "unknown", "collection_id": r["collection_id"] ?? id,
                            "dominant_hand": r["dominant_hand"] ?? "", "wearing_wrist": r["wearing_wrist"] ?? "", "start_reason": r["start_reason"] ?? "unknown", "stop_reason": r["stop_reason"] ?? "unknown"]
                        for key in ["diagnostics", "chunk_index", "chunk_seconds", "app_version", "requested_hz", "sensor_requested_hz", "sampling_method", "watch_model", "watch_os", "software_revision", "sensor_source", "acceleration_unit", "angular_velocity_unit", "coordinate_frame", "trial_id", "trial_condition", "planned_duration_s", "sha256", "bytes", "received_unix_s"] {
                            if let value = r[key] { context[key] = value }
                        }
                        context["coverage"] = ["start": r["start_unix_s"] ?? 0, "end": r["end_unix_s"] ?? 0, "sequence_gaps": r["sequence_gaps"] ?? 0]
                        let json = try JSONSerialization.data(withJSONObject: context)
                        try Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"context\"\r\n\r\n".utf8).write(to: bodyURL)
                        let output = try FileHandle(forWritingTo: bodyURL); defer { try? output.close() }
                        try output.seekToEnd(); try output.write(contentsOf: json)
                        try output.write(contentsOf: Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"raw\"; filename=\"\(raw.lastPathComponent)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
                        let input = try FileHandle(forReadingFrom: raw); defer { try? input.close() }
                        while let data = try input.read(upToCount: 65536), !data.isEmpty { try output.write(contentsOf: data) }
                        try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8)); try output.synchronize()
                        var req = URLRequest(url: URL(string: Self.endpoint + "?op=upload")!); req.httpMethod = "POST"; req.allowsCellularAccess = self.cellular
                        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
                        let task = self.uploads.uploadTask(with: req, fromFile: bodyURL); task.taskDescription = key
                        var jobs = self.jobs; jobs[id] = ["state": "uploading", "attempt": old["attempt"] ?? 0, "owner": owner]; self.jobs = jobs; self.inflight.insert(key); task.resume()
                    } catch { var jobs = self.jobs; jobs[id] = ["state": "error", "error": error.localizedDescription, "owner": owner]; self.jobs = jobs }
                }
                self.onChange?()
            }
        }
    }
    func retry() { queue.async { var jobs = self.jobs; for (id, var value) in jobs where value["state"] as? String != "uploaded" { value["state"] = "pending"; value["next"] = 0; jobs[id] = value }; self.jobs = jobs; self.scan() } }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { queue.async { self.responses[dataTask.taskIdentifier, default: Data()].append(data) } }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async {
            guard let key = task.taskDescription, let id = key.split(separator: ":").last.map(String.init) else { return }
            self.inflight.remove(key)
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            let data = self.responses.removeValue(forKey: task.taskIdentifier)
            let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            var jobs = self.jobs, value = jobs[id] ?? [:]
            if error == nil && (200..<300).contains(status) && reply?["id"] as? String == id {
                #if RESEARCH_DIAGNOSTICS
                try? ResearchTrace.record("server_uploaded", fields: ["session_id": id], durable: true)
                #endif
                value["state"] = "uploaded"; value.removeValue(forKey: "error") }
            else if status == 401 {
                value["state"] = "needs_login"
                let currentOwner = ResearchAccountIdentity.id((self.credentials()?["user"] as? [String: Any])?["id"])
                if key.hasPrefix((currentOwner ?? "-") + ":") { UserDefaults.standard.set(true, forKey: "research_needs_login") }
            }
            else if (400..<500).contains(status) && status != 429 { value["state"] = "error"; value["error"] = reply?["error"] ?? "資料需檢查" }
            else {
                let attempt = (value["attempt"] as? Int ?? 0) + 1; let delay = min(3600.0, pow(2, Double(min(attempt, 8))) * 15)
                value["state"] = "pending"; value["attempt"] = attempt; value["next"] = Date().timeIntervalSince1970 + delay
                self.queue.asyncAfter(deadline: .now() + delay) { self.scan() }
            }
            jobs[id] = value; self.jobs = jobs
            try? FileManager.default.removeItem(at: self.directory.appendingPathComponent("Uploads/" + id + ".multipart"))
            self.onChange?()
        }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { self.backgroundCompletion?(); self.backgroundCompletion = nil }
    }
}

// Foundation-only storage, also exercised independently of Flutter and WCSession.
enum ResearchAccountIdentity {
    static func id(_ value: Any?) -> String? {
        let raw: String
        if let text = value as? String { raw = text }
        else if let number = value as? NSNumber { raw = number.stringValue }
        else { return nil }
        guard !raw.isEmpty, raw.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              let number = Int64(raw), number > 0 else { return nil }
        return String(number)
    }
}

final class ResearchStorage {
    let directory: URL
    private var metadataDirectory: URL { directory.appendingPathComponent("Research", isDirectory: true) }
    private var summaryCache: [String: (Date, Int, [String: Any])] = [:]
    init(directory: URL) { self.directory = directory }
    private func failure(_ message: String) -> NSError {
        NSError(domain: "ResearchStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    private func validID(_ id: String) throws -> String {
        guard let uuid = UUID(uuidString: id) else { throw failure("錄製編號無效。") }
        return uuid.uuidString
    }
    func save(_ record: [String: Any]) throws {
        guard let rawID = record["session_id"] as? String else { throw failure("缺少錄製編號。") }
        let id = try validID(rawID)
        try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
        // Annotation updates must retain immutable sensor/ownership context.
        var canonical: [String: Any] = [:]
        if let previous = try? Data(contentsOf: metadataDirectory.appendingPathComponent(id + ".json")),
           let value = try? JSONSerialization.jsonObject(with: previous) as? [String: Any] { canonical = value }
        canonical.merge(record) { _, new in new }
        canonical["session_id"] = id
        // File availability and summaries are derived from current RAW, never trusted from JSON.
        for key in ["file_name", "file_error", "storage_error", "sample_count", "sampling_hz", "start_unix_s", "end_unix_s", "file_modified_unix_s", "upload_state", "upload_error"] { canonical.removeValue(forKey: key) }
        let data = try JSONSerialization.data(withJSONObject: canonical, options: [.sortedKeys])
        try data.write(to: metadataDirectory.appendingPathComponent(id + ".json"), options: .atomic)
    }
    /// Integrity validation, durable file storage and metadata all precede acknowledgement.
    func receive(url source: URL, metadata: [String: Any]) throws -> [String: Any] {
        let id = try validID(source.deletingPathExtension().lastPathComponent)
        let col = try validID(metadata["collection_id"] as? String ?? id)
        if let claimed = metadata["session_id"] as? String, try validID(claimed) != id { throw failure("區塊編號不符") }
        let fingerprint = try ChunkIntegrity.fingerprint(source)
        if (metadata["schema"] as? Int ?? 1) >= 2, !ChunkIntegrity.matches(metadata, fingerprint) { throw failure("區塊雜湊或長度不符") }
        _ = try Self.summarize(url: source, expectedID: id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(id + (try MotionBinary.isBinary(source) ? ".bin" : ".csv"))
        let alternate = directory.appendingPathComponent(id + (destination.pathExtension == "bin" ? ".csv" : ".bin"))
        guard !FileManager.default.fileExists(atPath: alternate.path) else { throw failure("Recording format conflict") }
        if FileManager.default.fileExists(atPath: destination.path) {
            guard ChunkIntegrity.matches(try ChunkIntegrity.fingerprint(destination), fingerprint) else { throw failure("相同編號已有不同資料") }
        } else {
            let staging = directory.appendingPathComponent(UUID().uuidString + ".receiving")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: source, to: staging)
            let file = try FileHandle(forWritingTo: staging)
            defer { try? file.close() }
            try file.synchronize(); try file.close()
            try FileManager.default.moveItem(at: staging, to: destination)
        }
        let records = try self.records()
        var record = records.first { $0["session_id"] as? String == id } ?? ["session_id": id]
        guard record["storage_error"] == nil else { throw failure("既有區塊資訊損毀") }
        if let previous = record["collection_id"] as? String, previous != col { throw failure("收集編號衝突") }
        record["collection_id"] = col; record["transport_verified"] = true
        for key in ["chunk_index", "chunk_seconds", "requested_hz", "sensor_requested_hz", "sampling_method", "watch_model", "watch_os", "app_version", "software_revision", "sensor_source", "acceleration_unit", "angular_velocity_unit", "coordinate_frame", "trial_id", "trial_condition", "planned_duration_s", "diagnostics", "stop_reason"] {
            if let value = metadata[key] { record[key] = value }
        }
        record.merge(fingerprint) { _, new in new }
        record["received_unix_s"] = record["received_unix_s"] ?? Date().timeIntervalSince1970
        // Bind through the original collection draft, never through the currently logged-in user.
        if id != col, let root = records.first(where: { $0["session_id"] as? String == col && $0["storage_error"] == nil }) {
            try inheritProfile(root, into: &record)
        }
        try save(record)
        // Atomic JSON replacement plus a synchronized handle before acknowledging.
        let savedMetadata = try FileHandle(forWritingTo: metadataDirectory.appendingPathComponent(id + ".json"))
        defer { try? savedMetadata.close() }
        try savedMetadata.synchronize(); try savedMetadata.close()
        var receipt = fingerprint; receipt["command"] = "chunk_receipt"; receipt["session_id"] = id
        return receipt
    }
    private func inheritProfile(_ root: [String: Any], into record: inout [String: Any]) throws {
        if let owner = record["account_id"] as? String, owner != root["account_id"] as? String { throw failure("區塊帳號衝突") }
        for key in ["account_id", "participant_id", "dominant_hand", "wearing_wrist", "record_source", "collection_mode", "start_reason"] {
            if let value = root[key] { record[key] = value }
        }
    }
    func propagateCollectionProfile(_ root: [String: Any]) throws {
        guard let col = root["session_id"] as? String, root["collection_id"] as? String == col else { return }
        for var record in try records() where record["collection_id"] as? String == col && record["session_id"] as? String != col && record["transport_verified"] as? Bool == true {
            try inheritProfile(root, into: &record); try save(record)
        }
    }
    func records() throws -> [[String: Any]] {
        try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
        var records: [String: [String: Any]] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: metadataDirectory, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            guard let uuid = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            let id = uuid.uuidString
            do {
                guard var record = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                      record["session_id"] as? String == id else { throw failure("標注內容無效。") }
                record["session_id"] = id
                records[id] = record
            } catch {
                records[id] = ["session_id": id, "storage_error": "標注讀取失敗，請重新確認：\(error.localizedDescription)"]
            }
        }
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) where ["csv", "bin"].contains(url.pathExtension) {
            guard let uuid = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            let id = uuid.uuidString
            var record = records[id] ?? ["session_id": id]
            record["file_name"] = url.lastPathComponent
            do {
                let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let date = values.contentModificationDate ?? .distantPast, size = values.fileSize ?? 0
                let summary: [String: Any]
                if let cached = summaryCache[id], cached.0 == date, cached.1 == size { summary = cached.2 }
                else {
                    let cacheDir = directory.appendingPathComponent("SummaryIndex")
                    let cacheURL = cacheDir.appendingPathComponent(url.lastPathComponent + ".json")
                    let cached = (try? Data(contentsOf: cacheURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    if let cached, cached["version"] as? Int == 1, cached["mtime"] as? Double == date.timeIntervalSince1970, cached["size"] as? Int == size, let value = cached["summary"] as? [String: Any] {
                        summary = value
                    } else {
                        summary = try Self.summarize(url: url, expectedID: id)
                        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                        if let data = try? JSONSerialization.data(withJSONObject: ["version": 1, "mtime": date.timeIntervalSince1970, "size": size, "summary": summary]) { try? data.write(to: cacheURL, options: .atomic) }
                    }
                    summaryCache[id] = (date, size, summary)
                }
                record.merge(summary) { _, new in new }
                record["file_modified_unix_s"] = date.timeIntervalSince1970
            } catch { record["file_error"] = "原始資料需檢查：\(error.localizedDescription)" }
            records[id] = record
        }
        return records.values.sorted {
            ($0["start_unix_s"] as? Double ?? $0["created_unix_s"] as? Double ?? 0) >
            ($1["start_unix_s"] as? Double ?? $1["created_unix_s"] as? Double ?? 0)
        }
    }
    static func summarize(url: URL, expectedID: String) throws -> [String: Any] {
        if try MotionBinary.isBinary(url) { return try MotionBinary.summary(url, id: expectedID) }
        func invalid(_ message: String) -> NSError {
            NSError(domain: "ResearchCSV", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let header = "session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s"
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var pending = Data(), hasHeader = false, count = 0, gaps = 0
        var firstWall = 0.0, lastWall = 0.0, firstUptime = 0.0, lastUptime = 0.0
        var previousSequence: Int?
        func consume(_ lineData: Data) throws {
            guard var line = String(data: lineData, encoding: .utf8) else { throw invalid("編碼錯誤") }
            if line.hasSuffix("\r") { line.removeLast() }
            if !hasHeader {
                guard line == header else { throw invalid("欄位格式不符") }
                hasHeader = true; return
            }
            if line.isEmpty { throw invalid("空白資料列") }
            let columns = line.split(separator: ",", omittingEmptySubsequences: false)
            guard columns.count == 10, String(columns[0]).uppercased() == expectedID.uppercased(),
                  let sequence = Int(columns[1]), sequence >= 0 else { throw invalid("資料列或錄製編號不符") }
            let numeric = columns.dropFirst(2).compactMap { Double($0) }
            guard numeric.count == 8, numeric.allSatisfy({ $0.isFinite }) else { throw invalid("數值缺失或無效") }
            let wall = numeric[0], uptime = numeric[1]
            if let previous = previousSequence {
                guard sequence > previous, uptime > lastUptime, wall > lastWall else { throw invalid("重複或倒序樣本") }
                gaps += sequence - previous - 1
            } else {
                firstWall = wall; firstUptime = uptime; gaps = sequence
            }
            previousSequence = sequence; lastWall = wall; lastUptime = uptime; count += 1
        }
        while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
            pending.append(chunk)
            let parts = pending.split(separator: 10, omittingEmptySubsequences: false)
            for line in parts.dropLast() { try consume(Data(line)) }
            pending = Data(parts.last ?? Data.SubSequence())
            guard pending.count < 65536 else { throw invalid("資料列過長") }
        }
        if !pending.isEmpty { try consume(pending) }
        guard hasHeader, count > 0 else { throw invalid("沒有感測樣本") }
        var result: [String: Any] = ["start_unix_s": firstWall, "end_unix_s": lastWall,
                                    "sample_count": count, "sequence_gaps": gaps]
        if count > 1 { result["sampling_hz"] = Double(count - 1) / (lastUptime - firstUptime) }
        return result
    }
    func csvURL(_ raw: URL) throws -> URL {
        try MotionBinary.csv(raw, destination: directory.appendingPathComponent("Exports/CSV").appendingPathComponent(raw.deletingPathExtension().lastPathComponent + ".csv"), id: raw.deletingPathExtension().lastPathComponent)
    }
    func exportCollection(id rawID: String) throws -> [URL] {
        let col = try validID(rawID)
        let chunks = try records().filter { ($0["collection_id"] as? String ?? $0["session_id"] as? String) == col && $0["file_name"] != nil }
            .sorted { ($0["chunk_index"] as? Int ?? 0) < ($1["chunk_index"] as? Int ?? 0) }
        guard !chunks.isEmpty, chunks.allSatisfy({ $0["file_error"] == nil && $0["storage_error"] == nil && ($0["sample_count"] as? Int ?? 0) > 0 }),
              chunks.allSatisfy({ $0["account_id"] as? String == chunks[0]["account_id"] as? String }) else { throw failure("收集資料缺失、損毀或帳號不一致") }
        let exportDir = directory.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let manifestURL = exportDir.appendingPathComponent(col + "_manifest.json")
        var entries: [[String: Any]] = [], urls: [URL] = []
        for record in chunks {
            let raw = directory.appendingPathComponent(record["file_name"] as! String)
            let fingerprint = try ChunkIntegrity.fingerprint(raw)
            if record["transport_verified"] as? Bool == true, !ChunkIntegrity.matches(record, fingerprint) { throw failure("原始檔內容已變更") }
            var metadata: [String: Any] = ["collection_id": col]
            for key in ["chunk_index", "chunk_seconds", "app_version", "participant_id", "dominant_hand", "wearing_wrist", "requested_hz", "sensor_requested_hz", "sampling_method", "watch_model", "watch_os", "software_revision", "sensor_source", "acceleration_unit", "angular_velocity_unit", "coordinate_frame", "trial_id", "trial_condition", "planned_duration_s", "record_source", "diagnostics", "stop_reason", "received_unix_s"] {
                if let value = record[key] { metadata[key] = value }
            }
            let csv = try csvURL(raw)
            let exportedFingerprint = try ChunkIntegrity.fingerprint(csv)
            if csv != raw { metadata["source_sha256"] = fingerprint["sha256"]; metadata["source_format"] = "SMKRAW03" }
            entries.append(["raw": csv.lastPathComponent, "sha256": exportedFingerprint["sha256"]!, "metadata": metadata]); urls.append(csv)
        }
        try JSONSerialization.data(withJSONObject: ["schema_version": 1, "chunks": entries], options: [.prettyPrinted, .sortedKeys]).write(to: manifestURL, options: .atomic)
        #if RESEARCH_DIAGNOSTICS
        if FileManager.default.fileExists(atPath: ResearchTrace.url.path) { urls.append(ResearchTrace.url) }
        let watchDiagnostics = directory.appendingPathComponent("WatchDiagnostics")
        if let traces = try? FileManager.default.contentsOfDirectory(at: watchDiagnostics, includingPropertiesForKeys: nil) {
            urls.append(contentsOf: traces.filter { $0.pathExtension == "jsonl" })
        }
        #endif
        return [manifestURL] + urls
    }
    func export(id rawID: String, sessionCSV: String, annotationsCSV: String) throws -> [URL] {
        let id = try validID(rawID)
        guard let record = try records().first(where: { $0["session_id"] as? String == id }),
              record["annotation_confirmed"] as? Bool == true,
              let quality = record["quality"] as? String, ["conforming", "nonconforming"].contains(quality),
              record["file_error"] == nil, record["storage_error"] == nil,
              (record["sample_count"] as? Int ?? 0) > 0,
              let rawName = record["file_name"] as? String else { throw failure("請等待完整檔案並完成標注。") }
        let exports = directory.appendingPathComponent("Exports", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let sessionURL = exports.appendingPathComponent(id + "_session.csv")
        let annotationURL = exports.appendingPathComponent(id + "_annotations.csv")
        try Data(sessionCSV.utf8).write(to: sessionURL, options: .atomic)
        try Data(annotationsCSV.utf8).write(to: annotationURL, options: .atomic)
        return [try csvURL(directory.appendingPathComponent(rawName)), sessionURL, annotationURL]
    }
}
