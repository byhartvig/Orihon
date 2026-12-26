import StoreKitTest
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
        app.launchEnvironment = ["ORIHON_SITTING": "240", "ORIHON_PAGES": "http://localhost:8377/test/pages", "ORIHON_CODE": "http://localhost:8377/test/code", "ORIHON_NOTES": "http://localhost:8377/test/note"]
        // Not a new reader, whose first book would open with its controls out.
        app.launchArguments = ["-AppleLanguages", "(da)", "-AppleLocale", "da_DK", "-hasRead", "YES"]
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

    /// The book on paper by itself and first, so nothing else can stand in its way.
    @MainActor func testFromPaper() async throws {
        try await launchFresh()
        try await signIn()
        try await scanBook()
        signOut()
        _ = try await call("test/forget")
    }

    /// A book is read without a library, and goes with the reader into one.
    @MainActor func testWithoutLibrary() async throws {
        try await launchFresh()
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(3))
        press(app.buttons["Start reading"])
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60), "There is a book, and it opens at once")
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        for _ in 0..<6 {
            tap(0.92)
            try await Task.sleep(for: .seconds(2))
        }
        try await picture("40b-læst")
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        let alice = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Alice'")).firstMatch
        XCTAssert(alice.waitForExistence(timeout: 20), "It lies on the shelf")
        try await Task.sleep(for: .seconds(2))
        try await picture("40-uden-login")
        app.terminate()
        app.launch()
        let resume = app.buttons["Continue"].firstMatch
        XCTAssert(resume.waitForExistence(timeout: 30), "The place is still there")
        try await Task.sleep(for: .seconds(2))
        try await picture("40c-igen")
        // The time is counted on the phone when there is no server.
        tab("Reading")
        try await Task.sleep(for: .seconds(2))
        try await picture("40f-læsning-uden-server")
        XCTAssertFalse(app.staticTexts["Nothing read yet"].exists, "What was read is there")
        tab("Books")
        // Put back on the shelf it isn't the book being read, but it keeps its place.
        try await Task.sleep(for: .seconds(1))
        alice.press(forDuration: 1.2)
        // What is pressed while the menu still grows is something else.
        XCTAssert(app.buttons["Put back on the shelf"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        // MEASURING, taken out again: why the press does nothing on an iPhone Duo.
        let back = app.buttons["Put back on the shelf"].firstMatch
        print("MENU app \(app.frame) window \(app.windows.firstMatch.frame) screen \(XCUIScreen.main.screenshot().image.size)")
        for name in ["Mark as finished", "Put back on the shelf", "Edit details", "Delete"] { for one in app.buttons.matching(identifier: name).allElementsBoundByIndex + app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex { print("MENU \(name) \(one.frame) hittable \(one.isHittable) enabled \(one.isEnabled)") } }
        press(back)
        try await Task.sleep(for: .seconds(2))
        try await picture("m1-tryk")
        print("MENU after a press: menu \(back.exists) continue \(resume.exists)")
        if back.exists {
            print("MENU tree \(app.debugDescription)")
            back.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.3)
            try await Task.sleep(for: .seconds(2))
            try await picture("m2-langt-tryk")
            print("MENU after a long press: menu \(back.exists) continue \(resume.exists)")
        }
        if back.exists {
            press(app.buttons["Edit details"])
            try await Task.sleep(for: .seconds(2))
            try await picture("m3-ret")
            print("MENU after Edit details: menu \(back.exists)")
        }
        XCTAssert(resume.waitForNonExistence(timeout: 10), "It rests")
        try await Task.sleep(for: .seconds(1))
        try await picture("40g-lagt-væk")
        try await pressBook(alice)
        press(app.buttons["Continue"])
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60), "It is taken up again")
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        goBack()
        XCTAssert(resume.waitForExistence(timeout: 10), "It is the book being read again")
        press(app.buttons["Sort and more"])
        try await Task.sleep(for: .seconds(1))
        try await picture("40d-menu")
        XCTAssertFalse(app.buttons["Get a library"].exists, "Nothing is sold where there is nothing to buy")
        press(app.buttons["Sign in"])
        XCTAssert(app.textFields["Server address"].waitForExistence(timeout: 10))
        try await fillIn()
        // The place in the book is sent when the book has come to the server.
        var moved = false
        for _ in 0..<20 where !moved {
            moved = (try JSONSerialization.jsonObject(with: await call("test/progress")) as? [String: Any])?["scanned"] != nil
            if !moved { try await Task.sleep(for: .seconds(2)) }
        }
        XCTAssert(moved, "The book and the place in it are in the library")
        try await Task.sleep(for: .seconds(2))
        try await picture("40e-i-biblioteket")
        signOut()
        _ = try await call("test/forget")
    }

    /// A library is bought in the app, opened, and deleted again.
    @MainActor func testSubscribing() async throws {
        // The shop is empty for an app that isn't on the phone yet, as when this test runs alone.
        try await launchFresh()
        try await Task.sleep(for: .seconds(3))
        app.terminate()
        let store = try SKTestSession(configurationFileNamed: "Orihon")
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
        app.launchEnvironment["ORIHON_SERVICE"] = "http://localhost:8377"
        app.launchEnvironment["ORIHON_COPIED"] = "a-key-for-the-test-1234"
        defer { for name in ["ORIHON_SERVICE", "ORIHON_COPIED"] { app.launchEnvironment[name] = nil } }
        try await launchFresh()
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(3))
        press(app.buttons["Sign in"])
        XCTAssert(app.textFields["Email"].waitForExistence(timeout: 10), "The library of the app needs no address")
        try await picture("41-log-ind-med-mail")
        press(app.buttons["Back"])
        press(app.buttons["Start reading"])
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60))
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        tap(0.92)
        try await Task.sleep(for: .seconds(2))
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        XCTAssert(app.buttons["Sort and more"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Take your books with you"].waitForExistence(timeout: 4), "Nothing is sold when a book is put away")
        press(app.buttons["Sort and more"])
        try await Task.sleep(for: .seconds(1))
        // There is one at the end of the shelf too, behind the menu.
        try XCTUnwrap(app.buttons.matching(identifier: "Get a library").allElementsBoundByIndex.last { $0.isHittable }).tap()
        XCTAssert(app.staticTexts["Take your books with you"].waitForExistence(timeout: 20))
        // The button is Apple's, in the language of the phone.
        let subscribe = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Subscribe' OR label BEGINSWITH[c] 'Abonn' OR label CONTAINS[c] 'free' OR label CONTAINS[c] 'gratis'")).firstMatch
        XCTAssert(subscribe.waitForExistence(timeout: 30), "There is something to buy")
        try await Task.sleep(for: .seconds(2))
        try await picture("41a-abonnementer")
        if canFold {
            try await pose(.open)
            try await picture("41b-abonnementer-åben")
            try await pose(.closed)
        }
        press(subscribe)
        let email = app.textFields["Email"]
        XCTAssert(email.waitForExistence(timeout: 30), "What was bought is known")
        try await Task.sleep(for: .seconds(1))
        try await picture("41c-købt")
        type("anna@example.com", in: email)
        type("correct horse", in: app.secureTextFields["New password"])
        XCTAssertEqual((app.secureTextFields.firstMatch.value as? String)?.count, 13, "All of the password is in the field")
        try await picture("41o-udfyldt")
        press(app.buttons["Open the library"])
        let allow = app.alerts.buttons["Allow"]
        XCTAssert(allow.waitForExistence(timeout: 30), "It asks before anything is sent to an AI")
        try await picture("41d-må-den-finde")
        // The phone's own question about the password comes on top of it, in its own time.
        dismissPasswords()
        press(allow)
        // The book has moved into the library, and is still the one being read.
        try await Task.sleep(for: .seconds(8))
        XCTAssert(app.buttons["Continue"].firstMatch.exists, "The place came along")
        try await picture("41h-bogen-flyttet")
        let told = (try JSONSerialization.jsonObject(with: await call("test/subscribed")) as? [String: Any])?["finds"] as? Bool
        XCTAssertEqual(told, true, "The server was told")
        press(app.buttons["Sort and more"])
        press(app.buttons["Privacy"])
        try await Task.sleep(for: .seconds(2))
        try await picture("41e-privatliv")
        press(app.buttons["Done"])
        // A key of one's own: the first is wrong, the next is kept, and it can be taken away again.
        press(app.buttons["Sort and more"])
        press(app.buttons["AI"])
        let openAI = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'OpenAI'")).firstMatch
        XCTAssert(openAI.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        try await picture("41i-vælg-ai")
        if canFold {
            try await pose(.open)
            try await picture("41j-vælg-ai-åben")
            try await pose(.closed)
        }
        press(openAI)
        // Apple's own button, in the language of the phone.
        let paste = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Paste' OR label BEGINSWITH[c] 'Indsæt' OR label BEGINSWITH[c] 'Sæt ind'")).firstMatch
        XCTAssert(paste.waitForExistence(timeout: 10), "A key can be pasted")
        try await Task.sleep(for: .seconds(1))
        try await picture("41k-indsæt-nøgle")
        paste.tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'accept that key'")).firstMatch.waitForExistence(timeout: 20), "It tells that the key is wrong")
        try await picture("41l-forkert-nøgle")
        paste.tap()
        XCTAssert(app.staticTexts["OpenAI is ready"].waitForExistence(timeout: 20), "The key is kept")
        try await Task.sleep(for: .seconds(1))
        try await picture("41m-nøglen-virker")
        press(app.buttons["Remove the key"])
        press(app.alerts.buttons["Remove"])
        XCTAssert(openAI.waitForExistence(timeout: 20), "Another can be chosen")
        press(app.buttons["Close"])
        try await Task.sleep(for: .seconds(1))
        press(app.buttons["Sort and more"])
        press(app.buttons["Account"])
        XCTAssert(app.buttons["Delete account"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        try await picture("41f-konto")
        press(app.buttons["Delete account"])
        let password = app.alerts.secureTextFields.firstMatch
        XCTAssert(password.waitForExistence(timeout: 5))
        try await picture("41g-slet-konto")
        type("correct horse", in: password)
        try await picture("41n-skrevet")
        press(app.alerts.buttons["Delete"])
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 20), "The account is gone")
        store.clearTransactions()
        _ = try await call("test/forget")
    }

    /// Your own language under each paragraph, and gone again without the place being lost.
    @MainActor func testTranslation() async throws {
        app.launchEnvironment["ORIHON_TRANSLATIONS"] = "http://localhost:8377/test/translate"
        defer { app.launchEnvironment["ORIHON_TRANSLATIONS"] = nil }
        try await launchFresh()
        try await signIn()
        let resume = app.buttons["Continue"].firstMatch
        XCTAssert(resume.waitForExistence(timeout: 20))
        try await goOn()
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60))
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        try await controls("Contents")
        press(app.buttons["Contents"])
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rabbit-Hole'")).firstMatch
        try await bringOut(chapter)
        press(chapter)
        XCTAssert(chapter.waitForNonExistence(timeout: 10), "The contents are put away")
        try await Task.sleep(for: .seconds(3))
        try await controls("Appearance")
        press(app.buttons["Appearance"])
        let look = app.staticTexts["look"].firstMatch
        XCTAssert(look.waitForExistence(timeout: 10))
        lift(look, -260)
        flip("Translation")
        try await Task.sleep(for: .seconds(1))
        try await picture("29-oversættelse-valg")
        press(app.buttons["Done"])
        try await Task.sleep(for: .seconds(3))
        try await picture("29a-oversættelse")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(2))
        try await picture("29b-oversættelse")
        if canFold {
            try await pose(.open)
            try await picture("29c-oversættelse-åben")
            try await pose(.closed)
        }
        let here = try await place("alice")
        XCTAssert(here.hasPrefix("epubcfi(/6/2!"), "Still in the first chapter: \(here)")
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        signOut()
        _ = try await call("test/forget")
    }

    /// The pages of a comic are turned with a finger, and brought closer with two.
    @MainActor func testComic() async throws {
        try await launchFresh()
        _ = try await call("test/comic")
        try await signIn()
        let comic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'The Rabbit'")).firstMatch
        try await pressBook(comic)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["Read"].firstMatch)
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60), "The comic opens")
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        let first = try await place("rabbit")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(1))
        let second = try await newPlace("rabbit", not: first)
        XCTAssert(second.hasPrefix("epubcfi(/6/4"), "A finger turns the page of a comic: \(second)")
        try await picture("26-tegneserie")
        app.webViews.firstMatch.pinch(withScale: 2.2, velocity: 2)
        try await Task.sleep(for: .seconds(1))
        try await picture("26a-tegneserie-tæt-på")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(4))
        let closer = try await place("rabbit")
        XCTAssertEqual(closer, second, "A finger moves a page that is seen closer")
        tap(0.92)
        let third = try await newPlace("rabbit", not: second)
        XCTAssert(third.hasPrefix("epubcfi(/6/6"), "A press at the side still turns the page: \(third)")
        if canFold {
            try await pose(.open)
            try await picture("26b-tegneserie-åben")
            try await pose(.closed)
        }
        tap(0.5)
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        goBack()
        try await Task.sleep(for: .seconds(1))

        // A map in another book is opened by itself, in Apple's own view of a picture.
        try await pressBook(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'The Island'")).firstMatch)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["Read"].firstMatch)
        let map = app.webViews.firstMatch.images["Map of the island"].firstMatch
        XCTAssert(map.waitForExistence(timeout: 60), "The map is on the page")
        try await Task.sleep(for: .seconds(2))
        try await picture("26c-kort-i-bogen")
        if map.exists {
            map.tap()
            let done = app.buttons["Close"]
            XCTAssert(done.waitForExistence(timeout: 10), "The map is shown by itself")
            try await Task.sleep(for: .seconds(1))
            try await picture("26d-kort-stort")
            app.scrollViews.images["Map of the island"].firstMatch.doubleTap()
            try await Task.sleep(for: .seconds(1))
            try await picture("26d-kort-tæt-på")
            if done.exists { done.tap() }
            try await Task.sleep(for: .seconds(2))
        }
        tap(0.5)
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        goBack()
        try await Task.sleep(for: .seconds(1))

        // The sound in a book is played, and the page goes along from the first chapter into the second.
        try await pressBook(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Told aloud'")).firstMatch)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["Read"].firstMatch)
        XCTAssert(app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: 60))
        try await Task.sleep(for: .seconds(2))
        tap(0.5)
        press(app.buttons["Read aloud"])
        try await Task.sleep(for: .seconds(6))
        try await picture("26e-oplæser")
        var heard = ""
        for _ in 0..<60 where !heard.hasPrefix("epubcfi(/6/6") {
            try await Task.sleep(for: .seconds(1))
            heard = try await place("told")
        }
        XCTAssert(heard.hasPrefix("epubcfi(/6/6"), "The narrator has come to the next chapter: \(heard)")
        try await Task.sleep(for: .seconds(10))
        try await controls("Close the book")
        XCTAssert(app.buttons["Read aloud"].waitForExistence(timeout: 5), "It stops at the end of the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        goBack()
        signOut()
        _ = try await call("test/forget")
    }

    /// A page is shared from Safari. How Safari's own buttons lie changes from one iOS to the next, so what can't be found is only written down.
    @MainActor func testShare() async throws {
        try await launchFresh()
        try await signIn()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(server.appending(path: "test/article"))
        guard safari.webViews.firstMatch.waitForExistence(timeout: 60) else { return print("Safari: no page") }
        try await Task.sleep(for: .seconds(5))
        // The simulator's Safari sometimes closes by itself just after it was opened.
        if safari.state != .runningForeground {
            XCUIDevice.shared.system.open(server.appending(path: "test/article"))
            guard safari.webViews.firstMatch.waitForExistence(timeout: 60) else { return print("Safari: no page") }
            try await Task.sleep(for: .seconds(5))
        }
        let share = safari.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label IN {'Share', 'Del'}")).firstMatch
        if !share.waitForExistence(timeout: 5) || !share.isHittable {
            print("Safari: \(safari.buttons.allElementsBoundByIndex.map { "\($0.identifier)/\($0.label)" })")
            safari.buttons.matching(NSPredicate(format: "identifier CONTAINS 'More' OR label IN {'More', 'Mere', 'Page Menu'}")).firstMatch.tap()
            try await Task.sleep(for: .seconds(2))
        }
        try await picture("30b-safari")
        guard share.waitForExistence(timeout: 5) else { return print("Safari: \(safari.debugDescription)") }
        share.tap()
        try await Task.sleep(for: .seconds(4))
        try await picture("30c-del")
        let orihon = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Orihon'")).firstMatch
        guard orihon.waitForExistence(timeout: 10) else { return print("Safari: \(safari.debugDescription)") }
        // It can only be pressed when the sheet has come all the way up.
        try await Task.sleep(for: .seconds(3))
        orihon.tap()
        try await Task.sleep(for: .milliseconds(700))
        try await picture("30d-delt")
        try await Task.sleep(for: .seconds(3))
        if orihon.exists, orihon.isHittable {
            print("Pressed Orihon again")
            orihon.tap()
            try await Task.sleep(for: .seconds(3))
        }
        // The sheet goes when the page is kept, which takes a while on a busy Mac.
        if !orihon.waitForNonExistence(timeout: 20) { print("Safari: the sheet is still there") }
        app.activate()
        let bound = app.buttons.matching(NSPredicate(format: "label CONTAINS 'How books were bound'")).firstMatch
        if !bound.waitForExistence(timeout: 30) { try await bringUp(bound) }
        XCTAssert(bound.exists, "What was shared is on the shelf")
        signOut()
        _ = try await call("test/forget")
    }

    /// With the letters of the phone set large, and what Apple's own check says about names, sizes and contrast. What it says is only written down.
    @MainActor func testZLarge() async throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        try await launchFresh()
        try await signIn()
        try await Task.sleep(for: .seconds(2))
        try await look(at: "27-stor-bogreol")
        // With letters this large the other books are further down.
        let dracula = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dracula'")).firstMatch
        for _ in 0..<5 where !(dracula.exists && dracula.isHittable) {
            app.swipeUp()
            try await Task.sleep(for: .seconds(1))
        }
        press(dracula)
        try await Task.sleep(for: .seconds(2))
        try await look(at: "27a-stor-bogside")
        // Only a few of the books in the test have a file.
        goBack()
        try await Task.sleep(for: .seconds(1))
        try await goOn()
        XCTAssert(app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: 60))
        try await Task.sleep(for: .seconds(2))
        tap(0.5)
        XCTAssert(app.buttons["Appearance"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        try await look(at: "27b-stor-læser")
        press(app.buttons["Appearance"])
        try await Task.sleep(for: .seconds(2))
        try await look(at: "27c-stor-udseende")
        press(app.buttons["Done"])
        try await Task.sleep(for: .seconds(2))
        try await controls("Contents")
        press(app.buttons["Contents"])
        try await Task.sleep(for: .seconds(2))
        try await look(at: "27d-stor-indhold")
    }

    /// Pages that turn like paper, stopped on their way.
    @MainActor func testLeaf() async throws {
        app.launchEnvironment["ORIHON_LEAF"] = "7"
        defer { app.launchEnvironment["ORIHON_LEAF"] = nil }
        try await launchFresh()
        try await signIn()
        let resume = app.buttons["Continue"].firstMatch
        XCTAssert(resume.waitForExistence(timeout: 20))
        try await goOn()
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60))
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        tap(0.5)
        press(app.buttons["Contents"])
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rabbit-Hole'")).firstMatch
        try await bringOut(chapter)
        press(chapter)
        XCTAssert(chapter.waitForNonExistence(timeout: 10), "The contents are put away")
        try await Task.sleep(for: .seconds(3))
        try await controls("Appearance")
        press(app.buttons["Appearance"])
        let look = app.staticTexts["look"].firstMatch
        XCTAssert(look.waitForExistence(timeout: 10))
        lift(look, -260)
        try await Task.sleep(for: .seconds(1))
        let turning = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Turning pages'")).firstMatch
        for _ in 0..<4 where !turning.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        press(turning)
        press(app.buttons["Like paper"].firstMatch)
        press(app.buttons["Done"])
        try await Task.sleep(for: .seconds(2))
        // One page, forwards and back.
        let first = try await place("alice")
        tap(0.9)
        try await Task.sleep(for: .seconds(2))
        try await picture("31-blad")
        try await Task.sleep(for: .seconds(8))
        try await picture("31a-blad-vendt")
        let second = try await place("alice")
        XCTAssertNotEqual(first, second, "The leaf turns the page")
        tap(0.1)
        try await Task.sleep(for: .seconds(4))
        try await picture("31b-blad-tilbage")
        try await Task.sleep(for: .seconds(7))
        // A finger that comes most of the way turns it, and one that lets go too early doesn't.
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(forDuration: 0, thenDragTo: app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)), withVelocity: .default, thenHoldForDuration: 0)
        try await Task.sleep(for: .seconds(10))
        let dragged = try await place("alice")
        XCTAssertEqual(dragged, second, "The finger turns the leaf")
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(forDuration: 0, thenDragTo: app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1)
        try await Task.sleep(for: .seconds(11))
        let fallen = try await place("alice")
        XCTAssertEqual(fallen, second, "Let go of too early, the leaf falls back")
        guard canFold else { return }
        // Over the fold of the open book.
        try await pose(.open)
        try await Task.sleep(for: .seconds(3))
        let before = try await place("alice")
        tap(0.95)
        try await Task.sleep(for: .seconds(2))
        try await picture("31c-blad-åben")
        try await Task.sleep(for: .seconds(1))
        try await picture("31d-blad-åben")
        try await Task.sleep(for: .seconds(7))
        try await picture("31e-blad-åben-vendt")
        let after = try await place("alice")
        XCTAssertNotEqual(before, after, "A press at the edge turns the page of the open phone")
        tap(0.05)
        try await Task.sleep(for: .seconds(4))
        try await picture("31f-blad-åben-tilbage")
        try await Task.sleep(for: .seconds(6))
        let back = try await place("alice")
        XCTAssertNotEqual(back, after, "And back again")
        try await pose(.closed)
    }

    /// Left alone, the app does nothing, or the phone gets warm. Afterwards, how it looks in the dark.
    @MainActor func testRest() async throws {
        try await launchFresh()
        try await signIn()
        try await Task.sleep(for: .seconds(20))
        try await rests("shelf")
        try await pressBook(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dracula'")).firstMatch)
        try await rests("the page of a book")
        _ = try await call("test/dark")
        try await Task.sleep(for: .seconds(3))
        try await picture("40a-mørk-bogside")
        goBack()
        try await Task.sleep(for: .seconds(2))
        try await picture("40b-mørk-bogreol")
        tab("Reading")
        try await Task.sleep(for: .seconds(3))
        try await picture("40c-mørk-læsning")
        tab("Books")
        try await goOn()
        try await Task.sleep(for: .seconds(canFold ? 45 : 12))
        try await rests("a page")
        try await picture("40d-mørk-læser")
        tap(0.5)
        try await rests("a page with its controls")
        try await picture("40e-mørk-side")
        // Ten minutes, while the ribbon is on its way up.
        pull(app.descendants(matching: .any)["Bookmark"].firstMatch, 230)
        try await rests("a page with the ribbon down")
        try await picture("40f-mørk-ti-minutter")
        _ = try await call("test/light")
    }

    /// Nothing is asked of the app meanwhile, for each question makes it work.
    @MainActor private func rests(_ what: String) async throws {
        func work() async throws -> Double { (try JSONSerialization.jsonObject(with: await call("test/work")) as? [String: Double])?["seconds"] ?? 0 }
        try await Task.sleep(for: .seconds(8))
        var share = 0.0
        // The simulator now and then starts a web page of its own, which is counted too. What the app does by itself goes on, so it is there the second time as well.
        for _ in 0..<2 {
            let before = try await work()
            try await Task.sleep(for: .seconds(25))
            share = try await (work() - before) / 25 * 100
            print("At rest on \(what): \(share.formatted(.number.precision(.fractionLength(1)))) %")
            if share < 8 { break }
        }
        XCTAssertLessThan(share, 8, "The app rests on \(what)")
    }

    /// Two books beside each other on an open iPhone Duo.
    @MainActor func testZTwoBooks() async throws {
        guard canFold else { return }
        try await launchFresh()
        try await signIn()
        try await pose(.open)
        press(app.buttons["More"])
        try await Task.sleep(for: .seconds(1))
        try await picture("28-menu-åben")
        press(app.buttons["Open in a new window"])
        XCTAssert(app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: 60), "The book opens in a window of its own")
        try await Task.sleep(for: .seconds(3))
        try await picture("28a-to-vinduer")
        try await pose(.closed)
        XCTAssert(app.webViews.firstMatch.exists, "The book is still open when the phone is folded")
        try await picture("28c-foldet-sammen")
    }

    @MainActor private func look(at name: String) async throws {
        try await picture(name)
        var said: [String] = []
        try? app.performAccessibilityAudit { issue in
            said.append("\(issue.compactDescription): \(issue.element?.label ?? "?")")
            return true
        }
        var request = URLRequest(url: server.appending(path: "test/note"))
        request.httpMethod = "POST"
        _ = try await URLSession.shared.upload(for: request, from: Data("AUDIT \(name)\n\(said.joined(separator: "\n"))".utf8))
    }

    /// From a note to its page, back to a book after three weeks, somebody else's notes, and a page on paper found on the shelf.
    @MainActor func testPlaces() async throws {
        app.launchEnvironment["ORIHON_CLIPPINGS"] = "Alice's Adventures in Wonderland (Carroll, Lewis)\r\n- Your Highlight on page 71 | Location 1060 | Added on Monday, 6 March 2023 10:11:12\r\n\r\nWhat do you mean by that?” said the Caterpillar sternly\r\n==========\r\n"
        defer { (app.launchEnvironment["ORIHON_CLIPPINGS"], app.launchEnvironment["ORIHON_LENT"]) = (nil, nil) }
        try await launchFresh()
        _ = try await call("test/longago")
        try await signIn()
        let was = try await place("alice")
        press(app.alerts.buttons["OK"])

        // The note shows its page, and the place in the book stays where it was.
        tab("Notes")
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS 'What do you mean'")).firstMatch)
        press(app.buttons["Look up"])
        XCTAssert(app.buttons["Don’t allow"].waitForExistence(timeout: 10), "It asks before it looks anything up")
        try await Task.sleep(for: .seconds(1))
        try await picture("33-spørg")
        press(app.buttons["Don’t allow"])
        let shows = app.buttons["Show in the book"].firstMatch
        press(shows)
        let read = app.buttons["Read from here"].firstMatch
        XCTAssert(read.waitForExistence(timeout: 60), "The page of the note is shown")
        for _ in 0..<60 where !read.isHittable || !read.isEnabled { try await Task.sleep(for: .seconds(1)) }
        try await picture("33a-notens-side")
        XCTAssertFalse(app.alerts.firstMatch.exists, "The passage is found by its words")
        closePeek()
        try await Task.sleep(for: .seconds(2))
        let after = try await place("alice")
        XCTAssertEqual(after, was, "A look at a note doesn't move the place")
        app.terminate()
        app.launchEnvironment["ORIHON_CLIPPINGS"] = nil

        // Somebody lends their notes. The book opens where the last scene begins, and they are grey in it.
        app.launchEnvironment["ORIHON_LENT"] = #"{"id": "eva", "title": "Alice’s Adventures in Wonderland", "author": "Lewis Carroll", "from": "Eva", "lines": [{"text": "said Alice, rather doubtfully, as she remembered the number", "note": "This is where I began to laugh", "chapter": "", "fraction": 0.38}]}"#
        app.launch()
        XCTAssert(app.alerts.firstMatch.waitForExistence(timeout: 15), "It is told whose notes they are")
        try await picture("34-lånte-noter")
        press(app.alerts.buttons["OK"])
        try await goOn()
        let book = app.webViews.firstMatch, skip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Skip to page'")).firstMatch
        // Before it, the last that was read and who was there.
        let scene = app.buttons["Read the last scene again"].firstMatch
        XCTAssert(scene.waitForExistence(timeout: 60), "It helps one to remember")
        try await Task.sleep(for: .seconds(3))
        try await picture("34d-vejen-tilbage")
        press(app.buttons["Pigeon"])
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First'")).firstMatch.waitForExistence(timeout: 20), "It tells who that was")
        try await Task.sleep(for: .seconds(1))
        try await picture("34e-hvem-var-det")
        if canFold {
            try await pose(.open)
            try await picture("34f-vejen-tilbage-åben")
            try await pose(.closed)
        }
        press(scene)
        XCTAssert(scene.waitForNonExistence(timeout: 10))
        XCTAssert(skip.waitForExistence(timeout: 20), "The last scene is read again")
        try await Task.sleep(for: .seconds(5))
        try await picture("34a-velkommen-tilbage")
        let line = book.staticTexts.matching(NSPredicate(format: "label CONTAINS 'rather doubtfully'")).firstMatch
        XCTAssert(line.waitForExistence(timeout: 20), "The scene that is read again")
        // The second of its three lines. A paragraph that goes on across the page would have its middle between the two pages.
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let laugh = app.staticTexts["This is where I began to laugh"].firstMatch
        XCTAssert(laugh.waitForExistence(timeout: 10), "What they wrote is shown")
        try await Task.sleep(for: .seconds(1))
        try await picture("34b-lånt-note")
        for _ in 0..<3 where laugh.exists {
            let from = laugh.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 420)), withVelocity: .fast, thenHoldForDuration: 0)
            try await Task.sleep(for: .seconds(2))
        }
        app.swipeLeft()
        try await Task.sleep(for: .seconds(3))
        let meanwhile = try await place("alice")
        XCTAssertEqual(meanwhile, was, "The place is kept while the scene is read again")
        press(skip)
        XCTAssert(skip.waitForNonExistence(timeout: 10))
        try await Task.sleep(for: .seconds(3))
        try await picture("34c-sprunget-over")
        app.swipeLeft()
        let next = try await newPlace("alice", not: was)
        XCTAssertNotEqual(next, was, "From there it is read as always")
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))

        // A page on paper under the camera.
        tab("Search")
        press(app.buttons["Find a page on paper"])
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Hold the phone over a page', 'Looking in your books'}")).firstMatch.waitForExistence(timeout: 20))
        try await picture("35-peg-på-siden")
        XCTAssert(read.waitForExistence(timeout: 90), "The page is found on the shelf")
        for _ in 0..<60 where !read.isHittable || !read.isEnabled { try await Task.sleep(for: .seconds(1)) }
        try await picture("35a-side-fundet")
        if canFold {
            try await pose(.open)
            try await picture("35b-side-fundet-åben")
            try await pose(.closed)
        }
        closePeek()
    }

    /// What was added to the shelf and the reader later: words in all the books, a pdf, corrections, reading aloud and one line at a time.
    @MainActor func testMore() async throws {
        try await launchFresh()
        try await signIn()

        // Only some of the books, in the order of their series.
        press(app.buttons["Sort and more"])
        try await Task.sleep(for: .seconds(1))
        try await picture("20-menu")
        press(app.buttons["Series"])
        try await Task.sleep(for: .seconds(2))
        try await picture("20a-serier")
        press(app.buttons["Add to the shelf"])
        try await Task.sleep(for: .seconds(1))
        try await picture("20b-læg-ind")
        // A page on the web becomes a small book.
        press(app.buttons["Save a web page"])
        let link = app.textFields.firstMatch
        XCTAssert(link.waitForExistence(timeout: 10), "It asks for the link")
        link.typeText("example.com/bound")
        try await Task.sleep(for: .seconds(1))
        try await picture("30-webside")
        press(app.alerts.buttons["Save"])
        let bound = app.buttons.matching(NSPredicate(format: "label CONTAINS 'How books were bound'")).firstMatch
        if !bound.waitForExistence(timeout: 20) { try await bringUp(bound) }
        XCTAssert(bound.exists, "The page is on the shelf")
        try await Task.sleep(for: .seconds(1))
        try await picture("30a-gemt")

        // A book in a series, and what is known about it.
        try await pressBook(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dracula'")).firstMatch)
        try await Task.sleep(for: .seconds(2))
        let more = app.descendants(matching: .any)["More in the series"].firstMatch
        for _ in 0..<3 where !more.exists || !more.isHittable { app.swipeUp() }
        XCTAssert(more.exists, "The others in the series are shown")
        try await picture("21-mere-i-serien")
        // Nobody has opened it on this phone, so only the server can know.
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '602' OR value CONTAINS '602'")).firstMatch.exists, "How many pages it has is told before it is opened")
        press(app.buttons["More"].firstMatch)
        try await Task.sleep(for: .seconds(1))
        try await picture("21a-bogens-menu")
        press(app.buttons["Edit details"])
        let title = app.textFields["Title"].firstMatch
        XCTAssert(title.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        try await picture("21b-ret")
        if title.exists {
            title.tap()
            title.typeText(" revised")
            press(app.buttons["Save"])
            XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'revised'")).firstMatch.waitForExistence(timeout: 15), "The new title is kept")
        }
        goBack()
        try await Task.sleep(for: .seconds(2))

        // A pdf.
        let walden = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Walden'")).firstMatch
        try await pressBook(walden)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["Read"].firstMatch)
        try await Task.sleep(for: .seconds(6))
        try await picture("22-pdf")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(4))
        let pdf = try await place("walden")
        XCTAssertEqual(pdf, "2", "The page of a pdf is saved as its number")
        let ribbon = app.descendants(matching: .any)["Bookmark"].firstMatch
        if ribbon.waitForExistence(timeout: 5) {
            pull(ribbon, 90)
            try await Task.sleep(for: .seconds(2))
            XCTAssertEqual(ribbon.value as? String, "1", "A page of a pdf can be marked")
        } else { XCTFail("A pdf has no ribbon") }
        tap(0.5)
        XCTAssert(app.buttons["Close the book"].waitForExistence(timeout: 5))
        try await picture("22a-pdf-knapper")
        press(app.buttons["Contents"])
        try await Task.sleep(for: .seconds(1))
        try await picture("22b-pdf-indhold")
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Where I Lived'")).firstMatch)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons["Paper"])
        press(app.buttons["Slate"])
        try await Task.sleep(for: .seconds(2))
        try await picture("22d-pdf-mørk")
        // The words are in the upper part of the page. They get their line as soon as the finger is lifted.
        tap(0.5)
        try await Task.sleep(for: .seconds(1))
        let word = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.42))
        word.press(forDuration: 1, thenDragTo: word.withOffset(CGVector(dx: 70, dy: 20)), withVelocity: .slow, thenHoldForDuration: 0.2)
        try await Task.sleep(for: .seconds(2))
        try await picture("22e-pdf-understreget")
        tap(0.5)
        press(app.buttons["Paper"])
        press(app.descendants(matching: .any)["Trim margins"].firstMatch)
        try await Task.sleep(for: .seconds(3))
        try await picture("22f-pdf-uden-kanter")
        if canFold {
            try await pose(.open)
            try await picture("22c-pdf-åben")
            try await pose(.closed)
        }
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        goBack()
        try await Task.sleep(for: .seconds(1))

        // Words in all the books. A press shows their page, and the place in the book stays where it was.
        tab("Search")
        let field = app.searchFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "The search opens")
        guard field.exists else { return }
        try await explore()
        field.tap()
        // The app told the server what is in the pdf while it was open. There the word is divided at the end of a line.
        field.typeText("impertinent, but")
        let inPdf = app.buttons.matching(NSPredicate(format: "label CONTAINS 'considering the circumstances'")).firstMatch
        XCTAssert(inPdf.waitForExistence(timeout: 15), "The words are found in the pdf")
        if inPdf.exists {
            press(inPdf)
            try await Task.sleep(for: .seconds(2))
            try await picture("23b-pdf-ved-ordene")
            let still = try await place("walden")
            XCTAssertEqual(still, "2", "A look at the words doesn't move the place")
            closePeek()
            try await Task.sleep(for: .seconds(2))
            field.tap()
        }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText("rabbit hole")
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS 'went straight on'")).firstMatch
        XCTAssert(found.waitForExistence(timeout: 15), "The words are found in the book")
        try await Task.sleep(for: .seconds(1))
        try await picture("23-søg-i-alle")
        let before = try await place("alice")
        press(found)
        let goOn = app.buttons["Read from here"].firstMatch
        XCTAssert(goOn.waitForExistence(timeout: 60), "The page is shown")
        for _ in 0..<60 where !goOn.isHittable || !goOn.isEnabled { try await Task.sleep(for: .seconds(1)) }
        try await picture("23a-forsmag")
        // Another page, to see that nothing is saved.
        app.swipeLeft()
        try await Task.sleep(for: .seconds(3))
        try await picture("23c-forsmag-næste-side")
        let after = try await place("alice")
        XCTAssertEqual(after, before, "A look at the words doesn't move the place")
        closePeek()
        try await Task.sleep(for: .seconds(2))
        // All the places in the book, to choose from.
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '13 more'")).firstMatch)
        let every = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'rabbit-hole' AND label CONTAINS[c] 'hedge'")).firstMatch
        XCTAssert(every.waitForExistence(timeout: 60), "Every place is in the list")
        try await Task.sleep(for: .seconds(1))
        try await picture("23e-alle-steder")
        press(every)
        for _ in 0..<60 where !goOn.isHittable || !goOn.isEnabled { try await Task.sleep(for: .seconds(1)) }
        try await picture("23f-valgt-sted")
        closePeek()
        try await Task.sleep(for: .seconds(2))
        press(found)
        for _ in 0..<60 where !goOn.exists || !goOn.isHittable || !goOn.isEnabled { try await Task.sleep(for: .seconds(1)) }
        press(goOn)
        XCTAssert(goOn.waitForNonExistence(timeout: 10), "The page is put away: \(goOn.debugDescription)")
        try await Task.sleep(for: .seconds(canFold ? 45 : 8))
        try await picture("23d-læs-herfra")
        let chosen = try await newPlace("alice", not: before)
        XCTAssertNotEqual(chosen, before, "Now the book is read from there")
        XCTAssert(app.webViews.firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS 'straight on like a tunnel'")).firstMatch.waitForExistence(timeout: 20), "The book opens where the words are")

        // Read aloud, and then one line at a time.
        try await controls("Read aloud")
        press(app.buttons["Read aloud"])
        try await Task.sleep(for: .seconds(4))
        try await picture("24-oplæsning")
        try await controls("Contents")
        try await Task.sleep(for: .seconds(1))
        try await picture("24a-oplæsning-knapper")
        press(app.buttons["Reading aloud"].exists ? app.buttons["Reading aloud"] : app.buttons["Read aloud"])
        try await Task.sleep(for: .seconds(2))
        try await picture("24b-oplæsning-menu")
        press(app.buttons["Stop"])
        try await Task.sleep(for: .seconds(2))

        // From the last chapter past the last page: the next in the series lies ready.
        try await controls("Contents")
        press(app.buttons["Contents"])
        try await Task.sleep(for: .seconds(1))
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Evidence'")).firstMatch
        for _ in 0..<4 where !last.exists || !last.isHittable { app.swipeUp() }
        press(last)
        try await Task.sleep(for: .seconds(3))
        let end = app.staticTexts["The end"].firstMatch
        for _ in 0..<40 where !end.exists {
            tap(0.92)
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssert(end.exists, "There is an end after the last page")
        try await Task.sleep(for: .seconds(1))
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '5h 12m'")).firstMatch.waitForExistence(timeout: 10), "The last page tells of the time with the book")
        try await picture("25-slut")
        let own = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'A line of your own'")).firstMatch
        for _ in 0..<3 where !own.isHittable { app.swipeUp() }
        press(own)
        own.typeText("Curiouser to the very end")
        try await Task.sleep(for: .seconds(1))
        try await picture("25a-egen-linje")
        app.swipeDown()
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        // It folds out at the end of the strip, with the line.
        tab("Reading")
        let panel = app.buttons.matching(NSPredicate(format: "label CONTAINS 'finished' AND label CONTAINS 'Curiouser to the very end'")).firstMatch
        XCTAssert(panel.waitForExistence(timeout: 10), "What was finished is remembered")
        try await Task.sleep(for: .seconds(2))
        try await picture("26-strimlen")
        app.swipeRight()
        try await Task.sleep(for: .seconds(2))
        try await picture("26a-strimlen-tidligere")
        if canFold {
            try await pose(.open)
            try await picture("26b-strimlen-åben")
            try await pose(.closed)
        }
    }

    @MainActor func testReading() async throws {
        try await launchFresh()

        // Signing in: first with the code a Bogreol shows on the web, then by hand with a wrong password first.
        let address = app.textFields["Server address"]
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(3))
        try await picture("01-velkommen")
        openForm()
        try await Task.sleep(for: .seconds(1))
        try await picture("01-log-ind")
        try await scan()
        openForm()
        type("http://localhost:8377", in: address)
        type("reader", in: app.textFields["Username"])
        type("wrong", in: app.secureTextFields["Password"])
        press(app.buttons["Sign in"].firstMatch)
        XCTAssert(app.staticTexts["Wrong username or password"].waitForExistence(timeout: 10))
        type("correct horse", in: app.secureTextFields["Password"])
        press(app.buttons["Sign in"].firstMatch)

        // The shelf, closed and open.
        let resume = app.buttons["Continue"].firstMatch
        XCTAssert(resume.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(2))
        dismissPasswords()
        try await picture("02-bogreol")
        let dracula = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dracula'")).firstMatch
        try await folders()
        try await pressBook(dracula)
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

        XCTAssert(app.staticTexts["Constable"].exists)
        try await picture("05e-bogside")
        app.swipeUp()
        try await Task.sleep(for: .seconds(1))
        try await picture("05g-bogside-rullet")
        app.swipeDown()
        try await Task.sleep(for: .seconds(2))
        goBack()
        try await year()

        // Reading.
        XCTAssert(resume.waitForExistence(timeout: 5))
        try await goOn()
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
        let ribbon = app.descendants(matching: .any)["Bookmark"].firstMatch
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

        // Pulled all the way it hangs far down, and rises while one reads.
        try await turnTo("0", ribbon)
        let short = ribbon.frame.height
        pull(ribbon, 230)
        try await Task.sleep(for: .seconds(2))
        let deep = ribbon.frame.height
        XCTAssertGreaterThan(deep, short + 60, "The ribbon hangs far down")
        XCTAssertEqual(ribbon.value as? String, "0", "Ten minutes aren't a bookmark")
        try await picture("10h-ti-minutter")
        for _ in 0..<40 where ribbon.frame.height >= deep - 15 { try await Task.sleep(for: .seconds(2)) }
        XCTAssertLessThan(ribbon.frame.height, deep - 15, "It is rising")
        for _ in 0..<150 where ribbon.frame.height > short + 4 { try await Task.sleep(for: .seconds(2)) }
        XCTAssertEqual(ribbon.frame.height, short, accuracy: 4, "The ten minutes are over")
        try await turnTo("1", ribbon)

        // Holding a word and drawing over the text underlines it, and a press on the line looks it up.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        from.press(forDuration: 1, thenDragTo: from.withOffset(CGVector(dx: 60, dy: 60)), withVelocity: .slow, thenHoldForDuration: 0.2)
        try await Task.sleep(for: .seconds(2))
        try await picture("10d-streg")
        from.withOffset(CGVector(dx: 60, dy: 30)).tap()
        // Nothing is sent before the reader has said yes.
        let lookUp = app.buttons["Look up"].firstMatch
        XCTAssert(lookUp.waitForExistence(timeout: 10), "One's own words come first")
        try await Task.sleep(for: .seconds(1))
        try await picture("10j-egen-note-først")
        press(lookUp)
        XCTAssert(app.buttons["Allow"].waitForExistence(timeout: 10), "It asks before it looks anything up")
        try await picture("10i-spørg-først")
        press(app.buttons["Allow"])
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'handwritten'")).firstMatch
        XCTAssert(answer.waitForExistence(timeout: 10), "The passage is looked up")
        try await picture("10e-opslag")
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Write a note'")).firstMatch
        if note.exists {
            note.tap()
            note.typeText("Slangen igen")
            try await Task.sleep(for: .seconds(1))
            try await picture("10f-note")
        } else { XCTFail("Not there: the note") }
        if canFold {
            try await pose(.open)
            try await picture("10g-streg-åben")
            try await pose(.closed)
        }
        // The note is pulled down to put it away. With the keyboard up it is high, and the first pull may only make it lower.
        for _ in 0..<4 where answer.exists {
            let from = answer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 420)), withVelocity: .fast, thenHoldForDuration: 0)
            try await Task.sleep(for: .seconds(2))
        }
        XCTAssertFalse(answer.exists, "The note is put away")

        // The controls, the contents and the way back.
        tap(0.5)
        XCTAssert(app.buttons["Contents"].waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        try await picture("11-knapper")
        press(app.buttons["Appearance"])
        let look = app.staticTexts["look"].firstMatch
        XCTAssert(look.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(look.label, "Original")
        try await picture("12-udseender")
        try await choose("Calm")
        try await picture("12a-rolig")
        // The settings are Apple's own form, in a sheet that can be pulled up.
        press(app.steppers.firstMatch.buttons.element(boundBy: 1))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(look.label, "Yours")
        try await picture("12b-større")
        lift(look, -260)
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Typeface'")).firstMatch)
        try await Task.sleep(for: .seconds(1))
        try await picture("12c-skrift")
        press(app.buttons["New York"])
        try await Task.sleep(for: .seconds(1))
        try await picture("12d-indstillinger")
        flip("Hands-free")
        try await Task.sleep(for: .seconds(1))
        try await picture("12g-af-sig-selv")
        flip("Hands-free")
        let ring = app.buttons["Place in the book"].firstMatch
        if canFold {
            // In focus nothing but the book is left while it is read.
            flip("Focus")
            try await Task.sleep(for: .seconds(2))
            press(app.buttons["Done"])
            try await Task.sleep(for: .seconds(3))
            try await picture("12f-fokus")
            XCTAssertFalse(ring.exists, "The side is empty in focus")
            tap(0.5)
            XCTAssert(ring.waitForExistence(timeout: 5), "The ring comes with the buttons")
            press(app.buttons["Appearance"])
            XCTAssert(look.waitForExistence(timeout: 10))
            lift(look, -260)
            flip("Focus")
        }
        lift(look, 260)
        try await Task.sleep(for: .seconds(1))
        try await choose("Night")
        try await picture("12e-nat")
        try await choose("Original", forward: false)
        press(app.buttons["Done"])
        try await Task.sleep(for: .seconds(2))
        try await controls("Contents")
        press(app.buttons["Contents"])
        let chapter = app.buttons["Down the Rabbit-Hole"].firstMatch
        for _ in 0..<4 where !chapter.exists || !chapter.isHittable { app.collectionViews.firstMatch.swipeDown() }
        XCTAssert(chapter.waitForExistence(timeout: 5))
        try await picture("13-indhold")
        try await search()
        press(app.buttons["Notes"])
        try await Task.sleep(for: .seconds(1))
        try await picture("13b-noter")
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Slangen igen'")).firstMatch.exists, "The note is in the list")
        press(app.buttons["Chapters"])
        XCTAssert(chapter.waitForExistence(timeout: 5))
        for _ in 0..<4 where !chapter.isHittable { app.collectionViews.firstMatch.swipeDown() }
        press(chapter)
        try await Task.sleep(for: .seconds(2))

        // Chapter 1 of the test book has a script that would break the reader if it ran.
        tap(0.92)
        try await Task.sleep(for: .seconds(1))
        tap(0.5)
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to page'")).firstMatch
        XCTAssert(back.waitForExistence(timeout: 5), "The reader still works, and remembers where the reading was")
        try await picture("14-tilbage")
        press(back)
        try await Task.sleep(for: .seconds(3))
        let returned = try await place("alice")
        XCTAssertEqual(returned, turned)

        // Without a server: the page is saved on the phone, and sent when there is one again.
        _ = try await call("test/down")
        if isShown(app.buttons["Close the book"]) { tap(0.5) }
        XCTAssert(app.buttons["Close the book"].waitForNonExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        // A press might meet the underlined words.
        app.swipeLeft()
        try await Task.sleep(for: .seconds(3))
        try await picture("14a-uden-server")
        let during = try await place("alice")
        XCTAssertEqual(during, returned)
        app.terminate()
        app.launchEnvironment["ORIHON_DAYS"] = "1"
        app.launch()
        // Tomorrow, one of the lines is met again.
        // Which words were underlined depends on the size of the phone.
        let words = NSPredicate(format: "label CONTAINS[c] 'serpent' OR label CONTAINS[c] 'denying' OR label CONTAINS[c] 'telling' OR label CONTAINS[c] 'egg'")
        XCTAssert(app.descendants(matching: .any).matching(words).firstMatch.waitForExistence(timeout: 10), "The line of the day")
        try await picture("14b-dagens-streg")
        XCTAssert(resume.waitForExistence(timeout: 10), "The shelf is there without a server")
        XCTAssert(app.buttons["Offline"].waitForExistence(timeout: 10))
        tab("Notes")
        XCTAssert(app.staticTexts["Your notes"].firstMatch.waitForExistence(timeout: 10), "What was underlined is gathered")
        XCTAssert(app.searchFields.firstMatch.waitForExistence(timeout: 5), "The notes can be searched")
        try await Task.sleep(for: .seconds(1))
        try await picture("14c-noter")
        tab("Books")
        try await Task.sleep(for: .seconds(1))
        try await goOn()
        XCTAssert(book.staticTexts.firstMatch.waitForExistence(timeout: 60), "So is the book")
        try await Task.sleep(for: .seconds(2))
        try await picture("15a-åbnet-igen")
        _ = try await call("test/up")
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        app.activate()
        // A slow Mac may need more than a moment to send it.
        var sent = during
        for _ in 0..<50 {
            try await Task.sleep(for: .seconds(1))
            sent = try await place("alice")
            if sent != during { break }
        }
        XCTAssertNotEqual(sent, during, "The page read offline has reached the server")
        try await picture("15-til-sidst")
        tap(0.5)

        // The ring shows how far the book is read. It is turned to go somewhere else in it, and pressed to put the controls away.
        XCTAssert(ring.waitForExistence(timeout: 5))
        XCTAssertEqual(ring.frame.width, 48, accuracy: 1)
        let shown = ring.value as? String
        try await Task.sleep(for: .seconds(1))
        try await picture("15b-ring")
        let middle = ring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.withOffset(CGVector(dx: 0, dy: -18)).press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 30, dy: 4)), withVelocity: .slow, thenHoldForDuration: 0.3)
        try await Task.sleep(for: .seconds(3))
        XCTAssertNotEqual(ring.value as? String, shown, "The ring was turned")
        try await picture("15c-ring-drejet")
        press(ring)
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(app.buttons["Close the book"].exists)
        XCTAssertEqual(ring.exists, canFold, "Only a closed iPhone Duo has room for the ring while one reads")
        try await picture("15d-ring-læser")
        if canFold { press(ring) } else { tap(0.5) }
        XCTAssert(app.buttons["Close the book"].waitForExistence(timeout: 5))

        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(2))
        // The label is iOS's own, in the language of the phone.
        tab("Search")
        let search = app.searchFields.firstMatch
        XCTAssert(search.waitForExistence(timeout: 5), "The search opens")
        if search.exists {
            search.tap()
            search.typeText("drac")
            try await Task.sleep(for: .seconds(1))
            try await picture("16g-søgning")
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Frankenstein'")).firstMatch.exists, "Only what was searched for is left")
        }

        let sittings = String(decoding: try await call("test/reading"), as: UTF8.self)
        XCTAssert(sittings.contains("alice"), "The time spent reading has reached the server: \(sittings)")

        // From a Kindle comes a name, which is found in the book. Its note tells where it was met before.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        app.terminate()
        app.launchEnvironment["ORIHON_CLIPPINGS"] = "Alice's Adventures in Wonderland (Carroll, Lewis)\r\n- Your Highlight on page 71 | Location 1060 | Added on Monday, 6 March 2023 10:11:12\r\n\r\nHatter's\r\n==========\r\nAnother Book (Somebody)\r\n- Your Highlight on page 1 | Location 5 | Added on Monday, 6 March 2023 10:11:12\r\n\r\nWords\r\n==========\r\n"
        app.launch()
        XCTAssert(app.alerts.firstMatch.waitForExistence(timeout: 15), "It is told what came from the Kindle")
        try await picture("16h-kindle")
        press(app.alerts.buttons["OK"])
        try await goOn()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'First · '")).firstMatch.waitForExistence(timeout: 30), "The name was met before")
        try await Task.sleep(for: .seconds(1))
        try await picture("16i-navn")
        app.terminate()
        app.launchEnvironment["ORIHON_CLIPPINGS"] = nil

        // The widgets: first as the app draws them, then on the real Home Screen.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(3))
        app.terminate()
        app.launchEnvironment["ORIHON_WIDGETS"] = "1"
        app.launch()
        try await Task.sleep(for: .seconds(3))
        try await picture("17-widgets")
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lewis Carroll'")).firstMatch.exists, "The book in the widget is the one being read")
        app.terminate()
        app.launchEnvironment["ORIHON_WIDGETS"] = nil

        // The opening, standing still along the way.
        for time in ["0", "0.36", "0.5", "0.66"] {
            app.launchEnvironment["ORIHON_OPENING"] = time
            app.launch()
            try await Task.sleep(for: .seconds(1))
            try await picture("19-åbning-\(time)")
            app.terminate()
        }
        app.launchEnvironment["ORIHON_OPENING"] = nil
        try await addWidget()
    }

    /// The camera opens out of the button, finds the code and signs in. Afterwards the app is signed out again.
    @MainActor private func scan() async throws {
        if canFold {
            try await pose(.open)
            try await picture("01a-log-ind-åben")
            try await pose(.closed)
        }
        press(app.buttons["Scan code"])
        XCTAssert(app.buttons["Close"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        try await picture("01b-scanner")
        let working = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Signing in', 'Signed in'}")).firstMatch
        XCTAssert(working.waitForExistence(timeout: 15), "The code is found")
        try await picture("01c-kode-fundet")
        _ = app.descendants(matching: .any)["Signed in"].firstMatch.waitForExistence(timeout: 6)
        try await picture("01d-logget-ind")
        XCTAssert(app.buttons["Sort and more"].waitForExistence(timeout: 20), "The code signs in")
        try await Task.sleep(for: .seconds(2))
        signOut()
        try await Task.sleep(for: .seconds(2))
    }

    /// As on a new phone, whatever the test before it left behind.
    @MainActor private func launchFresh() async throws {
        _ = try await call("test/forget")
        app.launchEnvironment["ORIHON_FRESH"] = "1"
        app.launch()
        app.launchEnvironment["ORIHON_FRESH"] = nil
    }

    /// Waits until the place that was read to is another one, for a busy Mac turns pages slowly.
    @MainActor private func newPlace(_ book: String, not old: String) async throws -> String {
        for _ in 0..<20 {
            let now = try await place(book)
            if now != old, !now.isEmpty { return now }
            try await Task.sleep(for: .seconds(1))
        }
        return try await place(book)
    }

    @MainActor private func signIn() async throws {
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(3))
        openForm()
        try await fillIn()
    }

    /// From what one is met by to what there is to fill in.
    @MainActor private func openForm() {
        press(app.buttons["Sign in"])
        XCTAssert(app.textFields["Server address"].waitForExistence(timeout: 10))
    }

    @MainActor private func fillIn() async throws {
        type("http://localhost:8377", in: app.textFields["Server address"])
        type("reader", in: app.textFields["Username"])
        type("correct horse", in: app.secureTextFields["Password"])
        press(app.buttons["Sign in"].firstMatch)
        XCTAssert(app.buttons["Continue"].firstMatch.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(2))
        dismissPasswords()
    }

    @MainActor private func signOut() {
        press(app.buttons["Sort and more"])
        press(app.buttons["Sign out"])
        press(app.alerts.buttons["Sign out"])
        XCTAssert(app.buttons["Start reading"].waitForExistence(timeout: 10))
    }

    /// A book on paper is held under the camera and its pages turned. Two of them are turned too soon, and shown afterwards.
    @MainActor private func scanBook() async throws {
        func says(_ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch }
        press(app.buttons["Add to the shelf"])
        press(app.buttons["Scan a book"])
        XCTAssert(says("Show the front of the book").waitForExistence(timeout: 20))
        try await picture("16-scan-forside")
        let isFound = says("Open the book").waitForExistence(timeout: 30)
        XCTAssert(isFound, "The cover is found")
        // The rest is tried all the same.
        if !isFound { press(app.buttons["Skip"]) }
        XCTAssert(says("Next page").waitForExistence(timeout: 60), "The first two pages are read")
        try await picture("16a-næste-side")
        XCTAssert(says("Pages are missing").waitForExistence(timeout: 60), "It tells when pages were turned too soon")
        try await picture("16b-mangler")
        let done = app.buttons["Done"]
        if canFold {
            try await pose(.open)
            try await picture("16c-scan-åben")
            try await pose(.closed)
        }
        XCTAssert(says("Next page").waitForExistence(timeout: 150), "The missing pages are read")
        try await Task.sleep(for: .seconds(3))
        press(done)
        // A field with several lines isn't always a text field to the test.
        let title = app.descendants(matching: .any).matching(identifier: "scanned title").firstMatch
        guard title.waitForExistence(timeout: 10) else {
            XCTFail("The scanned book is shown before it is added")
            return press(app.buttons["Close"])
        }
        try await Task.sleep(for: .seconds(2))
        print("Read from the cover: \(title.value ?? "nothing")")
        try await picture("16d-scannet")
        XCTAssertFalse(says("Missing").exists, "All the pages are there")
        // Another name than the book that is on the shelf already.
        title.tap()
        title.typeText(" on paper")
        press(app.buttons["Add"])
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'on paper'")).firstMatch
        // The shelf only makes the covers that are near, and the newest may be below the screen.
        if !book.waitForExistence(timeout: 10) { try await bringUp(book) }
        XCTAssert(book.exists, "The scanned book is on the shelf")
        guard book.exists else { return press(app.buttons["Close"]) }
        let right = (try JSONSerialization.jsonObject(with: await call("test/scanned")) as? [String: Double])?["right"] ?? 0
        print("Read as it is printed: \(right)")
        XCTAssertGreaterThan(right, 0.95, "The pages are read as they are printed")
        try await Task.sleep(for: .seconds(2))
        try await picture("16e-på-hylden")
        try await pressBook(book)
        try await Task.sleep(for: .seconds(2))
        press(app.buttons.matching(NSPredicate(format: "label IN {'Read', 'Start reading'}")).firstMatch)
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 60), "The scanned book opens")
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 60)
        try await Task.sleep(for: .seconds(3))
        try await picture("16f-læst-fra-papir")
        try await controls("Close the book")
        press(app.buttons["Close the book"])
        try await Task.sleep(for: .seconds(1))
        goBack()
        try await Task.sleep(for: .seconds(2))
    }

    /// The search field behind it has a button of the same name.
    @MainActor private func closePeek() {
        let button = app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(button, "The page can be put away")
        button?.tap()
    }

    /// The search has iOS's own name, in the language of the phone.
    @MainActor private func tab(_ name: String) {
        let names = name == "Search" ? ["Search", "Søg"] : [name]
        let named = NSPredicate(format: "label IN %@", names), inBar = app.tabBars.buttons.matching(named).firstMatch
        let other = app.buttons.matching(named).firstMatch
        // On a page that was rolled the bar is small, and shows only some of its buttons.
        for _ in 0..<4 where !inBar.waitForExistence(timeout: 3) && !other.exists { app.swipeDown() }
        press(inBar.exists ? inBar : other)
    }

    /// What the books have in common: a genre, and from a book in it everything by its author.
    @MainActor private func explore() async throws {
        try await Task.sleep(for: .seconds(3))
        try await picture("32-udforsk")
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gothic, '")).firstMatch)
        try await Task.sleep(for: .seconds(3))
        try await picture("32a-genre")
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mary Shelley'")).firstMatch)
        try await Task.sleep(for: .seconds(3))
        press(app.buttons["Mary Shelley"])
        XCTAssert(app.staticTexts["Mary Shelley"].waitForExistence(timeout: 10), "All by the author")
        try await Task.sleep(for: .seconds(2))
        try await picture("32b-forfatter")
        for _ in 0..<3 {
            goBack()
            try await Task.sleep(for: .seconds(1))
        }
        app.swipeUp()
        try await Task.sleep(for: .seconds(1))
        try await picture("32c-udforsk-rullet")
        XCTAssert(app.searchFields.firstMatch.waitForExistence(timeout: 5), "Back where one searches")
    }

    /// What was read in a year.
    @MainActor private func year() async throws {
        tab("Reading")
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hunger, ' AND label CONTAINS 'finished'")).firstMatch.waitForExistence(timeout: 10), "The books that were read")
        try await Task.sleep(for: .seconds(2))
        try await picture("05j-strimlen")
        press(app.buttons["Days"])
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'books finished'")).firstMatch
        XCTAssert(words.waitForExistence(timeout: 10), "The year is there")
        try await Task.sleep(for: .seconds(1))
        try await picture("05h-læsning")
        if canFold {
            try await pose(.open)
            try await picture("05i-læsning-åben")
            try await pose(.closed)
        }
        tab("Books")
        try await Task.sleep(for: .seconds(1))
    }

    /// Finds a word in the book, goes to it and opens the contents again.
    @MainActor private func search() async throws {
        let field = app.searchFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "The book can be searched")
        guard field.exists else { return }
        field.tap()
        field.typeText("curious")
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'curious'")).firstMatch
        XCTAssert(found.waitForExistence(timeout: 20), "The word is found")
        try await Task.sleep(for: .seconds(2))
        try await picture("13c-søgning-i-bogen")
        press(found)
        try await Task.sleep(for: .seconds(1))
        try await picture("13d-fundet")
        try await Task.sleep(for: .seconds(4))
        tap(0.5)
        press(app.buttons["Contents"])
        try await Task.sleep(for: .seconds(1))
    }

    /// Collections: one from the server, one made here, and a book put in it.
    @MainActor private func folders() async throws {
        let gothic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gothic'")).firstMatch
        press(gothic)
        try await Task.sleep(for: .seconds(2))
        try await picture("02b-samling")
        goBack()
        try await Task.sleep(for: .seconds(1))
        press(app.buttons["Add to the shelf"])
        press(app.buttons["New collection"])
        let name = app.textFields["Name"].firstMatch
        XCTAssert(name.waitForExistence(timeout: 5))
        type("Winter", in: name)
        app.typeText("\n")
        try await Task.sleep(for: .seconds(1))
        for title in ["Hunger", "Alice"] { press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).allElementsBoundByIndex.last { $0.isHittable } ?? name) }
        try await picture("02c-ny-samling")
        press(app.buttons["Save"])
        let winter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Winter'")).firstMatch
        XCTAssert(winter.waitForExistence(timeout: 10), "The collection is on the shelf")
        try await Task.sleep(for: .seconds(1))
        try await picture("02d-samlinger")
        // Through the book's menu. Here the simulator only opens it, also when the book is to be dragged.
        let was = winter.label
        let monster = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Frankenstein'")).firstMatch
        try await bringUp(monster)
        monster.press(forDuration: 1)
        press(app.buttons["Add to collection"])
        try await picture("02e-læg-i-samling")
        press(app.buttons["Winter"])
        try await Task.sleep(for: .seconds(3))
        XCTAssertNotEqual(winter.label, was, "The book was put in the collection")
    }

    /// iOS changes its Home Screen from year to year, so this only takes pictures and stops where it can't go on.
    @MainActor private func addWidget() async throws {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        let icon = home.icons["Orihon"].firstMatch
        guard icon.waitForExistence(timeout: 5), icon.isHittable else { return try await picture("18a-ingen-ikon") }
        icon.press(forDuration: 1.5)
        try await Task.sleep(for: .seconds(1))
        try await picture("18a-ikon")
        for (name, step) in [("Edit Home Screen", "18b-redigér"), ("Edit", "18c-menu"), ("Add Widget", "18d-vælg")] {
            let button = home.buttons[name].firstMatch
            guard button.waitForExistence(timeout: 5) else { return try await picture("\(step)-ikke-der") }
            button.tap()
            try await Task.sleep(for: .seconds(2))
            try await picture(step)
        }
        let search = home.searchFields.firstMatch
        guard search.waitForExistence(timeout: 5) else { return }
        search.tap()
        search.typeText("Orihon")
        try await Task.sleep(for: .seconds(2))
        try await picture("18e-søgt")
        let found = home.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Orihon' AND elementType IN {9, 48, 75}")).allElementsBoundByIndex.last { $0.isHittable }
        guard let found else { return }
        found.tap()
        try await Task.sleep(for: .seconds(4))
        try await picture("18f-widget")
        let add = home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        guard add.exists else { return }
        add.tap()
        try await Task.sleep(for: .seconds(5))
        try await picture("18g-hjemmeskærm")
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
    /// iOS tells of the buttons in a bar that is hidden too.
    @MainActor private func isShown(_ found: XCUIElement) -> Bool { found.firstMatch.exists && found.firstMatch.isHittable }

    /// Rolls the shelf until a cover is well above the bar at the bottom. It may also have been rolled past.
    @MainActor private func bringUp(_ cover: XCUIElement) async throws {
        // An iPhone Duo has its bar on the side, and the last row can't be rolled any higher than this.
        func isHere() -> Bool { isShown(cover) && cover.firstMatch.frame.maxY < app.frame.height - (canFold ? 12 : 100) }
        for step in 0..<14 where !isHere() {
            if step < 6 { app.swipeUp(velocity: .slow) } else { app.swipeDown() }
            try await Task.sleep(for: .seconds(1))
        }
    }

    @MainActor private func pressBook(_ cover: XCUIElement) async throws {
        _ = cover.waitForExistence(timeout: 3)
        try await bringUp(cover)
        press(cover)
    }

    /// The book being read is at the top of the shelf.
    @MainActor private func goOn() async throws {
        let resume = app.buttons["Continue"].firstMatch
        _ = resume.waitForExistence(timeout: 5)
        // Rolled almost away it still counts as shown, but a press at the edge of the screen is the phone's own and only rolls the shelf up.
        for _ in 0..<6 where !(isShown(resume) && resume.frame.minY > 20) {
            app.swipeDown()
            try await Task.sleep(for: .seconds(1))
        }
        press(resume)
    }

    /// A press on the page brings the controls. While a slow simulator still lays out the book, the page doesn't hear it.
    @MainActor private func controls(_ one: String) async throws {
        for _ in 0..<4 where !isShown(app.buttons[one]) {
            tap(0.5)
            for _ in 0..<8 where !isShown(app.buttons[one]) { try await Task.sleep(for: .milliseconds(500)) }
        }
    }

    @MainActor private func press(_ found: XCUIElement) {
        let element = found.firstMatch
        guard element.waitForExistence(timeout: 5) else { return XCTFail("Not there: \(element)") }
        // A button in a bar that is still coming in can't be pressed yet.
        for _ in 0..<10 where !element.isHittable { usleep(300_000) }
        element.tap()
    }

    /// The contents begin at the chapter one is in, and on a small sheet the first one is further up.
    /// Behind the search field it counts as something to press, but the field is what gets the press.
    @MainActor private func bringOut(_ chapter: XCUIElement) async throws {
        try await Task.sleep(for: .seconds(1))
        let field = app.searchFields.firstMatch
        for _ in 0..<5 where !isShown(chapter) || field.exists && chapter.frame.midY < field.frame.maxY {
            // From low on the list: a pull that begins on the field takes the whole sheet away.
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 90)), withVelocity: .slow, thenHoldForDuration: 0.2)
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// Closed, an iPhone Duo has the back button at the right side and not in a bar at the top.
    @MainActor private func goBack() {
        for button in [app.navigationBars.buttons["BackButton"], app.buttons["BackButton"], app.buttons["Tilbage"], app.buttons["Back"]] where button.firstMatch.exists {
            return button.firstMatch.tap()
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
    }

    /// Swipes from card to card until the look is there.
    @MainActor private func choose(_ name: String, forward: Bool = true) async throws {
        let look = app.staticTexts["look"].firstMatch
        for _ in 0..<9 where look.label != name {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: forward ? -160 : 160, dy: 0)), withVelocity: .default, thenHoldForDuration: 0.1)
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(look.label, name)
    }

    /// Pulls the sheet with the settings up or down by its heading.
    @MainActor private func lift(_ heading: XCUIElement, _ distance: Double) {
        let from = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .fast, thenHoldForDuration: 0)
    }

    @MainActor private func flip(_ name: String) {
        let toggle = app.switches[name].firstMatch
        for _ in 0..<3 where !toggle.exists || !toggle.isHittable { app.collectionViews.firstMatch.swipeUp() }
        guard toggle.exists else { return XCTFail("Not there: \(name)") }
        let was = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertNotEqual(toggle.value as? String, was, "\(name) is changed")
    }

    /// Presses the page itself: near its right side is forward, in the middle is the controls.
    @MainActor private func tap(_ x: Double) {
        // In the middle it keeps clear of the underlined words, which open their note.
        let place = CGVector(dx: x, dy: x == 0.5 ? 0.72 : 0.45), web = app.webViews.firstMatch
        // On the open iPhone Duo the test believes the app stands up, and its presses reach nothing. The page knows better.
        (canFold && app.frame.width > 600 && web.exists ? web : app).coordinate(withNormalizedOffset: place).tap()
    }

    /// One page back or forward, until the page with or without the bookmark is there.
    @MainActor private func turnTo(_ value: String, _ ribbon: XCUIElement) async throws {
        tap(value == "0" ? 0.92 : 0.08)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(ribbon.value as? String, value)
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
        let places = [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")]
        // It comes in its own time, and then lies on top of everything.
        for _ in 0..<8 {
            for place in places {
                let no = place.buttons.matching(NSPredicate(format: "label IN {'Not Now', 'Ikke nu'}")).firstMatch
                if no.waitForExistence(timeout: 1) {
                    no.tap()
                    _ = no.waitForNonExistence(timeout: 5)
                    return
                }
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
