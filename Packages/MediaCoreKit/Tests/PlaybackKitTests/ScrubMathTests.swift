import Testing
import Foundation
@testable import PlaybackKit

@Suite("ScrubMath")
struct ScrubMathTests {
    @Test func holdRateUnderJitter() {
        let m = ScrubMath(profile: .turbo, duration: 7200)
        for forward in [true, false] {
            let sign = forward ? 1.0 : -1.0
            let start = m.holdSample(anchor: 3600, seconds: 1.82, forward: forward)
            #expect(start.rate == 240)
            var previous = start.targetTime
            for t in [1.84, 1.90, 2.22, 2.67, 3.65, 3.66, 5.82] {
                let tick = m.holdSample(anchor: 3600, seconds: t, forward: forward)
                #expect((tick.targetTime - previous) * sign > 0)
                #expect(abs((tick.targetTime - start.targetTime) * sign - (t - 1.82) * 240) < 0.00001)
                previous = tick.targetTime
            }
        }
    }

    @Test func releaseAndReentry() {
        var s = ScrubSession()
        s.begin(playing: true, rate: 1.25)
        let stale = s.release(at: 35)
        #expect(s.landing == 35)
        s.begin(playing: false, rate: 3)
        #expect(s.resume && s.rate == 1.25)
        let latest = s.release(at: 22)
        let oldFinished = s.finish(stale)
        #expect(!oldFinished && s.landing == 22)
        let done = s.finish(latest)
        #expect(done && !s.active && s.landing == nil)
        let duplicate = s.finish(latest)
        #expect(!duplicate)
    }

    @Test func intentAndDirection() {
        var s = ScrubSession()
        s.begin(playing: false, rate: 1.5)
        let t = s.release(at: 0)
        #expect(!s.resume && s.rate == 1.5)
        s.reset()
        let stale = s.finish(t)
        #expect(!stale)
        let m = ScrubMath(profile: .turbo, duration: 100)
        #expect(m.holdSample(anchor: 95, seconds: 10, forward: true).targetTime == 100)
        #expect(m.holdSample(anchor: 5, seconds: 10, forward: false).targetTime == 0)
        #expect(m.holdSample(anchor: 50, seconds: .nan, forward: false).targetTime == 50)
        #expect(m.holdSample(anchor: 50, seconds: 0, forward: true).rate == 10)
    }
    @Test func classicPreviewTracksFramesBothDirections() {
        let math = ScrubMath(profile: .turbo, duration: 7200)
        let rate = math.rate(after: 6)
        #expect(rate == 240)
        for forward in [true, false] {
            var pacer = PreviewPacer()
            pacer.observe(0.08)
            var displayed = 3600.0
            var target = displayed
            for tick in 1...120 {
                target = pacer.advance(from: target, displayed: displayed, rate: rate,
                                       elapsed: 1.0 / 30, forward: forward, duration: 7200)
                // Hold a slow decoder for two seconds, then resume sampling at 10 fps.
                if tick <= 60 {
                    #expect(abs(target - displayed) <= 77)
                } else if tick % 3 == 0 {
                    #expect(forward ? target > displayed : target < displayed)
                    displayed = target
                }
            }
            #expect(abs(displayed - 3600) >= 470)
        }
    }

    @Test("起手阈值前为 0，之后指数增长")
    func rateCurve() {
        let math = ScrubMath(profile: .standard, duration: 7200)
        #expect(math.rate(after: 0.1) == 0)
        let early = math.rate(after: 0.68)
        #expect(early > 6)
        #expect(math.rate(after: 60) == 120)
    }

    @Test("三档封顶分别为 60 / 120 / 240")
    func ceilings() {
        #expect(ScrubMath(profile: .fine, duration: 7200).rate(after: 600) == 60)
        #expect(ScrubMath(profile: .standard, duration: 7200).rate(after: 600) == 120)
        #expect(ScrubMath(profile: .turbo, duration: 7200).rate(after: 600) == 240)
    }

    @Test("快进单调递增，绝不回退 PTS")
    func forwardMonotonic() {
        let math = ScrubMath(profile: .standard, duration: 7200)
        var displayed = 100.0
        for step in 0..<120 {
            let tick = math.tick(elapsed: 0.2 + Double(step) * 0.033, displayedTime: displayed, forward: true)
            #expect(tick.targetTime >= displayed - 0.05)
            displayed = tick.targetTime
        }
        #expect(displayed > 100)
    }

    @Test("快退不产生比已显示帧更晚的时间")
    func backwardMonotonic() {
        let math = ScrubMath(profile: .fine, duration: 7200)
        var displayed = 1000.0
        for step in 0..<60 {
            let tick = math.tick(elapsed: 0.2 + Double(step) * 0.033, displayedTime: displayed, forward: false)
            #expect(tick.targetTime <= displayed + 0.05)
            displayed = tick.targetTime
        }
        #expect(displayed < 1000)
    }

    @Test("长 GOP 阶梯：落后 1–8.36s 时强跨一个关键帧间隔")
    func backwardGOPJump() {
        let math = ScrubMath(profile: .fine, duration: 7200)
        #expect(math.backwardGOPJump(displayedTime: 1000, targetTime: 998.5) != nil)
        #expect(math.backwardGOPJump(displayedTime: 1000, targetTime: 999.5) == nil)
        #expect(math.backwardGOPJump(displayedTime: 1000, targetTime: 985) == nil)
    }

    @Test("松手落点不早于屏幕所见帧，且夹在片长内")
    func releaseTarget() {
        let math = ScrubMath(profile: .turbo, duration: 7200)
        #expect(math.releaseTarget(displayedTime: 321.5, forward: true) == 321.5)
        #expect(math.releaseTarget(displayedTime: -5, forward: false) == 0)
        #expect(math.releaseTarget(displayedTime: 99999, forward: true) == 7200)
    }

    @Test("短按跳秒合并上限 15s")
    func mergedJumps() {
        #expect(ScrubMath.mergedJump(shortPressCount: 1) == 5)
        #expect(ScrubMath.mergedJump(shortPressCount: 2) == 10)
        #expect(ScrubMath.mergedJump(shortPressCount: 9) == 15)
    }
}

@Suite("Preview pacing")
struct PreviewPacerTests {
    @Test("A stalled decoder cannot accumulate seconds of wall-clock debt")
    func boundedLead() {
        var p = PreviewPacer()
        for _ in 0..<100 { p.observe(2) }
        var t = 100.0
        for _ in 0..<600 {
            t = p.advance(from: t, displayed: 100, rate: 128, elapsed: 1.0/60, forward: true, duration: 3600)
        }
        #expect(t <= 141 && t > 130)
        let reverse = p.advance(from: t, displayed: 100, rate: 2, elapsed: 0.02, forward: false, duration: 3600)
        #expect(abs(reverse - 99.96) < 0.0001)
    }

    @Test("Latency recovers, overshoot does not stall and both endpoints clamp")
    func boundaries() {
        var p = PreviewPacer()
        p.observe(.nan)
        p.observe(0.3)
        let slow = p.latency
        for _ in 0..<20 { p.observe(0.01) }
        #expect(p.latency < slow)
        #expect(p.advance(from: 10, displayed: 16, rate: 4, elapsed: 0.02, forward: true, duration: 60) > 16)
        #expect(p.advance(from: 0.1, displayed: 0.1, rate: 10, elapsed: 0.05, forward: false, duration: 60) == 0)
        #expect(p.advance(from: 59.9, displayed: 59.9, rate: 10, elapsed: 0.05, forward: true, duration: 60) == 60)
    }
}

@Suite("Live preview decisions")
struct LivePreviewTests {
    @Test("Locality, not the label on the speed badge, determines whether to flush the hardware decoder")
    func sequence() {
        #expect(LivePreviewPolicy.sequential(gap: 0.25, rate: 16, hardware: true))
        #expect(!LivePreviewPolicy.sequential(gap: 2, rate: 16, hardware: true))
        #expect(!LivePreviewPolicy.sequential(gap: -0.2, rate: 4, hardware: true))
        #expect(!LivePreviewPolicy.sequential(gap: 0.3, rate: 8, hardware: false))
    }

    @Test("Only close, earlier presentation timestamps may satisfy reverse")
    func reverse() {
        let pts = [2.0, 2.14, 2.30, 2.46, 2.63]
        #expect(LivePreviewPolicy.reverseSample(times: pts, target: 2.29, displayed: 2.46, rate: 6) == 2)
        #expect(LivePreviewPolicy.reverseSample(times: pts, target: 1, displayed: 2.46, rate: 6) == nil)
        #expect(LivePreviewPolicy.reverseSample(times: pts, target: 2.3, displayed: 2.3, rate: 6) == nil)
        #expect(LivePreviewPolicy.reverseSample(times: pts, target: 2.29, displayed: 2.4, rate: 64) == nil)
    }
}

@Test("MPV compressed read-ahead is capped independently of the original-file LRU")
func mpvBudget() {
    let mib = 1024 * 1024
    let standard = MPVBufferBudget(cacheBytes: 96 * mib)
    #expect(standard.forwardBytes == 32 * mib)
    #expect(standard.reverseBytes == 8 * mib)
    #expect(MPVBufferBudget(cacheBytes: 0).forwardBytes == 8 * mib)
    #expect(MPVBufferBudget(cacheBytes: Int.max).forwardBytes == 48 * mib)
    #expect(MPVBufferBudget(cacheBytes: Int.max).reverseBytes == 12 * mib)
}

@Suite("Seek arbitration")
struct PreviewTimingTests {
    @Test func supersededRequests() {
        #expect(!PreviewTiming.accepts(request: 10, latest: 15, discrete: true, dragging: false))
        #expect(!PreviewTiming.accepts(request: 10, latest: 15, discrete: false, dragging: true))
        #expect(PreviewTiming.accepts(request: 10, latest: 16, discrete: false, dragging: false))
        #expect(!PreviewTiming.accepts(request: .nan, latest: 1, discrete: false, dragging: false))
        #expect(PreviewTiming.interval(maxFPS: 120) == 8_333_333)
        #expect(PreviewTiming.interval(maxFPS: 60) == 16_666_666)
        #expect(PreviewTiming.reverseStride(width: 3840, height: 2160, rate: 6) >= 0.15)
    }
}

@Suite("Safe episode continuation")
struct EpisodeTests {
    @Test func seasonsAndVariants() {
        let movies = ["春日 S01E11.mp4","春日 S01E10 预告.mp4","春日 S02E10.mp4","春日.S01E10.4K.mkv"]
        #expect(EpisodeKey.next(after: "春日 S01E09.mp4", in: movies) == 3)
        #expect(EpisodeKey.next(after: "春日 S01E09.mp4", in: movies + ["春日 S01E10 R.mp4"]) == nil)
        #expect(EpisodeKey.next(after: "故事 第09集.mkv", in: ["故事 第10集.mkv"]) == 0)
        #expect(EpisodeKey.next(after: "Show EP01.mp4", in: ["Show EP03.mp4"]) == nil)
        #expect(EpisodeKey.next(after: "ABC-009.mov", in: ["ABC-010.mov"]) == nil)
        #expect(EpisodeKey.next(after: "A E1.mkv", in: ["B E2.mkv"]) == nil)
        #expect(EpisodeKey.next(after: "S01E01.mp4", in: ["S01E02.mp4"]) == 0)
    }
    @Test func markGuards() throws {
        var marks = EpisodeMarks()
        #expect(marks.introTarget(position: 0, duration: 1500) == nil)
        marks.introEnd = 85
        marks.creditsLength = 100
        marks.referenceDuration = 1500
        #expect(marks.introTarget(position: 0, duration: 1500) == 85)
        #expect(marks.introTarget(position: 55, duration: 1500) == nil)
        #expect(marks.introTarget(position: 0, duration: 160) == nil)
        #expect(marks.creditsStart(duration: 1515) == 1415)
        #expect(marks.creditsStart(duration: 1350) == nil)
        let data = try JSONEncoder().encode(marks)
        #expect(try JSONDecoder().decode(EpisodeMarks.self, from: data) == marks)
    }
}
