import SwiftUI

/// 规格徽章（4K / HDR10 / DV / HEVC / 10bit / Atmos），带柔和渐变与玻璃边框。
public struct VideoBadgeView: View {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text == "DV" ? "DOLBY VISION" : text.uppercased())
            .font(.system(size: 15, weight: .semibold)).tracking(0.6)
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.48)))
            .foregroundStyle(.white.opacity(0.92))
    }
}

public struct VideoBadgeRow: View {
    public let badges: [String]
    public let maxCount: Int

    public init(_ badges: [String], maxCount: Int = 4) {
        self.badges = badges
        self.maxCount = maxCount
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(badges.prefix(maxCount).enumerated()), id: \.offset) { _, badge in
                VideoBadgeView(badge)
            }
        }
    }
}
