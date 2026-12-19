import Testing
import Foundation
@testable import SubtitleKit

@Suite("SubtitleParser")
struct SubtitleParserTests {
    @Test("SRT 解析出正确时间段与文本")
    func parsesSRT() {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,500
        <i>第一行</i>

        2
        00:01:02,250 --> 00:01:04,000
        第二行
        """
        let cues = SubtitleParser.parse(text: srt, fileExtension: "srt")
        #expect(cues.count == 2)
        #expect(cues[0].start == 1.0)
        #expect(cues[0].end == 3.5)
        #expect(cues[0].text == "第一行")
        #expect(abs(cues[1].start - 62.25) < 0.001)
    }

    @Test("ASS Events 解析并剥离样式覆盖")
    func parsesASS() {
        let ass = """
        [Script Info]
        Title: test

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:05.00,0:00:07.00,Default,,0,0,0,,{\\i1}特效字幕{\\i0}\\N第二行
        """
        let cues = SubtitleParser.parse(text: ass, fileExtension: "ass")
        #expect(cues.count == 1)
        #expect(cues[0].start == 5.0)
        #expect(cues[0].text.contains("特效字幕"))
        #expect(cues[0].text.contains("\\N") == false)
    }

    @Test("VTT 时间戳与 SRT 通用")
    func parsesVTT() {
        let vtt = """
        WEBVTT

        00:00:10.000 --> 00:00:12.000
        Hello
        """
        let cues = SubtitleParser.parse(text: vtt, fileExtension: "vtt")
        #expect(cues.count == 1)
        #expect(cues[0].start == 10.0)
        #expect(cues[0].text == "Hello")
    }
}

@Suite("Seekable bilingual subtitles")
struct TimelineTests {
    @Test func longAndShort() {
        let times = SubtitleTimeline([.init(start: 9, end: 11, text: "乙"),
                                      .init(start: 2, end: 20, text: "甲")])
        #expect(times.text(at: 10) == "甲\n乙")
        #expect(times.text(at: 11) == "甲")
        #expect(times.text(at: 20) == nil)
        #expect(times.text(at: 2) == "甲")
        #expect(times.text(at: .nan) == nil)
    }
    @Test func formats() {
        let ass = "[Events]\nFormat: Start, End, Text\nDialogue: 0:00:01.00,0:00:04.00,{\\p1}m 0 1 l 4 5{\\p0}繁體,简体\\n字幕"
        let track = SubtitleParser.parse(text: ass, fileExtension: "ass")
        #expect(track.first?.text == "繁體,简体\n字幕")
        let vtt = "00:02.000 --> 00:04.000 align:center position:50%\n繁體 &amp; 简体"
        let cues = SubtitleParser.parse(text: vtt, fileExtension: "vtt")
        #expect(cues.first?.text == "繁體 & 简体")
        let utf32 = Data([0xff,0xfe,0,0,0x41,0,0,0])
        #expect(SubtitleEncodingDetector.detect(utf32).text == "A")
    }
}
