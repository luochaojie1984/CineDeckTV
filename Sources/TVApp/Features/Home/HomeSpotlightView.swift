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
                VStack(alignment: .leading, spacing: 18) {
                    spotlight.focusSection()
                    HStack(alignment: .top, spacing: 22) {
                        if !shelf.isEmpty {
                            recentSection.focusSection()
                            sourcesSection.frame(width: 486).focusSection()
                        } else {
                            sourcesSection.focusSection()
                        }
                    }
                    if !bonjour.hosts.isEmpty || env.sources.isEmpty { bonjourSection.focusSection() }
                }
                .padding(.horizontal, 90)
                .padding(.top, 12).padding(.bottom, 52)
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
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                StageCaption("SCREENING STAGE   ·   " + (source?.name ?? "私人放映厅"))
                    .accessibilityIdentifier("mode.simple")
                Spacer()
                if let record {
                    let ext = (record.path as NSString).pathExtension.uppercased()
                    if !ext.isEmpty && ext.count <= 8 {
                        Text(ext).font(.system(size: 18, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            Text(title)
                .font(.system(size: 59, weight: .bold))
                .foregroundStyle(TVTokens.Color.ivory)
                .lineLimit(2).minimumScaleFactor(0.65).truncationMode(.middle)
                .frame(maxWidth: 1450, alignment: .leading)
                .contentTransition(.opacity)
            if let record, record.duration > 0 {
                HStack(spacing: 18) {
                    Text("还剩  " + formatClock(max(0, record.duration - record.position)))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(TVTokens.Color.accent)
                    TVProgressBar(progress: record.progress, tint: Color(stageHex: env.settings.scrubBarColorHex),
                                  secondaryTint: Color(stageHex: env.settings.scrubBarColorHex), height: 6)
                        .frame(width: 420)
                    Text(formatClock(record.position) + "   /   " + formatClock(record.duration))
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(TVTokens.Color.secondaryText)
                }.monospacedDigit()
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
        .padding(.horizontal, 48)
        .frame(height: 534)
        .background(StagePanel(radius: 21))
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                StageCaption("我的存储")
                Spacer()
                metadataToggleButton
            }.frame(height: 46)
            ForEach(env.sources) { source in
                Button { onOpenSource(source) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(source.name).font(.system(size: 23, weight: .semibold)).lineLimit(1)
                        Text("\(source.kind.displayName)   ·   \(source.host)  \(source.sharePath)")
                            .font(.system(size: 17)).foregroundStyle(TVTokens.Color.secondaryText)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 86)
                }
                .buttonStyle(TVCardButtonStyle(cornerRadius: 16, focusedScale: 1.015))
            }
            Button { onOpenSourcesManager() } label: {
                Label("添加服务器", systemImage: "plus").font(TVTokens.Typography.button)
                    .frame(maxWidth: .infinity).frame(height: 68)
            }.buttonStyle(TVCardButtonStyle(cornerRadius: 16, focusedScale: 1.015))
        }
        .padding(.horizontal, 7)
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
            StageCaption("最近播放   ·   \(shelf.count)").frame(height: 46).padding(.leading, 10)
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                    ForEach(shelf) { record in
                        Button { playFromShelf(record) } label: {
                                ScreeningTile(record: record, compact: true)
                                    .containerRelativeFrame(.horizontal, count: 4, span: 1, spacing: 16)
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
                    .padding(.vertical, 12)
            }
                .contentMargins(.horizontal, 10, for: .scrollContent)
                .frame(height: 204)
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
