import Foundation

@main
struct NativeResearchStorageTests {
    static func main() throws {
        let serverUser = try JSONSerialization.jsonObject(with: Data("{\"id\":\"4\"}".utf8)) as! [String: Any]
        precondition(ResearchAccountIdentity.id(serverUser["id"]) == "4", "PHP string IDs must bind and sync")
        precondition(ResearchAccountIdentity.id(NSNumber(value: 4)) == "4")
        precondition(ResearchAccountIdentity.id(NSNull()) == nil)
        precondition(ResearchAccountIdentity.id("other-account") == nil)
        precondition(ResearchAccountIdentity.id("0") == nil)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = "CA20FFC9-5758-4F62-BDF5-E4694C6C496E"
        let raw = directory.appendingPathComponent(id + ".csv")
        let header = "session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n"
        let body = "\(id),0,1700000000.25,10,1,2,9.8,4,5,6\n\(id),1,1700000000.30,10.05,1,2,9.8,4,5,6\n\(id),3,1700000000.40,10.15,1,2,9.8,4,5,6\n"
        try Data((header + body).utf8).write(to: raw)
        let store = ResearchStorage(directory: directory)
        var records = try store.records()
        precondition(records.count == 1 && records[0]["participant_id"] == nil, "Legacy RAW must remain unannotated")
        precondition(records[0]["sample_count"] as? Int == 3)
        precondition(records[0]["sequence_gaps"] as? Int == 1)
        precondition(abs((records[0]["sampling_hz"] as! Double) - 2 / 0.15) < 0.000001)
        precondition(records[0]["start_unix_s"] as? Double == 1700000000.25)
        var annotation: [String: Any] = ["session_id": id, "participant_id": "P001", "activity": "simulated_straw", "quality": "conforming", "annotation_confirmed": true]
        annotation["account_id"] = ResearchAccountIdentity.id(serverUser["id"])
        try store.save(annotation)
        try store.save(annotation)
        records = try ResearchStorage(directory: directory).records()
        precondition(records.count == 1 && records[0]["participant_id"] as? String == "P001", "Atomic metadata must survive restart and deduplicate")
        precondition(records[0]["account_id"] as? String == "4", "Claimed owner must survive restart")
        let urls = try store.export(id: id, sessionCSV: "session_id,participant_id\n\(id),P001\n", annotationsCSV: "session_id,notes\n\(id),中文\n")
        let rawExport = try String(contentsOf: urls[0], encoding: .utf8)
        precondition(urls.count == 3 && rawExport == header + body)
        let annotationExport = try String(contentsOf: urls[2], encoding: .utf8)
        precondition(annotationExport.contains("中文"))
        let pendingID = UUID().uuidString
        try store.save(["session_id": pendingID, "participant_id": "P002"])
        records = try store.records()
        precondition(records.count == 2, "Pending metadata must exist before CSV arrives")
        annotation["annotation_confirmed"] = false
        try store.save(annotation)
        do { _ = try store.export(id: id, sessionCSV: "", annotationsCSV: ""); fatalError("Unconfirmed export allowed") } catch {}
        try Data((header + body + "\(id),3,1700000001,11,1,2,3,4,5,6\n").utf8).write(to: raw)
        records = try store.records()
        precondition(records.first(where: { $0["session_id"] as? String == id })?["file_error"] != nil, "Duplicate samples must be reported")
        try Data((header + "\(id),0,1700000000,10,nan,2,3,4,5,6\n").utf8).write(to: raw)
        do { _ = try ResearchStorage.summarize(url: raw, expectedID: id); fatalError("Nonfinite accepted") } catch {}
        try Data("corrupt".utf8).write(to: directory.appendingPathComponent("Research").appendingPathComponent(id + ".json"))
        records = try store.records()
        precondition(records.first(where: { $0["session_id"] as? String == id })?["storage_error"] != nil)
        do { try store.save(["session_id": "../unsafe"]); fatalError("Invalid ID accepted") } catch {}
        print("Native research storage: all checks passed")
    }
}
