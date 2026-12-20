import Foundation
import QuartzCore
import Combine
import PlaybackKit

public enum ShuttleStepResult: Equatable, Sendable {
    case active(gear: Int)
    case exitedToNormalPlayback(commitTime: TimeInterval)
}

/// Long press: a monotonic target clock and one replaceable preview request.
/// Shuttle uses frame-locked stepping. Short steps and touch retain their own targets.
@MainActor
public final class MXScrubController: ObservableObject {
    public enum Direction: Equatable, Sendable { case forward, backward }

    public enum Mode: Equatable, Sendable {
        case idle
        case shortStep(Direction)
        case shuttle(gear: Int)
        case hold(Direction)
        case touchpad
    }

    public typealias PreviewSeekHandler = @MainActor (TimeInterval) async -> TimeInterval

    public static let shuttleSpeedTable: [Int] = [0, 2, 4, 8, 16, 32, 64, 128]

    @Published public private(set) var isScrubbing: Bool = false
    @Published public private(set) var isShowingBar: Bool = false
    @Published public private(set) var activeMode: Mode = .idle
    @Published public private(set) var targetTime: TimeInterval = 0
    @Published public private(set) var displayedFrameTime: TimeInterval = 0
    @Published public private(set) var actualVisualSpeed: Double = 0
    @Published public private(set) var requestedSpeed: Double = 0

    public private(set) var previewFPS = 0
    public private(set) var previewLatencyMS = 0
    private var anchorTime: TimeInterval = 0
    private var currentDuration: TimeInterval = 0
    private var sourceBytesPerSecond: Double = 0
    public func observeSourceRate(_ rate: Double) {
        if rate.isFinite && rate >= 0 { sourceBytesPerSecond = rate }
    }
    private var lastFrameWallTime: CFTimeInterval = 0
    private var currentDirectionSign: Double = 1.0
    private var hasRenderedFrameInSession: Bool = false
    private var speedSamples: [(wall: CFTimeInterval, media: TimeInterval)] = []

    private var tickTask: Task<Void, Never>?
    private var decodeLoopTask: Task<Void, Never>?
    private var shortCommitTask: Task<Void, Never>?
    private var barHideTask: Task<Void, Never>?
    private var pacer = PreviewPacer()
    private var lastAttempt: CFTimeInterval = 0
    private var previewHandler: PreviewSeekHandler?
    private var pendingPreviewTarget: TimeInterval? {
        didSet { if pendingPreviewTarget != nil { drainLatest() } }
    }
    public var movingBackward: Bool { currentDirectionSign < 0 }
    public var originTime: TimeInterval { anchorTime }
    private var lastDecodedRequestTarget: TimeInterval = -.infinity
    private var sessionEpoch: UInt64 = 0

    private var tickIntervalNs: UInt64 = PreviewTiming.interval(maxFPS: 60)
    private var panStart: TimeInterval = 0

    public func setRefreshRate(_ fps: Int) {
        tickIntervalNs = PreviewTiming.interval(maxFPS: fps)
    }

    public func shouldPresent(_ request: TimeInterval) -> Bool {
        let discrete: Bool
        if case .shortStep = activeMode { discrete = true } else { discrete = false }
        return isScrubbing && PreviewTiming.accepts(request: request, latest: targetTime,
                                                     discrete: discrete, dragging: activeMode == .touchpad)
    }

    public init() {}

    public var isShuttleActive: Bool {
        if case .shuttle = activeMode { return true }
        return false
    }

    public var isHolding: Bool {
        if case .hold = activeMode { return true }
        return false
    }

    /// Never substitute an old decoded PTS for a user's long-press target.
    public var synchronizedDisplayTime: TimeInterval {
        if case .shortStep = activeMode { return targetTime }
        if isHolding { return targetTime }
        return hasRenderedFrameInSession ? displayedFrameTime : targetTime
    }

    public var previewTime: TimeInterval? {
        isHolding && hasRenderedFrameInSession ? displayedFrameTime : nil
    }

    public var synchronizedDeltaSeconds: TimeInterval {
        synchronizedDisplayTime - anchorTime
    }

    public var speedLabel: String {
        switch activeMode {
        case .idle:
            return ""
        case .shortStep(let dir):
            return dir == .forward ? ">>>" : "<<<"
        case .shuttle(let gear):
            let synced = synchronizedDisplaySpeed(requested: requestedSpeed)
            return (gear >= 0 ? "▶▶ " : "◀◀ ") + (synced == 0 ? "…" : "\(synced)×")
        case .hold(let dir):
            let arrow = dir == .forward ? "▶▶" : "◀◀"
            return "\(arrow) 目标 \(Int(requestedSpeed.rounded()))×"
        case .touchpad:
            return synchronizedDeltaSeconds >= 0 ? ">>>" : "<<<"
        }
    }

    private func synchronizedDisplaySpeed(requested: Double) -> Int {
        let req = max(1.0, requested)
        if actualVisualSpeed < 0.5 || CACurrentMediaTime() - lastFrameWallTime > 0.65 {
            return 0
        }
        if abs(actualVisualSpeed - req) / req <= 0.18 {
            return max(1, Int(req.rounded()))
        }
        return max(1, Int(actualVisualSpeed.rounded()))
    }

    // MARK: - Mode 0: 短按连点定长跳秒

    public func triggerShortStep(
        direction: Direction,
        stepSeconds: Double,
        currentTime: TimeInterval,
        duration: TimeInterval,
        onPreviewFrame: @escaping PreviewSeekHandler,
        onCommit: @escaping @MainActor (TimeInterval) async -> Void
    ) {
        barHideTask?.cancel()
        shortCommitTask?.cancel()
        tickTask?.cancel()
        tickTask = nil

        let continuingSameShortStep: Bool
        if case .shortStep = activeMode, isScrubbing {
            continuingSameShortStep = true
        } else {
            continuingSameShortStep = false
        }

        if !isScrubbing {
            beginSession(anchor: currentTime, duration: duration)
        } else {
            currentDuration = duration
            if !continuingSameShortStep { targetTime = synchronizedDisplayTime }
        }

        let dirSign = direction == .forward ? 1.0 : -1.0
        let step = max(5.0, stepSeconds) * dirSign
        targetTime = clampTime(targetTime + step, duration: duration)
        displayedFrameTime = targetTime
        activeMode = .shortStep(direction)
        isShowingBar = true
        requestedSpeed = 8.0
        currentDirectionSign = dirSign
        pendingPreviewTarget = targetTime

        startDecodeLoopIfNeeded(onPreviewFrame: onPreviewFrame)

        shortCommitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard let self, !Task.isCancelled else { return }
            if case .shortStep = self.activeMode {
                self.commit(keepBarBriefly: true, onCommit: onCommit)
            }
        }
    }

    // MARK: - Mode 1: 多级倍速穿梭 (2x -> 4x -> 8x -> 16x -> 32x -> 64x -> 128x)

    @discardableResult
    public func stepShuttle(
        direction: Direction,
        currentTime: TimeInterval,
        duration: TimeInterval,
        onPreviewFrame: @escaping PreviewSeekHandler
    ) -> ShuttleStepResult {
        barHideTask?.cancel()
        shortCommitTask?.cancel()

        let currentGear: Int
        if case .shuttle(let g) = activeMode {
            currentGear = g
        } else {
            currentGear = 0
        }

        let maxGear = Self.shuttleSpeedTable.count - 1
        let step = direction == .forward ? 1 : -1
        let nextGear = max(-maxGear, min(maxGear, currentGear + step))
        if nextGear == 0 {
            return .exitedToNormalPlayback(commitTime: synchronizedDisplayTime)
        }

        if !isScrubbing {
            beginSession(anchor: currentTime, duration: duration)
            let initStep = 0.25 * Double(step)
            targetTime = clampTime(targetTime + initStep, duration: duration)
            pendingPreviewTarget = targetTime
        } else {
            currentDuration = duration
        }

        let absG = min(max(abs(nextGear), 1), maxGear)
        let speed = Double(Self.shuttleSpeedTable[absG])
        currentDirectionSign = nextGear >= 0 ? 1.0 : -1.0
        requestedSpeed = speed
        activeMode = .shuttle(gear: nextGear)
        isShowingBar = true

        startShuttleTickLoop(speed: speed, dirSign: currentDirectionSign)
        startDecodeLoopIfNeeded(onPreviewFrame: onPreviewFrame)
        return .active(gear: nextGear)
    }

    // MARK: - Long press: independent absolute clock, not a queue of seeks

    public func beginHold(
        direction: Direction,
        currentTime: TimeInterval,
        duration: TimeInterval,
        profile: ScrubProfile,
        onPreviewFrame: @escaping PreviewSeekHandler
    ) {
        barHideTask?.cancel()
        shortCommitTask?.cancel()

        if !isScrubbing {
            beginSession(anchor: currentTime, duration: duration)
        } else {
            currentDuration = duration
        }

        targetTime = synchronizedDisplayTime
        activeMode = .hold(direction)
        isShowingBar = true
        currentDirectionSign = direction == .forward ? 1.0 : -1.0
        let started = CACurrentMediaTime()
        let timeline = HoldTimeline(start: targetTime, duration: duration,
                                    forward: direction == .forward, profile: profile)
        requestedSpeed = profile.initialRate
        let tickDelay = tickIntervalNs
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: tickDelay)
                guard let self, !Task.isCancelled, self.isScrubbing, self.isHolding else { return }
                let sample = timeline.sample(elapsed: CACurrentMediaTime() - started)
                if self.requestedSpeed != sample.rate { self.requestedSpeed = sample.rate }
                let next = sample.targetTime
                if self.targetTime != next {
                    self.targetTime = next
                    self.pendingPreviewTarget = next
                }
                if next == 0 || next == self.currentDuration { break }
            }
        }

        startDecodeLoopIfNeeded(onPreviewFrame: onPreviewFrame)
    }

    public func commitHold(onCommit: @escaping @MainActor (TimeInterval) async -> Void) {
        guard isScrubbing else { return }
        commit(keepBarBriefly: false, onCommit: onCommit)
    }

    // MARK: - Mode 3: Siri Remote 触控板划屏

    public func beginTouchpadPan(
        currentTime: TimeInterval,
        duration: TimeInterval,
        onPreviewFrame: @escaping PreviewSeekHandler
    ) {
        barHideTask?.cancel()
        shortCommitTask?.cancel()
        tickTask?.cancel()
        tickTask = nil

        if !isScrubbing {
            beginSession(anchor: currentTime, duration: duration)
        } else {
            currentDuration = duration
        }
        panStart = synchronizedDisplayTime
        targetTime = panStart
        activeMode = .touchpad
        isShowingBar = true
        requestedSpeed = 8.0
        pendingPreviewTarget = targetTime
        startDecodeLoopIfNeeded(onPreviewFrame: onPreviewFrame)
    }

    public func updateTouchpadPan(deltaFromOrigin: Double) {
        guard isScrubbing, activeMode == .touchpad else { return }
        let next = clampTime(panStart + deltaFromOrigin, duration: currentDuration)
        guard abs(next - targetTime) > 0.001 else { return }
        currentDirectionSign = next > targetTime ? 1.0 : -1.0
        targetTime = next
        pendingPreviewTarget = next
    }

    public func commitTouchpadPan(onCommit: @escaping @MainActor (TimeInterval) async -> Void) {
        guard isScrubbing else { return }
        commit(keepBarBriefly: false, onCommit: onCommit)
    }

    // MARK: - 提交与取消

    public func commit(
        keepBarBriefly: Bool = false,
        onCommit: @escaping @MainActor (TimeInterval) async -> Void
    ) {
        guard isScrubbing else { return }
        let finalTarget = activeMode == .touchpad ? targetTime : synchronizedDisplayTime
        stopLoopsOnly()
        isScrubbing = false
        if !keepBarBriefly {
            isShowingBar = false
            activeMode = .idle
        }
        sessionEpoch &+= 1
        let epoch = sessionEpoch

        Task { @MainActor [weak self] in
            guard self?.sessionEpoch == epoch else { return }
            await onCommit(finalTarget)
            guard let self, self.sessionEpoch == epoch, !self.isScrubbing else { return }
            if keepBarBriefly {
                self.barHideTask?.cancel()
                self.barHideTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    guard let self, !Task.isCancelled, !self.isScrubbing else { return }
                    self.isShowingBar = false
                    self.activeMode = .idle
                }
            }
        }
    }

    public func cancelAll() {
        stopLoopsOnly()
        barHideTask?.cancel()
        barHideTask = nil
        sessionEpoch &+= 1
        isScrubbing = false
        isShowingBar = false
        activeMode = .idle
        actualVisualSpeed = 0
        requestedSpeed = 0
        hasRenderedFrameInSession = false
        speedSamples.removeAll(keepingCapacity: true)
    }

    // MARK: - 内部闭环时钟与单飞预览循环

    private func beginSession(anchor: TimeInterval, duration: TimeInterval) {
        stopLoopsOnly()
        sessionEpoch &+= 1
        barHideTask?.cancel()
        isScrubbing = true
        anchorTime = max(0, anchor)
        targetTime = anchorTime
        displayedFrameTime = anchorTime
        currentDuration = max(0, duration)
        pacer = PreviewPacer()
        sourceBytesPerSecond = 0
        lastAttempt = 0
        previewFPS = 0
        previewLatencyMS = 0
        lastDecodedRequestTarget = -.infinity
        actualVisualSpeed = 0
        requestedSpeed = 0
        hasRenderedFrameInSession = false
        speedSamples.removeAll(keepingCapacity: true)
        lastFrameWallTime = CACurrentMediaTime()
    }

    private func startShuttleTickLoop(speed: Double, dirSign: Double) {
        let tickDelay = tickIntervalNs
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            guard let self else { return }
            var lastWall = CACurrentMediaTime()
            while !Task.isCancelled && self.isScrubbing {
                try? await Task.sleep(nanoseconds: tickDelay)
                guard !Task.isCancelled && self.isScrubbing else { break }
                let now = CACurrentMediaTime()
                let dt = min(0.05, max(0.004, now - lastWall))
                lastWall = now
                self.advanceClock(speed: speed, dt: dt, dirSign: dirSign)
            }
        }
    }

    private func advanceClock(speed: Double, dt: Double, dirSign: Double) {
        if requestedSpeed != speed { requestedSpeed = speed }
        let desired = pacer.advance(from: targetTime, displayed: displayedFrameTime, rate: speed,
                                    elapsed: dt, forward: dirSign > 0, duration: currentDuration)
        if desired != targetTime { targetTime = desired }
        if abs(desired - displayedFrameTime) < 0.001 && hasRenderedFrameInSession { return }
        pendingPreviewTarget = desired
    }

    private func recordRenderedFrame(actualTime: TimeInterval) {
        let now = CACurrentMediaTime()
        lastFrameWallTime = now
        speedSamples.append((wall: now, media: actualTime))
        let cutoff = now - 0.65
        while speedSamples.count > 2, let first = speedSamples.first, first.wall < cutoff {
            speedSamples.removeFirst()
        }
        guard let oldest = speedSamples.first, speedSamples.count >= 2 else { return }
        let dtWall = now - oldest.wall
        guard dtWall >= 0.08 else { return }
        previewFPS = Int((Double(speedSamples.count - 1) / dtWall).rounded())
        let instantSpeed = abs(actualTime - oldest.media) / dtWall
        guard instantSpeed.isFinite else { return }
        let bounded = min(max(0, instantSpeed), max(4.0, requestedSpeed * 2.2))
        if actualVisualSpeed < 0.5 {
            actualVisualSpeed = bounded
        } else {
            actualVisualSpeed = actualVisualSpeed * 0.65 + bounded * 0.35
        }
    }

    private func startDecodeLoopIfNeeded(onPreviewFrame: @escaping PreviewSeekHandler) {
        previewHandler = onPreviewFrame
        drainLatest()
    }

    // All writers and the drain run on MainActor. A sleeping input never polls.
    private func drainLatest() {
        guard decodeLoopTask == nil, pendingPreviewTarget != nil,
              isScrubbing, let handler = previewHandler else { return }
        let epoch = sessionEpoch
        decodeLoopTask = Task { @MainActor [weak self] in
            guard let self, epoch == self.sessionEpoch else { return }
            defer {
                if epoch == self.sessionEpoch { self.decodeLoopTask = nil }
            }
            while !Task.isCancelled, self.isScrubbing, self.pendingPreviewTarget != nil {
                if self.isHolding {
                    let cadence = self.pacer.sampleInterval(readBytesPerSecond: self.sourceBytesPerSecond,
                                                           reverse: self.movingBackward)
                    let remaining = cadence - (CACurrentMediaTime() - self.lastAttempt)
                    if remaining > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                    }
                }
                // Consume only after waiting: all intervening targets have been replaced.
                guard !Task.isCancelled, self.isScrubbing, epoch == self.sessionEpoch,
                      let target = self.pendingPreviewTarget else { break }
                self.pendingPreviewTarget = nil
                let start = CACurrentMediaTime()
                let direction = self.currentDirectionSign
                if abs(target - self.lastDecodedRequestTarget) < 0.015 &&
                    (abs(self.displayedFrameTime - target) < 0.05 || start - self.lastAttempt < 0.18) {
                    continue
                }
                self.lastDecodedRequestTarget = target
                self.lastAttempt = start
                let actual = await handler(target)
                guard !Task.isCancelled, self.isScrubbing, self.sessionEpoch == epoch else { break }
                let latency = CACurrentMediaTime() - start
                self.pacer.observe(latency)
                self.previewLatencyMS = Int((latency * 1000).rounded())
                guard actual.isFinite, self.shouldPresent(target), direction == self.currentDirectionSign else { continue }
                let pts = self.clampTime(actual, duration: self.currentDuration)
                if self.hasRenderedFrameInSession && abs(pts - self.displayedFrameTime) < 0.001 { continue }
                self.displayedFrameTime = pts
                self.hasRenderedFrameInSession = true
                self.recordRenderedFrame(actualTime: pts)
            }
        }
    }

    private func stopLoopsOnly() {
        tickTask?.cancel()
        tickTask = nil
        decodeLoopTask?.cancel()
        decodeLoopTask = nil
        shortCommitTask?.cancel()
        shortCommitTask = nil
        previewHandler = nil
        pendingPreviewTarget = nil
    }

    private func clampTime(_ time: TimeInterval, duration: TimeInterval) -> TimeInterval {
        guard duration > 0 else { return max(0, time) }
        return min(max(0, time), duration)
    }
}
