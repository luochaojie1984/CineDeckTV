import Foundation
import UIKit
import Metal
import QuartzCore
import SubtitleKit
import PlaybackKit
@preconcurrency import libmpv

/// libmpv uses the CAMetalLayer as its Vulkan surface via MoltenVK.
@MainActor
private final class MPVSurface: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let metal = layer as? CAMetalLayer else { return }
        let scale = max(1, traitCollection.displayScale)
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

private enum MPVUpdate: Sendable {
    case opened(String)
    case video
    case clock(Double, Double, Bool, Bool)
    case seek(UInt64, Double)
    case tracks([MediaTrackItem], [MediaTrackItem])
    case stats(PlaybackTechStats)
    case failed(String)
    case ended
}

/// No mpv_handle or event pointer crosses this queue. Blocking libmpv calls, including
/// termination, never run on the UI thread. The native renderer owns its own frame clock.
private final class MPVDriver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "CineDeck.mpv.client", qos: .userInitiated)
    private let emit: @Sendable (MPVUpdate) -> Void
    private var handle: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var opened = false
    private var started = false
    private var pendingSeek: UInt64?
    private var lastClock = 0.0
    private var lastDetails = 0.0
    private var startTime = 0.0
    private var ended = false
    private var trackRefresh = true

    init(emit: @escaping @Sendable (MPVUpdate) -> Void) { self.emit = emit }

    func open(_ url: String, position: Double, options: EngineLoadOptions, layerID: Int64) {
        queue.async { [self] in
            guard let h = mpv_create() else { emit(.failed("无法创建 libmpv")); return }
            handle = h
            var wid = layerID
            let budget = MPVBufferBudget(cacheBytes: options.cacheBytes)
            var flags: [String: String] = [
                "config": "no", "terminal": "no", "input-default-bindings": "no",
                "input-vo-keyboard": "no", "input-media-keys": "no", "osc": "no",
                "vo": "gpu-next", "gpu-api": "vulkan", "gpu-context": "moltenvk",
                "hwdec": options.hardwareDecode ? "videotoolbox,videotoolbox-copy" : "no",
                "cache": "yes", "cache-on-disk": "no", "cache-pause-initial": "no",
                "cache-pause-wait": "0.75", "demuxer-readahead-secs": "3", "cache-secs": "4",
                "demuxer-max-bytes": String(budget.forwardBytes),
                "demuxer-max-back-bytes": String(budget.reverseBytes),
                "demuxer-hysteresis-secs": "1", "sub-auto": "no", "audio-file-auto": "no",
                "speed": String(options.playbackRate), "osd-level": "0", "idle": "yes"
            ]
            if let dir = SubtitleFontRegistry.shared.bundledFontsDirectoryPath {
                flags["sub-fonts-dir"] = dir
            }
            if position.isFinite && position > 0 { flags["start"] = String(position) }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["CINEDECK_MPV_TEST"] == "1" {
                // Only the automated headless simulator probe. Decode the video in software.
                flags["vo"] = "null"
                flags["ao"] = "null"
                flags["hwdec"] = "no"
            }
            #endif
            guard mpv_set_option(h, "wid", MPV_FORMAT_INT64, &wid) >= 0 else {
                emit(.failed("MPV 输出窗口不可用")); return
            }
            for (key, value) in flags {
                let rc = mpv_set_option_string(h, key, value)
                if rc < 0 && ["vo", "gpu-api", "gpu-context", "hwdec"].contains(key) {
                    emit(.failed("MPV 不支持 \(key)")); return
                }
            }
            guard mpv_initialize(h) >= 0 else { emit(.failed("MPV 初始化失败")); return }
            startTime = ProcessInfo.processInfo.systemUptime
            applyScaling(options.scaling)
            guard command(["loadfile", url, "replace"]) >= 0 else {
                emit(.failed("MPV 无法加载媒体")); return
            }
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.setEventHandler { [weak self] in self?.poll() }
            source.schedule(deadline: .now(), repeating: .milliseconds(40), leeway: .milliseconds(6))
            timer = source
            source.resume()
        }
    }

    private func string(_ key: String) -> String {
        guard let handle, let ptr = mpv_get_property_string(handle, key) else { return "" }
        defer { mpv_free(ptr) }
        return String(cString: ptr)
    }

    private func number(_ key: String) -> Double {
        var value = 0.0
        guard let handle, mpv_get_property(handle, key, MPV_FORMAT_DOUBLE, &value) >= 0,
              value.isFinite else { return 0 }
        return value
    }

    private func property(_ key: String, _ value: String) {
        guard let handle else { return }
        mpv_set_property_string(handle, key, value)
    }

    @discardableResult private func command(_ args: [String]) -> Int32 {
        guard let handle else { return -1 }
        let strings = args.map { strdup($0) }
        defer { for ptr in strings { free(ptr) } }
        var argv: [UnsafePointer<CChar>?] = strings.map { p in p.map { UnsafePointer<CChar>($0) } }
        argv.append(nil)
        return argv.withUnsafeMutableBufferPointer { mpv_command(handle, $0.baseAddress) }
    }

    func set(_ key: String, _ value: String) {
        queue.async { [self] in
            property(key, value)
            if key == "aid" || key == "sid" { trackRefresh = true }
            if key == "hwdec" { lastDetails = 0 }
        }
    }

    func scale(_ mode: ScalingMode) { queue.async { [self] in applyScaling(mode) } }

    private func applyScaling(_ mode: ScalingMode) {
        property("keepaspect", mode == .fill ? "no" : "yes")
        property("panscan", mode == .aspectFill ? "1" : "0")
    }

    func step() { queue.async { [self] in _ = command(["frame-step"]) } }

    func seek(_ time: Double, exact: Bool, token: UInt64) {
        queue.async { [self] in
            guard handle != nil, !ended else { return }
            // Discard old restart events before assigning the new seek token.
            poll()
            guard !ended else { return }
            pendingSeek = token
            if command(["seek", String(time), exact ? "absolute+exact" : "absolute+keyframes"]) < 0 {
                pendingSeek = nil
                emit(.seek(token, number("time-pos")))
            } else {
                lastClock = 0
            }
        }
    }

    private func poll() {
        guard let h = handle, !ended else { return }
        while let event = mpv_wait_event(h, 0), event.pointee.event_id != MPV_EVENT_NONE {
            switch event.pointee.event_id {
            case MPV_EVENT_FILE_LOADED:
                opened = true
                emit(.opened(string("mpv-version")))
            case MPV_EVENT_PLAYBACK_RESTART:
                if !started && opened && number("width") > 0 {
                    started = true
                    emit(.video)
                }
                if let token = pendingSeek {
                    pendingSeek = nil
                    emit(.seek(token, number("time-pos")))
                }
                lastClock = 0
                lastDetails = 0
            case MPV_EVENT_END_FILE:
                guard let data = event.pointee.data else { continue }
                let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                if end.reason == MPV_END_FILE_REASON_ERROR {
                    ended = true
                    emit(.failed("MPV 媒体错误 \(end.error)"))
                    return
                } else if end.reason == MPV_END_FILE_REASON_EOF {
                    ended = true
                    emit(started ? .ended : .failed("MPV 未能解码视频"))
                    return
                }
            case MPV_EVENT_SHUTDOWN:
                ended = true
                emit(.failed("MPV 已停止"))
                return
            default: break
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !started && now - startTime > 15 {
            ended = true
            emit(.failed("MPV 等待视频超时"))
            return
        }
        guard opened else { return }
        if now - lastClock >= 0.16 {
            lastClock = now
            emit(.clock(number("time-pos"), number("duration"), string("pause") != "yes",
                        !started || string("paused-for-cache") == "yes"))
        }
        if trackRefresh {
            trackRefresh = false
            publishTracks()
        }
        if now - lastDetails >= 1 {
            lastDetails = now
            var stats = PlaybackTechStats()
            stats.engineName = "MPV"
            let hw = string("hwdec-current")
            stats.isHardwareDecode = hw.hasPrefix("videotoolbox")
            stats.videoCodec = string("video-format")
            stats.audioCodec = string("audio-codec-name")
            stats.resolution = "\(string("width"))×\(string("height"))"
            stats.fps = number("container-fps")
            stats.outputFPS = number("estimated-vf-fps")
            stats.droppedFrames = Int32(clamping: Int64(string("frame-drop-count")) ?? 0)
            stats.bitrateMbps = number("video-bitrate") / 1_000_000
            stats.downloadSpeedMBps = number("cache-speed") / 1_000_000
            emit(.stats(stats))
        }
    }

    private func publishTracks() {
        var audio: [MediaTrackItem] = []
        var subs: [MediaTrackItem] = []
        let total = min(512, max(0, Int(string("track-list/count")) ?? 0))
        for index in 0..<total {
            let prefix = "track-list/\(index)/"
            let type = string(prefix + "type")
            guard type == "audio" || type == "sub", let id = Int32(string(prefix + "id")) else { continue }
            let item = MediaTrackItem(id: id, title: string(prefix + "title"), language: string(prefix + "lang"),
                                      codecName: string(prefix + "codec"), isSelected: string(prefix + "selected") == "yes")
            if type == "audio" { audio.append(item) } else { subs.append(item) }
        }
        emit(.tracks(audio, subs))
    }

    func close(keeping view: UIView?) {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            if let h = handle { mpv_terminate_destroy(h) }
            handle = nil
            DispatchQueue.main.async { withExtendedLifetime(view) {} }
        }
    }
}



@MainActor
public final class MPVEngineAdapter: PlayerEngine {
    public private(set) var layerRevision = 0
    public private(set) var isPlaying = false
    public private(set) var isBuffering = false
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var stats = PlaybackTechStats()
    var onClock: (() -> Void)?
    var onTracks: (([MediaTrackItem], [MediaTrackItem]) -> Void)?
    var onOpened: ((String) -> Void)?
    var onVideo: (() -> Void)?
    var onEnd: (() -> Void)?
    var onFailure: ((String) -> Void)?
    private var surface: MPVSurface?
    private var driver: MPVDriver?
    private var generation: UInt64 = 0
    private var seekToken: UInt64 = 0
    private var waiting: CheckedContinuation<Double, Never>?
    private var deadline: Task<Void, Never>?
    private var selectedSubtitle: String?

    public func load(url: String, startAt: Double, options: EngineLoadOptions) throws {
        shutdown()
        guard let source = URL(string: url), source.host == "127.0.0.1" || source.host == "localhost" else {
            throw PlayerEngineError.loadFailed("MPV 需要本机原片代理地址")
        }
        let view = MPVSurface(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let layerID = Int64(Int(bitPattern: Unmanaged.passUnretained(view.layer).toOpaque()))
        surface = view
        layerRevision &+= 1
        let epoch = generation
        let worker = MPVDriver { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == epoch else { return }
                self.receive(update)
            }
        }
        driver = worker
        currentTime = max(0, startAt)
        isPlaying = true
        isBuffering = true
        stats.engineName = "MPV"
        stats.isHardwareDecode = options.hardwareDecode
        worker.open(url, position: currentTime, options: options, layerID: layerID)
    }

    private func receive(_ event: MPVUpdate) {
        switch event {
        case .opened(let version):
            if let selectedSubtitle { driver?.set("sid", selectedSubtitle) }
            onOpened?(version)
        case .video:
            isBuffering = false
            onVideo?()
        case .clock(let pos, let length, let playing, let buffering):
            currentTime = max(0, pos)
            duration = max(0, length)
            isPlaying = playing
            isBuffering = buffering
            onClock?()
        case .seek(let token, let time):
            if token == seekToken { resolve(time) }
        case .tracks(let audio, let subtitles): onTracks?(audio, subtitles)
        case .stats(let value): stats = value
        case .failed(let message):
            resolve(currentTime)
            onFailure?(message)
        case .ended:
            isPlaying = false
            resolve(currentTime)
            onEnd?()
        }
    }

    public func play() { isPlaying = true; driver?.set("pause", "no") }
    public func pause() { isPlaying = false; driver?.set("pause", "yes") }
    func setMuted(_ muted: Bool) { driver?.set("mute", muted ? "yes" : "no") }
    func setPlaybackRate(_ rate: Double) { driver?.set("speed", String(max(0.25, min(4, rate)))) }
    func setScalingMode(_ mode: ScalingMode) { driver?.scale(mode) }
    func selectAudio(_ id: Int32) { driver?.set("aid", String(id)) }
    func selectSubtitle(_ id: Int32?) {
        let value = id.map { String($0) } ?? "no"
        selectedSubtitle = value
        driver?.set("sid", value)
    }
    func subtitleStyle(_ style: SubtitleStyleConfig) {
        driver?.set("sub-delay", String(style.offsetSeconds))
        let face = SubtitleFontRegistry.shared.resolveUIFont(for: style.fontFamily, size: CGFloat(style.fontSize))
        driver?.set("sub-font", face.familyName)
        driver?.set("sub-ass-override", style.forceCustomStyle ? "force" : "no")
        driver?.set("sub-font-size", String(Double(face.pointSize)))
        driver?.set("sub-margin-y", String(Int(max(0, style.bottomInset))))
    }
    func switchDecoder(hardware: Bool) {
        driver?.set("hwdec", hardware ? "videotoolbox,videotoolbox-copy" : "no")
    }
    func step() { driver?.step() }

    public func seek(to time: Double, accurate: Bool) {
        resolve(currentTime)
        seekToken &+= 1
        driver?.seek(max(0, time), exact: accurate, token: seekToken)
    }

    func seekAndWait(_ time: Double, accurate: Bool) async -> Double {
        guard let driver, !Task.isCancelled else { return currentTime }
        resolve(currentTime)
        seekToken &+= 1
        let token = seekToken
        return await withCheckedContinuation { continuation in
            waiting = continuation
            deadline = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: accurate ? 1_500_000_000 : 350_000_000)
                guard !Task.isCancelled, let self, token == self.seekToken else { return }
                self.resolve(self.currentTime)
            }
            driver.seek(max(0, time), exact: accurate, token: token)
        }
    }

    private func resolve(_ time: Double) {
        deadline?.cancel()
        deadline = nil
        let continuation = waiting
        waiting = nil
        continuation?.resume(returning: time)
    }

    func mount(into container: UIView) {
        guard let surface else { return }
        surface.frame = container.bounds
        if surface.superview !== container { container.addSubview(surface) }
    }

    public func shutdown() {
        generation &+= 1
        seekToken &+= 1
        resolve(currentTime)
        surface?.removeFromSuperview()
        driver?.close(keeping: surface)
        driver = nil
        surface = nil
        selectedSubtitle = nil
        stats = PlaybackTechStats()
        duration = 0
        currentTime = 0
        isPlaying = false
        isBuffering = false
    }

    deinit {
        driver?.close(keeping: surface)
        deadline?.cancel()
        waiting?.resume(returning: 0)
    }
}
