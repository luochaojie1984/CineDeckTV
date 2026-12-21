import Foundation
import UIKit
import SubtitleKit

/// 四引擎路由：默认 KSPlayer 5.6.2 为主力（真机），同时完整保留 FSPlayer 与 AVPlayer；
/// 自动模式下按 KSPlayer -> FSPlayer -> AVPlayer 无感回退，亦支持播放中随时热切内核与软硬解码。
@MainActor
public final class PlaybackCoordinator: ObservableObject {
    public enum EngineKind: String, Sendable, CaseIterable {
        case automatic, ksplayer, fsplayer, mpv, avplayer
        public var displayName: String {
            switch self {
            case .automatic: return "自动 (KS 优先)"
            case .ksplayer: return "KSPlayer"
            case .fsplayer: return "FSPlayer"
            case .mpv: return "MPV"
            case .avplayer: return "AVPlayer"
            }
        }
    }

    public let ksEngine = KSEngineAdapter()
    public let fsEngine = FSPlayerEngineAdapter()
    public let mpvEngine = MPVEngineAdapter()
    public let avEngine = AVPlayerEngineAdapter()

    @Published public private(set) var activeEngine: EngineKind = KSEngineAdapter.isAvailable ? .ksplayer : .fsplayer
    @Published public private(set) var currentPreference: EngineKind = .automatic
    @Published public private(set) var isPlaying = false
    @Published public private(set) var isBuffering = false
    @Published public private(set) var statusText = "准备中"
    @Published public private(set) var currentTime: TimeInterval = 0
    @Published public private(set) var duration: TimeInterval = 0
    @Published public private(set) var layerRevision = 0
    @Published public private(set) var lastError: String?
    @Published public private(set) var fallbackNotice: String?
    @Published public private(set) var audioTracks: [MediaTrackItem] = []
    @Published public private(set) var embeddedSubtitleTracks: [MediaTrackItem] = []
    @Published public private(set) var isHardwareDecode = true
    @Published public private(set) var currentPlaybackRate: Double = 1.0
    @Published public private(set) var currentScalingMode: ScalingMode = .aspectFit
    @Published public private(set) var techStats = PlaybackTechStats()

    public var onPlaybackFinished: (() -> Void)?
    public var onPreparedForSmokeTest: (() -> Void)?
    public var onFirstFrameForSmokeTest: (() -> Void)?

    private var current: (any PlayerEngine)?
    private var seekEpoch: UInt64 = 0
    private var generation: UInt64 = 0
    private var currentURL: String = ""
    private var currentFileName: String = ""
    private var currentOptions = EngineLoadOptions()
    private var didFallbackKS = false
    private var didRetryFSForCurrentItem = false
    private var didFallbackForCurrentItem = false

    private static func isAVPlayerCompatibleContainer(_ fileName: String) -> Bool {
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        if ext.isEmpty { return true }
        return ["mp4", "m4v", "mov", "ts", "m2ts", "m3u8", "mp3", "m4a", "aac"].contains(ext)
    }

    public init() {
        wireCallbacks()
    }

    public var engine: (any PlayerEngine)? { current }

    public func load(url: String, fileName: String = "", startAt: TimeInterval, options: EngineLoadOptions, preference: EngineKind = .automatic) {
        generation &+= 1
        seekEpoch &+= 1
        currentURL = url
        currentFileName = fileName
        currentOptions = options
        currentPreference = preference
        didFallbackKS = false
        didRetryFSForCurrentItem = false
        didFallbackForCurrentItem = false
        lastError = nil
        fallbackNotice = nil
        audioTracks = []
        embeddedSubtitleTracks = []
        currentTime = max(0, startAt)
        duration = 0
        isHardwareDecode = options.hardwareDecode
        currentPlaybackRate = options.playbackRate
        currentScalingMode = options.scaling

        isBuffering = false
        mpvEngine.shutdown()
        switch preference {
        case .automatic:
            if KSEngineAdapter.isAvailable {
                startKS(url: url, startAt: startAt, options: options, allowFallback: true)
            } else {
                startFS(url: url, startAt: startAt, options: options, allowFallback: true)
            }
        case .ksplayer:
            if KSEngineAdapter.isAvailable {
                startKS(url: url, startAt: startAt, options: options, allowFallback: false)
            } else {
                fallbackNotice = "模拟器环境使用 FSPlayer，真机默认 KSPlayer"
                startFS(url: url, startAt: startAt, options: options, allowFallback: true)
            }
        case .fsplayer:
            startFS(url: url, startAt: startAt, options: options, allowFallback: false)
        case .mpv:
            startMPV(url: url, startAt: startAt, options: options)
        case .avplayer:
            startAV(url: url, startAt: startAt, options: options)
        }
    }

    public func play() {
        seekEpoch &+= 1
        current?.play()
        isPlaying = true
    }

    public func pause() {
        seekEpoch &+= 1
        current?.pause()
        isPlaying = false
    }

    public func seek(to time: TimeInterval, accurate: Bool = false) {
        seekEpoch &+= 1
        current?.seek(to: time, accurate: accurate)
        currentTime = max(0, time)
    }

    /// 异步精准定位并等待主引擎就绪，避免快进松手后清屏黑闪。
    public func seekAndWait(to time: TimeInterval, accurate: Bool = false, resumePlaying: Bool, restoringRate: Double) async {
        guard !Task.isCancelled else { return }
        let clamped = duration > 0 ? min(max(0, time), max(0, duration - 0.5)) : max(0, time)
        seekEpoch &+= 1
        let epoch = seekEpoch
        let engine = activeEngine
        switch engine {
        case .mpv:
            _ = await mpvEngine.seekAndWait(clamped, accurate: accurate)
        case .ksplayer:
            // Keep the core paused until we know this is still the newest seek.
            await ksEngine.seekAsync(to: clamped, accurate: accurate, autoPlay: false)
        case .fsplayer, .automatic:
            _ = await fsEngine.seekToKeyframePreview(at: clamped, timeoutMs: 700, accurate: accurate)
        case .avplayer:
            _ = await avEngine.seekToKeyframePreview(at: clamped, accurate: accurate)
        }
        guard !Task.isCancelled, epoch == seekEpoch, engine == activeEngine else { return }
        setPlaybackRate(restoringRate)
        setMuted(false)
        if resumePlaying { current?.play() } else { current?.pause() }
        currentTime = clamped
        isPlaying = resumePlaying
    }

    public func seekToKeyframePreview(at time: TimeInterval) async -> TimeInterval {
        let epoch = seekEpoch
        let actual: TimeInterval
        switch activeEngine {
        case .mpv:
            actual = await mpvEngine.seekAndWait(time, accurate: false)
        case .ksplayer:
            actual = await ksEngine.seekToKeyframePreview(at: time)
        case .fsplayer, .automatic:
            actual = await fsEngine.seekToKeyframePreview(at: time)
        case .avplayer:
            actual = await avEngine.seekToKeyframePreview(at: time)
        }
        guard epoch == seekEpoch, !Task.isCancelled else { return currentTime }
        currentTime = actual
        return actual
    }

    public func stepToNextFrame() {
        if activeEngine == .mpv { mpvEngine.step(); return }
        if activeEngine == .fsplayer {
            fsEngine.stepToNextFrame()
            currentTime = fsEngine.currentTime
        }
    }

    public func setPlaybackRate(_ rate: Double) {
        currentOptions.playbackRate = rate
        currentPlaybackRate = rate
        applyTemporaryRate(rate)
    }

    /// A held 3x gesture is not a user preference and must not leak into a fallback load.
    public func applyTemporaryRate(_ rate: Double) {
        switch activeEngine {
        case .mpv: mpvEngine.setPlaybackRate(rate)
        case .ksplayer: ksEngine.setPlaybackRate(rate)
        case .fsplayer, .automatic: fsEngine.setPlaybackRate(rate)
        case .avplayer: avEngine.setPlaybackRate(rate)
        }
    }

    public func setScalingMode(_ scaling: ScalingMode) {
        currentOptions.scaling = scaling
        currentScalingMode = scaling
        switch activeEngine {
        case .mpv: mpvEngine.setScalingMode(scaling)
        case .ksplayer: ksEngine.setScalingMode(scaling)
        case .fsplayer, .automatic: fsEngine.setScalingMode(scaling)
        case .avplayer: avEngine.setScalingMode(scaling)
        }
    }

    public func setMuted(_ muted: Bool) {
        switch activeEngine {
        case .mpv: mpvEngine.setMuted(muted)
        case .ksplayer: ksEngine.setMuted(muted)
        case .fsplayer, .automatic: fsEngine.setMuted(muted)
        case .avplayer: avEngine.setMuted(muted)
        }
    }

    public func selectAudioTrack(_ trackID: Int32) {
        switch activeEngine {
        case .mpv:
            mpvEngine.selectAudio(trackID)
        case .ksplayer:
            ksEngine.selectAudioTrack(id: trackID)
        case .fsplayer, .automatic:
            fsEngine.selectStream(index: trackID)
        case .avplayer:
            Task { await avEngine.selectAudioOption(index: trackID) }
        }
    }

    public func selectSubtitleTrack(_ trackID: Int32) {
        switch activeEngine {
        case .mpv:
            mpvEngine.selectSubtitle(trackID)
        case .ksplayer:
            ksEngine.selectSubtitleTrack(id: trackID)
        case .fsplayer, .automatic:
            fsEngine.selectStream(index: trackID)
        case .avplayer:
            break
        }
    }

    public func disableEmbeddedSubtitle() {
        switch activeEngine {
        case .mpv:
            mpvEngine.selectSubtitle(nil)
        case .ksplayer:
            ksEngine.disableEmbeddedSubtitle()
        case .fsplayer, .automatic:
            fsEngine.closeSubtitleStream()
        case .avplayer:
            break
        }
    }

    @discardableResult
    public func loadExternalSubtitle(localFileURL: URL) -> Bool {
        guard activeEngine == .fsplayer else { return false }
        return fsEngine.loadExternalSubtitle(localFileURL: localFileURL)
    }

    public func applySubtitleStyle(_ style: SubtitleStyleConfig) {
        if activeEngine == .mpv { mpvEngine.subtitleStyle(style) }
        if activeEngine == .fsplayer {
            fsEngine.applySubtitleStyle(style)
        }
    }

    @discardableResult
    public func switchDecoder(hardware: Bool) -> Bool {
        currentOptions.hardwareDecode = hardware
        switch activeEngine {
        case .mpv:
            mpvEngine.switchDecoder(hardware: hardware)
            isHardwareDecode = hardware
            return true
        case .ksplayer:
            let ok = ksEngine.switchDecoder(hardware: hardware)
            if ok {
                isHardwareDecode = hardware
                layerRevision = ksEngine.layerRevision
                refreshTechStats()
            }
            return ok
        case .fsplayer, .automatic:
            let ok = fsEngine.switchDecoder(hardware: hardware)
            if ok {
                isHardwareDecode = hardware
                refreshTechStats()
            }
            return ok
        case .avplayer:
            isHardwareDecode = true
            return false
        }
    }

    public func refreshTechStats() {
        switch activeEngine {
        case .mpv:
            techStats = mpvEngine.stats
            isHardwareDecode = techStats.isHardwareDecode
        case .ksplayer:
            techStats = ksEngine.captureTechStats()
        case .fsplayer, .automatic:
            techStats = fsEngine.captureTechStats()
        case .avplayer:
            techStats = avEngine.captureTechStats()
        }
    }

    public func shutdown() {
        generation &+= 1
        seekEpoch &+= 1
        ksEngine.shutdown()
        fsEngine.shutdown()
        avEngine.shutdown()
        mpvEngine.shutdown()
        current = nil
        isPlaying = false
        isBuffering = false
        DisplayModeCoordinator.shared.reset()
    }

    // MARK: - 内部回调与四引擎路由

    private func wireCallbacks() {
        mpvEngine.onClock = { [weak self] in
            guard let self, self.activeEngine == .mpv else { return }
            let mpv = self.mpvEngine
            self.currentTime = mpv.currentTime
            if mpv.duration > 0 { self.duration = mpv.duration }
            if self.isPlaying != mpv.isPlaying { self.isPlaying = mpv.isPlaying }
            if self.isBuffering != mpv.isBuffering { self.isBuffering = mpv.isBuffering }
        }
        mpvEngine.onTracks = { [weak self] audio, subs in
            guard let self, self.activeEngine == .mpv else { return }
            self.audioTracks = audio
            self.embeddedSubtitleTracks = subs
        }
        mpvEngine.onOpened = { [weak self] version in
            guard let self, self.activeEngine == .mpv else { return }
            self.statusText = version
            self.onPreparedForSmokeTest?()
        }
        mpvEngine.onVideo = { [weak self] in
            guard let self, self.activeEngine == .mpv else { return }
            self.isBuffering = false
            self.onFirstFrameForSmokeTest?()
        }
        mpvEngine.onEnd = { [weak self] in
            guard let self, self.activeEngine == .mpv else { return }
            self.onPlaybackFinished?()
        }
        mpvEngine.onFailure = { [weak self] reason in
            guard let self, self.activeEngine == .mpv else { return }
            self.fallbackFromMPV(reason)
        }
        ksEngine.onStateChange = { [weak self] text in
            guard let self, self.activeEngine == .ksplayer else { return }
            self.statusText = text
            self.isPlaying = self.ksEngine.isPlaying
            self.isBuffering = self.ksEngine.isBuffering
        }
        ksEngine.onTimeUpdate = { [weak self] pos, dur in
            guard let self, self.activeEngine == .ksplayer else { return }
            self.currentTime = pos
            if dur > 0 { self.duration = dur }
        }
        ksEngine.onTracksChanged = { [weak self] audio, subs in
            guard let self, self.activeEngine == .ksplayer else { return }
            self.audioTracks = audio
            self.embeddedSubtitleTracks = subs
        }
        ksEngine.onPrepared = { [weak self] in
            self?.onPreparedForSmokeTest?()
        }
        ksEngine.onFirstFrameRendered = { [weak self] in
            self?.refreshTechStats()
            self?.onFirstFrameForSmokeTest?()
        }
        ksEngine.onFinish = { [weak self] in
            self?.onPlaybackFinished?()
        }
        ksEngine.onError = { [weak self] message in
            guard let self, self.activeEngine == .ksplayer else { return }
            if self.currentPreference == .automatic && !self.didFallbackKS && !self.currentURL.isEmpty {
                self.didFallbackKS = true
                self.fallbackNotice = "KSPlayer 播放异常，已自动切换至 FSPlayer"
                let resumeAt = max(0, self.currentTime)
                self.ksEngine.shutdown()
                self.startFS(url: self.currentURL, startAt: resumeAt, options: self.currentOptions, allowFallback: true)
            } else {
                self.lastError = message
            }
        }

        fsEngine.onStateChange = { [weak self] text in
            guard let self, self.activeEngine == .fsplayer else { return }
            self.statusText = text
            self.isPlaying = self.fsEngine.isPlaying
            self.isBuffering = self.fsEngine.isBuffering
        }
        fsEngine.onTimeUpdate = { [weak self] pos, dur in
            guard let self, self.activeEngine == .fsplayer else { return }
            self.currentTime = pos
            if dur > 0 { self.duration = dur }
            self.isPlaying = self.fsEngine.isPlaying
        }
        fsEngine.onTracksChanged = { [weak self] audio, subs in
            guard let self, self.activeEngine == .fsplayer else { return }
            self.audioTracks = audio
            self.embeddedSubtitleTracks = subs
        }
        fsEngine.onPrepared = { [weak self] in
            self?.onPreparedForSmokeTest?()
        }
        fsEngine.onFirstFrameRendered = { [weak self] in
            self?.refreshTechStats()
            self?.onFirstFrameForSmokeTest?()
        }
        fsEngine.onFinish = { [weak self] in
            self?.onPlaybackFinished?()
        }
        fsEngine.onError = { [weak self] message in
            guard let self, self.activeEngine == .fsplayer else { return }
            if !self.didRetryFSForCurrentItem && !self.currentURL.isEmpty {
                self.didRetryFSForCurrentItem = true
                let resumeAt = max(0, self.currentTime)
                let urlSnapshot = self.currentURL
                let generation = self.generation
                var retry = self.currentOptions
                if self.currentPreference == .automatic && retry.hardwareDecode {
                    retry.hardwareDecode = false
                    self.fallbackNotice = "硬解播放失败，正在尝试 FFmpeg 软件解码"
                }
                let optsSnapshot = retry
                let allowFallback = self.currentPreference == .automatic && Self.isAVPlayerCompatibleContainer(self.currentFileName)
                self.fsEngine.shutdown()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard let self, self.generation == generation, self.currentURL == urlSnapshot, self.activeEngine == .fsplayer else { return }
                    self.startFS(url: urlSnapshot, startAt: resumeAt, options: optsSnapshot, allowFallback: allowFallback)
                }
                return
            }

            if self.currentPreference == .automatic && !self.didFallbackForCurrentItem && !self.currentURL.isEmpty && Self.isAVPlayerCompatibleContainer(self.currentFileName) {
                self.didFallbackForCurrentItem = true
                self.fallbackNotice = "FSPlayer 解码异常，已自动切换到系统 AVPlayer"
                let resumeAt = max(0, self.currentTime)
                self.fsEngine.shutdown()
                self.startAV(url: self.currentURL, startAt: resumeAt, options: self.currentOptions)
            } else {
                self.lastError = message
            }
        }

        avEngine.onStateChange = { [weak self] text in
            guard let self, self.activeEngine == .avplayer else { return }
            self.statusText = text
            self.isPlaying = self.avEngine.isPlaying
            self.isBuffering = self.avEngine.isBuffering
        }
        avEngine.onTimeUpdate = { [weak self] pos, dur in
            guard let self, self.activeEngine == .avplayer else { return }
            self.currentTime = pos
            if dur > 0 { self.duration = dur }
        }
        avEngine.onTracksChanged = { [weak self] audio, subs in
            guard let self, self.activeEngine == .avplayer else { return }
            self.audioTracks = audio
            if !subs.isEmpty { self.embeddedSubtitleTracks = subs }
        }
        avEngine.onFinish = { [weak self] in
            self?.onPlaybackFinished?()
        }
        avEngine.onError = { [weak self] msg in
            self?.lastError = msg
        }
    }

    private func startMPV(url: String, startAt: Double, options: EngineLoadOptions) {
        ksEngine.shutdown()
        fsEngine.shutdown()
        avEngine.shutdown()
        current = mpvEngine
        activeEngine = .mpv
        isPlaying = true
        isBuffering = true
        do {
            try mpvEngine.load(url: url, startAt: startAt, options: options)
            layerRevision = 30_000 + mpvEngine.layerRevision
            techStats = mpvEngine.stats
        } catch {
            fallbackFromMPV(error.localizedDescription)
        }
    }

    private func fallbackFromMPV(_ reason: String) {
        seekEpoch &+= 1
        let position = max(0, currentTime)
        mpvEngine.shutdown()
        fallbackNotice = reason + "，本次改用 FSPlayer"
        audioTracks = []
        embeddedSubtitleTracks = []
        isBuffering = false
        startFS(url: currentURL, startAt: position, options: currentOptions, allowFallback: false)
    }

    private func startKS(url: String, startAt: TimeInterval, options: EngineLoadOptions, allowFallback: Bool) {
        fsEngine.shutdown()
        avEngine.shutdown()
        do {
            try ksEngine.load(url: url, startAt: startAt, options: options)
            current = ksEngine
            activeEngine = .ksplayer
            isPlaying = true
            layerRevision = ksEngine.layerRevision
        } catch {
            guard allowFallback && !didFallbackKS else { lastError = error.localizedDescription; return }
            do {
                didFallbackKS = true
                fallbackNotice = "KSPlayer 初始化失败，已回退至 FSPlayer"
                startFS(url: url, startAt: startAt, options: options, allowFallback: true)
            }
        }
    }

    private func startFS(url: String, startAt: TimeInterval, options: EngineLoadOptions, allowFallback: Bool) {
        ksEngine.shutdown()
        avEngine.shutdown()
        do {
            try fsEngine.load(url: url, startAt: startAt, options: options)
            currentOptions = options
            isHardwareDecode = options.hardwareDecode
            current = fsEngine
            activeEngine = .fsplayer
            isPlaying = true
            layerRevision = fsEngine.layerRevision + 10_000
        } catch {
            guard allowFallback && !didFallbackForCurrentItem && Self.isAVPlayerCompatibleContainer(currentFileName) else { lastError = error.localizedDescription; return }
            do {
                didFallbackForCurrentItem = true
                fallbackNotice = "FSPlayer 初始化失败，已回退至 AVPlayer"
                startAV(url: url, startAt: startAt, options: options)
            }
        }
    }

    private func startAV(url: String, startAt: TimeInterval, options: EngineLoadOptions) {
        ksEngine.shutdown()
        fsEngine.shutdown()
        do {
            try avEngine.load(url: url, startAt: startAt, options: options)
            isHardwareDecode = true
            current = avEngine
            activeEngine = .avplayer
            isPlaying = true
            layerRevision = avEngine.layerRevision + 20_000
        } catch {
            lastError = error.localizedDescription
        }
    }
}
