import Foundation

/// Attempt identities reject late authorization/runtime callbacks after stop or restart.
struct CaptureLifecycle {
    enum Phase: String { case stopped, preparing, recording, stopping, failed }
    private(set) var phase: Phase = .stopped
    private(set) var attempt: UUID?
    var busy: Bool { [.preparing, .recording, .stopping].contains(phase) }
    mutating func begin() -> UUID? {
        guard !busy else { return nil }
        let id = UUID(); attempt = id; phase = .preparing; return id
    }
    mutating func running(_ id: UUID) -> Bool {
        guard attempt == id, phase == .preparing else { return false }
        phase = .recording; return true
    }
    mutating func fail(_ id: UUID) -> Bool {
        guard attempt == id, phase == .preparing else { return false }
        finish(failed: true); return true
    }
    mutating func stop() { attempt = nil; phase = .stopping }
    mutating func finish(failed: Bool = false) { attempt = nil; phase = failed ? .failed : .stopped }
}
