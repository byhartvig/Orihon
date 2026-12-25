import SwiftUI

/// Something the books on the shelf have in common.
nonisolated enum Topic: Hashable, Identifiable, Sendable {
    case genre(String), series(String), author(String)

    var name: String { switch self { case .genre(let name), .series(let name), .author(let name): name } }
    var id: String {
        switch self {
        case .genre(let name): "genre \(name)"
        case .series(let name): "series \(name)"
        case .author(let name): "author \(name)"
        }
    }

    /// Authors stand by their last names.
    var sortName: String { if case .author(let name) = self { Book.lastFirst(name) } else { name } }

    func has(_ book: Book) -> Bool {
        switch self {
        case .genre(let name): book.genres.contains(name)
        case .series(let name): book.inSeries?.name == name
        case .author(let name): book.authors.contains(name)
        }
    }
}

extension Library {
    /// A series as its books follow each other, an author from the oldest book, and a genre by title.
    func books(on topic: Topic) -> [Book] {
        let found = books.filter { topic.has($0) }
        return switch topic {
        case .genre: found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .series: found.sorted { ($0.inSeries?.number ?? "").localizedStandardCompare($1.inSeries?.number ?? "") == .orderedAscending }
        case .author: found.sorted { (Self.first($0), $0.title) < (Self.first($1), $1.title) }
        }
    }

    private static func first(_ book: Book) -> String { book.firstPublished ?? book.year ?? "9999" }
}

/// What there is among the books, before anything is searched for: genres and series as pictures, and the authors.
struct ExploreView: View {
    @Environment(Library.self) private var library
    let covers: Namespace.ID
    let open: (Topic) -> Void
    /// The parts that are shown whole.
    @State private var whole: Set<String> = []

    /// A topic with the cover that stands for it, and how many books it has.
    private struct Found: Identifiable { let topic: Topic; let book: Book; let count: Int; var id: String { topic.id } }

    var body: some View {
        // Articles have the names of web pages for authors.
        let books = library.books.filter { $0.page == nil }
        let genres = found(books) { $0.genres.map(Topic.genre) }
        let series = found(books) { $0.inSeries.map { [Topic.series($0.name)] } ?? [] }
        let authors = found(books) { $0.authors.map(Topic.author) }
        VStack(alignment: .leading, spacing: 40) {
            part("Genres", genres, few: 6) { shown in tiles(shown) }
            part("Series", series, few: 4) { shown in tiles(shown) }
            part("Authors", authors, few: 8) { shown in VStack(spacing: 14) { ForEach(shown) { row($0) } } }
        }
    }

    /// Those with the most books first. No cover stands for two of them, as long as there are others.
    private func found(_ books: [Book], _ topics: (Book) -> [Topic]) -> [Found] {
        var all: [Topic: [Book]] = [:]
        for book in books { for topic in Set(topics(book)) { all[topic, default: []].append(book) } }
        var used: Set<Book.ID> = []
        // Those with the fewest to choose between choose first.
        let found = all.sorted { ($0.value.count, $0.key.name) < ($1.value.count, $1.key.name) }.compactMap { topic, books -> Found? in
            let own = books.filter(\.hasCover)
            guard let book = own.first(where: { !used.contains($0.id) }) ?? own.first ?? books.first else { return nil }
            used.insert(book.id)
            return Found(topic: topic, book: book, count: books.count)
        }
        return found.sorted { ($1.count, $0.topic.sortName) < ($0.count, $1.topic.sortName) }
    }

    @ViewBuilder private func part<Content: View>(_ name: LocalizedStringResource, _ all: [Found], few: Int, @ViewBuilder _ content: ([Found]) -> Content) -> some View {
        if !all.isEmpty {
            let id = name.key, isWhole = whole.contains(id)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(name).font(.app(18, .headline)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if all.count > few {
                        Button(isWhole ? "Show less" : "Show all") { withAnimation(.smooth) { if isWhole { whole.remove(id) } else { whole.insert(id) } } }
                            .font(.app(15, .subheadline)).foregroundStyle(Color.quiet).buttonStyle(.plain).frame(minHeight: 44)
                    }
                }
                .frame(minHeight: 44)
                content(isWhole ? all : Array(all.prefix(few)))
            }
        }
    }

    private func tiles(_ shown: [Found]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 240), spacing: 14)], spacing: 14) {
            ForEach(shown) { one in
                Button { open(one.topic) } label: { TopicTile(name: one.topic.name, book: one.book).matchedTransitionSource(id: Step.topic(one.topic), in: covers) }
                    .buttonStyle(CoverButton()).accessibilityLabel("\(one.topic.name), \(one.count) books")
            }
        }
    }

    private func row(_ one: Found) -> some View {
        Button { open(one.topic) } label: {
            HStack(spacing: 16) {
                Cover(book: one.book).frame(width: 40).matchedTransitionSource(id: Step.topic(one.topic), in: covers)
                Text(one.topic.name).font(.book(17)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(one.count, format: .number.locale(.app)).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("\(one.topic.name), \(one.count) books")
    }
}

/// The upper part of a cover, melting into the page where the name stands.
private struct TopicTile: View {
    @Environment(Library.self) private var library
    let name: String
    let book: Book
    @State private var sharp: UIImage?
    @State private var melted: UIImage?
    private static let shape: CGFloat = 1.3

    var body: some View {
        Color.surface
            .aspectRatio(Self.shape, contentMode: .fit)
            .overlay(alignment: .top) { if let image = sharp ?? Covers.shared.known(book) { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) } }
            .overlay { if let melted { Image(uiImage: melted).resizable().transition(.opacity) } }
            .overlay { LinearGradient(stops: [.init(color: .surface.opacity(0), location: 0.3), .init(color: .surface.opacity(0.7), location: 0.72), .init(color: .surface.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.book(18)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading).padding(14)
            }
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            .contentShape(.rect)
            .task(id: "\(book.id) \(book.updatedAt)") {
                guard let image = await Covers.shared.image(of: book, from: library) else { return }
                sharp = image
                let soft = await CoverFront.melt(image, tall: 1 / Self.shape, from: 0.18, to: 0.62)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { melted = soft } }
            }
    }
}

/// A page about more than one book, in the light of the first one's cover.
struct GlowPage<Head: View, Content: View>: View {
    let name: String
    let books: [Book]
    @ViewBuilder let head: Head
    @ViewBuilder let content: Content
    /// Whether the name has been rolled away, and stands in the bar instead.
    @State private var isPast = false

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            ScrollView {
                VStack(spacing: 0) {
                    if !books.isEmpty {
                        head
                        Text(name).font(.book(29, .title)).lineLimit(3).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                        Text(books.count == 1 ? "1 book" : "\(books.count) books").font(.app(16)).foregroundStyle(Color.ink.opacity(0.75)).padding(.top, 6)
                    }
                    content.padding(.top, 36)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24)
                // Reaches far up, so no edge of it is seen when the page is pulled down.
                .background(alignment: .top) {
                    if let first = books.first(where: \.hasCover) { CoverGlow(book: first, height: 760).frame(width: space.size.width).offset(x: (space.safe.trailing - space.safe.leading) / 2, y: -300) }
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 200 } action: { isPast = $1 }
        }
        .background(Color.page)
        .navigationTitle(isPast || books.isEmpty ? name : "").navigationBarTitleDisplayMode(.inline)
    }
}

/// All the books of a genre, a series or an author. An author's are told apart by their series.
struct TopicPage: View {
    @Environment(Library.self) private var library
    let topic: Topic
    let shown: Book.ID?
    let covers: Namespace.ID
    let open: (Book.ID) -> Void

    private struct Part: Identifiable { let name: String; let books: [Book]; var id: String { name } }

    var body: some View {
        let books = library.books(on: topic), parts = parts(books)
        GlowPage(name: topic.name, books: books) { Color.clear.frame(height: 28) } content: {
            VStack(alignment: .leading, spacing: 36) {
                ForEach(parts) { part in
                    VStack(alignment: .leading, spacing: 14) {
                        if parts.count > 1 {
                            Group { if part.name.isEmpty { Text("Other books") } else { Text(verbatim: part.name) } }
                                .font(.app(18, .headline)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                        }
                        BookGrid(books: part.books, shown: shown, covers: covers, from: topic.id, open: open)
                    }
                }
            }
        }
    }

    private func parts(_ books: [Book]) -> [Part] {
        guard case .author = topic else { return [Part(name: "", books: books)] }
        var names: [String] = []
        for book in books { if let name = book.inSeries?.name, !names.contains(name) { names.append(name) } }
        // One of a series alone isn't a series here.
        let series = names.map { name in Part(name: name, books: library.books(on: .series(name)).filter { topic.has($0) }) }.filter { $0.books.count > 1 }
        let inSeries = Set(series.flatMap { $0.books.map(\.id) }), others = books.filter { !inSeries.contains($0.id) }
        return series + (others.isEmpty ? [] : [Part(name: "", books: others)])
    }
}
