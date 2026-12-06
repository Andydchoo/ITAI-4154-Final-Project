import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Lets a test hold a pass open and learn when it began, without polling.
private final class PassGate: Sendable {
    private struct State {
        var passes = 0
        var open = false
        var waiting: [CheckedContinuation<Void, Never>] = []
        var began: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var passes: Int { state.withLock(\.passes) }

    /// A pass: counts itself, then waits until the gate is open.
    func pass() async {
        await withCheckedContinuation { continuation in
            let began = state.withLock { state -> [CheckedContinuation<Void, Never>] in
                state.passes += 1
                if state.open {
                    continuation.resume()
                } else {
                    state.waiting.append(continuation)
                }
                defer { state.began = [] }
                return state.began
            }
            began.forEach { $0.resume() }
        }
    }

    /// Returns once at least `count` passes have begun.
    func began(_ count: Int) async {
        while state.withLock({ $0.passes }) < count {
            await withCheckedContinuation { continuation in
                let already = state.withLock { state -> Bool in
                    if state.passes >= count { return true }
                    state.began.append(continuation)
                    return false
                }
                if already { continuation.resume() }
            }
        }
    }

    /// Lets the waiting passes, and every later one, go on.
    func open() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.open = true
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }

    /// Lets the waiting passes go on; later ones wait again.
    func releaseWaiting() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

@Suite("Coalescing task")
struct CoalescingTaskTests {
    @Test func aRequestWhileIdleRunsOnePass() async {
        let gate = PassGate()
        gate.open()
        let task = CoalescingTask()
        #expect(!task.isActive)
        task.schedule { await gate.pass() }
        await task.wait()
        #expect(gate.passes == 1)
        #expect(!task.isActive)
    }

    @Test func requestsDuringAPassCauseOneMorePassNotSeveral() async {
        let gate = PassGate()
        let task = CoalescingTask()
        task.schedule { await gate.pass() }
        await gate.began(1)
        for _ in 0..<5 { task.schedule { await gate.pass() } }
        #expect(gate.passes == 1, "one pass at a time")
        #expect(task.isActive)
        gate.open()
        await task.wait()
        #expect(gate.passes == 2)
    }

    @Test func aRequestDuringTheSecondPassCausesAThird() async {
        let gate = PassGate()
        let task = CoalescingTask()
        task.schedule { await gate.pass() }
        await gate.began(1)
        task.schedule { await gate.pass() }
        gate.releaseWaiting()
        await gate.began(2)
        task.schedule { await gate.pass() }
        gate.open()
        await task.wait()
        #expect(gate.passes == 3)
    }

    @Test func theFollowingPassUsesTheLatestRequestsOperation() async {
        let gate = PassGate()
        let ran = Mutex<[String]>([])
        let task = CoalescingTask()
        task.schedule {
            ran.withLock { $0.append("first") }
            await gate.pass()
        }
        await gate.began(1)
        task.schedule { ran.withLock { $0.append("second") } }
        task.schedule { ran.withLock { $0.append("third") } }
        gate.open()
        await task.wait()
        #expect(ran.withLock { $0 } == ["first", "third"])
    }

    @Test func requestsWhileThePassStillWaitsOutItsDelayAreCoveredByIt() async {
        let gate = PassGate()
        gate.open()
        let task = CoalescingTask()
        // Long enough that the four requests after the first arrive before the pass begins, also on a loaded Mac.
        task.schedule(after: .seconds(1)) { await gate.pass() }
        for _ in 0..<4 { task.schedule(after: .seconds(1)) { await gate.pass() } }
        #expect(gate.passes == 0, "the delay comes first")
        await task.wait()
        #expect(gate.passes == 1)
    }

    @Test func aRequestDuringADelayedPassRunsAgainAfterItsOwnDelay() async {
        let gate = PassGate()
        let clock = ContinuousClock()
        let task = CoalescingTask()
        task.schedule(after: .milliseconds(20)) { await gate.pass() }
        await gate.began(1)
        let asked = clock.now
        task.schedule(after: .milliseconds(150)) { await gate.pass() }
        gate.open()
        await task.wait()
        #expect(gate.passes == 2)
        #expect(clock.now - asked >= .milliseconds(150))
    }

    @Test func cancellingDropsAWaitingPassAndALaterRequestStartsAgain() async {
        let gate = PassGate()
        gate.open()
        let task = CoalescingTask()
        task.schedule(after: .seconds(600)) { await gate.pass() }
        task.cancel()
        #expect(!task.isActive)
        await task.wait()
        #expect(gate.passes == 0)
        task.schedule { await gate.pass() }
        await task.wait()
        #expect(gate.passes == 1)
    }

    @Test func cancellingDuringAPassRunsNoFollowingPass() async {
        let gate = PassGate()
        let task = CoalescingTask()
        task.schedule { await gate.pass() }
        await gate.began(1)
        task.schedule { await gate.pass() }
        task.cancel()
        #expect(!task.isActive)
        gate.open()
        await task.wait()
        #expect(gate.passes == 1)
    }

    /// The defect this helper exists to rule out: a request made between a pass's end and
    /// the clearing of its task was dropped. Here every request is followed by a pass that
    /// began after it, whatever the interleaving.
    @Test func noRequestIsLostBetweenAPassAndTheClearing() async {
        let asked = Mutex(0)
        let seen = Mutex(0)
        let task = CoalescingTask()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<500 {
                        asked.withLock { $0 += 1 }
                        task.schedule {
                            let now = asked.withLock { $0 }
                            seen.withLock { $0 = max($0, now) }
                        }
                        await Task.yield()
                    }
                }
            }
        }
        await task.wait()
        #expect(seen.withLock { $0 } == 4_000)
        #expect(asked.withLock { $0 } == 4_000)
    }
}
