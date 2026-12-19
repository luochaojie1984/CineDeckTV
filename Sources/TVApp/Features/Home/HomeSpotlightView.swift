import SwiftUI
import NetworkVFS
import AppPreferences

/// 首页聚光灯：顶部优先呈现局域网片源与自动发现，下方紧接历史播放记录。
public struct HomeSpotlightView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var bonjour = BonjourDiscoveryService()

    public var onCinema: () -> Void
    public var onOpenSource: (MediaSourceConfig) -> Void
    public var onOpenSourcesManager: () -> Void
    public var onResumeRecord: (PlaybackRecord) -> Void
    public var onSelectBonjour: (_ host: String, _ kind: MediaSourceKind) -> Void

    public init(
        onCinema: @escaping () -> Void,
        onOpenSource: @escaping (MediaSourceConfig) -> Void,
        onOpenSourcesManager: @escaping () -> Void = {},
        onResumeRecord: @escaping (PlaybackRecord) -> Void = { _ in },
        onSelectBonjour: @escaping (String, MediaSourceKind) -> Void = { _, _ in }
    ) {
        self.onCinema = onCinema
        self.onOpenSource = onOpenSource
        self.onOpenSourcesManager = onOpenSourcesManager
        self.onResumeRecord = onResumeRecord
        self.onSelectBonjour = onSelectBonjour
    }

    @FocusState private var shelfFocus: String?
    @FocusState private var heroFocus: Bool
    @State private var returningShelf: String?
    @State private var leadID: String?
    @State private var showingDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var queue: [PlaybackRecord] {
        let available = Set(env.sources.map(\.id))
        return Array(env.history.lazy.filter { available.contains($0.sourceID) }.prefix(14))
    }

    private var featured: PlaybackRecord? {
        let records = queue
        if let leadID, let chosen = records.first(where: { $0.id == leadID }) { return chosen }
        return records.first { $0.progress < 0.97 } ?? records.first
    }

    private var shelf: [PlaybackRecord] { queue }

    private func playFromShelf(_ record: PlaybackRecord) {
        returningShelf = record.id
        onResumeRecord(record)
    }

    public var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    spotlight.focusSection()
                    if shelf.count > 1 { recentSection.focusSection() }
                    sourcesSection.focusSection()
                    if !bonjour.hosts.isEmpty || env.sources.isEmpty { bonjourSection.focusSection() }
                }
                .padding(.horizontal, 88)
                .padding(.bottom, 74)
            }
        }
        .onChange(of: shelfFocus) { _, next in
            if let next {
                withAnimation(reduced ? nil : .easeInOut(duration: 0.36)) { leadID = next }
            }
        }
        .onAppear { bonjour.start() }
        .onChange(of: env.playerClosed) { _, _ in
            if returningShelf == nil { heroFocus = true }
        }
        .onDisappear { bonjour.stop() }
        .sheet(isPresented: $showingDetails, onDismiss: {
            if let record = playAfterSheet { playAfterSheet = nil; onResumeRecord(record) }
        }) {
            if let record = featured { recordDetails(record) }
        }
    }

    private func recordDetails(_ record: PlaybackRecord) -> some View {
        Group {
            VStack(alignment: .leading, spacing: 26) {
                Text(TVTitleFormatter.cleanDisplayTitle(record.title)).font(.system(size: 46, weight: .semibold)).lineLimit(2)
                Text(record.path).font(.system(size: 21)).foregroundStyle(.secondary).lineLimit(3)
                Text("\(formatClock(record.position))  /  \(formatClock(record.duration))")
                    .font(.system(size: 24)).monospacedDigit()
                HStack(spacing: 22) {
                    Button("从头播放") {
                        let restart = PlaybackRecord(sourceID: record.sourceID, path: record.path, title: record.title,
                                                      position: 0, duration: record.duration)
                        playAfterSheet = restart
                        showingDetails = false
                    }.buttonStyle(PremiereStyle())
                    Button("返回") { showingDetails = false }.buttonStyle(PremiereStyle())
                }
            }
        }
        .padding(68)
        .onExitCommand { showingDetails = false }
    }

    @State private var playAfterSheet: PlaybackRecord?

    private var spotlight: some View {
        let record = featured
        let source = record.flatMap { current in env.sources.first { $0.id == current.sourceID } } ?? env.sources.first
        let title = record.map { TVTitleFormatter.cleanDisplayTitle($0.title) } ?? source?.name ?? "欢迎使用 CineDeck"
        let resume = env.settings.enableResumePlayback && (record?.position ?? 0) > 0
        let action = record != nil ? (resume ? "继续播放" : "播放") : (source == nil ? "连接服务器" : "浏览片库")
        return VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 18) {
                Text("CINEDECK").tracking(5).font(.system(size: 21, weight: .medium, design: .serif))
                Rectangle().frame(width: 41, height: 1)
                Text("极简模式").font(.system(size: 18, weight: .medium)).tracking(2)
                    .accessibilityIdentifier("mode.simple")
            }
            .foregroundStyle(TVTokens.Color.accent)
            Text(title)
                .font(.system(size: 65, weight: .semibold, design: .serif))
                .foregroundStyle(TVTokens.Color.ivory)
                .lineLimit(2).minimumScaleFactor(0.58).truncationMode(.middle)
                .frame(maxWidth: 1250, alignment: .leading)
                .frame(height: 146, alignment: .leading)
                .contentTransition(.opacity)
            if let record, record.duration > 0 {
                HStack(spacing: 22) {
                    Text(formatClock(record.position))
                    TVProgressBar(progress: record.progress, secondaryTint: TVTokens.Color.amber, height: 5)
                        .frame(maxWidth: 460)
                    Text(formatClock(record.duration))
                }
                .font(.system(size: 19, weight: .medium)).monospacedDigit()
                .foregroundStyle(TVTokens.Color.secondaryText)
            }
            HStack(spacing: 24) {
                Button {
                    if let record { onResumeRecord(record) }
                    else if let source { onOpenSource(source) }
                    else { onOpenSourcesManager() }
                } label: {
                    Label(action,
                          systemImage: record != nil ? "play.fill" : (source == nil ? "plus" : "folder.fill"))
                }
                .buttonStyle(PremiereStyle())
                .accessibilityLabel("\(action)，\(title)")
                .focused($heroFocus)
                .accessibilityIdentifier("home.hero")
                .onPlayPauseCommand {
                    if let record { onResumeRecord(record) }
                    else if let source { onOpenSource(source) }
                    else { onOpenSourcesManager() }
                }
                Button(action: onCinema) {
                    Label("进入影院模式", systemImage: "film.stack").lineLimit(1)
                }
                .buttonStyle(PremiereStyle())
                .accessibilityIdentifier("home.cinema")
                if let record {
                    Button { showingDetails = true } label: {
                        Label("影片信息", systemImage: "info.circle")
                    }
                    .buttonStyle(PremiereStyle())
                    Button {
                        env.toggleFavorite(record)
                    } label: {
                        let saved = env.isFavorite(source: record.sourceID, path: record.path)
                        Label(saved ? "已收藏" : "收藏", systemImage: saved ? "heart.fill" : "heart")
                    }.buttonStyle(PremiereStyle())
                    .accessibilityIdentifier("home.favorite")
                }
            }
            .padding(.top, 7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 382)
        .padding(.horizontal, 18)
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("我的存储").font(TVTokens.Typography.sectionTitle)
                Spacer()
                if env.settings.enableMetadataDisplay {
                    Text("读取共享目录里的 NFO 与封面，不影响影院模式")
                        .font(.system(size: 19)).foregroundStyle(TVTokens.Color.secondaryText).lineLimit(1)
                }
                metadataToggleButton
            }
            .padding(.horizontal, 14)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 4), spacing: 24) {
                    ForEach(env.sources) { source in
                    Button { onOpenSource(source) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Image(systemName: source.kind == .smb ? "externaldrive.connected.to.line.below.fill" : "globe")
                                    .font(.system(size: 27, weight: .medium))
                                    .foregroundStyle(TVTokens.Color.accent)
                            Spacer()
                            Text(source.name).font(.system(size: 27, weight: .semibold)).lineLimit(1)
                            Text("\(source.kind.displayName)   ·   \(source.host)")
                                .font(.system(size: 18)).lineLimit(1).foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 162)
                    }
                    .buttonStyle(TVCardButtonStyle(cornerRadius: 17))
                }
                Button { onOpenSourcesManager() } label: {
                    VStack(spacing: 16) {
                        Image(systemName: "plus").font(.system(size: 33, weight: .light))
                        Text("添加服务器").font(.system(size: 22, weight: .medium))
                    }
                        .frame(maxWidth: .infinity).frame(height: 162)
                }
                .buttonStyle(TVCardButtonStyle(cornerRadius: 17))
            }
            .padding(.horizontal, 14)
        }
    }

    private var metadataToggleButton: some View {
        let enabled = env.settings.enableMetadataDisplay
        return Button {
            var copy = env.settings
            copy.enableMetadataDisplay.toggle()
            env.update(settings: copy)
        } label: {
            Label(
                enabled ? "目录详情：开" : "目录详情：关",
                systemImage: enabled ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack"
            )
            .font(.system(size: 18, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .buttonStyle(TVPlayerOptionButtonStyle(
            isSelected: enabled,
            accentTint: enabled ? TVTokens.Color.amber : TVTokens.Color.accent,
            cornerRadius: 999
        ))
        .accessibilityIdentifier("home.folderDetails")
    }

    private var bonjourSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                sectionHeader("附近的服务器", subtitle: "自动探测同一网段内的 NAS 与共享主机", icon: "bonjour", tint: TVTokens.Color.emerald)
                if bonjour.isBrowsing {
                    ProgressView().scaleEffect(0.85)
                }
            }

            if bonjour.hosts.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 24))
                        .foregroundStyle(TVTokens.Color.emerald)
                    Text(env.previewScenario != nil
                         ? "点按发现的局域网主机可一键预填连接参数：nas-studio.local (SMB)"
                         : "正在后台扫描局域网中的 SMB 与 WebDAV 设备…")
                        .font(TVTokens.Typography.secondary)
                        .foregroundStyle(TVTokens.Color.secondaryText)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .tvGlassSurface(cornerRadius: 18, clear: true)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: TVTokens.Spacing.gridSpacing), count: 3), spacing: TVTokens.Spacing.gridSpacing) {
                    ForEach(bonjour.hosts) { item in
                        Button {
                            let targetHost = item.name.hasSuffix(".local") ? item.name : "\(item.name).local"
                            onSelectBonjour(targetHost, item.kind == "SMB" ? .smb : .webdav)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "bonjour")
                                    .font(.system(size: 28))
                                    .foregroundStyle(TVTokens.Color.emerald)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.displayName)
                                        .font(TVTokens.Typography.gridPrimary)
                                        .lineLimit(1)
                                    Text("\(item.kind) · 点按一键预填连接")
                                        .font(TVTokens.Typography.tertiary)
                                        .foregroundStyle(TVTokens.Color.secondaryText)
                                }
                                Spacer()
                            }
                            .padding(TVTokens.Spacing.cardInner)
                        }
                        .buttonStyle(TVCardButtonStyle(accentTint: TVTokens.Color.emerald))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("最近播放").font(TVTokens.Typography.sectionTitle)
                .padding(.leading, 18)
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(shelf) { record in
                        Button { playFromShelf(record) } label: {
                            Text(TVTitleFormatter.cleanDisplayTitle(record.title))
                                .font(.system(size: 25, weight: .medium))
                                .lineLimit(2).truncationMode(.middle)
                                .multilineTextAlignment(.leading)
                                .frame(width: 340, height: 76, alignment: .leading)
                                .padding(.horizontal, 24).padding(.vertical, 14)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 20, focusedScale: 1.035))
                        .accessibilityIdentifier("home.recent")
                        .focused($shelfFocus, equals: record.id)
                        .id(record.id)
                        .onPlayPauseCommand { playFromShelf(record) }
                        .contextMenu {
                            Button(env.isFavorite(source: record.sourceID, path: record.path) ? "取消收藏" : "加入收藏") {
                                env.toggleFavorite(record)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 21)
            }
            .onChange(of: env.playerClosed) { _, _ in
                guard let id = returningShelf else { return }
                proxy.scrollTo(id, anchor: .leading)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    shelfFocus = id
                    returningShelf = nil
                }
            }
            }
        }
    }

    private func sectionHeader(_ title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TVTokens.Typography.sectionTitle)
                Text(subtitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(TVTokens.Color.tertiaryText)
            }
        }
    }

    private func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
