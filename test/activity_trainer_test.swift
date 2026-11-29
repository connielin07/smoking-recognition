import CryptoKit
import Foundation

@main struct ActivityTrainerTests {
  static func main() throws {
    func row(_ x: Double) -> [Double] { Array(repeating: x, count: 36) }
    let model = try ActivityKNN(
      features: [row(-1), row(1), row(-1), row(1)], labels: [2, 1, 0, 0])
    precondition(model.predict(row(0)) == 0, "Stable equal distances and smallest vote tie")
    let constant = try ActivityKNN(features: [row(2), row(2), row(2)], labels: [1, 1, 2])
    precondition(constant.scale.allSatisfy { $0 == 1 })
    let restored = try JSONDecoder().decode(ActivityKNN.self, from: JSONEncoder().encode(model))
    precondition(restored.predict(row(0)) == model.predict(row(0)))
    let scores = ActivityScores(truth: [1, 1, 2], prediction: [2, 2, 2])
    precondition(
      scores.f1[1] == 0 && scores.precision[1] == nil && scores.recall[1] == 0
        && scores.f1[8] == nil)
    let source: [[Double]] = (0..<100).map { i in
      let n = Double(i)
      return [n, 1_700_000_000 + n / 60, n / 60, n, n, n, n, n, n, i < 50 ? 1.0 : 2.0]
    }
    let features = ActivityTrainer.features(source[0..<100])
    precondition(
      abs(features[0] - 49.5) < 1e-12 && features[2] == 99 && features[3] == 0 && features[4] == 99)
    precondition(abs(features[5] - 841.6666666666666) < 1e-10)
    let trial = ActivityTrial(subject: 1, trial: 1, session_id: "original-uuid", rows: source)
    let d = ActivityDataset(
      version: 1, ws: 100, sp: 50, trials: [trial],
      reference: ActivityReference(features: [], predictions: [], sample_predictions: []),
      warnings: [])
    let windows = try ActivityTrainer.windows(d)
    precondition(
      windows.count == 1 && windows[0].gt == 1 && windows[0].start_row == 1
        && windows[0].end_row == 100)
    do {
      _ = try ActivityTrainer.windows(d, cancelled: { true })
      fatalError("Cancellation ignored")
    } catch {}
    let trials = [trial, ActivityTrial(subject: 2, trial: 1, session_id: "second", rows: source)]
    let valid = ActivityDataset(
      version: 1, ws: 100, sp: 50, trials: trials, reference: d.reference, warnings: [])
    let payload = String(data: try JSONEncoder().encode(valid), encoding: .utf8)!
    let hash = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    let envelope = try JSONEncoder().encode(ActivityEnvelope(payload: payload, sha256: hash))
    let decoded = try ActivityTrainer.decode(envelope)
    precondition(decoded.0.trials.count == 2)
    let damaged = try JSONEncoder().encode(ActivityEnvelope(payload: payload + " ", sha256: hash))
    do {
      _ = try ActivityTrainer.decode(damaged)
      fatalError("Hash corruption accepted")
    } catch {}
    print(
      "Native tests passed: features, GT ties, KNN ties, zero variance, F1, cancellation, reload, integrity"
    )
    if CommandLine.arguments.count > 1 {
      let (dataset, id) = try ActivityTrainer.decode(
        Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
      let evaluation = try ActivityTrainer.evaluate(
        dataset, id: id, runtime: "macOS native acceptance", progress: { print($0) })
      print(
        "Actual data: windows=\(evaluation.windows.count), mismatches=\(evaluation.prediction_mismatches), max feature error=\(evaluation.feature_max_error), parity=\(evaluation.parity_passed)"
      )
      if CommandLine.arguments.count > 2 {
        try JSONEncoder().encode(evaluation).write(
          to: URL(fileURLWithPath: CommandLine.arguments[2]))
      }
      precondition(evaluation.parity_passed)
    }
  }
}
