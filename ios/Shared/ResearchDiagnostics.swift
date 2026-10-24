import Foundation
#if RESEARCH_DIAGNOSTICS
import Darwin

/// Local research evidence only. Never accepts credentials, emails or arbitrary payloads.
enum ResearchTrace {
    private static let lock = NSLock()
    private static let defaultDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ResearchDiagnostics")
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["RESEARCH_TRACE_DIRECTORY"] { return URL(fileURLWithPath: path) }
        return defaultDirectory
    }
    static var url: URL { directory.appendingPathComponent("trace.jsonl") }
    static func record(_ event: String, fields: [String: Any] = [:], durable: Bool = false) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(watchOS)
        let side = "watch"
        #else
        let side = "phone"
        #endif
        var row: [String: Any] = ["event": event, "side": side, "unix_s": Date().timeIntervalSince1970,
                                  "uptime_s": ProcessInfo.processInfo.systemUptime]
        for key in ["runtime_mode", "phase", "session_id", "collection_id", "chunk_index", "sha256", "bytes", "requested_hz", "sensor_requested_hz", "sampling_method", "chunk_seconds", "trial_id", "trial_condition", "planned_duration_s", "stop_reason", "sample_count", "pending_bytes", "queued_transfers", "battery", "free_bytes", "resident_bytes", "reachable", "injected", "error"] {
            if let value = fields[key] { row[key] = value }
        }
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) + Data([10])
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let file = try FileHandle(forWritingTo: url); defer { try? file.close() }
        try file.seekToEnd(); try file.write(contentsOf: data)
        if durable { try file.synchronize() }
    }
    static func resources(at path: String) -> [String: Any] {
        var result: [String: Any] = [:]
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path) { result["free_bytes"] = attrs[.systemFreeSize] }
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if status == KERN_SUCCESS { result["resident_bytes"] = info.resident_size }
        return result
    }
    static func snapshot() throws -> URL {
        lock.lock(); defer { lock.unlock() }
        let snapshot = directory.appendingPathComponent("watch-trace-" + UUID().uuidString + ".jsonl")
        try FileManager.default.copyItem(at: url, to: snapshot)
        return snapshot
    }
}

/// One-shot launch flags, compiled out of normal builds; never persist in production settings.
enum ResearchFaults {
    private static let lock = NSLock()
    private static var used = Set<String>()
    static func consume(_ flag: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ProcessInfo.processInfo.arguments.contains(flag), !used.contains(flag) else { return false }
        used.insert(flag); return true
    }
}
#endif
