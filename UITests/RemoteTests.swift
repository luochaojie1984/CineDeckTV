import XCTest
import UIKit

final class RemoteTests: XCTestCase {
    @MainActor
    private func open(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-screen=" + screen]
        app.launch()
        return app
    }

    @MainActor
    private func check(_ app: XCUIApplication, _ name: String, focused: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) {
        let control = app.descendants(matching: .any).matching(identifier: name).firstMatch
        guard control.waitForExistence(timeout: 6) else {
            XCTFail("Missing \(name)", file: file, line: line)
            return
        }
        if focused {
            let deadline = Date().addingTimeInterval(3)
            while !control.hasFocus && Date() < deadline { Thread.sleep(forTimeInterval: 0.15) }
            XCTAssertTrue(control.hasFocus, "No focus: \(name)", file: file, line: line)
        }
        // Ignore the transient frame during tvOS navigation/sheet animation.
        var frame = control.frame
        for _ in 0..<8 {
            Thread.sleep(forTimeInterval: 0.15)
            let latest = control.frame
            if !frame.isEmpty && frame == latest { break }
            frame = latest
        }
        let safe = app.frame.insetBy(dx: 80, dy: 60)
        print("BOUNDS \(name) \(frame) safe \(safe) focus=\(control.hasFocus)")
        XCTAssertFalse(frame.isEmpty, "Empty \(name)", file: file, line: line)
        XCTAssertTrue(safe.contains(frame), "\(name) \(frame) outside \(safe)", file: file, line: line)
    }

    @MainActor
    func testPages() {
        for (scenario, target) in [
            ("cinema", "cinema.sync"), ("home", "home.hero"), ("browser-list", "browser.refresh"),
            ("browser-grid", "browser.refresh"), ("browser-scraped", "browser.refresh"),
            ("history", "history.resume"), ("sources", "sources.add"), ("settings", "settings.category")
        ] {
            let app = open(scenario)
            check(app, target)
            if scenario == "home" {
                check(app, "home.recent")
                check(app, "home.folderDetails")
            }
            if scenario == "settings" { check(app, "settings.choice") }
            app.terminate()
        }
    }

    @MainActor
    func testLibraryFocus() {
        let app = open("browser-list")
        let remote = XCUIRemote.shared
        check(app, "browser.mount.active")
        check(app, "browser.row")
        let mounts = app.descendants(matching: .any).matching(identifier: "browser.mount.active").firstMatch
        let row = app.descendants(matching: .any).matching(identifier: "browser.row").firstMatch
        XCTAssertLessThan(mounts.frame.maxX, app.frame.midX)
        XCTAssertGreaterThan(row.frame.minX, mounts.frame.maxX)
        XCTAssertLessThan(row.frame.minX, app.frame.midX)
        let fraction = mounts.frame.width / (mounts.frame.width + row.frame.width)
        XCTAssertTrue((0.23...0.30).contains(fraction), "Sidebar proportion: \(fraction)")
        if mounts.hasFocus || row.hasFocus { remote.press(.up) }
        remote.press(.down)
        check(app, "browser.mount.active", focused: true)
        remote.press(.right)
        check(app, "browser.row", focused: true)
        remote.press(.left)
        check(app, "browser.mount.active", focused: true)
        remote.press(.right)
        remote.press(.down)
        check(app, "browser.entry", focused: true)
        remote.press(.select)
        check(app, "browser.parent")
        check(app, "browser.row", focused: true)
        remote.press(.select)
        check(app, "browser.row", focused: true)
        remote.press(.menu)
        check(app, "browser.parent")
        check(app, "browser.row", focused: true)
        remote.press(.menu)
        let parent = app.descendants(matching: .any).matching(identifier: "browser.parent").firstMatch
        XCTAssertTrue(parent.waitForNonExistence(timeout: 4))
        check(app, "browser.entry", focused: true)
        remote.press(.menu)
        check(app, "browser.mount.active", focused: true)
    }

    @MainActor
    func testCinema() {
        let app = open("cinema")
        check(app, "cinema.sync")
        check(app, "cinema.film")
        let tile = app.descendants(matching: .any).matching(identifier: "cinema.film").firstMatch
        for _ in 0..<7 {
            if tile.hasFocus { break }
            XCUIRemote.shared.press(.down)
        }
        check(app, "cinema.film", focused: true)
        XCUIRemote.shared.press(.select)
        check(app, "cinema.play", focused: true)
        XCUIRemote.shared.press(.menu)
        check(app, "cinema.film", focused: true)
        // Multi-version titles must offer a choice instead of silently playing
        // the wrong file when the dedicated Play/Pause button is used.
        XCUIRemote.shared.press(.playPause)
        check(app, "cinema.play", focused: true)
        XCUIRemote.shared.press(.menu)
        check(app, "cinema.film", focused: true)
        XCUIRemote.shared.press(.menu)
        check(app, "home.hero")
    }

    @MainActor
    func testSwitchModes() {
        let app = open("home")
        let remote = XCUIRemote.shared
        check(app, "home.hero")
        check(app, "home.cinema")
        let all = app.descendants(matching: .any)
        let hero = all.matching(identifier: "home.hero").firstMatch
        let shortcut = all.matching(identifier: "home.cinema").firstMatch
        for _ in 0..<3 {
            if hero.hasFocus || shortcut.hasFocus { break }
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.35)
        }
        if hero.hasFocus { remote.press(.right) }
        check(app, "home.cinema", focused: true)
        remote.press(.select)
        check(app, "cinema.home")
        check(app, "cinema.pair")
        check(app, "cinema.connect")
        check(app, "cinema.pair.message")
        check(app, "cinema.pair.code", focused: true)
        remote.press(.down)
        check(app, "cinema.connect", focused: true)
        remote.press(.up)
        check(app, "cinema.pair.code", focused: true)
        remote.press(.up)
        check(app, "cinema.home", focused: true)
        remote.press(.down)
        check(app, "cinema.pair.code", focused: true)
        remote.press(.menu)
        check(app, "home.hero")
        check(app, "home.cinema")
        for _ in 0..<3 {
            if hero.hasFocus || shortcut.hasFocus { break }
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.35)
        }
        if hero.hasFocus { remote.press(.right) }
        check(app, "home.cinema", focused: true)
        remote.press(.select)
        check(app, "cinema.pair.code", focused: true)
        remote.press(.up)
        check(app, "cinema.home", focused: true)
        remote.press(.select)
        check(app, "home.hero")
        check(app, "home.cinema")
    }
    @MainActor
    func testModePersistence() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-screen=home", "--mode-test=" + UUID().uuidString]
        app.launch()
        let remote = XCUIRemote.shared
        let all = app.descendants(matching: .any)
        let hero = all.matching(identifier: "home.hero").firstMatch
        let shortcut = all.matching(identifier: "home.cinema").firstMatch
        check(app, "home.hero")
        for _ in 0..<3 {
            if hero.hasFocus || shortcut.hasFocus { break }
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.35)
        }
        if hero.hasFocus { remote.press(.right) }
        check(app, "home.cinema", focused: true)
        remote.press(.select)
        check(app, "cinema.pair.code", focused: true)
        app.terminate()
        app.launch()
        check(app, "cinema.pair")
        check(app, "cinema.pair.code", focused: true)
        remote.press(.up)
        check(app, "cinema.home", focused: true)
        remote.press(.select)
        check(app, "home.hero")
        app.terminate()
        app.launch()
        check(app, "home.cinema")
        check(app, "home.hero")
    }
    @MainActor
    func testNestedViews() {
        let folder = open("browser-long")
        check(folder, "browser.parent")
        check(folder, "browser.refresh")
        XCUIRemote.shared.press(.menu)
        let parent = folder.descendants(matching: .any).matching(identifier: "browser.parent").firstMatch
        XCTAssertTrue(parent.waitForNonExistence(timeout: 4))
        check(folder, "browser.refresh")
        folder.terminate()

        let detail = open("detail")
        check(detail, "detail.play", focused: true)
        XCUIRemote.shared.press(.menu)
        check(detail, "browser.refresh")
        detail.terminate()
    }

    @MainActor
    func testRemote() {
        let app = open("player-hud")
        let remote = XCUIRemote.shared
        check(app, "drawer.subtitles", focused: true)
        check(app, "drawer.close")
        remote.press(.menu)
        check(app, "hud.subtitles", focused: true)
        check(app, "hud.exit")
        remote.press(.left)
        check(app, "hud.decodeAndEngine", focused: true)
        remote.press(.select)
        check(app, "drawer.decode", focused: true)
        remote.press(.menu)
        check(app, "hud.decodeAndEngine", focused: true)
        remote.press(.left)
        check(app, "hud.film", focused: true)
        remote.press(.select)
        check(app, "film.close", focused: true)
        check(app, "film.scope")
        remote.press(.menu)
        check(app, "hud.film", focused: true)
        remote.press(.right)
        check(app, "hud.decodeAndEngine", focused: true)
        remote.press(.right)
        check(app, "hud.subtitles", focused: true)
        remote.press(.menu)
        let hud = app.descendants(matching: .any).matching(identifier: "hud.subtitles").firstMatch
        XCTAssertTrue(hud.waitForNonExistence(timeout: 3), "Back must hide the transport")
        let surface = app.descendants(matching: .any).matching(identifier: "player.surface").firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 4), "Missing playback input surface")
        let deadline = Date().addingTimeInterval(3)
        while surface.exists && !surface.hasFocus && Date() < deadline { Thread.sleep(forTimeInterval: 0.15) }
        XCTAssertTrue(surface.hasFocus, "Focus did not return to the video")
        // Orbit has nearly black negative space on the left. A system focus
        // material over the video lifts the black level even without controls.
        XCTAssertLessThanOrEqual(surface.frame.width, 64)
        XCTAssertLessThanOrEqual(surface.frame.height, 64)
        verifyVideoContrast()
        remote.press(.right)
        XCTAssertEqual(surface.value as? String, "step.right")
        remote.press(.left, forDuration: 0.8)
        XCTAssertEqual(surface.value as? String, "hold.left.end")
        remote.press(.right, forDuration: 2.3)
        XCTAssertEqual(surface.value as? String, "hold.right.end")
        remote.press(.left)
        XCTAssertEqual(surface.value as? String, "step.left")
        remote.press(.right, forDuration: 0.55)
        XCTAssertEqual(surface.value as? String, "hold.right.end")
        remote.press(.select)
        check(app, "hud.playPause", focused: true)
        remote.press(.menu)
        XCTAssertTrue(hud.waitForNonExistence(timeout: 3))
        remote.press(.menu)
        check(app, "home.hero")
    }

    @MainActor
    private func verifyVideoContrast() {
        guard let frame = XCUIScreen.main.screenshot().image.cgImage else {
            return XCTFail("No clean frame")
        }
        let w = 160, h = 90
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var dark = [Int](), bright = [Int]()
        for y in 18..<72 {
            for x in 12..<153 {
                let i = 4 * (y * w + x)
                let value = (Int(rgba[i]) + Int(rgba[i+1]) + Int(rgba[i+2])) / 3
                if x < 34 { dark.append(value) }
                if x > 85 { bright.append(value) }
            }
        }
        let median = dark.sorted()[dark.count / 2]
        let highlight = bright.sorted()[bright.count * 99 / 100]
        print("CONTRAST: dark=\(median), light=\(highlight)")
        XCTAssertLessThan(median, 45, "White veil over playback")
        XCTAssertGreaterThan(highlight - median, 85, "Missing video contrast")
    }
}
