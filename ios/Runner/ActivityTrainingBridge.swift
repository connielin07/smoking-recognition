#if RESEARCH_DIAGNOSTICS
  import Flutter
  import UIKit
  import UniformTypeIdentifiers

  final class ActivityTrainingBridge: NSObject, FlutterStreamHandler, UIDocumentPickerDelegate {
    static let shared = ActivityTrainingBridge()
    private let worker = DispatchQueue(label: "smoking.activity.training", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false
    private var busy = false
    private var progress = "尚未匯入資料"
    private var eventSink: FlutterEventSink?
    private var pickerResult: FlutterResult?
    private let root = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("ActivityTraining", isDirectory: true)
    private let stateLock = NSLock()
    private var stateStorage: [String: String] = [:]
    private var state: [String: String] {
      get {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stateStorage
      }
      set {
        stateLock.lock()
        stateStorage = newValue
        stateLock.unlock()
      }
    }
    private var stateURL: URL { root.appendingPathComponent("state.json") }
    private func isCancelled() -> Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }
    private func setCancelled(_ value: Bool) {
      lock.lock()
      cancelled = value
      lock.unlock()
    }
    private func write<T: Encodable>(_ value: T, to url: URL) throws {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
    private func saveState() throws { try write(state, to: stateURL) }
    func register(messenger: FlutterBinaryMessenger) {
      if let data = try? Data(contentsOf: stateURL),
        let saved = try? JSONDecoder().decode([String: String].self, from: data)
      {
        state = saved
      }
      progress = state["dataset_id"] == nil ? "尚未匯入資料" : "已載入先前資料"
      FlutterMethodChannel(name: "smoking/activity_training", binaryMessenger: messenger)
        .setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) }
      FlutterEventChannel(name: "smoking/activity_training_progress", binaryMessenger: messenger)
        .setStreamHandler(self)
      // Research-only physical acceptance hook: same import/evaluate/save paths as UI.
      let args = ProcessInfo.processInfo.arguments
      if let i = args.firstIndex(of: "--activity-validate"), i + 1 < args.count {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
          .appendingPathComponent(args[i + 1])
        perform(result: { _ in }) {
          let summary = try self.importData(url)
          let evaluation = try self.evaluate()
          _ = try self.trainDefault()
          return ["import": summary, "evaluation": evaluation]
        }
      } else if args.contains("--activity-verify-model") {
        perform(result: { _ in }) {
          let report = try self.verifyModel()
          try JSONSerialization.data(withJSONObject: report).write(
            to: self.root.appendingPathComponent("model_reload.json"), options: .atomic)
          return report
        }
      }
    }
    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
      -> FlutterError?
    {
      eventSink = events
      events(status())
      return nil
    }
    func onCancel(withArguments arguments: Any?) -> FlutterError? {
      eventSink = nil
      return nil
    }
    private func status() -> [String: Any] {
      var value: [String: Any] = [
        "busy": busy, "progress": progress, "dataset_id": state["dataset_id"] ?? "",
        "model_id": state["model_id"] ?? "",
      ]
      if let id = state["run_id"],
        let data = try? Data(
          contentsOf: root.appendingPathComponent("Evaluations/\(id)/result.json")),
        var result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        result.removeValue(forKey: "windows")
        result.removeValue(forKey: "sample_predictions")
        result.removeValue(forKey: "predictions")
        value["evaluation"] = result
      }
      if let id = state["dataset_id"],
        let data = try? Data(
          contentsOf: root.appendingPathComponent("Datasets/\(id)/summary.json")),
        let summary = try? JSONSerialization.jsonObject(with: data)
      {
        value["summary"] = summary
      }
      return value
    }
    private func notify(_ text: String) {
      DispatchQueue.main.async {
        self.progress = text
        self.eventSink?(self.status())
      }
    }
    private func perform(result: @escaping FlutterResult, work: @escaping () throws -> Any) {
      guard !busy else {
        result(FlutterError(code: "busy", message: "訓練工作進行中。", details: nil))
        return
      }
      busy = true
      setCancelled(false)
      progress = "處理中"
      eventSink?(status())
      worker.async {
        do {
          let value = try work()
          DispatchQueue.main.async {
            self.busy = false
            self.progress = "完成"
            self.eventSink?(self.status())
            result(value)
          }
        } catch {
          try? self.write(
            ["message": error.localizedDescription],
            to: self.root.appendingPathComponent("last_error.json"))
          DispatchQueue.main.async {
            self.busy = false
            self.progress = error.localizedDescription
            self.eventSink?(self.status())
            result(
              FlutterError(code: "training", message: error.localizedDescription, details: nil))
          }
        }
      }
    }
    private func dataset() throws -> (ActivityDataset, String) {
      guard let id = state["dataset_id"] else { throw ActivityTrainer.failure("請先匯入資料。") }
      return try ActivityTrainer.decode(
        Data(contentsOf: root.appendingPathComponent("Datasets/\(id)/dataset.json")))
    }
    private func importData(_ url: URL) throws -> [String: Any] {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      let bytes = try Data(contentsOf: url)
      let (d, id) = try ActivityTrainer.decode(bytes)
      _ = try ActivityTrainer.windows(d, cancelled: isCancelled)
      if isCancelled() { throw ActivityTrainer.failure("已取消。") }
      let target = root.appendingPathComponent("Datasets/\(id)/dataset.json")
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try bytes.write(to: target, options: .atomic)
      let summary: [String: Any] = [
        "dataset_id": id, "trials": d.trials.count, "subjects": Set(d.trials.map(\.subject)).count,
        "samples": d.trials.reduce(0) { $0 + $1.rows.count }, "warnings": d.warnings,
      ]
      try JSONSerialization.data(withJSONObject: summary).write(
        to: target.deletingLastPathComponent().appendingPathComponent("summary.json"),
        options: .atomic)
      state["dataset_id"] = id
      state.removeValue(forKey: "run_id")
      try saveState()
      return summary
    }
    private func evaluate() throws -> [String: Any] {
      let (d, id) = try dataset()
      let runtime =
        "\(UIDevice.current.model) / \(UIDevice.current.systemVersion) / app \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "unknown")"
      let evaluation = try ActivityTrainer.evaluate(
        d, id: id, runtime: runtime, cancelled: isCancelled, progress: notify)
      if isCancelled() { throw ActivityTrainer.failure("已取消。") }
      try write(
        evaluation, to: root.appendingPathComponent("Evaluations/\(evaluation.run_id)/result.json"))
      state["run_id"] = evaluation.run_id
      try saveState()
      return ["run_id": evaluation.run_id, "parity_passed": evaluation.parity_passed]
    }
    private func trainDefault() throws -> [String: Any] {
      let (d, id) = try dataset()
      notify("使用全部有效資料建立預設模型")
      let windows = try ActivityTrainer.windows(d, cancelled: isCancelled)
      let model = try ActivityKNN(features: windows.map(\.features), labels: windows.map(\.gt))
      if isCancelled() { throw ActivityTrainer.failure("已取消。") }
      let modelID = UUID().uuidString
      let saved = ActivitySavedModel(
        version: 1, model_id: modelID, dataset_id: id, ws: d.ws, sp: d.sp, model: model)
      let url = root.appendingPathComponent("Models/\(modelID)/model.json")
      try write(saved, to: url)
      let restored = try JSONDecoder().decode(ActivitySavedModel.self, from: Data(contentsOf: url))
      guard restored.model.predict(windows[0].features) == model.predict(windows[0].features) else {
        throw ActivityTrainer.failure("模型重載驗證失敗。")
      }
      state["model_id"] = modelID
      try saveState()
      return ["model_id": modelID, "windows": windows.count]
    }
    private func verifyModel() throws -> [String: Any] {
      guard let id = state["model_id"] else { throw ActivityTrainer.failure("尚無預設模型。") }
      let saved = try JSONDecoder().decode(
        ActivitySavedModel.self,
        from: Data(contentsOf: root.appendingPathComponent("Models/\(id)/model.json")))
      let (d, datasetID) = try dataset()
      guard datasetID == saved.dataset_id else { throw ActivityTrainer.failure("目前資料與保存模型不同。") }
      let windows = try ActivityTrainer.windows(d)
      return [
        "model_id": id, "dataset_id": datasetID,
        "prediction": saved.model.predict(windows[0].features), "reloaded": true,
      ]
    }
    private func presenter() -> UIViewController? {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      var vc = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(
        where: { $0.isKeyWindow })?.rootViewController
      while let presented = vc?.presentedViewController { vc = presented }
      return vc
    }
    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
      switch call.method {
      case "status": result(status())
      case "cancel":
        setCancelled(true)
        result(nil)
      case "import":
        guard !busy, pickerResult == nil, let vc = presenter() else {
          result(FlutterError(code: "busy", message: "請稍後再試。", details: nil))
          return
        }
        pickerResult = result
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: true)
        picker.delegate = self
        vc.present(picker, animated: true)
      case "evaluate": perform(result: result) { try self.evaluate() }
      case "trainDefault": perform(result: result) { try self.trainDefault() }
      case "verifyModel": perform(result: result) { try self.verifyModel() }
      case "export":
        guard !busy, let id = state["run_id"], let vc = presenter() else {
          result(FlutterError(code: "missing", message: "請先完成驗證。", details: nil))
          return
        }
        let url = root.appendingPathComponent("Evaluations/\(id)/result.json")
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
          x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 1, height: 1)
        vc.present(sheet, animated: true)
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    func documentPicker(
      _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
    ) {
      guard let callback = pickerResult else { return }
      pickerResult = nil
      guard let url = urls.first else {
        callback(nil)
        return
      }
      perform(result: callback) { try self.importData(url) }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
      pickerResult?(nil)
      pickerResult = nil
    }
  }
#endif
