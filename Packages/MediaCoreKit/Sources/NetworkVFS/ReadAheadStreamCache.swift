import Foundation

/// 底层随机读数据源（SMB 常驻句柄 / WebDAV Range 请求都实现它）。
public protocol StreamChunkSource: Sendable {
    func contentLength() async throws -> Int64
    func read(offset: Int64, length: Int) async throws -> Data
}

/// 预读缓存配置。结合 AuraTV 高并发预读与 CineDeckTV Jetsam 192 MB 安全硬上限。
public struct ReadAheadCacheConfig: Sendable {
    /// 常规播放分块大小：2 MB（始终固定用于 chunks 字典索引，绝不与快进微缓存混用）。
    public var chunkSize: Int = 2 * 1024 * 1024
    /// Jetsam 硬上限：<= 192 MB，默认 96 MB。
    public var maxCacheBytes: Int = 96 * 1024 * 1024
    /// 头尾保护上限：16 MB（覆盖 10–14 MB 的尾部 moov）。
    public var maxProtectedEdgeBytes: Int = 16 * 1024 * 1024
    /// 头尾保护下限：4 MB。
    public var minProtectedEdgeBytes: Int = 4 * 1024 * 1024
    /// 快进模式单次微缓存：384 KB（单次 SMB 请求命中 98% I 帧且不挤压常规缓存）。
    public var scrubBypassChunkSize: Int = 256 * 1024
    /// 顺序播放向前预读块数（单队列顺序预读 2 块 = 4 MB，避免阻塞串行 SMB2 readQueue）。
    public var readAheadChunkCount: Int = 2
    /// 大跨度随机跳判定阈值（触发立即取消旧预读任务）。
    public var largeSeekThresholdBytes: Int64 = 8 * 1024 * 1024

    public init() {}

    /// 动态头尾保护量：min(16MB, max(4MB, maxCacheBytes / 4))。
    public var protectedEdgeBytes: Int {
        min(maxProtectedEdgeBytes, max(minProtectedEdgeBytes, maxCacheBytes / 4))
    }
}

/// 2 MB 固定分块 + 头尾 moov 钉住 + LRU 淘汰 + 多窗口自适应 快进微缓存 + 并发多块顺序预读。
public actor ReadAheadStreamCache {
    public struct Statistics: Sendable, Equatable {
        public var hits: Int = 0
        public var misses: Int = 0
        public var evictions: Int = 0
        public var bytesFetched: Int = 0
        public var cachedBytes: Int = 0
        public var prefetches: Int = 0
    }

    private let source: any StreamChunkSource
    private let config: ReadAheadCacheConfig
    /// 始终以 fixed config.chunkSize (2 MB) 为索引单位，永不因 scrubMode 切换而错位。
    private var chunks: [Int64: Data] = [:]
    private var lastUse: [Int64: UInt64] = [:]
    private var clock: UInt64 = 0
    private var totalSize: Int64 = -1
    private var scrubMode = false
    private var pinnedHeadChunks: Set<Int64> = []
    private var pinnedTailChunks: Set<Int64> = []

    /// 快进模式专用多窗口自适应 微缓存（与 2 MB 主缓存字典物理隔离）。
    private var previewBytes = LiveRangeWindow()
    private var previewEpoch: UInt64 = 0
    private struct PendingPreview {
        let id: UInt64
        let end: Int64
        let task: Task<Data, Error>
    }
    private var pendingPreview: [Int64: PendingPreview] = [:]
    private var flightID: UInt64 = 0
    private var cacheEpoch: UInt64 = 0

    private func clearPreview() {
        previewEpoch &+= 1
        for flight in pendingPreview.values { flight.task.cancel() }
        pendingPreview.removeAll(keepingCapacity: true)
        previewBytes.reset()
    }

    /// 单队列顺序预读与 in-flight 去重（确保前台紧急读取永远优先于后台预读）。
    private var inFlightLoads: [Int64: Task<Data, Error>] = [:]
    private var prefetchTask: Task<Void, Never>?
    private var prefetchGeneration: UInt64 = 0
    private var lastSequentialEnd: Int64 = -1
    private var foregroundReadsInProgress: Int = 0

    public private(set) var statistics = Statistics()

    public init(source: any StreamChunkSource, config: ReadAheadCacheConfig = .init()) {
        self.source = source
        self.config = config
    }

    public var isScrubMode: Bool { scrubMode }
    public var contentSize: Int64 { totalSize }

    /// 进入/退出快进绕行：绕行时启用多窗口自适应 微缓存并立即取消后台预读，绝不破坏主缓存索引。
    public func setScrubMode(_ enabled: Bool) {
        guard scrubMode != enabled else { return }
        scrubMode = enabled
        if enabled {
            cancelBackgroundPrefetch()
            // Keep the bounded LRU warm for reverse and resume; scrub misses use a separate window.
            lastSequentialEnd = -1
        } else {
            clearPreview()
        }
    }

    /// 打开文件后非阻塞初始化：记录总长与头尾钉住集合（仅在显式提供 <= 24 MB 的尾部 moov 区间时主动预载）。
    public func prepare(totalSize size: Int64, moovOffset: Int64? = nil, moovLength: Int = 0) async throws {
        totalSize = size
        guard size > 0 else { return }
        let protect = Int64(config.protectedEdgeBytes)
        let headRange = Int64(0)..<min(size, protect)
        let tailStart = max(0, size - protect)
        pinnedHeadChunks = Set(chunkIndexes(for: headRange))
        pinnedTailChunks = Set(chunkIndexes(for: tailStart..<size))
        if let moovOffset, moovOffset >= 0, moovOffset < size, moovLength > 0, moovLength <= 24 * 1024 * 1024 {
            let moovEnd = moovOffset + min(size - moovOffset, Int64(moovLength))
            try await prefetch(ranges: [moovOffset..<moovEnd])
        }
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0, offset >= 0 else { return Data() }
        if totalSize < 0 { totalSize = try await source.contentLength() }
        let upper = min(Int64(length), max(0, totalSize - offset))
        guard upper > 0 else { return Data() }

        if scrubMode {
            return try await readDuringScrub(offset: offset, length: Int(upper))
        }

        // 大跨度跳转时立即取消旧顺序预读任务，释放局域网带宽。
        if lastSequentialEnd >= 0 && abs(offset - lastSequentialEnd) > config.largeSeekThresholdBytes {
            cancelBackgroundPrefetch()
        }

        let range = offset..<(offset + upper)
        let indexes = chunkIndexes(for: range)

        foregroundReadsInProgress += 1
        defer { foregroundReadsInProgress = max(0, foregroundReadsInProgress - 1) }

        var out = Data(capacity: Int(upper))
        for idx in indexes {
            try Task.checkCancellation()
            let chunk = try await obtainMainChunk(idx)
            let chunkStart = idx * Int64(config.chunkSize)
            let localStart = max(0, Int(offset - chunkStart))
            let localEnd = min(chunk.count, Int(offset + upper - chunkStart))
            if localEnd > localStart {
                let base = chunk.startIndex
                out.append(chunk[(base + localStart)..<(base + localEnd)])
            }
        }

        let endOffset = offset + upper
        let advancedForward = (lastSequentialEnd >= 0 && endOffset > lastSequentialEnd)
        lastSequentialEnd = endOffset

        if advancedForward, let lastIdx = indexes.last {
            schedulePrefetch(afterChunk: lastIdx)
        }
        return out
    }

    /// 仅探测 MP4 顶部 atoms，定位 moov（最多走 16 步；覆盖 moov 在 5 GB 文件末尾的情况）。
    public func locateMP4Moov() async throws -> (offset: Int64, length: Int)? {
        if totalSize < 0 { totalSize = try await source.contentLength() }
        var cursor: Int64 = 0
        for _ in 0..<16 {
            let header = try await read(offset: cursor, length: 16)
            guard header.count >= 8 else { return nil }
            let size32 = header.readBigEndianUInt32(at: 0)
            let base = header.startIndex
            let type = String(bytes: header[(base + 4)..<(base + 8)], encoding: .ascii) ?? ""
            var atomSize = Int64(size32)
            var headerLen: Int64 = 8
            if size32 == 1 {
                guard header.count >= 16 else { return nil }
                atomSize = Int64(bitPattern: header.readBigEndianUInt64(at: 8))
                headerLen = 16
            } else if size32 == 0 {
                atomSize = totalSize - cursor
            }
            guard atomSize >= headerLen, atomSize <= totalSize - cursor else { return nil }
            if type == "moov" {
                return (cursor, Int(min(atomSize, Int64(Int.max))))
            }
            cursor += atomSize
            if cursor >= totalSize { return nil }
        }
        return nil
    }

    /// 供本地 HTTP 代理获取总长度（首次调用会探测一次）。
    public func fetchContentSize() async throws -> Int64 {
        if totalSize < 0 { totalSize = try await source.contentLength() }
        return totalSize
    }

    public func trimAll() {
        cancelBackgroundPrefetch()
        for (_, task) in inFlightLoads { task.cancel() }
        inFlightLoads.removeAll()
        chunks.removeAll()
        lastUse.removeAll()
        cacheEpoch &+= 1
        clearPreview()
        recalcCachedBytes()
    }

    // MARK: - 内部实现

    private func readDuringScrub(offset: Int64, length: Int) async throws -> Data {
        let range = offset..<(offset + Int64(length))
        let indexes = chunkIndexes(for: range)
        if indexes.allSatisfy({ chunks[$0] != nil }) {
            var out = Data(capacity: length)
            for idx in indexes {
                if let chunk = chunks[idx] {
                    touch(idx)
                    statistics.hits += 1
                    let chunkStart = idx * Int64(config.chunkSize)
                    let localStart = max(0, Int(offset - chunkStart))
                    let localEnd = min(chunk.count, Int(offset + Int64(length) - chunkStart))
                    if localEnd > localStart {
                        let base = chunk.startIndex
                        out.append(chunk[(base + localStart)..<(base + localEnd)])
                    }
                }
            }
            return out
        }

        if let hit = previewBytes.lookup(offset: offset, count: length) {
            statistics.hits += 1
            return Data(hit)
        }
        // Overlapping HTTP range requests share a read; partial SMB reads do
        // not masquerade as EOF. No frame or byte windows persist on disk.
        let epoch = previewEpoch
        var result = Data(capacity: length)
        while result.count < length {
            try Task.checkCancellation()
            guard scrubMode, epoch == previewEpoch else { throw CancellationError() }
            let cursor = offset + Int64(result.count)
            let need = length - result.count
            if let hit = previewBytes.lookup(offset: cursor, count: need, partial: true) {
                statistics.hits += 1
                result.append(hit)
                continue
            }
            let base: Int64
            let flight: PendingPreview
            let owned: Bool
            if let other = pendingPreview.first(where: { $0.key <= cursor && cursor < $0.value.end }) {
                base = other.key
                flight = other.value
                owned = false
                statistics.hits += 1
            } else {
                let amount = previewBytes.fetchLength(offset: cursor, want: min(need, 2 * 1024 * 1024),
                    size: totalSize, base: config.scrubBypassChunkSize)
                let source = self.source
                flightID &+= 1
                base = cursor
                flight = PendingPreview(id: flightID, end: cursor + Int64(amount), task: Task {
                    try Task.checkCancellation()
                    return try await source.read(offset: cursor, length: amount)
                })
                pendingPreview[cursor] = flight
                statistics.misses += 1
                owned = true
            }
            let loaded: Data
            do { loaded = try await flight.task.value }
            catch {
                if pendingPreview[base]?.id == flight.id { pendingPreview[base] = nil }
                throw error
            }
            guard scrubMode, epoch == previewEpoch else { throw CancellationError() }
            guard !loaded.isEmpty, loaded.count <= Int(flight.end - base) else {
                if pendingPreview[base]?.id == flight.id { pendingPreview[base] = nil }
                throw URLError(.badServerResponse)
            }
            if pendingPreview[base]?.id == flight.id {
                pendingPreview[base] = nil
                statistics.bytesFetched += loaded.count
                previewBytes.store(loaded, at: base)
            }
            try Task.checkCancellation()
            let skip = Int(cursor - base)
            if skip >= loaded.count {
                if owned { throw URLError(.badServerResponse) }
                continue
            }
            result.append(contentsOf: loaded.dropFirst(skip).prefix(need))
        }
        return result
    }

    private func obtainMainChunk(_ index: Int64) async throws -> Data {
        if let existing = chunks[index] {
            touch(index)
            statistics.hits += 1
            return existing
        }

        let token = cacheEpoch
        if let task = inFlightLoads[index] {
            statistics.hits += 1
            let bytes = try await task.value
            guard token == cacheEpoch else { throw CancellationError() }
            return bytes
        }

        statistics.misses += 1
        let chunkSize = config.chunkSize
        let sizeSnapshot = totalSize
        let sourceRef = source
        let task = Task<Data, Error> {
            let offset = index * Int64(chunkSize)
            let wanted = sizeSnapshot >= 0 ? min(chunkSize, Int(max(0, sizeSnapshot - offset))) : chunkSize
            let first = try await sourceRef.read(offset: offset, length: wanted)
            if first.count == wanted { return first }
            // Never publish a truncated interior chunk: it would silently splice two offsets.
            var bytes = Data(first.prefix(wanted))
            while bytes.count < wanted {
                try Task.checkCancellation()
                let remaining = wanted - bytes.count
                let part = try await sourceRef.read(offset: offset + Int64(bytes.count), length: remaining)
                guard !part.isEmpty else { throw URLError(.badServerResponse) }
                bytes.append(part.prefix(remaining))
            }
            return bytes
        }
        inFlightLoads[index] = task
        do {
            let data = try await task.value
            guard token == cacheEpoch else { throw CancellationError() }
            inFlightLoads.removeValue(forKey: index)
            chunks[index] = Data(data)
            touch(index)
            statistics.bytesFetched += data.count
            evictIfNeeded()
            recalcCachedBytes()
            return data
        } catch {
            if token == cacheEpoch { inFlightLoads.removeValue(forKey: index) }
            throw error
        }
    }

    private func schedulePrefetch(afterChunk lastIdx: Int64) {
        guard !scrubMode, config.readAheadChunkCount > 0, totalSize > 0 else { return }
        let maxChunkIdx = (totalSize - 1) / Int64(config.chunkSize)
        let targets = (1...config.readAheadChunkCount).compactMap { delta -> Int64? in
            let nextIdx = lastIdx + Int64(delta)
            guard nextIdx <= maxChunkIdx else { return nil }
            guard chunks[nextIdx] == nil, inFlightLoads[nextIdx] == nil else { return nil }
            return nextIdx
        }
        guard !targets.isEmpty else { return }

        prefetchTask?.cancel()
        prefetchGeneration &+= 1
        let gen = prefetchGeneration
        prefetchTask = Task<Void, Never>(priority: .utility) { [weak self] in
            guard let self else { return }
            for nextIdx in targets {
                if Task.isCancelled { return }
                await self.prefetchSingleChunkIfIdle(nextIdx, generation: gen)
            }
            await self.clearPrefetchTaskIfCurrent(generation: gen)
        }
    }

    private func clearPrefetchTaskIfCurrent(generation: UInt64) {
        if prefetchGeneration == generation {
            prefetchTask = nil
        }
    }

    private func prefetchSingleChunkIfIdle(_ index: Int64, generation: UInt64) async {
        for _ in 0..<8 {
            if Task.isCancelled || scrubMode || prefetchGeneration != generation { return }
            if foregroundReadsInProgress <= 0 { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        guard !Task.isCancelled,
              !scrubMode,
              prefetchGeneration == generation,
              chunks[index] == nil,
              inFlightLoads[index] == nil else { return }
        do {
            _ = try await obtainMainChunk(index)
            statistics.prefetches += 1
        } catch {
            // 后台预读失败静默忽略，真正消费时再报错
        }
    }

    private func cancelBackgroundPrefetch() {
        prefetchGeneration &+= 1
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    private func chunkIndexes(for range: Range<Int64>) -> [Int64] {
        let size = Int64(config.chunkSize)
        guard range.upperBound > range.lowerBound else { return [] }
        let first = range.lowerBound / size
        let last = (range.upperBound - 1) / size
        return Array(first...last)
    }

    private func prefetch(ranges: [Range<Int64>]) async throws {
        for range in ranges {
            for index in chunkIndexes(for: range) where chunks[index] == nil {
                _ = try await obtainMainChunk(index)
            }
        }
    }

    private func touch(_ index: Int64) {
        clock &+= 1
        lastUse[index] = clock
    }

    private func evictIfNeeded() {
        let pinned = pinnedHeadChunks.union(pinnedTailChunks)
        var totalCached = chunks.values.reduce(0) { $0 + $1.count }
        while totalCached > config.maxCacheBytes {
            let unpinned = lastUse.filter { !pinned.contains($0.key) }
            let candidates = unpinned.isEmpty ? lastUse : unpinned
            guard let victim = candidates.min(by: { $0.value < $1.value })?.key else { break }
            let removedSize = chunks.removeValue(forKey: victim)?.count ?? 0
            lastUse.removeValue(forKey: victim)
            totalCached -= removedSize
            statistics.evictions += 1
        }
    }

    private func recalcCachedBytes() {
        statistics.cachedBytes = chunks.values.reduce(0) { $0 + $1.count }
    }
}

extension Data {
    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        guard count >= offset + 4 else { return 0 }
        let b0 = UInt32(self[startIndex + offset])
        let b1 = UInt32(self[startIndex + offset + 1])
        let b2 = UInt32(self[startIndex + offset + 2])
        let b3 = UInt32(self[startIndex + offset + 3])
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
    }

    func readBigEndianUInt64(at offset: Int) -> UInt64 {
        guard count >= offset + 8 else { return 0 }
        var value: UInt64 = 0
        for i in 0..<8 { value = (value << 8) | UInt64(self[startIndex + offset + i]) }
        return value
    }
}
