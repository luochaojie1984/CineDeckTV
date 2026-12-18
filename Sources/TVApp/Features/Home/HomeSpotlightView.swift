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

    public var body: some View {
        ZStack(alignment: .top) {
            Color(white: 0.023).ignoresSafeArea()
            GeometryReader { geo in
                CinemaArtwork(image: env.settings.enableMetadataDisplay ? ReelMemory.image(featured) : nil)
                    .frame(width: geo.size.width, height: geo.size.height * 0.81)
                    .overlay(LinearGradient(colors: [.black.opacity(0.71), .black.opacity(0.35), .clear],
                                            startPoint: .leading, endPoint: .trailing))
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0.54),
                                                   .init(color: .clear, location: 0.99)],
                                         startPoint: .top, endPoint: .bottom))
            }
            .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    spotlight.focusSection()
                    if !recent.isEmpty { recentSection.focusSection() }
                    sourcesSection.focusSection()
                    if !bonjour.hosts.isEmpty || env.sources.isEmpty { bonjourSection.focusSection() }
                }
                .padding(.horizontal, 38)
                .padding(.bottom, 70)
            }
        }
        .onAppear { bonjour.start() }
        .onDisappear { bonjour.stop() }
    }

    private var recent: [PlaybackRecord] {
        let heroID = featured?.id
        let available = Set(env.sources.map(\.id))
        return Array(env.history.lazy.filter { $0.id != heroID && available.contains($0.sourceID) }.prefix(10))
    }

    private var featured: PlaybackRecord? {
        guard env.settings.enableResumePlayback else { return nil }
        return env.history.first { record in
            record.position > 0 && record.progress < 0.97 &&
            env.sources.contains { $0.id == record.sourceID }
        }
    }

    private var spotlight: some View {
        let record = featured
        let source = env.sources.first
        let title = record.map { CinemaName.title($0.title) } ?? source?.name ?? "私人影院"
        let action = record != nil ? "继续播放" : (source == nil ? "连接服务器" : "浏览片库")
        return VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 8)
            HStack(spacing: 14) {
                Image(systemName: "play.fill").font(.system(size: 16, weight: .bold))
                Text("CINEDECK").tracking(6).font(.system(size: 20, weight: .bold))
            }
            .foregroundStyle(TVTokens.Color.accent)
            Text(title)
                .font(.system(size: 84, weight: .bold))
                .lineLimit(2).minimumScaleFactor(0.56)
                .frame(maxWidth: 960, alignment: .leading)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            if let record {
                HStack(spacing: 18) {
                    TVProgressBar(progress: record.progress, tint: .white, secondaryTint: .white, height: 5)
                        .frame(width: 216)
                    Text("\(formatClock(record.position))   /   \(formatClock(record.duration))").monospacedDigit()
                    Text("剩余 \(Int(max(1, record.remaining / 60))) 分钟")
                }
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
            } else {
                Text(source == nil ? "连接你的 NAS，在大屏幕上放映。" : "从共享目录中挑选今晚的电影。")
                    .font(.system(size: 25)).foregroundStyle(.white.opacity(0.78))
            }
            Button {
                if let record { onResumeRecord(record) }
                else if let source { onOpenSource(source) }
                else { onOpenSourcesManager() }
            } label: {
                Label(action, systemImage: record != nil ? "play.fill" : (source == nil ? "plus" : "folder.fill"))
            }
            .buttonStyle(PremiereStyle())
            .accessibilityLabel("\(action)，\(title)")
            .accessibilityIdentifier("home.hero")
            .padding(.top, 16)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 438)
        .padding(.horizontal, 14)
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
            Text("接着看").font(TVTokens.Typography.sectionTitle).padding(.leading, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 22) {
                    ForEach(recent) { record in
                        Button { onResumeRecord(record) } label: {
                            ScreeningTile(record: record, image: env.settings.enableMetadataDisplay ? ReelMemory.image(record) : nil)
                                .frame(width: 392)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 21, fillColor: .clear))
                        .onPlayPauseCommand { onResumeRecord(record) }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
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
