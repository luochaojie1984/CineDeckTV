import Testing
import Foundation
@testable import PlaybackKit

@Suite("Independent long-press clock")
struct HoldTimelineTests {
    @Test func exactRampsAndSymmetry() {
        let cases: [(ScrubProfile, Double)] = [(.fine, 3), (.standard, 2.5), (.turbo, 2), (.ultra, 1.5)]
        for (profile, span) in cases {
            let f = HoldTimeline(start: 5000, duration: 10000, forward: true, profile: profile)
            let b = HoldTimeline(start: 5000, duration: 10000, forward: false, profile: profile)
            #expect(f.sample(elapsed: 0).rate == profile.initialRate)
            #expect(abs(f.sample(elapsed: span).rate - profile.ceiling) < 0.001)
            #expect(abs(f.sample(elapsed: span + 1).targetTime - f.sample(elapsed: span).targetTime - profile.ceiling) < 0.001)
            var prior = 5000.0
            for i in 0...500 {
                let t = Double(i) / 100
                let next = f.sample(elapsed: t).targetTime
                #expect(next >= prior)
                #expect(abs(next + b.sample(elapsed: t).targetTime - 10000) < 0.001)
                prior = next
            }
        }
    }

    @Test func noDecoderDependency() {
        let clock = HoldTimeline(start: 120, duration: 7200, forward: true, profile: .standard)
        let target = clock.sample(elapsed: 3).targetTime
        #expect(target > 442 && target < 444)
        for fps in [1, 30, 60, 120] {
            var last = 0.0
            for i in 0...(3 * fps) { last = clock.sample(elapsed: Double(i) / Double(fps)).targetTime }
            #expect(last == target)
        }
        #expect(clock.sample(elapsed: .nan).targetTime == 120)
        #expect(clock.sample(elapsed: 1000).targetTime == 7200)
        let reverse = HoldTimeline(start: 1, duration: 20, forward: false, profile: .ultra)
        #expect(reverse.sample(elapsed: 0.1).targetTime == 0)
    }

    @Test func ioAndDecodeBudgets() {
        var p = PreviewPacer()
        for _ in 0..<50 { p.observe(0.005) }
        let fast = p.sampleInterval(readBytesPerSecond: 50_000_000, reverse: false)
        let slow = p.sampleInterval(readBytesPerSecond: 1_000_000, reverse: false)
        #expect(slow > fast && slow <= 0.1)
        p.observe(0.25)
        #expect(p.sampleInterval(readBytesPerSecond: 0, reverse: true) > fast)
        #expect(PreviewPacer.firstRange(bytesPerSecond: 1_000_000) == 131072)
        #expect(PreviewPacer.firstRange(bytesPerSecond: 0) == 262144)
        #expect(PreviewPacer.firstRange(bytesPerSecond: 60_000_000) == 524288)
    }
}
