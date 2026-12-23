import PDFKit
import SwiftUI
import Synchronization

/// A pdf, shown by Apple's own PDFKit. Its words can't be set anew, but it can be read on other paper, and two pages at a time
/// where there is room.
struct PdfReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var system
    /// Chosen by itself, since pictures in a pdf also change colour in the dark.
    @AppStorage("pdf-paper") private var choice = Paper.auto
    let book: Book
    @State private var paper = PdfPaper()
    @State private var clock: ReadingClock
    @State private var showsControls = false
    @State private var showsContents = false
    @State private var sliding: Double?
    /// The end only counts when it was read to, not when it was jumped to.
    @State private var hasJumped = false
    @State private var saving: Task<Void, Never>?
    /// How much is left of the ten minutes with the book, from 1 to 0.
    @State private var left = 0.0
    @State private var showsMarks = false
    @State private var isAtEnd = false

    init(book: Book) {
        self.book = book
        _clock = State(initialValue: ReadingClock(book: book.id))
    }

    var body: some View {
        GeometryReader { proxy in pages(Space(proxy)) }
        .tint(Color(hex: print.text)).foregroundStyle(Color(hex: print.text))
        .environment(\.colorScheme, print.isDark ? .dark : .light)
        .defersSystemGestures(on: .top)
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .sheet(isPresented: $showsContents) { contents.modifier(LikePhone(system: system)) }
        .sheet(isPresented: $isAtEnd) {
            EndView(book: book, next: library.next(after: book)) { next in
                Task {
                    guard await library.fetch(next) else { return }
                    isAtEnd = false
                    library.wanted = next.id
                }
            } close: {
                isAtEnd = false
                dismiss()
            }
            .modifier(LikePhone(system: system))
        }
        .onAppear {
            clock.keep = { library.keep($0) }
            clock.go()
            paper.onEnd = {
                guard !hasJumped, !showsContents else { return }
                save()
                if library.place(in: book)?.isFinished != true { library.setFinished(true, book) }
                isAtEnd = true
            }
            paper.onTap = { withAnimation(.smooth(duration: 0.3)) { showsControls.toggle() } }
            let place = library.place(in: book)
            paper.print(on: print)
            paper.open(Library.file(of: book), at: place?.place.flatMap(Int.init), or: place?.fraction ?? 0)
            if paper.count > 0 { library.setPages(paper.count, in: book) }
        }
        .onChange(of: choice) { paper.print(on: print) }
        .onChange(of: system) { paper.print(on: print) }
        .task(id: left > 0) {
            while left > 0 {
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { return }
                if phase == .active { left = max(0, left - 4 / (Testing.sitting ?? 600)) }
            }
        }
        .onChange(of: paper.page) { old, page in
            guard old > 0, page > 0 else { return }
            clock.turned(to: fraction, pages: paper.count)
            if abs(page - old) > 2 { hasJumped = true } else if !paper.isAtEnd { hasJumped = false }
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { save() }
            }
        }
        .onChange(of: phase) {
            if phase == .active { clock.go() } else {
                save()
                clock.stop()
            }
        }
        .onDisappear {
            save()
            clock.stop()
        }
    }

    private func pages(_ space: Space) -> some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color(hex: print.background).ignoresSafeArea()
                PdfPages(paper: paper).ignoresSafeArea(edges: showsControls ? [] : .bottom)
                if paper.count > 0 { GeometryReader { _ in ribbon(space) }.ignoresSafeArea() }
                if paper.isMissing { ContentUnavailableView("The book couldn’t be opened", systemImage: "doc") }
                if showsControls, paper.count > 0 { ring.padding(16).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close the book", systemImage: "xmark") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Paper", systemImage: "circle.lefthalf.filled") {
                        Picker("Paper", selection: $choice) { ForEach(Paper.allCases, id: \.self) { Text($0.name) } }
                    }
                    if !paper.contents.isEmpty || !bookmarks.isEmpty { Button("Contents", systemImage: "list.bullet") { showsContents = true } }
                    Button("Search the book", systemImage: "magnifyingglass") { paper.view.findInteraction.presentFindNavigator(showingReplace: false) }
                }
            }
            .toolbarVisibility(showsControls || paper.isMissing ? .visible : .hidden, for: .navigationBar)
            .toolbarColorScheme(print.isDark ? .dark : .light, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: space.isSpread, initial: true) { paper.isSpread = space.isSpread }
    }

    /// The last of the pages that lie open is read too.
    private var fraction: Double { paper.count == 0 ? 0 : Double(paper.shown.last ?? 1) / Double(paper.count) }
    private var print: Paper.Print { choice.print(system) }
    private var bookmarks: [Bookmark] { library.bookmarks(in: book) }
    private var marked: [String] { paper.shown.map(String.init).filter { number in bookmarks.contains { $0.id == number } } }

    /// Between two pages as in a printed book, and otherwise at the right.
    private func ribbon(_ space: Space) -> some View {
        BookmarkRibbon(
            isMarked: !marked.isEmpty, isAway: showsControls, tip: max(30, space.safe.top - 8), long: space.safe.top + 80, deep: min(space.safe.top + 190, 290), left: left, width: 14, fraction: fraction,
            change: { isMarked in
                if isMarked { library.add(paper.bookmark, in: book) } else { library.removeBookmarks(marked, in: book) }
            }, sit: { left = $0 ? 1 : 0 }
        )
        .position(x: space.isSpread ? space.size.width / 2 : space.size.width - space.safe.trailing - 24, y: BookmarkRibbon.size.height / 2)
        .frame(width: space.size.width, height: space.size.height)
    }

    private var ring: some View {
        let shown = sliding.map { min(paper.count, max(1, Int(($0 * Double(paper.count)).rounded()))) } ?? paper.page
        return Dial(fraction: sliding ?? fraction, page: shown, pages: paper.count, anchor: .bottomTrailing) { withAnimation { showsControls = false } } turn: { sliding = $0 } release: {
            // VoiceOver turns and lets go at once, before `shown` is worked out again.
            guard let to = sliding else { return }
            hasJumped = true
            paper.go(to: Int((to * Double(paper.count)).rounded()))
            sliding = nil
        }
    }

    private var contents: some View {
        NavigationStack {
            Group { if showsMarks || paper.contents.isEmpty { marks } else { headings } }
                .toolbar {
                    if !bookmarks.isEmpty, !paper.contents.isEmpty {
                        ToolbarItem(placement: .principal) {
                            Picker("Show", selection: $showsMarks) {
                                Text("Chapters").tag(false)
                                Text("Notes").tag(true)
                            }
                            .pickerStyle(.segmented).frame(width: 240)
                        }
                    }
                }
                .onChange(of: bookmarks.isEmpty) { if bookmarks.isEmpty { showsMarks = false } }
                .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private var marks: some View {
        List {
            ForEach(bookmarks) { mark in
                Button { open(Int(mark.id) ?? 1) } label: {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            if !mark.text.isEmpty { Text(mark.text).font(.book(17)).lineSpacing(3).lineLimit(2) }
                            Text("Page \(mark.id)").font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Ribbon(height: 32)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.vertical, 9).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .onDelete { library.removeBookmarks($0.map { bookmarks[$0].id }, in: book) }
        }
        .listStyle(.plain).onPaper()
    }

    private func open(_ page: Int) {
        showsContents = false
        hasJumped = true
        paper.go(to: page)
    }

    private var headings: some View {
        List(paper.contents) { line in
            Button { open(line.page) } label: {
                HStack {
                    Text(line.label).font(.book(16)).fontWeight(line.id == paper.chapter ? .bold : .regular)
                    Spacer(minLength: 12)
                    Text(verbatim: "\(line.page)").font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
                }
                .padding(.leading, CGFloat(min(line.depth, 3)) * 18).contentShape(.rect)
            }
            .buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(Color.clear)
            .accessibilityAddTraits(line.id == paper.chapter ? .isSelected : [])
        }
        .listStyle(.plain).onPaper()
    }

    private func save() {
        saving?.cancel()
        // As a number, counted from 1, as Bogreol's web page and Audiobookshelf do.
        let place = "\(paper.page)", old = library.place(in: book)
        guard paper.page > 0, old?.place != place else { return }
        let isFinished = old?.isFinished == true || paper.isAtEnd && !hasJumped
        library.save(Place(place: place, fraction: fraction, isFinished: isFinished, updatedAt: Date.now.timeIntervalSince1970 * 1000), in: book)
    }
}

/// The pdf that is open, and the page one is on.
@Observable
final class PdfPaper {
    struct Line: Identifiable { let id: Int; let label: String; let page: Int; let depth: Int }
    @ObservationIgnored let view = PdfPageView()
    /// Counted from 1. 0 until it is open.
    private(set) var page = 0
    private(set) var count = 0
    private(set) var contents: [Line] = []
    private(set) var isMissing = false
    @ObservationIgnored private var isLaidOut = false
    @ObservationIgnored private let sheets = PdfSheets()
    /// Two pages lie open at a time.
    var isSpread = false { didSet { if isSpread != oldValue { layOut() } } }

    /// The pages that lie open. The first is by itself, as the cover is.
    var shown: [Int] { open(at: page) }
    var isAtEnd: Bool { count > 0 && shown.contains(count) }
    private func open(at page: Int) -> [Int] {
        guard isSpread, page > 1 else { return page > 0 ? [page] : [] }
        let first = page - page % 2
        return first < count ? [first, first + 1] : [first]
    }

    /// This page, and how it begins.
    var bookmark: Bookmark {
        let words = view.document?.page(at: page - 1)?.string?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        return Bookmark(location: "\(page)", fraction: Double(page) / Double(max(1, count)), chapter: "", text: String(words.prefix(140)))
    }
    @ObservationIgnored var onTap: () -> Void = {}
    /// Turned past the last page.
    @ObservationIgnored var onEnd: () -> Void = {}

    /// The last heading at or before this page.
    var chapter: Int? { contents.last { $0.page <= page }?.id }

    func open(_ file: URL, at place: Int?, or fraction: Double) {
        guard count == 0 else { return }
        guard let document = PDFDocument(url: file), document.pageCount > 0 else { return isMissing = true }
        document.delegate = sheets
        view.pageShadowsEnabled = false
        view.backgroundColor = .clear
        view.isFindInteractionEnabled = true
        view.onKey = { [weak self] key in
            guard let self else { return }
            switch key {
            case .controls: onTap()
            case .right, .next: turn(1)
            case .left, .previous: turn(-1)
            }
        }
        arrange()
        view.document = document
        view.autoScales = true
        count = document.pageCount
        contents = lines(document.outlineRoot, 0, document).enumerated().map { Line(id: $0, label: $1.0, page: $1.1, depth: $1.2) }
        go(to: place ?? Int((fraction * Double(count)).rounded()))
        page = max(1, min(count, place ?? Int((fraction * Double(count)).rounded())))
        // Before PDFKit has laid the pages out it may begin at the first of them, and that must not count as turning back to it.
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            go(to: page)
            try? await Task.sleep(for: .milliseconds(200))
            isLaidOut = true
            view.becomeFirstResponder()
            turned()
        }
    }

    /// One page is turned by Apple's own page view. That one shows no more than one at a time, so an open book is turned by us.
    private func arrange() {
        view.usePageViewController(!isSpread)
        view.displayMode = isSpread ? .twoUp : .singlePage
        view.displayDirection = .horizontal
        view.displaysAsBook = isSpread
    }

    /// The document is put in again, or PDFKit would keep the pages it has already drawn.
    private func layOut() {
        guard let document = view.document else { return }
        let page = page
        isLaidOut = false
        view.document = nil
        arrange()
        view.document = document
        view.autoScales = true
        go(to: page)
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            go(to: page)
            isLaidOut = true
        }
    }

    func print(on paper: Paper.Print) {
        PdfSheet.paper.withLock { $0 = (paper.background, paper.isDark) }
        layOut()
    }

    func turn(_ way: Int) {
        if way > 0, isAtEnd { return onEnd() }
        let next = way > 0 ? (shown.last ?? 0) + 1 : (shown.first ?? 2) - 1
        guard (1...max(1, count)).contains(next) else { return }
        if isSpread, !UIAccessibility.isReduceMotionEnabled {
            let slide = CATransition()
            (slide.type, slide.subtype, slide.duration) = (.push, way > 0 ? .fromRight : .fromLeft, 0.3)
            slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.layer.add(slide, forKey: "turn")
        }
        go(to: next)
    }

    private func lines(_ outline: PDFOutline?, _ depth: Int, _ document: PDFDocument) -> [(String, Int, Int)] {
        guard let outline else { return [] }
        return (0..<outline.numberOfChildren).flatMap { index -> [(String, Int, Int)] in
            guard let child = outline.child(at: index) else { return [] }
            let below = lines(child, depth + 1, document)
            guard let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page else { return below }
            return [(label, document.index(for: page) + 1, depth)] + below
        }
    }

    func go(to page: Int) {
        if let page = view.document?.page(at: max(1, min(count, page)) - 1) { view.go(to: page) }
    }

    func turned() {
        guard isLaidOut, let document = view.document, let shown = view.currentPage else { return }
        let now = open(at: document.index(for: shown) + 1).first ?? 1
        if now != page { page = now }
    }
}

/// Says that the pages are to be drawn by `PdfSheet`.
private nonisolated final class PdfSheets: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { PdfSheet.self }
}

/// A page whose white is the paper it is read on. In the dark, black and white change places. PDFKit draws away from the main thread.
private nonisolated final class PdfSheet: PDFPage {
    static let paper = Mutex<(color: UInt32, isDark: Bool)>((0xFFFFFF, false))

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let (color, isDark) = Self.paper.withLock { $0 }
        let area = context.boundingBoxOfClipPath, white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        guard color != 0xFFFFFF, !area.isInfinite, !area.isNull else { return super.draw(with: box, to: context) }
        func cover(_ color: CGColor, _ mode: CGBlendMode) {
            context.saveGState()
            context.setBlendMode(mode)
            context.setFillColor(color)
            context.fill(area)
            context.restoreGState()
        }
        cover(white, .normal)
        context.saveGState()
        super.draw(with: box, to: context)
        context.restoreGState()
        if isDark { cover(white, .difference) }
        cover(CGColor(red: CGFloat(color >> 16 & 0xFF) / 255, green: CGFloat(color >> 8 & 0xFF) / 255, blue: CGFloat(color & 0xFF) / 255, alpha: 1), isDark ? .screen : .multiply)
    }
}

final class PdfPageView: PDFView {
    var onKey: (PageKey) -> Void = { _ in }
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? { (super.keyCommands ?? []) + PageKey.commands(#selector(pressed)) }
    @objc private func pressed(_ command: UIKeyCommand) { if let key = PageKey(command) { onKey(key) } }
}

private struct PdfPages: UIViewRepresentable {
    let paper: PdfPaper

    func makeUIView(context: Context) -> PDFView {
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        paper.view.addGestureRecognizer(tap)
        for way in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped))
            swipe.direction = way
            swipe.delegate = context.coordinator
            paper.view.addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.turned), name: .PDFViewPageChanged, object: paper.view)
        return paper.view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(paper: paper) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let paper: PdfPaper
        /// Asked before the finger moves, since the last page may come with it.
        private var wasAtEnd = false
        init(paper: PdfPaper) { self.paper = paper }
        @objc func tapped() { paper.onTap() }
        @objc func turned() { paper.turned() }
        /// Enlarged, a finger moves the page instead.
        @objc func swiped(_ swipe: UISwipeGestureRecognizer) {
            guard paper.view.scaleFactor <= paper.view.scaleFactorForSizeToFit * 1.05 else { return }
            let isForward = swipe.direction == .left
            // Apple's page view turns by itself, but it can't go past the last page.
            if isForward && paper.isAtEnd ? wasAtEnd : paper.isSpread { paper.turn(isForward ? 1 : -1) }
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.phase == .began { wasAtEnd = paper.isAtEnd }
            return true
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
