import Foundation
import Synchronization

/// "Start if idle, run again if asked meanwhile": the work an owner schedules from many
/// places but wants to run one pass at a time.
///
/// - A request while nothing runs starts a task: it waits `delay` (if any), then runs the
///   operation once (a pass).
/// - A request while the task still waits out its delay is covered by the coming pass.
/// - A request while a pass runs is remembered: the pass may already have read what the
///   request changed, so one more pass follows (after that request's delay, with its
///   operation). Several such requests cause one more pass, not several.
/// - The task is cleared in the same locked step that finds no further request, so a
///   request can never fall between a pass's end and the clearing.
///
/// The operation hops to its owner itself (`{ [weak self] in await self?.pass() }`); the
/// owner's own conditions (closed, no client) belong at the start of that pass.
final class CoalescingTask: Sendable {
    typealias Operation = @Sendable () async -> Void

    private struct Request {
        var delay: Duration
        var operation: Operation
    }

    private struct State {
        var task: Task<Void, Never>?
        /// Identifies `task`: a cancelled run must not touch its successor's state.
        var run = 0
        /// A pass has begun (the delay is over).
        var inPass = false
        var next: Request?
    }

    private let state = Mutex(State())

    init() {}

    /// Asks for a pass of `operation`, after `delay` when this request starts the task.
    func schedule(after delay: Duration = .zero, _ operation: @escaping Operation) {
        let request = Request(delay: delay, operation: operation)
        state.withLock { state in
            guard state.task == nil else {
                if state.inPass { state.next = request }
                return
            }
            state.run += 1
            let run = state.run
            state.task = Task { [weak self] in await self?.perform(request, run: run) }
        }
    }

    /// Whether a pass is waiting or running.
    var isActive: Bool { state.withLock { $0.task != nil } }

    /// Waits until no pass is waiting or running.
    func wait() async {
        while let task = state.withLock({ $0.task }) {
            await task.value
        }
    }

    /// Drops a waiting pass and any remembered request; a running pass is cancelled and no
    /// pass follows it. A later request starts again.
    func cancel() {
        let task = state.withLock { state -> Task<Void, Never>? in
            defer {
                state.task = nil
                state.run += 1
                state.inPass = false
                state.next = nil
            }
            return state.task
        }
        task?.cancel()
    }

    private func perform(_ first: Request, run: Int) async {
        var request = first
        while true {
            if request.delay > .zero { try? await Task.sleep(for: request.delay) }
            let begins = state.withLock { state -> Bool in
                guard state.run == run else { return false }
                state.inPass = true
                return true
            }
            guard begins else { return }
            await request.operation()
            let next = state.withLock { state -> Request? in
                guard state.run == run else { return nil }
                state.inPass = false
                defer { state.next = nil }
                if let next = state.next { return next }
                state.task = nil
                return nil
            }
            guard let next else { return }
            request = next
        }
    }
}
