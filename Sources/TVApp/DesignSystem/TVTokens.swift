import SwiftUI

/// 10-foot 设计令牌（基准 1920x1080）：多层次影院配色、液态玻璃极光环境光效与媒体主题映射。
public enum TVTokens {
    public enum Spacing {
        public static let pageHorizontal: CGFloat = 56
        public static let browserHorizontal: CGFloat = 56
        public static let sectionVertical: CGFloat = 34
        public static let gridSpacing: CGFloat = 24
        public static let cardInner: CGFloat = 20
    }

    public enum Radius {
        public static let card: CGFloat = 22
        public static let iconBlock: CGFloat = 16
        public static let gridIconBlock: CGFloat = 18
        public static let capsule: CGFloat = 30
        public static let panel: CGFloat = 28
    }

    public enum Typography {
        public static let pageTitle = Font.system(size: 46, weight: .semibold)
        public static let sectionTitle = Font.system(size: 30, weight: .semibold)
        public static let directoryTitle = Font.system(size: 32, weight: .medium)
        public static let listPrimary = Font.system(size: 28, weight: .semibold)
        public static let gridPrimary = Font.system(size: 25, weight: .bold)
        public static let secondary = Font.system(size: 21, weight: .medium)
        public static let tertiary = Font.system(size: 18, weight: .medium)
        public static let button = Font.system(size: 22, weight: .semibold)
        public static let heroTitle = Font.system(size: 42, weight: .heavy, design: .rounded)
    }

    public enum Size {
        public static let capsuleHeight: CGFloat = 56
        public static let toolbarHeight: CGFloat = 88
        public static let listIcon: CGFloat = 62
        public static let gridIcon: CGFloat = 68
        public static let gridCardHeight: CGFloat = 250
        public static let heroHeight: CGFloat = 410
        public static let drawerWidth: CGFloat = 640
        public static let summaryBarHeight: CGFloat = 48
    }

    public enum Color {
        public static let backgroundTop = SwiftUI.Color(red: 0.078, green: 0.043, blue: 0.114)
        public static let backgroundMid = SwiftUI.Color(red: 0.038, green: 0.021, blue: 0.055)
        public static let backgroundBottom = SwiftUI.Color(red: 0.027, green: 0.012, blue: 0.043)
        public static let ivory = SwiftUI.Color(red: 1, green: 0.965, blue: 0.91)
        public static let accent = SwiftUI.Color(red: 0.898, green: 0.741, blue: 0.471)
        public static let violet = SwiftUI.Color(red: 0.764, green: 0.618, blue: 0.841)
        public static let rose = SwiftUI.Color(red: 0.661, green: 0.357, blue: 0.471)
        public static let amber = SwiftUI.Color(red: 0.847, green: 0.718, blue: 0.475)
        public static let coral = SwiftUI.Color(red: 1, green: 0.55, blue: 0.46)
        public static let emerald = SwiftUI.Color(red: 0.54, green: 0.84, blue: 0.74)
        public static let indigo = SwiftUI.Color(red: 0.59, green: 0.70, blue: 0.84)
        public static let folderTint = SwiftUI.Color(red: 0.83, green: 0.87, blue: 0.92)
        public static let cardSurface = SwiftUI.Color(red: 0.122, green: 0.073, blue: 0.16).opacity(0.73)
        public static let secondaryText = SwiftUI.Color(red: 0.798, green: 0.739, blue: 0.801)
        public static let tertiaryText = SwiftUI.Color(red: 0.707, green: 0.641, blue: 0.716)
    }

    public enum Motion {
        public static let focus = Animation.spring(response: 0.32, dampingFraction: 0.83)
        public static let panel = Animation.spring(response: 0.36, dampingFraction: 0.80)
        public static let ambient = Animation.easeInOut(duration: 0.85)
    }

    public static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [Color.backgroundTop, Color.backgroundMid, Color.backgroundBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

public enum CinemaAmbientPalette: Sendable, Equatable {
    case home
    case browser
    case history
    case sources
    case settings
}

/// A static, layered stage; no timers or render passes above the movie.
public struct CinemaAmbientBackdrop: View {
    public let palette: CinemaAmbientPalette

    public init(palette: CinemaAmbientPalette = .home) {
        self.palette = palette
    }

    public var body: some View {
        TVTokens.Color.backgroundBottom
            .overlay {
                RadialGradient(colors: [Color(red: 0.20, green: 0.075, blue: 0.30).opacity(0.64), .clear],
                               center: .top, startRadius: 0, endRadius: 795)
                RadialGradient(colors: [TVTokens.Color.accent.opacity(0.075), .clear],
                               center: UnitPoint(x: 0.85, y: 1.04), startRadius: 0, endRadius: 450)
                RadialGradient(colors: [Color.purple.opacity(0.08), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: 540)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

public struct TVMediaPalette: Sendable {
    public let primary: Color
    public let secondary: Color
    public let symbol: String
    public let tag: String

    public init(primary: Color, secondary: Color, symbol: String, tag: String) {
        self.primary = primary
        self.secondary = secondary
        self.symbol = symbol
        self.tag = tag
    }
}

/// 根据片名与介质类型映射富层次配色（Dolby Vision / HDR 金琥珀、4K HEVC 深海蓝、Atmos 紫罗兰、目录青绿）。
public enum TVMediaTheme {
    public static func palette(forTitle title: String, isDirectory: Bool = false, isSubtitle: Bool = false) -> TVMediaPalette {
        if isDirectory {
            return TVMediaPalette(
                primary: TVTokens.Color.folderTint,
                secondary: TVTokens.Color.indigo,
                symbol: "folder.fill",
                tag: "共享目录"
            )
        }
        if isSubtitle {
            return TVMediaPalette(
                primary: TVTokens.Color.emerald,
                secondary: TVTokens.Color.accent,
                symbol: "captions.bubble.fill",
                tag: "外挂字幕"
            )
        }
        let upper = title.uppercased()
        if upper.contains("DV") || upper.contains("DOLBY") || upper.contains("VISION") {
            return TVMediaPalette(
                primary: TVTokens.Color.amber,
                secondary: TVTokens.Color.coral,
                symbol: "sparkles.tv.fill",
                tag: "Dolby Vision"
            )
        }
        if upper.contains("HDR10") || upper.contains("HDR") {
            return TVMediaPalette(
                primary: TVTokens.Color.amber,
                secondary: TVTokens.Color.violet,
                symbol: "sun.max.fill",
                tag: "4K HDR"
            )
        }
        if upper.contains("ATMOS") || upper.contains("TRUEHD") {
            return TVMediaPalette(
                primary: TVTokens.Color.violet,
                secondary: TVTokens.Color.accent,
                symbol: "waveform.circle.fill",
                tag: "沉浸全景声"
            )
        }
        if upper.contains("2160") || upper.contains("4K") || upper.contains("HEVC") {
            return TVMediaPalette(
                primary: TVTokens.Color.accent,
                secondary: TVTokens.Color.indigo,
                symbol: "film.stack.fill",
                tag: "4K UHD"
            )
        }
        return TVMediaPalette(
            primary: TVTokens.Color.indigo,
            secondary: TVTokens.Color.emerald,
            symbol: "film.fill",
            tag: "HD 影库"
        )
    }
}

public enum TVTitleFormatter {
    private static let mediaExts: Set<String> = ["mkv", "mp4", "mov", "m4v", "ts", "m2ts", "avi", "webm", "flv"]

    public static func cleanDisplayTitle(_ raw: String) -> String {
        let ext = (raw as NSString).pathExtension.lowercased()
        guard mediaExts.contains(ext) else { return raw }
        let stripped = (raw as NSString).deletingPathExtension
        return stripped.isEmpty ? raw : stripped
    }
}

/// 发光渐变胶囊进度条：替代生硬系统 ProgressView。
public struct TVProgressBar: View {
    public let progress: Double
    public let tint: Color
    public let secondaryTint: Color
    public let height: CGFloat

    public init(
        progress: Double,
        tint: Color = TVTokens.Color.accent,
        secondaryTint: Color = TVTokens.Color.violet,
        height: CGFloat = 7
    ) {
        self.progress = progress
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.height = height
    }

    public var body: some View {
        let clamped = min(max(progress.isFinite ? progress : 0, 0), 1)
        GeometryReader { geo in
            let width = geo.size.width * clamped
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.13))
                if width > 0 {
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.65), secondaryTint.opacity(0.94)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: width)
                }
                if height >= 9, geo.size.width >= 16 {
                    Circle().fill(TVTokens.Color.ivory)
                        .frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(TVTokens.Color.accent, lineWidth: 2))
                        .offset(x: min(max(0, width - 7.5), geo.size.width - 15))
                }
            }
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.65), .clear, .white.opacity(0.34)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .background {
                if height >= 9 {
                    if #available(tvOS 26.0, *) {
                        Color.clear.glassEffect(.clear, in: .capsule)
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
            }
            .shadow(color: .black.opacity(0.38), radius: 2, y: 1)
        }
        .frame(height: height)
    }
}
