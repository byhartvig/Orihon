import SwiftUI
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
        var minutesInChapter: Int
        var minutesInBook: Int
        var atEnd: Bool
        var byLayout: Bool
    }

    private(set) var position: Position?
    private(set) var contents: [Chapter] = []
    /// The bookmarks on the pages one can see now.
    private(set) var marked: [String] = []
    private(set) var isOpen = false
    /// The book decides its own pages, so size and typeface can't be changed.
    private(set) var isFixed = false
    private(set) var problem: String?

    @ObservationIgnored var onMove: (Position) -> Void = { _ in }
    @ObservationIgnored var onMiddle: () -> Void = {}
    @ObservationIgnored var onTurn: () -> Void = {}
    @ObservationIgnored var onJump: () -> Void = {}
    @ObservationIgnored var onLink: (URL) -> Void = { _ in }

    /// Made when it is first shown: SwiftUI may make a `ReaderPage` and throw it away each time the shelf is drawn.
    @ObservationIgnored private(set) lazy var webView = makeWebView()
    @ObservationIgnored private let book: URL
    @ObservationIgnored private var frame: PageFrame?
    @ObservationIgnored private var look: [String: Any] = [:]
    @ObservationIgnored private var start: Place?
    @ObservationIgnored private var bookmarks: [String] = []
    @ObservationIgnored private var isReady = false

    init(book: URL) {
        self.book = book
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(ReaderFiles(book: book), forURLScheme: ReaderFiles.scheme)
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(Messages(page: self), name: "reader")
        let webView = WKWebView(frame: .zero, configuration: configuration)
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

    func open(at place: Place?, bookmarks: [String], frame: PageFrame, look: PageLook, scheme: ColorScheme) {
        guard start == nil else { return }
        start = place ?? Place(place: nil, fraction: 0, isFinished: false, updatedAt: 0)
        self.frame = frame
        self.bookmarks = bookmarks
        self.look = look.values(scheme)
        webView.load(URLRequest(url: ReaderFiles.start))
    }

    func setFrame(_ frame: PageFrame) {
        guard self.frame != frame else { return }
        self.frame = frame
        if isReady { run("reader.frame(value)", Self.values(of: frame)) }
    }

    func setLook(_ look: PageLook, _ scheme: ColorScheme) {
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

    func wake() {
        if isOpen { webView.callAsyncJavaScript("reader.wake()", arguments: [:], in: nil, in: .page) }
    }

    func turn(_ way: String) { run("reader.turn(value)", way) }
    func go(to target: String) { run("reader.go(value)", target) }
    func seek(_ fraction: Double) { run("reader.seek(value)", fraction) }

    private func run(_ script: String, _ value: Any) {
        webView.callAsyncJavaScript(script, arguments: ["value": value], in: nil, in: .page) { [weak self] result in
            // Without this a book that can't be opened would only go on loading.
            if let self, !isOpen, isReady, case .failure(let error) = result { problem = error.localizedDescription }
        }
    }

    private static func values(of frame: PageFrame) -> [String: Any] {
        ["top": frame.top, "bottom": frame.bottom, "left": frame.left, "right": frame.right, "columns": frame.columns, "gap": frame.gap]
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
            run("reader.open(value)", ["frame": Self.values(of: frame), "look": look, "location": start.place ?? "", "fraction": start.fraction, "bookmarks": bookmarks])
        case "opened":
            struct Opened: Decodable { var contents: [Chapter]; var fixed: Bool }
            guard let opened = value(Opened.self) else { return }
            contents = opened.contents
            isFixed = opened.fixed
            isOpen = true
        case "moved":
            guard let position = value(Position.self) else { return }
            self.position = position
            if isOpen { onMove(position) }
        case "marked":
            let places = body["places"] as? [String] ?? []
            if marked != places { marked = places }
        case "middle": onMiddle()
        case "turned": onTurn()
        case "jumped": onJump()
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
    private static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "ttf": "font/ttf", "epub": "application/epub+zip"]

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
        if path == "/book.epub" { return book }
        if path.hasPrefix("/fonts/") { return Bundle.main.url(forResource: String(path.dropFirst(7)), withExtension: nil) }
        return path.hasPrefix("/web/") ? Bundle.main.bundleURL.appending(path: path) : nil
    }
}

struct ReaderWebView: UIViewRepresentable {
    let page: ReaderPage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
