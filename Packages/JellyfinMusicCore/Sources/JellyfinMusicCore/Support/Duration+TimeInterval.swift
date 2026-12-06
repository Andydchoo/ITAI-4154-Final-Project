import Foundation

extension Duration {
    /// Seconds as a `Double`.
    var timeInterval: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
