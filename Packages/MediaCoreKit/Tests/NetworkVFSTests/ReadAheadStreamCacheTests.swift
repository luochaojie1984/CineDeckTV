import Testing
import Foundation
@testable import NetworkVFS

/// 内存数据源：记录读取次数，用于验证缓存命中与头尾钉住。
final class MemorySource: @unchecked Sendable, StreamChunkSource {
    private let data: Data
    nonisolated(unsafe) private(set) var readCount = 0

    init(size: Int) {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in 0..<size { bytes[i] = UInt8(i % 251) }
        data = Data(bytes)
    }

    func contentLength() async throws -> Int64 { Int64(data.count) }

    func read(offset: Int64, length: Int) async throws -> Data {
        readCount += 1
        let start = Int(offset)
        let end = min(data.count, start + length)
        guard start < end else { return Data() }
        return data.subdata(in: start..<end)
    }
}

@Suite("ReadAheadStreamCache")
struct ReadAheadStreamCacheTests {
    @Test("整块读取内容正确")
    func readsExactBytes() async throws {
        let source = MemorySource(size: 5 * 1024 * 1024)
        let cache = ReadAheadStreamCache(source: source)
        let data = try await cache.read(offset: 1024, length: 4096)
        #expect(data.count == 4096)
        #expect(data == source.readSync(offset: 1024, length: 4096))
    }

    @Test("第二次读取命中缓存")
    func secondReadHitsCache() async throws {
        let source = MemorySource(size: 4 * 1024 * 1024)
        let cache = ReadAheadStreamCache(source: source)
        _ = try await cache.read(offset: 0, length: 2048)
        let afterFirst = source.readCount
        _ = try await cache.read(offset: 0, length: 2048)
        let afterSecond = source.readCount
        #expect(afterSecond == afterFirst)
    }

    @Test("快进绕行切换到 512KB 微缓存")
    func scrubModeUsesSmallChunks() async throws {
        let source = MemorySource(size: 8 * 1024 * 1024)
        let cache = ReadAheadStreamCache(source: source)
        await cache.setScrubMode(true)
        let isScrub = await cache.isScrubMode
        #expect(isScrub)
        _ = try await cache.read(offset: 3_000_000, length: 1024)
        let stats = await cache.statistics
        #expect(stats.bytesFetched <= 512 * 1024 + 4096)
    }

    @Test("头尾保护块在 LRU 淘汰后仍保留")
    func protectsEdges() async throws {
        var config = ReadAheadCacheConfig()
        config.maxCacheBytes = 8 * 1024 * 1024
        let total = 40 * 1024 * 1024
        let source = MemorySource(size: total)
        let cache = ReadAheadStreamCache(source: source, config: config)
        try await cache.prepare(totalSize: Int64(total))
        for i in 0..<20 {
            _ = try await cache.read(offset: Int64(16 * 1024 * 1024 + i * 512 * 1024), length: 1024)
        }
        let head = try await cache.read(offset: 0, length: 1024)
        let tail = try await cache.read(offset: Int64(total - 1024), length: 1024)
        #expect(head.count == 1024)
        #expect(tail.count == 1024)
    }

    @Test("底层返回非零 startIndex 的 Data 切片时读取与快进微缓存均不越界")
    func handlesNonZeroStartIndexSlices() async throws {
        struct SlicedChunkSource: StreamChunkSource {
            let backing: Data = Data((0..<(4 * 1024 * 1024)).map { UInt8($0 % 251) })
            func contentLength() async throws -> Int64 { Int64(backing.count) }
            func read(offset: Int64, length: Int) async throws -> Data {
                let start = Int(offset)
                let end = min(backing.count, start + length)
                guard start < end else { return Data() }
                // 返回带非零 startIndex 的原始 slice！
                return backing[start..<end]
            }
        }
        let cache = ReadAheadStreamCache(source: SlicedChunkSource())
        let a = try await cache.read(offset: 100, length: 512)
        #expect(a.count == 512)
        #expect(a[a.startIndex] == UInt8(100 % 251))

        await cache.setScrubMode(true)
        let b = try await cache.read(offset: 1_500_000, length: 1024)
        let c = try await cache.read(offset: 1_500_512, length: 512)
        #expect(b.count == 1024)
        #expect(c.count == 512)
        #expect(c[c.startIndex] == UInt8(1_500_512 % 251))
    }
}


extension MemorySource {
    func readSync(offset: Int, length: Int) -> Data {
        data.subdata(in: offset..<min(data.count, offset + length))
    }
}

@Suite("Shuttle I/O")
struct ShuttleIOTests {
    @Test("Reverse and resume reuse the most recent interior block")
    func warmReverse() async throws {
        let source = MemorySource(size: 65536)
        var config = ReadAheadCacheConfig()
        config.chunkSize = 4096
        config.maxProtectedEdgeBytes = 4096
        config.readAheadChunkCount = 0
        let cache = ReadAheadStreamCache(source: source, config: config)
        try await cache.prepare(totalSize: 65536)
        let first = try await cache.read(offset: 31000, length: 300)
        for mode in [true, false] {
            await cache.setScrubMode(mode)
            let data = try await cache.read(offset: 31000, length: 300)
            #expect(data == first)
        }
        #expect(source.readCount == 1)
    }

    @Test("Short reads across a chunk boundary preserve every byte and respect the memory limit")
    func shortRead() async throws {
        struct Partial: StreamChunkSource {
            func contentLength() async throws -> Int64 { 5000 }
            func read(offset: Int64, length: Int) async throws -> Data {
                Data((0..<min(53, length)).map { UInt8((Int(offset) + $0) % 251) })
            }
        }
        var config = ReadAheadCacheConfig()
        config.chunkSize = 512
        config.maxCacheBytes = 1024
        config.readAheadChunkCount = 0
        let cache = ReadAheadStreamCache(source: Partial(), config: config)
        try await cache.prepare(totalSize: 5000)
        let bytes = try await cache.read(offset: 450, length: 2200)
        #expect(bytes == Data((450..<2650).map { UInt8($0 % 251) }))
        let stats = await cache.statistics
        #expect(stats.cachedBytes <= 1024)
    }
}

@Suite("Live source ranges")
struct LiveRangeTests {
    @Test("Large sequential reads ramp up, random misses shrink and do not cross EOF")
    func adaptiveReads() {
        var ring = LiveRangeWindow()
        let size: Int64 = 40 * 1024 * 1024
        var offset: Int64 = 0
        for kib in [256, 512, 1024, 2048, 2048, 2048, 2048, 2048] {
            let n = ring.fetchLength(offset: offset, want: 65536, size: size)
            #expect(n == kib * 1024)
            ring.store(Data(repeating: 1, count: n), at: offset)
            offset += Int64(n)
            #expect(ring.residentBytes <= 8 * 1024 * 1024)
        }
        #expect(ring.fetchLength(offset: 0, want: 65536, size: size) == 262144)
        #expect(ring.fetchLength(offset: size - 7, want: 65536, size: size) == 7)
        #expect(ring.fetchLength(offset: size, want: 1, size: size) == 0)
        #expect(ring.lookup(offset: 0, count: 1) == nil)
    }

    @Test("Reverse hits, LRU, nonzero indices and partial AVIO boundary")
    func reverseRead() {
        var ring = LiveRangeWindow(limit: 16)
        let bytes = Data((0..<32).map { UInt8($0) })
        ring.store(bytes[8..<16], at: 120)
        ring.store(bytes[16..<24], at: 500)
        #expect(ring.lookup(offset: 126, count: 5) == nil)
        #expect(ring.lookup(offset: 126, count: 5, partial: true) == Data([14,15]))
        ring.store(bytes[24..<32], at: 900)
        #expect(ring.lookup(offset: 500, count: 4) == nil)
        #expect(ring.lookup(offset: 120, count: 4) == Data([8,9,10,11]))
        ring.reset()
        #expect(ring.residentBytes == 0)
        #expect(ring.lookup(offset: 120, count: 4) == nil)
    }

    @Test("A-B-A scrub needs two upstream reads, not three; closing drops the ring")
    func proxyReplay() async throws {
        var config = ReadAheadCacheConfig()
        config.scrubBypassChunkSize = 16384
        let source = MemorySource(size: 100000)
        let cache = ReadAheadStreamCache(source: source, config: config)
        await cache.setScrubMode(true)
        for offset in [5000, 70000, 5000] {
            let data = try await cache.read(offset: Int64(offset), length: 4096)
            #expect(data == source.readSync(offset: offset, length: 4096))
        }
        #expect(source.readCount == 2)
        await cache.setScrubMode(false)
        await cache.setScrubMode(true)
        _ = try await cache.read(offset: 5000, length: 4096)
        #expect(source.readCount == 3)
    }
}

private actor DelayedRangeSource: StreamChunkSource {
    var calls = 0
    let cap: Int
    init(_ cap: Int) { self.cap = cap }
    func contentLength() async throws -> Int64 { 10_000_000_000 }
    func read(offset: Int64, length: Int) async throws -> Data {
        calls += 1
        try await Task.sleep(nanoseconds: 35_000_000)
        return Data((0..<min(length, cap)).map { UInt8(truncatingIfNeeded: offset + Int64($0)) })
    }
}

@Suite("4K live preview IO")
struct PreviewIOTests {
    @Test func overlapAbove4GiB() async throws {
        let src = DelayedRangeSource(65536)
        let cache = ReadAheadStreamCache(source: src)
        try await cache.prepare(totalSize: 10_000_000_000)
        await cache.setScrubMode(true)
        let at: Int64 = 7_000_000_000
        async let a = cache.read(offset: at, length: 6000)
        async let b = cache.read(offset: at, length: 4096)
        let (left, right) = try await (a, b)
        #expect(left.prefix(4096) == right)
        let count = await src.calls
        #expect(count == 1)
    }
    @Test func shortReadsAndExit() async throws {
        let src = DelayedRangeSource(1024)
        let cache = ReadAheadStreamCache(source: src)
        try await cache.prepare(totalSize: 10_000_000_000)
        await cache.setScrubMode(true)
        let bytes = try await cache.read(offset: 301, length: 3050)
        #expect(bytes.count == 3050)
        #expect(bytes[3049] == UInt8(truncatingIfNeeded: 3350))
        let pending = Task { try await cache.read(offset: 500_000, length: 12000) }
        for _ in 0..<500 {
            let started = await src.calls
            if started >= 4 { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await cache.setScrubMode(false)
        do { _ = try await pending.value; Issue.record("Obsolete range survived a seek") }
        catch is CancellationError {}
    }
}
