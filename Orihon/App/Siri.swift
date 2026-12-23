import AppIntents
import CoreSpotlight

/// The books as Siri, Shortcuts and Spotlight know them.
nonisolated struct BookEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Book"
    static let defaultQuery = BookQuery()
    let id: String
    let title: String
    let author: String
    let about: String?

    init(_ book: Book) { (id, title, author, about) = (book.id, book.title, book.author, book.about) }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(author)") }
    var attributeSet: CSSearchableItemAttributeSet {
        let known = defaultAttributeSet
        known.title = title
        known.authorNames = [author]
        known.contentDescription = author
        return known
    }
}

nonisolated struct BookQuery: EntityStringQuery {
    @MainActor private var books: [Book] { Library.shared.books.filter(\.isReadable) }

    func entities(for ids: [String]) async throws -> [BookEntity] { await books.filter { ids.contains($0.id) }.map(BookEntity.init) }
    func entities(matching words: String) async throws -> [BookEntity] { await books.filter { book in words.split(separator: " ").allSatisfy { "\(book.title) \(book.author)".localizedStandardContains($0) } }.map(BookEntity.init) }
    /// What is being read comes first.
    func suggestedEntities() async throws -> [BookEntity] {
        await MainActor.run { books.sorted { (Library.shared.place(in: $0)?.updatedAt ?? 0) > (Library.shared.place(in: $1)?.updatedAt ?? 0) }.prefix(20).map(BookEntity.init) }
    }
}

struct OpenBook: OpenIntent {
    static let title: LocalizedStringResource = "Open a book"
    static let openAppWhenRun = true
    @Parameter(title: "Book") var target: BookEntity

    @MainActor func perform() async throws -> some IntentResult {
        Library.shared.wanted = target.id
        return .result()
    }
}

struct ContinueReading: AppIntent {
    static let title: LocalizedStringResource = "Continue reading"
    static let description = IntentDescription("Opens the book you are reading, at the page you left.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        Library.shared.wanted = Library.shared.current?.id
        return .result()
    }
}

struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ContinueReading(), phrases: ["Continue reading in \(.applicationName)", "Open my book in \(.applicationName)"], shortTitle: "Continue reading", systemImageName: "book")
        AppShortcut(intent: OpenBook(), phrases: ["Open \(\.$target) in \(.applicationName)", "Read \(\.$target) in \(.applicationName)"], shortTitle: "Open a book", systemImageName: "books.vertical")
    }
}
