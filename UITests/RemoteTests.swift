import XCTest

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
        let frame = control.frame
        let safe = app.frame.insetBy(dx: 80, dy: 60)
        print("BOUNDS \(name) \(frame) safe \(safe) focus=\(control.hasFocus)")
        XCTAssertFalse(frame.isEmpty, "Empty \(name)", file: file, line: line)
        XCTAssertTrue(safe.contains(frame), "\(name) \(frame) outside \(safe)", file: file, line: line)
    }

    @MainActor
    func testPages() {
        for (scenario, target) in [
            ("home", "home.hero"), ("browser-list", "browser.refresh"),
            ("browser-grid", "browser.refresh"), ("browser-scraped", "browser.refresh"),
            ("history", "history.resume"), ("sources", "sources.add"), ("settings", "settings.category")
        ] {
            let app = open(scenario)
            check(app, target)
            app.terminate()
        }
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
        remote.press(.right)
        check(app, "hud.subtitles", focused: true)
        remote.press(.menu)
        let hud = app.descendants(matching: .any).matching(identifier: "hud.subtitles").firstMatch
        XCTAssertTrue(hud.waitForNonExistence(timeout: 3), "Back must hide the transport")
        remote.press(.menu)
        check(app, "home.hero")
    }
}
