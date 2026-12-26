import Foundation

/// One book, as the app keeps it. The server's own shape is in `Item`.
nonisolated struct Book: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String?
    var author: String
    var series: String?
    var publisher: String?
    var year: String?
    var language: String?
    var about: String?
    var genres: [String]
    var format: String
    var size: Int64
    var addedAt: Double
    var updatedAt: Double
    var hasCover: Bool
    /// Nil from other servers, which don't tell when it was changed.
    var coverAt: Double?
    /// Counted by Bogreol, so it is known before the book has been opened.
    var pages: Int?
    /// What Bogreol has found out. Other servers don't have it.
    var firstPublished: String?
    var originalTitle: String?
    var isLookedUp: Bool?
    /// Where on the web it was, when it is an article.
    var page: String?

    var isPdf: Bool { format == "pdf" }
    /// Everything foliate or PDFKit can open.
    var isReadable: Bool { ["epub", "mobi", "azw3", "fb2", "cbz", "pdf"].contains(format) }
    /// A book on paper. It is only known here, by the words underlined in it.
    var isPaper: Bool { format == "paper" }
    /// Its file is only on this phone.
    var isHere: Bool { Self.isHere(id) }
    static func isHere(_ id: ID) -> Bool { id.hasPrefix("here-") }
    var isOnServer: Bool { !isPaper && !isHere }

    /// The server separates them by commas.
    var authors: [String] { author.components(separatedBy: ", ").filter { !$0.isEmpty } }

    /// By the last name first, as on a shelf in a library.
    var sortedAuthor: String { authors.map(Self.lastFirst).joined(separator: ", ") }
    /// The same as the server's `lastFirst`, so the shelf is in the same order on the web.
    static func lastFirst(_ name: String) -> String {
        let parts = name.split(separator: " ")
        return parts.count > 1 ? "\(parts.last!), \(parts.dropLast().joined(separator: " "))" : name
    }

    /// The server writes "Dune #2".
    var inSeries: (name: String, number: String)? {
        guard let series else { return nil }
        guard let sign = series.range(of: " #") else { return (series, "") }
        // The first is enough when it is in more than one.
        return (String(series[..<sign.lowerBound]), String(series[sign.upperBound...].prefix { $0 != "," }))
    }
}

/// A book with the words that were searched for.
nonisolated struct FoundBook: Decodable, Identifiable, Sendable {
    struct Place: Codable, Hashable, Sendable {
        /// The part of the book, as foliate counts them.
        var section: Int
        var label: String
        var before: String
        var match: String
        var after: String
    }
    var id: Book.ID
    /// How many places there are besides these.
    var more: Int
    var places: [Place]
}

/// A part of what is written in a book, for the server to find words in.
nonisolated struct BookText: Codable, Sendable {
    /// As foliate counts them, or the page of a pdf, from 0.
    var section: Int
    var label: String
    var text: String
}

/// What can be corrected about a book.
nonisolated struct BookDetails: Equatable, Sendable {
    var title: String
    /// Several are separated by commas.
    var author: String
    var series: String
    var number: String
    var about: String

    init(_ book: Book) {
        (title, author, about) = (book.title, book.author, book.about ?? "")
        (series, number) = (book.inSeries?.name ?? "", book.inSeries?.number ?? "")
    }
}

/// The lines and notes of a book as text, to keep or send somewhere else. The same as Bogreol's web page makes.
nonisolated func notesText(of book: Book, _ lines: [Underline], _ closings: [Closing] = []) -> String {
    var chapter = "", text = "# \(book.title)\n\n\(book.author)\n"
    for closing in closings where !closing.text.isEmpty { text += "\n\(closing.text)\n" }
    for line in lines {
        if !line.chapter.isEmpty, line.chapter != chapter {
            chapter = line.chapter
            text += "\n## \(chapter)\n"
        }
        text += "\n> \(line.text)\n"
        if !line.note.isEmpty { text += "\n\(line.note)\n" }
    }
    return text
}

/// A collection of books. The server keeps it, so it is the same on every device.
nonisolated struct Folder: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var books: [String]
}

/// One time of reading, without long breaks. The server keeps them, so a whole year can be told of when it is over.
nonisolated struct Sitting: Codable, Hashable, Sendable {
    var id: String
    var book: String
    /// Milliseconds since 1970, as the server counts.
    var startedAt: Double
    var seconds: Int
    var pages: Int
}

/// What the reader wrote when the book was over, one for each time it was read.
nonisolated struct Closing: Codable, Equatable, Sendable {
    var text: String
    /// In milliseconds since 1970.
    var at: Double
}

/// One time a book was read, as Bogreol tells of it. The one that goes on now isn't finished.
nonisolated struct ReadTime: Codable, Equatable, Sendable {
    var beganAt: Double?
    var finishedAt: Double?
    var days: Int
    var seconds: Int

    /// When and for how long. Nil when too little of it was here to tell of.
    var told: String? {
        guard let beganAt, seconds >= 600 else { return nil }
        let from = Date(timeIntervalSince1970: beganAt / 1000), to = max(from + 1, finishedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now)
        return "\((from..<to).formatted(Date.IntervalFormatStyle(date: .long, time: .omitted, locale: .app))) · \(Pace.text(Double(seconds) / 60))"
    }
}

/// What was read in a year, as Bogreol adds it up.
nonisolated struct ReadingYear: Codable, Equatable, Sendable {
    struct Read: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var title: String
        var author: String
        var seconds: Int
        var finishedAt: Double?
    }
    var year: Int
    /// The newest first.
    var years: [Int]
    /// Days are written as 2027-01-31.
    var today: String
    var seconds: Int
    var pages: Int
    var finished: Int
    var days: [String: Int]
    var books: [Read]
}

/// Where the reader is in a book. `place` is an epub CFI, the same text Audiobookshelf's other apps save.
nonisolated struct Place: Codable, Hashable, Sendable {
    var place: String?
    var fraction: Double
    var isFinished: Bool
    /// Milliseconds since 1970, as the server counts.
    var updatedAt: Double
    /// It was finished before, and is being read once more. Without this the server takes the end for a mistake.
    var again: Bool?

    var isStarted: Bool { !isFinished && fraction > 0 }
    /// After two weeks one has forgotten what was going on.
    var isLongAgo: Bool { isStarted && updatedAt < (Date.now.timeIntervalSince1970 - 14 * 86400) * 1000 }
}

/// A page the ribbon was pulled down on. It is known by its first words, since page numbers change with the size of the text.
nonisolated struct Bookmark: Codable, Identifiable, Equatable, Sendable {
    var location: String
    var fraction: Double
    var chapter: String
    var text: String

    var id: String { location }
}

/// Words the reader has drawn a line under, and what came of it.
nonisolated struct Underline: Codable, Identifiable, Equatable, Sendable {
    /// Where it is in the book. Also what it is known by.
    var place: String
    var text: String
    /// The text around it, for looking it up.
    var before: String
    var after: String
    var chapter: String
    /// How far into the book it is. On paper that isn't known, and it is when the line was drawn.
    var fraction: Double
    /// In milliseconds since 1970.
    var madeAt: Double?
    var note = ""
    var answer: Answer?
    var id: String { place }
    /// A word or a name rather than a passage. These become a list of words by themselves.
    var isWord: Bool {
        // Chinese, Japanese and Thai are written without spaces, so there it goes by the length.
        let isUnspaced = text.unicodeScalars.contains { $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) || (0x0E00...0x0E7F).contains($0.value) }
        return text.count < (isUnspaced ? 9 : 40) && text.split(whereSeparator: \.isWhitespace).count < 3
    }
}

/// Those from a Kindle only have their words, until the book is opened and they are found there.
nonisolated extension Underline {
    private static let unplaced = "words:"
    var isPlaced: Bool { !place.hasPrefix(Self.unplaced) }

    /// How far into the book the Kindle counted, until it is found.
    var counted: Int { Int((fraction * 1e9).rounded()) }

    init(_ clipping: Clipping) {
        self.init(place: Self.unplaced + clipping.text, text: clipping.text, before: "", after: "", chapter: "", fraction: Double(clipping.from) / 1e9, madeAt: Date.now.timeIntervalSince1970 * 1000, note: clipping.note)
    }
}

/// What was found out about a passage. A sentence points to its sources, counted from 0.
nonisolated struct Answer: Codable, Equatable, Sendable {
    struct Sentence: Codable, Equatable, Sendable { var text: String; var sources: [Int] }
    struct Source: Codable, Equatable, Sendable { var name: String; var url: String }
    var sentences: [Sentence]
    var sources: [Source]
}

/// A library item as an Audiobookshelf server sends it.
nonisolated struct Item: Decodable, Sendable {
    struct Media: Decodable, Sendable {
        struct Metadata: Decodable, Sendable {
            var title: String?
            var subtitle: String?
            var authorName: String?
            var seriesName: String?
            var publisher: String?
            var publishedYear: String?
            var language: String?
            var description: String?
            var genres: [String]?
            var firstPublished: String?
            var originalTitle: String?
            var lookedUpAt: Double?
            var page: String?
        }
        var metadata: Metadata
        var coverPath: String?
        /// Only from Bogreol.
        var coverAt: Double?
        var pages: Int?
        var ebookFormat: String?
        var size: Int64?
    }
    var id: String
    var addedAt: Double
    var updatedAt: Double
    var media: Media

    /// Nil for an audiobook without an ebook.
    var book: Book? {
        guard let format = media.ebookFormat else { return nil }
        let m = media.metadata
        func text(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        return Book(
            id: id, title: text(m.title) ?? "–", subtitle: text(m.subtitle), author: m.authorName ?? "", series: text(m.seriesName),
            publisher: text(m.publisher), year: text(m.publishedYear), language: text(m.language), about: text(m.description).map(plainText),
            genres: m.genres ?? [], format: format.lowercased(), size: media.size ?? 0, addedAt: addedAt, updatedAt: updatedAt, hasCover: media.coverPath != nil, coverAt: media.coverAt, pages: media.pages,
            firstPublished: text(m.firstPublished), originalTitle: text(m.originalTitle), isLookedUp: m.lookedUpAt != nil, page: text(m.page)
        )
    }
}

nonisolated struct MediaProgress: Decodable, Sendable {
    var libraryItemId: String
    var ebookLocation: String?
    var ebookProgress: Double?
    var isFinished: Bool?
    var lastUpdate: Double?
    var again: Bool?

    /// It was a mistake that it was finished, and not that it is read once more.
    var isUnread: Bool { isFinished != true && ebookLocation == nil && again != true }
    var place: Place { Place(place: ebookLocation, fraction: ebookProgress ?? 0, isFinished: isFinished ?? false, updatedAt: lastUpdate ?? 0) }
}

/// Descriptions come as simple HTML. Only the text and its paragraphs are kept.
nonisolated func plainText(_ html: String) -> String {
    var text = html.replacing(/\s+/, with: " ")
    text = text.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n")
    text = text.replacing(/<\/(p|div|li|h\d)>/.ignoresCase(), with: "\n\n")
    text = text.replacing(/<[^>]*>/, with: "")
    text = text.replacing(/&#(x?)([0-9a-f]{1,6});/.ignoresCase()) { match in
        UInt32(match.2, radix: match.1.isEmpty ? 10 : 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
    }
    for (name, character) in ["nbsp": " ", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”", "ndash": "–", "mdash": "—", "hellip": "…"] {
        text = text.replacing("&\(name);", with: character)
    }
    // Last, so "&amp;lt;" becomes the text "&lt;" and not "<".
    text = text.replacing("&amp;", with: "&")
    return text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        .replacing(/\n{3,}/, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
}
