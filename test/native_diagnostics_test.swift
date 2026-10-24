import Foundation

@main struct DiagnosticTests {
    static func main() throws {
        try ResearchTrace.record("fixture", fields: ["session_id": "fixture-id", "email": "must-not-log", "token": "secret", "bytes": 123], durable: true)
        let snapshot = try ResearchTrace.snapshot()
        let data = try Data(contentsOf: snapshot)
        let row = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(row["email"] == nil && row["token"] == nil)
        precondition(row["bytes"] as? Int == 123)
        try FileManager.default.removeItem(at: ResearchTrace.url)
        precondition(FileManager.default.fileExists(atPath: snapshot.path))
        precondition(ResearchFaults.consume("--fixture-fault"))
        precondition(!ResearchFaults.consume("--fixture-fault"))
        precondition(!ResearchFaults.consume("--unused-fault"))
        let resources = ResearchTrace.resources(at: snapshot.deletingLastPathComponent().path)
        precondition(resources["resident_bytes"] != nil && resources["free_bytes"] != nil)
        print("Research diagnostics: durable snapshots, restricted fields, resources and one-shot flags passed")
    }
}
