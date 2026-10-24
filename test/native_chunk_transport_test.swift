import Foundation

@main
struct ChunkTransportTests {
    static func check(_ value: Bool, _ message: String = "check failed") { precondition(value, message) }
    static func main() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        // One-hour rotation is a runtime option; pending 30/60-minute files retain their own settings.
        let configurable = try MotionChunkStore(directory: base.appendingPathComponent("configurable"), reserveFreeBytes: 0)
        do { try configurable.configureChunkSeconds(1200); fatalError("unsupported chunk duration accepted") } catch {}
        try configurable.configureChunkSeconds(3600)
        let hourCollection = UUID().uuidString
        try configurable.start(collectionID: hourCollection, metadata: ["requested_hz": 20.0])
        do { try configurable.configureChunkSeconds(1800); fatalError("active duration changed") } catch {}
        try configurable.append(wall: 1700000000, uptime: 0, axes: [1, 2, 3, 4, 5, 6])
        try configurable.append(wall: 1700003599.95, uptime: 3599.95, axes: [1, 2, 3, 4, 5, 6])
        check(configurable.chunkIndex == 0, "hour chunk closed early")
        try configurable.append(wall: 1700003600, uptime: 3600, axes: [1, 2, 3, 4, 5, 6])
        check(configurable.chunkIndex == 1, "hour chunk did not rotate at 3600 seconds")
        let hourFirst = try configurable.pending()[0]
        check(hourFirst.1["chunk_seconds"] as? Double == 3600)
        let retainedHash = try ChunkIntegrity.fingerprint(hourFirst.0)
        try configurable.close(reason: "trial_duration")
        try configurable.configureChunkSeconds(1800)
        check(try ChunkIntegrity.matches(retainedHash, ChunkIntegrity.fingerprint(hourFirst.0)))
        let halfHourCollection = UUID().uuidString
        try configurable.start(collectionID: halfHourCollection, metadata: ["requested_hz": 20.0])
        try configurable.append(wall: 1700004000, uptime: 4000, axes: [1, 2, 3, 4, 5, 6])
        try configurable.append(wall: 1700005800, uptime: 5800, axes: [1, 2, 3, 4, 5, 6])
        check(configurable.chunkIndex == 1, "30-minute option did not rotate")
        try configurable.close(reason: "trial_duration")
        let restarted = try MotionChunkStore(directory: configurable.directory, reserveFreeBytes: 0)
        let mixedPending = try restarted.pending()
        check(mixedPending.count == 4, "changing duration lost pending files")
        for (_, metadata) in mixedPending {
            let expected = metadata["collection_id"] as? String == hourCollection ? 3600.0 : 1800.0
            check(metadata["chunk_seconds"] as? Double == expected, "pending duration metadata overwritten")
        }
        let watch = base.appendingPathComponent("watch"), phone = base.appendingPathComponent("phone")
        let collection = UUID().uuidString
        let writer = try MotionChunkStore(directory: watch, chunkSeconds: 1, reserveFreeBytes: 0)
        try writer.start(collectionID: collection, metadata: ["requested_hz": 20.0])
        for n in 0..<25 { try writer.append(wall: 1700000000 + Double(n) * 0.05, uptime: 10 + Double(n) * 0.05, axes: [1, 2, 9.8, 0, 0, 0]) }
        precondition(writer.chunkIndex == 1 && writer.chunkID != collection)
        let first = try writer.pending()
        precondition(first.count == 1 && first[0].1["collection_id"] as? String == collection)
        check((try ResearchStorage.summarize(url: first[0].0, expectedID: collection))["sample_count"] as? Int == 20)
        let store = ResearchStorage(directory: phone)
        try store.save(["session_id": collection, "collection_id": collection, "account_id": "7", "participant_id": "P000007", "wearing_wrist": "left", "record_source": "simulation"])
        var bad = first[0].1; bad["sha256"] = String(repeating: "0", count: 64)
        do { _ = try store.receive(url: first[0].0, metadata: bad); fatalError("bad hash accepted") } catch {}
        let receipt = try store.receive(url: first[0].0, metadata: first[0].1)
        let again = try store.receive(url: first[0].0, metadata: first[0].1)
        precondition(ChunkIntegrity.matches(receipt, again), "duplicate must re-ack")
        var wrong = receipt; wrong["bytes"] = 1
        check(try writer.acknowledge(wrong) == false)
        check(try writer.pending().count == 1, "unacknowledged bytes must remain")
        check(try writer.acknowledge(receipt))
        check(try writer.acknowledge(receipt) == false, "duplicate ack is harmless")
        try writer.close(reason: "user_stop")
        let pendingFinal = try writer.pending()[0]
        let recordReceipt = try store.receive(url: pendingFinal.0, metadata: pendingFinal.1)
        let final = (phone.appendingPathComponent(pendingFinal.0.lastPathComponent), pendingFinal.1)
        let child = try store.records().first { $0["session_id"] as? String == final.1["session_id"] as? String }!
        precondition(child["account_id"] as? String == "7" && child["collection_id"] as? String == collection)
        check((try ResearchStorage.summarize(url: final.0, expectedID: writer.chunkID))["sequence_gaps"] as? Int == 0, "sequence resets per chunk")
        let export = try store.exportCollection(id: collection)
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: export[0])) as! [String: Any]
        #if RESEARCH_DIAGNOSTICS
        precondition(export.contains(ResearchTrace.url))
        let traces = try String(contentsOf: ResearchTrace.url, encoding: .utf8).split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
        }
        precondition(traces.contains { $0["event"] as? String == "chunk_closed" && $0["sha256"] as? String == receipt["sha256"] as? String })
        precondition(traces.contains { $0["event"] as? String == "chunk_released" && $0["session_id"] as? String == collection })
        #else
        precondition(export.count == 3)
        #endif
        precondition((manifest["chunks"] as! [[String: Any]]).count == 2)
        try store.save(["session_id": writer.chunkID, "quality": "conforming"])
        let retained = try store.records().first { $0["session_id"] as? String == writer.chunkID }!
        precondition(retained["requested_hz"] as? Double == 20 && retained["account_id"] as? String == "7", "annotation update lost capture context")
        // Lost acknowledgement survives Watch restart and duplicate delivery.
        let recovered = try MotionChunkStore(directory: watch, reserveFreeBytes: 0)
        check(try recovered.pending().count == 1)
        check(try recovered.acknowledge(recordReceipt))
        let interrupted = try MotionChunkStore(directory: watch, reserveFreeBytes: 0)
        let interruptedID = UUID().uuidString
        try interrupted.start(collectionID: interruptedID, metadata: ["requested_hz": 50.0])
        try interrupted.append(wall: 1700000010, uptime: 20, axes: [0, 0, 9.8, 0, 0, 0])
        // Simulate an interrupted trailing row after the process loses its writer.
        let raw = watch.appendingPathComponent(interruptedID + ".bin")
        let handle = try FileHandle(forWritingTo: raw); try handle.seekToEnd()
        try handle.write(contentsOf: Data("unfinished,row".utf8)); try handle.close()
        let restart = try MotionChunkStore(directory: watch, reserveFreeBytes: 0)
        precondition(restart.recoveryState?["collection_id"] as? String == interruptedID)
        let saved = try restart.pending()[0]
        precondition(saved.1["stop_reason"] as? String == "process_restart")
        check((try ResearchStorage.summarize(url: saved.0, expectedID: interruptedID))["sample_count"] as? Int == 1)
        // Late explicit collection ownership confirmation binds only verified children.
        let late = ResearchStorage(directory: base.appendingPathComponent("late"))
        _ = try late.receive(url: final.0, metadata: final.1)
        let root: [String: Any] = ["session_id": collection, "collection_id": collection, "account_id": "9", "wearing_wrist": "right"]
        try late.save(root); try late.propagateCollectionProfile(root)
        check(try late.records().first { $0["session_id"] as? String == writer.chunkID }?["account_id"] as? String == "9")
        // Same ID with different bytes must neither overwrite nor receive an ack.
        let changedDir = base.appendingPathComponent("changed")
        try FileManager.default.createDirectory(at: changedDir, withIntermediateDirectories: true)
        let changed = changedDir.appendingPathComponent(final.0.lastPathComponent)
        try FileManager.default.copyItem(at: final.0, to: changed)
        var bytes = try Data(contentsOf: changed); bytes[MotionBinary.headerSize + 24] ^= 1
        try bytes.write(to: changed)
        var changedMeta = final.1; changedMeta.merge(try ChunkIntegrity.fingerprint(changed)) { _, new in new }
        do { _ = try store.receive(url: changed, metadata: changedMeta); fatalError("conflicting file accepted") } catch {}
        // The production default rotates at 1800 seconds, not the old ten-minute proposal.
        let defaultWriter = try MotionChunkStore(directory: base.appendingPathComponent("default"), reserveFreeBytes: 0)
        try defaultWriter.start(collectionID: UUID().uuidString, metadata: [:])
        try defaultWriter.append(wall: 1700010000, uptime: 100, axes: [0, 0, 9.8, 0, 0, 0])
        try defaultWriter.append(wall: 1700011799.95, uptime: 1899.95, axes: [0, 0, 9.8, 0, 0, 0])
        precondition(defaultWriter.chunkIndex == 0)
        try defaultWriter.append(wall: 1700011800, uptime: 1900, axes: [0, 0, 9.8, 0, 0, 0])
        precondition(defaultWriter.chunkIndex == 1)
        try defaultWriter.close(reason: "user_stop")
        // Small offline limit stops writing but preserves the already written samples.
        let limited = try MotionChunkStore(directory: base.appendingPathComponent("limited"), maxPendingBytes: 150, reserveFreeBytes: 0)
        try limited.start(collectionID: UUID().uuidString, metadata: [:])
        try limited.append(wall: 1700000000, uptime: 10, axes: [1, 2, 3, 4, 5, 6])
        do { try limited.append(wall: 1700000001, uptime: 11, axes: [1, 2, 3, 4, 5, 6]); fatalError("storage limit ignored") } catch {}
        try limited.close(reason: "storage_error")
        check(try limited.pending().count == 1)
        // Export is derived, preserves every double exactly, and never mutates transport bytes.
        let binaryHash = try ChunkIntegrity.fingerprint(final.0)
        let csv = try store.csvURL(final.0)
        let csvSummary = try ResearchStorage.summarize(url: csv, expectedID: writer.chunkID)
        check(csvSummary["sample_count"] as? Int == 5)
        let csvLines = try String(contentsOf: csv, encoding: .utf8).split(separator: "\n").dropFirst()
        var binaryRows: [[Double]] = []
        try MotionBinary.scan(final.0, expectedID: writer.chunkID) { _, values in binaryRows.append(values) }
        for (line, values) in zip(csvLines, binaryRows) {
            let numbers = line.split(separator: ",").dropFirst(2).map { Double($0)! }
            check(zip(numbers, values).allSatisfy { $0.bitPattern == $1.bitPattern }, "CSV lost double precision")
        }
        check(try ChunkIntegrity.matches(binaryHash, ChunkIntegrity.fingerprint(final.0)))
        check(try ResearchStorage(directory: phone).records().count == store.records().count, "persistent summaries changed history")
        for badData in [Data("SMKRAW04".utf8), Data((try Data(contentsOf: final.0)).dropLast()), MotionBinary.header(UUID().uuidString), MotionBinary.header(writer.chunkID) + MotionBinary.row(sequence: 0, values: [1700000000, 10, .nan, 0, 0, 0, 0, 0])] {
            let badURL = base.appendingPathComponent("bad.bin"); try badData.write(to: badURL)
            do { _ = try ResearchStorage.summarize(url: badURL, expectedID: writer.chunkID); fatalError("invalid binary accepted") } catch {}
        }
        // Pending CSV written by an older Watch build still recovers and receives an exact receipt.
        let legacyDir = base.appendingPathComponent("legacy"), legacyID = UUID().uuidString
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let legacy = legacyDir.appendingPathComponent(legacyID + ".csv")
        try Data((MotionChunkStore.header + legacyID + ",0,1700000000,10,1,2,3,4,5,6\npartial").utf8).write(to: legacy)
        let legacyStore = try MotionChunkStore(directory: legacyDir, reserveFreeBytes: 0)
        let legacyChunk = try legacyStore.pending()[0]
        let legacyReceipt = try store.receive(url: legacyChunk.0, metadata: legacyChunk.1)
        check(try legacyStore.acknowledge(legacyReceipt))
        if let fixture = ProcessInfo.processInfo.environment["BINARY_FIXTURE"] { try Data(contentsOf: final.0).write(to: URL(fileURLWithPath: fixture)) }
        print("Chunk transport: rotation, recovery, receipt, conflict, ownership and storage checks passed")
    }
}
