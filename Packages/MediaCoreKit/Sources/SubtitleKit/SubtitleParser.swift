import Foundation

/// 一条字幕（时间为秒）。
public struct SubtitleCue: Sendable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// SRT / WebVTT / ASS 文本字幕解析（FSPlayer 走 libass，AVPlayer 兜底时用本解析器叠加）。
public enum SubtitleParser {
    public static func parse(text: String, fileExtension: String) -> [SubtitleCue] {
        switch fileExtension.lowercased() {
        case "ass", "ssa": return parseASS(text)
        case "vtt": return parseSRTLike(text, vtt: true)
        default: return parseSRTLike(text, vtt: false)
        }
    }

    static func parseSRTLike(_ text: String, vtt: Bool) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard let timeLineIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeLineIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(String(parts[1].split(whereSeparator: { $0.isWhitespace }).first ?? "")),
                  start.isFinite, end.isFinite, start >= 0, end > start else { continue }
            let body = lines[(timeLineIndex + 1)...].joined(separator: "\n")
            let cleaned = stripTags(body).replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
            if !cleaned.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: cleaned))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func parseASS(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        var inEvents = false
        var columns = (start: 1, end: 2, text: 9)
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inEvents = line.lowercased() == "[events]"
                continue
            }
            if inEvents, line.lowercased().hasPrefix("format:") {
                let keys = line.dropFirst(7).lowercased().split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                if let s = keys.firstIndex(of: "start"), let e = keys.firstIndex(of: "end"),
                   let t = keys.firstIndex(of: "text"), t == keys.count - 1 {
                    columns = (s, e, t)
                }
                continue
            }
            guard inEvents, line.lowercased().hasPrefix("dialogue:") else { continue }
            let fields = line.dropFirst("dialogue:".count).split(separator: ",", maxSplits: columns.text,
                omittingEmptySubsequences: false)
            guard fields.count > columns.text,
                  let start = parseASSTime(String(fields[columns.start])),
                  let end = parseASSTime(String(fields[columns.end])),
                  start.isFinite, end.isFinite, start >= 0, end > start else { continue }
            let text = String(fields[columns.text])
            // Vector drawings belong to libass. Don't show coordinates as subtitles.
            let plain = text.replacingOccurrences(of: #"\{[^}]*\\p[1-9]\d*[^}]*\}.*?(?:\{[^}]*\\p0[^}]*\}|$)"#,
                                                 with: "", options: .regularExpression)
            let cleaned = stripASSOverrides(plain)
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: "\u{00A0}")
            if !cleaned.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: cleaned)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func parseTimestamp(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let segments = value.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard segments.count >= 2 else { return nil }
        var seconds: Double = 0
        for segment in segments {
            guard let number = Double(segment) else { return nil }
            seconds = seconds * 60 + number
        }
        return seconds
    }

    static func parseASSTime(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let parts = value.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    static func stripTags(_ text: String) -> String {
        var result = text
        for pattern in ["<[^>]+>", "\\{[^}]*\\}"] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripASSOverrides(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\{[^}]*\\}") else { return text }
        let result = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Build once off the UI thread. Binary search also works after a backward seek.
public struct SubtitleTimeline: Sendable {
    private let cues: [SubtitleCue]
    private let latestEnd: [Double]
    public var isEmpty: Bool { cues.isEmpty }
    public init(_ items: [SubtitleCue] = []) {
        let sorted = items.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
                          .sorted { $0.start < $1.start }
        var greatest = -Double.infinity
        self.cues = sorted
        latestEnd = sorted.map { greatest = max(greatest, $0.end); return greatest }
    }
    public func text(at time: Double) -> String? {
        guard time.isFinite else { return nil }
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (hi + lo) / 2
            if cues[mid].start <= time { lo = mid + 1 } else { hi = mid }
        }
        var result = [String]()
        while lo > 0 && latestEnd[lo - 1] > time && result.count < 3 {
            lo -= 1
            let cue = cues[lo]
            if time < cue.end && !cue.text.isEmpty && !result.contains(cue.text) { result.append(cue.text) }
        }
        return result.isEmpty ? nil : result.reversed().joined(separator: "\n")
    }
}
