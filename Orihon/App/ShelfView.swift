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
    @AppStorage("order") private var order = Order.added
    @AppStorage("shown") private var which = Shown.all
    @State private var sorted = Sorted()
    @State private var isSigningIn = false
    @State private var isSubscribing = false
    @State private var showsAccount = false
    @State private var isLeaving = false
    @State private var showsPrivacy = false
    @State private var choosesAI = false
    @State private var isScanning = false
    @State private var isMakingFolder = false
    @State private var isChoosingFiles = false
    @State private var isSaving = false
    @State private var link = ""
    private struct Opened: Identifiable { let book: Book; let line: Underline; var id: String { line.id } }
    @State private var opened: Opened?
    @State private var pulled: CGFloat = 0
    /// How tall the cover of the book being read is for its width, and whether it can't be had.
    @State private var shape: CGFloat?
    @State private var isBare = false
    @State private var ask: BookAsk?
    @Environment(\.undoManager) private var undo

    var body: some View {
        let books = books
        GeometryReader { proxy in
            let space = Space(proxy)
            shelf(books, space, title: titleTop(space))
        }
        .overlay {
            if books.isEmpty, library.current == nil, which == .all {
                if let adding = library.adding { status(adding) } else if library.isRefreshing { ProgressView() } else {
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
        .task(id: "\(library.current?.id ?? "") \(library.current?.updatedAt ?? 0) \(library.isOffline)") {
            guard let current = library.current, current.hasCover else { return }
            let image = await Covers.shared.image(of: current, from: library)
            if !Task.isCancelled { (shape, isBare) = (image.map { CoverFront.shape(of: $0) }, image == nil) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Add to the shelf", systemImage: "plus") {
                    Button("Choose files", systemImage: "folder") { isChoosingFiles = true }
                    if library.isSignedIn { Button("Save a web page", systemImage: "link") { isSaving = true } }
                    Button("Scan a book", systemImage: "text.viewfinder") { isScanning = true }
                    if library.isSignedIn { Section { Button("New collection", systemImage: "folder.badge.plus") { isMakingFolder = true } } }
                }
            }
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isScanning) { ScanBookView() }
        .modifier(AddBooks(isChoosing: $isChoosingFiles))
        .modifier(BookAsks(ask: $ask))
        // Whatever comes is unread, and could be hidden.
        .onChange(of: library.adding == nil) { if library.adding != nil, which != .all { which = .all } }
        .alert("Save a web page", isPresented: $isSaving) {
            TextField("Link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) { link = "" }
            Button("Save") {
                library.save(link)
                link = ""
            }
        } message: { Text("It becomes a small book. In Safari, use the share button.") }
        .sheet(item: $opened) { opened in
            NoteSheet(book: opened.book, line: opened.line, read: read) {
                self.opened = nil
                library.removeLines([opened.line.id], in: opened.book, undo: undo)
            }
        }
        .sheet(isPresented: $showsPrivacy) { PrivacyView() }
        .sheet(isPresented: $choosesAI) { AIView() }
        .sheet(isPresented: $isMakingFolder) { FolderForm(folder: nil) }
        .alert("The collection wasn’t changed", isPresented: Binding { library.folderProblem != nil } set: { if !$0 { library.folderProblem = nil } }) {
            Button("OK") {}
        } message: { if let problem = library.folderProblem { Text(problem) } }
        .sheet(isPresented: $isSigningIn) { SignInView(again: library.isSignedIn, asks: true) { isSigningIn = false } }
        .sheet(isPresented: $isSubscribing) { SubscribeView() }
        .sheet(isPresented: $showsAccount) { AccountView() }
        .alert("Sign out?", isPresented: $isLeaving) {
            Button("Sign out", role: .destructive) { Task { await library.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            let books = library.unsentCount > 0 ? String(localized: "Books are removed from this phone. Some places in them haven’t reached the server yet and may be lost.") : String(localized: "Books are removed from this phone. They stay on the server.")
            let own = library.hasOwn ? String(localized: "Books that are only on this phone are deleted.") : nil, notes = library.hasNotes ? String(localized: "Your notes are only on this phone and are deleted.") : nil
            Text(verbatim: [books, own, notes].compactMap(\.self).joined(separator: " "))
        }
    }

    /// The book being read fills the top of the shelf, low enough for its button and high enough for what is below to be seen. Nil when
    /// it stands on the shelf like the others: beside another page, on a low screen, or without a cover.
    private func titleTop(_ space: Space) -> CGFloat? {
        guard shown == nil, let current = library.current, current.hasCover, !isBare, space.size.height > space.size.width else { return nil }
        let shape = shape ?? Covers.shared.known(current).map(CoverFront.shape) ?? 1.5
        return max(200, min(space.size.width * shape - 80, max(310, space.size.height * 0.42))).rounded()
    }

    private func shelf(_ books: [Book], _ space: Space, title: CGFloat?) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let line = library.lineOfTheDay
                if title == nil, let line { remembered(line.book, line.line).padding(.bottom, 40) }
                if let current = library.current {
                    if let title { CurrentFront(book: current, title: title, open: { open(current.id) }, read: { read(current) }, ask: { ask = $0 }).padding(.bottom, 44) } else {
                        CurrentBook(book: current, covers: covers, open: { open(current.id) }, read: { read(current) }, ask: { ask = $0 }).padding(.bottom, 60)
                    }
                }
                state.frame(maxWidth: .infinity, alignment: title == nil ? .leading : .center).padding(.top, library.current == nil ? -8 : -30)
                if title != nil, let line { remembered(line.book, line.line).padding(.bottom, 40) }
                if !library.folders.isEmpty { FolderRow(covers: covers) { openFolder($0.id) }.padding(.bottom, 44) }
                Text(which == .all ? order.name : which.name).font(.app(18, .headline)).fontWeight(.semibold).contentTransition(.opacity).frame(minHeight: 44).accessibilityAddTraits(.isHeader).padding(.bottom, 8)
                if books.isEmpty, which != .all {
                    VStack(spacing: 14) {
                        Text("Nothing here").foregroundStyle(Color.quiet)
                        Button("Show all books") { withAnimation(.smooth) { which = .all } }.fontWeight(.medium).frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 48)
                }
                BookGrid(books: books, shown: shown, covers: covers) { open($0) }
                if library.isHere, Service.address != nil {
                    VStack(spacing: 4) {
                        Text("Only on this phone").modifier(Aside())
                        Button("Get a library") { isSubscribing = true }.fontWeight(.medium).frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 44)
                }
            }
            .padding(.horizontal, 24).padding(.top, title == nil ? 20 : 0).padding(.bottom, 24)
            .background(alignment: .top) {
                if let title, let current = library.current {
                    CoverFront(book: current, width: space.size.width, title: title, paper: .page, bar: space.safe.top)
                        .matchedTransitionSource(id: Step.book(current.id, from: nil), in: covers)
                        .scaleEffect(1 + pulled / (title + CoverFront.below), anchor: .bottom)
                        .offset(x: (space.safe.trailing - space.safe.leading) / 2)
                }
            }
        }
        .refreshable { await library.refresh() }
        .modifier(UnderCover(title: title, paper: .page, pulled: $pulled))
    }

    /// What the books are sorted by, and the way to everything else there is to choose here.
    private var menu: some View {
        Menu("Sort and more", systemImage: "ellipsis") {
            Picker("Sort by", selection: $order.animation(.smooth)) { ForEach(Order.allCases, id: \.self) { Text($0.name) } }
            Picker("Show", systemImage: "books.vertical", selection: $which.animation(.smooth)) { ForEach(Shown.allCases, id: \.self) { Text($0.name) } }.pickerStyle(.menu)
            Section(library.isHere ? String(localized: "Only on this phone") : library.isService ? library.username : library.address?.host() ?? "") {
                if library.isHere {
                    if Service.address != nil { Button("Get a library", systemImage: "books.vertical") { isSubscribing = true } }
                    Button("Sign in", systemImage: "person.crop.circle") { isSigningIn = true }
                }
                if library.isService { Button("Account", systemImage: "person.crop.circle") { showsAccount = true } }
                if library.needsLogin { Button("Sign in again", systemImage: "person.crop.circle.badge.exclamationmark") { isSigningIn = true } }
                if let ai = library.plan?.ai, ai.takesKey || ai.isOwn { Button("AI", systemImage: ai.problem == nil ? "key" : "exclamationmark.circle") { choosesAI = true } }
                Button("Privacy", systemImage: "hand.raised") { showsPrivacy = true }
                if library.isSignedIn { Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { isLeaving = true } }
            }
        }
    }

    private func status(_ adding: (done: Int, of: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(adding.of == 1 ? "Adding" : "Adding \(min(adding.of, adding.done + 1)) of \(adding.of)").font(.app(15, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
        }
        .frame(minHeight: 44)
    }

    /// How it goes with the server, where it is seen. On an empty shelf the middle of it tells.
    @ViewBuilder private var state: some View {
        let isEmpty = library.books.isEmpty
        Group {
            if let adding = library.adding { if !isEmpty { status(adding) } } else if library.needsLogin || library.isOffline && !isEmpty {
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

    /// The book being read has its own place at the top.
    private var books: [Book] {
        let current = library.current?.id
        return sorted.books(library.books, order).filter { $0.id != current && isShown($0) }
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
        case .author:
            // Those nobody is known to have written come last.
            func name(_ book: Book) -> String { book.author.isEmpty ? "1 \(book.title)" : "0 \(book.sortedAuthor) \(book.title)" }
            let names = Dictionary(found.map { ($0.id, name($0)) }) { $1 }
            return found.sorted { names[$0.id]!.localizedStandardCompare(names[$1.id]!) == .orderedAscending }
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

/// The book being read, on top of its own cover.
private struct CurrentFront: View {
    @Environment(Library.self) private var library
    let book: Book
    let title: CGFloat
    let open: () -> Void
    let read: () -> Void
    let ask: (BookAsk) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                VStack(spacing: 6) {
                    Text(book.title).font(.book(29, .title)).foregroundStyle(Color.ink).lineLimit(3).minimumScaleFactor(0.7)
                    Text(book.author).font(.app(16)).foregroundStyle(Color.ink.opacity(0.75)).lineLimit(1)
                }
                .padding(.top, title).frame(maxWidth: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(book.title)
            // Only the cover is lifted. The whole top is so high that the menu lies on it on a closed iPhone Duo, and then a tap in the menu is lost.
            .contextMenu { BookMenu(library: library, book: book, ask: ask) } preview: { Cover(book: book).frame(width: 150).environment(library) }
            ReadButton(book: book, read: read).padding(.top, 22)
            if let state = library.state(of: book) { Text(state).font(.app(15, .subheadline)).foregroundStyle(Color.ink.opacity(0.75)).monospacedDigit().padding(.top, 12) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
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
    let ask: (BookAsk) -> Void

    var body: some View {
        // The largest letters need the whole width.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 34)) : AnyLayout(HStackLayout(alignment: .top, spacing: 22))
        layout {
            Button(action: open) { Cover(book: book).matchedTransitionSource(id: Step.book(book.id, from: nil), in: covers).frame(width: 132).ribbon(true) }.buttonStyle(CoverButton()).accessibilityLabel(book.title).contextMenu { BookMenu(library: library, book: book, ask: ask) }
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
        VStack(spacing: 10) {
            Button {
                if place?.isFinished == true { library.readAgain(book) }
                read()
            } label: {
                ZStack {
                    Text(place?.isFinished == true ? "Read again" : place?.isStarted == true ? "Continue" : "Read").opacity(isFetching ? 0 : 1)
                    if isFetching { ProgressView().tint(.ink) }
                }
            }
            .buttonStyle(StrongButton())
            .disabled(isFetching)
            if library.downloads[book.id] == .failed { Text(library.isOffline ? "Not on this phone" : "The book couldn’t be fetched").font(.app(15, .subheadline)).fontWeight(.medium) }
        }
    }
}
