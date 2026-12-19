import SwiftUI
import UIKit
import NetworkVFS
import MetadataKit
import AppPreferences

/// A single, stable split view owns the focus path. Back changes directory, not view identity.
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
        DriveDirectoryPage(source: activeSource, currentPath: navPath.last ?? "/",
                           navPath: $navPath, selectedSource: $selectedSource,
                           onPlay: onPlay, onOpenSourcesManager: onOpenSourcesManager,
                           onBackToHome: onBackToHome)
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
    let onBackToHome: () -> Void

    private struct Bookmark {
        var path: String
        var top: String?
    }
    private struct FocusTicket {
        let id = UUID()
        let path: String
        let top: String?
    }
    @State private var bookmarks: [DirectoryIdentity: Bookmark] = [:]
    @State private var firstVisible: String?
    @State private var ticket: FocusTicket?
    @State private var returningItem: String?
    @State private var popTarget: String?
    @State private var loadedDirectory: DirectoryIdentity?
    @State private var entered = false
    @State private var tabEntry = true
    @FocusState private var managing: Bool
    @FocusState private var recovery: Bool

    private var location: DirectoryIdentity { DirectoryIdentity(source: source, path: currentPath) }
    private func remember(_ item: VFSEntry) {
        if bookmarks.count >= 128 && bookmarks[location] == nil, let key = bookmarks.keys.first {
            bookmarks.removeValue(forKey: key)
        }
        bookmarks[location] = Bookmark(path: item.path, top: firstVisible)
    }

    private func enterRows(_ preferred: String? = nil) {
        guard loadedDirectory == location, !visibleEntries.isEmpty else { return }
        let memory = bookmarks[location]
        let wanted = preferred ?? memory?.path
        let row = visibleEntries.first { $0.path == wanted } ?? visibleEntries[0]
        entered = true
        let anchor = memory?.path == row.path ? memory?.top : nil
        ticket = FocusTicket(path: row.path, top: anchor)
    }

    private func restoreFocus(_ proxy: ScrollViewProxy) async {
        guard let target = ticket else { return }
        let here = location
        await Task.yield()
        guard !Task.isCancelled, ticket?.id == target.id, here == location else { return }
        if let top = target.top, visibleEntries.contains(where: { $0.path == top }) {
            proxy.scrollTo(top, anchor: .top)
        } else {
            proxy.scrollTo(target.path, anchor: .center)
        }
        // Lazy rows become eligible only after the scroll transaction has been laid out.
        for delay in [45, 95, 150] {
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, ticket?.id == target.id, here == location else { return }
            if highlightedPath == target.path { break }
            highlightedPath = target.path
        }
        if ticket?.id == target.id { ticket = nil }
    }

    private func returnToRow() {
        guard let path = returningItem else { return }
        returningItem = nil
        enterRows(path)
    }

    private func goBack() {
        guard selectedDetailVideo == nil else { selectedDetailVideo = nil; return }
        ticket = nil
        if let folder = navPath.last {
            popTarget = folder
            entered = true
            navPath.removeLast()
        } else if mountFocus == nil && !managing, let source {
            entered = false
            mountFocus = source.id
        } else {
            onBackToHome()
        }
    }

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

    /// 严格仅展示「文件夹」与「可播放视频」，自动隐藏字幕文件与不支持播放的杂项文件。
    @State private var visibleEntries: [VFSEntry] = []
    @FocusState private var mountFocus: UUID?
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
        "\(source?.id.uuidString ?? "none")::\(currentPath)::\(effectiveMetadataEnabled)::\(entries.count)::\(loadedDirectory == location)::\(isLoading)"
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
        VStack(spacing: 22) {
            GeometryReader { bounds in
                let available = max(0, bounds.size.width - 30)
                let sidebar = min(available * 0.34, max(336, available * 0.26))
                HStack(alignment: .top, spacing: 30) {
                    panel(width: sidebar, height: bounds.size.height,
                          title: "外部存储", subtitle: "\(env.sources.count)") {
                        mountedSources
                    }
                    panel(width: available - sidebar, height: bounds.size.height,
                          title: "目录", subtitle: source == nil ? "未连接" : breadcrumb) {
                        directory
                    }
                }
            }
            toolbar.focusSection()
        }
        .padding(.horizontal, 92)
        .padding(.vertical, 26)
        .defaultFocus($mountFocus, !entered && isAtRoot ? source?.id : nil, priority: .userInitiated)
        .onExitCommand(perform: goBack)
        .onChange(of: mountFocus) { _, value in
            if value != nil { tabEntry = false }
        }
        .onChange(of: highlightedPath) { _, path in
            guard let path else { return }
            if tabEntry && isAtRoot && !entered && ticket == nil, let source {
                tabEntry = false
                mountFocus = source.id
                return
            }
            if ticket == nil || ticket?.path == path {
                entered = true
                tabEntry = false
                bookmarks[location] = Bookmark(path: path, top: firstVisible)
            }
        }
        .onChange(of: env.playerClosed) { _, _ in returnToRow() }
        .task(id: location) {
            guard loadedDirectory != location else { return }
            await loadDirectory()
        }
        .task(id: metadataLoadTrigger) {
            guard !isLoading else { return }
            guard loadedDirectory == location, effectiveMetadataEnabled, let source, !entries.isEmpty else {
                metadataLoader.clearAndCancel()
                return
            }
            metadataLoader.load(entries: entries, source: source, directoryPath: currentPath, env: env)
        }
        .onDisappear {
            metadataLoader.cancelInFlight()
        }
        .fullScreenCover(item: $selectedDetailVideo, onDismiss: {
            guard let (owner, item) = queuedPlayback else { returnToRow(); return }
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

    private func panel<Content: View>(width: CGFloat, height: CGFloat,
                                       title: String, subtitle: String,
                                       @ViewBuilder content: () -> Content) -> some View {
        let shell = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                Capsule().fill(TVTokens.Color.amber).frame(width: 4, height: 23)
                Text(title).font(.system(size: 27, weight: .semibold)).fixedSize()
                Spacer(minLength: 0)
                Text(subtitle).font(TVTokens.Typography.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(TVTokens.Color.secondaryText)
            }
            .frame(height: 84).padding(.horizontal, 28)
            Divider().overlay(.white.opacity(0.12))
            content()
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(shell.fill(LinearGradient(colors: [TVTokens.Color.rose.opacity(0.105),
                                                      .black.opacity(0.15)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(shell.strokeBorder(LinearGradient(colors: [TVTokens.Color.accent.opacity(0.24),
                                  .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .clipShape(shell)
        .focusSection()
    }

    private var mountedSources: some View {
        ScrollView {
            VStack(spacing: 9) {
                ForEach(env.sources) { mount in
                    let current = mount.id == source?.id
                    Button {
                        if current {
                            if visibleEntries.isEmpty { recovery = true } else { enterRows() }
                        } else {
                            ticket = nil
                            popTarget = nil
                            entered = true
                            selectedSource = mount
                        }
                    } label: {
                        HStack(spacing: 13) {
                            Image(systemName: mount.kind == .smb ? "externaldrive.fill" : "globe")
                                .foregroundStyle(TVTokens.Color.accent).font(.system(size: 26)).frame(width: 38, height: 62)
                            VStack(alignment: .leading, spacing: 7) {
                                Text(mount.name).font(.system(size: 23, weight: .medium)).minimumScaleFactor(0.78)
                                Text("\(mount.kind.displayName)   ·   \(mount.host)   \(mount.sharePath)")
                                    .font(.system(size: 17)).foregroundStyle(TVTokens.Color.secondaryText)
                            }
                            .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            if current {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(TVTokens.Color.accent)
                            }
                        }
                        .padding(.horizontal, 20).padding(.vertical, 14)
                    }
                    .buttonStyle(TVCardButtonStyle(cornerRadius: 18,
                        fillColor: current ? TVTokens.Color.accent.opacity(0.14) : .white.opacity(0.04),
                        focusedScale: 1))
                    .focused($mountFocus, equals: mount.id)
                    .accessibilityIdentifier(current ? "browser.mount.active" : "browser.mount")
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
                Button(action: onOpenSourcesManager) {
                    Label("管理文件源", systemImage: "externaldrive.badge.plus")
                        .font(TVTokens.Typography.button)
                        .frame(maxWidth: .infinity).frame(height: 76)
                }
                .buttonStyle(TVCardButtonStyle(cornerRadius: 18, focusedScale: 1))
                .focused($managing)
                .accessibilityIdentifier("browser.manage")
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var directory: some View {
        if let source {
            if loadedDirectory != location {
                ProgressView("正在读取目录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                errorCard(errorMessage, source: source)
            } else if isLoading && entries.isEmpty {
                ProgressView("正在读取共享目录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleEntries.isEmpty {
                emptyFolderCard
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        if effectiveIsGrid { gridContent(source: source) }
                        else { listContent(source: source) }
                    }
                    .scrollPosition(id: $firstVisible, anchor: .top)
                    .id(location)
                    .task(id: ticket?.id) { await restoreFocus(proxy) }
                }
            }
        } else {
            noSourceCard
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            if !isAtRoot {
                Button {
                    goBack()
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

            VStack(alignment: .leading, spacing: 3) {
                Text("\(directoryCount) 个文件夹   ·   \(videoCount) 部影片")
                    .font(.system(size: 19, weight: .medium)).lineLimit(1)
                if effectiveMetadataEnabled && videoCount > 0 {
                    Text(metadataLoader.isLoading ? "正在读取目录详情…" :
                        (metadataLoader.metadataByPath.isEmpty && metadataLoader.postersByPath.isEmpty && metadataLoader.fanartsByPath.isEmpty
                         ? "未读取到 NFO 或封面" : "已显示目录详情"))
                        .font(.system(size: 17)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }.foregroundStyle(TVTokens.Color.secondaryText)

            Spacer()

            HStack(spacing: 12) {
                Menu {
                    ForEach(DirectoryOrder.allCases, id: \.self) { option in
                        Button {
                            order = option
                        updateIndex()
                        if let path = bookmarks[location]?.path {
                            bookmarks[location] = Bookmark(path: path, top: nil)
                            enterRows(path)
                        }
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
                Button {
                    var copy = env.settings
                    copy.enableMetadataDisplay.toggle()
                    env.update(settings: copy)
                } label: {
                    Label(
                        effectiveMetadataEnabled ? "目录详情：开" : "目录详情：关",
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
                .accessibilityIdentifier("browser.folderDetails")
                Button {
                    withAnimation(TVTokens.Motion.panel) {
                        storedIsGrid.toggle()
                        if let path = bookmarks[location]?.path { enterRows(path) }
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
                    metadataLoader.clearAndCancel()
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
    }
    private func listContent(source: MediaSourceConfig) -> some View {
        LazyVStack(spacing: 9) {
            ForEach(visibleEntries) { item in
                libraryButton(item, source: source, grid: false)
            }
        }
        .scrollTargetLayout()
        .padding(12)
    }

    private func gridContent(source: MediaSourceConfig) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 3), spacing: 18) {
            ForEach(visibleEntries) { item in
                libraryButton(item, source: source, grid: true)
            }
        }
        .scrollTargetLayout()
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
            item.badges.prefix(3).joined(separator: "  "),
            (item.name as NSString).pathExtension.uppercased(),
            formatSize(item.size),
            subCount > 0 ? "\(subCount) 字幕" : "",
            dup.map { "版本 \($0.index)/\($0.total)" } ?? ""
        ].filter { !$0.isEmpty }.joined(separator: "   ·   ")
        let favorite = env.isFavorite(source: source.id, path: item.path)
        return Button {
            open(item, source: source, hasRichCard: rich)
        } label: {
            if grid {
                VStack(alignment: .leading, spacing: 8) {
                    if let cover, !item.isDirectory {
                        CinemaArtwork(image: cover)
                            .frame(height: 128).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        Image(systemName: item.isDirectory ? "folder.fill" : "play.circle")
                            .font(.system(size: 35)).foregroundStyle(TVTokens.Color.accent)
                            .frame(height: 56)
                    }
                    if let record {
                        TVProgressBar(progress: record.progress, height: 4)
                    }
                    Text(title).font(.system(size: 24, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(info).font(.system(size: 17)).lineLimit(1).foregroundStyle(TVTokens.Color.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
                    if favorite { Image(systemName: "heart.fill").foregroundStyle(TVTokens.Color.accent) }
                    if let record {
                        if record.progress >= 0.97 {
                            Label("已看", systemImage: "checkmark.circle")
                                .font(.system(size: 18)).foregroundStyle(TVTokens.Color.accent)
                        } else {
                            Text("\(Int(record.progress * 100))%").font(.system(size: 18, weight: .medium)).monospacedDigit()
                        }
                    }
                    Image(systemName: item.isDirectory ? "chevron.right" : (rich ? "info.circle" : "play.fill"))
                        .font(.system(size: 18)).foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .buttonStyle(TVCardButtonStyle(cornerRadius: 18, fillColor: .white.opacity(0.04), focusedScale: grid ? 1.025 : 1))
        .focused($highlightedPath, equals: item.path)
        .accessibilityIdentifier(item.path == visibleEntries.first?.path ? "browser.row" : "browser.entry")
        .id(item.path)
        .contextMenu {
            if item.isVideo {
                Button("播放") { startVideo(source, item) }
                Button(favorite ? "取消收藏" : "加入收藏") {
                    env.toggleFavorite(PlaybackRecord(sourceID: source.id, path: item.path, title: item.name,
                                                       position: 0, duration: 0))
                }
            }
        }
        .onPlayPauseCommand(perform: item.isVideo ? {
            startVideo(source, item)
        } : nil)
    }

    private func startVideo(_ source: MediaSourceConfig, _ item: VFSEntry) {
        remember(item)
        returningItem = item.path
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
                    goBack()
                }
                .tvAdaptiveGlassButtonStyle(prominent: true)
                .focused($recovery)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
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
                .focused($recovery)
                    Button("修改服务器配置", action: onOpenSourcesManager)
                        .tvAdaptiveGlassButtonStyle()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
    }

    private func open(_ entry: VFSEntry, source: MediaSourceConfig, hasRichCard: Bool = false) {
        remember(entry)
        if entry.isDirectory {
            ticket = nil
            entered = true
            metadataLoader.cancelInFlight()
            navPath.append(entry.path)
        } else if entry.isVideo {
            if hasRichCard && effectiveMetadataEnabled {
                returningItem = entry.path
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
        let destination = location
        let navigating = loadedDirectory != destination
        if navigating {
            loadedDirectory = nil
            ticket = nil
            firstVisible = nil
            metadataLoader.clearAndCancel()
            entries = []
            updateIndex()
        }
        defer { if directoryRequest == request { isLoading = false } }
        guard let source else {
            entries = []
            updateIndex()
            loadedDirectory = destination
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let provider = try await env.provider(for: source)
            let loaded = try await provider.list(path: currentPath)
            guard !Task.isCancelled, directoryRequest == request, destination == location else { return }
            entries = loaded
            loadedDirectory = destination
            updateIndex()
            if env.previewScenario == .detail && !didPreviewDetail {
                returningItem = visibleEntries.first(where: { $0.isVideo })?.path
                didPreviewDetail = true
                selectedDetailVideo = visibleEntries.first(where: { $0.isVideo })
            } else if navigating && (entered || !isAtRoot || popTarget != nil) {
                let target = popTarget
                popTarget = nil
                if visibleEntries.isEmpty { recovery = true } else { enterRows(target) }
            }
        } catch {
            guard !Task.isCancelled, directoryRequest == request, destination == location else { return }
            loadedDirectory = destination
            errorMessage = error.localizedDescription
            if !isAtRoot { recovery = true }
        }
    }

    private func historyRecord(for entry: VFSEntry, source: MediaSourceConfig) -> PlaybackRecord? {
        env.history.first { $0.sourceID == source.id && $0.path == entry.path }
    }

    private func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
