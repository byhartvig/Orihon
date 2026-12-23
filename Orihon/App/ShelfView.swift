import SwiftUI

struct ShelfView: View {
    enum Order: String, CaseIterable { case added, title, author, series }
    enum Shown: String, CaseIterable { case all, unread, reading, finished, onPhone }

    @Environment(Library.self) private var library
    /// The book on the other page, marked here.
    let shown: Book.ID?
    /// The cover grows into the page of its book.
    let covers: Namespace.ID
    let open: (Book.ID) -> Void
    let openFolder: (Folder.ID) -> Void
    let read: (Book) -> Void
    let readAt: (Book, FoundBook.Place) -> Void
    @AppStorage("order") private var order = Order.added
    @AppStorage("shown") private var which = Shown.all
    @State private var sorted = Sorted()
    @State private var search = ""
    @State private var isSearching = false
    /// Where the words are in the text of the books, and which words.
    @State private var inside: (words: String, books: [FoundBook]) = ("", [])
    @State private var isSigningIn = false
    @State private var isLeaving = false
    @State private var isScanning = false
    @State private var isShowingReading = false
    @State private var isShowingNotes = false
    @State private var isMakingFolder = false
    @State private var isChoosingFiles = false
    @State private var isSaving = false
    @State private var link = ""
    private struct Opened: Identifiable { let book: Book; let line: Underline; var id: String { line.id } }
    @State private var opened: Opened?

    var body: some View {
        let books = books
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !isSearching {
                    if let (book, line) = library.lineOfTheDay { remembered(book, line).padding(.bottom, 40) }
                    if let current = library.current { CurrentBook(book: current, covers: covers, open: { open(current.id) }, read: { read(current) }).padding(.bottom, 60) }
                    if !library.folders.isEmpty { FolderRow(covers: covers) { openFolder($0.id) }.padding(.bottom, 44) }
                    heading.padding(.bottom, 8)
                }
                BookGrid(books: books, shown: shown, covers: covers) { open($0) }
                if isSearching, !inside.books.isEmpty { insideBooks.padding(.top, books.isEmpty ? 0 : 40) }
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 24)
        }
        .background(Color.page)
        .overlay {
            if books.isEmpty, inside.books.isEmpty || !isSearching, isSearching || library.current == nil, isSearching || which == .all {
                if isSearching {
                    // Looking through all the books takes a moment.
                    if inside.words == wanted || wanted.count < 3 { ContentUnavailableView.search(text: search) } else { ProgressView() }
                } else if library.isRefreshing {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label(library.isOffline ? "The server can’t be reached" : "No books yet", systemImage: library.isOffline ? "wifi.slash" : "books.vertical")
                    } description: {
                        if !library.isOffline { Text("Add the first one with +") }
                    } actions: {
                        // Downloaded there, a book is opened in Orihon with the share button.
                        if !library.isOffline { Link("Find free classics", destination: URL(string: "https://standardebooks.org/ebooks")!) }
                    }
                }
            }
        }
        .refreshable { await library.refresh() }
        .scrollDismissesKeyboard(.immediately)
        // On a closed iPhone Duo iOS puts all of this down the side.
        .searchable(text: $search, isPresented: $isSearching, prompt: "Search your books")
        .task(id: isSearching ? wanted : "") {
            guard isSearching, wanted.count > 2 else { return inside = ("", []) }
            // Not at every letter.
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let words = wanted, found = await library.search(words)
            if !Task.isCancelled { withAnimation(.smooth) { inside = (words, found) } }
        }
        .searchToolbarBehavior(.minimize)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { menu }
            ToolbarItem(placement: .bottomBar) {
                Menu("Add a book", systemImage: "plus") {
                    Button("Choose files", systemImage: "folder") { isChoosingFiles = true }
                    Button("Save a web page", systemImage: "link") { isSaving = true }
                    Button("Scan a book", systemImage: "text.viewfinder") { isScanning = true }
                }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
        }
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isScanning) { ScanBookView() }
        .modifier(AddBooks(isChoosing: $isChoosingFiles))
        .alert("Save a web page", isPresented: $isSaving) {
            TextField("Link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) { link = "" }
            Button("Save") {
                library.save(link)
                link = ""
            }
        } message: { Text("It becomes a small book. In Safari, use the share button.") }
        .sheet(item: $opened) { opened in
            NoteSheet(book: opened.book, line: opened.line) {
                self.opened = nil
                library.removeLines([opened.line.id], in: opened.book)
            }
        }
        .sheet(isPresented: $isShowingNotes) { NotesView() }
        .sheet(isPresented: $isShowingReading) {
            ReadingView { id in
                isShowingReading = false
                open(id)
            }
        }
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
            Picker("Show", systemImage: "books.vertical", selection: $which.animation(.smooth)) { ForEach(Shown.allCases, id: \.self) { Text($0.name) } }.pickerStyle(.menu)
            Section {
                Button("New collection", systemImage: "folder.badge.plus") { isMakingFolder = true }
                if !library.notes.isEmpty { Button("Your notes", systemImage: "text.quote") { isShowingNotes = true } }
                if library.keepsReading { Button("Your reading", systemImage: "calendar") { isShowingReading = true } }
            }
            Section(library.address?.host() ?? "") {
                if library.needsLogin { Button("Sign in again", systemImage: "person.crop.circle.badge.exclamationmark") { isSigningIn = true } }
                Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { isLeaving = true }
            }
        }
    }

    private var heading: some View {
        HStack {
            Text(which == .all ? order.name : which.name).font(.app(18, .headline)).fontWeight(.semibold).contentTransition(.opacity).frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            Spacer()
            if let adding = library.adding {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(adding.of == 1 ? "Adding" : "Adding \(min(adding.of, adding.done + 1)) of \(adding.of)").font(.app(15, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
                }
            } else if library.isOffline || library.needsLogin {
                Button(library.needsLogin ? "Sign in again" : "Offline", systemImage: library.needsLogin ? "person.crop.circle.badge.exclamationmark" : "wifi.slash") {
                    if library.needsLogin { isSigningIn = true } else { Task { await library.refresh() } }
                }
                .font(.app(15, .subheadline)).foregroundStyle(Color.quiet).frame(minHeight: 44).buttonStyle(.plain)
            }
        }
    }

    private var wanted: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The words, with a little of what is around them. A press opens the book there.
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
                                Button { readAt(book, place) } label: {
                                    Text("\(Text(verbatim: place.before))\(Text(verbatim: place.match).bold())\(Text(verbatim: place.after))")
                                        .font(.book(16)).lineSpacing(3).lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                            if found.more > 0 { Text("\(found.more) more in this book").font(.app(14, .subheadline)).foregroundStyle(Color.quiet) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// The book being read has its own place at the top.
    private var books: [Book] {
        let words = search.split(separator: " "), current = isSearching ? nil : library.current?.id
        return sorted.books(library.books, order).filter { book in book.id != current && (isSearching || isShown(book)) && words.allSatisfy { "\(book.title) \(book.author) \(book.series ?? "")".localizedStandardContains($0) } }
    }
}

/// The books in order, kept until there are others. Each page that is turned asks for them again.
private final class Sorted {
    private var last: (from: [Book], order: ShelfView.Order, books: [Book])?

    func books(_ books: [Book], _ order: ShelfView.Order) -> [Book] {
        if let last, last.order == order, last.from == books { return last.books }
        let found = Self.sort(books, order)
        last = (books, order, found)
        return found
    }

    private static func sort(_ found: [Book], _ order: ShelfView.Order) -> [Book] {
        switch order {
        case .added: return found
        case .title: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .series:
            // Those in a series first, then the rest.
            func name(_ book: Book) -> String { book.inSeries.map { "0 \($0.name) \($0.number)" } ?? "1 \(book.title)" }
            return found.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        case .author: return found.sorted { "\($0.author) \($0.title)".localizedStandardCompare("\($1.author) \($1.title)") == .orderedAscending }
        }
    }
}

private extension ShelfView {
    func isShown(_ book: Book) -> Bool {
        let place = library.place(in: book)
        return switch which {
        case .all: true
        case .unread: place?.isStarted != true && place?.isFinished != true
        case .reading: place?.isStarted == true
        case .finished: place?.isFinished == true
        case .onPhone: library.onPhone.contains(book.id)
        }
    }
}

private extension ShelfView.Shown {
    var name: LocalizedStringKey {
        switch self {
        case .all: "All books"
        case .unread: "Unread"
        case .reading: "Reading"
        case .finished: "Finished"
        case .onPhone: "On this phone"
        }
    }
}

private extension ShelfView.Order {
    var name: LocalizedStringKey {
        switch self {
        case .added: "Newest"
        case .title: "Title"
        case .author: "Author"
        case .series: "Series"
        }
    }
}

/// The book being read, one tap from the page it was left on.
private struct CurrentBook: View {
    @Environment(Library.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    let book: Book
    let covers: Namespace.ID
    let open: () -> Void
    let read: () -> Void

    var body: some View {
        // The largest letters need the whole width.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 34)) : AnyLayout(HStackLayout(alignment: .top, spacing: 22))
        layout {
            Button(action: open) { Cover(book: book).matchedTransitionSource(id: Step.book(book.id, from: nil), in: covers).frame(width: 132).ribbon(true) }.buttonStyle(CoverButton()).accessibilityLabel(book.title)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title).font(.book(25, .title2)).lineLimit(isLarge ? nil : 3).minimumScaleFactor(isLarge ? 1 : 0.8)
                Text(book.author).font(.app(15, .subheadline)).foregroundStyle(Color.quiet).lineLimit(isLarge ? nil : 1)
                Spacer(minLength: 12)
                ReadButton(book: book, read: read)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: isLarge ? nil : 198)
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
                if isFetching { ProgressView().tint(.ink) }
            }
        }
        .buttonStyle(StrongButton())
        .disabled(isFetching)
    }
}
