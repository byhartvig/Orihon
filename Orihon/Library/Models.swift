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

    /// Only epubs can be opened so far.
    var isReadable: Bool { format == "epub" }
}

/// Where the reader is in a book. `place` is an epub CFI, the same text Audiobookshelf's other apps save.
nonisolated struct Place: Codable, Hashable, Sendable {
    var place: String?
    var fraction: Double
    var isFinished: Bool
    /// Milliseconds since 1970, as the server counts.
    var updatedAt: Double

    var isStarted: Bool { !isFinished && fraction > 0 }
}

/// A page the ribbon was pulled down on. It is known by its first words, since page numbers change with the size of the text.
struct Bookmark: Codable, Identifiable, Equatable {
    var location: String
    var fraction: Double
    var chapter: String
    var text: String

    var id: String { location }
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
        }
        var metadata: Metadata
        var coverPath: String?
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
            genres: m.genres ?? [], format: format.lowercased(), size: media.size ?? 0, addedAt: addedAt, updatedAt: updatedAt, hasCover: media.coverPath != nil
        )
    }
}

nonisolated struct MediaProgress: Decodable, Sendable {
    var libraryItemId: String
    var ebookLocation: String?
    var ebookProgress: Double?
    var isFinished: Bool?
    var lastUpdate: Double?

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
