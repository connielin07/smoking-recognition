import Foundation
@main struct CapacityTest {
 static func main() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("research-capacity-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let count = 26 * 60 * 60 * 20, id = UUID().uuidString
  let raw = dir.appendingPathComponent(id + ".csv")
  let header = "session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n"
  try Data(header.utf8).write(to: raw)
  let file = try FileHandle(forWritingTo: raw); try file.seekToEnd()
  for start in stride(from: 0, to: count, by: 10000) {
   var batch = String(); batch.reserveCapacity(1300000)
   for i in start..<min(start + 10000, count) { batch += "\(id),\(i),\(1791000000 + Double(i) / 20),\(1000 + Double(i) / 20),0,0,9.8,0,0,0\n" }
   try file.write(contentsOf: Data(batch.utf8))
  }
  try file.synchronize(); try file.close()
  let summary = try ResearchStorage.summarize(url: raw, expectedID: id)
  precondition(summary["sample_count"] as? Int == count)
  precondition(summary["sequence_gaps"] as? Int == 0)
  precondition(abs((summary["sampling_hz"] as? Double ?? 0) - 20) < 0.001)
  let bytes = try FileManager.default.attributesOfItem(atPath: raw.path)[.size] as! NSNumber
  print("26-hour synthetic capacity passed: \(count) samples, \(bytes) bytes, 20 Hz, zero sequence gaps. This is a disk/parser test, not physical background sampling.")
 }
}
