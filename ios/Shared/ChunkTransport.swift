import Foundation
import CryptoKit

/// Shared by Watch and phone. Receipt identity describes bytes, not transport status.
enum ChunkIntegrity {
    static func fingerprint(_ url: URL) throws -> [String: Any] {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256(), bytes = 0
        while let data = try input.read(upToCount: 65536), !data.isEmpty {
            hash.update(data: data); bytes += data.count
        }
        return ["sha256": hash.finalize().map { String(format: "%02x", $0) }.joined(), "bytes": bytes]
    }
    static func matches(_ left: [String: Any], _ right: [String: Any]) -> Bool {
        guard let hash = left["sha256"] as? String, hash.count == 64,
              let bytes = left["bytes"] as? Int, bytes > 0 else { return false }
        return hash == right["sha256"] as? String && bytes == right["bytes"] as? Int
    }
}

/// Version 3: 44-byte header (8-byte magic + ASCII UUID), then 72-byte LE records.
/// Each record holds UInt64 sequence and eight IEEE-754 Float64 values; no precision loss.
enum MotionBinary {
    static let magic = Data("SMKRAW03".utf8)
    static let headerSize = 44, recordSize = 72
    static func header(_ id: String) -> Data { magic + Data(id.uppercased().utf8) }
    static func row(sequence: Int, values: [Double]) -> Data {
        var data = Data()
        for bits in [UInt64(sequence)] + values.map({ $0.bitPattern }) {
            var little = bits.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        return data
    }
    static func isBinary(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        return try file.read(upToCount: 8) == magic
    }
    static func scan(_ url: URL, expectedID: String, consume: (Int, [Double]) throws -> Void) throws {
        func invalid() -> NSError { NSError(domain: "MotionBinary", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid binary recording"]) }
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        guard let header = try file.read(upToCount: headerSize), header == self.header(expectedID) else { throw invalid() }
        var pending = Data(), previous: Int?, last: [Double] = [], count = 0
        while let block = try file.read(upToCount: recordSize * 1024), !block.isEmpty {
            pending.append(block)
            var offset = 0
            while pending.count - offset >= recordSize {
                func bits(_ index: Int) -> UInt64 {
                    var result: UInt64 = 0
                    for b in 0..<8 { result |= UInt64(pending[offset + index * 8 + b]) << (b * 8) }
                    return result
                }
                let seq = bits(0)
                let values = (1...8).map { Double(bitPattern: bits($0)) }
                guard seq <= UInt64(Int.max), values.allSatisfy({ $0.isFinite }), values[0] > 0, values[1] >= 0 else { throw invalid() }
                let sequence = Int(seq)
                if let previous { guard sequence > previous, values[0] > last[0], values[1] > last[1] else { throw invalid() } }
                try consume(sequence, values)
                previous = sequence; last = values; count += 1; offset += recordSize
            }
            pending = Data(pending.dropFirst(offset))
        }
        guard pending.isEmpty, count > 0 else { throw invalid() }
    }
    static func summary(_ url: URL, id: String) throws -> [String: Any] {
        var count = 0, gaps = 0, previous = -1
        var first: [Double] = [], last: [Double] = []
        try scan(url, expectedID: id) { sequence, values in
            if count == 0 { first = values }
            gaps += sequence - previous - 1; previous = sequence
            last = values; count += 1
        }
        var result: [String: Any] = ["sample_count": count, "sequence_gaps": gaps, "start_unix_s": first[0], "end_unix_s": last[0]]
        if count > 1 { result["sampling_hz"] = Double(count - 1) / (last[1] - first[1]) }
        return result
    }
    static func csv(_ url: URL, destination: URL, id: String) throws -> URL {
        if try !isBinary(url) { return url }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
        try Data(MotionChunkStore.header.utf8).write(to: staging)
        let file = try FileHandle(forWritingTo: staging); defer { try? file.close() }
        try file.seekToEnd()
        var buffer = Data()
        try scan(url, expectedID: id) { sequence, values in
            buffer.append(Data((id + "," + String(sequence) + "," + values.map { String($0) }.joined(separator: ",") + "\n").utf8))
            if buffer.count >= 65536 { try file.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
        }
        try file.write(contentsOf: buffer); try file.synchronize(); try file.close()
        try Data(contentsOf: staging, options: .mappedIfSafe).write(to: destination, options: .atomic)
        return destination
    }
}

/// Main-thread confined on Watch. Files are pending until an exact durable receipt arrives.
final class MotionChunkStore {
    static let header = "session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n"
    let directory: URL
    private(set) var chunkSeconds: Double
    let maxPendingBytes: Int
    let reserveFreeBytes: Int
    private(set) var collectionID = ""
    private(set) var chunkID = ""
    private(set) var chunkIndex = 0
    private(set) var recoveryState: [String: Any]?
    private var handle: FileHandle?
    private var metadata: [String: Any] = [:]
    private var firstUptime: Double?
    private var sequence = 0
    private var activeHash = SHA256()
    private var activeBytes = 0
    private(set) var pendingBytes = 0
    private var bytesSinceCheck = 0
    private var metadataDirectory: URL { directory.appendingPathComponent("Chunks", isDirectory: true) }
    init(directory: URL, chunkSeconds: Double = 1800, maxPendingBytes: Int = 256 * 1024 * 1024, reserveFreeBytes: Int = 32 * 1024 * 1024) throws {
        self.directory = directory; self.chunkSeconds = chunkSeconds
        self.maxPendingBytes = maxPendingBytes; self.reserveFreeBytes = reserveFreeBytes
        try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
        try recover()
        pendingBytes = try rawFiles().reduce(0) { $0 + ((try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    private func failure(_ text: String) -> NSError { NSError(domain: "MotionChunk", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    private func rawFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]).filter { ["csv", "bin"].contains($0.pathExtension) }
    }
    private func metadataURL(_ id: String) -> URL { metadataDirectory.appendingPathComponent(id + ".json") }
    private func save(_ data: [String: Any], id: String) throws {
        try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]).write(to: metadataURL(id), options: .atomic)
    }
    private func read(_ id: String) throws -> [String: Any] {
        guard let data = try JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL(id))) as? [String: Any] else { throw failure("區塊資訊損毀") }
        return data
    }
    private func checkCapacity(additional: Int) throws {
        guard pendingBytes + additional <= maxPendingBytes else { throw failure("離線資料已達儲存上限；請連線傳送後再錄製。") }
        if bytesSinceCheck == 0 || bytesSinceCheck >= 65536 {
            let attributes = try FileManager.default.attributesOfFileSystem(forPath: directory.path)
            let free = (attributes[.systemFreeSize] as? NSNumber)?.intValue ?? 0
            guard free > reserveFreeBytes + additional else { throw failure("手錶可用儲存空間不足；已保留待傳資料。") }
            bytesSinceCheck = 0
        }
    }
    /// Change future collections only; existing pending files retain their original metadata.
    func configureChunkSeconds(_ seconds: Double) throws {
        guard handle == nil, [1800.0, 3600.0].contains(seconds) else {
            throw failure("區塊長度只能在錄製前設定為 30 或 60 分鐘。")
        }
        chunkSeconds = seconds
    }
    func start(collectionID: String, metadata: [String: Any]) throws {
        guard handle == nil, UUID(uuidString: collectionID) != nil else { throw failure("錄製狀態無效") }
        self.collectionID = collectionID; self.metadata = metadata; chunkIndex = 0
        try open(id: collectionID)
    }
    private func open(id: String) throws {
        try checkCapacity(additional: MotionBinary.headerSize)
        let url = directory.appendingPathComponent(id + ".bin")
        guard !FileManager.default.fileExists(atPath: url.path), !FileManager.default.fileExists(atPath: directory.appendingPathComponent(id + ".csv").path) else { throw failure("區塊編號已存在，未覆寫原始資料") }
        chunkID = id; sequence = 0; firstUptime = nil; activeHash = SHA256(); activeBytes = 0
        var info = metadata
        info["type"] = "motionBinary"; info["schema"] = 3; info["session_id"] = id
        info["collection_id"] = collectionID; info["chunk_index"] = chunkIndex
        info["chunk_seconds"] = chunkSeconds; info["state"] = "open"
        // Journal first: a crash must not leave an unidentifiable rotated chunk.
        try save(info, id: id)
        try MotionBinary.header(id).write(to: url, options: .atomic)
        handle = try FileHandle(forWritingTo: url); try handle?.seekToEnd()
        activeHash.update(data: MotionBinary.header(id)); activeBytes = MotionBinary.headerSize
        pendingBytes += MotionBinary.headerSize
    }
    func append(wall: Double, uptime: Double, axes: [Double], rotationDiagnostics: () -> [String: Any] = { [:] }) throws {
        guard handle != nil, axes.count == 6, axes.allSatisfy({ $0.isFinite }), wall.isFinite, uptime.isFinite else { throw failure("感測資料無效") }
        if let first = firstUptime, uptime - first >= chunkSeconds, sequence > 0 {
            try close(reason: "chunk_rotation", diagnostics: rotationDiagnostics())
            chunkIndex += 1; try open(id: UUID().uuidString)
        }
        if firstUptime == nil { firstUptime = uptime }
        let data = MotionBinary.row(sequence: sequence, values: [wall, uptime] + axes)
        try checkCapacity(additional: data.count)
        try handle?.write(contentsOf: data)
        activeHash.update(data: data); activeBytes += data.count
        pendingBytes += data.count; bytesSinceCheck += data.count; sequence += 1
    }
    func close(reason: String, diagnostics: [String: Any] = [:]) throws {
        guard let handle else { return }
        try handle.synchronize(); try handle.close(); self.handle = nil
        let url = directory.appendingPathComponent(chunkID + ".bin")
        if sequence == 0 {
            pendingBytes -= (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try FileManager.default.removeItem(at: url); try FileManager.default.removeItem(at: metadataURL(chunkID)); return
        }
        var info = try read(chunkID)
        info["state"] = "closed"; info["stop_reason"] = reason; info["diagnostics"] = diagnostics
        // Hash as rows are written: rotation must not reread a 30-minute file on the sensor queue.
        info["sha256"] = activeHash.finalize().map { String(format: "%02x", $0) }.joined()
        info["bytes"] = activeBytes
        try save(info, id: chunkID)
        #if RESEARCH_DIAGNOSTICS
        try ResearchTrace.record("chunk_closed", fields: info, durable: true)
        #endif
    }
    func pending() throws -> [(URL, [String: Any])] {
        try rawFiles().compactMap { url in
            let id = url.deletingPathExtension().lastPathComponent
            guard id != chunkID || handle == nil else { return nil }
            let info = try read(id)
            guard info["state"] as? String == "closed" else { return nil }
            return (url, info)
        }
    }
    @discardableResult func acknowledge(_ receipt: [String: Any]) throws -> Bool {
        guard let id = receipt["session_id"] as? String, UUID(uuidString: id) != nil,
              !(id == chunkID && handle != nil) else { return false }
        guard let url = try rawFiles().first(where: { $0.deletingPathExtension().lastPathComponent == id }) else { return false }
        let info = try read(id)
        guard info["state"] as? String == "closed", ChunkIntegrity.matches(info, receipt),
              ChunkIntegrity.matches(try ChunkIntegrity.fingerprint(url), receipt) else { return false }
        #if RESEARCH_DIAGNOSTICS
        try ResearchTrace.record("release_authorized", fields: info, durable: true)
        #endif
        // Zero Watch retention after durable phone receipt. No unbounded Sent backups.
        try FileManager.default.removeItem(at: url)
        pendingBytes -= (receipt["bytes"] as? Int ?? 0)
        try FileManager.default.removeItem(at: metadataURL(id))
        #if RESEARCH_DIAGNOSTICS
        try ResearchTrace.record("chunk_released", fields: info, durable: true)
        #endif
        return true
    }
    private func recover() throws {
        let files = try rawFiles().sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
        for url in files {
            let id = url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: id) != nil else { continue }
            var info: [String: Any]
            if FileManager.default.fileExists(atPath: metadataURL(id).path) { info = try read(id) }
            else { info = ["type": url.pathExtension == "bin" ? "motionBinary" : "motionCSV", "schema": url.pathExtension == "bin" ? 3 : 1, "session_id": id, "collection_id": id, "chunk_index": 0, "state": "open"] }
            recoveryState = ["collection_id": info["collection_id"] ?? id,
                             "stop_reason": info["state"] as? String == "closed" ? info["stop_reason"] ?? "process_restart" : "process_restart"]
            guard info["state"] as? String != "closed" else { continue }
            let file = try FileHandle(forUpdating: url); defer { try? file.close() }
            let length = try file.seekToEnd()
            if url.pathExtension == "bin" {
                guard length >= MotionBinary.headerSize else { throw failure("Incomplete binary header") }
                try file.truncate(atOffset: UInt64(MotionBinary.headerSize) + (length - UInt64(MotionBinary.headerSize)) / UInt64(MotionBinary.recordSize) * UInt64(MotionBinary.recordSize))
            } else if length > 0 {
                let offset = length > 65536 ? length - 65536 : 0
                try file.seek(toOffset: offset)
                if let tail = try file.read(upToCount: 65536), tail.last != 10 {
                    guard let newline = tail.lastIndex(of: 10) else { throw failure("無法修復未完成資料列") }
                    try file.truncate(atOffset: offset + UInt64(tail.distance(from: tail.startIndex, to: newline)) + 1)
                }
            }
            try file.synchronize()
            let bytes = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes <= (url.pathExtension == "bin" ? MotionBinary.headerSize : Self.header.utf8.count) {
                try FileManager.default.removeItem(at: url)
                if FileManager.default.fileExists(atPath: metadataURL(id).path) { try FileManager.default.removeItem(at: metadataURL(id)) }
                continue
            }
            info["state"] = "closed"; info["stop_reason"] = "process_restart"
            info.merge(try ChunkIntegrity.fingerprint(url)) { _, new in new }; try save(info, id: id)
        }
    }
}
