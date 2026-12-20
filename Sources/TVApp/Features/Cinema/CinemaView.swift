import SwiftUI
import ImageIO
import NetworkVFS
import AppPreferences
import MetadataKit

@MainActor
private final class TheaterModel: ObservableObject {
    static let account = "local.cinedeck.cinema.pair.v1"
    @Published var page: CinemaPage?
    @Published var loading = false
    @Published var syncing = false
    @Published var job: CinemaJob?
    @Published var statusUnavailable = false
    private var commandID = UUID()
    @Published var message = ""
    @Published var paired = false
    @Published var filters: [String:String] = [:]
    @Published var offset = 0
    private var displayedFilters: [String:String] = [:]
    private var pageFailed = false
    private var client: CinemaService?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var connecting = false
    private static let writes = DispatchQueue(label: "cinedeck.library.cache", qos: .utility)
    private var pageMemory: [String: (date: Date, page: CinemaPage)] = [:]
    private var pageOrder: [String] = []
    private func resetPages() {
        pageMemory.removeAll()
        pageOrder.removeAll()
    }
    private func remember(_ page: CinemaPage, for key: String) {
        pageOrder.removeAll { $0 == key }
        pageOrder.append(key)
        pageMemory[key] = (Date(), page)
        while pageOrder.count > 4 { pageMemory[pageOrder.removeFirst()] = nil }
    }
    private var cachedList = false
    private var cache: URL? {
        guard let client, let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        return folder.appendingPathComponent("Cinema-" + client.cacheKey + ".json")
    }
    private struct Snapshot: Codable {
        let date: Date
        let page: CinemaPage
        let matchedOnly: Bool?
    }

    func start(preview: Bool) {
        guard !paired else { return }
        if preview {
            paired = true
            let film = CinemaFilm(id: "preview", title: "夜行列车", number: "TEST-001", year: "2026", poster: "",
                plot: "一列夜行列车驶向北方，旅客在终点站前收到一封迟到多年的信。", actors: ["林遥", "陈川"], genres: ["サンプル動画", "コラボ作品"], versions: [
                CinemaVersion(path: "test.mkv", size: 8_900_000_000, restored: false),
                CinemaVersion(path: "test-R.mkv", size: 11_400_000_000, restored: true)])
            page = CinemaPage(host: "nas.local", share: "Movies", total: 1, items: [film],
                              facets: ["genre": film.genres, "edition": ["Original", "Restored"]])
        } else if let saved = KeychainCredentialStore.password(accountID: Self.account) {
            guard let connected = try? CinemaService(code: saved) else {
                message = "原配对码无效，请重新配对"
                return
            }
            paired = true
            client = connected
            if let cache, let data = try? Data(contentsOf: cache), data.count < 4_000_000,
               let saved = try? JSONDecoder().decode(Snapshot.self, from: data), saved.matchedOnly == true,
               (0...86_400).contains(Date().timeIntervalSince(saved.date)) {
                page = saved.page.matchedOnly(total: saved.page.total)
                cachedList = true
            }
            requestPage()
        }
    }
    func pair(_ raw: String) async {
        guard !connecting else { return }
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "请先粘贴服务器配对码"
            return
        }
        let ticket = UUID()
        generation = ticket
        message = "正在验证影院服务…"
        connecting = true
        loading = true
        defer { connecting = false; loading = false }
        do {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let service = try CinemaService(code: code)
            let first: CinemaPage
            do { first = try await service.cinemaPage() }
            catch { service.session.invalidateAndCancel(); throw error }
            guard !Task.isCancelled, generation == ticket else {
                service.session.invalidateAndCancel()
                return
            }
            do { try KeychainCredentialStore.save(password: code, accountID: Self.account) }
            catch {
                service.session.invalidateAndCancel()
                message = "连接成功，配对码未能保存，请检查钥匙串"
                return
            }
            client = service
            paired = true
            page = first
            message = ""; pageFailed = false; displayedFilters = [:]
            save(first)
        } catch {
            if generation == ticket {
                message = (error as? CinemaFailure)?.localizedDescription ?? "配对失败，请核对服务地址和配对码"
            }
        }
    }
    private func save(_ result: CinemaPage) {
        guard let cache, let data = try? JSONEncoder().encode(Snapshot(date: Date(), page: result, matchedOnly: true)),
              data.count < 4_000_000 else { return }
        Self.writes.async { try? data.write(to: cache, options: .atomic) }
    }
    func forget() {
        task?.cancel()
        commandID = UUID()
        syncing = false; job = nil; statusUnavailable = false
        generation = UUID()
        client?.session.invalidateAndCancel()
        resetPages()
        if let cache { Self.writes.async { try? FileManager.default.removeItem(at: cache) } }
        client = nil
        cachedList = false
        KeychainCredentialStore.delete(accountID: Self.account)
        page = nil; paired = false; filters = [:]; displayedFilters = [:]
        offset = 0; message = ""; loading = false; pageFailed = false
    }
    func requestPage(_ start: Int = 0, notice: String = "", allowCached: Bool = false) {
        guard let client else { return }
        task?.cancel()
        let ticket = UUID()
        generation = ticket
        let requestedFilters = filters
        let knownCount = allowCached && displayedFilters == filters ? page?.total : nil
        var query = requestedFilters
        query["offset"] = String(start)
        let key = query.keys.sorted().map { name -> String in
            let value = query[name] ?? ""
            return "\(name):\(value.utf8.count):\(value)"
        }.joined(separator: "|")
        if allowCached, let hit = pageMemory[key], (0..<15).contains(Date().timeIntervalSince(hit.date)) {
            displayedFilters = requestedFilters
            cachedList = false; pageFailed = false
            page = hit.page; offset = start; loading = false; message = notice
            return
        }
        if !allowCached { resetPages() }
        loading = true
        message = ""
        task = Task { [weak self] in
            do {
                let result = try await client.cinemaPage(query, knownTotal: knownCount)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                if start > 0 && result.items.isEmpty {
                    self.requestPage(0, notice: "片库已更新，已返回第一页")
                    return
                }
                self.remember(result, for: key)
                self.displayedFilters = requestedFilters
                self.pageFailed = false
                self.cachedList = false
                self.page = result; self.offset = start; self.loading = false; self.message = notice
                if start == 0 && self.filters.isEmpty { self.save(result) }
            } catch {
                guard let self, self.generation == ticket else { return }
                self.loading = false
                self.filters = self.displayedFilters
                self.pageFailed = true
                let reason = (error as? CinemaFailure)?.localizedDescription ?? "连接中断"
                self.message = reason + (self.page == nil ? " · 请重试" :
                    (self.cachedList ? " · 显示最近 24 小时缓存" : " · 仍显示上次列表"))
            }
        }
    }
    func sync(_ command: String) async {
        guard let client, !syncing else { return }
        let ticket = UUID()
        commandID = ticket
        syncing = true; message = ""
        defer { if ticket == commandID { syncing = false } }
        do {
            let next: CinemaJob = try await client.request(command, post: true)
            guard ticket == commandID else { return }
            statusUnavailable = false
            job = next
            if command == "sync", next.state == "done" { requestPage(offset) }
        } catch {
            guard ticket == commandID else { return }
            message = (error as? CinemaFailure)?.localizedDescription ?? "指令未确认，请稍后刷新"
        }
    }
    // Only observe the job here. Leaving this screen must never stop the worker.
    func monitor() async {
        guard let client, paired else { return }
        var retry = 0
        while !Task.isCancelled {
            let ticket = commandID
            if !syncing {
                do {
                    let next: CinemaJob = try await client.request("status")
                    guard !Task.isCancelled else { return }
                    if ticket == commandID {
                        let finished = (job?.queued ?? 0) > 0 && next.queued == 0
                        let updated = (job?.state == "running" && next.state == "done")
                            || (job != nil && job?.enriched != next.enriched && next.state != "running")
                        let reconnect = statusUnavailable && pageFailed
                        job = next; statusUnavailable = false
                        if !pageFailed { retry = 0 }
                        if (reconnect || (pageFailed && retry < 3)) && !loading {
                            retry += 1
                            requestPage(offset)
                        }
                        else if (finished || updated) && !loading && message.isEmpty { requestPage(offset) }
                    }
                } catch {
                    if !Task.isCancelled && ticket == commandID { statusUnavailable = true }
                }
            }
            let busy = job?.canPause == true || job?.state == "running"
            do { try await Task.sleep(for: .seconds(busy ? 5 : 20)) } catch { return }
        }
    }
}

struct CinemaView: View {
    @EnvironmentObject private var env: AppEnvironment
    let onPlay: (MediaSourceConfig, VFSEntry) -> Void
    let onHome: () -> Void
    @Binding var requestHeaderFocus: Bool
    let backEvent: Int
    @StateObject private var model = TheaterModel()
    @State private var code = ""
    @State private var search = ""
    @State private var selected: CinemaFilm?
    @State private var queued: CinemaVersion?
    @State private var lastFilm: String?
    @FocusState private var focused: String?
    private enum EntryFocus: Hashable { case home, code, connect }
    @FocusState private var entryFocus: EntryFocus?
    private var entryTarget: EntryFocus? {
        if !model.paired { return .code }
        return requestHeaderFocus ? .home : nil
    }
    @State private var confirmForget = false
    private var preview: Bool { env.previewScenario == .cinema }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
                StageCaption("影院模式")
                    .accessibilityIdentifier("mode.cinema")
                Text(!model.paired ? "待配对" : model.statusUnavailable ? "连接中断" : model.loading ? "读取中" : "已连接")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(TVTokens.Color.secondaryText).lineLimit(1)
                Spacer()
                if model.loading { ProgressView() }
                Button(action: onHome) { Label("极简模式", systemImage: "house") }
                    .buttonStyle(PremiereStyle())
                    .accessibilityIdentifier("cinema.home")
                    .focused($entryFocus, equals: .home)
                if model.paired {
                    Button { model.requestPage(model.offset) } label: { Label("刷新", systemImage: "arrow.clockwise") }
                        .accessibilityIdentifier("cinema.refresh")
                        .buttonStyle(PremiereStyle())
                    Button {
                        let action = model.job?.action ?? "sync"
                        Task { await model.sync(action) }
                    } label: {
                        Label(model.syncing ? "提交中" : model.job?.label ?? "一键刮削", systemImage: model.job?.icon ?? "sparkles")
                    }
                    .buttonStyle(PremiereStyle())
                    .accessibilityIdentifier("cinema.sync")
                        .disabled(model.syncing)
                }
            }.focusSection()
            if model.paired { library } else { pairing }
        }
        .padding(.horizontal, 88).padding(.vertical, 16)
        .onAppear {
            if env.previewScenario != .home { model.start(preview: preview) }
            #if targetEnvironment(simulator)
            if preview, ProcessInfo.processInfo.environment["CINEDECK_DETAIL_PREVIEW"] == "1" {
                selected = model.page?.items.first
            }
            #endif
        }
        .defaultFocus($entryFocus, entryTarget, priority: .userInitiated)
        .task(id: requestHeaderFocus) {
            // The TabView selects the item before it installs the destination's
            // focus environment. Hand off after the transition, once per shortcut.
            guard requestHeaderFocus else { return }
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard !Task.isCancelled, requestHeaderFocus, selected == nil, focused == nil else { return }
            let target = entryTarget
            requestHeaderFocus = false
            // The delayed shortcut must not pull the remote back out of the form.
            if entryFocus == nil || entryFocus == .home { entryFocus = target }
        }
        .onChange(of: model.filters) { _, filters in search = filters["q"] ?? "" }
        .task(id: model.paired) { if !preview { await model.monitor() } }
        .onExitCommand(perform: handleBack)
        .onChange(of: backEvent) { _, _ in handleBack() }
        .fullScreenCover(item: $selected, onDismiss: {
            if let choice = queued {
                queued = nil
                play(choice)
            } else { focused = lastFilm }
        }) { film in
            CinemaDetails(film: film, page: model.page) { file in queued = file; selected = nil }
        }
        .onChange(of: env.playerClosed) { _, _ in
            if let lastFilm { focused = lastFilm }
        }
    }

    private func handleBack() {
        if selected != nil { selected = nil }
        else if model.offset > 0 {
            model.requestPage(max(0, model.offset - 60), allowCached: true)
        } else if !model.filters.isEmpty || !search.isEmpty {
            search = ""; model.filters = [:]; model.requestPage()
        } else { onHome() }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 22) {
            StageCaption("首次连接   ·   私人影院")
            Text("连接私人影院服务").font(.system(size: 44, weight: .bold))
                .accessibilityIdentifier("cinema.pair")
            Text("按确定键输入影院服务提供的完整配对码。验证成功后会在本机安全保存。")
                .font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.secondaryText)
            SecureField("服务器配对码", text: $code)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("cinema.pair.code")
                .focused($entryFocus, equals: .code)
                .frame(maxWidth: .infinity, minHeight: 66)
                .overlay {
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(TVTokens.Color.accent.opacity(entryFocus == .code ? 1 : 0), lineWidth: 3)
                        .allowsHitTesting(false)
                }
                .onSubmit { entryFocus = .connect }
            HStack(spacing: 22) {
                Button(model.loading ? "连接中" : "连接影院") {
                    if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        entryFocus = .code
                    }
                    Task { await model.pair(code); if model.paired { code = "" } }
                }
                .buttonStyle(PremiereStyle()).disabled(model.loading)
                .accessibilityIdentifier("cinema.connect")
                .focused($entryFocus, equals: .connect)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
            Text(model.message.isEmpty ? "请使用影院配对码，而非 Apple 验证码。按返回键可回到极简模式。" : model.message)
                .font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.accent)
                .lineLimit(2).accessibilityIdentifier("cinema.pair.message")
        }.padding(48).background(StagePanel(radius: 23))
        .frame(maxWidth: 1050, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    @ViewBuilder private var library: some View {
        HStack(spacing: 18) {
            TextField("搜索片库", text: $search).frame(minWidth: 220, maxWidth: 360)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { apply("q", search) }
            Button("搜索") { apply("q", search) }.buttonStyle(PremiereStyle())
            facet("genre","类型")
            facet("actor","女优")
            facet("year","年份")
            facet("edition","版本")
            Button("重置") { search = ""; model.filters = [:]; model.requestPage() }.buttonStyle(PremiereStyle())
        }.focusSection()
        HStack {
            Text("\(model.page?.total ?? 0) 部").monospacedDigit().fixedSize()
            if let total = model.page?.total, (61...1_000_000).contains(total) {
                Menu {
                    Button("回到第一页") { model.requestPage(0, allowCached: true) }
                    ForEach(Array(stride(from: 60, to: min(1_000_000, total), by: 600)), id: \.self) { from in
                        Menu("第 \(from / 60 + 1)–\(min(from + 599, total - 1) / 60 + 1) 页") {
                            ForEach(Array(stride(from: from, to: min(from + 600, total), by: 60)), id: \.self) { i in
                                Button("第 \(i / 60 + 1) 页") { model.requestPage(i, allowCached: true) }
                            }
                        }
                    }
                } label: {
                    Text("\(model.offset / 60 + 1) / \((total - 1) / 60 + 1) 页")
                        .monospacedDigit().font(.system(size: 19, weight: .medium))
                }
                .accessibilityIdentifier("cinema.pages")
            }
            Text(model.message.isEmpty ? (model.statusUnavailable ? "进度暂不可用 · 正在重连" : model.job?.progress ?? "") : model.message)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78).foregroundStyle(TVTokens.Color.accent)
            Spacer()
            Menu {
                if model.job?.enabled == true {
                    if (model.job?.failed ?? 0) > 0 {
                        Button("仅重试失败项") { Task { await model.sync("retry") } }
                    }
                }
                Button("刷新已匹配影片") { model.requestPage(model.offset) }
                if !preview { Button("解除配对", role: .destructive) { confirmForget = true } }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("影院选项") }
                .accessibilityIdentifier("cinema.options")
            .confirmationDialog("解除配对并清除电视缓存？", isPresented: $confirmForget) {
                Button("解除配对", role: .destructive) { model.forget() }
            }
        }.font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.secondaryText)
        .padding(.horizontal, 18).padding(.vertical, 6)
        .background(StagePanel(radius: 14))
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3), spacing: 22) {
                    ForEach(model.page?.items ?? []) { film in
                        Button {
                            lastFilm = film.id
                            selected = film
                        } label: {
                            CinemaTile(film: film)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 20, focusedScale: 1.028))
                        .focused($focused, equals: film.id)
                        .accessibilityIdentifier("cinema.film")
                        .id(film.id)
                        .onPlayPauseCommand {
                            lastFilm = film.id
                            if film.versions.count == 1, let file = film.versions.first { play(file) }
                            else { selected = film }
                        }
                    }
                }.padding(14).focusSection()
                if let page = model.page {
                    if page.items.isEmpty { Text("没有匹配的影片，可在极简模式中按目录浏览").padding(48) }
                    HStack(spacing: 24) {
                        if model.offset > 0 {
                            Button("上一页") { model.requestPage(max(0, model.offset - 60), allowCached: true) }.buttonStyle(PremiereStyle())
                        }
                        if model.offset + page.items.count < page.total {
                            Button("下一页") { model.requestPage(model.offset + 60, allowCached: true) }.buttonStyle(PremiereStyle())
                        }
                    }.padding(20)
                }
            }.onChange(of: model.offset) { _, _ in
                guard let first = model.page?.items.first else { return }
                reader.scrollTo(first.id, anchor: .top)
                focused = first.id
            }
        }
    }
    private func apply(_ key: String, _ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        model.filters[key] = clean.isEmpty ? nil : clean
        model.requestPage()
    }
    private func facet(_ key: String, _ title: String) -> some View {
        let options = model.page?.facets[key] ?? []
        let names = CatalogChinese.menuTitles(options, for: key)
        let selected = model.filters[key].map { names[$0] ?? CatalogChinese.display($0, for: key) } ?? title
        return Menu {
            Button("全部" + title) { apply(key, "") }
            if options.count > 40 {
                ForEach(Array(stride(from: 0, to: options.count, by: 24)), id: \.self) { i in
                    let last = min(i + 23, options.count - 1)
                    Menu(String((names[options[i]] ?? options[i]).prefix(10)) + " … " + String((names[options[last]] ?? options[last]).prefix(10))) {
                        ForEach(Array(options[i...last]), id: \.self) { option in
                            Button(names[option] ?? option) { apply(key, option) }
                        }
                    }
                }
            } else {
                ForEach(options, id: \.self) { option in
                    Button(names[option] ?? option) { apply(key, option) }
                }
            }
        } label: {
            Text(selected).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: 146)
                .font(.system(size: 22, weight: .medium))
        }
    }
    private func play(_ file: CinemaVersion) {
        guard let (source, entry) = model.page?.resolve(file, sources: env.sources) else {
            model.message = CinemaFailure.mismatch.localizedDescription
            focused = lastFilm
            return
        }
        onPlay(source, entry)
    }
}

private struct PosterFrame: @unchecked Sendable {
    let image: CGImage
}

private actor PosterPool {
    static let shared = PosterPool()
    private let cache = NSCache<NSURL, CGImage>()
    private let transport: URLSession

    private init() {
        cache.countLimit = 56
        cache.totalCostLimit = 32 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.urlCache = nil
        config.httpShouldSetCookies = false
        transport = URLSession(configuration: config)
    }

    func load(_ url: URL) async -> PosterFrame? {
        if let image = cache.object(forKey: url as NSURL) { return PosterFrame(image: image) }
        guard url.scheme == "https", !Task.isCancelled else { return nil }
        do {
            // Avoid fetching images for tiles flown past during a long press.
            try await Task.sleep(for: .milliseconds(90))
            if let image = cache.object(forKey: url as NSURL) { return PosterFrame(image: image) }
            let (file, response) = try await transport.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  response.url?.scheme == "https", response.mimeType?.hasPrefix("image/") == true,
                  let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  bytes > 0, bytes <= 10_000_000,
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 520,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  !Task.isCancelled else { return nil }
            cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
            return PosterFrame(image: image)
        } catch { return nil }
    }
}

private struct CinemaPoster: View {
    let url: URL
    let fallback: String
    @State private var frame: PosterFrame?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Group {
            if let frame {
                Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                    .transition(.opacity)
            } else { Text(fallback).font(.headline).lineLimit(2).minimumScaleFactor(0.65) }
        }
        .task(id: url) {
            frame = nil
            let next = await PosterPool.shared.load(url)
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { frame = next }
        }
        .onDisappear { frame = nil }
    }
}
private struct CinemaTile: View {
    let film: CinemaFilm
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                StageCaption([film.number, film.year].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                Spacer(minLength: 0)
                Text("\(film.versions.count) 个版本")
                    .font(.system(size: 17, weight: .medium)).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
            }
            HStack(alignment: .top, spacing: 18) {
                if let url = URL(string: film.poster), url.scheme == "https" {
                    CinemaPoster(url: url, fallback: film.number)
                        .frame(width: 112, height: 163)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(film.caption).font(.system(size: 32, weight: .bold))
                        .lineLimit(2).truncationMode(.middle)
                    if !film.actors.isEmpty || !film.genres.isEmpty {
                        Text((Array(film.actors.prefix(2)) + Array(CatalogChinese.labels(film.genres).prefix(2))).joined(separator: "  ·  "))
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(TVTokens.Color.accent).lineLimit(1)
                    }
                    if !film.plot.isEmpty {
                        Text(film.plot).font(.system(size: 19)).lineLimit(3)
                            .foregroundStyle(TVTokens.Color.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            Divider()
            HStack(spacing: 10) {
                ForEach(Array(film.versions.prefix(2))) { version in
                    let label = version.restored ? "去码版 R" : "原版"
                    let size = version.size > 0 ? "  ·  " + ByteCountFormatter.string(fromByteCount: version.size, countStyle: .file) : ""
                    Text(label + size).font(.system(size: 17, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(version.restored ? TVTokens.Color.accent : TVTokens.Color.ivory)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
                }
                if film.versions.count > 2 {
                    Text("+\(film.versions.count - 2)").font(.system(size: 17)).fixedSize()
                }
            }
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 338).multilineTextAlignment(.leading)
    }
}

private struct CinemaDetails: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    let film: CinemaFilm
    let page: CinemaPage?
    let onPlay: (CinemaVersion) -> Void
    @FocusState private var current: String?
    @State private var chosen: String?
    @State private var info: CinemaStreamInfo?
    @State private var frames: [CGImage] = []
    @State private var loading = false
    @State private var token = UUID()
    @State private var expanded = false
    @State private var slide: Int?
    private let gold = TVTokens.Color.accent
    private let muted = TVTokens.Color.secondaryText
    private var version: CinemaVersion? {
        film.versions.first { $0.path == chosen } ?? film.versions.first
    }
    private var duration: String {
        guard let t = info?.seconds, t > 0 else { return "" }
        let n = Int(t)
        return String(format: "%d:%02d:%02d", n/3600, (n/60)%60, n%60)
    }
    private var rate: String {
        guard let info, let version else { return loading ? "读取中" : "暂无" }
        if version.size > 0 && info.seconds > 0 {
            return String(format: "%.2f Mbps", Double(version.size) * 8 / info.seconds / 1_000_000)
        }
        if info.kbps > 0 { return String(format: "%.2f Mbps", info.kbps / 1000) }
        return "暂无"
    }
    private func size(_ file: CinemaVersion) -> String {
        file.size > 0 ? ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) : "未知大小"
    }
    private func format(_ file: CinemaVersion) -> String {
        let ext = (file.path as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "未知格式" : ext
    }
    private var poster: URL? {
        guard let url = URL(string: film.poster), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.031, blue: 0.078).ignoresSafeArea()
            if let image = frames.first {
                GeometryReader { geo in
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped().opacity(0.24)
                }.ignoresSafeArea()
            }
            LinearGradient(colors: [.black.opacity(0.02), Color(red: 0.055, green: 0.031, blue: 0.078).opacity(0.98)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            HStack(alignment: .top, spacing: 60) {
                cover
                VStack(alignment: .leading, spacing: 21) {
                    heading
                    versionButtons
                    technical
                    stills
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 1620).padding(.horizontal, 52)
            .foregroundStyle(TVTokens.Color.ivory)
        }
        .defaultFocus($current, film.versions.first?.path)
        .onChange(of: current) { _, value in
            if film.versions.contains(where: { $0.path == value }), chosen != value {
                if version?.path != value { token = UUID(); info = nil; frames = [] }
                chosen = value
            }
        }
        .task(id: version?.path) { await inspect() }
        .onExitCommand { dismiss() }
        .fullScreenCover(isPresented: $expanded) { fullText }
        .fullScreenCover(isPresented: Binding(get: { slide != nil }, set: { if !$0 { slide = nil } })) {
            gallery
        }
    }
    private var cover: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.045))
                if let poster {
                    CinemaPoster(url: poster, fallback: film.number)
                } else if let image = frames.first {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    VStack(spacing: 20) {
                        Image(systemName: "film").font(.system(size: 44))
                        Text("暂无封面").font(.system(size: 24))
                    }.foregroundStyle(muted)
                }
            }
            .frame(width: 374, height: 520)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.14)))
            Text("私人影院    /    影片资料").font(.system(size: 21, weight: .medium)).foregroundStyle(gold)
            if let v = version {
                Text((v.path as NSString).lastPathComponent).lineLimit(2).truncationMode(.middle)
                    .font(.system(size: 19)).foregroundStyle(muted)
            }
        }.frame(width: 374)
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text([film.number, film.year, duration].filter { !$0.isEmpty }.joined(separator: "    /    "))
                .font(.system(size: 24, weight: .semibold)).monospacedDigit().foregroundStyle(gold).lineLimit(1)
            Text(film.caption).font(.system(size: 48, weight: .bold)).minimumScaleFactor(0.73).lineLimit(2)
            Text(CatalogChinese.labels(film.genres).joined(separator: "   ·   "))
                .font(.system(size: 23, weight: .medium)).lineLimit(1).foregroundStyle(gold)
            Text("主演    " + (film.actors.isEmpty ? "暂无资料" : film.actors.joined(separator: "   /   ")))
                .font(.system(size: 24, weight: .medium)).lineLimit(1)
            Text(film.plot.isEmpty ? "暂无剧情简介" : film.plot)
                .font(.system(size: 23)).lineSpacing(5).lineLimit(3).foregroundStyle(muted)
                .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
        }.multilineTextAlignment(.leading)
    }
    private var versionButtons: some View {
        HStack(spacing: 22) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 19) {
                    ForEach(Array(film.versions.enumerated()), id: \.element.path) { index, file in
                        Button { onPlay(file) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.fill")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.restored ? "播放去码版 R" : "播放原版").font(.system(size: 24, weight: .bold))
                                    Text("\(format(file))    \(size(file))").font(.system(size: 18)).lineLimit(1)
                                }
                            }.padding(.horizontal, 24).frame(height: 82)
                        }
                        .buttonStyle(TVCardButtonStyle(cornerRadius: 15, focusedScale: 1.035))
                        .focused($current, equals: file.path)
                        .accessibilityIdentifier(index == 0 ? "cinema.play" : "cinema.version.\(index)")
                        .onPlayPauseCommand { onPlay(file) }
                    }
                }.padding(.horizontal, 8).padding(.vertical, 9)
            }.frame(height: 102)
            Button("完整资料") { expanded = true }.buttonStyle(PremiereStyle())
                .accessibilityIdentifier("cinema.more")
            Button("返回") { dismiss() }.buttonStyle(PremiereStyle())
        }.focusSection()
    }
    private func stat(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.system(size: 18)).foregroundStyle(muted)
            Text(value.isEmpty ? "—" : value).font(.system(size: 23, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.68).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var technical: some View {
        HStack(spacing: 12) {
            stat("文件大小", version.map { size($0) } ?? "")
            stat("封装格式", version.map { format($0) } ?? "")
            stat("视频编码", info?.codec ?? "")
            stat("分辨率", info?.dimensions ?? "")
            stat("平均总码率", rate)
            stat("音频编码", info?.audio ?? "")
        }.padding(21).background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 18))
    }
    private var stills: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("原片预览").font(.system(size: 22, weight: .semibold))
            HStack(spacing: 22) {
                if frames.isEmpty {
                    Text(loading ? "正在读取当前版本的画面…" : "暂无预览画面")
                        .font(.system(size: 21)).foregroundStyle(muted)
                }
                ForEach(frames.indices, id: \.self) { i in
                    Button { slide = i } label: {
                        Image(decorative: frames[i], scale: 1).resizable().scaledToFit()
                            .frame(width: 268, height: 151).clipShape(RoundedRectangle(cornerRadius: 13))
                    }.buttonStyle(TVCardButtonStyle(cornerRadius: 13, focusedScale: 1.045))
                    .accessibilityLabel("查看预览图 \(i + 1)")
                }
            }.frame(height: 156, alignment: .topLeading)
        }
    }
    private var gallery: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let slide, frames.indices.contains(slide) {
                Image(decorative: frames[slide], scale: 1).resizable().scaledToFit()
            }
            VStack {
                Spacer()
                Button("关闭预览  \((slide ?? 0) + 1) / \(frames.count)") { slide = nil }
                    .buttonStyle(PremiereStyle())
                    .onMoveCommand { direction in
                        guard let i = slide, !frames.isEmpty else { return }
                        if direction == .right { slide = (i + 1) % frames.count }
                        if direction == .left { slide = (i + frames.count - 1) % frames.count }
                    }
            }
        }.onExitCommand { slide = nil }
    }
    private var fullText: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Button("返回影片") { expanded = false }.buttonStyle(PremiereStyle())
                Text(film.caption).font(TVTokens.Typography.pageTitle)
                Text("演员    " + (film.actors.isEmpty ? "暂无资料" : film.actors.joined(separator: "、")))
                Text("类型    " + CatalogChinese.labels(film.genres).joined(separator: "  ·  ")).foregroundStyle(gold)
                if let info {
                    HStack {
                        if info.fps > 0 && info.fps.isFinite { stat("帧率", String(format: "%.2f fps", info.fps)) }
                        if info.videoKbps > 0 { stat("视频码率", String(format: "%.2f Mbps", info.videoKbps / 1000)) }
                        stat("平均总码率", rate)
                        stat("片长", duration)
                    }
                }
                Text(film.plot.isEmpty ? "暂无剧情简介" : film.plot).lineSpacing(10)
                    .fixedSize(horizontal: false, vertical: true).focusable()
            }.frame(maxWidth: .infinity, alignment: .leading).padding(80)
        }.onExitCommand { expanded = false }
    }
    private func inspect() async {
        let id = UUID()
        token = id
        frames = []; info = nil; loading = false
        #if canImport(KSPlayer) && !targetEnvironment(simulator)
        guard let file = version, let (src, entry) = page?.resolve(file, sources: env.sources) else { return }
        loading = true
        defer { if token == id { loading = false } }
        do {
            try await Task.sleep(nanoseconds: 420_000_000)
            let provider = try await env.provider(for: src)
            try Task.checkCancellation()
            guard let reader = try await provider.openSynchronousScrubReader(path: entry.path) else { return }
            if Task.isCancelled { reader.closeSync(); return }
            await LiveKeyframeScrubEngine.inspectCinema(reader) { details, frame in
                guard token == id, !Task.isCancelled else { return }
                info = details
                if let frame { frames.append(frame) }
            }
        } catch { return }
        #endif
    }
}
