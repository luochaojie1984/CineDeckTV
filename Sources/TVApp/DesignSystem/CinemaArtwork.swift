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

struct ScreeningTile: View {
    let record: PlaybackRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(TVTitleFormatter.cleanDisplayTitle(record.title))
                .font(.system(size: 26, weight: .semibold))
                .lineLimit(2, reservesSpace: true).truncationMode(.middle)
                .multilineTextAlignment(.leading)
            TVProgressBar(progress: record.progress, height: 5)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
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
                .background {
                    Capsule().fill(LinearGradient(colors: focused
                        ? [Color(red: 1, green: 0.94, blue: 0.80), TVTokens.Color.accent, TVTokens.Color.amber]
                        : [.white.opacity(0.13), .white.opacity(0.055)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay(Capsule().strokeBorder(TVTokens.Color.accent.opacity(focused ? 0.95 : 0.24)))
                .shadow(color: TVTokens.Color.amber.opacity(focused ? 0.24 : 0), radius: 12, y: 5)
                .scaleEffect(reduced ? 1 : (config.isPressed ? 0.97 : (focused ? 1.055 : 1)))
                .animation(reduced ? nil : TVTokens.Motion.focus, value: focused)
                .onChange(of: focused) { _, active in if active { UISoundPlayer.focusMove() } }
                .onChange(of: config.isPressed) { _, down in if down { UISoundPlayer.select() } }
        }
    }
}
