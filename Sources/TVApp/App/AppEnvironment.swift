import Foundation
import UIKit
import NetworkVFS
import AppPreferences
import PlaybackKit

/// CI 多界面截图预览参数（仅加载纯净虚构演示数据，绝不包含任何个人 NAS IP / 凭据 / 私有文件名）。
public enum PreviewScenario: String, Sendable {
    case home = "home"
    case cinema = "cinema"
    case history = "history"
    case browserLong = "browser-long"
    case detail = "detail"
    case browserGrid = "browser-grid"
    case browserList = "browser-list"
    case browserScraped = "browser-scraped"
    case sources = "sources"
    case playerHUD = "player-hud"
    case settings = "settings"

    public static func fromLaunchEnvironment() -> PreviewScenario? {
        for arg in CommandLine.arguments {
            if let value = arg.split(separator: "=", maxSplits: 1).last,
               arg.hasPrefix("--preview-screen="),
               let scenario = PreviewScenario(rawValue: String(value)) {
                return scenario
            }
        }
        if let raw = ProcessInfo.processInfo.environment["CINEDECK_PREVIEW_SCREEN"],
           let scenario = PreviewScenario(rawValue: raw) {
            return scenario
        }
        return nil
    }
}

/// CI 实时播放冒烟测试配置（仅读取本地沙盒测试视频）。
public struct SmokeTestPlaybackConfig: Sendable {
    public let videoFilePath: String
    public let statusFilePath: String?

    public static func fromLaunchEnvironment() -> SmokeTestPlaybackConfig? {
        var videoPath: String?
        var statusPath: String?
        for arg in CommandLine.arguments {
            if arg.hasPrefix("--smoke-test-playback="),
               let val = arg.split(separator: "=", maxSplits: 1).last,
               !val.isEmpty {
                videoPath = String(val)
            } else if arg.hasPrefix("--smoke-test-status="),
                      let val = arg.split(separator: "=", maxSplits: 1).last,
                      !val.isEmpty {
                statusPath = String(val)
            }
        }
        if videoPath == nil,
           let envVideo = ProcessInfo.processInfo.environment["CINEDECK_SMOKE_TEST_VIDEO"],
           !envVideo.isEmpty {
            videoPath = envVideo
        }
        if statusPath == nil,
           let envStatus = ProcessInfo.processInfo.environment["CINEDECK_SMOKE_TEST_STATUS"],
           !envStatus.isEmpty {
            statusPath = envStatus
        }
        guard let videoPath else { return nil }
        return SmokeTestPlaybackConfig(videoFilePath: videoPath, statusFilePath: statusPath)
    }
}

/// 全局依赖容器：配置、服务器源、Keychain 密码、播放历史与预览演示数据。
@MainActor
public final class AppEnvironment: ObservableObject {
    public static let appDidReturnToForegroundNotification = Notification.Name("local.personal.cinedecktv.didReturnToForeground")

    @Published public private(set) var settings: AppSettings
    @Published public private(set) var sources: [MediaSourceConfig]
    @Published public private(set) var history: [PlaybackRecord]
    @Published public var lastError: String?
    @Published var playerClosed = UUID()
    @Published private(set) var favorites: [PlaybackRecord] = []
    private static let favoritesKey = "cinedeck.minimal.favorites.v1"

    func isFavorite(source: UUID, path: String) -> Bool {
        favorites.contains { $0.sourceID == source && $0.path == path }
    }

    func toggleFavorite(_ record: PlaybackRecord) {
        if let index = favorites.firstIndex(where: { $0.id == record.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(PlaybackRecord(sourceID: record.sourceID, path: record.path,
                title: record.title, position: 0, duration: 0), at: 0)
        }
        if previewScenario == nil, let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: Self.favoritesKey)
        }
    }

    public let previewScenario: PreviewScenario?
    public let smokeTestPlayback: SmokeTestPlaybackConfig?

    private let settingsStore = AppSettingsStore()
    private let sourceStore = MediaSourceStore()
    private let historyStore = PlaybackHistoryStore()
    private var providers: [UUID: any VFSProvider] = [:]

    public init(
        previewScenario: PreviewScenario? = PreviewScenario.fromLaunchEnvironment(),
        smokeTestPlayback: SmokeTestPlaybackConfig? = SmokeTestPlaybackConfig.fromLaunchEnvironment()
    ) {
        self.previewScenario = previewScenario
        self.smokeTestPlayback = smokeTestPlayback
        if previewScenario != nil || smokeTestPlayback != nil {
            var initialSettings = AppSettings()
            #if targetEnvironment(simulator)
            if smokeTestPlayback != nil && ProcessInfo.processInfo.environment["CINEDECK_MPV_TEST"] == "1" {
                initialSettings.enginePreference = .mpv
            }
            #endif
            if previewScenario == .browserScraped || previewScenario == .detail {
                initialSettings.enableMetadataDisplay = true
            }
            self.settings = initialSettings
            let demoSources = Self.makePreviewSources()
            self.sources = demoSources
            self.history = previewScenario == .home
                ? Self.editorialFixture(source: demoSources[0])
                : Self.makePreviewHistory(sources: demoSources)
        } else {
            self.settings = settingsStore.load()
            self.sources = sourceStore.load()
            self.history = historyStore.load()
            if let saved = UserDefaults.standard.data(forKey: Self.favoritesKey),
               let records = try? JSONDecoder().decode([PlaybackRecord].self, from: saved) {
                self.favorites = records
            }
        }
    }

    public func update(settings newValue: AppSettings) {
        if previewScenario == nil {
            do { try settingsStore.save(newValue) }
            catch {
                lastError = "设置无法写入，已保留原设置。请检查 Apple TV 可用空间。"
                return
            }
        }
        settings = newValue
    }

    public func upsert(source: MediaSourceConfig, password: String?) throws {
        var list = sources
        if let idx = list.firstIndex(where: { $0.id == source.id }) {
            list[idx] = source
        } else {
            list.append(source)
        }
        if previewScenario == nil {
            try sourceStore.save(list)
            if !source.enableAnonymous, let password, !password.isEmpty {
                do { try KeychainCredentialStore.save(password: password, accountID: source.id.uuidString) }
                catch {
                    // A credential failure must not silently attach old credentials to a new host.
                    do { try sourceStore.save(sources) }
                    catch { lastError = "恢复服务器列表失败，请核对已保存的连接。" }
                    throw error
                }
            }
        }
        providers[source.id] = nil
        sources = list
    }

    public func remove(source: MediaSourceConfig) {
        let list = sources.filter { $0.id != source.id }
        if previewScenario == nil {
            do { try sourceStore.save(list) }
            catch { lastError = "未能移除服务器，已保留原设置和凭据。"; return }
            KeychainCredentialStore.delete(accountID: source.id.uuidString)
        }
        providers[source.id] = nil
        sources = list
    }

    public func hasSavedPassword(for sourceID: UUID) -> Bool {
        if previewScenario != nil { return true }
        return KeychainCredentialStore.password(accountID: sourceID.uuidString) != nil
    }

    public func provider(for source: MediaSourceConfig) async throws -> any VFSProvider {
        if let smoke = smokeTestPlayback {
            return LocalFileSmokeVFSProvider(filePath: smoke.videoFilePath)
        }
        if previewScenario != nil {
            return PreviewVFSProvider(source: source)
        }
        if let cached = providers[source.id] { return cached }
        let password = source.enableAnonymous ? nil : KeychainCredentialStore.password(accountID: source.id.uuidString)
        let provider: any VFSProvider
        switch source.kind {
        case .smb:
            provider = AMSMB2Provider(config: source, password: password)
        case .webdav:
            provider = WebDAVProvider(config: source, password: password)
        }
        try await provider.connect()
        providers[source.id] = provider
        return provider
    }

    public func resetProvider(for sourceID: UUID) async {
        if let existing = providers.removeValue(forKey: sourceID) {
            await existing.disconnect()
        }
    }

    public func resetAllProviders() async {
        let existing = providers
        providers.removeAll()
        for (_, provider) in existing {
            await provider.disconnect()
        }
    }

    public func handleReturnToForeground() async {
        await resetAllProviders()
        NotificationCenter.default.post(name: Self.appDidReturnToForegroundNotification, object: nil)
    }

    public func recordHistory(source: MediaSourceConfig, path: String, title: String, position: Double, duration: Double) {
        let record = PlaybackRecord(sourceID: source.id, path: path, title: title, position: position, duration: duration)
        var list = history.filter { $0.id != record.id }
        list.insert(record, at: 0)
        if list.count > 200 { list = Array(list.prefix(200)) }
        history = list
        guard previewScenario == nil else { return }
        try? historyStore.record(record)
    }

    public func resumePosition(source: MediaSourceConfig, path: String) -> Double? {
        history.first { $0.sourceID == source.id && $0.path == path }?.position
    }

    public func clearHistory() {
        history = []
        guard previewScenario == nil else { return }
        try? historyStore.removeAll()
    }

    public func lastVisitedPath(for sourceID: UUID) -> String? {
        guard settings.rememberLastDirectory else { return nil }
        return settings.lastVisitedPaths[sourceID.uuidString]
    }

    public func saveLastVisitedPath(_ path: String, for sourceID: UUID) {
        guard settings.rememberLastDirectory else { return }
        var copy = settings
        copy.lastVisitedPaths[sourceID.uuidString] = path
        update(settings: copy)
    }

    // MARK: - 虚构安全预览数据（严格无真实 NAS 信息）

    public static func makePreviewSources() -> [MediaSourceConfig] {
        let id1 = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let id2 = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        return [
            MediaSourceConfig(id: id1, name: "客厅 Synology NAS", kind: .smb, host: "nas.local", port: 445, username: "media", sharePath: "/Movies"),
            MediaSourceConfig(id: id2, name: "卧室 WebDAV 影库", kind: .webdav, host: "media-hub.local", port: 5005, username: "viewer", sharePath: "/dav/4K")
        ]
    }

    // Preview-only titles supplied with the design. Never insert demo titles into user history.
    private static func editorialFixture(source: MediaSourceConfig) -> [PlaybackRecord] {
        let titles = ["黑沙海岸的蓝调时刻", "夜行列车窗外的雨", "清水混凝土与光", "雾海孤舟", "黑檀琴盖上的尘埃", "雪落山道候车亭"]
        return titles.enumerated().map { i, title in
            PlaybackRecord(sourceID: source.id, path: "/Cinema/\(title).4K.DV.Atmos.mkv",
                           title: title, position: i == 0 ? 2538 : 1230, duration: i == 0 ? 8040 : 4350)
        }
    }

    public static func makePreviewHistory(sources: [MediaSourceConfig]) -> [PlaybackRecord] {
        guard let primary = sources.first else { return [] }
        return [
            PlaybackRecord(
                sourceID: primary.id,
                path: "/Movies/星际穿越 (2014) 2160p HDR10 HEVC 10bit Atmos.mkv",
                title: "星际穿越 (2014) 2160p HDR10 HEVC 10bit Atmos.mkv",
                position: 4120,
                duration: 10140
            ),
            PlaybackRecord(
                sourceID: primary.id,
                path: "/Movies/沙丘2 (2024) 4K DV HEVC.mp4",
                title: "沙丘2 (2024) 4K DV HEVC.mp4",
                position: 1850,
                duration: 9960
            ),
            PlaybackRecord(
                sourceID: primary.id,
                path: "/Movies/地球脉动 S03E01.2160p.HEVC.mkv",
                title: "地球脉动 S03E01.2160p.HEVC.mkv",
                position: 920,
                duration: 3180
            )
        ]
    }
}

/// 预览截图专用只读虚拟文件系统（仅返回安全虚构目录/电影片单、标准 `.nfo` 及动态合成的高清预览封面图）。
private actor PreviewVFSProvider: VFSProvider {
    nonisolated let kind: MediaSourceKind
    private let source: MediaSourceConfig

    init(source: MediaSourceConfig) {
        self.kind = source.kind
        self.source = source
    }

    func connect() async throws {}
    func disconnect() async {}

    func list(path: String) async throws -> [VFSEntry] {
        if path != "/" {
            let stem = path + "/"
            if path == "/自然纪录片合集" {
                return [VFSEntry(path: stem + "山川", name: "山川", isDirectory: true,
                                 size: 0, modifiedAt: nil)]
            }
            return [VFSEntry(path: stem + "远方.mkv", name: "远方.mkv", isDirectory: false,
                             size: 1_048_576, modifiedAt: nil)]
        }
        return [
            VFSEntry(path: "/4K科幻精选", name: "4K科幻精选", isDirectory: true, size: 0, modifiedAt: Date()),
            VFSEntry(path: "/自然纪录片合集", name: "自然纪录片合集", isDirectory: true, size: 0, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 2160p HDR10 中字.mkv", name: "星际穿越 (2014) 2160p HDR10 中字.mkv", isDirectory: false, size: 24_850_120_400, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 2160p HDR10 中字.nfo", name: "星际穿越 (2014) 2160p HDR10 中字.nfo", isDirectory: false, size: 2_400, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 2160p HDR10 中字-fanart.jpg", name: "星际穿越 (2014) 2160p HDR10 中字-fanart.jpg", isDirectory: false, size: 120_000, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 2160p HDR10 中字.chs.ass", name: "星际穿越 (2014) 2160p HDR10 中字.chs.ass", isDirectory: false, size: 128_400, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 1080p 无码重制版.mp4", name: "星际穿越 (2014) 1080p 无码重制版.mp4", isDirectory: false, size: 6_420_000_000, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 1080p 无码重制版.nfo", name: "星际穿越 (2014) 1080p 无码重制版.nfo", isDirectory: false, size: 2_300, modifiedAt: Date()),
            VFSEntry(path: "/星际穿越 (2014) 1080p 无码重制版-fanart.jpg", name: "星际穿越 (2014) 1080p 无码重制版-fanart.jpg", isDirectory: false, size: 110_000, modifiedAt: Date()),
            VFSEntry(path: "/沙丘2 (2024) 4K DV HEVC.mp4", name: "沙丘2 (2024) 4K DV HEVC.mp4", isDirectory: false, size: 18_420_000_000, modifiedAt: Date()),
            VFSEntry(path: "/沙丘2 (2024) 4K DV HEVC.nfo", name: "沙丘2 (2024) 4K DV HEVC.nfo", isDirectory: false, size: 2_200, modifiedAt: Date()),
            VFSEntry(path: "/沙丘2 (2024) 4K DV HEVC-fanart.jpg", name: "沙丘2 (2024) 4K DV HEVC-fanart.jpg", isDirectory: false, size: 115_000, modifiedAt: Date()),
            VFSEntry(path: "/旅行航拍原始素材_未刮削.mkv", name: "旅行航拍原始素材_未刮削.mkv", isDirectory: false, size: 3_180_000_000, modifiedAt: Date()),
            VFSEntry(path: "/poster.jpg", name: "poster.jpg", isDirectory: false, size: 642_000, modifiedAt: Date())
        ]
    }

    func readHead(path: String, length: Int) async throws -> Data { Data() }
    func readTail(path: String, length: Int) async throws -> Data { Data() }

    func read(path: String, offset: Int64, length: Int) async throws -> Data {
        guard offset == 0 else { return Data() }
        if path.hasSuffix("2160p HDR10 中字.nfo") || path.hasSuffix("1080p 无码重制版.nfo") {
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <movie>
              <num>SCI-2014</num>
              <title>星际穿越：五维时空典藏版</title>
              <premiered>2014-11-07</premiered>
              <year>2014</year>
              <runtime>169</runtime>
              <rating>9.4</rating>
              <studio>Syncopy / Paramount</studio>
              <actor><name>Matthew McConaughey</name></actor>
              <actor><name>Anne Hathaway</name></actor>
              <genre>科幻</genre>
              <genre>IMAX</genre>
              <plot>人类探索虫洞彼端宜居星球的史诗旅程，同目录保留 4K HDR 中字与 1080p 两个版本以便对比。</plot>
            </movie>
            """
            return Data(xml.utf8)
        }
        if path.hasSuffix("沙丘2 (2024) 4K DV HEVC.nfo") {
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <movie>
              <num>DUNE-2024</num>
              <title>沙丘2：厄拉科斯传奇</title>
              <premiered>2024-03-01</premiered>
              <year>2024</year>
              <runtime>166</runtime>
              <rating>8.8</rating>
              <studio>Legendary Pictures</studio>
              <actor><name>Timothée Chalamet</name></actor>
              <actor><name>Zendaya</name></actor>
              <genre>动作</genre>
              <genre>科幻</genre>
              <plot>保罗·厄崔迪与弗雷曼人并肩作战，在沙海之上书写史诗篇章。</plot>
            </movie>
            """
            return Data(xml.utf8)
        }
        if path.hasSuffix("星际穿越 (2014) 2160p HDR10 中字-fanart.jpg") {
            return Self.renderPreviewArtwork(code: "SCI-2014", title: "4K HDR · 中字版", c1: UIColor(red: 0.14, green: 0.25, blue: 0.48, alpha: 1), c2: UIColor(red: 0.88, green: 0.56, blue: 0.16, alpha: 1))
        }
        if path.hasSuffix("星际穿越 (2014) 1080p 无码重制版-fanart.jpg") {
            return Self.renderPreviewArtwork(code: "SCI-2014", title: "1080P · 对比版本", c1: UIColor(red: 0.34, green: 0.14, blue: 0.28, alpha: 1), c2: UIColor(red: 0.92, green: 0.32, blue: 0.38, alpha: 1))
        }
        if path.hasSuffix("沙丘2 (2024) 4K DV HEVC-fanart.jpg") {
            return Self.renderPreviewArtwork(code: "DUNE-2024", title: "4K Dolby Vision", c1: UIColor(red: 0.38, green: 0.22, blue: 0.10, alpha: 1), c2: UIColor(red: 0.95, green: 0.66, blue: 0.22, alpha: 1))
        }
        return Data()
    }

    func size(path: String) async throws -> Int64 { 24_850_120_400 }
    func makeChunkSource(path: String) async throws -> any StreamChunkSource { DataChunkSource(data: Data()) }

    private nonisolated static func renderPreviewArtwork(code: String, title: String, c1: UIColor, c2: UIColor) -> Data {
        let size = CGSize(width: 480, height: 280)
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [c1.cgColor, c2.cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let codeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 38, weight: .black),
                .foregroundColor: UIColor.white
            ]
            NSString(string: code).draw(at: CGPoint(x: 28, y: 84), withAttributes: codeAttrs)
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.92)
            ]
            NSString(string: title).draw(at: CGPoint(x: 28, y: 142), withAttributes: subAttrs)
        }
        return img.jpegData(compressionQuality: 0.88) ?? Data()
    }
}

/// CI 实时播放冒烟测试用本地文件只读 VFSProvider（经完整 ReadAheadStreamCache -> LocalHTTPStreamProxy -> FSPlayer 管线）。
private actor LocalFileSmokeVFSProvider: VFSProvider {
    nonisolated let kind: MediaSourceKind = .smb
    private let filePath: String

    init(filePath: String) {
        self.filePath = filePath
    }

    func connect() async throws {}
    func disconnect() async {}
    func list(path: String) async throws -> [VFSEntry] { [] }

    func readHead(path: String, length: Int) async throws -> Data {
        try await read(path: path, offset: 0, length: length)
    }

    func readTail(path: String, length: Int) async throws -> Data {
        let total = try await size(path: path)
        let start = max(0, total - Int64(length))
        return try await read(path: path, offset: start, length: Int(total - start))
    }

    func read(path: String, offset: Int64, length: Int) async throws -> Data {
        let chunkSource = try await makeChunkSource(path: path)
        return try await chunkSource.read(offset: offset, length: length)
    }

    func size(path: String) async throws -> Int64 {
        let target = path.isEmpty ? filePath : path
        let attrs = try FileManager.default.attributesOfItem(atPath: target)
        return (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    func makeChunkSource(path: String) async throws -> any StreamChunkSource {
        let target = FileManager.default.fileExists(atPath: path) ? path : filePath
        return try LocalFileSmokeChunkSource(url: URL(fileURLWithPath: target))
    }
}

private actor LocalFileSmokeChunkSource: StreamChunkSource {
    private let fileURL: URL
    private let totalSize: Int64

    init(url: URL) throws {
        self.fileURL = url
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        self.totalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    func contentLength() async throws -> Int64 {
        totalSize
    }

    func read(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length > 0, offset < totalSize else { return Data() }
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }
        try fh.seek(toOffset: UInt64(offset))
        let capped = Int(min(Int64(length), totalSize - offset))
        return try fh.read(upToCount: capped) ?? Data()
    }
}
