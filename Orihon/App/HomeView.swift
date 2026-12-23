import SwiftUI

/// Closed, or on another iPhone: the shelf, and a book on top of it. Open: the shelf on the left page and the book on the right.
struct HomeView: View {
    @Environment(Library.self) private var library
    /// The book on top of the shelf, while the phone is closed.
    @State private var opened: Book.ID?
    /// The book last looked at. It moves over to the right page when the phone is opened, and back when it is closed.
    @State private var chosen: Book.ID?
    @State private var reading: Book?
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
                NavigationStack {
                    ShelfView(shown: space.isSpread ? shown?.id : nil, covers: covers, open: { if space.isSpread { chosen = $0 } else { opened = $0 } }, read: read)
                        .navigationDestination(item: $opened) { id in
                            BookPage(id: id, read: read).navigationTransition(.zoom(sourceID: id, in: covers))
                        }
                }
                .frame(width: space.isSpread ? half - gutter(space) - space.safe.leading : nil)
                if space.isSpread {
                    NavigationStack {
                        ZStack {
                            Color.surface.ignoresSafeArea()
                            if let shown { BookView(book: shown, read: read).id(shown.id) }
                        }
                    }
                    .frame(width: half - gutter(space) - space.safe.trailing)
                    .padding(.leading, gutter(space) * 2)
                }
            }
            // The page of a book that was removed goes with it.
            .onChange(of: library.books.count) { if library.book(opened) == nil { opened = nil } }
            .onChange(of: opened) { if !space.isSpread { chosen = opened } }
            .onChange(of: space.isSpread) { opened = space.isSpread ? nil : chosen }
            .background(alignment: .trailing) {
                if space.isSpread { Color.surface.frame(width: half).padding(.trailing, -space.safe.trailing).ignoresSafeArea() }
            }
        }
        .background(Color.page)
        .fullScreenCover(item: $reading) { ReaderView(book: $0) }
        .sheet(item: $noted) { noted in
            NoteSheet(book: noted.book, line: noted.line) {
                self.noted = nil
                library.removeLines([noted.line.id], in: noted.book)
            }
        }
        .onOpenURL(perform: open)
    }

    /// Half the width of the bend, so nothing sits in it.
    private func gutter(_ space: Space) -> CGFloat { (space.bookFold?.width ?? 0) / 2 }

    /// An open phone always has a book on its right page.
    private var shown: Book? { library.book(chosen) ?? library.current ?? library.books.first }

    /// From a widget. The book that is open is put away first, unless it is the one.
    private func open(_ url: URL) {
        guard let link = Glance.opened(url), let book = library.book(link.book) else { return }
        let line = library.lines(in: book).first { $0.id == link.line }
        if line == nil, reading?.id == book.id { return }
        Task {
            if reading != nil || noted != nil {
                (reading, noted) = (nil, nil)
                try? await Task.sleep(for: .milliseconds(700))
            }
            if let line { noted = Noted(book: book, line: line) } else { read(book) }
        }
    }

    private func read(_ book: Book) {
        Task { if await library.fetch(book) { reading = book } }
    }
}

/// Looks the book up by itself. SwiftUI makes a page on top of the shelf once, and would go on showing the book as it was then.
private struct BookPage: View {
    @Environment(Library.self) private var library
    let id: Book.ID
    let read: (Book) -> Void

    var body: some View {
        if let book = library.book(id) { BookView(book: book, read: read) }
    }
}
