import SwiftUI

/// Something in a book, shown on its page without opening the book. One can turn the pages, and the place one has come to in the book
/// stays where it is, unless one chooses to read on from here.
struct Peek: Identifiable, Equatable {
    enum What: Equatable {
        /// Words the server found.
        case words(FoundBook.Place)
        /// All the places where some words are, to choose from. The first of them is known already.
        case all(String, FoundBook.Place)
        /// Something the reader has underlined.
        case line(Underline)
    }
    typealias Spot = (book: Book.ID, place: FoundBook.Place)
    let book: Book
    let what: What
    var id: String {
        switch what {
        case .words(let words): "\(book.id) \(words.section) \(words.before)\(words.match)\(words.after)"
        case .all(let text, _): "\(book.id) all \(text)"
        case .line(let line): "\(book.id) \(line.id)"
        }
    }

    init(book: Book, words: FoundBook.Place) { (self.book, what) = (book, .words(words)) }
    init(book: Book, every text: String, first: FoundBook.Place) { (self.book, what) = (book, .all(text, first)) }
    init(book: Book, line: Underline) { (self.book, what) = (book, .line(line)) }

    /// A pdf can only be opened at a line that has its page.
    static func isPossible(_ line: Underline, in book: Book) -> Bool { book.isReadable && (line.isPlaced || !book.isPdf) }
}

struct PeekView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var system
    @AppStorage("look") private var look = PageLook()
    @AppStorage("pdf-paper") private var choice = Paper.auto
    let peek: Peek
    /// Goes to the page that is shown, and opens the book there.
    let read: (Place) -> Void
    /// Nil until it is known whether the book could be fetched.
    @State private var isHere: Bool?
    @State private var isReady = false
    @State private var place: Place?
    /// All the places the words are, over the page. Nil when there is only the one.
    @State private var places: ReaderPage.Found?
    @State private var isChoosing = false
    /// The place that was chosen among them.
    @State private var chosen: String?
    @State private var isMissing = false

    private var print: Paper.Print { peek.book.isPdf ? choice.print(system) : look.paper.print(system) }

    var body: some View {
        NavigationStack {
            // The button has a place of its own below the page. Over it, the page would get the press.
            VStack(spacing: 0) {
                ZStack {
                    if isHere == true {
                        Group {
                            if peek.book.isPdf { PdfPeek(peek: peek, print: print, chosen: chosen, isReady: $isReady, place: $place, places: $places) } else { PagePeek(peek: peek, look: look, chosen: chosen, isReady: $isReady, place: $place, places: $places, isMissing: $isMissing) }
                        }
                        .opacity(isReady ? 1 : 0)
                    }
                    if !isReady, !isChoosing { found.transition(.opacity) }
                    if isChoosing, let places {
                        FoundList(found: places, wanted: places.words) { target in
                            chosen = target
                            withAnimation(.easeOut(duration: 0.25)) { isChoosing = false }
                        }
                        .modifier(LikePhone(system: system)).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Read from here") { if let place { read(place) } }
                    .buttonStyle(StrongButton()).disabled(place == nil || isChoosing).opacity(isReady && !isChoosing ? 1 : 0).padding(.vertical, 12)
            }
            // PDFKit draws its pages on plain paper.
            .background { if peek.book.isPdf { Color(hex: print.background).ignoresSafeArea() } else { PaperView(print: print).ignoresSafeArea() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .principal) { Text(peek.book.title).font(.app(15, .subheadline)).fontWeight(.semibold).lineLimit(1) }
                if places != nil, !isChoosing { ToolbarItem(placement: .topBarTrailing) { Button("All the places", systemImage: "list.bullet") { withAnimation(.easeOut(duration: 0.25)) { isChoosing = true } } } }
            }
            .toolbarColorScheme(print.isDark ? .dark : .light, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(Color(hex: print.text)).tint(Color(hex: print.text))
        .environment(\.colorScheme, print.isDark ? .dark : .light)
        .presentationDetents([.fraction(0.86)])
        .task { isHere = await library.fetch(peek.book) }
        .onChange(of: places == nil) { if places != nil { isChoosing = true } }
        .alert("The passage wasn’t found in this book", isPresented: $isMissing) { Button("OK") {} }
    }

    /// What was found, until its page is there.
    private var found: some View {
        VStack(spacing: 20) {
            switch peek.what {
            case .words(let words): Text("\(Text(verbatim: words.before))\(Text(verbatim: words.match).bold())\(Text(verbatim: words.after))").font(.book(20)).lineSpacing(7)
            case .line(let line): Text(verbatim: line.text).font(.book(20)).lineSpacing(7).lineLimit(12)
            case .all: if isHere != false { ProgressView() }
            }
            if isHere == false { Text("The book couldn’t be fetched").font(.app(15, .subheadline)).fontWeight(.medium) }
        }
        .padding(.horizontal, 36).frame(maxWidth: 520)
    }
}

/// The page of a book whose words are set by the reader. Nothing listens to where it is but this, so nothing is saved.
private struct PagePeek: View {
    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var system
    let peek: Peek
    let look: PageLook
    let chosen: String?
    @Binding var isReady: Bool
    @Binding var place: Place?
    @Binding var places: ReaderPage.Found?
    @Binding var isMissing: Bool
    @State private var page: ReaderPage

    init(peek: Peek, look: PageLook, chosen: String?, isReady: Binding<Bool>, place: Binding<Place?>, places: Binding<ReaderPage.Found?>, isMissing: Binding<Bool>) {
        // The pages follow the finger here, however they are turned in the book itself.
        var look = look
        (look.turning, look.guide) = (.slide, .off)
        (self.peek, self.look, self.chosen, _isReady, _place, _places, _isMissing) = (peek, look, chosen, isReady, place, places, isMissing)
        _page = State(initialValue: ReaderPage(book: Library.file(of: peek.book), isPeek: true))
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = PageFrame(top: 12, bottom: 12, left: 0, right: 0, columns: 1, gap: (30 / max(1, proxy.size.width) * 1000).rounded() / 10)
            ReaderWebView(page: page)
                .onChange(of: frame, initial: true) {
                    page.open(at: nil, bookmarks: [], lines: library.lines(in: peek.book).filter(\.isPlaced).map(\.id), frame: frame, look: look, scheme: system)
                    page.setFrame(frame)
                }
        }
        .overlay { if page.problem != nil { ContentUnavailableView("The book couldn’t be opened", systemImage: "book.closed") } }
        .onChange(of: page.problem) { if page.problem != nil { isReady = true } }
        .task(id: page.isOpen) {
            guard page.isOpen else { return }
            switch peek.what {
            case .words(let words): await page.show(words)
            case .line(let line): isMissing = await !page.show(line)
            case .all(let text, _): return page.find(text)
            }
            withAnimation(.easeOut(duration: 0.25)) { isReady = true }
        }
        .onChange(of: page.found) { _, found in
            guard case .all(_, let first) = peek.what else { return }
            // The server also finds words that aren't next to each other.
            if found.isDone, found.chapters.isEmpty, found.words != first.match { page.find(first.match) } else { places = found }
        }
        .task(id: chosen) {
            guard let chosen else { return }
            await page.arrive(at: chosen)
            withAnimation(.easeOut(duration: 0.25)) { isReady = true }
        }
        .onChange(of: isReady ? page.position : nil) { _, now in
            guard let now else { return }
            place = Place(place: now.location, fraction: now.fraction, isFinished: false, updatedAt: 0)
        }
        .onDisappear { page.letGo() }
    }
}

private struct PdfPeek: View {
    @Environment(Library.self) private var library
    let peek: Peek
    let print: Paper.Print
    let chosen: String?
    @Binding var isReady: Bool
    @Binding var place: Place?
    @Binding var places: ReaderPage.Found?
    @State private var paper = PdfPaper()

    var body: some View {
        PdfPages(paper: paper)
            .overlay { if paper.isMissing { ContentUnavailableView("The book couldn’t be opened", systemImage: "doc") } }
            .onAppear {
                paper.print(on: print)
                let page = switch peek.what {
                case .words(let words), .all(_, let words): words.section + 1
                case .line(let line): PdfPlace(line.place)?.page ?? 1
                }
                paper.open(Library.file(of: peek.book), at: page, or: 0)
                paper.draw(library.lines(in: peek.book))
                if case .words(let words) = peek.what { paper.show(words) }
                if case .all = peek.what { return }
                withAnimation(.easeOut(duration: 0.25)) { isReady = true }
            }
            .onChange(of: paper.page, initial: true) { _, page in
                if page > 0, paper.count > 0 { place = Place(place: "\(page)", fraction: Double(page) / Double(paper.count), isFinished: false, updatedAt: 0) }
            }
            .task {
                guard case .all(let text, let first) = peek.what else { return }
                let file = Library.file(of: peek.book)
                var hits = await PdfText.places(of: text, in: file)
                if hits.isEmpty { hits = await PdfText.places(of: first.match, in: file) }
                if !Task.isCancelled { places = ReaderPage.Found(text, hits) }
            }
            .onChange(of: chosen) {
                guard let place = chosen.flatMap({ PdfPlace($0) }) else { return }
                paper.show(place)
                withAnimation(.easeOut(duration: 0.25)) { isReady = true }
            }
            .onDisappear { paper.letGo() }
    }
}

extension ReaderPage.Found {
    /// In a pdf, page by page.
    init(_ words: String, _ hits: [PdfText.Hit]) {
        self.init(words: words, isDone: true)
        for hit in hits {
            let label = String(localized: "Page \(hit.place.page)")
            if chapters.last?.label != label { chapters.append(.init(id: chapters.count, label: label, places: [])) }
            let last = chapters.count - 1
            chapters[last].places.append(.init(id: last * 1000 + chapters[last].places.count, target: hit.place.text, before: hit.before, match: hit.match, after: hit.after))
        }
    }
}

/// Where some words are in a book, chapter by chapter.
struct FoundList: View {
    let found: ReaderPage.Found
    /// What is searched for. Until the search has begun, `found` is of something else.
    let wanted: String
    let choose: (String) -> Void

    var body: some View {
        List {
            ForEach(found.chapters) { chapter in
                Section {
                    ForEach(chapter.places) { place in
                        Button { choose(place.target) } label: { Text(place.text).font(.book(16)).lineSpacing(3).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                            .buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                } header: {
                    Text(chapter.label.isEmpty ? String(localized: "Untitled") : chapter.label).font(.app(13, .footnote)).foregroundStyle(Color.quiet)
                }
            }
        }
        .listStyle(.plain).onPaper()
        .overlay {
            if found.chapters.isEmpty { if found.isDone, found.words == wanted { ContentUnavailableView.search(text: wanted) } else { ProgressView() } }
        }
    }
}
