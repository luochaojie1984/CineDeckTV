import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import NetworkVFS
import LocalStreamProxy
import PlaybackKit
import SubtitleKit
import AppPreferences

/// 全屏影视播放器视图：
/// - 四引擎协同（KSPlayer 5.6 主力 + MPV + FSPlayer + AVPlayer 完整保留，实时软硬解与内核热切）；
/// - 独立 `LiveKeyframeScrubEngine` + 零拷贝 `AVSampleBufferDisplayLayer` 预览帧呈现；
/// - 进度条与按遥控器确定弹出的设置面板均紧贴底边且严格位于视频画框内，支持 Siri Remote 左右/上下无缝调节全部设置项。
public struct PlayerScreenView: View {
    private enum HUDFocusItem: Hashable {
        case skipBack, skipAhead
        case playPause
        case decodeAndEngine
        case subtitles
        case audio
        case stats
        case exit, film
    }

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    public let source: MediaSourceConfig
    public let entry: VFSEntry
    public let initialResumePosition: Double
    public let previewOpenHUD: Bool

    @StateObject private var coordinator = PlaybackCoordinator()
    @StateObject private var scrub = MXScrubController()
    @State private var scrubFramePresenter = ScrubFramePresenter()
    @State private var scrubEngine = LiveKeyframeScrubEngine()
    @State private var scrubPrepareTask: Task<Void, Never>?

    @State private var proxy: LocalHTTPStreamProxy?
    @State private var streamCache: ReadAheadStreamCache?
    @State private var externalSubtitles: [SubtitleCandidate] = []
    @State private var activeExternalSubPath: String?
    @State private var activeExternalLocalURL: URL?
    @State private var subtitleRequest = UUID()
    @State private var nativeExternalActive = false
    @State private var activeEmbeddedSubID: Int32?
    @State private var activeAudioTrackID: Int32?
    @State private var overlayCues = SubtitleTimeline()
    @State private var subtitleNotice: String?

    @State private var showHUD = false
    @State private var activeDrawer: ActivePlayerDrawer?
    @State private var showTechStats = false
    @State private var showResumeBanner = false
    @State private var errorMessage: String?
    @State private var needsForegroundRecovery = false
    @State private var isRecoveringForeground = false
    @State private var resumePositionAfterBackground: Double = 0
    @State private var didDismiss = false
    @State private var scrubSession = ScrubSession()
    @State private var landingTask: Task<Void, Never>?
    private var wasPlayingBeforeScrub: Bool { scrubSession.resume }
    private var isCommittingScrub: Bool { scrubSession.landing != nil }
    private var scrubEpoch: UInt64 { scrubSession.epoch }
    @State private var isFastPlaying = false
    @State private var fastPlayAnchorTime: Double = 0
    @State private var fastPlayStartWallTime: CFTimeInterval = 0
    @State private var fastPlayMeasuredRate: Double = 3.0
    @State private var hudAutoHideTask: Task<Void, Never>?
    @State private var statsPollTask: Task<Void, Never>?
    @State private var historySaveTask: Task<Void, Never>?

    @State private var individual: TitleSettings?
    @State private var marks = EpisodeMarks()
    @State private var titleKey = ""
    @State private var marksKey = ""
    @State private var introChecked = true
    @State private var creditsChecked = false
    @State private var creditsPlaying = false
    @State private var allowAutoNext = true
    @State private var showFilm = false
    @State private var filmWasPlaying = false
    @State private var filmNotice = ""
    @FocusState private var filmCloseFocus: Bool
    @State private var nextEpisodeEntry: VFSEntry?
    @State private var nextEpisodeCountdown: Int?
    @State private var nextEpisodeTimerTask: Task<Void, Never>?
    @State private var currentEntry: VFSEntry?
    @State private var lastLoadedURL: String?

    @State private var subtitleStyle = SubtitleStyleConfig()
    @State private var bottomDockHeight: CGFloat = 0
    @State private var didScheduleScrubWarmup = false
    @State private var touchpadAccumulatedSeconds: Double = 0
    @State private var resumePlayingAfterBackground = true
    @State private var playbackTicket = UUID()
    @State private var previewWasBackward: Bool?
    @State private var scrubModeTask: Task<Void, Never>?
    @State private var lastPlayPauseWallTime: CFTimeInterval = 0
    @State private var previewInput = ""
    @FocusState private var videoFocused: Bool
    @FocusState private var hudFocus: HUDFocusItem?

    public init(
        source: MediaSourceConfig,
        entry: VFSEntry,
        initialResumePosition: Double = 0,
        previewOpenHUD: Bool = false
    ) {
        self.source = source
        self.entry = entry
        self.initialResumePosition = initialResumePosition
        self.previewOpenHUD = previewOpenHUD
    }

    private var activeEntry: VFSEntry { currentEntry ?? entry }

    // Only the topmost presentation accepts navigation input.
    private var hasBlockingOverlay: Bool {
        errorMessage != nil || nextEpisodeCountdown != nil || showFilm
    }

    private var isRemoteCaptureActive: Bool {
        !didDismiss && scenePhase == .active && !showHUD && activeDrawer == nil && !hasBlockingOverlay
    }

    private var shouldRenderCustomSubtitleOverlay: Bool {
        !overlayCues.isEmpty && !(coordinator.activeEngine == .fsplayer && nativeExternalActive)
    }

    private var subtitleVirtualBottomFloor: CGFloat {
        guard showHUD && !hasBlockingOverlay else {
            return (scrub.isShowingBar || isFastPlaying) ? 140 : 0
        }
        if bottomDockHeight > 0 { return bottomDockHeight }
        return (activeDrawer != nil || previewOpenHUD) ? 518 : 172
    }

    private var shouldShowSubtitleOverlayLayer: Bool {
        if previewOpenHUD { return true }
        if activeDrawer == .subtitles { return true }
        return shouldRenderCustomSubtitleOverlay
    }

    private var previewScrubCapsule: Bool {
        #if targetEnvironment(simulator)
        previewOpenHUD && ProcessInfo.processInfo.environment["CINEDECK_CAPSULE_PREVIEW"] == "1"
        #else
        false
        #endif
    }
    public var body: some View {
        ZStack {
            if previewOpenHUD {
                previewCinemaBackdrop
            } else {
                PlaybackContainerView(coordinator: coordinator, revision: coordinator.layerRevision)
                    .ignoresSafeArea()
                ScrubFrameDisplayView(presenter: scrubFramePresenter)
                    .ignoresSafeArea()
            }

            // Dim the video behind the tools, never the subtitle glyphs or their background.
            if showHUD && (!hasBlockingOverlay || showFilm) {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.72), location: 0),
                    .init(color: .clear, location: 0.25),
                    .init(color: .clear, location: 0.52),
                    .init(color: .black.opacity(0.70), location: 0.82),
                    .init(color: .black.opacity(0.94), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
                .transition(.opacity)
            }
            if previewOpenHUD && showHUD {
                SubtitleOverlayView(
                    timeline: SubtitleTimeline([SubtitleCue(start: 0, end: 99999, text: "不要温顺地走进那个良夜 · 橋本環奈 桜沢優 満島黒木")]),
                    currentTime: 100,
                    style: subtitleStyle,
                    virtualBottomFloor: subtitleVirtualBottomFloor
                )
            } else if !previewOpenHUD && shouldShowSubtitleOverlayLayer {
                SubtitleOverlayView(
                    timeline: shouldRenderCustomSubtitleOverlay ? overlayCues : SubtitleTimeline(),
                    currentTime: scrub.isScrubbing ? scrub.synchronizedDisplayTime : coordinator.currentTime,
                    style: subtitleStyle,
                    virtualBottomFloor: subtitleVirtualBottomFloor,
                    previewFallbackText: activeDrawer == .subtitles
                        ? "\(subtitleStyle.fontFamily.displayName) \(Int(subtitleStyle.fontSize))号 · 距底 \(Int(subtitleStyle.bottomInset))px（设置栏上沿即底边）"
                        : nil
                )
            }

            if let note = subtitleNotice {
                VStack {
                    Text(note).font(.system(size: 21)).padding(18)
                        .background(.black.opacity(0.85), in: Capsule()).foregroundStyle(.white)
                    Spacer()
                }.padding(.top, 142).allowsHitTesting(false)
                .task(id: note) {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { subtitleNotice = nil }
                }
            }
            if isRemoteCaptureActive {
                Button {
                    if isFastPlaying { endScrub() }
                    else if scrub.isScrubbing { commitActiveScrub() }
                    else { openHUDFromSelect() }
                } label: {
                    // A focus anchor, never a screen-sized tvOS button or background.
                    Color.clear.frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(VideoInputStyle())
                .focusEffectDisabled()
                .accessibilityLabel("播放画面，按确定显示控制栏")
                .accessibilityIdentifier("player.surface")
                .accessibilityValue(previewOpenHUD ? previewInput : "")
                .focused($videoFocused)
                .onAppear { videoFocused = true }
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    if isFastPlaying { endScrub() }
                    if scrub.isScrubbing { commitActiveScrub() }
                    bumpHUD()
                }
            }

            RemoteKeyCaptureView(
                isCaptureEnabled: isRemoteCaptureActive,
                enableTouchpadScrub: !previewOpenHUD && env.settings.enableTouchpadScrub,
                onShortPress: { forward in
                    if previewOpenHUD { previewInput = forward ? "step.right" : "step.left" }
                    else { handleShortPress(forward: forward) }
                },
                onLongPressBegan: { forward in
                    if previewOpenHUD { previewInput = forward ? "hold.right" : "hold.left" }
                    else { startScrub(forward: forward) }
                },
                onLongPressEnded: {
                    if previewOpenHUD { previewInput += ".end" }
                    else { endScrub() }
                },
                onTouchpadPanBegan: {
                    touchpadAccumulatedSeconds = 0
                    beginTouchpadScrub()
                },
                onTouchpadPanChanged: { dx, vel in
                    handleTouchpadPanChanged(deltaPoints: dx, velocityPointsPerSec: vel)
                },
                onTouchpadPanEnded: {
                    touchpadAccumulatedSeconds = 0
                    endTouchpadScrub()
                },
                onInteractionCancelled: {
                    guard !previewOpenHUD, !didDismiss else { return }
                    if isFastPlaying { endScrub() }
                    else if scrub.isScrubbing { commitActiveScrub() }
                }
            )
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)

            if coordinator.isBuffering && !scrub.isScrubbing && !previewOpenHUD {
                VStack(spacing: 14) {
                    ProgressView().scaleEffect(1.4)
                    Text("缓冲高码率媒体流…")
                        .font(TVTokens.Typography.secondary)
                }
                .padding(28)
                .tvGlassSurface(cornerRadius: 24)
                .allowsHitTesting(false)
            }

            if showTechStats && (!previewOpenHUD || showHUD) {
                VStack {
                    HStack {
                        TechStatsHUDPill(stats: previewOpenHUD ? Self.previewTechStats : coordinator.techStats)
                        Spacer()
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, showHUD ? 100 : 26)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            if let notice = coordinator.fallbackNotice, !previewOpenHUD {
                VStack {
                    HStack {
                        Spacer()
                        Label(notice, systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 16, weight: .semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .tvGlassSurface(cornerRadius: TVTokens.Radius.capsule)
                    }
                    .padding(.trailing, 40)
                    .padding(.top, showHUD ? 100 : 28)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            if showResumeBanner && initialResumePosition > 5 {
                resumePill
                    .allowsHitTesting(false)
            }

            // 快进/快退悬浮胶囊进度条：尽量贴近底边（bottom=14）
            if !showHUD && ((!previewOpenHUD && (scrub.isShowingBar || isFastPlaying)) || previewScrubCapsule) {
                compactBottomScrubBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            // 播放控制栏 + 贴底设置面板：贴紧 1080p 真实底边且实时测量占用高度作为字幕虚拟底边
            if showHUD && (!hasBlockingOverlay || showFilm) {
                VStack(spacing: 0) {
                    topTransportTools
                        .disabled(activeDrawer != nil || showFilm)
                        .accessibilityHidden(activeDrawer != nil || showFilm)
                    Spacer(minLength: 0)
                    VStack(spacing: 12) {
                        if activeDrawer != nil {
                            PlayerBottomSettingsPanel(
                                kind: $activeDrawer,
                                coordinator: coordinator,
                                externalSubtitles: previewOpenHUD ? Self.previewExternalSubs : externalSubtitles,
                                activeExternalPath: previewOpenHUD ? Self.previewExternalSubs.first?.path : activeExternalSubPath,
                                activeEmbeddedSubID: activeEmbeddedSubID,
                                activeAudioTrackID: activeAudioTrackID,
                                style: $subtitleStyle,
                                showTechStats: $showTechStats,
                                onSelectExternalSubtitle: { candidate in
                                    let token = UUID()
                                    subtitleRequest = token
                                    Task { await activateExternalSubtitle(candidate, token: token) }
                                },
                                onSelectEmbeddedSubtitle: { id in
                                    clearExternalSelection()
                                    activeEmbeddedSubID = id
                                    coordinator.selectSubtitleTrack(id)
                                },
                                onDisableSubtitle: {
                                    clearExternalSelection()
                                    activeEmbeddedSubID = nil
                                    coordinator.disableEmbeddedSubtitle()
                                },
                                onSelectAudioTrack: { id in
                                    activeAudioTrackID = id
                                    coordinator.selectAudioTrack(id)
                                },
                                onSwitchEngine: { targetEngine in
                                    switchEngineLive(to: targetEngine)
                                },
                                onToggleHardwareDecode: { hw in
                                    toggleDecodeLive(hardware: hw)
                                },
                                onChangeRate: { rate in
                                    coordinator.setPlaybackRate(rate)
                                    if individual != nil {
                                        individual?.rate = rate
                                        writeShelf(changed: titleKey)
                                    } else {
                                        var copy = env.settings
                                        copy.playbackRate = rate
                                        env.update(settings: copy)
                                    }
                                },
                                onChangeScaling: { scaling in
                                    coordinator.setScalingMode(scaling)
                                    if individual != nil {
                                        individual?.scaling = mapScalingBack(scaling)
                                        writeShelf(changed: titleKey)
                                    } else {
                                        var copy = env.settings
                                        copy.scalingPreference = mapScalingBack(scaling)
                                        env.update(settings: copy)
                                    }
                                },
                                onInteraction: {
                                    hudAutoHideTask?.cancel()
                                },
                                onClose: {
                                    closeDrawer()
                                }
                            )
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        floatingTransportHUD
                            .disabled(activeDrawer != nil || showFilm)
                            .accessibilityHidden(activeDrawer != nil || showFilm)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    .padding(.horizontal, 40)
                        .padding(.bottom, 20)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: BottomDockHeightPreferenceKey.self, value: geo.size.height)
                        }
                    )
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }

            if errorMessage == nil, let countdown = nextEpisodeCountdown, let next = nextEpisodeEntry {
                autoNextOverlay(next: next, countdown: countdown)
            }

            if showFilm && errorMessage == nil { filmPanel }
            if let errorMessage {
                errorOverlay(errorMessage)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onPreferenceChange(BottomDockHeightPreferenceKey.self) { measuredHeight in
            if abs(bottomDockHeight - measuredHeight) > 0.5 {
                bottomDockHeight = measuredHeight
            }
        }
        .onChange(of: subtitleStyle) { oldStyle, newStyle in
            coordinator.applySubtitleStyle(newStyle)
            if oldStyle.forceCustomStyle != newStyle.forceCustomStyle {
                routeExternalSubtitle(style: newStyle)
            }
            if individual != nil {
                if individual?.subtitles != newStyle {
                    individual?.subtitles = newStyle
                    writeShelf(changed: titleKey)
                }
            } else if env.settings.subtitleStyle != newStyle && !previewOpenHUD {
                var copy = env.settings
                copy.subtitleStyle = newStyle
                env.update(settings: copy)
            }
        }
        .onChange(of: hudFocus) { _, newFocus in
            if newFocus != nil && showHUD && activeDrawer == nil {
                scheduleHUDAutoHide()
            }
        }
        .onExitCommand {
            handlePlayerMenuBack()
        }
        .onPlayPauseCommand {
            guard !previewOpenHUD, !hasBlockingOverlay else { return }
            if isFastPlaying {
                endScrub()
            } else if scrub.isScrubbing {
                commitActiveScrub()
            } else {
                togglePlayPause()
                if !showHUD {
                    bumpHUD()
                } else if activeDrawer == nil {
                    scheduleHUDAutoHide()
                }
            }
        }
        .task {
            scrub.setRefreshRate(UIScreen.main.maximumFramesPerSecond)
            subtitleStyle = env.settings.subtitleStyle
            if previewOpenHUD {
                subtitleStyle.fontFamily = .kaiti
                subtitleStyle.fontSize = 66
                subtitleStyle.foregroundHex = "#FFD859"
                subtitleStyle.bottomInset = 8
                let clean = previewScrubCapsule || ProcessInfo.processInfo.environment["CINEDECK_CLEAN_PREVIEW"] == "1"
                showHUD = !clean
                showTechStats = false
                activeDrawer = clean || ProcessInfo.processInfo.environment["CINEDECK_TOOLS_PREVIEW"] == "1" ? nil : .subtitles
                return
            }
            UIApplication.shared.isIdleTimerDisabled = true
            await startPlayback(for: entry, startAt: initialResumePosition)
        }
        .onChange(of: coordinator.isPlaying) { _, _ in
            updateIdleTimer()
        }
        .onChange(of: scrub.isScrubbing) { _, _ in
            updateIdleTimer()
        }
        .onChange(of: coordinator.currentTime) { _, newValue in
            evaluateMarks(at: newValue)
            if isFastPlaying {
                let wallElapsed = CACurrentMediaTime() - fastPlayStartWallTime
                if wallElapsed >= 0.35 {
                    let measured = (newValue - fastPlayAnchorTime) / wallElapsed
                    if measured.isFinite && measured > 0 {
                        fastPlayMeasuredRate = fastPlayMeasuredRate * 0.6 + min(8.0, measured) * 0.4
                    }
                }
            }
        }
        .onChange(of: errorMessage) { _, error in
                guard error != nil else { return }
            showFilm = false
            nextEpisodeTimerTask?.cancel()
            nextEpisodeCountdown = nil
            resetScrubTransport()
            hideTransport()
        }
        .onChange(of: coordinator.lastError) { _, newError in
            if let newError, !didDismiss {
                appendSmokeStatus("error:\(newError)")
                errorMessage = newError
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard !previewOpenHUD, !didDismiss else { return }
            switch newPhase {
            case .background:
                resumePlayingAfterBackground = (scrub.isScrubbing || isFastPlaying || isCommittingScrub)
                    ? wasPlayingBeforeScrub : coordinator.isPlaying
                if showFilm { resumePlayingAfterBackground = filmWasPlaying; showFilm = false }
                nextEpisodeTimerTask?.cancel()
                nextEpisodeCountdown = nil
                playbackTicket = UUID()
                resumePositionAfterBackground = scrubSession.landing ?? (scrub.isScrubbing ? scrub.synchronizedDisplayTime : coordinator.currentTime)
                resetScrubTransport()
                coordinator.pause()
                saveCurrentProgress(positionOverride: resumePositionAfterBackground)
                needsForegroundRecovery = true
            case .active:
                if needsForegroundRecovery && !isRecoveringForeground {
                    needsForegroundRecovery = false
                    Task { await recoverAfterForeground() }
                }
            case .inactive:
                if isFastPlaying { endScrub() }
                else if scrub.isScrubbing { commitActiveScrub() }
            @unknown default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppEnvironment.appDidReturnToForegroundNotification)) { _ in
            guard !previewOpenHUD, !didDismiss, needsForegroundRecovery, !isRecoveringForeground else { return }
            needsForegroundRecovery = false
            Task { await recoverAfterForeground() }
        }
        .onDisappear {
            didDismiss = true
            resetScrubTransport()
            UIApplication.shared.isIdleTimerDisabled = false
            scrubPrepareTask?.cancel()
            scrubPrepareTask = nil
            teardownTasks()
            saveCurrentProgress()
            coordinator.shutdown()
            let engineToClose = scrubEngine
            Task {
                await engineToClose.close()
            }
            proxy?.stop()
        }
    }

    private var currentEngineOptions: EngineLoadOptions {
        EngineLoadOptions(
            hardwareDecode: env.settings.decodePreference != .software,
            playbackRate: individual?.rate ?? env.settings.playbackRate,
            scaling: mapScaling(individual?.scaling ?? env.settings.scalingPreference),
            cacheBytes: env.settings.clampedCacheBytes
        )
    }

    // MARK: - 启动、后台恢复与实时引擎/解码热切

    private func switchEngineLive(to targetEngine: PlaybackCoordinator.EngineKind) {
        guard let url = lastLoadedURL, !url.isEmpty else { return }
        if coordinator.currentPreference == targetEngine &&
            (targetEngine == .automatic || coordinator.activeEngine == targetEngine) { return }
        let resume = max(0, coordinator.currentTime)
        let wasPaused = !coordinator.isPlaying
        activeEmbeddedSubID = nil
        activeAudioTrackID = nil
        var copy = env.settings
        copy.enginePreference = mapPreferenceBack(targetEngine)
        env.update(settings: copy)

        coordinator.load(
            url: url,
            fileName: activeEntry.name,
            startAt: resume,
            options: currentEngineOptions,
            preference: targetEngine
        )
        coordinator.applySubtitleStyle(subtitleStyle)
        if wasPaused { coordinator.pause() }
        routeExternalSubtitle(style: subtitleStyle)
    }

    private func toggleDecodeLive(hardware: Bool) {
        var copy = env.settings
        copy.decodePreference = hardware ? .hardware : .software
        env.update(settings: copy)
        _ = coordinator.switchDecoder(hardware: hardware)
    }

    private func recoverAfterForeground() async {
        guard !isRecoveringForeground, !didDismiss else { return }
        isRecoveringForeground = true
        defer { isRecoveringForeground = false }

        resetScrubTransport()
        scrubPrepareTask?.cancel()
        scrubPrepareTask = nil
        scrub.cancelAll()
        scrubFramePresenter.clear()
        teardownTasks()
        coordinator.shutdown()
        await scrubEngine.close()
        scrubEngine = LiveKeyframeScrubEngine()

        if let oldProxy = proxy {
            proxy = nil
            oldProxy.stop()
        }
        streamCache = nil
        await env.resetProvider(for: source.id)

        let resumeAt = max(0, resumePositionAfterBackground)
        await startPlayback(for: activeEntry, startAt: resumeAt, restoring: true)
    }

    private func appendSmokeStatus(_ event: String) {
        guard let statusPath = env.smokeTestPlayback?.statusFilePath else { return }
        let line = "\(String(format: "%.3f", CFAbsoluteTimeGetCurrent())) \(event)\n"
        let url = URL(fileURLWithPath: statusPath)
        var existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        existing += line
        try? existing.write(to: url, atomically: true, encoding: .utf8)
    }

    private func startPlayback(for item: VFSEntry, startAt: Double, restoring: Bool = false) async {
        let ticket = UUID()
        playbackTicket = ticket
        let restorePaused = restoring && !resumePlayingAfterBackground
        nextEpisodeTimerTask?.cancel()
        nextEpisodeTimerTask = nil
        nextEpisodeCountdown = nil
        historySaveTask?.cancel()
        resetScrubTransport()
        nextEpisodeEntry = nil
        currentEntry = item
        clearExternalSelection()
        activeEmbeddedSubID = nil
        externalSubtitles = []
        let autoSubtitleRequest = subtitleRequest
        errorMessage = nil
        didScheduleScrubWarmup = false
        appendSmokeStatus("start-playback")
        let effectiveStartAt = (restoring || env.settings.enableResumePlayback) ? startAt : 0
        allowAutoNext = true
        configureItem(item, resumeAt: effectiveStartAt, restoring: restoring)

        scrubPrepareTask?.cancel()
        scrubPrepareTask = nil
        scrubFramePresenter.clear()
        await scrubEngine.close()
        guard playbackTicket == ticket, !didDismiss else { return }
        scrubEngine = LiveKeyframeScrubEngine()

        if let oldProxy = proxy {
            proxy = nil
            oldProxy.stop()
        }

        do {
            var openedProvider: (any VFSProvider)?
            var openedURL: URL?
            for attempt in 1...2 {
                guard !didDismiss, ticket == playbackTicket else { return }
                if attempt > 1 {
                    await env.resetProvider(for: source.id)
                }
                do {
                    let provider = try await env.provider(for: source)
                    let chunkSource = try await provider.makeChunkSource(path: item.path)
                    let cacheConfig = buildCacheConfig()
                    let cache = ReadAheadStreamCache(source: chunkSource, config: cacheConfig)

                    let ext = (item.name as NSString).pathExtension.lowercased()
                    let totalSize = try await chunkSource.contentLength()
                    var moovOffset: Int64?
                    var moovLength = 0
                    if ext == "mp4" || ext == "mov" || ext == "m4v" {
                        if let moov = try? await cache.locateMP4Moov(), moov.offset > totalSize / 2 {
                            moovOffset = moov.offset
                            moovLength = moov.length
                        }
                    }
                    try await cache.prepare(totalSize: totalSize, moovOffset: moovOffset, moovLength: moovLength)
                    guard !didDismiss, ticket == playbackTicket else { return }
                    self.streamCache = cache

                    let proxy = LocalHTTPStreamProxy(cache: cache)
                    try proxy.ensureRunning(forceRestart: attempt > 1, preferredPort: 0)
                    let route = proxy.register(fileExtension: ext)
                    guard let url = proxy.localURL(for: route) else {
                        throw PlayerEngineError.loadFailed("本地代理端口未就绪")
                    }
                    self.proxy = proxy
                    self.lastLoadedURL = url.absoluteString
                    openedURL = url
                    appendSmokeStatus("proxy-ready")

                    coordinator.onPreparedForSmokeTest = {
                        guard playbackTicket == ticket, !didDismiss else { return }
                        if restorePaused { coordinator.pause() }
                        appendSmokeStatus(coordinator.activeEngine == .mpv ? "mpv-prepared " + coordinator.statusText : "fs-prepared")
                    }
                    coordinator.onFirstFrameForSmokeTest = {
                        guard playbackTicket == ticket, !didDismiss else { return }
                        appendSmokeStatus("first-frame")
                        #if targetEnvironment(simulator)
                        if env.smokeTestPlayback != nil && coordinator.activeEngine == .mpv {
                            Task { @MainActor in
                                coordinator.pause()
                                let forward = await coordinator.mpvEngine.seekAndWait(2.4, accurate: true)
                                let backward = await coordinator.mpvEngine.seekAndWait(0.7, accurate: true)
                                appendSmokeStatus("mpv-seeks forward=\(forward) backward=\(backward)")
                                if coordinator.activeEngine == .mpv && abs(forward - 2.4) < 0.18 &&
                                    abs(backward - 0.7) < 0.18 {
                                    appendSmokeStatus("mpv-seek-ok")
                                }
                                coordinator.play()
                            }
                        }
                        #endif
                        scheduleDelayedScrubWarmup(provider: provider, streamURL: url, itemPath: item.path)
                    }
                    coordinator.onPlaybackFinished = {
                        guard playbackTicket == ticket, !didDismiss else { return }
                        Task { @MainActor in await handlePlaybackEnded(currentItem: item) }
                    }
                    coordinator.load(
                        url: url.absoluteString,
                        fileName: item.name,
                        startAt: effectiveStartAt,
                        options: currentEngineOptions,
                        preference: mapPreference(env.settings.enginePreference)
                    )
                    if restorePaused { coordinator.pause() }
                    coordinator.applySubtitleStyle(subtitleStyle)
                    openedProvider = provider
                    break
                } catch {
                    guard ticket == playbackTicket, !didDismiss else { return }
                    if let failedProxy = self.proxy {
                        self.proxy = nil
                        failedProxy.stop()
                    }
                    if attempt == 2 {
                        throw error
                    }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }

            guard let provider = openedProvider, let streamURL = openedURL, !didDismiss,
                  ticket == playbackTicket else { return }

            scheduleDelayedScrubWarmup(provider: provider, streamURL: streamURL, itemPath: item.path)
            #if targetEnvironment(simulator)
            if env.smokeTestPlayback != nil && coordinator.activeEngine != .mpv {
                Task { @MainActor in
                    await verifyLivePreview(url: streamURL)
                }
            }
            #endif

            if effectiveStartAt > 10 {
                withAnimation { showResumeBanner = true }
                Task {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    withAnimation { showResumeBanner = false }
                }
            }

            startBackgroundPollers(item: item)
            await loadExternalSubtitles(provider: provider, videoEntry: item, token: autoSubtitleRequest)
            await resolveNextEpisode(provider: provider, currentItem: item)
        } catch {
            if !didDismiss {
                appendSmokeStatus("error:\(error.localizedDescription)")
                errorMessage = error.localizedDescription
            }
        }
    }

    /// 首帧出画后再延迟 2.5s 预热独立硬件关键帧快进引擎，避免起播 T=0 时抢占 SMB 连接。
    #if targetEnvironment(simulator)
    // CI exercises the production Range URL and simulator decoder, never a thumbnail fixture.
    private func verifyLivePreview(url: URL) async {
        let probe = LiveKeyframeScrubEngine()
        await probe.prepare(url: url)
        for (target, reverse) in [(0.3, false), (2.6, false), (1.1, true), (8.5, false), (4.2, true), (9.4, false), (0.7, true)] {
            let start = CACurrentMediaTime()
            let result = await probe.decodePreviewFrame(at: target, requestedSpeed: 8, backward: reverse)
            guard case .frame(let frame) = result, abs(frame.actualTime - target) <= 0.11 else {
                appendSmokeStatus("preview-miss target=\(target)")
                await probe.close()
                return
            }
            appendSmokeStatus("preview-frame target=\(target) pts=\(frame.actualTime) ms=\(Int(1000 * (CACurrentMediaTime() - start)))")
        }
        await probe.close()
        // Exercise the real main-actor controller with a deliberately slow preview source.
        // This checks scheduling and release, not hardware or network throughput.
        let control = MXScrubController()
        for forward in [true, false] {
            let t0 = CACurrentMediaTime()
            control.beginHold(direction: forward ? .forward : .backward, currentTime: 3600,
                              duration: 7200, profile: .turbo) { target in
                try? await Task.sleep(nanoseconds: 185_000_000)
                return target
            }
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            let elapsed = CACurrentMediaTime() - t0
            let ideal = ScrubMath(profile: .turbo, duration: 7200)
                .holdSample(anchor: 3600, seconds: elapsed, forward: forward)
            let position = control.targetTime
            let shown = control.displayedFrameTime
            let speed = control.requestedSpeed
            var landings: [Double] = []
            control.commitHold { landings.append($0) }
            control.commitHold { landings.append($0) }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !control.isScrubbing, control.targetTime == position, control.displayedFrameTime == shown,
                  landings == [shown], speed == 240, abs(position - ideal.targetTime) < 50,
                  (forward ? shown > 3600 : shown < 3600) else {
                appendSmokeStatus("hold-guard-failed")
                return
            }
            appendSmokeStatus("hold-clock-ok forward=\(forward) cap=\(speed) released=\(shown)")
        }
        appendSmokeStatus("preview-original-ok")
    }
    #endif

    private func scheduleDelayedScrubWarmup(provider: any VFSProvider, streamURL: URL, itemPath: String) {
        guard !didScheduleScrubWarmup, !didDismiss, activeEntry.path == itemPath else { return }
        didScheduleScrubWarmup = true
        let localScrub = scrubEngine
        scrubPrepareTask?.cancel()
        scrubPrepareTask = Task.detached(priority: .userInitiated) {
            // Separate SMB handle for this movie only. For WebDAV, use its original Range URL.
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            let directReader = try? await provider.openSynchronousScrubReader(path: itemPath)
            if Task.isCancelled {
                directReader?.closeSync()
                return
            }
            await localScrub.prepare(url: streamURL, directReader: directReader)
        }
    }

    private func clearExternalSelection() {
        subtitleRequest = UUID()
        nativeExternalActive = false
        activeExternalSubPath = nil
        activeExternalLocalURL = nil
        overlayCues = SubtitleTimeline()
        subtitleNotice = nil
    }

    private func routeExternalSubtitle(style: SubtitleStyleConfig) {
        guard let url = activeExternalLocalURL else { return }
        nativeExternalActive = coordinator.activeEngine == .fsplayer && !style.forceCustomStyle
            && coordinator.loadExternalSubtitle(localFileURL: url)
        if nativeExternalActive {
            coordinator.applySubtitleStyle(style)
        } else {
            coordinator.disableEmbeddedSubtitle()
        }
    }

    private func loadExternalSubtitles(provider: any VFSProvider, videoEntry: VFSEntry, token: UUID) async {
        guard let paths = try? await provider.scanSubtitles(forVideoPath: videoEntry.path, directories: env.settings.externalSubtitleDirectories) else {
            return
        }
        let candidates = paths.map { SubtitleCandidate(fileName: ($0 as NSString).lastPathComponent, path: $0) }
        let ranked = SubtitleMatcher.rank(videoName: videoEntry.name, candidates: candidates)
        guard !didDismiss, !Task.isCancelled, activeEntry.path == videoEntry.path else { return }
        externalSubtitles = ranked
        if token == subtitleRequest, env.settings.preferSimplifiedChineseSubtitle, let best = ranked.first {
            await activateExternalSubtitle(best, token: token)
        }
    }

    private func activateExternalSubtitle(_ candidate: SubtitleCandidate, token: UUID) async {
        guard token == subtitleRequest else { return }
        do {
            let provider = try await env.provider(for: source)
            let raw = try await provider.read(path: candidate.path, offset: 0, length: 8 * 1024 * 1024)
            guard token == subtitleRequest, !Task.isCancelled, !didDismiss else { return }
            let ext = (candidate.fileName as NSString).pathExtension.lowercased()
            let identity = source.id.uuidString + "|" + candidate.path
            let (timeline, localURL) = try await Task.detached(priority: .utility) {
                let decoded = SubtitleEncodingDetector.detect(raw)
                let clean = decoded.text.replacingOccurrences(of: "\u{FEFF}", with: "")
                    .replacingOccurrences(of: "\u{0000}", with: "")
                let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("CineDeckTV/Subtitles", isDirectory: true)
                try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
                let suffix = ["srt","vtt","ass","ssa"].contains(ext) ? ext : "srt"
                let file = baseDir.appendingPathComponent("\(UInt(bitPattern: identity.hashValue)).\(suffix)")
                let cues = SubtitleParser.parse(text: clean, fileExtension: suffix)
                try Data(clean.utf8).write(to: file, options: .atomic)
                return (SubtitleTimeline(cues), file)
            }.value
            guard token == subtitleRequest, !Task.isCancelled, !didDismiss else { return }
            guard !timeline.isEmpty || (coordinator.activeEngine == .fsplayer && !subtitleStyle.forceCustomStyle)
            else { subtitleNotice = "没有可显示的字幕，请换一条字幕轨"; return }

            activeExternalSubPath = candidate.path
            activeExternalLocalURL = localURL
            activeEmbeddedSubID = nil
            overlayCues = timeline
            routeExternalSubtitle(style: subtitleStyle)
        } catch {
            guard token == subtitleRequest, !Task.isCancelled, !didDismiss else { return }
            subtitleNotice = "字幕读取失败，影片继续播放，请切换字幕轨"
        }
    }

    private struct TitleSettings: Codable {
        var rate: Double
        var scaling: AppSettings.ScalingPreference
        var subtitles: SubtitleStyleConfig
    }
    private struct Shelf: Codable {
        var titles: [String: TitleSettings] = [:]
        var seasons: [String: EpisodeMarks] = [:]
        var recent: [String] = []
        mutating func touch(_ key: String) {
            recent.removeAll { $0 == key }
            recent.append(key)
            while recent.count > 384 {
                let id = recent.removeFirst()
                titles[id] = nil
                seasons[id] = nil
            }
        }
    }
    private static let shelfKey = "cinedeck.playback.rules.v1"
    private func readShelf() -> Shelf {
        guard !previewOpenHUD, env.smokeTestPlayback == nil,
              let bytes = UserDefaults.standard.data(forKey: Self.shelfKey),
              let s = try? JSONDecoder().decode(Shelf.self, from: bytes) else { return Shelf() }
        return s
    }
    private func writeShelf(changed key: String) {
        guard !previewOpenHUD, env.smokeTestPlayback == nil else { return }
        var s = readShelf()
        if key == titleKey { s.titles[key] = individual }
        else { s.seasons[key] = marks == EpisodeMarks() ? nil : marks }
        s.touch(key)
        do {
            let data = try JSONEncoder().encode(s)
            guard data.count < 700_000 else { filmNotice = "存储空间不足，当前设置仅本次有效"; return }
            UserDefaults.standard.set(data, forKey: Self.shelfKey)
        } catch { filmNotice = "保存失败，当前设置仅本次有效" }
    }
    private func configureItem(_ item: VFSEntry, resumeAt position: Double, restoring: Bool) {
        let series = EpisodeKey(item.name)
        let directory = (item.path as NSString).deletingLastPathComponent
        let id = source.id.uuidString + "|"
        titleKey = "m:" + id + item.path
        marksKey = "t:" + id + (series.map { directory + "|" + $0.series } ?? item.path)
        let saved = readShelf()
        individual = saved.titles[titleKey]
        marks = saved.seasons[marksKey] ?? EpisodeMarks()
        subtitleStyle = individual?.subtitles ?? env.settings.subtitleStyle
        introChecked = restoring || position >= 4
        creditsChecked = false
        creditsPlaying = false
        filmNotice = ""
    }
    private func changeScope() {
        if individual == nil {
            individual = TitleSettings(rate: env.settings.playbackRate,
                                       scaling: env.settings.scalingPreference, subtitles: subtitleStyle)
            filmNotice = "本片单独记住倍速、画面比例和字幕样式"
        } else {
            individual = nil
            subtitleStyle = env.settings.subtitleStyle
            coordinator.setPlaybackRate(individual?.rate ?? env.settings.playbackRate)
            coordinator.setScalingMode(mapScaling(env.settings.scalingPreference))
            filmNotice = "本片恢复全局设置"
        }
        writeShelf(changed: titleKey)
    }
    private func evaluateMarks(at time: Double) {
        guard !previewOpenHUD, !didDismiss, scenePhase == .active, !showFilm, !showHUD,
              !hasBlockingOverlay, !scrub.isScrubbing, !isCommittingScrub, !isFastPlaying,
              coordinator.isPlaying, !coordinator.isBuffering, time > 0, coordinator.duration > 0 else { return }
        let duration = coordinator.duration
        if !introChecked {
            introChecked = true
            if let end = marks.introTarget(position: time, duration: duration) {
                coordinator.seek(to: end, accurate: true)
                subtitleNotice = "已跳过片头 · 在「本片」中可以清除标记"
                return
            }
        }
        guard !creditsChecked, env.settings.autoPlayNextEpisode, let next = nextEpisodeEntry,
              let boundary = marks.creditsStart(duration: duration), time >= boundary else { return }
        creditsChecked = true
        guard time - boundary <= 2 else { return }
        creditsPlaying = true
        scheduleNext(next)
    }
    private func markPoint(intro: Bool) {
        let t = coordinator.currentTime, d = coordinator.duration
        guard t.isFinite, d.isFinite, d > 0 else { filmNotice = "请等影片开始播放后再标记"; return }
        var copy = marks
        if intro {
            copy.introEnd = t
            guard copy.introTarget(position: 0, duration: d) != nil else {
                filmNotice = "请在前 25% 标记片头结束（5 秒至 10 分钟）"; return
            }
            introChecked = true
            filmNotice = "下次从头播放时生效，续播位置不会被覆盖"
        } else {
            copy.creditsLength = d - t
            copy.referenceDuration = d
            guard copy.creditsStart(duration: d) != nil else {
                filmNotice = "请在后 20% 标记片尾（剩余 8 秒至 10 分钟）"; return
            }
            creditsChecked = true
            filmNotice = "下次开启连播且有下一集时生效，可按返回取消"
        }
        marks = copy
        writeShelf(changed: marksKey)
    }
    private func closeFilm() {
        showFilm = false
        if filmWasPlaying && scenePhase == .active && !didDismiss { coordinator.play() }
        claimHUDFocus(.film)
        scheduleHUDAutoHide()
    }
    private func playNext(_ next: VFSEntry) {
        nextEpisodeTimerTask?.cancel()
        nextEpisodeTimerTask = nil
        nextEpisodeCountdown = nil
        saveCurrentProgress()
        showFilm = false
        hideTransport()
        Task { await startPlayback(for: next, startAt: 0) }
    }
    private func cancelNext() {
        nextEpisodeTimerTask?.cancel()
        nextEpisodeTimerTask = nil
        nextEpisodeCountdown = nil
        if creditsPlaying {
            creditsPlaying = false
            allowAutoNext = false
            videoFocused = true
        } else {
            // At EOF there is no active video to focus.
            dismissPlayer()
        }
    }
    private var filmPanel: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 23) {
                Text(activeEntry.name).font(.system(size: 34, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text("本片设置").font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.accent)
                HStack(spacing: 24) {
                    Button("返回播放") { closeFilm() }
                        .focused($filmCloseFocus)
                        .accessibilityIdentifier("film.close")
                    Button(individual == nil ? "启用独立设置" : "恢复全局设置") { changeScope() }
                        .accessibilityIdentifier("film.scope")
                    if let next = nextEpisodeEntry {
                        Button("下一集") { playNext(next) }
                    }
                }.focusSection()
                Text(individual == nil ? "倍速、画面比例、字幕样式跟随全局" : "倍速、画面比例、字幕样式仅应用于本片")
                    .font(.system(size: 23))
                Divider()
                Text(EpisodeKey(activeEntry.name) == nil ? "片头片尾 · 仅本片" : "片头片尾 · 同目录、同剧、同季共用")
                    .foregroundStyle(TVTokens.Color.accent).font(TVTokens.Typography.secondary)
                HStack(spacing: 24) {
                    Button("记为片头结束") { markPoint(intro: true) }
                    Button("记为片尾开始") { markPoint(intro: false) }
                    Button("清除标记") {
                        marks = EpisodeMarks()
                        filmNotice = "已清除片头片尾标记"
                        writeShelf(changed: marksKey)
                    }
                }.focusSection()
                Text("当前 \(formatTime(coordinator.currentTime))  ·  片头 \(marks.introEnd.map { formatTime($0) } ?? "未设置")  ·  片尾时长 \(marks.creditsLength.map { formatTime($0) } ?? "未设置")")
                    .font(.system(size: 22)).monospacedDigit()
                Text(filmNotice.isEmpty ? "仅按标记跳过，下一集必须连续且版本唯一。" : filmNotice)
                    .font(.system(size: 22, weight: .medium)).foregroundStyle(TVTokens.Color.accent).lineLimit(2)
            }
            .frame(maxWidth: 1150, alignment: .leading).padding(48)
            .tvGlassSurface(cornerRadius: 32)
            .buttonStyle(PremiereStyle())
            .defaultFocus($filmCloseFocus, true, priority: .userInitiated)
            .onAppear { filmCloseFocus = true }
        }
    }
    private func resolveNextEpisode(provider: any VFSProvider, currentItem: VFSEntry) async {
        guard EpisodeKey(currentItem.name) != nil else { return }
        let ticket = playbackTicket
        let parent = (currentItem.path as NSString).deletingLastPathComponent
        guard let siblings = try? await provider.list(path: parent) else { return }
        guard activeEntry.path == currentItem.path, !didDismiss, !Task.isCancelled else { return }
        let next = await Task.detached(priority: .utility) { () -> VFSEntry? in
            let videos = siblings.filter { $0.isVideo && ($0.size == 0 || $0.size >= 10 * 1024 * 1024) }
            guard let i = EpisodeKey.next(after: currentItem.name, in: videos.map(\.name)) else { return nil }
            return videos[i]
        }.value
        guard !didDismiss, !Task.isCancelled, ticket == playbackTicket else { return }
        nextEpisodeEntry = next
    }

    private func handlePlaybackEnded(currentItem: VFSEntry) async {
        guard currentItem.path == activeEntry.path, !didDismiss, !needsForegroundRecovery,
              !scrub.isScrubbing, !isCommittingScrub, nextEpisodeCountdown == nil else { return }
        saveCurrentProgress()
        guard allowAutoNext, env.settings.autoPlayNextEpisode, let next = nextEpisodeEntry else {
            dismissPlayer()
            return
        }
        if isFastPlaying { endScrub() }
        creditsPlaying = false
        scheduleNext(next)
    }

    private func scheduleNext(_ next: VFSEntry) {
        hideTransport()
        let ticket = playbackTicket
        nextEpisodeCountdown = 3
        nextEpisodeTimerTask?.cancel()
        nextEpisodeTimerTask = Task { @MainActor in
            for tick in stride(from: 2, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, !didDismiss, playbackTicket == ticket,
                      nextEpisodeCountdown != nil, scenePhase == .active else {
                    if !Task.isCancelled { nextEpisodeCountdown = nil }
                    return
                }
                if tick == 0 {
                    nextEpisodeTimerTask = nil
                    playNext(next)
                } else {
                    nextEpisodeCountdown = tick
                }
            }
        }
    }

    // MARK: - 遥控器短按 & 硬件关键帧闭环同步快进

    private func updateIdleTimer() {
        guard !previewOpenHUD else { return }
        UIApplication.shared.isIdleTimerDisabled = !didDismiss && (coordinator.isPlaying || scrub.isScrubbing || coordinator.isBuffering)
    }

    private func handleTouchpadPanChanged(deltaPoints: CGFloat, velocityPointsPerSec: CGFloat) {
        guard scrub.isScrubbing else { return }
        let absVel = abs(Double(velocityPointsPerSec))
        let secPerPoint: Double
        switch absVel {
        case ..<280: secPerPoint = 0.14
        case ..<800: secPerPoint = 0.48
        default:     secPerPoint = 1.25
        }
        let dur = coordinator.duration
        let durationScale: Double = (dur > 0 && dur < 300) ? max(0.25, dur / 300.0) : 1.0
        touchpadAccumulatedSeconds += Double(deltaPoints) * secPerPoint * durationScale
        scrub.updateTouchpadPan(deltaFromOrigin: touchpadAccumulatedSeconds)
    }

    private func resetScrubTransport() {
        landingTask?.cancel()
        landingTask = nil
        scrubModeTask?.cancel()
        scrubEngine.cancelPending()
        if scrubSession.active || isFastPlaying || scrub.isScrubbing {
            coordinator.pause()
            coordinator.setPlaybackRate(scrubSession.rate)
            coordinator.setMuted(false)
            proxy?.setScrubMode(false)
            let cache = streamCache
            scrubModeTask = Task { if !Task.isCancelled { await cache?.setScrubMode(false) } }
        }
        isFastPlaying = false
        scrubSession.reset()
        scrub.cancelAll()
        scrubFramePresenter.clear()
    }

    private func enterScrubStateIfNeeded() {
        guard !scrub.isScrubbing else { return }
        if isFastPlaying { endScrub() }
        landingTask?.cancel()
        landingTask = nil
        scrubSession.begin(playing: coordinator.isPlaying, rate: coordinator.currentPlaybackRate)
        scrubFramePresenter.beginScrubSession()
        previewWasBackward = nil
        scrubEngine.resetTracking()
        // The primary player is paused. Independent keyframe preview has no audio.
        // Do not leave a sticky mute in the engine while waiting for a network seek.
        coordinator.pause()
        coordinator.setMuted(false)
        proxy?.setScrubMode(true)
        let cache = streamCache
        scrubModeTask?.cancel()
        scrubModeTask = Task { if !Task.isCancelled { await cache?.setScrubMode(true) } }
    }

    private func previewScrubFrame(at target: TimeInterval) async -> TimeInterval {
        let epoch = scrubEpoch
        let backward = scrub.movingBackward
        if let old = previewWasBackward, old != backward { scrubEngine.resetTracking() }
        previewWasBackward = backward
        if scrubEngine.isReady {
            let outcome = await scrubEngine.decodePreviewFrame(
                at: target,
                requestedSpeed: max(1.0, scrub.requestedSpeed),
                backward: backward
            )
            // 严防过期预览帧覆盖正在播放的主视频层（导致“声音动、画面卡在预览帧”）
            guard scrub.isScrubbing, !isCommittingScrub, scrubEpoch == epoch, !Task.isCancelled else {
                return target
            }
            guard backward == scrub.movingBackward, scrub.shouldPresent(target) else {
                scrubEngine.resetTracking()
                return .nan
            }
            switch outcome {
            case .frame(let preview):
                scrubFramePresenter.present(preview)
                return preview.actualTime
            case .unchanged(let actual):
                return actual
            case .unavailable:
                break
            }
        }
        guard scrub.isScrubbing, !isCommittingScrub, scrubEpoch == epoch, !Task.isCancelled else {
            return target
        }
        guard backward == scrub.movingBackward, scrub.shouldPresent(target) else { return .nan }
        let time = await coordinator.seekToKeyframePreview(at: target)
        guard epoch == scrubEpoch, !Task.isCancelled, backward == scrub.movingBackward,
              scrub.shouldPresent(target) else { return .nan }
        guard time.isFinite else { return .nan }
        scrubFramePresenter.clear()
        scrubFramePresenter.beginScrubSession()
        return time
    }

    private func exitScrubStateAndSeek(to finalTarget: TimeInterval, accurate: Bool) {
        guard !didDismiss, scrubSession.active else { return }
        let ticket = scrubSession.release(at: finalTarget)
        let shouldResume = scrubSession.resume
        let rate = scrubSession.rate
        scrubFramePresenter.stopAcceptingFrames()
        scrubEngine.cancelPending()
        coordinator.pause()
        coordinator.setMuted(false)
        proxy?.setScrubMode(false)
        landingTask?.cancel()
        landingTask = Task { @MainActor in
            await scrubModeTask?.value
            guard !Task.isCancelled, ticket == scrubEpoch, !didDismiss else { return }
            await streamCache?.setScrubMode(false)
            guard !Task.isCancelled, !didDismiss, ticket == scrubEpoch, !scrub.isScrubbing else { return }
            await coordinator.seekAndWait(to: finalTarget, accurate: accurate, resumePlaying: shouldResume, restoringRate: rate)
            guard !Task.isCancelled, !didDismiss, !scrub.isScrubbing, scrubSession.finish(ticket) else { return }
            coordinator.setMuted(false)
            scrubFramePresenter.clear()
            landingTask = nil
        }
    }

    private func handleShortPress(forward: Bool) {
        let dur = max(1, coordinator.duration > 0 ? coordinator.duration : 7200)
        let origin = scrubSession.landing ?? coordinator.currentTime
        enterScrubStateIfNeeded()
        if env.settings.shortPressSeekBehavior == .multiStageShuttle {
            let result = scrub.stepShuttle(
                direction: forward ? .forward : .backward,
                currentTime: origin,
                duration: dur,
                onPreviewFrame: { target in
                    await previewScrubFrame(at: target)
                }
            )
            if case .exitedToNormalPlayback = result {
                commitActiveScrub()
            }
        } else {
            scrub.triggerShortStep(
                direction: forward ? .forward : .backward,
                stepSeconds: env.settings.shortSeekSeconds,
                currentTime: origin,
                duration: dur,
                onPreviewFrame: { target in
                    await previewScrubFrame(at: target)
                },
                onCommit: { finalTarget in
                    exitScrubStateAndSeek(to: finalTarget, accurate: true)
                }
            )
        }
    }

    private func startScrub(forward: Bool) {
        if isFastPlaying { endScrub() }
        if env.settings.longPressSeekMode == .continuousFastPlay && forward && !scrub.isScrubbing && !isCommittingScrub {
            scrubSession.begin(playing: coordinator.isPlaying, rate: coordinator.currentPlaybackRate)
            fastPlayAnchorTime = coordinator.currentTime
            fastPlayStartWallTime = CACurrentMediaTime()
            fastPlayMeasuredRate = 3.0
            isFastPlaying = true
            coordinator.setMuted(true)
            coordinator.applyTemporaryRate(3.0)
            coordinator.play()
            return
        }

        let dur = max(1, coordinator.duration > 0 ? coordinator.duration : 7200)
        let origin = scrubSession.landing ?? coordinator.currentTime
        enterScrubStateIfNeeded()
        scrub.beginHold(
            direction: forward ? .forward : .backward,
            currentTime: origin,
            duration: dur,
            profile: mapProfile(env.settings.scrubMode),
            onPreviewFrame: { target in
                await previewScrubFrame(at: target)
            }
        )
    }

    private func endScrub() {
        if isFastPlaying {
            isFastPlaying = false
            coordinator.pause()
            coordinator.setPlaybackRate(scrubSession.rate)
            coordinator.setMuted(false)
            if wasPlayingBeforeScrub { coordinator.play() }
            scrubSession.reset()
            return
        }
        guard scrub.isScrubbing else { return }
        scrub.commitHold { finalTarget in
            exitScrubStateAndSeek(to: finalTarget, accurate: true)
        }
    }

    private func beginTouchpadScrub() {
        let dur = max(1, coordinator.duration > 0 ? coordinator.duration : 7200)
        let origin = scrubSession.landing ?? coordinator.currentTime
        enterScrubStateIfNeeded()
        scrub.beginTouchpadPan(
            currentTime: origin,
            duration: dur,
            onPreviewFrame: { target in
                await previewScrubFrame(at: target)
            }
        )
    }

    private func endTouchpadScrub() {
        scrub.commitTouchpadPan { finalTarget in
            exitScrubStateAndSeek(to: finalTarget, accurate: true)
        }
    }

    private func commitActiveScrub() {
        scrub.commit(keepBarBriefly: false) { finalTarget in
            exitScrubStateAndSeek(to: finalTarget, accurate: true)
        }
    }

    // MARK: - HUD 与焦点控制

    private func togglePlayPause() {
        let now = CACurrentMediaTime()
        guard now - lastPlayPauseWallTime >= 0.25 else { return }
        lastPlayPauseWallTime = now
        if coordinator.isPlaying { coordinator.pause() } else { coordinator.play() }
    }

    /// 播放时按遥控器确定键：弹出贴底进度控制条，通过多次焦点确认保证首帧即清晰高亮当前按钮！
    private func openHUDFromSelect() {
        withAnimation(TVTokens.Motion.focus) {
            showHUD = true
        }
        claimHUDFocus(.playPause)
        scheduleHUDAutoHide()
    }

    private func bumpHUD() {
        withAnimation(TVTokens.Motion.focus) { showHUD = true }
        if hudFocus == nil {
            claimHUDFocus(.playPause)
        }
        scheduleHUDAutoHide()
    }

    private func claimHUDFocus(_ target: HUDFocusItem) {
        hudFocus = target
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 55_000_000)
            if showHUD && !showFilm && activeDrawer == nil && hudFocus == nil {
                hudFocus = target
            }
            try? await Task.sleep(nanoseconds: 110_000_000)
            if showHUD && !showFilm && activeDrawer == nil && hudFocus == nil {
                hudFocus = target
            }
        }
    }

    private func scheduleHUDAutoHide() {
        hudAutoHideTask?.cancel()
        guard activeDrawer == nil, !showFilm, !previewOpenHUD else { return }
        hudAutoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled && activeDrawer == nil {
                withAnimation(TVTokens.Motion.focus) { showHUD = false }
                hudFocus = nil
            }
        }
    }

    private func startBackgroundPollers(item: VFSEntry) {
        statsPollTask?.cancel()
        statsPollTask = Task { @MainActor in
            while !Task.isCancelled {
                if showTechStats { coordinator.refreshTechStats() }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        historySaveTask?.cancel()
        historySaveTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, !didDismiss, activeEntry.path == item.path else { return }
                if !scrub.isScrubbing && !isCommittingScrub && env.settings.enableResumePlayback && coordinator.currentTime > 5 {
                    env.recordHistory(source: source, path: item.path, title: item.name, position: coordinator.currentTime, duration: coordinator.duration)
                }
            }
        }
    }

    private func saveCurrentProgress(positionOverride: Double? = nil) {
        let pos = positionOverride ?? coordinator.currentTime
        guard env.settings.enableResumePlayback, !previewOpenHUD, pos > 5 else { return }
        env.recordHistory(source: source, path: activeEntry.path, title: activeEntry.name, position: pos, duration: coordinator.duration)
    }

    private func teardownTasks() {
        scrubModeTask?.cancel()
        scrubEngine.cancelPending()
        hudAutoHideTask?.cancel()
        statsPollTask?.cancel()
        historySaveTask?.cancel()
        nextEpisodeTimerTask?.cancel()
    }

    private func closeDrawer() {
        let focus: HUDFocusItem = activeDrawer == .audio ? .audio :
            (activeDrawer == .subtitles ? .subtitles : .decodeAndEngine)
        withAnimation(TVTokens.Motion.focus) { activeDrawer = nil }
        claimHUDFocus(focus)
        scheduleHUDAutoHide()
    }

    private func hideTransport() {
        hudAutoHideTask?.cancel()
        activeDrawer = nil
        showHUD = false
        hudFocus = nil
    }

    private func handlePlayerMenuBack() {
        guard !didDismiss else { return }
        if errorMessage != nil {
            dismissPlayer()
        } else if showFilm {
            closeFilm()
        } else if nextEpisodeCountdown != nil {
            cancelNext()
        } else if isFastPlaying {
            endScrub()
            coordinator.seek(to: fastPlayAnchorTime, accurate: true)
        } else if scrub.isScrubbing {
            let anchor = scrub.originTime
            scrub.cancelAll()
            exitScrubStateAndSeek(to: anchor, accurate: true)
        } else if activeDrawer != nil {
            closeDrawer()
        } else if showHUD {
            hudAutoHideTask?.cancel()
            withAnimation(TVTokens.Motion.focus) { showHUD = false }
            hudFocus = nil
        } else {
            dismissPlayer()
        }
    }

    private func dismissPlayer() {
        didDismiss = true
        scrubPrepareTask?.cancel()
        scrubPrepareTask = nil
        resetScrubTransport()
        teardownTasks()
        saveCurrentProgress()
        coordinator.shutdown()
        let engineToClose = scrubEngine
        Task {
            await engineToClose.close()
        }
        proxy?.stop()
        dismiss()
    }

    // MARK: - 贴底视觉组件

    private var previewCinemaBackdrop: some View {
        // Contrast chart for the remote/screenshot fixture; never used as movie artwork.
        LinearGradient(colors: [.black, Color(white: 0.07), Color(white: 0.76)],
                       startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
    }

    /// tvOS Liquid Glass 居中悬浮快进胶囊：尽量贴近底边（bottom=18）
    private var compactBottomScrubBar: some View {
        let barColor = Color(cdHex: env.settings.scrubBarColorHex)
        let displayTime = previewOpenHUD ? 4120.0 : isFastPlaying ? coordinator.currentTime : scrub.synchronizedDisplayTime
        let deltaSec = previewOpenHUD ? 138.0 : isFastPlaying ? (coordinator.currentTime - fastPlayAnchorTime) : scrub.synchronizedDeltaSeconds
        let total = previewOpenHUD ? 10140.0 : max(1.0, coordinator.duration)
        let ratio = min(max(displayTime / total, 0), 1)
        let sign = deltaSec >= 0 ? "+" : "-"
        let deltaText = "\(sign)\(formatTime(abs(deltaSec)))"

        let speedBadge: String = {
            if isFastPlaying {
                let rounded = fastPlayMeasuredRate.rounded()
                let rateText = abs(fastPlayMeasuredRate - rounded) <= 0.18
                    ? "\(max(1, Int(rounded)))x"
                    : String(format: "%.1fx", max(0.5, fastPlayMeasuredRate))
                return ">>> \(rateText)"
            }
            return previewOpenHUD ? "▶▶ 240×" : scrub.speedLabel
        }()

        return VStack {
            Spacer()
            if showTechStats && !isFastPlaying && !previewOpenHUD {
                Text("实测 \(Int(scrub.actualVisualSpeed.rounded()))× · \(scrub.previewFPS) 帧/秒 · \(scrub.previewLatencyMS) ms  ·  返回键取消")
                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white).shadow(color: .black, radius: 3)
            }
            HStack(spacing: 16) {
                if !speedBadge.isEmpty {
                    Text(speedBadge)
                        .font(.system(size: 24, weight: .heavy, design: .monospaced))
                        .foregroundStyle(barColor)
                }
                Text(deltaText)
                    .font(.system(size: 19, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TVTokens.Color.secondaryText)

                Text(formatTime(displayTime))
                    .font(.system(size: 22, weight: .bold, design: .monospaced))

                GeometryReader { proxy in
                    let fillWidth = max(0, proxy.size.width * ratio)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                        Capsule()
                            .fill(LinearGradient(colors: [barColor, barColor.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: fillWidth)
                            .shadow(color: barColor.opacity(0.55), radius: 5)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 3, height: 11)
                            .offset(x: max(0, min(proxy.size.width - 3, fillWidth - 1.5)))
                    }
                }
                .frame(width: 440, height: 7)

                Text(formatTime(previewOpenHUD ? total : coordinator.duration))
                    .font(.system(size: 19, weight: .medium, design: .monospaced))
                    .foregroundStyle(TVTokens.Color.secondaryText)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 13)
            .classicPlayerGlass(cornerRadius: TVTokens.Radius.capsule, clear: false)
            .padding(.bottom, 18)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .allowsHitTesting(false)
    }

    private var resumePill: some View {
        VStack {
            HStack {
                Spacer()
                Label("继续播放 · \(formatTime(initialResumePosition))", systemImage: "bookmark.fill")
                    .font(TVTokens.Typography.secondary)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .tvGlassSurface(cornerRadius: TVTokens.Radius.capsule)
            }
            .padding(.trailing, 40)
            .padding(.top, showHUD ? 100 : 28)
            Spacer()
        }
    }

    /// 贴底圆润胶囊播放控制栏与进度条：大字号 10-foot 按钮与胶囊圆角，支持遥控器左右键顺畅切换所有按钮。
    private func skipButton(forward: Bool) -> some View {
        let seconds = Int(env.settings.shortSeekSeconds)
        return Button {
            let target = coordinator.currentTime + (forward ? Double(seconds) : -Double(seconds))
            let end = coordinator.duration > 0 ? max(0, coordinator.duration - 0.5) : max(0, target)
            coordinator.seek(to: min(end, max(0, target)), accurate: true)
            scheduleHUDAutoHide()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: forward ? "goforward" : "gobackward")
                Text("\(seconds)s").monospacedDigit()
            }
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 86, height: 50)
        }
        .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, cornerRadius: 999))
        .accessibilityLabel(forward ? "快进\(seconds)秒" : "快退\(seconds)秒")
        .focused($hudFocus, equals: forward ? .skipAhead : .skipBack)
    }

    private var topTransportTools: some View {
        HStack(spacing: 15) {
                Button {
                    dismissPlayer()
                } label: {
                    Image(systemName: "chevron.left").accessibilityLabel("退出播放")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.coral, cornerRadius: 999))
                .focused($hudFocus, equals: .exit)
                .accessibilityIdentifier("hud.exit")
                Spacer()
            Button {
                hudAutoHideTask?.cancel()
                filmWasPlaying = coordinator.isPlaying
                if filmWasPlaying { coordinator.pause() }
                hudFocus = nil
                showFilm = true
            } label: {
                Label("本片", systemImage: "bookmark")
                    .font(.system(size: 20, weight: .bold))
                    .padding(.horizontal, 20).padding(.vertical, 11)
            }
            .buttonStyle(TVPlayerOptionButtonStyle(isSelected: individual != nil))
            .focused($hudFocus, equals: .film)
            .accessibilityIdentifier("hud.film")
                Button {
                    hudAutoHideTask?.cancel()
                    let nextDrawer: ActivePlayerDrawer? = (activeDrawer == .decodeAndEngine ? nil : .decodeAndEngine)
                    withAnimation(TVTokens.Motion.focus) {
                        activeDrawer = nextDrawer
                    }
                    if nextDrawer != nil {
                        hudFocus = nil
                    } else {
                        claimHUDFocus(.playPause)
                        scheduleHUDAutoHide()
                    }
                } label: {
                    Label("播放设置", systemImage: "cpu.fill")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: activeDrawer == .decodeAndEngine, accentTint: TVTokens.Color.accent, cornerRadius: 999))
                .focused($hudFocus, equals: .decodeAndEngine)
                .accessibilityIdentifier("hud.decodeAndEngine")

                Button {
                    hudAutoHideTask?.cancel()
                    let nextDrawer: ActivePlayerDrawer? = (activeDrawer == .subtitles ? nil : .subtitles)
                    withAnimation(TVTokens.Motion.focus) {
                        activeDrawer = nextDrawer
                    }
                    if nextDrawer != nil {
                        hudFocus = nil
                    } else {
                        claimHUDFocus(.subtitles)
                        scheduleHUDAutoHide()
                    }
                } label: {
                    Label("字幕", systemImage: "captions.bubble.fill")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: activeDrawer == .subtitles, accentTint: TVTokens.Color.amber, cornerRadius: 999))
                .focused($hudFocus, equals: .subtitles)
                .accessibilityIdentifier("hud.subtitles")

                Button {
                    hudAutoHideTask?.cancel()
                    let nextDrawer: ActivePlayerDrawer? = (activeDrawer == .audio ? nil : .audio)
                    withAnimation(TVTokens.Motion.focus) {
                        activeDrawer = nextDrawer
                    }
                    if nextDrawer != nil {
                        hudFocus = nil
                    } else {
                        claimHUDFocus(.audio)
                        scheduleHUDAutoHide()
                    }
                } label: {
                    Label("音轨", systemImage: "waveform")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: activeDrawer == .audio, accentTint: TVTokens.Color.violet, cornerRadius: 999))
                .focused($hudFocus, equals: .audio)
                .accessibilityIdentifier("hud.audio")

                Button {
                    showTechStats.toggle()
                    scheduleHUDAutoHide()
                } label: {
                    Label("统计", systemImage: "chart.bar.xaxis")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: showTechStats, accentTint: TVTokens.Color.emerald, cornerRadius: 999))
                .focused($hudFocus, equals: .stats)
                .accessibilityIdentifier("hud.stats")

        }
        .focusSection()
        .padding(.horizontal, 42)
        .padding(.top, 22)
        .shadow(color: .black.opacity(0.46), radius: 4)
    }

    private var floatingTransportHUD: some View {
        let time = previewOpenHUD ? 4120.0 : coordinator.currentTime
        let total = previewOpenHUD ? 10140.0 : coordinator.duration
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(TVTitleFormatter.cleanDisplayTitle(activeEntry.name))
                        .font(.system(size: 37, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 15) {
                        VideoBadgeRow(activeEntry.badges, maxCount: 3)
                        Text(previewOpenHUD ? "KSPlayer" : coordinator.activeEngine.displayName)
                            .font(.system(size: 18)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                Spacer(minLength: 30)
                skipButton(forward: false)
                Button {
                    togglePlayPause()
                    scheduleHUDAutoHide()
                } label: {
                    Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .frame(width: 62, height: 62)
                        .accessibilityLabel(coordinator.isPlaying ? "暂停" : "播放")
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: true, accentTint: TVTokens.Color.accent, cornerRadius: 999))
                .focused($hudFocus, equals: .playPause)
                .accessibilityIdentifier("hud.playPause")
                skipButton(forward: true)
            }
            .focusSection()
            HStack {
                Text(formatTime(time))
                Spacer()
                Text("−" + formatTime(max(0, total - time)))
            }
            .monospacedDigit().font(.system(size: 20, weight: .medium))
            .foregroundStyle(.white.opacity(0.76))
            .padding(.bottom, 3)
            ClassicTransportProgress(progress: time / max(total, 1),
                          tint: Color(cdHex: env.settings.scrubBarColorHex),
                          secondaryTint: TVTokens.Color.violet, height: 9)
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .classicPlayerGlass(cornerRadius: 30, clear: false)
        .defaultFocus($hudFocus, .playPause)
        .onAppear {
            if !previewOpenHUD && activeDrawer == nil { claimHUDFocus(.playPause) }
        }
    }

    private func autoNextOverlay(next: VFSEntry, countdown: Int) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(countdown) 秒后自动播放下一集")
                        .font(TVTokens.Typography.sectionTitle)
                        .foregroundStyle(TVTokens.Color.accent)
                    Text(next.name)
                        .font(TVTokens.Typography.secondary)
                        .lineLimit(2)
                    HStack(spacing: 12) {
                        Button("立即播放") {
                            playNext(next)
                        }
                        .buttonStyle(TVPlayerOptionButtonStyle(isSelected: true, accentTint: TVTokens.Color.accent, cornerRadius: 999))
                        Button(creditsPlaying ? "继续看片尾" : "结束播放") {
                            cancelNext()
                        }
                        .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.accent, cornerRadius: 999))
                    }
                    .focusSection()
                }
                .padding(24)
                .frame(width: 540)
                .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
                .padding(.trailing, 100)
                .padding(.bottom, 78)
            }
        }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.yellow)
            Text(message)
                .font(TVTokens.Typography.sectionTitle)
                .multilineTextAlignment(.center)
                .lineLimit(7)
                .truncationMode(.middle)
                .frame(maxWidth: 760)
            HStack(spacing: 20) {
                Button {
                    Task { await recoverAfterForeground() }
                } label: {
                    Text("重试播放")
                        .font(.system(size: 20, weight: .bold))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: true, accentTint: TVTokens.Color.accent, cornerRadius: 999))

                Button {
                    dismissPlayer()
                } label: {
                    Text("返回")
                        .font(.system(size: 20, weight: .bold))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.coral, cornerRadius: 999))
            }
            .focusSection()
        }
        .padding(36)
        .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
    }

    // MARK: - 映射与样例数据

    private func mapPreference(_ p: AppSettings.EnginePreference) -> PlaybackCoordinator.EngineKind {
        switch p {
        case .automatic: return .automatic
        case .ksplayer: return .ksplayer
        case .fsplayer: return .fsplayer
        case .mpv: return .mpv
        case .avplayer: return .avplayer
        }
    }

    private func mapPreferenceBack(_ k: PlaybackCoordinator.EngineKind) -> AppSettings.EnginePreference {
        switch k {
        case .automatic: return .automatic
        case .ksplayer: return .ksplayer
        case .fsplayer: return .fsplayer
        case .mpv: return .mpv
        case .avplayer: return .avplayer
        }
    }

    private func mapScaling(_ s: AppSettings.ScalingPreference) -> ScalingMode {
        switch s {
        case .aspectFit: return .aspectFit
        case .aspectFill: return .aspectFill
        case .fill: return .fill
        }
    }

    private func mapScalingBack(_ s: ScalingMode) -> AppSettings.ScalingPreference {
        switch s {
        case .aspectFit: return .aspectFit
        case .aspectFill: return .aspectFill
        case .fill: return .fill
        }
    }

    private func mapProfile(_ mode: AppSettings.ScrubMode) -> ScrubProfile {
        switch mode {
        case .fine: return .fine
        case .standard: return .standard
        case .turbo: return .turbo
        }
    }

    private func buildCacheConfig() -> ReadAheadCacheConfig {
        var c = ReadAheadCacheConfig()
        c.maxCacheBytes = env.settings.clampedCacheBytes
        return c
    }

    private func formatTime(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "00:00" }
        let sec = Int(t)
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static var previewTechStats: PlaybackTechStats {
        var s = PlaybackTechStats()
        s.engineName = "KSPlayer 5.6 (Metal)"
        s.isHardwareDecode = true
        s.videoCodec = "HEVC 10bit HDR10"
        s.audioCodec = "TrueHD Atmos 7.1"
        s.resolution = "3840×2160"
        s.fps = 23.976
        s.outputFPS = 23.98
        s.bitrateMbps = 68.4
        s.downloadSpeedMBps = 96.8
        s.droppedFrames = 0
        return s
    }

    private static var previewExternalSubs: [SubtitleCandidate] {
        [
            SubtitleCandidate(fileName: "星际穿越.2014.简体中文+特效.ass", path: "/Subs/interstellar.chs.ass"),
            SubtitleCandidate(fileName: "星际穿越.2014.中英双语.srt", path: "/Subs/interstellar.bilingual.srt")
        ]
    }
}

/// Do not use .plain here: a tvOS button's focused material can wash out video.
private struct VideoInputStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct BottomDockHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private final class PlaybackSurfaceUIView: UIView {
    var mountedRevision: Int = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        for sub in subviews where sub.translatesAutoresizingMaskIntoConstraints {
            sub.frame = bounds
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in layer.sublayers ?? [] where sublayer is AVPlayerLayer {
            sublayer.frame = bounds
        }
        CATransaction.commit()
    }
}

private struct PlaybackContainerView: UIViewRepresentable {
    let coordinator: PlaybackCoordinator
    let revision: Int

    func makeUIView(context: Context) -> PlaybackSurfaceUIView {
        let view = PlaybackSurfaceUIView()
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PlaybackSurfaceUIView, context: Context) {
        guard uiView.mountedRevision != revision else { return }
        uiView.mountedRevision = revision
        switch coordinator.activeEngine {
        case .mpv:
            coordinator.mpvEngine.mount(into: uiView)
        case .ksplayer:
            coordinator.ksEngine.mount(into: uiView)
        case .fsplayer, .automatic:
            coordinator.fsEngine.mount(into: uiView)
        case .avplayer:
            coordinator.avEngine.mount(into: uiView)
        }
    }
}

private extension Color {
    init(cdHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n"))
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            self = TVTokens.Color.accent
            return
        }
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

private struct ClassicTransportProgress: View {
    let progress: Double
    let tint: Color
    let secondaryTint: Color
    let height: CGFloat

    init(
        progress: Double,
        tint: Color = TVTokens.Color.accent,
        secondaryTint: Color = TVTokens.Color.violet,
        height: CGFloat = 7
    ) {
        self.progress = progress
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.height = height
    }

    var body: some View {
        let clamped = min(max(progress.isFinite ? progress : 0, 0), 1)
        GeometryReader { geo in
            let w = max(height, geo.size.width * clamped)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                if clamped > 0.005 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint, secondaryTint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: min(geo.size.width, w))
                        .shadow(color: tint.opacity(0.55), radius: 6, x: 0, y: 0)
                }
            }
        }
        .frame(height: height)
    }
}
