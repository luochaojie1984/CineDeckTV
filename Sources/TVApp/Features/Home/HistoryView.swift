import SwiftUI
import NetworkVFS
import AppPreferences

/// 观看历史与续播管理页面：液态玻璃时间线卡片 + 渐变续播进度。
public struct HistoryView: View {
    @EnvironmentObject private var env: AppEnvironment
    public var onResumeRecord: (PlaybackRecord) -> Void
    public var onOpenSource: (MediaSourceConfig) -> Void

    private let favorites: Bool
    @State private var confirmClear = false
    @State private var returningID: String?
    @FocusState private var rowFocus: String?

    private var records: [PlaybackRecord] {
        guard favorites else { return env.history }
        let progress = Dictionary(env.history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return env.favorites.map { progress[$0.id] ?? $0 }
    }
    private func play(_ record: PlaybackRecord) {
        returningID = record.id
        onResumeRecord(record)
    }

    public init(favorites: Bool = false,
        onResumeRecord: @escaping (PlaybackRecord) -> Void,
        onOpenSource: @escaping (MediaSourceConfig) -> Void
    ) {
        self.favorites = favorites
        self.onResumeRecord = onResumeRecord
        self.onOpenSource = onOpenSource
    }

    public var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        StageCaption(favorites ? "FAVORITES   ·   我的收藏" : "WATCH HISTORY   ·   观看历史")
                        Text(favorites ? "\(records.count) 项   ·   长按影片可取消收藏" : "按时间排列   ·   \(records.count) 条记录")
                            .font(TVTokens.Typography.secondary)
                            .foregroundStyle(TVTokens.Color.secondaryText)
                    }
                    Spacer()
                    if !favorites && !env.history.isEmpty {
                        AdaptiveGlassContainer(spacing: 12) {
                            Button(role: .destructive) {
                                confirmClear = true
                            } label: {
                                Label("清空历史", systemImage: "trash")
                                    .font(TVTokens.Typography.button)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 12)
                            }
                            .tvAdaptiveGlassButtonStyle()
                        }
                    }
                }
                .focusSection()

                if records.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: favorites ? "heart" : "film.stack")
                            .font(.system(size: 56))
                            .foregroundStyle(TVTokens.Color.accent)
                        Text(favorites ? "还没有收藏" : "还没有观看记录")
                            .font(TVTokens.Typography.sectionTitle)
                        Text(favorites ? "在片库或历史中长按影片，选择「加入收藏」。" : "从片库播放影片后，进度会保存在本机。")
                            .font(TVTokens.Typography.secondary)
                            .foregroundStyle(TVTokens.Color.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(60)
                    .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
                } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3), spacing: 22) {
                        ForEach(records) { record in
                            Button { play(record) } label: {
                                    ScreeningTile(record: record,
                                                  detail: env.sources.first { $0.id == record.sourceID }?.name ?? "文件源不可用",
                                                  favorite: favorites)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 21, fillColor: TVTokens.Color.cardSurface, focusedScale: 1.02))
                            .focused($rowFocus, equals: record.id)
                            .accessibilityIdentifier(favorites ? "favorites.play" : "history.resume")
                            .id(record.id)
                            .onPlayPauseCommand { play(record) }
                            .contextMenu {
                                Button(env.isFavorite(source: record.sourceID, path: record.path) ? "取消收藏" : "加入收藏") {
                                        let previous = records
                                        env.toggleFavorite(record)
                                        if favorites, let index = previous.firstIndex(where: { $0.id == record.id }) {
                                            let remaining = records
                                            if !remaining.isEmpty {
                                                let target = remaining[min(index, remaining.count - 1)].id
                                                proxy.scrollTo(target, anchor: .center)
                                                Task { @MainActor in
                                                    await Task.yield()
                                                    if records.contains(where: { $0.id == target }) { rowFocus = target }
                                                }
                                            }
                                        }
                                }
                            }
                    }
                }
                .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .focusSection()
                }
            }
                .padding(.horizontal, 82)
                .padding(.vertical, 20)
        }
        .onChange(of: env.playerClosed) { _, _ in
            guard let id = returningID, records.contains(where: { $0.id == id }) else { return }
            returningID = nil
            proxy.scrollTo(id, anchor: .center)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                rowFocus = id
            }
        }
        }
        .confirmationDialog("确定清空全部观看历史吗？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空全部历史", role: .destructive) {
                env.clearHistory()
            }
            Button("取消", role: .cancel) {}
        }
    }

}
