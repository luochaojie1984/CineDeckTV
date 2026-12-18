/// The proxy already has a separate LRU. Do not duplicate its entire budget in libmpv.
/// Reserve a smaller back buffer for short reversals over a variable-latency LAN.
public struct MPVBufferBudget: Sendable, Equatable {
    public let forwardBytes: Int
    public let reverseBytes: Int

    public init(cacheBytes: Int) {
        let mib = 1024 * 1024
        forwardBytes = min(48 * mib, max(8 * mib, cacheBytes / 3))
        reverseBytes = min(12 * mib, forwardBytes / 4)
    }
}
