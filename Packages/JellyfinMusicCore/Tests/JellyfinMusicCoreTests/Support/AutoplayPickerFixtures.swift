import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// A server's Instant Mix as a test holds it: answers at once, fails, or waits until `release`.
/// Records every call, and whether the request was cancelled while it waited.
final class FakeInstantMix: InstantMixClient {
    enum Behavior: Sendable {
        case ids([String])
        case fail(ConnectionError)
        /// Waits for `release`; a cancelled wait ends with `CancellationError`.
        case hold
        /// Waits for `release` and keeps waiting when cancelled (a request that doesn't listen).
        case holdIgnoringCancellation
    }

    struct Call: Equatable, Sendable {
        let seedID: String
        let limit: Int
    }

    private struct State {
        var behavior: Behavior
        var calls: [Call] = []
        var cancelled = 0
        var held: [CheckedContinuation<[String], any Error>] = []
        var callWaiters: [UUID: (count: Int, continuation: CheckedContinuation<Bool, Never>)] = [:]
        /// A cancel that arrived before the wait was registered.
        var cancelBeforeWait = false
    }

    private let state: Mutex<State>

    init(_ behavior: Behavior) { state = Mutex(State(behavior: behavior)) }

    var calls: [Call] { state.withLock { $0.calls } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    func setBehavior(_ behavior: Behavior) { state.withLock { $0.behavior = behavior } }

    /// True once `count` calls were made; false (nothing hangs) when they weren't within `timeout` of real time.
    func waitForCalls(_ count: Int = 1, timeout: Duration = .seconds(10)) async -> Bool {
        let id = UUID()
        let timer = Task { [self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            let waiter = state.withLock { $0.callWaiters.removeValue(forKey: id) }
            waiter?.continuation.resume(returning: false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            let ready = state.withLock { state -> Bool in
                if state.calls.count >= count { return true }
                state.callWaiters[id] = (count, continuation)
                return false
            }
            if ready { continuation.resume(returning: true) }
        }
    }

    /// Answers every waiting call.
    func release(_ ids: [String]) {
        let held = state.withLock { state -> [CheckedContinuation<[String], any Error>] in
            defer { state.held = [] }
            return state.held
        }
        for continuation in held { continuation.resume(returning: ids) }
    }

    func instantMix(seedID: String, limit: Int) async throws -> [String] {
        let (behavior, waiters) = state.withLock { state -> (Behavior, [CheckedContinuation<Bool, Never>]) in
            state.calls.append(Call(seedID: seedID, limit: limit))
            let count = state.calls.count
            let ready = state.callWaiters.filter { count >= $0.value.count }
            for id in ready.keys { state.callWaiters.removeValue(forKey: id) }
            return (state.behavior, ready.values.map(\.continuation))
        }
        for waiter in waiters { waiter.resume(returning: true) }
        switch behavior {
        case .ids(let ids): return ids
        case .fail(let error): throw error
        case .hold: return try await wait(honoringCancellation: true)
        case .holdIgnoringCancellation: return try await wait(honoringCancellation: false)
        }
    }

    private func wait(honoringCancellation: Bool) async throws -> [String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String], any Error>) in
                let cancelNow = state.withLock { state -> Bool in
                    if honoringCancellation, state.cancelBeforeWait {
                        state.cancelBeforeWait = false
                        return true
                    }
                    state.held.append(continuation)
                    return false
                }
                if cancelNow { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            state.withLock { $0.cancelled += 1 }
            guard honoringCancellation else { return }
            let held = state.withLock { state -> [CheckedContinuation<[String], any Error>] in
                if state.held.isEmpty { state.cancelBeforeWait = true }
                defer { state.held = [] }
                return state.held
            }
            for continuation in held { continuation.resume(throwing: CancellationError()) }
        }
    }
}

/// The value of `task`, or nil (and a recorded failure, the task cancelled) when it hasn't finished within
/// `limit` of real time: a hang becomes a failing test. The limit is generous on purpose; a test never
/// asserts that something is fast, only that it finishes.
func finishes<T: Sendable>(_ task: Task<T, Never>, _ what: String, within limit: Duration = .seconds(10)) async -> T? {
    let (stream, continuation) = AsyncStream<T?>.makeStream()
    let waiter = Task { continuation.yield(await task.value) }
    let timer = Task {
        try? await Task.sleep(for: limit)
        if !Task.isCancelled { continuation.yield(nil) }
    }
    defer {
        waiter.cancel()
        timer.cancel()
    }
    for await value in stream {
        if let value { return value }
        break
    }
    Issue.record("did not finish within \(limit): \(what)")
    task.cancel()
    return nil
}
