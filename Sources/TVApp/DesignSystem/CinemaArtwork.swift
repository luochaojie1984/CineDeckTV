import SwiftUI
import UIKit
import AppPreferences

/// Share references to art already opened in the library; no NAS calls on the home screen.
@MainActor
enum ReelMemory {
    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 12
        return cache
    }()

    static func remember(_ image: UIImage?, source: UUID, path: String) {
        guard let image else { return }
        let bytes = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        images.setObject(image, forKey: "\(source.uuidString)/\(path)" as NSString, cost: bytes)
    }

    static func image(_ record: PlaybackRecord?) -> UIImage? {
        guard let record else { return nil }
        return images.object(forKey: record.id as NSString)
    }
}

/// Use natural film titles for the headline; keep the complete file name in details.
enum CinemaName {
    static func title(_ raw: String) -> String {
        let name = TVTitleFormatter.cleanDisplayTitle(raw)
        guard let range = name.range(of: #"(?i)[ ._-]+(?:\(?[12][0-9]{3}\)?|2160p|1080p|4K|HDR10|HEVC|UHD)(?:[ ._-]|$)"#, options: .regularExpression) else { return name }
        let prefix = String(name[..<range.lowerBound])
        return prefix.isEmpty ? name : prefix
    }

    static func tile(_ title: String) -> Int {
        if title.contains("沙丘") { return 0 }
        if title.contains("地球") || title.contains("自然") { return 1 }
        if title.contains("旅行") { return 3 }
        return title.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 4 }
    }
}

struct CinemaArtwork: View {
    var image: UIImage? = nil
    var tile: Int = -1

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: w, height: h).clipped()
            } else if tile < 0 {
                Image("Orbit").resizable().scaledToFill()
                    .frame(width: w, height: h, alignment: .trailing).clipped()
            } else {
                let cw = max(w, h * 16 / 9) + 6
                let ch = cw * 9 / 16
                Image("Reel").resizable()
                    .frame(width: cw * 2, height: ch * 2)
                    .offset(x: (w - cw) / 2 - CGFloat(tile % 2) * cw,
                            y: (h - ch) / 2 - CGFloat((tile / 2) % 2) * ch)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct ScreeningTile: View {
    let record: PlaybackRecord
    let image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                CinemaArtwork(image: image, tile: record.title.contains("星际") ? -1 : CinemaName.tile(record.title))
                LinearGradient(colors: [.clear, .black.opacity(0.76)], startPoint: .center, endPoint: .bottom)
                HStack {
                    Image(systemName: "play.fill")
                    Spacer()
                    Text("剩余 \(Int(max(1, record.remaining / 60))) 分钟").monospacedDigit()
                }
                .font(.system(size: 17, weight: .semibold))
                .padding(.horizontal, 19).padding(.bottom, 17)
                TVProgressBar(progress: record.progress, tint: .white, secondaryTint: .white, height: 5)
            }
            .frame(height: 188)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            Text(CinemaName.title(record.title))
                .font(.system(size: 25, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 5)
        }
        .foregroundStyle(.white)
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                .font(.system(size: 26, weight: .semibold))
                .padding(.horizontal, 38).padding(.vertical, 17)
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : Color.white.opacity(0.18), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.24)))
                .scaleEffect(reduced ? 1 : (config.isPressed ? 0.97 : (focused ? 1.055 : 1)))
                .animation(reduced ? nil : TVTokens.Motion.focus, value: focused)
                .onChange(of: focused) { _, active in if active { UISoundPlayer.focusMove() } }
                .onChange(of: config.isPressed) { _, down in if down { UISoundPlayer.select() } }
        }
    }
}
