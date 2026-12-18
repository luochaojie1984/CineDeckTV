import SwiftUI
import UIKit
import NetworkVFS
import MetadataKit
import AppPreferences

/// SMB / WebDAV 共享浏览器：
/// - 默认采用「纯净横条列表排列」，齐整利落无冗余树干线；
/// - 严格过滤字幕文件（.srt/.ass/.ssa/.vtt/.sub/.sup）及所有不可播放的非视频格式，仅展示共享文件夹与可播放视频；
/// - 焦点严格约束在条目边框内，绝不越界裁切。
public struct DriveBrowserView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Binding public var selectedSource: MediaSourceConfig?
    @Binding public var navPath: [String]
    public var onPlay: (MediaSourceConfig, VFSEntry) -> Void
    public var onOpenSourcesManager: () -> Void
    public var onBackToHome: () -> Void

    @State private var didRestoreInitialPath = false

    public init(
        selectedSource: Binding<MediaSourceConfig?>,
        navPath: Binding<[String]> = .constant([]),
        onPlay: @escaping (MediaSourceConfig, VFSEntry) -> Void,
        onOpenSourcesManager: @escaping () -> Void = {},
        onBackToHome: @escaping () -> Void = {}
    ) {
        self._selectedSource = selectedSource
        self._navPath = navPath
        self.onPlay = onPlay
        self.onOpenSourcesManager = onOpenSourcesManager
        self.onBackToHome = onBackToHome
    }

    private var activeSource: MediaSourceConfig? {
        selectedSource ?? env.sources.first
    }

    public var body: some View {
        NavigationStack(path: $navPath) {
            DriveDirectoryPage(
                source: activeSource,
                currentPath: "/",
                navPath: $navPath,
                selectedSource: $selectedSource,
                onPlay: onPlay,
                onOpenSourcesManager: onOpenSourcesManager
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { targetPath in
                DriveDirectoryPage(
                    source: activeSource,
                    currentPath: targetPath,
                    navPath: $navPath,
                    selectedSource: $selectedSource,
                    onPlay: onPlay,
                    onOpenSourcesManager: onOpenSourcesManager
                )
                .toolbar(.hidden, for: .navigationBar)
                .onExitCommand {
                    if navPath.last == targetPath { navPath.removeLast() }
                }
            }
        }
        .onAppear {
            if !didRestoreInitialPath, let src = activeSource {
                didRestoreInitialPath = true
                restorePath(for: src.id)
            }
        }
        .onChange(of: selectedSource?.id) { _, newID in
            if let newID {
                restorePath(for: newID)
            } else {
                navPath = []
            }
        }
        .onChange(of: navPath) { _, newStack in
            if let src = activeSource {
                env.saveLastVisitedPath(newStack.last ?? "/", for: src.id)
            }
        }
    }

    private func restorePath(for sourceID: UUID) {
        if env.previewScenario == .browserLong {
            navPath = [String(repeating: "/纪录片与电影合集 4K HDR 典藏", count: 24) + "/最后一级"]
            return
        }
        guard env.previewScenario == nil,
              let saved = env.lastVisitedPath(for: sourceID),
              saved != "/" else {
            navPath = []
            return
        }
        let segments = saved.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var stack: [String] = []
        var prefix = ""
        for seg in segments {
            prefix += "/\(seg)"
            stack.append(prefix)
        }
        navPath = stack
    }
}

private struct DriveDirectoryPage: View {
    @EnvironmentObject private var env: AppEnvironment

    let source: MediaSourceConfig?
    let currentPath: String
    @Binding var navPath: [String]
    @Binding var selectedSource: MediaSourceConfig?
    let onPlay: (MediaSourceConfig, VFSEntry) -> Void
    let onOpenSourcesManager: () -> Void

    /// 默认横条列表排列（使用新 key 确保升级安装立即生效）。
    @AppStorage("cinedeck.browser.viewStyleV2") private var storedIsGrid = false
    @FocusState private var highlightedPath: String?
    @State private var entries: [VFSEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @StateObject private var metadataLoader = DirectoryMetadataLoader()
    @State private var selectedDetailVideo: VFSEntry?
    @State private var queuedPlayback: (MediaSourceConfig, VFSEntry)?
    @State private var didPreviewDetail = false
    @State private var directoryRequest = UUID()
    @State private var displayedSource: MediaSourceConfig?

    /// 严格仅展示「文件夹」与「可播放视频」，自动隐藏字幕文件与不支持播放的杂项文件。
    @State private var visibleEntries: [VFSEntry] = []
    @State private var indexByPath: [String: VFSEntry] = [:]
    @State private var directoryCount = 0
    @State private var order = DirectoryOrder.original
    private var videoCount: Int { visibleEntries.count - directoryCount }

    private enum DirectoryOrder: String, CaseIterable {
        case original = "默认顺序", name = "名称", recent = "最新修改", size = "文件大小"
    }

    // Metadata arrives in batches. Never rescan or sort the directory on a focus/metadata redraw.
    private func updateIndex() {
        var items = entries.filter { $0.isDirectory || $0.isVideo }
        directoryCount = items.reduce(0) { $0 + ($1.isDirectory ? 1 : 0) }
        if order != .original {
            items.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                if order == .size && lhs.size != rhs.size { return lhs.size > rhs.size }
                if order == .recent && lhs.modifiedAt != rhs.modifiedAt {
                    return (lhs.modifiedAt ?? .distantPast) > (rhs.modifiedAt ?? .distantPast)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        indexByPath = Dictionary(items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        visibleEntries = items
    }

    private var effectiveIsGrid: Bool {
        if env.previewScenario == .browserGrid { return true }
        if env.previewScenario == .browserList { return false }
        if env.previewScenario == .browserScraped { return false }
        return storedIsGrid
    }

    private var effectiveMetadataEnabled: Bool {
        if env.previewScenario == .browserScraped { return true }
        if env.previewScenario == .browserList || env.previewScenario == .browserGrid { return false }
        return env.settings.enableMetadataDisplay
    }

    private var metadataLoadTrigger: String {
        "\(source?.id.uuidString ?? "none")::\(currentPath)::\(effectiveMetadataEnabled)::\(entries.count)"
    }

    private var isAtRoot: Bool {
        currentPath == "/" || currentPath.isEmpty
    }

    private var pathSegments: [String] {
        currentPath.split(separator: "/").map(String.init)
    }

    private var breadcrumb: String {
        let root = source?.sharePath ?? ""
        let components = pathSegments
        return ([root.isEmpty ? "/" : root] + (components.isEmpty ? ["共享目录"] : components))
            .joined(separator: "  ›  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            toolbar
                .focusSection()

            if let source {
                if let errorMessage {
                    errorCard(errorMessage, source: source)
                        .focusSection()
                } else if isLoading && entries.isEmpty {
                    ProgressView("正在读取共享目录…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleEntries.isEmpty {
                    emptyFolderCard
                        .focusSection()
                } else {
                    if effectiveIsGrid {
                        ScrollView { gridContent(source: source) }.focusSection()
                    } else {
                        HStack(alignment: .top, spacing: 42) {
                            featurePanel(source: source)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 14)
                            ScrollView { listContent(source: source) }
                                .frame(width: 934)
                                .focusSection()
                        }
                    }
                }
            } else {
                noSourceCard
                    .focusSection()
            }
        }
        .padding(.horizontal, TVTokens.Spacing.browserHorizontal)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .task(id: DirectoryIdentity(source: source, path: currentPath)) {
            await loadDirectory()
        }
        .task(id: metadataLoadTrigger) {
            guard effectiveMetadataEnabled, let source, !entries.isEmpty else {
                metadataLoader.clearAndCancel()
                return
            }
            metadataLoader.load(entries: entries, source: source, directoryPath: currentPath, env: env)
        }
        .onDisappear {
            metadataLoader.cancelInFlight()
        }
        .fullScreenCover(item: $selectedDetailVideo, onDismiss: {
            guard let (owner, item) = queuedPlayback else { return }
            queuedPlayback = nil
            guard owner == source else { return }
            startVideo(owner, item)
        }) { videoEntry in
            if let source {
                VideoDetailSheetView(
                    source: source,
                    initialVideo: videoEntry,
                    siblingVersions: siblingVersions(for: videoEntry),
                    loader: metadataLoader,
                    onPlay: { chosenVideo in
                        queuedPlayback = (source, chosenVideo)
                        selectedDetailVideo = nil
                    }
                )
                .environmentObject(env)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            if !isAtRoot {
                Button {
                    if !navPath.isEmpty { navPath.removeLast() }
                } label: {
                    Label("返回上级", systemImage: "chevron.left")
                        .font(TVTokens.Typography.button)
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.accent, cornerRadius: 16))
                .accessibilityIdentifier("browser.parent")
                .layoutPriority(1)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(source?.name ?? "片库").font(.system(size: 40, weight: .bold)).lineLimit(1)
                Text(breadcrumb).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(TVTokens.Color.secondaryText)
                    .lineLimit(1).truncationMode(.middle)
            }

            Spacer()

            HStack(spacing: 12) {
                Menu {
                    ForEach(DirectoryOrder.allCases, id: \.self) { option in
                        Button {
                            order = option
                            updateIndex()
                        } label: {
                            Label(option.rawValue, systemImage: order == option ? "checkmark" : "arrow.up.arrow.down")
                        }
                    }
                } label: {
                    Label(order.rawValue, systemImage: "arrow.up.arrow.down")
                        .lineLimit(1)
                        .font(TVTokens.Typography.button)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                }
                .tvAdaptiveGlassButtonStyle()
                if env.sources.count > 1, let current = source {
                    Menu {
                        ForEach(env.sources) { src in
                            Button {
                                selectedSource = src
                            } label: {
                                Label(src.name, systemImage: src.id == current.id ? "checkmark" : (src.kind == .smb ? "externaldrive.fill" : "globe"))
                            }
                        }
                    } label: {
                        Label("切换", systemImage: "arrow.left.arrow.right")
                            .font(TVTokens.Typography.button)
                            .lineLimit(1)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                    }
                    .tvAdaptiveGlassButtonStyle()
                }

                Button {
                    var copy = env.settings
                    copy.enableMetadataDisplay.toggle()
                    env.update(settings: copy)
                } label: {
                    Label(
                        effectiveMetadataEnabled ? "详情：开" : "详情：关",
                        systemImage: effectiveMetadataEnabled ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack"
                    )
                    .font(TVTokens.Typography.button)
                    .lineLimit(1)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(
                    isSelected: effectiveMetadataEnabled,
                    accentTint: effectiveMetadataEnabled ? TVTokens.Color.amber : TVTokens.Color.accent,
                    cornerRadius: 16
                ))

                Button {
                    withAnimation(TVTokens.Motion.panel) {
                        storedIsGrid.toggle()
                    }
                } label: {
                    Label(effectiveIsGrid ? "列表" : "网格", systemImage: effectiveIsGrid ? "list.bullet" : "square.grid.2x2")
                        .font(TVTokens.Typography.button)
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.accent, cornerRadius: 16))

                Button {
                    Task { await loadDirectory() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .font(TVTokens.Typography.button)
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                }
                .buttonStyle(TVPlayerOptionButtonStyle(isSelected: false, accentTint: TVTokens.Color.accent, cornerRadius: 16))
                .accessibilityIdentifier("browser.refresh")
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 22)
        .overlay(alignment: .bottom) { Divider().overlay(.white.opacity(0.15)) }
    }

    @ViewBuilder
    private func featurePanel(source: MediaSourceConfig) -> some View {
        if let item = highlightedPath.flatMap({ indexByPath[$0] }) ?? visibleEntries.first {
            let meta = effectiveMetadataEnabled ? metadataLoader.metadataByPath[item.path] : nil
            let still = effectiveMetadataEnabled ? metadataLoader.thumbnail(for: item.path) : nil
            let title = item.isDirectory ? item.name : (meta?.title ?? CinemaName.title(item.name))
            VStack(alignment: .leading, spacing: 19) {
                CinemaArtwork(image: still, tile: artTile(item))
                    .frame(height: 344)
                    .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        if let record = historyRecord(for: item, source: source) {
                            TVProgressBar(progress: record.progress, tint: .white, secondaryTint: .white, height: 5)
                                .padding(22)
                        }
                    }
                Text(item.isDirectory ? "文件夹" : (meta?.code ?? (item.name as NSString).pathExtension.uppercased()))
                    .font(.system(size: 17, weight: .bold)).tracking(3)
                    .foregroundStyle(TVTokens.Color.accent).lineLimit(1)
                Text(title).font(.system(size: 42, weight: .bold)).lineLimit(2)
                if !item.isDirectory { VideoBadgeRow(item.badges, maxCount: 4) }
                Text(meta?.plot ?? (item.isDirectory ? "\(directoryCount) 个文件夹   ·   \(videoCount) 部影片" : item.name))
                    .font(.system(size: 21)).lineSpacing(6)
                    .foregroundStyle(TVTokens.Color.secondaryText).lineLimit(3)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
        }
    }

    private func artTile(_ item: VFSEntry) -> Int {
        if item.name.contains("星际") || item.name.contains("科幻") { return -1 }
        return CinemaName.tile(item.name)
    }

    private func listContent(source: MediaSourceConfig) -> some View {
        LazyVStack(spacing: 9) {
            HStack {
                Text("目录").font(.system(size: 22, weight: .bold))
                Spacer()
                Text("\(directoryCount) 个文件夹   ·   \(videoCount) 部影片")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(TVTokens.Color.secondaryText)
            }
            .padding(.horizontal, 18).padding(.bottom, 10)
            ForEach(visibleEntries) { item in
                libraryButton(item, source: source, grid: false)
            }
        }
        .padding(12)
    }

    private func gridContent(source: MediaSourceConfig) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 4), spacing: 30) {
            ForEach(visibleEntries) { item in
                libraryButton(item, source: source, grid: true)
            }
        }
        .padding(14)
    }

    private func libraryButton(_ item: VFSEntry, source: MediaSourceConfig, grid: Bool) -> some View {
        let meta = effectiveMetadataEnabled ? metadataLoader.metadataByPath[item.path] : nil
        let cover = effectiveMetadataEnabled ? metadataLoader.thumbnail(for: item.path) : nil
        let rich = effectiveMetadataEnabled && !item.isDirectory && (meta != nil || cover != nil)
        let title = item.isDirectory ? item.name : (meta?.title ?? TVTitleFormatter.cleanDisplayTitle(item.name))
        let record = historyRecord(for: item, source: source)
        let dup = effectiveMetadataEnabled ? metadataLoader.duplicateMap[item.path] : nil
        let subCount = effectiveMetadataEnabled ? (metadataLoader.matchesByPath[item.path]?.subtitleCount ?? 0) : 0
        let info = item.isDirectory ? "文件夹" : [
            (item.name as NSString).pathExtension.uppercased(),
            formatSize(item.size),
            subCount > 0 ? "\(subCount) 字幕" : "",
            dup.map { "版本 \($0.index)/\($0.total)" } ?? ""
        ].filter { !$0.isEmpty }.joined(separator: "   ·   ")
        return Button {
            open(item, source: source, hasRichCard: rich)
        } label: {
            if grid {
                VStack(alignment: .leading, spacing: 8) {
                    CinemaArtwork(image: cover, tile: artTile(item))
                        .frame(height: 194)
                        .overlay(alignment: .topLeading) {
                            if item.isDirectory {
                                Image(systemName: "folder.fill").font(.system(size: 30))
                                    .shadow(radius: 5).padding(20)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if let record {
                                TVProgressBar(progress: record.progress, tint: .white, secondaryTint: .white, height: 5)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text(title).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                    Text(info).font(.system(size: 17)).lineLimit(1).foregroundStyle(TVTokens.Color.secondaryText)
                }
                .padding(10).padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 20) {
                    if let cover, !item.isDirectory {
                        CinemaArtwork(image: cover)
                            .frame(width: 106, height: 62)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        Image(systemName: item.isDirectory ? "folder.fill" : "play.circle")
                            .foregroundStyle(item.isDirectory ? TVTokens.Color.accent : .white.opacity(0.77))
                            .font(.system(size: 32, weight: .regular)).frame(width: 60, height: 62)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title).font(.system(size: 24, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(info).font(.system(size: 17)).foregroundStyle(TVTokens.Color.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let record {
                        Text("\(Int(record.progress * 100))%").font(.system(size: 18, weight: .medium)).monospacedDigit()
                    }
                    Image(systemName: item.isDirectory ? "chevron.right" : (rich ? "info.circle" : "play.fill"))
                        .font(.system(size: 18)).foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .buttonStyle(TVCardButtonStyle(cornerRadius: 18, fillColor: grid ? .clear : .white.opacity(0.04), focusedScale: grid ? 1.025 : 1))
        .focused($highlightedPath, equals: item.path)
        .onPlayPauseCommand(perform: item.isVideo ? {
            startVideo(source, item)
        } : nil)
    }

    private func startVideo(_ source: MediaSourceConfig, _ item: VFSEntry) {
        if effectiveMetadataEnabled {
            ReelMemory.remember(metadataLoader.thumbnail(for: item.path), source: source.id, path: item.path)
        }
        metadataLoader.cancelInFlight()
        onPlay(source, item)
    }

    private var emptyFolderCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 52))
                .foregroundStyle(TVTokens.Color.secondaryText)
            Text("当前目录没有可播放的视频或文件夹")
                .font(TVTokens.Typography.sectionTitle)
            if !isAtRoot {
                Button("返回上级目录") {
                    if !navPath.isEmpty { navPath.removeLast() }
                }
                .tvAdaptiveGlassButtonStyle(prominent: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
        .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
    }

    private var noSourceCard: some View {
        VStack(spacing: 20) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 56))
                .foregroundStyle(TVTokens.Color.accent)
            Text("尚未添加任何 SMB / WebDAV 服务器")
                .font(TVTokens.Typography.sectionTitle)
            Text("添加您的 NAS、路由器或网盘 WebDAV 后，即可直接流畅播放 4K HDR / HEVC 影片。")
                .font(TVTokens.Typography.secondary)
                .foregroundStyle(TVTokens.Color.secondaryText)
            Button("前往添加服务器", action: onOpenSourcesManager)
                .tvAdaptiveGlassButtonStyle(prominent: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
        .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
    }

    private func errorCard(_ message: String, source: MediaSourceConfig) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.yellow)
            Text("读取目录失败")
                .font(TVTokens.Typography.sectionTitle)
            Text(message)
                .font(TVTokens.Typography.secondary)
                .foregroundStyle(TVTokens.Color.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 780)
            AdaptiveGlassContainer(spacing: 16) {
                HStack(spacing: 16) {
                    Button("重试加载") {
                        Task {
                            await env.resetProvider(for: source.id)
                            await loadDirectory()
                        }
                    }
                    .tvAdaptiveGlassButtonStyle(prominent: true)
                    Button("修改服务器配置", action: onOpenSourcesManager)
                        .tvAdaptiveGlassButtonStyle()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
        .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
    }

    private func open(_ entry: VFSEntry, source: MediaSourceConfig, hasRichCard: Bool = false) {
        if entry.isDirectory {
            metadataLoader.cancelInFlight()
            navPath.append(entry.path)
        } else if entry.isVideo {
            if hasRichCard && effectiveMetadataEnabled {
                selectedDetailVideo = entry
            } else {
                startVideo(source, entry)
            }
        }
    }

    private func siblingVersions(for video: VFSEntry) -> [VFSEntry] {
        guard let code = metadataLoader.metadataByPath[video.path]?.code?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased(),
            !code.isEmpty else {
            return [video]
        }
        let matching = visibleEntries.filter { item in
            guard item.isVideo,
                  let otherCode = metadataLoader.metadataByPath[item.path]?.code?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() else {
                return false
            }
            return otherCode == code
        }
        guard matching.count >= 2 else { return [video] }
        return matching.sorted { $0.size > $1.size }
    }

    private struct DirectoryIdentity: Hashable {
        let source: MediaSourceConfig?
        let path: String
    }

    private func loadDirectory() async {
        let request = UUID()
        directoryRequest = request
        if displayedSource != source {
            metadataLoader.clearAndCancel()
            entries = []
            updateIndex()
            displayedSource = source
        }
        defer { if directoryRequest == request { isLoading = false } }
        guard let source else {
            entries = []
            updateIndex()
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let provider = try await env.provider(for: source)
            let loaded = try await provider.list(path: currentPath)
            guard !Task.isCancelled, directoryRequest == request else { return }
            entries = loaded
            updateIndex()
            if env.previewScenario == .detail && !didPreviewDetail {
                didPreviewDetail = true
                selectedDetailVideo = visibleEntries.first(where: { $0.isVideo })
            }
        } catch {
            guard !Task.isCancelled, directoryRequest == request else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func historyRecord(for entry: VFSEntry, source: MediaSourceConfig) -> PlaybackRecord? {
        env.history.first { $0.sourceID == source.id && $0.path == entry.path }
    }

    private func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
