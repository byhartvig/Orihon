import SwiftUI

/// Closed, or on another iPhone: the shelf, and a book on top of it. Open: the shelf on the left page and the book on the right.
struct HomeView: View {
    @Environment(Library.self) private var library
    @State private var selected: Book.ID?
    @State private var reading: Book?

    var body: some View {
        // The size is read inside the safe area, so the insets are known, and used outside it.
        GeometryReader { proxy in
            let space = Space(proxy)
            let half = space.size.width / 2
            HStack(spacing: 0) {
                NavigationStack {
                    ShelfView(selected: $selected, shown: space.isSpread ? shown?.id : nil, read: read)
                        .navigationDestination(item: space.isSpread ? .constant(nil) : $selected) { id in
                            if let book = library.book(id) { BookView(book: book, read: read) }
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
            .background(alignment: .trailing) {
                if space.isSpread { Color.surface.frame(width: half).padding(.trailing, -space.safe.trailing).ignoresSafeArea() }
            }
        }
        .background(Color.page)
        .fullScreenCover(item: $reading) { ReaderView(book: $0) }
    }

    /// Half the width of the bend, so nothing sits in it.
    private func gutter(_ space: Space) -> CGFloat { (space.bookFold?.width ?? 0) / 2 }

    /// An open phone always has a book on its right page.
    private var shown: Book? { library.book(selected) ?? library.current ?? library.books.first }

    private func read(_ book: Book) {
        Task { if await library.fetch(book) { reading = book } }
    }
}
