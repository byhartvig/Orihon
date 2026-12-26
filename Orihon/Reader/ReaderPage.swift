import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import UniformTypeIdentifiers
import WebKit

/// Where the text may be on the screen. Matches `frame` in reader.js.
struct PageFrame: Encodable, Equatable {
    var top: Double
    var bottom: Double
    var left: Double
    var right: Double
    var columns: Int
    /// Between two columns, in percent of the width.
    var gap: Double
}

struct Chapter: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    var target: String
    var items: [Chapter]
}

/// The web view that lays out a book, and what it says about where the reader is.
/// Everything comes from the app itself: the pages in the `web` folder and the book's file.
@Observable
final class ReaderPage: NSObject {
    struct Position: Decodable, Equatable {
        var location: String
        var fraction: Double
        var chapter: String
        var chapterId: String
        /// The first words on the page.
        var text: String
        var page: Int
        var pages: Int
        /// For an ordinary reader. `ReadingClock` knows this one.
        var minutesInChapter: Double
        var minutesInBook: Double
        var atEnd: Bool
        var byLayout: Bool
        /// Only notes, thanks and the like are left.
        var isPastStory: Bool? = nil
    }

    /// The last words before the place, and who was there.
    struct Recall: Decodable, Equatable { var last: String?; var names: [String]? }

    /// Where the words searched for are. It fills up while the search goes through the book.
    struct Found: Equatable {
        struct Place: Identifiable, Equatable {
            let id: Int
            let target: String
            let text: AttributedString

            init(id: Int, target: String, before: String, match: String, after: String) {
                var strong = AttributedString(match)
                strong.swiftUI.font = .book(16).bold()
                (self.id, self.target, text) = (id, target, AttributedString(before) + strong + AttributedString(after))
            }
        }
        struct Chapter: Identifiable, Equatable { let id: Int; let label: String; var places: [Place] }
        var words = ""
        var chapters: [Chapter] = []
        var isDone = false
    }

    /// What a small number in the text stands for.
    struct Footnote: Decodable, Identifiable { var text: [String]; var target: String; var id: String { target } }

    /// Paragraphs that wait for their translation.
    struct Untranslated: Decodable, Sendable { var id: Int; var texts: [String] }

    private(set) var found = Found()
    private(set) var position: Position?
    private(set) var contents: [Chapter] = []
    /// The bookmarks on the pages one can see now.
    private(set) var marked: [String] = []
    private(set) var isOpen = false
    /// The book decides its own pages, so size and typeface can't be changed.
    private(set) var isFixed = false
    private(set) var problem: String?
    /// The page that is being turned like paper.
    private(set) var leaf: Leaf?
    /// What the book itself says it is in.
    private(set) var language = ""
    /// The place one had come to, while the last scene before it is read again.
    private(set) var resumes: Position?
    /// The last scene is behind, or passed over.
    func isBack() { resumes = nil }
    /// It is only told once.
    func isTold() { recall = nil }
    private(set) var recall: Recall?

    @ObservationIgnored var onMove: (Position) -> Void = { _ in }
    @ObservationIgnored var onMiddle: () -> Void = {}
    @ObservationIgnored var onTurn: () -> Void = {}
    @ObservationIgnored var onJump: () -> Void = {}
    /// Turned past the last page.
    @ObservationIgnored var onEnd: () -> Void = {}
    @ObservationIgnored var onUnderline: (Underline) -> Void = { _ in }
    /// The place of the line that was pressed, and whether it is in the left half of the screen.
    @ObservationIgnored var onLine: (String, Bool) -> Void = { _, _ in }
    /// A passage that only had its words was found: what it was known by, its place, the chapter, and how far into the book.
    @ObservationIgnored var onSettle: (String, String, String, Double) -> Void = { _, _, _, _ in }
    @ObservationIgnored var onLink: (URL) -> Void = { _ in }
    /// A picture in the book, as a file.
    @ObservationIgnored var onPicture: (URL) -> Void = { _ in }
    /// The guide went on to the next line or sentence on the same page.
    @ObservationIgnored var onStep: () -> Void = {}
    @ObservationIgnored var onNote: (Footnote) -> Void = { _ in }
    /// A chapter to read aloud, and the sentence to begin with. No sentences when there are no more chapters.
    @ObservationIgnored var onScript: ([ReadAloud.Sentence], Int, Int) -> Void = { _, _, _ in }

    /// What it calls holds on to it. Without this a book that is closed would stay in the memory.
    func letGo() {
        (onMove, onMiddle, onTurn, onJump, onEnd, onStep) = ({ _ in }, {}, {}, {}, {}, {})
        onSettle = { _, _, _, _ in }
        (onUnderline, onLine, onLink, onPicture, onNote, onScript) = ({ _ in }, { _, _ in }, { _ in }, { _ in }, { _ in }, { _, _, _ in })
    }

    /// Made when it is first shown: SwiftUI may make a `ReaderPage` and throw it away each time the shelf is drawn.
    @ObservationIgnored private(set) lazy var webView = makeWebView()
    @ObservationIgnored private let book: URL
    @ObservationIgnored private var frame: PageFrame?
    @ObservationIgnored private var look: [String: Any] = [:]
    @ObservationIgnored private var start: Place?
    @ObservationIgnored private var bookmarks: [String] = []
    @ObservationIgnored private var lines: [String] = []
    @ObservationIgnored private var lent: [String] = []
    @ObservationIgnored private var isLongAgo = false
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var translating: AsyncStream<Untranslated>.Continuation?

    /// Only looked at: nothing can be underlined in it.
    @ObservationIgnored private let isPeek: Bool

    init(book: URL, isPeek: Bool = false) {
        (self.book, self.isPeek) = (book, isPeek)
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(ReaderFiles(book: book), forURLScheme: ReaderFiles.scheme)
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(Messages(page: self), name: "reader")
        let webView = PageWebView(frame: .zero, configuration: configuration)
        webView.onRelease = { [weak self] in if let self, isOpen, !isPeek { run("reader.underline()") } }
        webView.onKey = { [weak self] key in
            guard let self, isOpen else { return }
            if key == .controls { onMiddle() } else { turn(key.rawValue) }
        }
        let dimmer = Dimmer()
        // Text that is rolled is also moved by two fingers, and so is a page that is seen closer.
        dimmer.isAway = { [weak self, weak webView] in self?.look["turning"] as? String == PageLook.Turning.scroll.rawValue || (webView?.scrollView.zoomScale ?? 1) > 1.01 }
        webView.addGestureRecognizer(dimmer)
        let drag = LeafDrag()
        drag.isOn = { [weak self] in self.map { $0.isOpen && $0.isPaper } ?? false }
        drag.onHold = { [weak self] way in
            self?.onTurn()
            self?.turnLeaf(way, Grip())
        }
        drag.onMove = { [weak self] in self?.moveLeaf(to: $0) }
        drag.onRelease = { [weak self] in self?.releaseLeaf(goes: $0) }
        webView.addGestureRecognizer(drag)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsLinkPreview = false
        #if DEBUG
        webView.isInspectable = true
        #endif
        return webView
    }

    // MARK: What the app asks for

    /// `isLongAgo`: the book is opened where the last scene before the place begins, so one remembers what was going on.
    func open(at place: Place?, isLongAgo: Bool = false, bookmarks: [String], lines: [String], frame: PageFrame, look: PageLook, scheme: ColorScheme) {
        guard start == nil else { return }
        self.isLongAgo = isLongAgo
        start = place ?? Place(place: nil, fraction: 0, isFinished: false, updatedAt: 0)
        self.frame = frame
        self.bookmarks = bookmarks
        self.lines = lines
        self.look = look.values(scheme)
        webView.load(URLRequest(url: ReaderFiles.start))
    }

    func setFrame(_ frame: PageFrame) {
        guard self.frame != frame else { return }
        Testing.note("frame \(frame)")
        self.frame = frame
        if isReady { run("reader.frame(value)", Self.values(of: frame)) }
    }

    func setLook(_ look: PageLook, _ scheme: ColorScheme) {
        Testing.note("look \(scheme)")
        self.look = look.values(scheme)
        if isOpen { run("reader.look(value)", self.look) }
    }

    /// The words on the page now, by paragraph.
    func sample() async -> [String] {
        await withCheckedContinuation { answer in
            webView.callAsyncJavaScript("return reader.sample()", arguments: [:], in: nil, in: .page) { result in
                answer.resume(returning: (try? result.get()) as? [String] ?? [])
            }
        }
    }

    /// `marked` is what will be on this page, so the ribbon needn't wait for the answer.
    func setBookmarks(_ bookmarks: [String], marked: [String]) {
        self.bookmarks = bookmarks
        self.marked = marked
        if isOpen { run("reader.mark(value)", bookmarks) }
    }

    func setLines(_ lines: [String]) {
        Testing.note("setLines \(lines)")
        self.lines = lines
        if isOpen { run("reader.setLines(value)", lines) }
    }

    /// Passages somebody else has underlined.
    func setLent(_ lines: [String]) {
        lent = lines
        if isOpen { run("reader.setLent(value)", lines) }
    }

    /// Looks for passages that only have their words.
    func settle(_ lines: [Underline]) { if isOpen, !lines.isEmpty { run("reader.settle(value)", lines.map(Self.values)) } }
    private static func values(of line: Underline) -> [String: Any] { ["id": line.id, "place": line.place, "text": line.text, "at": line.counted] }

    func wake() {
        Testing.note("wake, open: \(isOpen)")
        if isOpen { run("reader.wake()") }
    }

    /// The pages turn by themselves, at this pace. Nil stops it.
    func goOn(at pace: Double?) { if isOpen { run("reader.handsFree(value)", pace ?? 0) } }
    /// `left`, `right`, `next` or `previous`.
    func turn(_ way: String) { run("reader.turn(value)", way) }
    func go(to target: String) { run("reader.go(value)", target) }
    func seek(_ fraction: Double) { run("reader.seek(value)", fraction) }

    /// Asks for the text from this page on. It comes to `onScript`.
    func readAloud() { run("reader.readAloud()") }
    /// A translation under each paragraph, or none. The paragraphs come to `untranslated`, one page or so at a time.
    func translate(into language: Locale.Language?) { if isOpen { run("reader.translate(value)", language?.minimalIdentifier ?? "") } }
    func untranslated() -> AsyncStream<Untranslated> {
        translating?.finish()
        let (all, continuation) = AsyncStream.makeStream(of: Untranslated.self)
        translating = continuation
        return all
    }
    func translated(_ id: Int, _ texts: [String]) { run("reader.translated(value)", ["id": id, "texts": texts] as [String: Any]) }

    /// Goes along with what is read aloud. Nil when it is over.
    func follow(_ spot: ReadAloud.Spot?) {
        guard isOpen else { return }
        if let spot { run("reader.aloud(value[0], value[1])", [spot.section, spot.index]) } else { run("reader.aloud()") }
    }

    /// A comic has no words.
    var canBeSearched: Bool { isOpen && book.pathExtension != "cbz" }

    /// Nothing stops the search that goes on.
    func find(_ words: String) {
        guard isOpen, found.words != words else { return }
        found = Found(words: words)
        run("reader.find(value)", words)
    }

    /// Everything that is written in the book. Nil when it couldn't be read.
    func texts() async -> [BookText]? {
        guard canBeSearched else { return nil }
        let text: String? = await withCheckedContinuation { answer in
            webView.callAsyncJavaScript("return JSON.stringify(await reader.texts())", arguments: [:], in: nil, in: .page) { result in answer.resume(returning: (try? result.get()) as? String) }
        }
        return text.flatMap { try? JSONDecoder().decode([BookText].self, from: Data($0.utf8)) }
    }

    /// A name earlier in the book.
    struct Met: Identifiable {
        var label: String
        var text: AttributedString
        var target: String
        var id: String { target }
    }

    /// Where a name was met before the line it is underlined in: the first time and the last. Nothing for a passage or an ordinary word.
    func met(before line: Underline) async -> [Met] {
        guard line.isWord, line.isPlaced else { return [] }
        return await met(line.text, before: line.place)
    }

    func met(_ name: String, before place: String) async -> [Met] {
        guard canBeSearched else { return [] }
        let places: [[String: String]] = await withCheckedContinuation { answer in
            webView.callAsyncJavaScript("return await reader.metBefore(value)", arguments: ["value": ["name": name, "place": place]], in: nil, in: .page) { result in
                answer.resume(returning: (try? result.get()) as? [[String: String]] ?? [])
            }
        }
        return places.map { place in
            var match = AttributedString(place["match"] ?? "")
            match.swiftUI.font = .book(16).bold()
            return Met(label: place["label"] ?? "", text: AttributedString(place["before"] ?? "") + match + AttributedString(place["after"] ?? ""), target: place["target"] ?? "")
        }
    }

    /// Goes to a place that was found, and marks the words for a moment.
    func show(_ target: String) { run("reader.show(value)", target) }

    /// Comes back when the page is there.
    func arrive(at target: String) async {
        await withCheckedContinuation { done in
            webView.callAsyncJavaScript("await reader.show(value)", arguments: ["value": target], in: nil, in: .page) { _ in done.resume() }
        }
    }

    /// The same with words that were searched for in all the books. Comes back when their page is there.
    func show(_ found: FoundBook.Place) async {
        let words: [String: Any] = ["section": found.section, "before": found.before, "match": found.match, "after": found.after]
        await withCheckedContinuation { done in
            webView.callAsyncJavaScript("await reader.showWords(value)", arguments: ["value": words], in: nil, in: .page) { _ in done.resume() }
        }
    }

    /// The same with a passage that is underlined. False when it isn't in this book.
    func show(_ line: Underline) async -> Bool {
        await withCheckedContinuation { answer in
            webView.callAsyncJavaScript("return await reader.showLine(value)", arguments: ["value": Self.values(of: line)], in: nil, in: .page) { answer.resume(returning: (try? $0.get()) as? Bool ?? false) }
        }
    }

    private func run(_ script: String, _ value: Any = 0) {
        webView.callAsyncJavaScript(script, arguments: ["value": value], in: nil, in: .page) { [weak self] result in
            // Without this a book that can't be opened would only go on loading.
            if let self, !isOpen, isReady, case .failure(let error) = result { problem = error.localizedDescription }
        }
    }

    private static func values(of frame: PageFrame) -> [String: Any] {
        ["top": frame.top, "bottom": frame.bottom, "left": frame.left, "right": frame.right, "columns": frame.columns, "gap": frame.gap]
    }

    // MARK: Pages that turn like paper

    private var isPaper: Bool { !isFixed && look["turning"] as? String == PageLook.Turning.leaf.rawValue }

    /// The finger that holds the leaf: how far over it has come, and whether it went on when it was let go.
    private struct Grip { var at = 0.0, goes: Bool? }
    @ObservationIgnored private var grip: Grip?

    /// `way` is the side of the page that is turned.
    private func turnLeaf(_ way: String, _ grip: Grip? = nil) {
        // Turned again before the last leaf has come down, they go as fast as one presses.
        guard leaf == nil, !UIAccessibility.isReduceMotionEnabled, !UIAccessibility.isVoiceOverRunning else {
            (leaf, self.grip) = (nil, nil)
            return run("reader.leaf(value)", way)
        }
        self.grip = grip
        Task {
            guard let old = try? await webView.takeSnapshot(configuration: nil) else { return run("reader.leaf(value)", way) }
            let mine = Leaf(old: old, toLeft: way == "right")
            leaf = mine
            guard await turnUnderLeaf(way), let new = try? await webView.takeSnapshot(configuration: nil) else {
                if leaf === mine { leaf = nil }
                return
            }
            guard leaf === mine else { return }
            mine.new = new
            if let grip = self.grip, grip.goes == nil { withAnimation(.smooth(duration: 0.15)) { mine.progress = grip.at } } else { finish(mine, goes: self.grip?.goes ?? true) }
        }
    }

    private func turnUnderLeaf(_ way: String) async -> Bool {
        await withCheckedContinuation { answer in
            webView.callAsyncJavaScript("return await reader.leaf(value)", arguments: ["value": way], in: nil, in: .page) { answer.resume(returning: (try? $0.get()) as? Bool ?? false) }
        }
    }

    private func moveLeaf(to place: Double) {
        guard grip != nil else { return }
        grip?.at = place
        if leaf?.new != nil { leaf?.progress = place }
    }

    private func releaseLeaf(goes: Bool) {
        guard grip != nil else { return }
        grip?.goes = goes
        if let leaf, leaf.new != nil { finish(leaf, goes: goes) }
    }

    private func finish(_ mine: Leaf, goes: Bool) {
        grip = nil
        withAnimation(.smooth(duration: Testing.leaf ?? 0.6)) { mine.progress = goes ? 1 : 0 } completion: {
            guard self.leaf === mine else { return }
            guard !goes else { return self.leaf = nil }
            // Let go of too early, it falls back to the page one was on.
            Task {
                _ = await self.turnUnderLeaf(mine.toLeft ? "left" : "right")
                if self.leaf === mine { self.leaf = nil }
            }
        }
    }

    // MARK: What the page says

    fileprivate func received(_ body: Any) {
        guard let body = body as? [String: Any], let type = body["type"] as? String else { return }
        func value<T: Decodable>(_ type: T.Type) -> T? {
            // A number that isn't one, such as infinity, would stop the app here rather than fail.
            guard JSONSerialization.isValidJSONObject(body) else { return nil }
            return (try? JSONSerialization.data(withJSONObject: body)).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        switch type {
        case "ready":
            guard let start, let frame else { return }
            isReady = true
            problem = nil
            run("reader.open(value)", ["format": book.pathExtension, "frame": Self.values(of: frame), "look": look, "location": start.place ?? "", "fraction": start.fraction, "bookmarks": bookmarks, "lines": lines, "isLongAgo": isLongAgo, "voiceOver": UIAccessibility.isVoiceOverRunning])
            isLongAgo = false
        // Told while the book is still hidden, at the place it was left at.
        case "resumes": (recall, resumes) = (value(Recall.self), position)
        case "opened":
            struct Opened: Decodable { var contents: [Chapter]; var fixed: Bool; var language: String }
            guard let opened = value(Opened.self) else { return }
            contents = opened.contents
            isFixed = opened.fixed
            language = opened.language
            // Its pages can be brought closer with two fingers, and then be moved about.
            webView.scrollView.isScrollEnabled = isFixed
            webView.scrollView.bounces = false
            isOpen = true
            if !lent.isEmpty { setLent(lent) }
        case "moved":
            guard let position = value(Position.self) else { return }
            self.position = position
            if isOpen { onMove(position) }
        case "marked":
            let places = body["places"] as? [String] ?? []
            if marked != places { marked = places }
        case "underlined":
            struct Drawn: Decodable { var place, text, before, after, chapter: String; var fraction: Double }
            guard let drawn = value(Drawn.self) else { return }
            lines.append(drawn.place)
            onUnderline(Underline(place: drawn.place, text: drawn.text, before: drawn.before, after: drawn.after, chapter: drawn.chapter, fraction: drawn.fraction, madeAt: Date.now.timeIntervalSince1970 * 1000))
        case "settled":
            struct Settled: Decodable { var id, place, label: String; var fraction: Double }
            if let found = value(Settled.self) { onSettle(found.id, found.place, found.label, found.fraction) }
        case "line":
            if let place = body["place"] as? String { onLine(place, body["onLeft"] as? Bool ?? true) }
        case "found":
            struct Batch: Decodable {
                struct Place: Decodable { var label, before, match, after, target: String }
                var words: String
                var places: [Place]
                var done: Bool
            }
            // An older search may still have something to say.
            guard let batch = value(Batch.self), batch.words == found.words else { return }
            var all = found
            for place in batch.places {
                if all.chapters.last?.label != place.label { all.chapters.append(.init(id: all.chapters.count, label: place.label, places: [])) }
                let last = all.chapters.count - 1
                all.chapters[last].places.append(.init(id: last * 1000 + all.chapters[last].places.count, target: place.target, before: place.before, match: place.match, after: place.after))
            }
            all.isDone = batch.done
            found = all
        case "middle":
            Testing.note("pressed in the middle")
            onMiddle()
        case "closer":
            let x = webView.bounds.width > 0 ? (webView as! PageWebView).finger.x / webView.bounds.width : 0.5
            Testing.note("pressed at \(x) of a page seen closer")
            if x < 0.25 { turn("left") } else if x > 0.75 { turn("right") } else { onMiddle() }
        case "turned":
            Testing.note("turned")
            if webView.scrollView.zoomScale > 1 { webView.scrollView.setZoomScale(1, animated: false) }
            onTurn()
        case "leaf": if let way = body["way"] as? String { turnLeaf(way) }
        case "stepped": onStep()
        case "ended": onEnd()
        case "jumped": onJump()
        case "note": if let note = value(Footnote.self) { onNote(note) }
        case "script":
            struct Script: Decodable { var section, from: Int; var sentences: [ReadAloud.Sentence] }
            if let script = value(Script.self) { onScript(script.sentences, script.section, script.from) }
        case "untranslated": if let words = value(Untranslated.self) { translating?.yield(words) }
        case "picture":
            guard let data = (body["data"] as? String).flatMap({ Data(base64Encoded: $0) }), let kind = (body["kind"] as? String).flatMap({ UTType(mimeType: $0) }), kind.conforms(to: .image) else { return }
            // The name is the book's own. Without the dots in front it can't lead out of the folder.
            let name = String((body["name"] as? String ?? "").replacing(/[\/:\p{Cc}]/, with: "-").drop { $0 == "." || $0 == " " }.prefix(80)), folder = URL.temporaryDirectory.appending(path: "Picture")
            // Only the one that is looked at is kept.
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: name.isEmpty ? String(localized: "Picture") : name).appendingPathExtension(for: kind)
            if (try? data.write(to: file)) != nil { onPicture(file) }
        case "link":
            if let url = (body["href"] as? String).flatMap(URL.init), ["http", "https"].contains(url.scheme?.lowercased()) { onLink(url) }
        case "error":
            problem = body["message"] as? String ?? "?"
        default: break
        }
    }
}

extension ReaderPage: WKNavigationDelegate {
    /// Nothing but the reader itself and the book's own pages may be shown.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url
        if action.targetFrame?.isMainFrame == true { return url == ReaderFiles.start ? .allow : .cancel }
        return action.targetFrame != nil && ["blob", "about"].contains(url?.scheme) ? .allow : .cancel
    }

    /// iOS may close the page's process while the app is in the background.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Testing.note("the page's process was closed")
        if let position { start = Place(place: position.location, fraction: position.fraction, isFinished: false, updatedAt: 0) }
        isReady = false
        isOpen = false
        webView.load(URLRequest(url: ReaderFiles.start))
    }
}

/// Stands between the web view and its page, which would otherwise keep each other alive.
private final class Messages: NSObject, WKScriptMessageHandler {
    weak var page: ReaderPage?
    init(page: ReaderPage) { self.page = page }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // A book's own pages are in frames below the reader's, and have no say.
        guard message.frameInfo.isMainFrame else { return }
        page?.received(message.body)
    }
}

/// Answers the web view's requests with files from the app, and with the book.
final class ReaderFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "orihon"
    static let start = URL(string: "\(scheme)://app/web/index.html")!

    /// A book is a stranger's web page. It is shown from blob: addresses, which inherit this, so `script-src` must never
    /// allow more than 'self': that is what stops scripts in books. Nothing can be fetched from the internet either.
    private static let policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline' blob:; img-src 'self' blob: data:; font-src 'self' blob: data:; media-src blob:; frame-src blob:; connect-src 'self' blob:; form-action 'none'; base-uri 'none'"
    private static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "ttf": "font/ttf", "otf": "font/otf"]

    private let book: URL
    init(book: URL) { self.book = book }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = file(for: url.path()), let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = ["Content-Type": Self.types[file.pathExtension] ?? "application/octet-stream", "Content-Length": "\(data.count)", "Content-Security-Policy": Self.policy, "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private func file(for path: String) -> URL? {
        guard !path.contains("..") else { return nil }
        if path == "/book" { return book }
        if path.hasPrefix("/fonts/own/") { return OwnTypeface.file(String(path.dropFirst(11))) }
        if path.hasPrefix("/fonts/") { return Bundle.main.url(forResource: String(path.dropFirst(7)), withExtension: nil) }
        return path.hasPrefix("/web/") ? Bundle.main.bundleURL.appending(path: path) : nil
    }
}

/// Holding a word and drawing over the text draws a line under it as soon as the finger is lifted. There is no menu in between.
private final class PageWebView: WKWebView {
    var onRelease: () -> Void = {}
    var onKey: (PageKey) -> Void = { _ in }
    /// Where a finger was last lifted.
    var finger: CGPoint { release?.last ?? .zero }
    private var release: Release?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        let release = Release { [weak self] in self?.onRelease() }
        self.release = release
        addGestureRecognizer(release)
    }
    required init?(coder: NSCoder) { nil }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { action == #selector(pressed) }

    override var keyCommands: [UIKeyCommand]? { PageKey.commands(#selector(pressed)) }
    @objc private func pressed(_ command: UIKeyCommand) { if let key = PageKey(command) { onKey(key) } }

    /// VoiceOver's way to turn the page is three fingers.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .left: onKey(.right)
        case .right: onKey(.left)
        case .next, .up: onKey(.next)
        case .previous, .down: onKey(.previous)
        @unknown default: return false
        }
        return true
    }
}

/// Tells when a finger that has chosen words is lifted. It only watches, and never takes a touch from the page.
final class Release: UIGestureRecognizer {
    private let action: () -> Void
    private var start: TimeInterval = 0
    private(set) var last = CGPoint.zero

    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init(target: nil, action: nil)
        (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded) = (false, false, false)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { start = event.timestamp }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { last = touch.location(in: view) }
        state = .failed
        // A word is only chosen after a while. The page hears about it a moment later.
        guard event.timestamp - start > 0.3 else { return }
        Task { [action] in
            try? await Task.sleep(for: .milliseconds(60))
            action()
        }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
}

struct ReaderWebView: UIViewRepresentable {
    let page: ReaderPage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
