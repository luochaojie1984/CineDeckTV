import SwiftUI
import UIKit

/// 10-foot 液态玻璃聚焦卡片样式：严格内描边与零越界焦点渲染（不向外膨胀越过边框）。
public struct TVCardButtonStyle: ButtonStyle {
    public var cornerRadius: CGFloat
    public var fillColor: Color
    public var focusedScale: CGFloat
    public var accentTint: Color

    public init(
        cornerRadius: CGFloat = TVTokens.Radius.card,
        fillColor: Color = TVTokens.Color.cardSurface,
        focusedScale: CGFloat = 1.025,
        accentTint: Color = TVTokens.Color.accent
    ) {
        self.cornerRadius = cornerRadius
        self.fillColor = fillColor
        self.focusedScale = focusedScale
        self.accentTint = accentTint
    }

    public func makeBody(configuration: Configuration) -> some View {
        FocusCardInner(
            configuration: configuration,
            cornerRadius: cornerRadius,
            fillColor: fillColor,
            focusedScale: focusedScale,
            accentTint: accentTint
        )
    }

    private struct FocusCardInner: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let fillColor: Color
        let focusedScale: CGFloat
        let accentTint: Color
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .background(fillColor, in: shape)
                .background {
                    if isFocused {
                        shape.fill(LinearGradient(colors: [accentTint.opacity(0.24),
                                    TVTokens.Color.rose.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: isFocused ? [.white, accentTint, TVTokens.Color.amber, .white]
                                                        : [.white.opacity(0.14), .white.opacity(0.034)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: isFocused ? 3 : 1)
                }
                .shadow(color: isFocused ? accentTint.opacity(0.16) : .clear, radius: 9, y: 3)
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.975 : (isFocused ? focusedScale : 1)))
                .offset(y: !reduceMotion && isFocused && focusedScale > 1 ? -4 : 0)
                .animation(reduceMotion ? nil : TVTokens.Motion.focus, value: isFocused)
                .onChange(of: isFocused) { _, active in if active { UISoundPlayer.focusMove() } }
                .onChange(of: configuration.isPressed) { _, down in if down { UISoundPlayer.select() } }
        }
    }
}

/// 10-foot 液态玻璃横条树状列表行聚焦样式：严格锁定在边框内部（scale=1.0、无 interactive 溢出光晕、内描边 + 左侧高亮条）。
public struct TVListRowButtonStyle: ButtonStyle {
    public var accentTint: Color

    public init(accentTint: Color = TVTokens.Color.accent) {
        self.accentTint = accentTint
    }

    public func makeBody(configuration: Configuration) -> some View {
        FocusRowInner(configuration: configuration, accentTint: accentTint)
    }

    private struct FocusRowInner: View {
        let configuration: Configuration
        let accentTint: Color
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            configuration.label
                .background(accentTint.opacity(isFocused ? 0.19 : 0.025), in: shape)
                .overlay(shape.strokeBorder(accentTint.opacity(isFocused ? 1 : 0), lineWidth: 2))
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.988 : 1))
                .animation(reduceMotion ? nil : TVTokens.Motion.focus, value: isFocused)
                .onChange(of: isFocused) { _, active in if active { UISoundPlayer.focusMove() } }
                .onChange(of: configuration.isPressed) { _, down in if down { UISoundPlayer.select() } }
        }
    }
}

/// 播放器底部浮岛 / 底部设置面板专用紧凑胶囊按钮样式：零焦点外溢、左右遥控焦点清晰可见、严格贴合视频内边界。
public struct TVPlayerOptionButtonStyle: ButtonStyle {
    public var isSelected: Bool
    public var accentTint: Color
    public var cornerRadius: CGFloat

    public init(
        isSelected: Bool = false,
        accentTint: Color = TVTokens.Color.accent,
        cornerRadius: CGFloat = 999
    ) {
        self.isSelected = isSelected
        self.accentTint = accentTint
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        PlayerOptionInner(
            configuration: configuration,
            isSelected: isSelected,
            accentTint: accentTint,
            cornerRadius: cornerRadius
        )
    }

    private struct PlayerOptionInner: View {
        let configuration: Configuration
        let isSelected: Bool
        let accentTint: Color
        let cornerRadius: CGFloat
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .foregroundStyle(isFocused ? Color.black : (isSelected ? Color.white : Color.white.opacity(0.88)))
                .background(shape.fill(isFocused ? TVTokens.Color.accent : (isSelected ? accentTint.opacity(0.19) : Color.white.opacity(0.065))))
                .overlay(shape.strokeBorder(isSelected && !isFocused ? accentTint.opacity(0.66) : .clear, lineWidth: 1.5))
                .clipShape(shape)
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.96 : (isFocused ? 1.035 : 1)))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isFocused)
                .onChange(of: isFocused) { _, nowFocused in
                    if nowFocused { UISoundPlayer.focusMove() }
                }
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed { UISoundPlayer.select() }
                }
        }
    }
}
