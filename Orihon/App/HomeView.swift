import SwiftUI

/// A page on top of the shelf. It is also what the cover or folder it grows out of is known by.
nonisolated enum Step: Hashable, Sendable {
    /// From a collection, or from the shelf itself.
    case book(Book.ID, from: Folder.ID?)
    case folder(Folder.ID)

    var book: Book.ID? { if case .book(let id, _) = self { id } else { nil } }
}

extension EnvironmentValues {
    /// Whether this is the right page of an open iPhone Duo. Only there can another window be opened.
    @Entry var isBeside = false
}

/// Closed, or on another iPhone: the shelf, and a book on top of it. Open: the shelf on the left page and the book on the right.
struct HomeView: View {
    @Environment(Library.self) private var library
    /// The book this window was opened for.
    var first: Book.ID?
    @State private var hasBegun = false
    @State private var window = UUID()
    /// What is on top of the shelf. A book only is while the phone is closed.
    @State private var path: [Step] = []
    /// The book last looked at. It moves over to the right page when the phone is opened, and back when it is closed.
    @State private var chosen: Book.ID?
    @State private var reading: Opened?
    /// A book, and the words in it that were searched for.
    private struct Opened: Identifiable { let book: Book; var place: FoundBook.Place?; var id: Book.ID { book.id } }
    /// The line pressed in a widget.
    private struct Noted: Identifiable { let book: Book; let line: Underline; var id: String { line.id } }
    @State private var noted: Noted?
    @Namespace private var covers

    var body: some View {
        // The size is read inside the safe area, so the insets are known, and used outside it.
        GeometryReader { proxy in
            let space = Space(proxy)
            let half = space.size.width / 2
            HStack(spacing: 0) {
                NavigationStack(path: $path) {
                    ShelfView(shown: space.isSpread ? shown?.id : nil, covers: covers, open: { show($0, from: nil, isSpread: space.isSpread) }, openFolder: { path.append(.folder($0)) }, read: read, readAt: read)
                        .navigationDestination(for: Step.self) { step in
                            Group {
                                switch step {
                                case .book(let id, _): BookPage(id: id, open: { show($0, from: nil, isSpread: space.isSpread) }, read: read)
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
                            if let shown { BookView(book: shown, open: { chosen = $0 }, read: read).id(shown.id).environment(\.isBeside, true) }
                        }
                    }
                    .frame(width: half - gutter(space) - space.safe.trailing)
                    .padding(.leading, gutter(space) * 2)
                }
            }
            // The page of a book or a collection that was removed goes with it.
            .onChange(of: library.books.count) { path.removeAll { $0.book != nil && library.book($0.book) == nil } }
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
                        path.append(.book(chosen, from: inFolder))
                    }
                }
            }
            .background(alignment: .trailing) {
                if space.isSpread { Color.surface.frame(width: half).padding(.trailing, -space.safe.trailing).ignoresSafeArea() }
            }
        }
        .background(Color.page)
        .fullScreenCover(item: $reading) { opened in if opened.book.isPdf { PdfReaderView(book: opened.book, at: opened.place) { show(nil, of: $0) } } else { ReaderView(book: opened.book, at: opened.place) { show(nil, of: $0) } } }
        .sheet(item: $noted) { noted in
            NoteSheet(book: noted.book, line: noted.line) {
                self.noted = nil
                library.removeLines([noted.line.id], in: noted.book)
            }
        }
        .onChange(of: reading?.id) { library.windows[window] = reading?.id }
        .onDisappear { library.windows[window] = nil }
        .onOpenURL(perform: open)
        .task {
            guard !hasBegun, let book = library.book(first) else { return }
            hasBegun = true
            read(book)
        }
        .task { if let text = Testing.clippings { library.keep(Clipping.read(text)) } }
        .onChange(of: library.wanted, initial: true) {
            // The window that has the book already is the one.
            guard let book = library.book(library.wanted), reading?.id == book.id || !library.windows.values.contains(book.id) else { return }
            library.wanted = nil
            if reading?.id != book.id { show(nil, of: book) }
        }
    }

    /// Half the width of the bend, so nothing sits in it.
    private func gutter(_ space: Space) -> CGFloat { (space.bookFold?.width ?? 0) / 2 }

    /// An open phone always has a book on its right page.
    private var shown: Book? { library.book(chosen) ?? library.current ?? library.books.first }

    /// The collection that is open.
    private var inFolder: Folder.ID? { if case .folder(let id) = path.last { id } else { nil } }

    private func show(_ book: Book.ID, from folder: Folder.ID?, isSpread: Bool) {
        if isSpread { chosen = book } else { path.append(.book(book, from: folder)) }
    }

    /// From a widget. The book that is open is put away first, unless it is the one.
    private func open(_ url: URL) {
        // A book sent here from another app.
        if url.isFileURL { return library.add([url]) }
        guard let link = Glance.opened(url), let book = library.book(link.book) else { return }
        let line = library.lines(in: book).first { $0.id == link.line }
        if line == nil, reading?.id == book.id { return }
        show(line, of: book)
    }

    private func show(_ line: Underline?, of book: Book) {
        Task {
            if reading != nil || noted != nil {
                (reading, noted) = (nil, nil)
                try? await Task.sleep(for: .milliseconds(700))
            }
            if let line { noted = Noted(book: book, line: line) } else { read(book) }
        }
    }

    private func read(_ book: Book) { read(book, at: nil) }
    private func read(_ book: Book, at place: FoundBook.Place?) {
        Task { if await library.fetch(book) { reading = Opened(book: book, place: place) } }
    }
}

/// Looks the book up by itself. SwiftUI makes a page on top of the shelf once, and would go on showing the book as it was then.
private struct BookPage: View {
    @Environment(Library.self) private var library
    let id: Book.ID
    let open: (Book.ID) -> Void
    let read: (Book) -> Void

    var body: some View {
        if let book = library.book(id) { BookView(book: book, open: open, read: read) }
    }
}
