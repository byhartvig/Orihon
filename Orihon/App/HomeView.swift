import SwiftUI

/// A page on top of the shelf. It is also what the cover or folder it grows out of is known by.
nonisolated enum Step: Hashable, Sendable {
    /// From a collection or a topic, or from the shelf itself.
    case book(Book.ID, from: String?)
    case folder(Folder.ID)
    case topic(Topic)

    var book: Book.ID? { if case .book(let id, _) = self { id } else { nil } }
}

extension EnvironmentValues {
    /// Whether this is the right page of an open iPhone Duo. Only there can another window be opened.
    @Entry var isBeside = false
}

/// The parts of the app, side by side in Apple's own bar, with the book that is read on top of them all.
struct HomeView: View {
    private enum Part { case books, reading, notes, search }
    @Environment(Library.self) private var library
    /// The book this window was opened for.
    var first: Book.ID?
    @State private var part = Part.books
    @State private var hasBegun = false
    /// A widget, Siri or another app has said what to open.
    @State private var isAsked = false
    @State private var window = UUID()
    @State private var reading: Book?
    /// The same, kept by iOS, which may close the app while it is away.
    @SceneStorage("reading") private var kept: Book.ID?
    /// It couldn't be fetched, and there is no button to say so at.
    @State private var isAbsent = false
    /// The line pressed in a widget.
    private struct Noted: Identifiable { let book: Book; let line: Underline; var id: String { line.id } }
    @State private var noted: Noted?
    @Environment(\.undoManager) private var undo

    var body: some View {
        TabView(selection: $part) {
            Tab("Books", systemImage: "books.vertical", value: Part.books) { Shelves(isSearching: false) { read($0) } }
            if hasReading { Tab("Reading", systemImage: "calendar", value: Part.reading) { ReadingView { read($0, tells: true) } } }
            Tab("Notes", systemImage: "text.quote", value: Part.notes) { NotesView { read($0, tells: true) } }
            Tab(value: Part.search, role: .search) { Shelves(isSearching: true) { read($0) } }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: hasReading) { if !hasReading, part == .reading { part = .books } }
        .fullScreenCover(item: $reading) { book in if book.isPdf { PdfReaderView(book: book) { show(nil, of: $0) } } else { ReaderView(book: book) { show(nil, of: $0) } } }
        .sheet(item: $noted) { noted in
            NoteSheet(book: noted.book, line: noted.line, read: { read($0, tells: true) }) {
                self.noted = nil
                library.removeLines([noted.line.id], in: noted.book, undo: undo)
            }
        }
        .modifier(Told())
        .modifier(MayFind())
        .modifier(Invitation(isReading: reading != nil))
        .alert("The book couldn’t be fetched", isPresented: $isAbsent) { Button("OK") {} } message: { if library.isOffline { Text("The server can’t be reached") } }
        .onChange(of: reading?.id) { (library.windows[window], kept) = (reading?.id, reading?.id) }
        .onDisappear { library.windows[window] = nil }
        .onOpenURL(perform: open)
        .task {
            guard !hasBegun else { return }
            hasBegun = true
            if let book = library.book(first) { return read(book) }
            // As it was left, unless it is long ago, it is open beside, or something else was asked for.
            guard Testing.reopens, let book = library.book(kept), let place = library.place(in: book), place.updatedAt > (Date.now.timeIntervalSince1970 - 86400) * 1000,
                  library.wanted == nil, !library.windows.values.contains(book.id), book.isHere || library.onPhone.contains(book.id), await library.fetch(book) else { return }
            if reading == nil, noted == nil, !isAsked { reading = book }
        }
        .task(id: library.books.isEmpty) { if let text = Testing.clippings, !library.books.isEmpty { library.keep(Clipping.read(text)) } }
        .task(id: library.books.isEmpty) { if let lent = Testing.lent, !library.books.isEmpty { library.borrow(lent) } }
        .onChange(of: library.wanted, initial: true) {
            // The window that has the book already is the one.
            guard let book = library.book(library.wanted), reading?.id == book.id || !library.windows.values.contains(book.id) else { return }
            library.wanted = nil
            if reading?.id != book.id { show(nil, of: book) }
        }
    }

    /// Not every server keeps the time that was read, but what has been finished is known here.
    private var hasReading: Bool { library.countsReading || !library.finished.isEmpty }

    /// From a widget. The book that is open is put away first, unless it is the one.
    private func open(_ url: URL) {
        isAsked = true
        // A book sent here from another app.
        if url.isFileURL {
            part = .books
            return library.add([url])
        }
        if url == Glance.days, hasReading {
            (reading, noted, part) = (nil, nil, .reading)
            return
        }
        guard let link = Glance.opened(url), let book = library.book(link.book) else { return }
        let line = library.lines(in: book).first { $0.id == link.line }
        if line == nil, reading?.id == book.id { return }
        show(line, of: book)
    }

    private func show(_ line: Underline?, of book: Book) {
        isAsked = true
        Task {
            if reading != nil || noted != nil {
                (reading, noted) = (nil, nil)
                try? await Task.sleep(for: .milliseconds(700))
            }
            if let line { noted = Noted(book: book, line: line) } else { read(book, tells: true) }
        }
    }

    private func read(_ book: Book, tells: Bool = false) {
        Task {
            if await library.fetch(book) {
                library.takeUp(book)
                reading = book
            } else if tells { isAbsent = true }
        }
    }
}

/// Closed, or on another iPhone: the shelf, and a book on top of it. Open: the shelf on the left page and the book on the right.
/// Where one searches it is the same, with what was found instead of the shelf.
private struct Shelves: View {
    @Environment(Library.self) private var library
    let isSearching: Bool
    let read: (Book) -> Void
    /// What is on top of the shelf. A book only is while the phone is closed.
    @State private var path: [Step] = []
    /// The book last looked at. It moves over to the right page when the phone is opened, and back when it is closed.
    @State private var chosen: Book.ID?
    @Namespace private var covers

    var body: some View {
        // The size is read inside the safe area, so the insets are known, and used outside it.
        GeometryReader { proxy in
            let space = Space(proxy)
            let half = space.size.width / 2
            HStack(spacing: 0) {
                NavigationStack(path: $path) {
                    Group {
                        let marked = space.isSpread ? shown?.id : nil, open = { (id: Book.ID) in show(id, from: nil, isSpread: space.isSpread) }
                        if isSearching { SearchView(shown: marked, covers: covers, open: open, explore: explore, read: read) } else { ShelfView(shown: marked, covers: covers, open: open, openFolder: { path.append(.folder($0)) }, read: read) }
                    }
                    .navigationDestination(for: Step.self) { step in
                        Group {
                            switch step {
                            case .book(let id, _): BookPage(id: id, open: { show($0, from: nil, isSpread: space.isSpread) }, read: read, explore: explore)
                            case .topic(let topic): TopicPage(topic: topic, shown: space.isSpread ? shown?.id : nil, covers: covers) { show($0, from: topic.id, isSpread: space.isSpread) }
                            case .folder(let id): FolderPage(id: id, shown: space.isSpread ? shown?.id : nil, covers: covers) { show($0, from: id, isSpread: space.isSpread) }
                            }
                        }
                        .navigationTransition(.zoom(sourceID: step, in: covers))
                    }
                }
                .frame(width: space.isSpread ? half - gutter(space) - space.safe.leading : nil)
                if space.isSpread {
                    NavigationStack {
                        ZStack {
                            Color.surface.ignoresSafeArea()
                            if let shown { BookView(book: shown, open: { chosen = $0 }, read: read, explore: explore).id(shown.id).environment(\.isBeside, true) }
                        }
                    }
                    .frame(width: half - gutter(space) - space.safe.trailing)
                    .padding(.leading, gutter(space) * 2)
                }
            }
            // The page of a book or a collection that was removed goes with it.
            .onChange(of: library.books.count) {
                path.removeAll { step in
                    if case .topic(let topic) = step { !library.books.contains(where: topic.has) } else { step.book != nil && library.book(step.book) == nil }
                }
            }
            .onChange(of: library.folders.map(\.id)) { path.removeAll { if case .folder(let id) = $0 { library.folder(id) == nil } else { false } } }
            .onChange(of: path) { if !space.isSpread { chosen = path.last?.book } }
            // Without an animation: under the reader it can't be seen, and would never come to an end.
            .onChange(of: space.isSpread) {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    if space.isSpread {
                        path.removeAll { $0.book != nil }
                    } else if let chosen, path.last?.book == nil {
                        path.append(.book(chosen, from: under))
                    }
                }
            }
            .background(alignment: .trailing) {
                if space.isSpread { Color.surface.frame(width: half).padding(.trailing, -space.safe.trailing).ignoresSafeArea() }
            }
        }
        .background(Color.page)
    }

    /// Half the width of the bend, so nothing sits in it.
    private func gutter(_ space: Space) -> CGFloat { (space.bookFold?.width ?? 0) / 2 }

    /// An open phone always has a book on its right page.
    private var shown: Book? { library.book(chosen) ?? library.current ?? library.books.first }

    /// The collection or topic that is open.
    private var under: String? {
        switch path.last {
        case .folder(let id): id
        case .topic(let topic): topic.id
        default: nil
        }
    }

    /// Not twice in a row, when it is pressed on the page of a book that is beside it.
    private func explore(_ topic: Topic) { if path.last != .topic(topic) { path.append(.topic(topic)) } }

    private func show(_ book: Book.ID, from folder: Folder.ID?, isSpread: Bool) {
        if isSpread { chosen = book } else { path.append(.book(book, from: folder)) }
    }
}

/// Looks the book up by itself. SwiftUI makes a page on top of the shelf once, and would go on showing the book as it was then.
struct BookPage: View {
    @Environment(Library.self) private var library
    let id: Book.ID
    let open: (Book.ID) -> Void
    let read: (Book) -> Void
    let explore: (Topic) -> Void

    var body: some View {
        if let book = library.book(id) { BookView(book: book, open: open, read: read, explore: explore).id(book.id) }
    }
}
