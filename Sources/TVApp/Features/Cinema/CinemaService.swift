import Foundation
import Security
import CryptoKit
import NetworkVFS

struct CinemaVersion: Codable, Identifiable, Sendable {
    let path: String
    let size: Int64
    let restored: Bool
    var id: String { path }
}

struct CinemaFilm: Codable, Identifiable, Sendable {
    let id, title, number, year, poster, plot: String
    let actors, genres: [String]
    let versions: [CinemaVersion]
    var caption: String {
        title + (!versions.isEmpty && versions.allSatisfy(\.restored) ? " R" : "")
    }
}

struct CinemaPage: Codable, Sendable {
    let host, share: String
    let total: Int
    let items: [CinemaFilm]
    let facets: [String: [String]]

    func resolve(_ file: CinemaVersion, sources: [MediaSourceConfig]) -> (MediaSourceConfig, VFSEntry)? {
        let parts = file.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !share.contains("/"), !share.contains("\\"), !["", ".", ".."].contains(share),
              !file.path.contains("\\"), !file.path.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let full = [share] + parts
        let candidates = sources.filter { $0.kind == .smb && $0.host.lowercased() == host.lowercased() }
            .sorted { $0.sharePath.count > $1.sharePath.count }
        for src in candidates {
            let base = src.sharePath.split(separator: "/").map(String.init)
            guard base.count < full.count, zip(base, full).allSatisfy({ $0.0.caseInsensitiveCompare($0.1) == .orderedSame }) else { continue }
            let path = "/" + full.dropFirst(base.count).joined(separator: "/")
            let entry = VFSEntry(path: path, name: full.last ?? path, isDirectory: false, size: file.size, modifiedAt: nil)
            if entry.isVideo { return (src, entry) }
        }
        return nil
    }
}

struct CinemaJob: Decodable, Sendable {
    let state: String
    let checked, changed, matched, pending: Int
    // All optional to keep the previous LAN server readable during upgrade.
    let total, completed, enriched, review, failed, queued, excluded: Int?
    let enabled, paused: Bool?
    let issue: String?

    var canPause: Bool { enabled == true && (queued ?? 0) > 0 && paused != true }
    var action: String { paused == true ? "resume" : (canPause ? "pause" : "sync") }
    var label: String {
        switch action {
        case "resume": return "继续补齐"
        case "pause": return "暂停补齐"
        default: return enabled == true ? "增量更新" : "一键刮削"
        }
    }
    var icon: String { paused == true ? "play.fill" : (canPause ? "pause.fill" : "sparkles") }
    var progress: String {
        guard enabled == true, let total else {
            if enabled == false { return "首次补齐已有索引，之后自动增量更新" }
            return state == "running" ? "正在检查增量" : "上次匹配 \(matched) 部 · 待处理 \(pending)"
        }
        let phase: String
        switch issue {
        case "mount": phase = "等待只读挂载"
        case "provider": phase = "来源受限 · 自动重试"
        case "network": phase = "网络异常 · 自动重试"
        case "worker": phase = "任务中断 · 自动重试"
        default: phase = canPause ? "后台补齐" : (state == "running" ? "检查新增" : "自动增量")
        }
        let hidden = (excluded ?? 0) > 0 ? "  ·  已过滤 \(excluded ?? 0)" : ""
        return "\(paused == true ? "已暂停" : phase)  \(completed ?? 0)/\(total)  ·  匹配 \(enriched ?? 0)  ·  待核对 \(review ?? 0)  ·  失败 \(failed ?? 0)" + hidden
    }
}

enum CinemaFailure: LocalizedError {
    case pairing, offline, mismatch, mount
    var errorDescription: String? {
        switch self {
        case .pairing: return "配对码无效或已更新，请重新配对"
        case .offline: return "无法连接影院服务，请检查局域网与服务状态"
        case .mount: return "只读共享未就绪，已保留原有索引"
        case .mismatch: return "请在文件源中添加影院对应的 SMB 共享，再返回播放"
        }
    }
}

/// Pinned private LAN identity. Reject redirects, including redirects to a different LAN host.
private final class CinemaTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let host: String
    let digest: String
    init(host: String, digest: String) { self.host = host; self.digest = digest }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.host == host,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)).base64EncodedString() == digest,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct CinemaService: Sendable {
    let host, key: String
    let cacheKey: String
    let session: URLSession
    init(code: String) throws {
        let fields = code.components(separatedBy: "|")
        guard fields.count == 4, fields[0] == "CD1",
              fields[1].split(separator: ".").compactMap({ UInt8($0) }).map({ String($0) }).joined(separator: ".") == fields[1],
              fields[1].components(separatedBy: ".").count == 4,
              Data(base64Encoded: fields[2])?.count == 32,
              fields[3].count == 43, fields[3].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        else { throw CinemaFailure.pairing }
        cacheKey = SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
        host = fields[1]
        key = fields[3]
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: CinemaTrust(host: fields[1], digest: fields[2]), delegateQueue: nil)
    }
    func request<T: Decodable & Sendable>(_ endpoint: String, _ query: [String: String] = [:], post: Bool = false) async throws -> T {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = 39483
        components.path = "/v1/" + endpoint
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { throw CinemaFailure.pairing }
        var req = URLRequest(url: url)
        req.httpMethod = post ? "POST" : "GET"
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200, 202: return try JSONDecoder().decode(T.self, from: data)
        case 401: throw CinemaFailure.pairing
        case 503: throw CinemaFailure.mount
        default: throw CinemaFailure.offline
        }
    }
}
