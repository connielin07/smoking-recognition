import Foundation

@main
struct Tests {
    static func main() {
        var state = CaptureLifecycle()
        // A duplicate start cannot replace the original attempt or its data ownership.
        let first = state.begin()!
        precondition(state.phase == .preparing && state.busy)
        precondition(state.begin() == nil && state.attempt == first)
        precondition(state.running(first))
        precondition(state.phase == .recording && state.begin() == nil)
        precondition(!state.running(first) && !state.fail(first))
        state.stop()
        precondition(state.phase == .stopping && state.begin() == nil)
        state.finish()
        // Cancel during authorization/startup: late success and failure must be ignored.
        let canceled = state.begin()!
        state.stop(); state.finish()
        precondition(!state.running(canceled) && !state.fail(canceled))
        let later = state.begin()!
        precondition(!state.running(canceled) && !state.fail(canceled))
        precondition(state.attempt == later && state.phase == .preparing)
        // Permission denial or runtime startup failure leaves a retryable failed state.
        precondition(state.fail(later))
        precondition(state.phase == .failed && !state.busy)
        precondition(!state.running(later))
        let retry = state.begin()!
        precondition(state.running(retry))
        // Runtime termination ends the collection; its callbacks cannot restart it.
        state.stop(); state.finish(failed: true)
        precondition(!state.running(retry) && !state.fail(retry))
        precondition(state.phase == .failed && !state.busy)
        print("Capture lifecycle tests passed: duplicate starts, cancellation, stale callbacks, startup failure, retry and termination")
    }
}
