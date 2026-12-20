import Foundation

/// elapsed = monotonic seconds since the remote recognized a hold. The remote
/// already waited for its long-press threshold. Do not wait a second time.
/// Integrate the curve analytically: a late decoder or a skipped UI tick must
/// not discard time or cause queued work to be replayed in a burst.
public struct HoldTimeline: Sendable {
    private let start: Double
    private let duration: Double
    private let sign: Double
    private let initial: Double
    private let maximum: Double
    private let growthLog: Double
    private let rampSeconds: Double

    public init(start: Double, duration: Double, forward: Bool, profile: ScrubProfile) {
        let length = duration.isFinite ? max(0, duration) : 0
        self.duration = length
        self.start = start.isFinite ? min(length, max(0, start)) : 0
        self.sign = forward ? 1 : -1
        let first = max(1, profile.initialRate)
        let limit = max(first, profile.ceiling)
        let exponent = log(max(1, profile.growth))
        self.initial = first
        self.maximum = limit
        self.growthLog = exponent
        self.rampSeconds = exponent > 0 ? log(limit / first) / exponent : .infinity
    }

    public func sample(elapsed: TimeInterval) -> ScrubTick {
        let time = elapsed.isFinite ? max(0, elapsed) : 0
        let phase = min(time, rampSeconds)
        let distance = growthLog > 0 ? initial * expm1(phase * growthLog) / growthLog : initial * phase
        let unbounded = start + sign * (distance + maximum * max(0, time - phase))
        let target = min(duration, max(0, unbounded))
        let speed = time >= rampSeconds ? maximum : min(maximum, initial * exp(phase * growthLog))
        return ScrubTick(targetTime: target, rate: speed, rejected: false)
    }
}
