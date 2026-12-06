import Foundation
import Network
import Synchronization

/// Tells whether iOS's Local Network privacy setting is what blocks a host.
///
/// `URLSession` reports a denied permission as an ordinary connection failure, so after
/// such a failure `ServerAccounts` asks the probe before showing an error.
public protocol LocalNetworkProbe: Sendable {
    func isDenied(host: String, port: Int) async -> Bool
}

/// Never reports a denial. For tests, previews and macOS.
public struct NoLocalNetworkProbe: LocalNetworkProbe {
    public init() {}

    public func isDenied(host: String, port: Int) async -> Bool { false }
}

/// Opens a short-lived `NWConnection` and checks whether its path is unsatisfied because
/// of `.localNetworkDenied`. Gives up after `timeout` and then reports "not denied".
public struct NetworkLocalNetworkProbe: LocalNetworkProbe {
    public var timeout: Duration

    public init(timeout: Duration = .seconds(2)) {
        self.timeout = timeout
    }

    public func isDenied(host: String, port: Int) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.AC.FinMusic.local-network-probe")
        let finished = Mutex(false)
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18

        return await withCheckedContinuation { continuation in
            @Sendable func finish(_ denied: Bool) {
                let first = finished.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard first else { return }
                connection.cancel()
                continuation.resume(returning: denied)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .waiting, .failed:
                    finish(connection.currentPath?.unsatisfiedReason == .localNetworkDenied)
                case .ready, .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) { finish(false) }
        }
    }
}
