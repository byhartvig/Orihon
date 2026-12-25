import Foundation

/// The passages somebody has underlined in a book and what they wrote, as a file for one other person. No server is part of it, and the
/// file has nothing of the book but those passages. It may come from anyone, so it is only ever shown as text.
nonisolated struct Lent: Codable, Identifiable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        var text: String
        var note: String
        var chapter: String
        var fraction: Double
        /// Where it is in the borrower's own book, once it has been found there.
        var place: String?
    }
    var id: String
    var title: String
    var author: String
    /// Who has underlined them.
    var from: String
    var lines: [Line]

    static let ending = "orihonnotes"

    init(_ lines: [Underline], in book: Book, from name: String) {
        (id, title, author, from) = (UUID().uuidString, book.title, book.author, name)
        self.lines = Self.worthLending(lines).map { Line(text: $0.text, note: $0.note, chapter: $0.chapter, fraction: $0.isPlaced ? $0.fraction : 0) }
    }

    /// A word that was only looked up says nothing to somebody else.
    static func worthLending(_ lines: [Underline]) -> [Underline] { lines.filter { !$0.isWord || !$0.note.isEmpty } }

    /// Nil when it is something else.
    static func read(_ data: Data) -> Lent? {
        guard data.count < 5_000_000, var lent = try? JSONDecoder().decode(Lent.self, from: data), !lent.id.isEmpty, lent.id.count < 100, !lent.id.contains(":") else { return nil }
        lent.from = String(lent.from.prefix(60))
        lent.lines = lent.lines.prefix(2000).filter { !$0.text.isEmpty && $0.text.count < 5000 && $0.note.count < 20_000 && (0...1).contains($0.fraction) }.map { line in
            var line = line
            line.place = nil
            return line
        }
        return lent.lines.isEmpty ? nil : lent
    }

    private static let start = "lent:"
    /// As the reader looks for them in the book. What isn't found yet is known by a number.
    var unplaced: [Underline] {
        lines.indices.filter { lines[$0].place == nil }.map { index in
            Underline(place: "\(Self.start)\(id):\(index)", text: lines[index].text, before: "", after: "", chapter: "", fraction: lines[index].fraction / 1000)
        }
    }
    static func parts(of id: String) -> (lent: String, line: Int)? {
        let parts = id.split(separator: ":")
        guard id.hasPrefix(start), parts.count == 3, let line = Int(parts[2]) else { return nil }
        return (String(parts[1]), line)
    }

    var data: Data { get throws { try JSONEncoder().encode(self) } }
    var fileName: String { "\(NoteFiles.title(from.isEmpty ? title : "\(title), \(from)")).\(Self.ending)" }
}
