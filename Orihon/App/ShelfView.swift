import SwiftUI

struct ShelfView: View {
    enum Order: String, CaseIterable { case added, title, author }

    @Environment(Library.self) private var library
    /// The book on the other page, marked here.
    let shown: Book.ID?
    /// The cover grows into the page of its book.
    let covers: Namespace.ID
    let open: (Book.ID) -> Void
    let openFolder: (Folder.ID) -> Void
    let read: (Book) -> Void
    @AppStorage("order") private var order = Order.added
    @State private var search = ""
    @State private var isSearching = false
    @State private var isSigningIn = false
    @State private var isLeaving = false
    @State private var isAddingKey = false
    @State private var isUnderlining = false
    @State private var isChoosingHelper = false
    @State private var isMakingFolder = false
    private struct Opened: Identifiable { let book: Book; let line: Underline; var id: String { line.id } }
    @State private var opened: Opened?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !isSearching {
                    if let (book, line) = library.lineOfTheDay { remembered(book, line).padding(.bottom, 40) }
                    if let current = library.current { CurrentBook(book: current, covers: covers, open: { open(current.id) }, read: { read(current) }).padding(.bottom, 60) }
                    if !library.folders.isEmpty { FolderRow(covers: covers) { openFolder($0.id) }.padding(.bottom, 44) }
                    heading.padding(.bottom, 8)
                    finding
                }
                BookGrid(books: books, shown: shown, covers: covers) { open($0) }
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 24)
        }
        .background(Color.page)
        .overlay {
            if books.isEmpty, isSearching || library.current == nil {
                if isSearching {
                    ContentUnavailableView.search(text: search)
                } else if library.isRefreshing {
                    ProgressView()
                } else {
                    ContentUnavailableView(library.isOffline ? "The server can’t be reached" : "No books yet", systemImage: library.isOffline ? "wifi.slash" : "books.vertical", description: library.isOffline ? nil : Text("Add them on the server"))
                }
            }
        }
        .refreshable { await library.refresh() }
        .scrollDismissesKeyboard(.immediately)
        // On a closed iPhone Duo iOS puts all of this down the side.
        .searchable(text: $search, isPresented: $isSearching, prompt: "Title or author")
        .searchToolbarBehavior(.minimize)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { menu }
            ToolbarItem(placement: .bottomBar) { Button("From paper", systemImage: "text.viewfinder") { isUnderlining = true } }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
        }
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isUnderlining) { FromPaperView() }
        .sheet(item: $opened) { opened in
            NoteSheet(book: opened.book, line: opened.line) {
                self.opened = nil
                library.removeLines([opened.line.id], in: opened.book)
            }
        }
        .sheet(isPresented: $isAddingKey) { HelperView { library.findAll() } }
        .onChange(of: library.stopped) { if library.stopped == .needsKey { isAddingKey = true } }
        .sheet(isPresented: $isChoosingHelper) { HelperView() }
        .sheet(isPresented: $isMakingFolder) { FolderForm(folder: nil) }
        .alert("The collection wasn’t changed", isPresented: Binding { library.folderProblem != nil } set: { if !$0 { library.folderProblem = nil } }) {
            Button("OK") {}
        } message: { if let problem = library.folderProblem { Text(problem) } }
        .sheet(isPresented: $isSigningIn) { SignInView(again: true) { isSigningIn = false } }
        .alert("Sign out?", isPresented: $isLeaving) {
            Button("Sign out", role: .destructive) { Task { await library.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            let books = library.unsentCount > 0 ? String(localized: "Books are removed from this phone. Some places in them haven’t reached the server yet and may be lost.") : String(localized: "Books are removed from this phone. They stay on the server.")
            Text(verbatim: library.hasNotes ? "\(books) \(String(localized: "Your notes are only on this phone and are deleted."))" : books)
        }
    }

    /// What the books are sorted by, and the way to everything else there is to choose here.
    private var menu: some View {
        Menu("Sort and more", systemImage: "line.3.horizontal.decrease") {
            Picker("Sort by", selection: $order.animation(.smooth)) { ForEach(Order.allCases, id: \.self) { Text($0.name) } }
            Section {
                Button("New collection", systemImage: "folder.badge.plus") { isMakingFolder = true }
                if !library.incomplete.isEmpty, library.booksLeft == 0 {
                    Button("Find details for \(library.incomplete.count) books", systemImage: "text.magnifyingglass") { library.findAll() }
                }
                Button("Looking things up", systemImage: "magnifyingglass") { isChoosingHelper = true }
            }
            Section(library.address?.host() ?? "") {
                if library.needsLogin { Button("Sign in again", systemImage: "person.crop.circle.badge.exclamationmark") { isSigningIn = true } }
                Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { isLeaving = true }
            }
        }
    }

    private var heading: some View {
        HStack {
            Text(order.name).font(.app(18, .headline)).fontWeight(.semibold).contentTransition(.opacity).frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            Spacer()
            if library.isOffline || library.needsLogin {
                Button(library.needsLogin ? "Sign in again" : "Offline", systemImage: library.needsLogin ? "person.crop.circle.badge.exclamationmark" : "wifi.slash") {
                    if library.needsLogin { isSigningIn = true } else { Task { await library.refresh() } }
                }
                .font(.app(15, .subheadline)).foregroundStyle(Color.quiet).frame(minHeight: 44).buttonStyle(.plain)
            }
        }
    }

    /// Something the reader once underlined, met again.
    private func remembered(_ book: Book, _ line: Underline) -> some View {
        Button { opened = Opened(book: book, line: line) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(line.text).font(.book(19)).underline(color: .ribbon).lineSpacing(6).lineLimit(4).multilineTextAlignment(.leading)
                Text(book.title).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Only there while the server fills in many books, or when it had to stop.
    @ViewBuilder private var finding: some View {
        Group {
            if library.booksLeft > 0 {
                Text("Finding details… \(library.booksLeft) left").monospacedDigit()
            } else if case .failed(let reason) = library.stopped {
                Text(reason)
            }
        }
        .font(.app(15, .subheadline)).foregroundStyle(Color.quiet).padding(.bottom, 16)
    }

    /// The book being read has its own place at the top.
    private var books: [Book] {
        let words = search.split(separator: " "), current = isSearching ? nil : library.current?.id
        let found = library.books.filter { book in book.id != current && words.allSatisfy { "\(book.title) \(book.author) \(book.series ?? "")".localizedStandardContains($0) } }
        switch order {
        case .added: return found
        case .title: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: return found.sorted { "\($0.author) \($0.title)".localizedStandardCompare("\($1.author) \($1.title)") == .orderedAscending }
        }
    }
}

private extension ShelfView.Order {
    var name: LocalizedStringKey {
        switch self {
        case .added: "Newest"
        case .title: "Title"
        case .author: "Author"
        }
    }
}

/// The book being read, one tap from the page it was left on.
private struct CurrentBook: View {
    @Environment(Library.self) private var library
    let book: Book
    let covers: Namespace.ID
    let open: () -> Void
    let read: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            Button(action: open) { Cover(book: book).matchedTransitionSource(id: Step.book(book.id, from: nil), in: covers).frame(width: 132).ribbon(true) }.buttonStyle(CoverButton()).accessibilityLabel(book.title)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title).font(.book(25, .title2)).lineLimit(3).minimumScaleFactor(0.8)
                Text(book.author).font(.app(15, .subheadline)).foregroundStyle(Color.quiet).lineLimit(1)
                Spacer(minLength: 12)
                ReadButton(book: book, read: read)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 198)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
