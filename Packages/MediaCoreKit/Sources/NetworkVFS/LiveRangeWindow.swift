import Foundation

/// Per-open-file ring of compressed source bytes. Owned by the cache actor or AVIO lock.
/// Kept separate from the playback LRU: a random scan must not evict playback data.
public struct LiveRangeWindow: Sendable {
    private struct Page: Sendable {
        let start: Int64
        let data: Data
    }
    private var pages: [Page] = []
    public private(set) var residentBytes = 0
    private var nextOffset: Int64?
    private var run = 0
    private let limit: Int

    public init(limit: Int = 8 * 1024 * 1024) {
        self.limit = max(0, limit)
    }

    /// Start small after each discontinuity. Grow only on consecutive *misses*;
    /// e.g. the AVIO 64 KiB hits within a page do not reset the prediction.
    public func fetchLength(offset: Int64, want: Int, size: Int64, base: Int = 256 * 1024) -> Int {
        guard offset >= 0, offset < size, want > 0 else { return 0 }
        let level = nextOffset == offset ? min(3, run) : 0
        let window = min(2 * 1024 * 1024, min(max(1, base), 2 * 1024 * 1024) << level)
        return Int(min(size - offset, Int64(max(want, window))))
    }

    public mutating func store(_ data: Data, at offset: Int64) {
        guard offset >= 0, !data.isEmpty, data.count <= limit,
              offset <= Int64.max - Int64(data.count) else { return }
        run = nextOffset == offset ? min(3, run + 1) : 1
        nextOffset = offset + Int64(data.count)
        while !pages.isEmpty && (pages.count >= 16 || residentBytes > limit - data.count) {
            residentBytes -= pages.removeFirst().data.count
        }
        pages.append(Page(start: offset, data: data))
        residentBytes += data.count
    }

    // Data slices can have nonzero startIndex. Return a view without copying the payload.
    public mutating func lookup(offset: Int64, count: Int, partial: Bool = false) -> Data? {
        guard offset >= 0, count > 0 else { return nil }
        for i in pages.indices.reversed() {
            let page = pages[i]
            guard offset >= page.start, offset - page.start < Int64(page.data.count) else { continue }
            let start = page.data.startIndex + Int(offset - page.start)
            let n = min(count, page.data.endIndex - start)
            guard partial || n == count else { continue }
            if i != pages.count - 1 {
                pages.remove(at: i)
                pages.append(page)
            }
            return page.data[start..<(start + n)]
        }
        return nil
    }

    public mutating func reset() {
        pages.removeAll(keepingCapacity: true)
        nextOffset = nil
        residentBytes = 0
        run = 0
    }
}
