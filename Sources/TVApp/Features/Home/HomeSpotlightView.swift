import SwiftUI
import NetworkVFS
import AppPreferences

/// 首页聚光灯：顶部优先呈现局域网片源与自动发现，下方紧接历史播放记录。
public struct HomeSpotlightView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var bonjour = BonjourDiscoveryService()

    public var onOpenSource: (MediaSourceConfig) -> Void
    public var onOpenSourcesManager: () -> Void
    public var onResumeRecord: (PlaybackRecord) -> Void
    public var onSelectBonjour: (_ host: String, _ kind: MediaSourceKind) -> Void

    public init(
        onOpenSource: @escaping (MediaSourceConfig) -> Void,
        onOpenSourcesManager: @escaping () -> Void = {},
        onResumeRecord: @escaping (PlaybackRecord) -> Void = { _ in },
        onSelectBonjour: @escaping (String, MediaSourceKind) -> Void = { _, _ in }
    ) {
        self.onOpenSource = onOpenSource
        self.onOpenSourcesManager = onOpenSourcesManager
        self.onResumeRecord = onResumeRecord
        self.onSelectBonjour = onSelectBonjour
    }

    @FocusState private var shelfFocus: String?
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

    private var shelf: [PlaybackRecord] {
        let items = queue
        let initial = items.first { $0.progress < 0.97 } ?? items.first
        if items.count > 1, let initial {
            return items.filter { $0.id != initial.id } + [initial]
        }
        return items
    }

    private func artwork(_ record: PlaybackRecord?) -> UIImage? {
        guard env.settings.enableMetadataDisplay else { return nil }
        return ReelMemory.image(record)
    }

    private func backdrop(_ record: PlaybackRecord?) -> String {
        guard let record else { return "Shore" }
        if env.previewScenario == .home,
           let i = env.history.firstIndex(where: { $0.id == record.id }), i < 6 {
            return ["Shore", "NightTrain", "Lightwell", "Fjord", "Piano", "Winter"][i]
        }
        let covers = ["NightTrain", "Lightwell", "Fjord", "Piano", "Winter"]
        let index = record.path.utf8.reduce(0) { ($0 + Int($1)) % covers.count }
        return record.id == queue.first?.id ? "Shore" : covers[index]
    }

    private func art(_ record: PlaybackRecord?) -> some View {
        GeometryReader { geo in
            Group {
                if let cover = artwork(record) {
                    Image(uiImage: cover).resizable()
                } else {
                    Image(backdrop(record)).resizable()
                }
            }
            .scaledToFill()
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            art(featured)
                .id(featured?.id)
                .transition(.opacity)
                .animation(reduced ? nil : .easeInOut(duration: 0.45), value: featured?.id)
                .ignoresSafeArea()
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.22), .black.opacity(0.32), .black.opacity(0.94)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                    LinearGradient(colors: [.black.opacity(0.61), .clear],
                                   startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    spotlight.focusSection()
                    if !shelf.isEmpty { recentSection.focusSection() }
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
        .onDisappear { bonjour.stop() }
        .sheet(isPresented: $showingDetails, onDismiss: {
            if let record = playAfterSheet { playAfterSheet = nil; onResumeRecord(record) }
        }) {
            if let record = featured { recordDetails(record) }
        }
    }

    private func recordDetails(_ record: PlaybackRecord) -> some View {
        HStack(spacing: 56) {
            art(record).frame(width: 368, height: 520)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            VStack(alignment: .leading, spacing: 26) {
                Text(CinemaName.title(record.title)).font(.system(size: 46, weight: .semibold)).lineLimit(2)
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
        let title = record.map { CinemaName.title($0.title) } ?? source?.name ?? "CineDeck 影院"
        let resume = env.settings.enableResumePlayback && (record?.position ?? 0) > 0
        let action = record != nil ? (resume ? "继续播放" : "播放") : (source == nil ? "连接服务器" : "浏览片库")
        return VStack(alignment: .leading, spacing: 16) {
            Spacer(minLength: 20)
            HStack(spacing: 15) {
                if let record {
                    let video = VFSEntry(path: record.path, name: (record.path as NSString).lastPathComponent,
                                         isDirectory: false, size: 0, modifiedAt: nil)
                    VideoBadgeRow(video.badges, maxCount: 4)
                    Text(formatClock(record.duration)).monospacedDigit()
                } else {
                    Text("CINEDECK").tracking(5)
                    if let source { Text("·    \(source.kind.displayName)") }
                }
            }
            .font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            Text(title)
                .font(.system(size: 62, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.62)
                .frame(maxWidth: 1010, alignment: .leading)
            if env.previewScenario == .home && leadID == nil {
                Text("冰岛南部冬末退潮时分，沉默的摄影师沿着黑沙滩向北独行。")
                    .font(.system(size: 23)).foregroundStyle(.white.opacity(0.74))
            } else {
                Text(record.map { "\(source?.name ?? "")   ·   剩余 \(Int(max(1, $0.remaining / 60))) 分钟" }
                     ?? (source == nil ? "连接局域网中的 SMB 或 WebDAV 共享。" : "在大屏幕上浏览你的私人收藏。"))
                    .font(.system(size: 23)).foregroundStyle(.white.opacity(0.74)).lineLimit(1)
            }
            HStack(spacing: 24) {
                Button {
                    if let record { onResumeRecord(record) }
                    else if let source { onOpenSource(source) }
                    else { onOpenSourcesManager() }
                } label: {
                    Label(resume ? "\(action)  ·  \(formatClock(record?.position ?? 0))" : action,
                          systemImage: record != nil ? "play.fill" : (source == nil ? "plus" : "folder.fill"))
                }
                .buttonStyle(PremiereStyle())
                .accessibilityLabel("\(action)，\(title)")
                .accessibilityIdentifier("home.hero")
                if record != nil {
                    Button { showingDetails = true } label: {
                        Label("影片信息", systemImage: "info.circle")
                    }
                    .buttonStyle(PremiereStyle())
                }
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 422)
        .padding(.horizontal, 18)
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("我的片库").font(TVTokens.Typography.sectionTitle)
                Spacer()
                metadataToggleButton
            }
            .padding(.horizontal, 14)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 4), spacing: 24) {
                ForEach(Array(env.sources.enumerated()), id: \.element.id) { index, source in
                    Button { onOpenSource(source) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Image(systemName: source.kind == .smb ? "externaldrive.connected.to.line.below.fill" : "globe")
                                .font(.system(size: 30, weight: .medium))
                            Spacer()
                            Text(source.name).font(.system(size: 27, weight: .semibold)).lineLimit(1)
                            Text("\(source.kind.displayName)   ·   \(source.host)")
                                .font(.system(size: 18)).lineLimit(1).foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 188)
                        .background {
                            CinemaArtwork(tile: (index + 2) % 4)
                                .overlay(LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.81)],
                                                        startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .buttonStyle(TVCardButtonStyle(cornerRadius: 17))
                }
                Button { onOpenSourcesManager() } label: {
                    VStack(spacing: 16) {
                        Image(systemName: "plus").font(.system(size: 33, weight: .light))
                        Text("添加服务器").font(.system(size: 22, weight: .medium))
                    }
                    .frame(maxWidth: .infinity).frame(height: 188)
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
                enabled ? "影片详情：开" : "影片详情：关",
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
            Text("继续观看").font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(0.78)).padding(.leading, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(Array(shelf.enumerated()), id: \.element.id) { i, record in
                        Button { onResumeRecord(record) } label: {
                            ZStack(alignment: .bottomLeading) {
                                art(record)
                                LinearGradient(colors: [.clear, .black.opacity(0.83)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(CinemaName.title(record.title))
                                        .font(.system(size: i == 0 ? 25 : 18, weight: .semibold)).lineLimit(2)
                                    if i == 0 {
                                        TVProgressBar(progress: record.progress, tint: .white, secondaryTint: .white, height: 4)
                                        Text("剩余 \(Int(max(1, record.remaining / 60))) 分钟")
                                            .font(.system(size: 17)).foregroundStyle(.white.opacity(0.8))
                                    }
                                }
                                .padding(i == 0 ? 25 : 16)
                            }
                            .frame(width: i == 0 ? 512 : 192, height: 288)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 17, focusedScale: 1.05))
                        .focused($shelfFocus, equals: record.id)
                        .onPlayPauseCommand { onResumeRecord(record) }
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 21)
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
