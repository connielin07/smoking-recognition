import CryptoKit
import Foundation

// Foundation-only implementation, shared by native tests and the Research app.
struct ActivityTrial: Codable {
  let subject: Int
  let trial: Int
  let session_id: String
  // sequence, Unix seconds, uptime, ax, ay, az, gx, gy, gz, activity_id
  let rows: [[Double]]
}
struct ActivityReference: Codable {
  let features: [[Double]]
  let predictions: [Int]
  let sample_predictions: [[Int]]
}
struct ActivityDataset: Codable {
  let version: Int
  let ws: Int
  let sp: Int
  let trials: [ActivityTrial]
  let reference: ActivityReference
  let warnings: [String]
}
struct ActivityEnvelope: Codable {
  let payload: String
  let sha256: String
}
struct ActivityWindow: Codable {
  let trial_index: Int
  let start_row: Int
  let end_row: Int
  let subject: Int
  let gt: Int
  let features: [Double]
}
struct ActivityKNN: Codable {
  let mean: [Double]
  let scale: [Double]
  let features: [[Double]]
  let labels: [Int]
  init(features: [[Double]], labels: [Int]) throws {
    guard features.count >= 3, features.count == labels.count, Set(labels).count >= 2,
      features.allSatisfy({ $0.count == 36 && $0.allSatisfy(\.isFinite) })
    else {
      throw ActivityTrainer.failure("KNN 至少需要三個有效視窗。")
    }
    self.labels = labels
    var mu = [Double](repeating: 0, count: 36)
    var sigma = mu
    for j in 0..<36 {
      mu[j] = features.reduce(0) { $0 + $1[j] } / Double(features.count)
      sigma[j] = sqrt(
        features.reduce(0) { $0 + pow($1[j] - mu[j], 2) } / Double(features.count - 1))
      if sigma[j] == 0 { sigma[j] = 1 }
    }
    mean = mu
    scale = sigma
    self.features = features.map { row in (0..<36).map { (row[$0] - mu[$0]) / sigma[$0] } }
  }
  func predict(_ row: [Double]) -> Int {
    let x = (0..<36).map { (row[$0] - mean[$0]) / scale[$0] }
    var best: [(Double, Int)] = []
    for (i, train) in features.enumerated() {
      var distance = 0.0
      for j in 0..<36 {
        let d = train[j] - x[j]
        distance += d * d
      }
      if best.count == 3, distance >= best[2].0 { continue }
      best.append((distance, i))
      best.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
      if best.count > 3 { best.removeLast() }
    }
    var votes = [Int](repeating: 0, count: 9)
    for item in best { votes[labels[item.1]] += 1 }
    return votes.firstIndex(of: votes.max()!)!
  }
}
struct ActivityScores: Codable {
  let confusion: [[Int]]
  let accuracy: Double
  let precision: [Double?]
  let recall: [Double?]
  let f1: [Double?]
  let macro_precision: Double?
  let macro_recall: Double?
  let macro_f1: Double?
  init(truth: [Int], prediction: [Int]) {
    var c = Array(repeating: Array(repeating: 0, count: 9), count: 9)
    for (a, b) in zip(truth, prediction) { c[a][b] += 1 }
    confusion = c
    accuracy = Double((0..<9).reduce(0) { $0 + c[$1][$1] }) / Double(max(1, truth.count))
    var p: [Double?] = []
    var r: [Double?] = []
    var f: [Double?] = []
    for i in 0..<9 {
      let actual = c[i].reduce(0, +)
      let predicted = c.reduce(0) { $0 + $1[i] }
      let tp = c[i][i]
      p.append(predicted == 0 ? nil : Double(tp) / Double(predicted))
      r.append(actual == 0 ? nil : Double(tp) / Double(actual))
      f.append(actual + predicted == 0 ? nil : Double(2 * tp) / Double(actual + predicted))
    }
    precision = p
    recall = r
    f1 = f
    func average(_ x: [Double?]) -> Double? {
      let v = x.compactMap { $0 }
      return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    macro_precision = average(p)
    macro_recall = average(r)
    macro_f1 = average(f)
  }
}
struct ActivityFold: Codable {
  let subject: Int
  let window: ActivityScores
  let sample: ActivityScores
  let reference_window: ActivityScores
  let reference_sample: ActivityScores
  let window_accuracy_difference: Double
  let sample_accuracy_difference: Double
}
struct ActivityEvaluation: Codable {
  let version: Int
  let dataset_id: String
  let run_id: String
  let created_unix_s: Double
  let runtime: String
  let folds: [ActivityFold]
  let windows: [ActivityWindow]
  let predictions: [Int]
  let sample_predictions: [[Int]]
  let window: ActivityScores
  let sample: ActivityScores
  let reference_window: ActivityScores
  let reference_sample: ActivityScores
  let prediction_mismatches: Int
  let feature_max_error: Double
  let features_match: Bool
  let parity_passed: Bool
}
struct ActivitySavedModel: Codable {
  let version: Int
  let model_id: String
  let dataset_id: String
  let ws: Int
  let sp: Int
  let model: ActivityKNN
}
enum ActivityTrainer {
  static func failure(_ message: String) -> NSError {
    NSError(domain: "ActivityTraining", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
  static func decode(_ data: Data) throws -> (ActivityDataset, String) {
    let envelope = try JSONDecoder().decode(ActivityEnvelope.self, from: data)
    let bytes = Data(envelope.payload.utf8)
    let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard hash == envelope.sha256 else { throw failure("資料雜湊不符。") }
    let d = try JSONDecoder().decode(ActivityDataset.self, from: bytes)
    guard d.version == 1, d.ws == 100, d.sp == 50, !d.trials.isEmpty else {
      throw failure("資料版本或視窗設定不符。")
    }
    var keys = Set<String>()
    for t in d.trials {
      guard t.subject > 0, t.trial > 0, !t.session_id.isEmpty,
        keys.insert("\(t.subject)/\(t.trial)").inserted, t.rows.count >= d.ws
      else { throw failure("試驗識別或樣本數不正確。") }
      for (i, row) in t.rows.enumerated() {
        guard row.count == 10, row.allSatisfy(\.isFinite), row[0].rounded() == row[0],
          row[9].rounded() == row[9], (0.0...8.0).contains(row[9])
        else { throw failure("資料欄位或標籤不正確。") }
        if i > 0 {
          for j in 0...2 where row[j] <= t.rows[i - 1][j] { throw failure("Sequence 或時間倒退。") }
        }
      }
    }
    guard Set(d.trials.map(\.subject)).count >= 2 else { throw failure("至少需要兩位受試者。") }
    return (d, hash)
  }
  static func features(_ rows: ArraySlice<[Double]>) -> [Double] {
    var result: [Double] = []
    for axis in 3...8 {
      let x = rows.map { $0[axis] }
      let mu = x.reduce(0, +) / Double(x.count)
      let variance = x.reduce(0) { $0 + pow($1 - mu, 2) } / Double(x.count - 1)
      let lo = x.min()!
      let hi = x.max()!
      result += [mu, sqrt(variance), hi, lo, hi - lo, variance]
    }
    return result
  }
  static func windows(_ d: ActivityDataset, cancelled: () -> Bool = { false }) throws
    -> [ActivityWindow]
  {
    var result: [ActivityWindow] = []
    for (i, t) in d.trials.enumerated() {
      for start in stride(from: 0, through: t.rows.count - d.ws, by: d.sp) {
        if cancelled() { throw failure("已取消。") }
        let rows = t.rows[start..<start + d.ws]
        var counts = [Int](repeating: 0, count: 9)
        for row in rows { counts[Int(row[9])] += 1 }
        result.append(
          ActivityWindow(
            trial_index: i + 1, start_row: start + 1, end_row: start + d.ws, subject: t.subject,
            gt: counts.firstIndex(of: counts.max()!)!, features: features(rows)))
      }
    }
    return result
  }
  static func evaluate(
    _ d: ActivityDataset, id: String, runtime: String,
    cancelled: () -> Bool = { false }, progress: (String) -> Void = { _ in }
  ) throws -> ActivityEvaluation {
    let w = try windows(d, cancelled: cancelled)
    let ref = d.reference
    guard ref.features.count == w.count, ref.predictions.count == w.count,
      ref.sample_predictions.count == d.trials.count,
      ref.predictions.allSatisfy({ (0...8).contains($0) }),
      zip(ref.sample_predictions, d.trials).allSatisfy({
        $0.count == $1.rows.count && $0.allSatisfy({ (0...8).contains($0) })
      })
    else { throw failure("MATLAB 參考維度不符。") }
    var maxError = 0.0
    var matches = true
    for i in w.indices {
      guard ref.features[i].count == 36 else { throw failure("參考特徵不是 36 欄。") }
      for j in 0..<36 {
        let error = abs(w[i].features[j] - ref.features[i][j])
        maxError = max(maxError, error)
        if error > 1e-10 + 1e-8 * abs(ref.features[i][j]) { matches = false }
      }
    }
    guard matches else { throw failure("手機特徵與 MATLAB 不一致，停止驗證。") }
    var predictions = [Int](repeating: 0, count: w.count)
    var folds: [ActivityFold] = []
    var samples = d.trials.map { Array(repeating: 0, count: $0.rows.count) }
    for subject in Set(w.map(\.subject)).sorted() {
      progress("驗證受試者 \(subject)")
      let train = w.filter { $0.subject != subject }
      let model = try ActivityKNN(features: train.map(\.features), labels: train.map(\.gt))
      for i in w.indices where w[i].subject == subject {
        if cancelled() { throw failure("已取消。") }
        predictions[i] = model.predict(w[i].features)
      }
      var truth: [Int] = []
      var pred: [Int] = []
      var refPred: [Int] = []
      for ti in d.trials.indices where d.trials[ti].subject == subject {
        let indices = w.indices.filter { w[$0].trial_index == ti + 1 }
        for wi in indices {
          for row in w[wi].start_row - 1..<w[wi].end_row { samples[ti][row] = predictions[wi] }
        }
        let last = indices.last!
        if w[last].end_row < samples[ti].count {
          for row in w[last].end_row..<samples[ti].count { samples[ti][row] = predictions[last] }
        }
        truth += d.trials[ti].rows.map { Int($0[9]) }
        pred += samples[ti]
        refPred += ref.sample_predictions[ti]
      }
      let indices = w.indices.filter { w[$0].subject == subject }
      let gt = indices.map { w[$0].gt }
      let a = ActivityScores(truth: gt, prediction: indices.map { predictions[$0] })
      let b = ActivityScores(truth: truth, prediction: pred)
      let ra = ActivityScores(truth: gt, prediction: indices.map { ref.predictions[$0] })
      let rb = ActivityScores(truth: truth, prediction: refPred)
      folds.append(
        ActivityFold(
          subject: subject, window: a, sample: b, reference_window: ra, reference_sample: rb,
          window_accuracy_difference: abs(a.accuracy - ra.accuracy),
          sample_accuracy_difference: abs(b.accuracy - rb.accuracy)))
    }
    let a = ActivityScores(truth: w.map(\.gt), prediction: predictions)
    let truth = d.trials.flatMap { $0.rows.map { Int($0[9]) } }
    let b = ActivityScores(truth: truth, prediction: samples.flatMap { $0 })
    let ra = ActivityScores(truth: w.map(\.gt), prediction: ref.predictions)
    let rb = ActivityScores(truth: truth, prediction: ref.sample_predictions.flatMap { $0 })
    return ActivityEvaluation(
      version: 1, dataset_id: id, run_id: UUID().uuidString,
      created_unix_s: Date().timeIntervalSince1970, runtime: runtime,
      folds: folds, windows: w, predictions: predictions, sample_predictions: samples, window: a,
      sample: b, reference_window: ra, reference_sample: rb,
      prediction_mismatches: zip(predictions, ref.predictions).filter { $0 != $1 }.count,
      feature_max_error: maxError, features_match: matches,
      parity_passed: folds.allSatisfy {
        $0.window_accuracy_difference <= 0.01 && $0.sample_accuracy_difference <= 0.01
      } && abs(a.accuracy - ra.accuracy) <= 0.01 && abs(b.accuracy - rb.accuracy) <= 0.01)
  }
}
