import SwiftUI

/// Looks among all the books: their titles, and what is written in them. Until one writes something, there is what they have in common.
struct SearchView: View {
    @Environment(Library.self) private var library
    /// The book on the other page, marked here.
    let shown: Book.ID?
    let covers: Namespace.ID
    let open: (Book.ID) -> Void
    let explore: (Topic) -> Void
    let read: (Book) -> Void
    @State private var search = ""
    /// Where the words are in the text of the books, and which words.
    @State private var inside: (words: String, books: [FoundBook]) = ("", [])
    /// The words that are looked at, and the book that is opened once they are put away.
    @State private var peek: Peek?
    @State private var goesOn: Book?
    /// The camera looks for a page on paper, and what it found.
    @State private var isPointing = false
    @State private var pointed: Peek?

    private var wanted: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var books: [Book] {
        let words = search.split(separator: " ")
        return library.books.filter { book in words.allSatisfy { "\(book.title) \(book.author) \(book.series ?? "")".localizedStandardContains($0) } }
    }

    var body: some View {
        let books = books
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if wanted.isEmpty { ExploreView(covers: covers, open: explore) } else { BookGrid(books: books, shown: shown, covers: covers) { open($0) } }
                if !inside.books.isEmpty { insideBooks.padding(.top, books.isEmpty ? 0 : 40) }
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 24)
        }
        .background(Color.page)
        .overlay {
            if books.isEmpty, inside.books.isEmpty, !wanted.isEmpty {
                // Looking through all the books takes a moment.
                if inside.words == wanted || wanted.count < 3 { ContentUnavailableView.search(text: search) } else { ProgressView() }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        // Always there. By itself an iPhone Duo hides the field until the search has begun.
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your books")
        .navigationBarTitleDisplayMode(.inline)
        // Only Bogreol looks in the text of the books.
        .toolbar { if library.keepsReading { ToolbarItem(placement: .topBarTrailing) { Button("Find a page on paper", systemImage: "text.viewfinder") { isPointing = true } } } }
        .fullScreenCover(isPresented: $isPointing, onDismiss: { (peek, pointed) = (pointed, nil) }) { FindPageView { pointed = $0 } }
        .task(id: wanted) {
            guard wanted.count > 2 else { return inside = ("", []) }
            // Back from a book, the same words are still there.
            guard inside.words != wanted else { return }
            // Not at every letter.
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let words = wanted, found = await library.search(words)
            if !Task.isCancelled { withAnimation(.smooth) { inside = (words, found) } }
        }
        .sheet(item: $peek, onDismiss: {
            guard let book = goesOn else { return }
            goesOn = nil
            read(book)
        }) { shown in
            PeekView(peek: shown) { place in
                library.goOn(from: place, in: shown.book)
                (goesOn, peek) = (shown.book, nil)
            }
            .navigationTransition(.zoom(sourceID: shown.id, in: covers))
        }
    }

    /// The words, with a little of what is around them. A press shows their page, and leaves the place in the book alone.
    private var insideBooks: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("In the books").font(.app(18, .headline)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            ForEach(inside.books) { found in
                if let book = library.book(found.id) {
                    HStack(alignment: .top, spacing: 16) {
                        Button { open(book.id) } label: { Cover(book: book).frame(width: 52) }.buttonStyle(CoverButton()).accessibilityLabel(book.title)
                        VStack(alignment: .leading, spacing: 14) {
                            Text(book.title).font(.app(15, .subheadline)).fontWeight(.semibold).lineLimit(1)
                            ForEach(found.places, id: \.self) { place in
                                let words = Peek(book: book, words: place)
                                Button { peek = words } label: {
                                    Text("\(Text(verbatim: place.before))\(Text(verbatim: place.match).bold())\(Text(verbatim: place.after))")
                                        .font(.book(16)).lineSpacing(3).lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                                }
                                .buttonStyle(.plain).matchedTransitionSource(id: words.id, in: covers)
                            }
                            if found.more > 0, let first = found.places.first {
                                let every = Peek(book: book, every: inside.words, first: first)
                                Button { peek = every } label: {
                                    HStack(spacing: 5) {
                                        Text("\(found.more) more in this book")
                                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                                    }
                                    .font(.app(14, .subheadline)).foregroundStyle(Color.quiet).frame(minHeight: 32).contentShape(.rect)
                                }
                                .buttonStyle(.plain).disabled(!book.isReadable).matchedTransitionSource(id: every.id, in: covers)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
