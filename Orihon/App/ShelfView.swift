import SwiftUI

struct ShelfView: View {
    enum Order: String, CaseIterable { case added, title, author }

    @Environment(Library.self) private var library
    @Binding var selected: Book.ID?
    /// The book on the other page, marked here.
    let shown: Book.ID?
    let read: (Book) -> Void
    @AppStorage("order") private var order = Order.added
    @State private var search = ""
    @State private var isSigningIn = false
    @State private var isLeaving = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 48) {
                if search.isEmpty, let current = library.current { CurrentBook(book: current, open: { selected = current.id }, read: { read(current) }) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 150), spacing: 18, alignment: .top)], spacing: 24) {
                    ForEach(books) { book in
                        Button { selected = book.id } label: { ShelfBook(book: book, isShown: book.id == shown) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(book.id == shown ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Color.page)
        .overlay {
            if books.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if library.isRefreshing {
                    ProgressView()
                } else {
                    ContentUnavailableView(library.isOffline ? "The server can’t be reached" : "No books yet", systemImage: library.isOffline ? "wifi.slash" : "books.vertical", description: library.isOffline ? nil : Text("Add them on the server"))
                }
            }
        }
        .refreshable { await library.refresh() }
        .searchable(text: $search, prompt: "Title or author")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Picker("Sort by", selection: $order) {
                        Text("Newest").tag(Order.added)
                        Text("Title").tag(Order.title)
                        Text("Author").tag(Order.author)
                    }
                    Section(library.address?.host() ?? "") {
                        if library.needsLogin { Button("Sign in again", systemImage: "person.crop.circle.badge.exclamationmark") { isSigningIn = true } }
                        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { isLeaving = true }
                    }
                }
            }
            if library.isOffline || library.needsLogin {
                ToolbarItem(placement: .topBarLeading) {
                    Button(library.needsLogin ? "Sign in again" : "Offline", systemImage: library.needsLogin ? "person.crop.circle.badge.exclamationmark" : "wifi.slash") {
                        if library.needsLogin { isSigningIn = true } else { Task { await library.refresh() } }
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isSigningIn) { SignInView(again: true) { isSigningIn = false } }
        .alert("Sign out?", isPresented: $isLeaving) {
            Button("Sign out", role: .destructive) { Task { await library.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            let books = library.unsentCount > 0 ? String(localized: "Books are removed from this phone. Some places in them haven’t reached the server yet and may be lost.") : String(localized: "Books are removed from this phone. They stay on the server.")
            Text(verbatim: library.hasBookmarks ? "\(books) \(String(localized: "Your bookmarks are only on this phone and are deleted."))" : books)
        }
    }

    private var books: [Book] {
        let words = search.split(separator: " ")
        let found = library.books.filter { book in words.allSatisfy { "\(book.title) \(book.author) \(book.series ?? "")".localizedStandardContains($0) } }
        switch order {
        case .added: return found
        case .title: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: return found.sorted { "\($0.author) \($0.title)".localizedStandardCompare("\($1.author) \($1.title)") == .orderedAscending }
        }
    }
}

private struct ShelfBook: View {
    @Environment(Library.self) private var library
    let book: Book
    let isShown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Cover(book: book).padding(.bottom, 6)
            Text(book.title).font(.book(14, .footnote)).lineLimit(2)
            Text(book.author).font(.app(12, .caption)).foregroundStyle(Color.quiet).lineLimit(1)
        }
        .padding(8)
        .background(Color.surface.opacity(isShown ? 1 : 0), in: .rect(cornerRadius: 18, style: .continuous))
        .padding(-8)
        .contentShape(.rect)
    }
}

/// The book being read, one tap from the page it was left on.
private struct CurrentBook: View {
    @Environment(Library.self) private var library
    let book: Book
    let open: () -> Void
    let read: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Button(action: open) { Cover(book: book).frame(width: 84).ribbon(true) }.buttonStyle(.plain).accessibilityLabel(book.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.book(20, .title3)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(book.author).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 12) {
                    ReadButton(book: book, read: read)
                    Text(library.place(in: book)?.fraction ?? 0, format: .percent.precision(.fractionLength(0))).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 126)
    }
}

/// Fetches the book first when it isn't on the phone.
struct ReadButton: View {
    @Environment(Library.self) private var library
    let book: Book
    let read: () -> Void

    var body: some View {
        let place = library.place(in: book)
        let isFetching = library.downloads[book.id] == .fetching
        Button(action: read) {
            ZStack {
                Text(place?.isFinished == true ? "Read again" : place?.isStarted == true ? "Continue" : "Read").opacity(isFetching ? 0 : 1)
                if isFetching { ProgressView().tint(.page) }
            }
        }
        .buttonStyle(InkButton())
        .disabled(isFetching)
    }
}
