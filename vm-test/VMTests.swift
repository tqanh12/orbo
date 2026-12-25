import XCTest

// Drives the iPhone app in the simulator against server.mjs (temporary, not for main). testOld: the version on main; testNew: the fixed one, installed over it.
final class VMTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "app.orbo.Orbo")
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var W: CGFloat = 393, H: CGFloat = 852
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { if let r = testRun, r.failureCount > 0 { shot("error"); print("AT " + texts().prefix(80).joined(separator: " | ")) } }

    func note(_ w: String, _ v: Any) { print("INFO \(w): \(v)") }
    func check(_ w: String, _ ok: Bool, _ more: String = "") { print("\(ok ? "PASS" : "FAIL") \(w) \(more)") }
    func shot(_ n: String) { if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ios-\(n).png")) } }
    func nap(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    // MARK: reading the screen
    func flat() -> [(String, CGRect)] {
        guard let s = try? app.snapshot() else { return [] }
        var out: [(String, CGRect)] = []
        func go(_ e: XCUIElementSnapshot) { if !e.label.isEmpty { out.append((e.label, e.frame)) }; e.children.forEach(go) }
        go(s); return out
    }
    func texts() -> [String] { flat().map { $0.0 } }
    func token(_ s: String) -> String? {
        if s.contains("Netflix") { return nil }
        if s.hasPrefix("Top 10 Films Today") { return "T10F" }
        if s.hasPrefix("Top 10 Series Today") { return "T10S" }
        for c in "ABCDEFGHIJ" where s == "Mine \(c)" || s.hasPrefix("Mine \(c) ") { return "M\(c)" }
        for w in ["Films", "Shows"] { for c in "ABCDEF" where s == "\(w) \(c)" || s.hasPrefix("\(w) \(c) ") { return "\(w.first!)\(c)" } }
        return nil
    }
    /// Rows on the screen from top to bottom, with their middle.
    func now() -> [(String, CGFloat)] {
        var out: [(String, CGFloat)] = []
        for (k, y) in flat().compactMap({ l, f in token(l).map { ($0, f.midY) } }).sorted(by: { $0.1 < $1.1 }) where y > 60 && y < H - 20 && !out.contains(where: { $0.0 == k }) { out.append((k, y)) }
        return out
    }
    func drag(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat, hold: Double = 0.02) {
        let o = app.coordinate(withNormalizedOffset: .zero)
        o.withOffset(CGVector(dx: x, dy: a)).press(forDuration: hold, thenDragTo: o.withOffset(CGVector(dx: x, dy: b)), withVelocity: hold > 0.3 ? 250 : 900, thenHoldForDuration: hold > 0.3 ? 0.5 : 0.1); nap(0.7)
    }
    func scroll(_ up: Bool = true, _ part: CGFloat = 0.35) { let a = H * 0.72, b = H * (0.72 - part); up ? drag(W * 0.4, a, b) : drag(W * 0.4, b, a) }
    func collect() -> [String] {
        var out: [String] = [], same = 0
        for _ in 0..<24 { let n = now().map { $0.0 }.filter { !out.contains($0) }; out += n; same = n.isEmpty ? same + 1 : 0; if same >= 3 { break }; scroll() }
        return out.filter { !$0.hasPrefix("M") || $0 == "MG" }   // the other personal rows are empty in a new profile, so Home leaves them out
    }

    // MARK: going around
    func dismissAlerts() { for t in ["Not Now", "Don’t Allow", "Allow"] { for a in [board, app] where a.buttons[t].exists { a.buttons[t].firstMatch.tap(); nap(0.5) } } }
    func button(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", s, s)).firstMatch }
    func tap(_ s: String, _ wait: Double = 15, starts: Bool = false) {
        let e = starts ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", s)).firstMatch : button(s)
        if !e.waitForExistence(timeout: wait) { dismissAlerts(); XCTAssertTrue(e.waitForExistence(timeout: 5), "no '\(s)'") }
        for _ in 0..<6 where !e.isHittable { scroll(true, 0.2) }
        e.tap(); nap(1.2)
    }
    func start() {
        app.launch(); let f = app.windows.firstMatch.frame; if f.width > 100 { W = f.width; H = f.height }
        let mail = app.textFields["Email"], add = button("Add profile")
        let end = Date().addingTimeInterval(60); while Date() < end && !mail.exists && !add.exists { dismissAlerts(); nap(0.5) }
        if mail.exists {
            mail.tap(); mail.typeText("cane@test.local"); let p = app.secureTextFields["Password"]; p.tap(); p.typeText("test-only-1234\n"); nap(0.5)
            if app.buttons["Sign in"].exists { app.buttons["Sign in"].tap() }; nap(2); dismissAlerts()
        }
        XCTAssertTrue(add.waitForExistence(timeout: 30), "profile picker")
    }
    func pick(_ n: String) {
        tap(n, 20); let end = Date().addingTimeInterval(20); while Date() < end && !app.tabBars.buttons["Library"].exists { dismissAlerts(); nap(0.5) }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 30), "main screen"); nap(6); dismissAlerts() }
    func tab(_ n: String) { app.tabBars.buttons[n].tap(); nap(1.2) }
    func profileHome() {
        tab("Profile")
        for _ in 0..<5 where !button("Switch profile").waitForExistence(timeout: 4) { let b = app.navigationBars.buttons.firstMatch; if b.exists { b.tap(); nap(0.8) } else { tab("Profile") } }
    }
    func switchTo(_ n: String) { profileHome(); tap("Switch profile"); pick(n) }
    func openKey() -> XCUIElement { profileHome(); tap("Settings", starts: true); tap("Appearance", starts: true); let f = app.secureTextFields.firstMatch; for _ in 0..<4 where !f.exists || !f.isHittable { scroll(true, 0.25) }; return f }
    func hasKey(_ who: String, _ stage: String) -> Bool {
        let f = openKey(), v = f.value as? String ?? ""; let has = !v.isEmpty && v != "MDBList API key"; note("[\(stage)] key field of \(who)", has ? "filled" : "empty"); shot("\(stage)-key-\(who)"); return has
    }
    func homeRows() -> [String] { tab("Home"); for _ in 0..<9 { scroll(false, 0.45) }; return collect() }
    func openList() {
        for _ in 0..<3 {   // a tap while the page still slides in is lost
            profileHome(); nap(1); tap("Settings", starts: true); nap(1); tap("Content", starts: true)
            if button("Catalogs").waitForExistence(timeout: 6) { nap(0.5); tap("Catalogs"); nap(1); return }
        }
        XCTFail("no 'Catalogs'")
    }
    func listTop() { for _ in 0..<5 { scroll(false, 0.45) } }
    func list() -> [String] { listTop(); return collect() }
    func moveAbove(_ what: String, _ target: String) {
        listTop()
        // the handle of a row under the tab bar can't be used: there the press would hit the bar and close the page
        let x = { (y: CGFloat) -> CGFloat in self.flat().first { $0.0.hasPrefix("Reorder") && abs($0.1.midY - y) < 14 }?.1.midX ?? self.W - 44 }
        for n in 0..<25 {
            let r = now().filter { $0.1 > 150 && $0.1 < H - 130 }
            guard let i = r.firstIndex(where: { $0.0 == what }) else { scroll(true, 0.2); continue }
            if let j = r.firstIndex(where: { $0.0 == target }) { if i < j { return }; drag(x(r[i].1), r[i].1, r[j].1 - 14, hold: 0.8) }
            else { drag(x(r[i].1), r[i].1, r[0].1 + 6, hold: 0.8); scroll(false, 0.25) }
            if n < 2 { note("[move] \(what) above \(target), after drag \(n + 1)", now().map { $0.0 }) }
        }
    }
    func newProfile(_ n: String) {
        tap("Add profile"); let f = app.textFields["Name"]; XCTAssertTrue(f.waitForExistence(timeout: 10)); f.tap(); f.typeText(n + "\n"); nap(0.5)
        tap("Create"); nap(4)
    }

    /// Home as it opens, without scrolling: the rows on the screen after 1, 4, 8 and 14 s.
    func top(_ what: String) {
        tab("Home"); var seen: [[String]] = []
        for (i, w) in [1.0, 3, 4, 6].enumerated() { nap(w); seen.append(now().map { $0.0 }); shot("top-\(what)-\(i)") }
        note("top of Home, \(what)", seen); check("Home shows rows, \(what)", !(seen.last ?? []).isEmpty)
    }
    func testEmptyHome() {
        start(); pick("Cane"); top("Cane"); profileHome(); tap("Switch profile"); nap(1); newProfile("Moi"); pick("Moi"); top("switched to the new profile")
        switchTo("Cane"); top("back to Cane"); switchTo("Moi"); top("new profile again")
        switchTo("Cane"); _ = homeRows(); switchTo("Moi"); top("new profile, Cane's Home was scrolled down")
        openList(); note("list of the new profile", now().map { $0.0 }); shot("empty-list"); moveAbove("MC", "MA"); top("row moved")
        app.terminate(); start(); pick("Moi"); top("new profile after a cold start"); switchTo("Cane"); top("Cane after a cold start"); switchTo("Moi"); top("new profile, cold start then switch"); note("whole Home", homeRows())
    }

    func testOld() {
        start(); shot("old-picker"); pick("Cane"); shot("old-home-cane"); note("[old] Home of Cane", homeRows())
        let f = openKey(); f.tap(); f.typeText("test-key-cane"); nap(2); shot("old-key-typed"); app.typeText("\n"); nap(1)
        profileHome(); tap("Switch profile"); nap(1); newProfile("Moi"); pick("Moi")
        note("[old] Cane's key shows in the new profile", hasKey("Moi", "old"))
        openList(); moveAbove("T10S", "T10F"); let l = list(); shot("old-list-moved"); let h = homeRows(); shot("old-home-moi")
        note("[old] list of Moi after moving", l); note("[old] Home of Moi", h); check("old version shows the bug: Home ignores the order of the list", l != h); nap(6)
    }

    func testNew() {
        start(); pick("Moi"); check("update: Cane's key is not in Moi", !hasKey("Moi", "new"))
        openList(); let a = list(); shot("new-list-before"); var h = homeRows(); note("[new] list of Moi before moving", a); note("[new] Home of Moi before moving", h); check("Home = list before moving", a == h)
        switchTo("Cane"); check("update: Cane still has the key", hasKey("Cane", "new")); let cane = homeRows(); note("[new] Home of Cane", cane)
        switchTo("Moi"); openList(); moveAbove("T10S", "T10F"); moveAbove("SC", "FA"); let want = list(); shot("new-list-moved"); h = homeRows(); shot("new-home-moi")
        note("[new] list of Moi after moving", want); note("[new] Home of Moi after moving", h); check("the list changed", want != a); check("Home follows the moved rows", want == h); nap(6)
        // the two orders of Cane's photos of 25/12
        openList(); moveAbove("T10F", "MA"); moveAbove("T10S", "MA"); let c1 = list(); h = homeRows(); shot("new-case1"); note("[new] both Top 10 rows on top: list", c1); note("[new] both Top 10 rows on top: Home", h); check("Home = the list, both Top 10 rows on top", c1 == h)
        openList(); moveAbove("T10S", "T10F"); moveAbove("MG", "MB"); let c2 = list(); h = homeRows(); shot("new-case2"); note("[new] Top 10 swapped, weekly row up: list", c2); note("[new] Top 10 swapped, weekly row up: Home", h); check("Home = the list, Top 10 swapped, weekly row up", c2 == h); nap(6)
        app.terminate(); start(); pick("Moi"); check("still so after a restart", homeRows() == c2); check("Moi still has no key after the restart", !hasKey("Moi", "restart"))
        switchTo("Cane"); check("Cane's order did not change", homeRows() == cane)
        profileHome(); tap("Switch profile"); nap(1); newProfile("Ba"); pick("Ba"); check("a profile made in the new version has no key", !hasKey("Ba", "new"))
        let ba = homeRows(); note("[new] Home of Ba", ba); check("and has the default order, not Moi's", !ba.isEmpty && ba != want && ba != c2); nap(8)
    }

    /// Home has to be the list without the rows that hold no titles for a new profile.
    func same(_ what: String, _ l: [String], _ h: [String]) {
        let empty: Set<String> = ["MA", "MB", "MC", "MD", "ME", "MF", "MH", "MI"]
        note("[new] \(what): list", l); note("[new] \(what): Home", h)
        check("\(what): Home = the list", h.count > 5 && l.filter { h.contains($0) } == h && Set(l).subtracting(h).isSubset(of: empty))
    }
    func short(_ name: String, _ moves: [(String, String)]) {
        start(); pick("Cane"); profileHome(); tap("Switch profile"); nap(1); newProfile("Moi"); pick("Moi")
        openList(); for m in moves { moveAbove(m.0, m.1) }
        let l = list(); shot("\(name)-list"); let h = homeRows(); shot("\(name)-home"); same("\(name), at once", l, h); nap(6)
        app.terminate(); start(); pick("Moi"); check("\(name): the same after a restart", homeRows() == h)
    }
    func testCase1() { short("case 1", [("T10F", "MA"), ("T10S", "MA")]) }
    func testCase2() { short("case 2", [("T10F", "MA"), ("T10S", "T10F"), ("MG", "MB")]) }
}
