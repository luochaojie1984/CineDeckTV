import SwiftUI
import UIKit
import AppPreferences

/// Only actual artwork from the selected directory. Missing images use the row layout.
struct CinemaArtwork: View {
    let image: UIImage
    var body: some View {
        GeometryReader { proxy in
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
    }
}

struct StagePanel: View {
    var radius: CGFloat = 20
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(colors: [Color(red: 0.11, green: 0.075, blue: 0.135),
                                          Color(red: 0.078, green: 0.041, blue: 0.12)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(Color.white.opacity(0.115), lineWidth: 1.5))
            .allowsHitTesting(false)
    }
}

struct StageCaption: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.system(size: 20, weight: .semibold)).tracking(1.3)
            .foregroundStyle(TVTokens.Color.accent).lineLimit(1).truncationMode(.middle)
    }
}

struct ScreeningTile: View {
    let record: PlaybackRecord
    var detail = ""
    var favorite = false
    var compact = false
    @EnvironmentObject private var env: AppEnvironment
    private func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0, time < 1e9 else { return "—" }
        let n = Int(time)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n/3600, n/60%60, n%60)
                         : String(format: "%02d:%02d", n/60, n%60)
    }
    var body: some View {
        let hasTime = record.duration.isFinite && record.duration > 0
        let left = max(0, record.duration - record.position)
        let progress = record.progress.isFinite ? min(max(0, record.progress), 1) : 0
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(favorite ? "♥  已收藏" : (hasTime ? "还剩  " + clock(left) : "未观看"))
                    .foregroundStyle(TVTokens.Color.accent).fixedSize()
                Spacer(minLength: 4)
                if !detail.isEmpty {
                    Text(detail).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            }.font(.system(size: 18, weight: .medium)).monospacedDigit()
            Text(TVTitleFormatter.cleanDisplayTitle(record.title))
                .font(.system(size: compact ? 23 : 27, weight: .semibold))
                .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                .frame(maxHeight: .infinity, alignment: .leading)
            if hasTime {
                Text(clock(record.position) + "  /  " + clock(record.duration) + (compact ? "" : "   ·   \(Int(progress * 100))%"))
                    .font(.system(size: 18)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(TVTokens.Color.secondaryText)
                TVProgressBar(progress: progress, tint: Color(stageHex: env.settings.scrubBarColorHex),
                              secondaryTint: Color(stageHex: env.settings.scrubBarColorHex), height: 6)
            } else if favorite {
                Text("长按可取消收藏").font(.system(size: 18)).foregroundStyle(TVTokens.Color.secondaryText)
            }
        }
        .padding(.horizontal, compact ? 17 : 24).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 178)
    }
}
struct PremiereStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Inner(config: configuration) }

    private struct Inner: View {
        let config: ButtonStyleConfiguration
        @Environment(\.isFocused) var focused
        @Environment(\.accessibilityReduceMotion) var reduced
        var body: some View {
            config.label
                .font(.system(size: 23, weight: .semibold))
                .padding(.horizontal, 27).padding(.vertical, 15)
                .foregroundStyle(focused ? Color.black : TVTokens.Color.ivory)
                .background(focused ? TVTokens.Color.ivory : Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(focused ? TVTokens.Color.accent : Color.white.opacity(0.13), lineWidth: focused ? 3 : 1))
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 10, y: 5)
                .scaleEffect(reduced ? 1 : (config.isPressed ? 0.97 : (focused ? 1.04 : 1)))
                .animation(reduced ? nil : TVTokens.Motion.focus, value: focused)
                .onChange(of: focused) { _, active in if active { UISoundPlayer.focusMove() } }
                .onChange(of: config.isPressed) { _, down in if down { UISoundPlayer.select() } }
        }
    }
}

extension Color {
    init(stageHex input: String) {
        let raw = input.hasPrefix("#") ? String(input.dropFirst()) : input
        let rgb = raw.count == 6 ? (UInt32(raw, radix: 16) ?? 0x55BFF0) : 0x55BFF0
        self.init(red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
