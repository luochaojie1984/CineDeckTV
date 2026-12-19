import SwiftUI
import NetworkVFS
import AppPreferences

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
    private var client: CinemaService?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var connecting = false
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CinemaLastPage.json")

    func start(preview: Bool) {
        guard !paired else { return }
        if preview {
            paired = true
            let film = CinemaFilm(id: "preview", title: "夜行列车", number: "TEST-001", year: "2026", poster: "",
                                  plot: "模拟器界面检查", actors: [], genres: ["剧情"], versions: [
                CinemaVersion(path: "test.mkv", size: 1024, restored: false),
                CinemaVersion(path: "test-R.mkv", size: 1024, restored: true)])
            page = CinemaPage(host: "nas.local", share: "Movies", total: 1, items: [film], facets: ["genre":["剧情"]])
        } else if let saved = KeychainCredentialStore.password(accountID: Self.account),
                  let connected = try? CinemaService(code: saved) {
            paired = true
            client = connected
            if let data = try? Data(contentsOf: cache) { page = try? JSONDecoder().decode(CinemaPage.self, from: data) }
            requestPage()
        }
    }
    func pair(_ raw: String) async {
        guard !connecting else { return }
        connecting = true
        loading = true
        defer { connecting = false; loading = false }
        do {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let service = try CinemaService(code: code)
            let first: CinemaPage = try await service.request("library")
            try KeychainCredentialStore.save(password: code, accountID: Self.account)
            client = service
            paired = true
            page = first
            message = ""
            save(first)
        } catch { message = (error as? CinemaFailure)?.localizedDescription ?? "配对失败，请核对服务地址和配对码" }
    }
    private func save(_ result: CinemaPage) {
        if let data = try? JSONEncoder().encode(result) { try? data.write(to: cache, options: .atomic) }
    }
    func forget() {
        task?.cancel()
        commandID = UUID()
        syncing = false; job = nil; statusUnavailable = false
        generation = UUID()
        client?.session.invalidateAndCancel()
        client = nil
        KeychainCredentialStore.delete(accountID: Self.account)
        try? FileManager.default.removeItem(at: cache)
        page = nil; paired = false; filters = [:]; offset = 0; message = ""; loading = false
    }
    func requestPage(_ start: Int = 0, notice: String = "") {
        guard let client else { return }
        task?.cancel()
        let ticket = UUID()
        generation = ticket
        var query = filters
        query["offset"] = String(start)
        loading = true
        message = ""
        task = Task { [weak self] in
            do {
                let result: CinemaPage = try await client.request("library", query)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.page = result; self.offset = start; self.loading = false; self.message = notice
                if start == 0 && self.filters.isEmpty { self.save(result) }
            } catch {
                guard let self, self.generation == ticket else { return }
                self.loading = false
                self.message = (error as? CinemaFailure)?.localizedDescription ?? "连接中断 · 保留上次列表"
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
        while !Task.isCancelled {
            let ticket = commandID
            if !syncing {
                do {
                    let next: CinemaJob = try await client.request("status")
                    guard !Task.isCancelled else { return }
                    if ticket == commandID {
                        let finished = (job?.queued ?? 0) > 0 && next.queued == 0
                        let updated = job?.state == "running" && next.state == "done"
                        job = next; statusUnavailable = false
                        if (finished || updated) && !loading && message.isEmpty { requestPage(offset) }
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
    @StateObject private var model = TheaterModel()
    @State private var code = ""
    @State private var search = ""
    @State private var selected: CinemaFilm?
    @State private var queued: CinemaVersion?
    @State private var lastFilm: String?
    @FocusState private var focused: String?
    @FocusState private var syncFocus: Bool
    @State private var confirmForget = false
    private var preview: Bool { env.previewScenario == .cinema }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 22) {
                Text("影院").font(TVTokens.Typography.pageTitle)
                Text("C I N E D E C K").font(.system(size: 18, weight: .medium, design: .serif))
                    .foregroundStyle(TVTokens.Color.accent)
                Spacer()
                if model.loading { ProgressView() }
                if model.paired {
                    Button { model.requestPage(model.offset) } label: { Label("刷新", systemImage: "arrow.clockwise") }
                        .buttonStyle(PremiereStyle())
                    Button {
                        let action = model.job?.action ?? "sync"
                        Task { await model.sync(action) }
                    } label: {
                        Label(model.syncing ? "提交中" : model.job?.label ?? "一键刮削", systemImage: model.job?.icon ?? "sparkles")
                    }
                    .buttonStyle(PremiereStyle())
                    .focused($syncFocus)
                    .accessibilityIdentifier("cinema.sync")
                    .allowsHitTesting(!model.syncing)
                }
            }.focusSection()
            if model.paired { library } else { pairing }
        }
        .padding(.horizontal, 100).padding(.vertical, 34)
        .onAppear { model.start(preview: preview) }
        .task(id: model.paired) { if !preview { await model.monitor() } }
        .onExitCommand {
            if selected != nil { selected = nil }
            else if !model.filters.isEmpty || model.offset > 0 {
                search = ""; model.filters = [:]; model.requestPage()
            } else { onHome() }
        }
        .fullScreenCover(item: $selected, onDismiss: {
            if let choice = queued {
                queued = nil
                play(choice)
            } else { focused = lastFilm }
        }) { film in
            CinemaDetails(film: film) { file in queued = file; selected = nil }
        }
        .onChange(of: env.playerClosed) { _, _ in
            if let lastFilm { focused = lastFilm }
        }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 28) {
            Label("连接私人影院", systemImage: "lock.shield").font(.system(size: 34, weight: .medium))
            Text("在同一局域网内，粘贴服务器配对码。原片仍从你已添加的 SMB 文件源直接播放。")
                .font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.secondaryText)
            SecureField("服务器配对码", text: $code)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack(spacing: 22) {
                Button("连接影院") { Task { await model.pair(code); code = "" } }
                    .buttonStyle(PremiereStyle()).disabled(model.loading || code.isEmpty)
                Button("返回极简模式", action: onHome).buttonStyle(PremiereStyle())
            }
            Text(model.message).font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.accent)
        }.padding(52).tvGlassSurface(cornerRadius: 30)
            .frame(maxWidth: 1150, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private var library: some View {
        HStack(spacing: 18) {
            TextField("片名、番号、演员", text: $search).frame(maxWidth: 390)
                .onSubmit { apply("q", search) }
            Button("搜索") { apply("q", search) }.buttonStyle(PremiereStyle())
            facet("genre","类型")
            facet("actor","女优")
            facet("year","年份")
            facet("edition","版本")
            Button("重置") { search = ""; model.filters = [:]; model.requestPage() }.buttonStyle(PremiereStyle())
        }.focusSection()
        HStack {
            Text("\(model.page?.total ?? 0) 部").monospacedDigit()
            Text(model.message.isEmpty ? (model.statusUnavailable ? "进度暂不可用 · 正在重连" : model.job?.progress ?? "") : model.message)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78).foregroundStyle(TVTokens.Color.accent)
            Spacer()
            Menu {
                if model.job?.enabled == true {
                    Button("查看待核对") { apply("queue", "review") }
                    Button("查看失败") { apply("queue", "failed") }
                    Button("查看待处理") { apply("queue", "pending") }
                    if (model.job?.failed ?? 0) > 0 {
                        Button("仅重试失败项") { Task { await model.sync("retry") } }
                    }
                }
                Button("回到极简模式", action: onHome)
                if !preview { Button("解除配对", role: .destructive) { confirmForget = true } }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("影院选项") }
            .confirmationDialog("解除配对并清除电视缓存？", isPresented: $confirmForget) {
                Button("解除配对", role: .destructive) { model.forget() }
            }
        }.font(TVTokens.Typography.secondary).foregroundStyle(TVTokens.Color.secondaryText)
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 5), spacing: 24) {
                    ForEach(model.page?.items ?? []) { film in
                        Button {
                            lastFilm = film.id
                            selected = film
                        } label: { CinemaTile(film: film) }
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
                    if page.items.isEmpty { Text("没有匹配的影片").padding(48) }
                    HStack(spacing: 24) {
                        if model.offset > 0 {
                            Button("上一页") { model.requestPage(max(0, model.offset - 60)) }.buttonStyle(PremiereStyle())
                        }
                        if model.offset + page.items.count < page.total {
                            Button("下一页") { model.requestPage(model.offset + 60) }.buttonStyle(PremiereStyle())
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
        model.filters[key] = value.isEmpty ? nil : value
        model.requestPage()
    }
    private func facet(_ key: String, _ title: String) -> some View {
        Menu {
            Button("全部" + title) { apply(key, "") }
            ForEach(model.page?.facets[key] ?? [], id: \.self) { option in
                Button(option) { apply(key, option) }
            }
        } label: {
            Text(model.filters[key] ?? title).lineLimit(1).frame(maxWidth: 162)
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

private struct CinemaTile: View {
    let film: CinemaFilm
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let url = URL(string: film.poster), url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() }
                    else { Text(film.number).font(.headline) }
                }
                .frame(maxWidth: .infinity).frame(height: 244)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
            Text(film.caption).font(.system(size: 24, weight: .medium)).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading).truncationMode(.middle)
            Text([film.year, film.actors.first ?? "", film.versions.count > 1 ? "\(film.versions.count) 个版本" : film.number]
                .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                .font(.system(size: 18)).lineLimit(1).foregroundStyle(TVTokens.Color.accent)
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CinemaDetails: View {
    @Environment(\.dismiss) private var dismiss
    let film: CinemaFilm
    let onPlay: (CinemaVersion) -> Void
    @FocusState private var current: String?
    var body: some View {
        ZStack {
            CinemaAmbientBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text([film.number,film.year].filter { !$0.isEmpty }.joined(separator: "   /   "))
                        .foregroundStyle(TVTokens.Color.accent)
                    Text(film.caption).font(TVTokens.Typography.pageTitle).lineLimit(2)
                    Text((film.actors + film.genres).joined(separator: "    ")).lineLimit(3)
                        .font(TVTokens.Typography.secondary)
                    if !film.plot.isEmpty { Text(film.plot).lineLimit(4).font(.system(size: 24)) }
                    ForEach(film.versions) { v in
                        Button { onPlay(v) } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text(v.restored ? "去码版 R" : "播放").font(TVTokens.Typography.button)
                                Text(v.path).lineLimit(1).truncationMode(.middle).font(.system(size: 19))
                                Spacer()
                                if v.size > 0 { Text(ByteCountFormatter.string(fromByteCount: v.size, countStyle: .file)) }
                            }.padding(26)
                        }
                        .buttonStyle(TVCardButtonStyle(focusedScale: 1.01))
                        .focused($current, equals: v.path)
                        .accessibilityIdentifier("cinema.play")
                    }
                    Button("返回") { dismiss() }.buttonStyle(PremiereStyle())
                }.padding(.horizontal, 132).padding(.vertical, 110)
            }
        }.defaultFocus($current, film.versions.first?.path)
            .onExitCommand { dismiss() }
    }
}
