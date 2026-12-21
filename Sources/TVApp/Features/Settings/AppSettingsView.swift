import SwiftUI
import AppPreferences

/// 偏好设置工坊：双栏 Apple TV 4K 液态玻璃控制台（左栏分类导航 + 右栏分组卡片与实时快进胶囊预览，零截断零溢出）。
public struct AppSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage("cinedeck.quietUI") private var quietUI = false
    @State private var selectedCategory: SettingsCategory = .playback

    private let onBack: () -> Void
    @FocusState private var categoryFocus: SettingsCategory?
    public init(onBack: @escaping () -> Void = {}) { self.onBack = onBack }

    public enum SettingsCategory: String, CaseIterable, Identifiable {
        case playback
        case scrubbing
        case appearance
        case storage

        public var id: String { rawValue }

        var title: String {
            switch self {
            case .playback: return "播放与解码"
            case .scrubbing: return "快进与遥控"
            case .appearance: return "画面与动效"
            case .storage: return "缓存与片库"
            }
        }

        var subtitle: String {
            switch self {
            case .playback: return "四引擎、硬解与变速曲线"
            case .scrubbing: return "短按、长按与 Siri 触控"
            case .appearance: return "进度条颜色与画面比例"
            case .storage: return "192 MB 上限与续播策略"
            }
        }

        var icon: String {
            switch self {
            case .playback: return "cpu.fill"
            case .scrubbing: return "forward.fill"
            case .appearance: return "sparkles"
            case .storage: return "externaldrive.fill"
            }
        }

        var tint: Color {
            switch self {
            case .playback: return TVTokens.Color.accent
            case .scrubbing: return TVTokens.Color.amber
            case .appearance: return TVTokens.Color.violet
            case .storage: return TVTokens.Color.emerald
            }
        }
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                StageCaption("全局设置").padding(.leading, 10)
                ForEach(SettingsCategory.allCases) { category in
                    Button { selectedCategory = category } label: {
                        HStack {
                            Label(category.title, systemImage: category.icon)
                                .font(.system(size: 24, weight: .semibold)).lineLimit(1)
                            Spacer()
                            if selectedCategory == category {
                                Circle().fill(TVTokens.Color.accent).frame(width: 10, height: 10)
                            }
                        }
                        .padding(.horizontal, 22).frame(height: 76)
                    }
                    .buttonStyle(TVCardButtonStyle(cornerRadius: 15,
                        fillColor: selectedCategory == category ? TVTokens.Color.accent.opacity(0.14) : TVTokens.Color.cardSurface,
                        focusedScale: 1.015))
                    .focused($categoryFocus, equals: category)
                    .accessibilityIdentifier("settings.category")
                }
                Spacer()
                Text("CINEDECK  ·  " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                    .font(.system(size: 17, weight: .medium)).tracking(2)
                    .foregroundStyle(TVTokens.Color.tertiaryText)
            }
            .frame(width: 470)
            .focusSection()
            .onChange(of: categoryFocus) { _, category in
                if let category { selectedCategory = category }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    categoryDetailContent
                }
                .padding(29)
            }
            .id(selectedCategory)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StagePanel())
            .focusSection()
        }
        .padding(.horizontal, 90)
        .padding(.vertical, 20)
        .onExitCommand {
            if categoryFocus == nil { categoryFocus = selectedCategory }
            else { onBack() }
        }
    }

    @ViewBuilder
    private var categoryDetailContent: some View {
        switch selectedCategory {
        case .playback:
            settingCard(title: "播放内核", subtitle: "默认 KSPlayer，MPV 可单独选择；播放时可保留进度切换。") {
                gridChoices(
                    items: AppSettings.EnginePreference.allCases.map { ($0, $0.displayName) },
                    columns: 3,
                    selected: env.settings.enginePreference,
                    tint: TVTokens.Color.accent
                ) { value in
                    env.update(settings: mutated { $0.enginePreference = value })
                }
            }

            settingCard(title: "视频解码方式", subtitle: "推荐使用自动，4K HEVC/H.264 优先走 VideoToolbox 硬解零拷贝") {
                gridChoices(
                    items: AppSettings.DecodePreference.allCases.map { ($0, $0.displayName) },
                    columns: 3,
                    selected: env.settings.decodePreference,
                    tint: TVTokens.Color.emerald
                ) { value in
                    env.update(settings: mutated { $0.decodePreference = value })
                }
            }

            settingCard(title: "快进变速曲线（实时画面同步）", subtitle: "极速档约两秒达到目标 240×，松开按已显示画面定位") {
                gridChoices(
                    items: AppSettings.ScrubMode.allCases.map { ($0, $0.displayName) },
                    columns: 3,
                    selected: env.settings.scrubMode,
                    tint: TVTokens.Color.amber
                ) { value in
                    env.update(settings: mutated { $0.scrubMode = value })
                }
            }

            liveCapsulePreviewCard

        case .scrubbing:
            settingCard(title: "短按左右键行为", subtitle: "点按方向键直接定长跳秒，或切换至类似机顶盒的多级倍速穿梭") {
                gridChoices(
                    items: AppSettings.ShortPressSeekBehavior.allCases.map { ($0, $0.displayName) },
                    columns: 2,
                    selected: env.settings.shortPressSeekBehavior,
                    tint: TVTokens.Color.amber
                ) { value in
                    env.update(settings: mutated { $0.shortPressSeekBehavior = value })
                }
            }

            settingCard(title: "短按单次跳秒步长", subtitle: "连点可无缝累加，适合跳过片头或精彩回放") {
                gridChoices(
                    items: [(5.0, "5 秒"), (10.0, "10 秒"), (15.0, "15 秒"), (30.0, "30 秒"), (60.0, "60 秒")],
                    columns: 3,
                    selected: env.settings.shortSeekSeconds,
                    tint: TVTokens.Color.accent
                ) { value in
                    env.update(settings: mutated { $0.shortSeekSeconds = value })
                }
            }

            settingCard(title: "长按快进模式与触控板", subtitle: "支持关键帧实时出画或 3x 连续变速播放") {
                VStack(alignment: .leading, spacing: 14) {
                    gridChoices(
                        items: AppSettings.LongPressSeekMode.allCases.map { ($0, $0.displayName) },
                        columns: 2,
                        selected: env.settings.longPressSeekMode,
                        tint: TVTokens.Color.violet
                    ) { value in
                        env.update(settings: mutated { $0.longPressSeekMode = value })
                    }
                    gridChoices(
                        items: [(true, "触控板划屏快进：开启"), (false, "触控板划屏快进：关闭")],
                        columns: 2,
                        selected: env.settings.enableTouchpadScrub,
                        tint: TVTokens.Color.emerald
                    ) { value in
                        env.update(settings: mutated { $0.enableTouchpadScrub = value })
                    }
                }
            }

        case .appearance:
            settingCard(title: "进度条高亮色", subtitle: "快进快退使用底部居中的悬浮玻璃胶囊，按返回键可取消") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                    ForEach(AppSettings.ScrubBarColorPreset.allCases, id: \.self) { preset in
                        let selected = env.settings.scrubBarColorHex.caseInsensitiveCompare(preset.rawValue) == .orderedSame
                        let chipColor = Color(cdHex: preset.rawValue)
                        Button {
                            env.update(settings: mutated { $0.scrubBarColorHex = preset.rawValue })
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(chipColor)
                                    .frame(width: 14, height: 14)
                                    .shadow(color: chipColor.opacity(0.75), radius: 5)
                                Text(preset.displayName)
                                    .font(.system(size: 20, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 20)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(TVPlayerOptionButtonStyle(isSelected: selected,
                                                              accentTint: chipColor, cornerRadius: 18))
                    }
                }
            }

            liveCapsulePreviewCard

            settingCard(title: "默认画面比例", subtitle: "保持电影原始宽高比，或裁切填充整张电视屏幕") {
                gridChoices(
                    items: AppSettings.ScalingPreference.allCases.map { ($0, $0.displayName) },
                    columns: 3,
                    selected: env.settings.scalingPreference,
                    tint: TVTokens.Color.accent
                ) { value in
                    env.update(settings: mutated { $0.scalingPreference = value })
                }
            }

        case .storage:
            settingCard(title: "内存预读缓存上限", subtitle: "严格遵循 Apple TV Jetsam <= 192 MB 安全保护，头尾 moov 永久钉住") {
                gridChoices(
                    items: [48, 96, 144, 192].map { ($0, "\($0) MB") },
                    columns: 4,
                    selected: env.settings.cacheMegabytes,
                    tint: TVTokens.Color.emerald
                ) { value in
                    env.update(settings: mutated { $0.cacheMegabytes = value })
                }
            }

            settingCard(title: "连续观影与智能记忆", subtitle: "剧集连播、历史断点续播与简体中文字幕优先匹配") {
                VStack(alignment: .leading, spacing: 14) {
                    gridChoices(
                        items: [(false, "界面音效：开"), (true, "界面音效：关")],
                    columns: 2,
                    selected: quietUI,
                    tint: TVTokens.Color.accent
                ) { quietUI = $0 }
                gridChoices(
                    items: [(true, "同剧顺序连播：开"), (false, "同剧顺序连播：关")],
                        columns: 2,
                        selected: env.settings.autoPlayNextEpisode,
                        tint: TVTokens.Color.accent
                    ) { value in
                        env.update(settings: mutated { $0.autoPlayNextEpisode = value })
                    }
                    gridChoices(
                        items: [(true, "记忆断点续播：开"), (false, "记忆断点续播：关")],
                        columns: 2,
                        selected: env.settings.enableResumePlayback,
                        tint: TVTokens.Color.amber
                    ) { value in
                        env.update(settings: mutated { $0.enableResumePlayback = value })
                    }
                    gridChoices(
                        items: [(true, "优先匹配简中字幕：开"), (false, "优先匹配简中字幕：关")],
                        columns: 2,
                        selected: env.settings.preferSimplifiedChineseSubtitle,
                        tint: TVTokens.Color.violet
                    ) { value in
                        env.update(settings: mutated { $0.preferSimplifiedChineseSubtitle = value })
                    }
                }
            }
        }
    }

    private var liveCapsulePreviewCard: some View {
        let barColor = Color(cdHex: env.settings.scrubBarColorHex)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("居中悬浮液态玻璃胶囊 · 实时预览", systemImage: "rectangle.and.hand.point.up.left.filled")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                Text(currentColorPresetName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(barColor)
            }

            HStack {
                Spacer()
                HStack(spacing: 16) {
                    Text(">>> 16x")
                        .font(.system(size: 24, weight: .heavy, design: .monospaced))
                        .foregroundStyle(barColor)
                    Text("+02:18")
                        .font(.system(size: 19, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TVTokens.Color.secondaryText)
                    Text("01:08:40")
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22)).frame(width: 340, height: 7)
                        Capsule()
                            .fill(LinearGradient(colors: [barColor, barColor.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: 138, height: 7)
                            .shadow(color: barColor.opacity(0.65), radius: 6)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.white)
                            .frame(width: 3, height: 12)
                            .offset(x: 137)
                    }
                    Text("02:49:00")
                        .font(.system(size: 19, weight: .medium, design: .monospaced))
                        .foregroundStyle(TVTokens.Color.secondaryText)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 15)
                .classicPlayerGlass(cornerRadius: TVTokens.Radius.capsule, clear: false)
                Spacer()
            }
        }
        .padding(26)
        .classicPlayerGlass(cornerRadius: TVTokens.Radius.panel, clear: false, tint: barColor.opacity(0.06))
        .focusSection()
    }

    private func settingCard<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 23, weight: .semibold)).foregroundStyle(TVTokens.Color.accent)
                Text(subtitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(TVTokens.Color.secondaryText)
            }
            content()
        }
        .padding(.horizontal, 7).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func gridChoices<T: Hashable>(
        items: [(T, String)],
        columns: Int,
        selected: T,
        tint: Color,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        AdaptiveGlassContainer(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 14) {
                ForEach(Array(items.enumerated()), id: \.offset) { entry in
                    let isSelected = entry.element.0 == selected
                    Button {
                        onSelect(entry.element.0)
                    } label: {
                        HStack(spacing: 8) {
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            Text(entry.element.1)
                                .font(.system(size: 20, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.86)
                        }
                        .padding(.horizontal, 16)
                    .padding(.vertical, 15)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(TVPlayerOptionButtonStyle(isSelected: isSelected,
                                                      accentTint: tint, cornerRadius: 48))
                    .accessibilityIdentifier("settings.choice")
                }
            }
        }
    }

    private var currentColorPresetName: String {
        AppSettings.ScrubBarColorPreset.allCases
            .first(where: { $0.rawValue.caseInsensitiveCompare(env.settings.scrubBarColorHex) == .orderedSame })?
            .displayName ?? "极光蓝"
    }

    private func mutated(_ transform: (inout AppSettings) -> Void) -> AppSettings {
        var copy = env.settings
        transform(&copy)
        return copy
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
