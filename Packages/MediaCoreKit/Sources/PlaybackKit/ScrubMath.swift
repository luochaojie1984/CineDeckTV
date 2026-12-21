import Foundation

/// 快进档位：起手倍速、指数增长率、封顶。
public struct ScrubProfile: Sendable, Equatable {
    public let initialRate: Double
    public let growth: Double
    public let ceiling: Double
    public let startDelay: Double

    public init(initialRate: Double, growth: Double, ceiling: Double, startDelay: Double = 0.18) {
        self.initialRate = initialRate
        self.growth = growth
        self.ceiling = ceiling
        self.startDelay = startDelay
    }

    public static let fine = ScrubProfile(initialRate: 4, growth: 2.15, ceiling: 60)
    public static let standard = ScrubProfile(initialRate: 6, growth: 2.25, ceiling: 120)
    public static let turbo = ScrubProfile(initialRate: 10, growth: 6.0, ceiling: 240)
}

/// 单拍解算结果：目标时间、当前倍速、是否被单调规则丢弃。
public struct ScrubTick: Sendable, Equatable {
    public let targetTime: Double
    public let rate: Double
    public let rejected: Bool
}

/// 快进/快退的纯数学部分（无 UIKit，可在 Linux 单测）。
///
/// 三条硬规则（设计规划 5.5 / 6.3 #13）：
/// 1. 曲线：min(ceiling, initial * growth^t)，t 为按住时长（秒，扣掉 0.18s 起手）。
/// 2. 单调：快进绝不渲染比已显示帧更早的 PTS（容差 0.05s）；快退同理不渲染更晚的帧。
/// 3. 长 GOP 跨越：快退卡在同一关键帧且落后 >= 1.0s 时，按 -1.0s -> -9.5s 阶梯强制跨 GOP。
public struct ScrubMath: Sendable {
    public let profile: ScrubProfile
    public let duration: Double
    public let frameDuration: Double

    public init(profile: ScrubProfile, duration: Double, frameDuration: Double = 1.0 / 24.0) {
        self.profile = profile
        self.duration = max(0, duration)
        self.frameDuration = frameDuration
    }

    /// 按住 elapsed 秒后的倍速。
    public func rate(after elapsed: Double) -> Double {
        guard elapsed > profile.startDelay else { return 0 }
        let t = elapsed - profile.startDelay
        return min(profile.ceiling, profile.initialRate * pow(profile.growth, t))
    }

    /// Elapsed since UIKit recognized the hold (the 180 ms gesture delay is already paid).
    /// Integrate the exponential ramp, then advance at exactly the cap. I/O has no vote
    /// in the next request; a late decoder takes only the latest one.
    public func holdSample(anchor: Double, seconds: Double, forward: Bool) -> ScrubTick {
        let t = seconds.isFinite ? max(0, seconds) : 0
        let start = min(profile.initialRate, profile.ceiling)
        let k = log(profile.growth)
        let ramp = k > 0 && start > 0 ? log(profile.ceiling / start) / k : 0
        let rising = min(t, ramp)
        let distance = ramp > 0
            ? start * expm1(k * rising) / k + profile.ceiling * (t - rising)
            : start * t
        let speed = ramp > 0 && t >= ramp ? profile.ceiling : start * exp(k * rising)
        let value = anchor + (forward ? distance : -distance)
        return ScrubTick(targetTime: min(duration, max(0, value)), rate: speed, rejected: false)
    }

    /// 单拍推进：forward = true 表示快进。
    public func tick(elapsed: Double, displayedTime: Double, forward: Bool, tickInterval: Double = 1.0 / 30.0) -> ScrubTick {
        let currentRate = rate(after: elapsed)
        guard currentRate > 0 else {
            return ScrubTick(targetTime: displayedTime, rate: 0, rejected: false)
        }
        let step = currentRate * tickInterval
        var target = forward ? displayedTime + step : displayedTime - step
        if forward {
            if target < displayedTime - 0.05 { target = displayedTime }
        } else {
            if target > displayedTime + 0.05 { target = displayedTime }
        }
        let clamped = min(max(0, target), max(0, duration))
        return ScrubTick(targetTime: clamped, rate: currentRate, rejected: clamped == displayedTime && step > 0)
    }

    /// 长 GOP 卡住判据：同一关键帧内多次推进仍落后 >= 1.0s 时，强制跨到前一个关键帧。
    /// 返回 nil 表示不触发阶梯。
    public func backwardGOPJump(displayedTime: Double, targetTime: Double, keyframeInterval: Double = 8.36) -> Double? {
        let lag = displayedTime - targetTime
        guard lag >= 1.0, lag < keyframeInterval else { return nil }
        let stepped = displayedTime - keyframeInterval - 1.0
        return max(0, min(stepped, displayedTime - 1.0))
    }

    /// 松手后的落点：以屏幕所见帧为准（关键帧 seek），不回退到更早位置。
    public func releaseTarget(displayedTime: Double, forward: Bool) -> Double {
        min(max(0, displayedTime), max(0, duration))
    }

    /// 短按跳秒的合并：连续点按按次数累加，单次上限 15s。
    public static func mergedJump(shortPressCount: Int, unit: Double = 5) -> Double {
        let capped = min(max(1, shortPressCount), 3)
        return min(15, unit * Double(capped))
    }
}

/// Wall-time budget for a single in-flight decode and one replaceable target.
/// All times are seconds, not frame counts; the network need not sustain the display rate.
public struct PreviewPacer: Sendable {
    public private(set) var latency: Double = 0.065
    public init() {}

    public mutating func observe(_ seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        latency += 0.25 * (min(0.35, max(0.008, seconds)) - latency)
    }

    public func advance(from target: Double, displayed: Double, rate: Double,
                        elapsed: Double, forward: Bool, duration: Double) -> Double {
        let sign = forward ? 1.0 : -1.0
        let speed = max(0, rate)
        let budget = max(1.0, speed * min(0.32, max(0.08, latency * 1.6)))
        let step = speed * min(0.05, max(0, elapsed))
        let lead = (target - displayed) * sign
        // A landed keyframe ahead of the clock becomes the new anchor, not a reason to spin.
        let next = displayed + sign * max(lead, min(budget, max(0, lead) + step))
        return min(max(0, next), max(0, duration))
    }
}

/// One session spans rapid re-presses until the final landing finishes.
public struct ScrubSession: Sendable {
    public private(set) var epoch: UInt64 = 0
    public private(set) var resume = false
    public private(set) var rate: Double = 1
    public private(set) var landing: Double?
    public private(set) var active = false

    public init() {}

    public mutating func begin(playing: Bool, rate: Double) {
        if !active {
            resume = playing
            self.rate = rate.isFinite && rate > 0 ? rate : 1
        }
        epoch &+= 1
        active = true
        landing = nil
    }

    public mutating func release(at position: Double) -> UInt64 {
        epoch &+= 1
        landing = position
        return epoch
    }

    public mutating func finish(_ ticket: UInt64) -> Bool {
        guard ticket == epoch, active, landing != nil else { return false }
        reset()
        return true
    }

    public mutating func reset() {
        epoch &+= 1
        active = false
        landing = nil
    }
}

/// Source-time policy. A decoder needs predicted frames only near its current cursor;
/// across a large gap it is cheaper to seek to an independent packet.
public enum LivePreviewPolicy {
    public static func sequential(gap: Double, rate: Double, hardware: Bool) -> Bool {
        guard hardware, gap.isFinite, gap > 0 else { return false }
        return gap <= (rate <= 10 ? 1.5 : 0.38)
    }

    public static func reverseSample(times: [Double], target: Double, displayed: Double,
                                     rate: Double) -> Int? {
        guard target.isFinite, displayed.isFinite, target < displayed, rate <= 12 else { return nil }
        let tolerance = min(0.24, max(0.085, rate / 45))
        return times.indices.filter {
            times[$0] < displayed - 0.01 && abs(times[$0] - target) <= tolerance
        }.min { abs(times[$0] - target) < abs(times[$1] - target) }
    }
}

public enum PreviewTiming {
    // A direction switch/list of taps supersedes an in-flight frame. During a
    // continuous hold use completed frames instead of starving a slow decoder.
    public static func accepts(request: Double, latest: Double, discrete: Bool, dragging: Bool) -> Bool {
        guard request.isFinite, latest.isFinite else { return false }
        let drift = abs(latest - request)
        return discrete ? drift < 0.01 : (!dragging || drift < 2.0)
    }
    public static func interval(maxFPS: Int) -> UInt64 {
        1_000_000_000 / UInt64(min(120, max(30, maxFPS)))
    }
    public static func reverseStride(width: Int, height: Int, rate: Double) -> Double {
        let large = width >= 3000 || height >= 2000
        return min(0.32, max(large ? 0.15 : 0.09, rate / 55))
    }
}

/// Only continue a positively identified sequence. The caller supplies one
/// directory from its existing listing, not a recursive library scan.
public struct EpisodeKey: Equatable, Sendable {
    public let series: String
    public let number: Int
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?i)^(.*?)(?:S(\d{1,2})[ ._-]*E(\d{1,3})(?!\d)|(?:^|[ ._-])EP?(\d{1,3})(?![a-z0-9])|第[ ]*(\d{1,3})[ ]*[集話话])"#)
    public init?(_ filename: String) {
        let base = (filename as NSString).deletingPathExtension.precomposedStringWithCompatibilityMapping
        guard base.utf8.count <= 2048,
              base.range(of: #"(?i)预告|預告|花絮|片花|广告|廣告|特典|试看|(?:^|\W|_)(?:sample|trailer|teaser|extras?|promo)(?:\W|_|$)"#,
                         options: .regularExpression) == nil,
              let m = Self.pattern.firstMatch(in: base, range: NSRange(base.startIndex..., in: base))
        else { return nil }
        func field(_ n: Int) -> String {
            guard let r = Range(m.range(at: n), in: base) else { return "" }
            return String(base[r])
        }
        let label = field(1).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        let index = Int(field(3)) ?? Int(field(4)) ?? Int(field(5)) ?? 0
        guard index > 0 else { return nil }
        series = label + "/s" + String(Int(field(2)) ?? -1)
        number = index
    }

    public static func next(after name: String, in siblings: [String]) -> Int? {
        guard let current = Self(name) else { return nil }
        var match: Int?
        for (i, other) in siblings.enumerated() {
            guard let key = Self(other), key.series == current.series, key.number == current.number + 1 else { continue }
            if match != nil { return nil }
            match = i
        }
        return match
    }
}

/// User-supplied marks are reusable within one season; never infer an intro
/// from just a title or guess a credits timestamp for a different-length cut.
public struct EpisodeMarks: Codable, Equatable, Sendable {
    public var introEnd: Double?
    public var creditsLength: Double?
    public var referenceDuration: Double?
    public init() {}
    public func introTarget(position: Double, duration: Double) -> Double? {
        guard let end = introEnd, position.isFinite, (0..<4).contains(position), duration.isFinite,
              (5...600).contains(end), end <= duration * 0.25 else { return nil }
        return end
    }
    public func creditsStart(duration: Double) -> Double? {
        guard let tail = creditsLength, let ref = referenceDuration, duration.isFinite, duration > 0,
              (8...600).contains(tail), tail <= duration * 0.20,
              abs(duration - ref) <= min(120, ref * 0.08) else { return nil }
        return duration - tail
    }
}
