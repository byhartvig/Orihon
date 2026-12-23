import XCTest

/// Goes through the app against `tests/server.py`, on whichever simulator it is started on. On an iPhone Duo it is folded along the way.
nonisolated final class ReadingTests: XCTestCase, @unchecked Sendable {
    @MainActor private lazy var app = XCUIApplication()
    private let server = URL(string: "http://localhost:8377")!
    @MainActor private var canFold = false
    /// What the screen looked like at each failure, sent along with the next picture.
    @MainActor private var failures: [Data] = []
    @MainActor private var isRecording = false

    @MainActor override func setUp() async throws {
        // A run takes long, so it goes on after a failure and tells as much as it can.
        continueAfterFailure = true
        app.launchArguments = ["-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        _ = try await call("test/up")
        canFold = Fold.angle != nil
        if canFold { try await pose(.closed) }
    }

    override func record(_ issue: XCTIssue) {
        super.record(issue)
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            guard !isRecording else { return }
            isRecording = true
            failures.append(XCUIScreen.main.screenshot().pngRepresentation)
            isRecording = false
        }
    }

    @MainActor func testReading() async throws {
        app.launch()

        // Signing in, with a wrong password first.
        let address = app.textFields["Serverens adresse"]
        XCTAssert(address.waitForExistence(timeout: 20))
        try await picture("01-log-ind")
        type("http://localhost:8377", in: address)
        type("reader", in: app.textFields["Brugernavn"])
        type("wrong", in: app.secureTextFields["Adgangskode"])
        press(app.buttons["Log ind"].firstMatch)
        XCTAssert(app.staticTexts["Forkert brugernavn eller adgangskode"].waitForExistence(timeout: 10))
        type("correct horse", in: app.secureTextFields["Adgangskode"])
        press(app.buttons["Log ind"].firstMatch)

        // The shelf, closed and open.
        let resume = app.buttons["Læs videre"].firstMatch
        XCTAssert(resume.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(2))
        dismissPasswords()
        try await picture("02-bogreol")
        let dracula = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dracula'")).firstMatch
        press(dracula)
        XCTAssert(app.staticTexts["Constable"].waitForExistence(timeout: 5))
        try await picture("03-bogside")
        if canFold {
            try await pose(.open)
            XCTAssert(dracula.waitForExistence(timeout: 5), "The shelf is on the left page")
            XCTAssert(app.staticTexts["Constable"].exists, "The same book is still on the right page")
            try await picture("04-bogreol-åben")
            try await pose(.half)
            try await picture("05-bogreol-halvt-foldet")
            try await pose(.table)
            try await picture("05b-bogreol-på-bordet")
            try await pose(.closed)
            XCTAssert(app.staticTexts["Constable"].waitForExistence(timeout: 5), "The same book is still there when the phone is closed")
        }
        goBack()

        // Reading.
        XCTAssert(resume.waitForExistence(timeout: 5))
        press(resume)
        let book = app.webViews.firstMatch
        if canFold {
            // The Mac is slow with this phone. Asking what is in the book too early can halt the test; a picture can't.
            try await Task.sleep(for: .seconds(15))
            try await picture("05c-bogen-åbner")
            try await Task.sleep(for: .seconds(30))
            try await picture("05d-bogen-åbner")
        }
        XCTAssert(book.staticTexts.firstMatch.waitForExistence(timeout: 60))
        try await Task.sleep(for: .seconds(2))
        try await picture("06-læser")
        let before = try await place("alice")
        if canFold {
            try await pose(.open)
            try await picture("07-læser-åben")
            try await pose(.half)
            try await picture("08-læser-halvt-foldet")
            try await pose(.table)
            try await picture("09-læser-på-bordet")
            try await pose(.closed)
            try await picture("10-læser-lukket-igen")
            try await Task.sleep(for: .seconds(2))
            let after = try await place("alice")
            XCTAssertEqual(before, after, "Folding the phone doesn't move the place in the book")
        }
        tap(0.92)
        try await Task.sleep(for: .seconds(3))
        let turned = try await place("alice")
        XCTAssert(turned.hasPrefix("epubcfi("), "The place is saved on the server: \(turned)")

        // The ribbon: pulled down it marks the page, and only that one.
        let ribbon = app.descendants(matching: .any)["Bogmærke"].firstMatch
        XCTAssert(ribbon.waitForExistence(timeout: 5))
        try await picture("10a-bånd")
        pull(ribbon, 90)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(ribbon.value as? String, "1")
        try await picture("10b-bogmærke")
        tap(0.92)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(ribbon.value as? String, "0")
        tap(0.08)
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(ribbon.value as? String, "1")
        if canFold {
            try await pose(.open)
            XCTAssertEqual(ribbon.value as? String, "1", "The bookmark stays with its words when the phone is opened")
            try await picture("10c-bogmærke-åben")
            try await pose(.closed)
        }

        // The controls, the contents and the way back.
        tap(0.5)
        XCTAssert(app.buttons["Indhold"].waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        try await picture("11-knapper")
        press(app.buttons["Udseende"])
        XCTAssert(app.buttons["Rolig"].waitForExistence(timeout: 5))
        choose("Nat")
        closeLook()
        try await Task.sleep(for: .seconds(1))
        try await picture("12a-nat")
        press(app.buttons["Udseende"])
        choose("Rolig")
        try await Task.sleep(for: .seconds(1))
        try await picture("12-udseende")
        press(app.buttons["Flere valg"])
        XCTAssert(app.buttons["Rul"].firstMatch.waitForExistence(timeout: 5))
        try await picture("12b-flere-valg")
        choose("Original")
        closeLook()
        try await Task.sleep(for: .seconds(1))
        if !app.buttons["Indhold"].exists { tap(0.5) }
        press(app.buttons["Indhold"])
        let chapter = app.buttons["Down the Rabbit-Hole"].firstMatch
        for _ in 0..<4 where !chapter.exists || !chapter.isHittable { app.swipeDown() }
        XCTAssert(chapter.waitForExistence(timeout: 5))
        try await picture("13-indhold")
        press(app.buttons["Bogmærker"])
        try await Task.sleep(for: .seconds(1))
        try await picture("13b-bogmærker")
        press(app.buttons["Kapitler"])
        XCTAssert(chapter.waitForExistence(timeout: 5))
        press(chapter)
        try await Task.sleep(for: .seconds(2))

        // Chapter 1 of the test book has a script that would break the reader if it ran.
        tap(0.92)
        try await Task.sleep(for: .seconds(1))
        tap(0.5)
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tilbage til side'")).firstMatch
        XCTAssert(back.waitForExistence(timeout: 5), "The reader still works, and remembers where the reading was")
        try await picture("14-tilbage")
        press(back)
        try await Task.sleep(for: .seconds(3))
        let returned = try await place("alice")
        XCTAssertEqual(returned, turned)

        // Without a server: the page is saved on the phone, and sent when there is one again.
        _ = try await call("test/down")
        if app.buttons["Luk bogen"].exists { tap(0.5) }
        tap(0.92)
        try await Task.sleep(for: .seconds(3))
        let during = try await place("alice")
        XCTAssertEqual(during, returned)
        app.terminate()
        app.launch()
        XCTAssert(resume.waitForExistence(timeout: 10), "The shelf is there without a server")
        XCTAssert(app.buttons["Offline"].waitForExistence(timeout: 10))
        press(resume)
        XCTAssert(book.staticTexts.firstMatch.waitForExistence(timeout: 60), "So is the book")
        _ = try await call("test/up")
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        app.activate()
        try await Task.sleep(for: .seconds(4))
        let sent = try await place("alice")
        XCTAssertNotEqual(sent, during, "The page read offline has reached the server")
        try await picture("15-til-sidst")
    }

    // MARK: Helpers

    @MainActor private func type(_ text: String, in field: XCUIElement) {
        field.tap()
        if let old = field.value as? String, field.elementType == .secureTextField, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    /// XCTest halts the whole test when it can't tap something, so this looks first.
    @MainActor private func press(_ found: XCUIElement) {
        let element = found.firstMatch
        guard element.waitForExistence(timeout: 5) else { return XCTFail("Not there: \(element)") }
        element.tap()
    }

    /// Closed, an iPhone Duo has the back button at the right side and not in a bar at the top.
    @MainActor private func goBack() {
        for button in [app.navigationBars.buttons["BackButton"], app.buttons["BackButton"], app.buttons["Tilbage"], app.buttons["Back"]] where button.firstMatch.exists {
            return button.firstMatch.tap()
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
    }

    /// The first press at a theme outside the screen may only bring it into view.
    @MainActor private func choose(_ name: String) {
        let theme = app.buttons[name].firstMatch
        press(theme)
        if !theme.isSelected { press(theme) }
        XCTAssert(theme.isSelected, "\(name) is chosen")
    }

    /// The panel is pulled down by its top on an ordinary iPhone. Opened, an iPhone Duo shows it beside its button instead.
    @MainActor private func closeLook() {
        let theme = app.buttons["Original"].firstMatch
        guard theme.waitForExistence(timeout: 5) else { return XCTFail("The panel isn't open") }
        // The first pull may only make it lower.
        for _ in 0..<2 where theme.exists {
            let y = theme.frame.minY - 20
            let top = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 2, dy: y))
            top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: app.frame.height - y - 12)), withVelocity: .fast, thenHoldForDuration: 0)
            if theme.waitForNonExistence(timeout: 3) { return }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)).tap()
    }

    /// Presses the page itself: near its right side is forward, in the middle is the controls.
    @MainActor private func tap(_ x: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.45)).tap()
    }

    @MainActor private func pull(_ ribbon: XCUIElement, _ distance: Double) {
        let end = ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        end.press(forDuration: 0.05, thenDragTo: end.withOffset(CGVector(dx: -6, dy: distance)), withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    @MainActor private func call(_ path: String) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: server.appending(path: path))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(path): \(String(decoding: data, as: UTF8.self))")
        return data
    }

    @MainActor private func place(_ book: String) async throws -> String {
        let all = try JSONSerialization.jsonObject(with: await call("test/progress")) as? [String: [String: Any]]
        return all?[book]?["ebookLocation"] as? String ?? ""
    }

    private enum Pose { case closed, open, half, table }

    /// A phone held upright and opened is wide, as a book. On a table it is half folded too, but turned, so the fold lies across.
    @MainActor private func pose(_ pose: Pose) async throws {
        XCUIDevice.shared.orientation = pose == .table ? .landscapeLeft : .portrait
        let degrees: Double = switch pose {
        case .closed: 0
        case .open: 180
        case .half, .table: 108
        }
        try await Fold.set(degrees)
        // The app moves to the other screen in its own time, and a picture before that is black.
        for _ in 0..<20 where app.exists && (app.frame.width > 600) != (pose != .closed) { try await Task.sleep(for: .seconds(1)) }
        try await Task.sleep(for: .seconds(4))
        print("Pose \(pose): \(Fold.angle ?? -1), \(XCUIDevice.shared.orientation.rawValue), \(app.exists ? app.frame : .zero)")
    }

    /// iOS may offer to save the password on top of the app.
    @MainActor private func dismissPasswords() {
        for place in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let no = place.buttons.matching(NSPredicate(format: "label IN {'Not Now', 'Ikke nu'}")).firstMatch
            if no.waitForExistence(timeout: 4) {
                no.tap()
                _ = no.waitForNonExistence(timeout: 5)
                return
            }
        }
    }

    @MainActor private func picture(_ name: String) async throws {
        try await send(XCUIScreen.main.screenshot().pngRepresentation, as: name)
        for failure in failures { try await send(failure, as: "fejl-\(UInt64(Date.now.timeIntervalSince1970 * 1000))") }
        failures = []
    }

    @MainActor private func send(_ picture: Data, as name: String) async throws {
        var request = URLRequest(url: server.appending(path: "test/picture/\(name).png"))
        request.httpMethod = "POST"
        _ = try await URLSession.shared.upload(for: request, from: picture)
    }
}
