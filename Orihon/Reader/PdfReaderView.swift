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
    @AppStorage("pdf-trim") private var isTrimmed = false
    @AppStorage("held") private var isHeld = false
    @State private var hasSide = false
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
    /// What is searched for, and where it is.
    @State private var words = ""
    @State private var found = ReaderPage.Found()
    /// The page one was on before looking something up, and how many may be turned before that is forgotten.
    @State private var origin: Int?
    @State private var turnsLeft = 0
    @AppStorage("hasRead") private var hasRead = false
    @Environment(\.undoManager) private var undo
    @State private var isAtEnd = false
    /// The underlined passage that is looked at.
    @State private var opened: Underline?

    /// Opens the next book in the same window.
    private let goOn: (Book) -> Void

    init(book: Book, goOn: @escaping (Book) -> Void) {
        (self.book, self.goOn) = (book, goOn)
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
        .sheet(item: $opened) { line in NoteSheet(book: book, line: line) { remove([line.id]) }.modifier(LikePhone(system: system)) }
        .sheet(isPresented: $isAtEnd) {
            EndView(book: book, next: library.next(after: book)) { next in
                Task {
                    guard await library.fetch(next) else { return }
                    isAtEnd = false
                    goOn(next)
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
            paper.onTap = { way in if way != 0, !showsControls { paper.turn(way) } else { withAnimation(.smooth(duration: 0.3)) { showsControls.toggle() } } }
            paper.onUnderline = { line in
                library.add(line, in: book)
                paper.draw(lines)
            }
            paper.onLine = { place in opened = lines.first { $0.id == place } }
            let place = library.place(in: book)
            paper.print(on: print)
            paper.open(Library.file(of: book), at: place?.place.flatMap(Int.init), or: place?.fraction ?? 0)
            paper.draw(lines)
            if paper.count > 0 { library.setPages(paper.count, in: book) }
            if let old = library.left.removeValue(forKey: book.id)?.place.flatMap(Int.init) { (origin, turnsLeft) = (old, 5) }
            if !hasRead { (hasRead, showsControls) = (true, true) }
        }
        .onChange(of: isAtEnd) { if isAtEnd { clock.stop() } else { clock.go() } }
        .onChange(of: choice) { paper.print(on: print) }
        // One that was removed may have been brought back.
        .onChange(of: lines.map(\.id)) { paper.draw(lines) }
        .onChange(of: system) { paper.print(on: print) }
        .task { await library.tellText(of: book) { await PdfText.parts(of: Library.file(of: book)) } }
        .task(id: isTrimmed) { await paper.trim(isTrimmed, book) }
        .task(id: left > 0) {
            while left > 0 {
                try? await Task.sleep(for: .seconds((Testing.sitting ?? 600) / 30))
                if Task.isCancelled { return }
                if phase == .active { left = left < 0.05 ? 0 : left - 1.0 / 30 }
            }
        }
        .onChange(of: paper.page) { old, page in
            guard old > 0, page > 0 else { return }
            clock.turned(to: fraction, pages: paper.count)
            if fraction > 0.85 { library.fetchNext(after: book) }
            if abs(page - old) > 2 { hasJumped = true } else {
                if !paper.isAtEnd { hasJumped = false }
                turnsLeft -= 1
                if turnsLeft < 0 { origin = nil }
            }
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
            paper.letGo()
            clock.keep = { _ in }
        }
    }

    private func pages(_ space: Space) -> some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color(hex: print.background).ignoresSafeArea()
                PdfPages(paper: paper).ignoresSafeArea(edges: showsControls ? [] : .bottom)
                if paper.count > 0 { GeometryReader { _ in ribbon(space) }.ignoresSafeArea() }
                if paper.isMissing { ContentUnavailableView("The book couldn’t be opened", systemImage: "doc") }
                if paper.count > 0 { GeometryReader { _ in below(space) }.ignoresSafeArea() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close the book", systemImage: "xmark") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Paper", systemImage: "circle.lefthalf.filled") {
                        Picker("Paper", selection: $choice) { ForEach(Paper.allCases, id: \.self) { Text($0.name) } }
                        Toggle("Trim margins", isOn: $isTrimmed)
                        if !hasSide { Toggle("Lock rotation", isOn: $isHeld) }
                    }
                    Button("Contents", systemImage: "list.bullet") { showsContents = true }
                }
            }
            .toolbarVisibility(showsControls || paper.isMissing ? .visible : .hidden, for: .navigationBar)
            .toolbarColorScheme(print.isDark ? .dark : .light, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: space.isSpread, initial: true) { paper.isSpread = space.isSpread }
        .onChange(of: space.hasSide, initial: true) { hasSide = space.hasSide }
        .modifier(Held(isHeld: isHeld && !hasSide))
    }

    /// The last of the pages that lie open is read too.
    private var fraction: Double { paper.count == 0 ? 0 : Double(paper.shown.last ?? 1) / Double(paper.count) }
    private var print: Paper.Print { choice.print(system) }
    private var bookmarks: [Bookmark] { library.bookmarks(in: book) }
    private var lines: [Underline] { library.lines(in: book) }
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

    /// The ring, where it is in other books, and the way back.
    @ViewBuilder private func below(_ space: Space) -> some View {
        let inCorner = space.hasSide && !space.isSpread, full = space.size
        let x = inCorner ? full.width - 48 : space.bookFold == nil ? full.width / 2 : full.width * 0.75, y = full.height - (inCorner ? 48 : max(space.safe.bottom, 16) + 34)
        if showsControls { ring(inCorner ? .bottomTrailing : .center).position(x: x, y: y).transition(.scale(scale: 0.6, anchor: UnitPoint(x: x / full.width, y: y / full.height)).combined(with: .opacity)) }
        if let origin {
            Button("Back to page \(origin)") {
                self.origin = nil
                hasJumped = true
                paper.go(to: origin)
            }
            .font(.app(14, .subheadline)).fontWeight(.medium).monospacedDigit().lineLimit(1).buttonStyle(.glass)
            .position(x: inCorner ? (full.width - space.safe.trailing) / 2 : x, y: showsControls && !inCorner ? y - 64 : full.height - max(space.safe.bottom, 12) - 18)
        }
    }

    private func remember() {
        if origin == nil || turnsLeft < 5 { origin = paper.page }
        turnsLeft = 5
        hasJumped = true
    }

    private func ring(_ anchor: UnitPoint) -> some View {
        let shown = sliding.map { min(paper.count, max(1, Int(($0 * Double(paper.count)).rounded()))) } ?? paper.page
        return Dial(fraction: sliding ?? fraction, page: shown, pages: paper.count, anchor: anchor) { withAnimation { showsControls = false } } turn: { sliding = $0 } release: {
            // VoiceOver turns and lets go at once, before `shown` is worked out again.
            guard let to = sliding else { return }
            remember()
            paper.go(to: Int((to * Double(paper.count)).rounded()))
            sliding = nil
        }
    }

    private var contents: some View {
        let wanted = words.trimmingCharacters(in: .whitespacesAndNewlines), isSearching = wanted.count > 1
        return NavigationStack {
            Group {
                if isSearching { FoundList(found: found, wanted: wanted) { target in
                    guard let place = PdfPlace(target) else { return }
                    showsContents = false
                    remember()
                    paper.show(place)
                } } else if showsMarks || paper.contents.isEmpty { MarkList(bookmarks: bookmarks, lines: lines, choose: { open(PdfPlace($0)?.page ?? 1) }, remove: remove) } else { headings }
            }
                .toolbar {
                    if !paper.contents.isEmpty, !isSearching {
                        ToolbarItem(placement: .principal) {
                            Picker("Show", selection: $showsMarks) {
                                Text("Chapters").tag(false)
                                Text("Notes").tag(true)
                            }
                            .pickerStyle(.segmented).frame(width: 240)
                        }
                    }
                }
                .toolbar { if showsMarks || paper.contents.isEmpty, !lines.isEmpty, !isSearching { ToolbarItem(placement: .topBarTrailing) { ShareLink(item: notesText(of: book, lines), subject: Text(book.title)) } } }
                .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
                .modifier(SearchField(words: $words, isShown: true))
                .task(id: wanted) {
                    guard isSearching, found.words != wanted else { return }
                    // Not at every letter.
                    try? await Task.sleep(for: .milliseconds(300))
                    if Task.isCancelled { return }
                    let hits = await PdfText.places(of: wanted, in: Library.file(of: book))
                    if !Task.isCancelled { found = ReaderPage.Found(wanted, hits) }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private func remove(_ ids: [String]) {
        library.removeBookmarks(ids, in: book)
        library.removeLines(ids, in: book, undo: undo)
        if let opened, ids.contains(opened.id) { self.opened = nil }
        paper.draw(lines)
    }

    private func open(_ page: Int) {
        showsContents = false
        remember()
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
        library.save(Place(place: place, fraction: fraction, isFinished: isFinished, updatedAt: Date.now.timeIntervalSince1970 * 1000, again: isFinished ? nil : old?.again), in: book)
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
        return Bookmark(location: "\(page)", fraction: Double(page) / Double(max(1, count)), chapter: String(localized: "Page \(page)"), text: String(words.prefix(140)))
    }
    /// Pressed at the left side, -1, at the right, 1, or in the middle, 0.
    @ObservationIgnored var onTap: (Int) -> Void = { _ in }
    /// Words were chosen, and now have a line under them.
    @ObservationIgnored var onUnderline: (Underline) -> Void = { _ in }
    /// A line was tapped.
    @ObservationIgnored var onLine: (String) -> Void = { _ in }
    /// Whether the finger on the page, or the last there was, has chosen words. Searching also chooses some.
    @ObservationIgnored var hasChosen = false
    /// Turned past the last page.
    @ObservationIgnored var onEnd: () -> Void = {}

    /// What it calls holds on to it. Without this a pdf that is closed would stay in the memory.
    func letGo() { (onTap, onUnderline, onLine, onEnd) = ({ _ in }, { _ in }, { _ in }, {}) }

    /// The last heading at or before this page.
    var chapter: Int? { contents.last { $0.page <= page }?.id }

    func open(_ file: URL, at place: Int?, or fraction: Double) {
        guard count == 0 else { return }
        guard let document = PDFDocument(url: file), document.pageCount > 0 else { return isMissing = true }
        document.delegate = sheets
        view.pageShadowsEnabled = false
        view.isFindInteractionEnabled = true
        view.onKey = { [weak self] key in
            guard let self else { return }
            switch key {
            case .controls: onTap(0)
            case .right, .next: turn(1)
            case .left, .previous: turn(-1)
            }
        }
        arrange()
        view.document = document
        view.autoScales = true
        paint()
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

    /// Around the pages it is the same paper. PDFKit has its own grey there, which it takes back when it shows two pages.
    private func paint() { view.backgroundColor = UIColor(hex: PdfSheet.paper.withLock { $0.color }) }

    /// The whole of each page, while less of it is shown.
    @ObservationIgnored private var wholes: [CGRect] = []

    /// Leaves out the empty margins, or shows them again.
    func trim(_ isTrimmed: Bool, _ book: Book) async {
        guard isTrimmed != !wholes.isEmpty else { return }
        let parts = isTrimmed ? await PdfMargins.parts(of: Library.file(of: book), as: book.id) : wholes
        guard !Task.isCancelled, let parts, let document = view.document, parts.count == document.pageCount else { return }
        let pages = (0..<parts.count).map { document.page(at: $0) }
        wholes = isTrimmed ? pages.map { $0?.bounds(for: .cropBox) ?? .zero } : []
        for (page, part) in zip(pages, parts) { page?.setBounds(part, for: .cropBox) }
        layOut()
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
        paint()
        go(to: page)
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            paint()
            go(to: page)
            isLaidOut = true
        }
    }

    /// Goes to words the server found, and marks them for a moment.
    func show(_ words: FoundBook.Place) {
        guard let sheet = view.document?.page(at: words.section) else { return }
        page = open(at: words.section + 1).first ?? 1
        go(to: page)
        if let letters = PdfText.letters(of: words, in: sheet.string ?? "") { mark(letters, on: sheet) }
    }

    /// The same with a place whose letters are known.
    func show(_ place: PdfPlace) {
        guard let sheet = view.document?.page(at: place.page - 1) else { return }
        page = open(at: place.page).first ?? 1
        go(to: page)
        if let letters = place.letters { mark(letters, on: sheet) }
    }

    private func mark(_ letters: NSRange, on sheet: PDFPage) {
        guard let found = sheet.selection(for: letters) else { return }
        found.color = UIColor.systemGray.withAlphaComponent(0.4)
        Task {
            // Laying the pages out takes the mark away.
            try? await Task.sleep(for: .milliseconds(500))
            view.highlightedSelections = [found]
            try? await Task.sleep(for: .seconds(3))
            view.highlightedSelections = nil
        }
    }

    // MARK: Lines under the words

    func underline() {
        guard hasChosen, let selection = view.currentSelection, let sheet = selection.pages.first as? PdfSheet, let text = sheet.string as NSString? else { return }
        view.clearSelection()
        let ranges = (0..<selection.numberOfTextRanges(on: sheet)).map { selection.range(at: $0, on: sheet) }.filter { $0.length > 0 && NSMaxRange($0) <= text.length }
        guard let first = ranges.first else { return }
        var chosen = ranges.reduce(first, NSUnionRange)
        let isBlank = { (at: Int) in Unicode.Scalar(text.character(at: at)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
        while chosen.length > 0, isBlank(chosen.location) { chosen = NSRange(location: chosen.location + 1, length: chosen.length - 1) }
        while chosen.length > 0, isBlank(NSMaxRange(chosen) - 1) { chosen.length -= 1 }
        guard chosen.length > 0, let document = view.document else { return }
        let number = document.index(for: sheet) + 1, end = NSMaxRange(chosen), before = max(0, chosen.location - 400)
        onUnderline(Underline(
            place: PdfPlace(page: number, letters: chosen).text, text: Self.oneLine(text.substring(with: chosen)),
            before: Self.oneLine(text.substring(with: NSRange(location: before, length: chosen.location - before))), after: Self.oneLine(text.substring(with: NSRange(location: end, length: min(400, text.length - end)))),
            chapter: contents.last { $0.page <= number }?.label ?? String(localized: "Page \(number)"), fraction: (Double(number - 1) + Double(chosen.location) / Double(text.length)) / Double(max(1, count)), madeAt: Date.now.timeIntervalSince1970 * 1000
        ))
    }

    /// A word divided at the end of a line is whole again.
    nonisolated static func oneLine(_ text: String) -> String {
        text.replacing(/(\p{L})[-\u{2010}\u{AD}]\s*\n\s*(\p{Ll})/) { $0.1 + $0.2 }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `lines` are all there should be now.
    func draw(_ lines: [Underline]) {
        guard let document = view.document else { return }
        // Another pdf may have lain in the same place before.
        if !hasDrawn, let first = document.page(at: 0) as? PdfSheet {
            hasDrawn = true
            let own = first.key.document
            PdfSheet.lines.withLock { all in all = all.filter { $0.key.document != own } }
        }
        let places = Dictionary(grouping: lines.compactMap { PdfPlace($0.place) }.filter { $0.letters != nil }, by: \.page)
        for number in Set(places.keys).union(drawn) {
            guard let sheet = document.page(at: number - 1) as? PdfSheet else { continue }
            // Found before the lock is taken, since the page may be drawn at the same time.
            let found = (places[number] ?? []).map { place in (place: place.text, rows: Self.rows(place, on: sheet)) }
            PdfSheet.lines.withLock { $0[sheet.key] = found }
            // PDFKit keeps what it has drawn, and draws again where something is laid on the page or taken away. This can't be seen itself.
            for old in covers.removeValue(forKey: number) ?? [] { sheet.removeAnnotation(old) }
            covers[number] = found.flatMap(\.rows).map { row in
                let cover = PDFAnnotation(bounds: row.insetBy(dx: -2, dy: -3), forType: .highlight, withProperties: nil)
                cover.color = .clear
                sheet.addAnnotation(cover)
                return cover
            }
            view.annotationsChanged(on: sheet)
        }
        drawn = Set(places.keys)
    }
    @ObservationIgnored private var hasDrawn = false
    @ObservationIgnored private var drawn: Set<Int> = []
    @ObservationIgnored private var covers: [Int: [PDFAnnotation]] = [:]

    private static func rows(_ place: PdfPlace, on sheet: PDFPage) -> [CGRect] {
        guard let letters = place.letters, let words = sheet.selection(for: letters) else { return [] }
        return words.selectionsByLine().map { $0.bounds(for: sheet) }.filter { $0.width > 0.5 && $0.height > 0.5 }
    }

    /// The line under a finger.
    func line(at point: CGPoint) -> String? {
        guard let sheet = view.page(for: point, nearest: false) as? PdfSheet else { return nil }
        let at = view.convert(point, to: sheet)
        return PdfSheet.lines.withLock { lines in lines[sheet.key]?.first { $0.rows.contains { $0.insetBy(dx: -4, dy: -4).contains(at) } }?.place }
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

/// A page counted from 1, and perhaps letters on it: "12" or "12:340-395".
nonisolated struct PdfPlace {
    var page: Int
    var letters: NSRange?

    var text: String { letters.map { "\(page):\($0.location)-\(NSMaxRange($0))" } ?? "\(page)" }

    init(page: Int, letters: NSRange? = nil) { (self.page, self.letters) = (page, letters) }
    init?(_ text: String) {
        guard let found = text.wholeMatch(of: /(\d+)(?::(\d+)-(\d+))?/), let page = Int(found.1) else { return nil }
        self.page = page
        if let from = found.2.flatMap({ Int($0) }), let to = found.3.flatMap({ Int($0) }), to > from { letters = NSRange(location: from, length: to - from) }
    }
}

/// Says that the pages are to be drawn by `PdfSheet`.
private nonisolated final class PdfSheets: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { PdfSheet.self }
}

/// A page whose white is the paper it is read on. In the dark, black and white change places. PDFKit draws away from the main thread.
private nonisolated final class PdfSheet: PDFPage {
    static let paper = Mutex<(color: UInt32, isDark: Bool)>((0xFFFFFF, false))
    /// What is underlined: its place, and where its rows are on the page. PDFKit draws copies of the pages, which it makes without giving
    /// what is kept in them a value, so nothing can be kept in the page itself.
    static let lines = Mutex<[Key: [(place: String, rows: [CGRect])]]>([:])
    struct Key: Hashable { let document: ObjectIdentifier?, page: Int }
    var key: Key { Key(document: pageRef?.document.map { ObjectIdentifier($0) }, page: pageRef?.pageNumber ?? 0) }

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let (color, isDark) = Self.paper.withLock { $0 }
        defer { underline(for: box, in: context, isDark) }
        let area = context.boundingBoxOfClipPath, white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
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
        cover(CGColor(srgbRed: CGFloat(color >> 16 & 0xFF) / 255, green: CGFloat(color >> 8 & 0xFF) / 255, blue: CGFloat(color & 0xFF) / 255, alpha: 1), isDark ? .screen : .multiply)
    }

    /// The same line as in other books: just under the words, and in the colour of the ribbon.
    private func underline(for box: PDFDisplayBox, in context: CGContext, _ isDark: Bool) {
        let key = key, rows = Self.lines.withLock { $0[key]?.flatMap(\.rows) ?? [] }
        guard !rows.isEmpty else { return }
        context.saveGState()
        // From the paper's own measures to those of the box that is shown, also when the page is turned.
        transform(context, for: box)
        context.setFillColor(isDark ? CGColor(srgbRed: 0.898, green: 0.098, blue: 0.114, alpha: 1) : CGColor(srgbRed: 0.847, green: 0.031, blue: 0.047, alpha: 1))
        for row in rows {
            let thick = max(0.9, row.height * 0.065)
            context.addPath(CGPath(roundedRect: CGRect(x: row.minX, y: row.minY + row.height * 0.12 - thick, width: row.width, height: thick), cornerWidth: min(thick, row.width) / 2, cornerHeight: thick / 2, transform: nil))
        }
        context.fillPath()
        context.restoreGState()
    }
}

final class PdfPageView: PDFView {
    var onKey: (PageKey) -> Void = { _ in }
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? { (super.keyCommands ?? []) + PageKey.commands(#selector(pressed)) }
    @objc private func pressed(_ command: UIKeyCommand) { if let key = PageKey(command) { onKey(key) } }
    /// Words that are chosen are underlined, without a menu in between.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { action == #selector(pressed) }
}

struct PdfPages: UIViewRepresentable {
    let paper: PdfPaper

    func makeUIView(context: Context) -> PDFView {
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        paper.view.addGestureRecognizer(Release { [weak paper] in paper?.underline() })
        let dimmer = Dimmer()
        dimmer.isAway = { [weak paper] in paper.map { $0.view.scaleFactor > $0.view.scaleFactorForSizeToFit * 1.05 } ?? true }
        paper.view.addGestureRecognizer(dimmer)
        tap.delegate = context.coordinator
        paper.view.addGestureRecognizer(tap)
        for way in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped))
            swipe.direction = way
            swipe.delegate = context.coordinator
            paper.view.addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.turned), name: .PDFViewPageChanged, object: paper.view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.chosen), name: .PDFViewSelectionChanged, object: paper.view)
        return paper.view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(paper: paper) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let paper: PdfPaper
        /// Asked before the finger moves, since the last page may come with it.
        private var wasAtEnd = false
        init(paper: PdfPaper) { self.paper = paper }
        @objc func tapped(_ tap: UITapGestureRecognizer) {
            let view = paper.view, at = tap.location(in: view)
            if let line = paper.line(at: at) { return paper.onLine(line) }
            // PDFKit goes to where a link leads by itself.
            if let sheet = view.page(for: at, nearest: false), sheet.annotation(at: view.convert(at, to: sheet))?.type == "Link" { return }
            // Enlarged, the sides are no longer the sides of the page.
            let isWhole = view.scaleFactor <= view.scaleFactorForSizeToFit * 1.05
            paper.onTap(!isWhole ? 0 : at.x < view.bounds.width * 0.25 ? -1 : at.x > view.bounds.width * 0.75 ? 1 : 0)
        }
        @objc func chosen() { if paper.view.currentSelection != nil { paper.hasChosen = true } }
        @objc func turned() { paper.turned() }
        /// Enlarged, a finger moves the page instead.
        @objc func swiped(_ swipe: UISwipeGestureRecognizer) {
            guard !paper.hasChosen, paper.view.scaleFactor <= paper.view.scaleFactorForSizeToFit * 1.05 else { return }
            let isForward = swipe.direction == .left
            // Apple's page view turns by itself, but it can't go past the last page.
            if isForward && paper.isAtEnd ? wasAtEnd : paper.isSpread { paper.turn(isForward ? 1 : -1) }
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.phase == .began { (wasAtEnd, paper.hasChosen) = (paper.isAtEnd, false) }
            return true
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
