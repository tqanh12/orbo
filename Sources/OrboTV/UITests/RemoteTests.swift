import XCTest

// Presses the Apple TV remote in the simulator and checks after every press what is selected (APP_SPEC 16.13).
// Start: `xcodebuild test -project OrboTV.xcodeproj -scheme OrboTV -destination 'platform=tvOS Simulator,name=Apple TV'` with `film-server.py` running.
// The main screen and the player's bar say where they are through the accessibility value of "orbo.focus" (`TVRemoteView`):
//   home|hero|<button>   home|<row>|<place>|<name>   menu|<item>|<tab>   avatar|<row>   search|key|…   list|<place>|<name>   player|<film/bar>|<s>|seeking|paused|controls
// Buttons of title pages, Settings and panels are the tvOS focus itself. Swipes and the ring of the remote cannot be simulated.

class RemoteCase: XCTestCase {
    let app = XCUIApplication()
    var ui: String { "full" }
    var cine: Bool { ui == "cine" }
    /// Into the menu, and back into the page.
    var toMenu: XCUIRemote.Button { cine ? .left : .up }
    var intoPage: XCUIRemote.Button { cine ? .right : .down }
    var menuNext: XCUIRemote.Button { cine ? .down : .right }
    var menuPrev: XCUIRemote.Button { cine ? .up : .left }
    var tabs: [String] { cine ? ["search", "home", "movie", "series", "list", "settings"] : ["search", "home", "series", "movie", "list", "settings"] }

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { if let r = testRun, r.failureCount > 0 { shot("FAILED"); print("AT \(place) / \(focusedID) / \(focusedText)"); for l in ((try? String(contentsOfFile: "/tmp/orbo-trace.txt", encoding: .utf8)) ?? "no trace").split(separator: "\n").suffix(90) { print("TRACE \(l)") }; for l in app.debugDescription.split(separator: "\n").prefix(140) { print("TREE \(l)") } }; app.terminate() }

    func launch(_ more: [String: String] = [:]) {
        app.launchEnvironment = ["ORBO_TEST": "1", "ORBO_UI": ui].merging(more) { $1 }
        try? FileManager.default.removeItem(atPath: "/tmp/orbo-trace.txt")
        app.launch()
        XCTAssertTrue(wait(30) { self.focusedText.contains("Cane") || self.focusedID.contains("Cane") }, "profile picker: \(focusedText)")
        if name.contains("AvatarMenu") { Thread.sleep(forTimeInterval: 4); shot("profiles") }
        press(.select)
        at("home|hero|0", 30)
    }

    // MARK: remote and state
    func press(_ b: XCUIRemote.Button, _ n: Int = 1) { for _ in 0..<n { XCUIRemote.shared.press(b) } }
    var key: XCUIElement { app.descendants(matching: .any)["orbo.focus"].firstMatch }
    var place: String { key.exists ? (key.value as? String ?? "") : "" }
    var parts: [String] { place.split(separator: "|", omittingEmptySubsequences: false).map(String.init) }
    var focused: XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND (identifier != '' OR label != '')")).firstMatch }
    var focusedID: String { let f = focused; return f.exists ? f.identifier : "" }
    var focusedText: String { let f = focused; return f.exists ? f.label : "" }

    @discardableResult func wait(_ s: Double, _ f: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        repeat { if f() { return true }; Thread.sleep(forTimeInterval: 0.1) } while Date() < end
        return f()
    }
    func at(_ p: String, _ s: Double = 5, _ file: StaticString = #filePath, _ line: UInt = #line) {
        if !wait(s, { self.place.hasPrefix(p) }) { XCTFail("expected \(p), is at '\(place)' / '\(focusedID)' '\(focusedText)'", file: file, line: line) }
    }
    func focus(_ id: String, _ s: Double = 5, _ file: StaticString = #filePath, _ line: UInt = #line) {
        if !wait(s, { self.focusedID == id }) { shot("lost"); XCTFail("expected the focus on \(id), is on '\(focusedID)' '\(focusedText)' / '\(place)'", file: file, line: line) }
    }
    /// Nothing may move by itself: the same place now and after `s` seconds.
    func still(_ s: Double = 1.5, _ file: StaticString = #filePath, _ line: UInt = #line) {
        let a = place; Thread.sleep(forTimeInterval: s); XCTAssertEqual(a, place, "moved by itself", file: file, line: line)
    }
    func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot(), full = "\(cine ? "spotlight" : "cinema")-\(String(self.name.split(separator: " ").last ?? "").replacingOccurrences(of: "]", with: ""))-\(name)"
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(full + ".png")) }
        else { let a = XCTAttachment(screenshot: s); a.name = full; a.lifetime = .keepAlways; add(a) }
    }
    /// From anywhere on a page of the main screen to a tab.
    func go(_ tab: String) {
        if !place.hasPrefix("menu") { press(.menu); at("menu|") }
        let from = tabs.firstIndex(of: parts[1]) ?? 0, to = tabs.firstIndex(of: tab)!
        press(to > from ? menuNext : menuPrev, abs(to - from))
        at("menu|\(tab)")
    }
}

/// Every test runs in both layouts (`SpotlightTests` below).
class CinemaTests: RemoteCase {
    func testHomeRows() {
        launch(); Thread.sleep(forTimeInterval: 1.5); shot("hero")
        press(.right); at("home|hero|1"); press(.right); at("home|hero|1"); press(.left); at("home|hero|0")
        press(.down); at("home|0|0|"); Thread.sleep(forTimeInterval: 3.5); shot("row0")
    }

    func testRowsAndEdges() {
        launch()
        press(.down); at("home|0|0|"); press(.right, 2); at("home|0|2|"); press(.right, 2); at("home|0|2|")   // Continue watching has three titles
        press(.down); at("home|1|0|"); press(.right, 5); at("home|1|5|"); still()
        press(.down); at("home|2|0|"); press(.right, 3); at("home|2|3|")
        press(.up); at("home|1|5|"); press(.up); at("home|0|2|"); press(.down, 2); at("home|2|3|")   // every row keeps its place
        Thread.sleep(forTimeInterval: 3); shot("row2")
        press(.left, 3); at("home|2|0|")
        press(.left)
        if cine { at("menu|home|home"); shot("menu"); press(.right); at("home|2|0|") } else { still(0.6); at("home|2|0|") }
        press(.down, 6); at("home|8|", 10); still(); shot("row8")
        press(.down, 12); let end = parts[1]; still(); press(.down); at("home|\(end)|"); shot("last")
        press(.up, Int(end)! + 1); at("home|hero|0"); shot("top")
        press(.up); if cine { still(0.6); at("home|hero|0") } else { at("menu|home|home"); shot("menu"); press(.down); at("home|hero|0") }
    }

    func testFastAndHeld() {
        launch(); press(.down, 2); at("home|1|0|")
        press(.right, 9); at("home|1|9|"); still(); press(.left, 9); at("home|1|0|"); still()
        press(.down); at("home|2|0|")
        XCUIRemote.shared.press(.right, forDuration: 2); Thread.sleep(forTimeInterval: 0.4)
        let i = Int(parts[2]) ?? 0; XCTAssertGreaterThan(i, 7, "a held arrow runs"); still()
        XCUIRemote.shared.press(.left, forDuration: 4); at("home|2|0|"); still()   // held: stops at the edge, never falls into the menu
        XCUIRemote.shared.press(.down, forDuration: 1.5); Thread.sleep(forTimeInterval: 0.4); still()
        XCUIRemote.shared.press(.up, forDuration: 4); at("home|hero|0"); still()
        shot("after")
    }

    /// OK / Play on a poster opens it, Back returns to the same poster, again and again.
    func testOpenAndBack() {
        launch(); press(.down, 3); press(.right, 4); at("home|2|4|"); let here = place
        for i in 0..<3 {
            press(.select); focus("detail.play", 8); if i == 0 { Thread.sleep(forTimeInterval: 1.5); shot("detail") }
            press(.menu); at(here); still(1)
        }
        press(.right); at("home|2|5|"); press(.left); at(here)
        Thread.sleep(forTimeInterval: 3); press(.select); focus("detail.play", 8); press(.menu); at(here); still()   // with the trailer on
        press(.menu); at("menu|home|home"); press(.menu); still(0.8); at("menu|home|home")   // Back never leaves the app
        press(intoPage); at(here)
        press(.menu); at("menu|"); press(.select); at(here)
        // hero: More info
        press(.up, 3); at("home|hero|0"); press(.right); press(.select); focus("detail.play", 8); press(.menu); at("home|hero|1")
    }

    func testTabsKeepTheirPlace() {
        launch(); press(.down, 2); press(.right, 2); at("home|1|2|")
        go("series"); XCTAssertTrue(wait(5) { self.parts.last == "series" }, "resting shows the page"); Thread.sleep(forTimeInterval: 2.5); shot("series-preview"); at("menu|series|series")
        press(intoPage); at("series|hero|0", 10); press(.down); at("series|0|0|"); press(.right, 3); at("series|0|3|"); shot("series")
        go("movie"); press(.select); at("movie|hero|0", 10); press(.down, 2); press(.right); at("movie|1|1|"); Thread.sleep(forTimeInterval: 1.5); shot("movies")
        press(.down); at("movie|2|0|"); Thread.sleep(forTimeInterval: 1.5); shot("top10"); press(.right, 9); at("movie|2|9|"); Thread.sleep(forTimeInterval: 1.5); shot("top10-last"); press(.up); at("movie|1|1|")
        go("list"); press(intoPage); at("list|0|"); press(.right, 2); at("list|2|"); press(.down); let l = place; shot("list")
        press(.select); focus("detail.play", 8); press(.menu); at(l)
        go("home"); press(intoPage); at("home|1|2|")
        go("series"); press(intoPage); at("series|0|3|"); go("movie"); press(intoPage); at("movie|1|1|"); go("list"); press(intoPage); at(l)
        // passing over the tabs quickly opens none of them
        press(.menu); at("menu|list|list"); press(menuPrev, 3); at("menu|home"); press(menuNext, 3); at("menu|list"); XCTAssertTrue(wait(3) { self.parts.last == "list" })
    }

    func testAvatarMenu() {
        launch(); press(.menu); at("menu|home"); press(menuPrev, 4); at("menu|avatar|"); shot("avatar")
        press(.select); at("avatar|0"); shot("avatar-menu"); press(.down); at("avatar|1"); press(.down); at("avatar|1"); press(.up); at("avatar|0")
        press(.menu); at("menu|avatar|"); press(.select); at("avatar|0"); press(.select)
        XCTAssertTrue(wait(8) { self.focusedText.contains("Cane") }, "switch profile shows the picker: \(focusedText)")
        press(.down); XCTAssertTrue(wait(4) { self.focusedText.contains("Bi") }, "second profile: \(focusedText)")
        press(.select); at("home|hero|0", 20); Thread.sleep(forTimeInterval: 1.5); shot("other-profile")
    }

    func testSearch() {
        launch(); go("search"); Thread.sleep(forTimeInterval: 1); shot("search-preview"); press(intoPage); at("search|key|0|")
        press(.down); at("search|key|2|"); press(.select); at("search|key|2|a"); press(.right); press(.select); at("search|key|3|ab")
        XCTAssertTrue(wait(8) { self.app.staticTexts["ab P1"].exists }, "results"); shot("search-results")
        press(.right, 5); at("search|grid|0|"); press(.right, 3); at("search|grid|3|"); press(.right); at("search|grid|3|"); press(.down, 2); at("search|grid|11|"); let here = place; shot("search-grid")
        press(.select); focus("detail.play", 8); press(.menu); at(here); still()
        press(.up, 2); at("search|grid|3|"); press(.left, 3); at("search|grid|0|"); press(.left); at("search|key|")
        press(.down, 8); at("search|word|"); press(.up, 12); 
        XCTAssertTrue(wait(3) { self.place.hasPrefix(self.cine ? "search|key|" : "menu|search") }, place)
    }

    func testSettings() {
        launch(); go("settings"); press(intoPage); focus("sec0"); shot("settings")
        press(.down, 2); focus("sec2"); XCTAssertTrue(app.buttons["c2first"].waitForExistence(timeout: 3)); press(.right); focus("c2first"); press(.down, 2); focus("c2c"); press(.select); focus("c2c"); still(0.5); focus("c2c"); shot("settings-playback")
        press(.left); focus("sec2"); press(.right); focus("c2c"); press(.menu); at("menu|settings|settings"); press(intoPage); focus("sec2")
        // hidden titles: a list inside the section
        press(.up); focus("sec1"); press(.right); focus("c1first"); press(.down, 2); focus("c1h"); press(.select); focus("c1first"); shot("settings-hidden")
        press(.select); Thread.sleep(forTimeInterval: 0.8); focus("c1first"); press(.menu); focus("c1h")
        // history: open a title, Back comes back to the same line
        press(.down); focus("c1c"); press(.select); focus("c1first"); press(.down); focus("c1w1"); press(.select); focus("detail.play", 8); press(.menu); focus("c1w1"); press(.menu); focus("c1c")
        // every section opens and lets the remote back out
        press(.left); focus("sec1"); press(.up); focus("sec0")
        press(toMenu); at("menu|settings|settings"); press(intoPage); focus("sec0")
        for i in 1...8 { press(.down); focus("sec\(i)"); press(.right); focus("c\(i)first"); shot("settings-\(i)"); press(.left); focus("sec\(i)") }
        // the other layout and back: the remote stays on the same card
        press(.up); focus("sec7"); press(.right); focus("c7first"); press(.down); focus("c7imdb"); press(.select); focus("c7imdb"); shot("settings-imdb"); press(.select); press(.menu); at("menu|settings"); go("home"); press(intoPage); at("home|hero|0")
    }

    func testDetailSeries() {
        launch(); go("series"); press(intoPage); at("series|hero|0", 10); press(.down); at("series|0|0|"); press(.select); focus("detail.play", 8)
        Thread.sleep(forTimeInterval: 1.5); shot("series")
        press(.right); XCTAssertTrue(wait(3) { self.focusedID != "detail.play" }); press(.left); focus("detail.play")
        press(.down); XCTAssertTrue(wait(3) { self.focusedText.hasSuffix("1") && !self.focusedText.contains(".") }, "season 1: \(focusedText)")
        press(.down); XCTAssertTrue(wait(3) { self.focusedText.contains("Tập 1-1") }, "first episode: \(focusedText)"); shot("episodes")
        press(.right, 3); XCTAssertTrue(wait(3) { self.focusedText.contains("Tập 1-4") }, focusedText)
        press(.up); XCTAssertTrue(wait(3) { self.focusedText.hasSuffix("1") }, focusedText); press(.right); XCTAssertTrue(wait(3) { self.focusedText.hasSuffix("2") }, focusedText)
        press(.down); XCTAssertTrue(wait(3) { self.focusedText.contains("Tập 2-1") }, "season 2: \(focusedText)"); shot("season2")
        press(.up, 2); XCTAssertTrue(wait(3) { self.focusedID == "detail.play" }, focusedID); shot("up-again")
        // rating opens in place and closes on Back
        for _ in 0..<6 where focusedID != "detail.rate" { press(.right) }
        focus("detail.rate"); press(.select); Thread.sleep(forTimeInterval: 0.6); shot("rate"); press(.menu); focus("detail.rate"); press(.menu); at("series|0|0|")
    }

    /// 120 presses without waiting for anything: every press moves at most one step and the remote always has a place.
    func testRandomWalk() {
        launch(); press(.down, 2); at("home|1|0|")
        var seed: UInt64 = 20261224   // the same walk every time
        func next(_ n: UInt64) -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (seed >> 33) % n }
        var log: [String] = []
        for i in 0..<120 {
            let k = next(10), b: XCUIRemote.Button = k < 3 ? .right : k < 5 ? .left : k < 8 ? .down : .up
            let old = parts; press(b, 1); Thread.sleep(forTimeInterval: Double(next(3)) * 0.15); let new = parts
            log.append("\(old.joined(separator: "|")) \(b.rawValue) \(new.joined(separator: "|"))")
            XCTAssertFalse(new.isEmpty || new[0].isEmpty, "no place after \(log.suffix(4))")
            if old[0] == "home", new[0] == "home", let r0 = Int(old[1]), let r1 = Int(new[1]) {
                if b == .left || b == .right { XCTAssertEqual(r0, r1, "\(log.suffix(4))"); XCTAssertLessThanOrEqual(abs(Int(new[2])! - Int(old[2])!), 1, "\(log.suffix(4))") }
                else { XCTAssertLessThanOrEqual(abs(r1 - r0), 1, "\(log.suffix(4))") }
            }
            if i % 30 == 29, new.count == 4, (Int(new[1]) ?? 0) > 0 { press(.select); focus("detail.play", 8); press(.menu); XCTAssertTrue(wait(5) { self.place == new.joined(separator: "|") }, "back from the page: \(place), was \(new)") }
        }
    }

    /// The big picture of a tab never shows in another crop first. With a slow search for its subject: empty, then in place; opened again: in place at once.
    func testHeroPicture() {
        launch(["ORBO_ARTWAIT": "4"]); go("series"); Thread.sleep(forTimeInterval: 1.5); shot("wait")
        for i in 1...8 { Thread.sleep(forTimeInterval: 2.5); shot("there-\(i)") }
        go("movie"); Thread.sleep(forTimeInterval: 8); go("series"); XCTAssertTrue(wait(5) { self.parts.last == "series" }); shot("again")
    }

    /// The whole row slides, not only the selected poster: drawn slowly, to be looked at in the screenshots.
    func testSlide() {
        launch(["ORBO_SLOW": "20"]); press(.down); Thread.sleep(forTimeInterval: 8)
        press(.down); for i in 1...3 { Thread.sleep(forTimeInterval: 0.4); shot("down-\(i)") }; Thread.sleep(forTimeInterval: 7)
        press(.right, 4); Thread.sleep(forTimeInterval: 0.6); shot("right"); Thread.sleep(forTimeInterval: 6)
        press(.up); Thread.sleep(forTimeInterval: 0.6); shot("up"); Thread.sleep(forTimeInterval: 6); at("home|0|")
    }
}
final class SpotlightTests: CinemaTests { override var ui: String { "cine" } }

/// The player: film from the local server, 25 minutes, two audio tracks.
class PlayerTests: RemoteCase {
    var sec: Int { Int(parts.count > 2 ? parts[2] : "") ?? -1 }
    /// Opens a film of the first catalogue row and waits until it plays.
    func film(_ env: [String: String] = [:]) {
        launch(env); press(.down, 2); at("home|1|0|"); press(.select); focus("detail.play", 8); press(.select)
        at("player|film|", 30); XCTAssertTrue(wait(20) { self.sec >= 1 }, "plays: \(place)")
    }

    func testKeysAndSeeking() {
        film(); shot("film")
        XCTAssertFalse(place.contains("controls"))
        // 10 s a press, presses add up, the film follows once
        var t = sec; press(.right); XCTAssertTrue(wait(1) { self.place.contains("seeking") }, place); press(.right, 2); XCTAssertTrue(wait(4) { !self.place.contains("seeking") && self.sec >= t + 28 && self.sec <= t + 42 }, "3 presses from \(t): \(place)")
        t = sec; press(.left); XCTAssertTrue(wait(4) { !self.place.contains("seeking") && self.sec < t }, "back from \(t): \(place)")
        // ▼ shows the bar
        press(.down); at("player|bar|"); XCTAssertTrue(place.contains("controls")); shot("bar")
        t = sec; press(.right, 4); XCTAssertTrue(wait(1) { self.place.contains("seeking") }); shot("seeking"); XCTAssertTrue(wait(4) { !self.place.contains("seeking") && self.sec >= t + 38 }, place)
        // Back while looking for a place: the film stays
        t = sec; press(.right, 5); press(.menu); Thread.sleep(forTimeInterval: 1); XCTAssertTrue(sec < t + 15 && !place.contains("seeking"), "cancelled: from \(t), \(place)"); at("player|bar|")
        // held: runs, letting go plays from there
        t = sec; XCUIRemote.shared.press(.right, forDuration: 2.5); XCTAssertTrue(wait(4) { !self.place.contains("seeking") && self.sec > t + 100 }, "held from \(t): \(place)"); shot("after-hold")
        // OK pauses and shows the state, again plays
        press(.select); XCTAssertTrue(wait(3) { self.place.contains("paused") }, place); Thread.sleep(forTimeInterval: 5.5); XCTAssertTrue(place.contains("controls"), "controls stay while paused"); shot("paused")
        press(.select); XCTAssertTrue(wait(3) { self.place.contains("playing") }, place)
        XCTAssertTrue(wait(9) { self.place.hasPrefix("player|film|") && !self.place.contains("controls") }, "controls go: \(place)")
        press(.playPause); XCTAssertTrue(wait(3) { self.app.buttons["player.play"].exists }, "▶ pauses"); shot("play-pause"); press(.playPause)
        Thread.sleep(forTimeInterval: 1); press(.menu); at("player|film|"); press(.menu); focus("detail.play", 8)
        press(.menu); at("home|1|0|"); shot("back-home")
    }

    func testPanels() {
        film(); press(.up); focus("player.play"); shot("controls")
        press(.right); focus("player.subs"); press(.right); focus("player.audio"); press(.select)
        XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") && self.focused.exists }, "in the audio panel: \(focusedID)"); Thread.sleep(forTimeInterval: 0.6); shot("audio"); XCTAssertTrue(app.buttons["player.audio"].exists, "the icons stay")
        press(.down); Thread.sleep(forTimeInterval: 0.3); shot("audio-2"); press(.select); focus("player.audio"); shot("audio-closed")
        press(.select); Thread.sleep(forTimeInterval: 0.6); press(.menu); focus("player.audio")
        press(.left); focus("player.subs"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") }); Thread.sleep(forTimeInterval: 0.6); shot("subs"); press(.down); press(.right); Thread.sleep(forTimeInterval: 0.5); shot("subs-2")
        press(.menu); focus("player.subs")
        press(.right, 3); focus("player.speed"); press(.select); XCTAssertTrue(wait(4) { self.focusedText.hasPrefix("1×") }, focusedText); Thread.sleep(forTimeInterval: 0.6); shot("speed")
        press(.right); XCTAssertTrue(wait(3) { self.focusedText.contains("1.25") }, focusedText); press(.select); focus("player.speed"); shot("speed-set"); press(.select); XCTAssertTrue(wait(4) { self.focusedText.contains("1.25") }, focusedText); press(.menu); focus("player.speed")
        press(.left); focus("player.src"); press(.select); Thread.sleep(forTimeInterval: 2); shot("sources"); XCTAssertFalse(focusedID.hasPrefix("player.")); press(.menu); focus("player.src")
        // up to the bar, down again, up to hide
        press(.up); at("player|bar|"); press(.down); focus("player.play"); press(.up); at("player|bar|"); press(.up); at("player|film|"); XCTAssertFalse(place.contains("controls"))
        press(.menu); focus("detail.play", 8)
    }

    func testEpisodes() {
        launch(); go("series"); press(intoPage); at("series|hero|0", 10); press(.down); press(.select); focus("detail.play", 8); Thread.sleep(forTimeInterval: 1)
        press(.down, 2); press(.right); XCTAssertTrue(wait(3) { self.focusedText.contains("Tập 1-2") }, focusedText); press(.select)
        at("player|film|", 30); XCTAssertTrue(wait(20) { self.sec >= 1 }, place)
        press(.up); focus("player.play"); press(.right); focus("player.next"); for _ in 0..<7 where focusedID != "player.eps" { press(.right) }
        focus("player.eps"); press(.select); XCTAssertTrue(wait(4) { self.focusedText.contains("Tập 1-2") }, "opens on the episode playing: \(focusedText)"); Thread.sleep(forTimeInterval: 0.6); shot("episodes")
        press(.down); XCTAssertTrue(wait(3) { self.focusedText.contains("Tập 1-3") }, focusedText); press(.select)
        XCTAssertTrue(wait(25) { self.place.hasPrefix("player|film|") && self.sec >= 0 && self.sec < 30 && !self.app.staticTexts["Đang dựng trình phát"].exists }, "next episode: \(place)"); shot("episode-3")
        Thread.sleep(forTimeInterval: 1); press(.menu); XCTAssertTrue(wait(8) { self.focusedText.contains("Tập 1-") }, "back on an episode: \(focusedText)")
        press(.menu); at("series|0|0|")
    }

    /// The other engine (MKV and own subtitles).
    func testMPV() {
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1"]); press(.down, 2); at("home|1|0|"); press(.select); focus("detail.play", 8); press(.select); at("player|film|", 30)
        XCTAssertTrue(wait(30) { self.sec >= 2 }, "mpv plays: \(place)"); shot("mpv")
        press(.up); focus("player.play"); press(.right); focus("player.subs"); press(.select); Thread.sleep(forTimeInterval: 1); shot("mpv-subs")
        press(.menu); focus("player.subs"); press(.menu); at("player|film|"); press(.menu); focus("detail.play", 8)
    }

    /// Two subtitles: one line until a second one is picked, the switch can be reached, the size buttons move both.
    func testDual() {
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_DUAL": "1"]); mkv(); XCTAssertTrue(wait(30) { self.sec >= 5 }, place); shot("one-line")
        press(.up); focus("player.play"); press(.right); focus("player.subs"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") })
        toSwitch(); XCTAssertEqual(dual, "on"); shot("switch")
        press(.select); XCTAssertTrue(wait(3) { self.dual == "off" }); press(.select); XCTAssertTrue(wait(3) { self.dual == "on" })
        press(.left); press(.left); Thread.sleep(forTimeInterval: 0.5); for _ in 0..<6 where !focusedText.hasPrefix("English") { press(focusedText.hasPrefix("Tiếng Việt") ? .down : .up); Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(focusedText.hasPrefix("English"), focusedText); press(.right); Thread.sleep(forTimeInterval: 0.5); press(.select); Thread.sleep(forTimeInterval: 1.5); shot("second")
        press(.menu); focus("player.subs"); press(.menu); Thread.sleep(forTimeInterval: 1.5); shot("pair")
        press(.up); focus("player.play"); press(.right); focus("player.subs"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") }); press(.right); Thread.sleep(forTimeInterval: 0.4)
        for _ in 0..<6 where focusedID != "subs.size+" { press(focusedID == "subs.size-" ? .right : .down); Thread.sleep(forTimeInterval: 0.3) }
        focus("subs.size+"); press(.select, 5); press(.menu); focus("player.subs"); press(.menu); Thread.sleep(forTimeInterval: 1.5); shot("pair-bigger")
    }
    /// The subtitle in use when the player opens: the row its panel opens on.
    private func inUse(_ id: String, _ shotName: String, _ line: UInt = #line) {
        openSubs(); focus("sub." + id, 6, #filePath, line); shot(shotName)
    }
    private func openSubs() { press(.up); focus("player.play"); press(.right); focus("player.subs"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") }) }
    private func again() {   // out of the film and in again
        press(.menu); focus("player.subs"); press(.menu); at("player|film|"); press(.menu); focus("detail.play", 8); press(.select); at("player|film|", 30); playing()
    }
    private func playing() { let a = sec; XCTAssertTrue(wait(30) { self.sec >= 2 && self.sec > a }, place); Thread.sleep(forTimeInterval: 2.5) }
    private let addon = "http://127.0.0.1:8099/subtitles/"

    /// Automatic choice: the first language that has a file; in it the stream's own file, the film's own track, then the addons. A choice by hand is kept for the film.
    func testSubPick() {
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "vi,en"]); mkv(); playing(); inUse(addon + "0.srt", "vi-first")   // the film's own tracks are English and German: Vietnamese goes first
        press(.left); Thread.sleep(forTimeInterval: 0.4); press(.down); XCTAssertTrue(wait(3) { self.focusedText.hasPrefix("English") }, focusedText)
        press(.right); Thread.sleep(forTimeInterval: 0.4); for _ in 0..<3 where focusedID != "sub.embedded:1" { press(.up); Thread.sleep(forTimeInterval: 0.3) }; focus("sub.embedded:1"); press(.down); focus("sub." + addon + "3.srt"); press(.select); Thread.sleep(forTimeInterval: 0.6); shot("by-hand")
        again(); inUse(addon + "3.srt", "by-hand-again")
        press(.up); focus("sub.embedded:1"); press(.select); again(); inUse("embedded:1", "track-again")
        press(.select); XCTAssertTrue(wait(3) { self.app.buttons["subs.tog"].value as? String == "off" })   // off is a choice too
        again(); openSubs(); XCTAssertEqual(app.buttons["subs.tog"].value as? String, "off"); shot("off-again")
    }
    func testSubOrder() {
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "fr,en"]); mkv(); playing(); inUse(addon + "6.srt", "fr"); app.terminate()
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "it,en,vi"]); mkv(); playing(); inUse("embedded:1", "own-track"); app.terminate()
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "vi,en", "ORBO_LOOSE": "on"]); mkv(); playing(); inUse(addon + "loose.srt", "loose"); app.terminate()
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "vi,en", "ORBO_LOOSE": "off"]); mkv(); playing(); inUse(addon + "0.srt", "not-preferred"); app.terminate()
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1", "ORBO_PREF": "en,vi", "ORBO_LOOSE": "off"]); mkv(); playing(); inUse(addon + "loose.srt", "in-its-language")
    }
    /// An addon's subtitle picked while Apple's player plays: the film goes on in the other player with it.
    func testSubEngine() {
        film(); XCTAssertTrue(wait(20) { self.sec >= 4 }, place); openSubs(); shot("list"); XCTAssertEqual(app.buttons["subs.tog"].value as? String, "off")
        press(.right); XCTAssertTrue(wait(3) { self.focusedID.hasPrefix("sub.") }, focusedID); let id = focusedID, t = sec; press(.select)
        at("player|film|", 30); playing(); XCTAssertGreaterThanOrEqual(sec, t); shot("line"); openSubs(); focus(id); shot("panel")
    }
    /// Every control of the player's panels can be reached with the arrows alone.
    func testReach() {
        launch(["ORBO_MKV": "1", "ORBO_SUBS": "1"]); mkv(); XCTAssertTrue(wait(30) { self.sec >= 2 }, place)
        press(.up); focus("player.play"); press(.right); focus("player.subs"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") })
        let style = ["subs.d-", "subs.d+", "subs.dr", "subs.size-", "subs.size+", "subs.pos-", "subs.pos+", "subs.dual"]
        press(.right); Thread.sleep(forTimeInterval: 0.4); reach(Set(style), [.up, .up, .up, .up, .up, .down, .left, .down, .down, .right, .down, .left, .down])
        reach(["subs.tog"], [.up, .up, .up, .up, .up, .up, .right])
        press(.down); Thread.sleep(forTimeInterval: 0.4); press(.left, 3); Thread.sleep(forTimeInterval: 0.4)
        var langs = Set<String>(); XCTAssertTrue(focusedText.hasPrefix("Tiếng Việt"), focusedText); for _ in 0..<5 { langs.insert(focusedText); press(.down); Thread.sleep(forTimeInterval: 0.3) }
        langs.insert(focusedText); XCTAssertEqual(langs.filter { $0.contains("(") }.count, 5, "languages: \(langs)")
        press(.menu); focus("player.subs"); press(.right); focus("player.audio"); press(.select); XCTAssertTrue(wait(4) { !self.focusedID.hasPrefix("player.") }); walk(.up, .down, 2, "audio")
        press(.menu); focus("player.audio"); press(.right); focus("player.src"); press(.select); Thread.sleep(forTimeInterval: 2); walk(.up, .down, 3, "sources")
        press(.menu); focus("player.src"); press(.right); focus("player.speed"); press(.select); XCTAssertTrue(wait(4) { self.focusedText.hasPrefix("1×") }); walk(.left, .right, 8, "speed")
    }
    private func reach(_ ids: Set<String>, _ keys: [XCUIRemote.Button]) {
        var seen: Set<String> = [focusedID], path = [focusedID]
        for k in keys { press(k); Thread.sleep(forTimeInterval: 0.3); seen.insert(focusedID); path.append(focusedID) }
        XCTAssertTrue(ids.isSubset(of: seen), "not reached: \(ids.subtracting(seen).sorted()), path \(path)")
    }
    private func walk(_ back: XCUIRemote.Button, _ on: XCUIRemote.Button, _ n: Int, _ what: String) {
        press(back, 10); Thread.sleep(forTimeInterval: 0.5); var seen: [String] = []
        for _ in 0..<12 { let t = focused.exists ? "\(focusedID) \(focusedText)" : ""; if seen.last == t { break }; seen.append(t); press(on); Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertGreaterThanOrEqual(seen.count, n, "\(what): \(seen)"); print("TRACE \(what) reached \(seen)")
    }
    private func mkv() { press(.down, 2); at("home|1|0|"); press(.select); focus("detail.play", 8); press(.select); at("player|film|", 30) }
    private var dual: String { app.buttons["subs.dual"].value as? String ?? "" }
    private func toSwitch() { press(.right); Thread.sleep(forTimeInterval: 0.4); for _ in 0..<7 where focusedID != "subs.dual" { press(.down); Thread.sleep(forTimeInterval: 0.3) }; focus("subs.dual") }
}

/// "Who's watching?": edit a profile, the PIN, a new profile.
final class GateTests: RemoteCase {
    /// (The picker speaks the language of the Apple TV: English in the simulator.) Only up to the picker: `launch` would open the first profile.
    func picker() {
        app.launchEnvironment = ["ORBO_TEST": "1", "ORBO_UI": ui, "ORBO_PIN": "1"]
        try? FileManager.default.removeItem(atPath: "/tmp/orbo-trace.txt")
        app.launch(); focus("profile.Cane", 30)
    }
    func testEdit() {
        picker(); press(.menu); Thread.sleep(forTimeInterval: 1); focus("profile.Cane")   // Back never leaves the app
        press(.left); focus("pencil.Cane"); shot("pencil"); press(.select); focus("edit.name"); shot("editor")
        press(.down); focus("edit.avatar"); press(.select); XCTAssertTrue(wait(4) { self.focusedID.hasPrefix("avatar.") }, focusedID); shot("avatars"); press(.menu); focus("edit.avatar")
        press(.down); focus("edit.lang"); press(.select); focus("lang.vi"); shot("languages"); press(.menu); focus("edit.lang")
        press(.down); focus("edit.pin"); XCTAssertTrue(focusedText.contains("Lock"), focusedText); press(.select); focus("key.1"); shot("new-pin")
        press(.select, 4); Thread.sleep(forTimeInterval: 0.6); focus("key.1"); press(.select, 4)                                  // twice the same
        focus("edit.pin"); XCTAssertTrue(focusedText.contains("Change"), focusedText); shot("has-pin")
        press(.down); focus("edit.rmpin"); press(.select); focus("key.1"); press(.right); focus("key.2"); press(.select, 4); Thread.sleep(forTimeInterval: 0.5); shot("wrong-pin"); focus("key.2")
        press(.left); focus("key.1"); press(.select, 4); focus("edit.pin"); XCTAssertTrue(wait(3) { self.focusedText.contains("Lock") }, focusedText)
        press(.down); focus("edit.kid"); press(.select); XCTAssertTrue(wait(3) { self.app.buttons["edit.age"].exists }); focus("edit.kid"); press(.down); focus("edit.age"); shot("kids"); press(.up); focus("edit.kid"); press(.select); focus("edit.kid")
        press(.down); focus("edit.del"); press(.select); XCTAssertTrue(wait(3) { self.focusedText.contains("again") }, focusedText)   // deleting asks twice, and anew after leaving the row
        press(.up); focus("edit.kid"); press(.down); focus("edit.del"); XCTAssertTrue(wait(3) { self.focusedText.contains("Delete") }, focusedText)
        press(.menu); focus("profile.Cane"); press(.select); at("home|hero|0", 30)
    }
    func testPin() {
        picker(); press(.down); focus("profile.Bi"); press(.down); focus("profile.Kho"); press(.select); focus("key.1"); shot("pin")
        press(.menu); focus("profile.Kho"); press(.select); focus("key.1")
        press(.select, 4); Thread.sleep(forTimeInterval: 0.5); focus("key.1"); shot("pin-wrong")
        press(.select); press(.right); focus("key.2"); press(.select); press(.right); focus("key.3"); press(.select); press(.left); press(.left); focus("key.1"); press(.down); focus("key.4"); press(.select)
        at("home|hero|0", 30); shot("pin-home")
    }
    func testNew() {
        picker(); press(.down, 3); focus("profile.add"); shot("add"); press(.select); focus("new.name"); shot("new"); press(.down); focus("new.create"); press(.menu); focus("profile.add")
        press(.up); focus("profile.Kho")
    }
}

/// Every profile has its own order of Home rows and its own settings (APP_SPEC 4.5, 9.11).
class RowsTests: RemoteCase {
    /// The rows of the open Home from top to bottom: "topMovies", "topSeries" or the number of the row.
    func rows() -> [String] {
        var out: [String] = [], last = ""
        for _ in 0..<20 {
            press(.down); Thread.sleep(forTimeInterval: 0.7); let p = place; if p == last { break }; last = p
            let l = p.split(separator: "|").map(String.init); guard l.count > 3, l[0] == "home" else { continue }
            let n = l[3].split(separator: " ").last?.split(separator: "-").first.flatMap { Int($0) } ?? 0
            out.append(n == 10 ? (l[3].hasPrefix("Phim") ? "topMovies" : out.contains("topSeries") ? "10" : "topSeries") : String(n))
        }
        return out
    }
    func saved() -> [[String: Any]] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "/tmp/orbo-profiles.json")))) as? [[String: Any]] ?? [] }
    func testRowsPerProfile() {
        try? FileManager.default.removeItem(atPath: "/tmp/orbo-profiles.json")
        launch(["ORBO_ROWS": "1"]); let a = rows(); shot("rows-cane"); print("AT rows of Cane \(a)")
        for _ in 0..<20 where !place.hasPrefix("home|hero") { press(.up); Thread.sleep(forTimeInterval: 0.4) }; at("home|hero|0"); press(.menu); at("menu|home"); press(menuPrev, 4); at("menu|avatar|"); press(.select); at("avatar|0"); press(.select)
        XCTAssertTrue(wait(8) { self.focusedText.contains("Cane") }, "picker: \(focusedText)"); press(.down); XCTAssertTrue(wait(4) { self.focusedText.contains("Bi") }, focusedText); press(.select)
        at("home|hero|0", 20); Thread.sleep(forTimeInterval: 2); let b = rows(); shot("rows-bi"); print("AT rows of Bi \(b)")
        XCTAssertEqual(a, ["3", "1", "topMovies", "topSeries", "5", "7", "9", "11", "2", "4", "6", "8", "12", "10"])
        XCTAssertEqual(b, ["topSeries", "topMovies", "12", "8", "6", "4", "2", "11", "9", "7", "5", "3", "1", "10"])
        Thread.sleep(forTimeInterval: 6)
        let bi = saved().first { $0["name"] as? String == "Bi" }; print("AT prefs of Bi \(bi?["prefs"] ?? "not saved")")
        if let p = bi?["prefs"] as? [String: Any] { XCTAssertNil(p["mdblistKey"]); XCTAssertNil(p["subSize"]) }
        // a profile made on the Apple TV: the default rows, nothing of the first profile's settings
        for _ in 0..<20 where !place.hasPrefix("home|hero") { press(.up); Thread.sleep(forTimeInterval: 0.4) }; press(.menu); at("menu|home"); press(menuPrev, 4); at("menu|avatar|"); press(.select); at("avatar|0"); press(.select)
        XCTAssertTrue(wait(8) { self.app.buttons["profile.add"].exists }, "picker"); press(.down, 4); focus("profile.add"); press(.select); focus("new.name"); press(.select); Thread.sleep(forTimeInterval: 1.5); app.typeText("Cy\n"); shot("rows-new")
        if !wait(6, { self.saved().contains { $0["name"] as? String == "Cy" } }) { press(.menu); press(.down); focus("new.create"); press(.select) }
        XCTAssertTrue(wait(12) { self.saved().contains { $0["name"] as? String == "Cy" } }, "the new profile is saved")
        let cy = saved().first { $0["name"] as? String == "Cy" } ?? [:], order = (cy["homeRows"] as? [[String: Any]] ?? []).filter { $0["on"] as? Bool == true }.compactMap { $0["key"] as? String }; print("AT new profile: rows \(order), prefs \(cy["prefs"] ?? "none")")
        XCTAssertEqual(order, ["continue", "topMovies", "topSeries"], "only the default rows, the catalogs follow when it opens"); let own = cy["prefs"] as? [String: Any] ?? [:]; XCTAssertNil(own["mdblistKey"]); XCTAssertNil(own["subSize"]); XCTAssertNil(own["rowsCustom"])
    }
}
final class SpotlightRowsTests: RowsTests { override var ui: String { "cine" } }
