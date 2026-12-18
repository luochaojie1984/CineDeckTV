import SwiftUI
import NetworkVFS
import AppPreferences

/// 观看历史与续播管理页面：液态玻璃时间线卡片 + 渐变续播进度。
public struct HistoryView: View {
    @EnvironmentObject private var env: AppEnvironment
    public var onResumeRecord: (PlaybackRecord) -> Void
    public var onOpenSource: (MediaSourceConfig) -> Void

    @State private var confirmClear = false

    public init(
        onResumeRecord: @escaping (PlaybackRecord) -> Void,
        onOpenSource: @escaping (MediaSourceConfig) -> Void
    ) {
        self.onResumeRecord = onResumeRecord
        self.onOpenSource = onOpenSource
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("观看历史")
                            .font(TVTokens.Typography.pageTitle)
                        Text("选择影片，从上次停下的位置继续。")
                            .font(TVTokens.Typography.secondary)
                            .foregroundStyle(TVTokens.Color.secondaryText)
                    }
                    Spacer()
                    if !env.history.isEmpty {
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

                if env.history.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 56))
                            .foregroundStyle(TVTokens.Color.accent)
                        Text("还没有观看记录")
                            .font(TVTokens.Typography.sectionTitle)
                        Text("从「片库」任意打开一段影片后，播放进度会自动保存在本地。")
                            .font(TVTokens.Typography.secondary)
                            .foregroundStyle(TVTokens.Color.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(60)
                    .tvGlassSurface(cornerRadius: TVTokens.Radius.panel)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 4), spacing: 28) {
                    ForEach(env.history) { record in
                        Button { onResumeRecord(record) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                ScreeningTile(record: record, image: env.settings.enableMetadataDisplay ? ReelMemory.image(record) : nil)
                                Text("\(formatClock(record.position))   /   \(formatClock(record.duration))")
                                    .font(.system(size: 18)).monospacedDigit()
                                    .foregroundStyle(TVTokens.Color.secondaryText)
                                    .padding(.leading, 12).padding(.bottom, 10)
                            }
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 21, fillColor: .clear))
                        .accessibilityIdentifier("history.resume")
                        .onPlayPauseCommand { onResumeRecord(record) }
                    }
                }
                .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .focusSection()
                }
            }
            .padding(.horizontal, TVTokens.Spacing.pageHorizontal)
            .padding(.vertical, 32)
        }
        .confirmationDialog("确定清空全部观看历史吗？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空全部历史", role: .destructive) {
                env.clearHistory()
            }
            Button("取消", role: .cancel) {}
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
