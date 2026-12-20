import SwiftUI
import NetworkVFS
import AppPreferences

enum MainTab: Hashable {
    case home
    case cinema
    case browser
    case history
    case sources
    case settings
    case favorites
}

struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment
    private static var persistenceKey: String {
        #if targetEnvironment(simulator)
        if let flag = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--mode-test=") }) {
            return "cinedeck.tests." + flag
        }
        #endif
        return "cinedeck.cinema.last"
    }
    @AppStorage(RootView.persistenceKey) private var cinemaLast = false
    private var savesMode: Bool {
        env.smokeTestPlayback == nil && (env.previewScenario == nil || Self.persistenceKey.hasPrefix("cinedeck.tests."))
    }
    @State private var selectedTab: MainTab = .home
    @State private var cinemaEntry = false
    @State private var cinemaBack = 0
    @State private var selectedSource: MediaSourceConfig?
    @State private var browserNavPath: [String] = []
    @State private var isSourcesModalOpen = false
    @State private var playingTarget: PlaybackTarget?
    @State private var pendingBonjourHost: String?
    @State private var pendingBonjourKind: MediaSourceKind = .smb
    @State private var didApplyPreviewScenario = false

    private var ambientPalette: CinemaAmbientPalette {
        switch selectedTab {
        case .home, .cinema: return .home
        case .browser: return .browser
        case .history, .favorites: return .history
        case .sources: return .sources
        case .settings: return .settings
        }
    }

    private var shouldInterceptRootMenuBack: Bool {
        guard playingTarget == nil, !isSourcesModalOpen else { return false }
        switch selectedTab {
        case .home:
            return false // 首页按返回可正常退出到 Apple TV 桌面
        case .browser, .settings: return false
        case .cinema: return true
        case .history, .favorites, .sources:
            return true
        }
    }

    var body: some View {
        ZStack {
            CinemaAmbientBackdrop(palette: ambientPalette)

            TabView(selection: $selectedTab) {
                HomeSpotlightView(
                    onCinema: { showMode(.cinema) },
                    onOpenSource: { source in
                        selectedSource = source
                        selectedTab = .browser
                    },
                    onOpenSourcesManager: {
                        selectedTab = .sources
                    },
                    onResumeRecord: { record in
                        resumePlayback(for: record)
                    },
                    onSelectBonjour: { host, kind in
                        pendingBonjourHost = host
                        pendingBonjourKind = kind
                        selectedTab = .sources
                    }
                )
            .tabItem { Text("首页") }
                .tag(MainTab.home)

                CinemaView(onPlay: { source, entry in
                    playingTarget = PlaybackTarget(source: source, entry: entry,
                        resumePosition: env.resumePosition(source: source, path: entry.path) ?? 0)
                }, onHome: { showMode(.home) }, requestHeaderFocus: $cinemaEntry, backEvent: cinemaBack)
            .tabItem { Text("影院") }
                .tag(MainTab.cinema)

                DriveBrowserView(
                    selectedSource: $selectedSource,
                    navPath: $browserNavPath,
                    onPlay: { source, entry in
                        playingTarget = PlaybackTarget(
                            source: source,
                            entry: entry,
                            resumePosition: env.resumePosition(source: source, path: entry.path) ?? 0
                        )
                    },
                    onOpenSourcesManager: {
                        selectedTab = .sources
                    },
                    onBackToHome: {
                        selectedTab = landing
                    }
                )
            .tabItem { Text("片库") }
                .tag(MainTab.browser)

                HistoryView(
                    onResumeRecord: { record in
                        resumePlayback(for: record)
                    },
                    onOpenSource: { source in
                        selectedSource = source
                        selectedTab = .browser
                    }
                )
            .tabItem { Text("历史") }
                .tag(MainTab.history)

                HistoryView(favorites: true, onResumeRecord: { resumePlayback(for: $0) },
                            onOpenSource: { source in
                                selectedSource = source
                                selectedTab = .browser
                            })
            .tabItem { Text("收藏") }
                .tag(MainTab.favorites)

                SourceManagerView(
                    prefillHost: $pendingBonjourHost,
                    prefillKind: $pendingBonjourKind,
                    isModalPresented: $isSourcesModalOpen,
                    onOpenSource: { source in
                        selectedSource = source
                        selectedTab = .browser
                    }
                )
            .tabItem { Text("文件源") }
                .tag(MainTab.sources)

                AppSettingsView(onBack: { selectedTab = landing })
            .tabItem { Text("设置") }
                    .tag(MainTab.settings)
            }
            .tabViewStyle(.automatic)
            .foregroundStyle(TVTokens.Color.ivory)
            .onExitCommand(perform: shouldInterceptRootMenuBack ? {
                if selectedTab == .cinema {
                    // The tab strip has no child view to receive Menu.
                    cinemaBack &+= 1
                } else { withAnimation(TVTokens.Motion.focus) { selectedTab = landing } }
            } : nil)
            HStack {
                Text("CINEDECK").tracking(3).font(.system(size: 21, weight: .bold))
                    .foregroundStyle(TVTokens.Color.accent)
                Text("4K").tracking(2).foregroundStyle(TVTokens.Color.accent.opacity(0.72))
                Spacer()
                Text(selectedTab == .cinema ? "影院模式" : (selectedTab == .home ? "极简模式" : ""))
                    .foregroundStyle(TVTokens.Color.secondaryText)
            }
            .font(.system(size: 18, weight: .medium))
            .frame(height: 62)
            .padding(.horizontal, 92)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .fullScreenCover(item: $playingTarget, onDismiss: {
            env.playerClosed = UUID()
        }) { target in
            PlayerScreenView(
                source: target.source,
                entry: target.entry,
                initialResumePosition: target.resumePosition,
                previewOpenHUD: env.previewScenario == .playerHUD && env.smokeTestPlayback == nil
            )
            .environmentObject(env)
        }
        .alert("保存失败", isPresented: Binding(
            get: { env.lastError != nil && !isSourcesModalOpen && playingTarget == nil },
            set: { if !$0 { env.lastError = nil } }
        )) {
            Button("知道了") { env.lastError = nil }
        } message: { Text(env.lastError ?? "") }
        .onAppear {
            if selectedSource == nil {
                selectedSource = env.sources.first
            }
            if !didApplyPreviewScenario && savesMode {
                didApplyPreviewScenario = true
                if cinemaLast {
                    cinemaEntry = true
                    selectedTab = .cinema
                }
            }
            applyPreviewScenarioIfNeeded()
        }
        // tvOS can select a tab just by moving focus across the bar.
        // Don't store a transient landing page while travelling to another tab.
        .onChange(of: selectedTab) { _, next in
            if next != .cinema { cinemaEntry = false }
        }
        .task(id: selectedTab) {
            guard savesMode, !Task.isCancelled,
                  selectedTab == .home || selectedTab == .cinema else { return }
            let target = selectedTab
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            if !Task.isCancelled && selectedTab == target { cinemaLast = target == .cinema }
        }
        .onChange(of: env.sources) { _, updated in
            if let current = selectedSource {
                selectedSource = updated.first(where: { $0.id == current.id }) ?? updated.first
            } else if selectedSource == nil {
                selectedSource = updated.first
            }
        }
    }

    private var landing: MainTab {
        savesMode && cinemaLast ? .cinema : .home
    }

    private func showMode(_ tab: MainTab) {
        if savesMode { cinemaLast = tab == .cinema }
        cinemaEntry = tab == .cinema
        selectedTab = tab
    }
    private func resumePlayback(for record: PlaybackRecord) {
        guard let source = env.sources.first(where: { $0.id == record.sourceID }) else {
            selectedTab = .sources
            return
        }
        let name = (record.path as NSString).lastPathComponent
        let entry = VFSEntry(path: record.path, name: name.isEmpty ? record.title : name, isDirectory: false, size: 0, modifiedAt: record.updatedAt)
        playingTarget = PlaybackTarget(source: source, entry: entry, resumePosition: record.position)
    }

    private func applyPreviewScenarioIfNeeded() {
        guard !didApplyPreviewScenario else { return }
        if let smoke = env.smokeTestPlayback {
            didApplyPreviewScenario = true
            let smokeSource = MediaSourceConfig(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                name: "Smoke Test",
                kind: .smb,
                host: "localhost",
                port: 445,
                username: "",
                sharePath: "/"
            )
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: smoke.videoFilePath)[.size] as? NSNumber)?.int64Value ?? 0
            let name = (smoke.videoFilePath as NSString).lastPathComponent
            let entry = VFSEntry(
                path: smoke.videoFilePath,
                name: name.isEmpty ? "smoke.mp4" : name,
                isDirectory: false,
                size: fileSize,
                modifiedAt: Date()
            )
            playingTarget = PlaybackTarget(source: smokeSource, entry: entry, resumePosition: 0)
            return
        }
        guard let scenario = env.previewScenario else { return }
        didApplyPreviewScenario = true
        switch scenario {
        case .cinema: selectedTab = .cinema
        case .history:
            selectedTab = .history
        case .home:
            selectedTab = .home
        case .browserGrid, .browserList, .browserScraped, .browserLong, .detail:
            selectedSource = env.sources.first
            selectedTab = .browser
        case .sources:
            selectedTab = .sources
        case .settings:
            selectedTab = .settings
        case .playerHUD:
            selectedTab = .home
            if let source = env.sources.first, let hero = env.history.first {
                let entry = VFSEntry(path: hero.path, name: hero.title, isDirectory: false, size: 24_850_120_400, modifiedAt: Date())
                playingTarget = PlaybackTarget(source: source, entry: entry, resumePosition: hero.position)
            }
        }
    }
}

struct PlaybackTarget: Identifiable {
    let id = UUID()
    let source: MediaSourceConfig
    let entry: VFSEntry
    let resumePosition: Double
}
