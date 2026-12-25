import Foundation

/// Tells which book a printed page is from, and where. A few words from here and there on the page are looked for in all the books, and
/// two that are found at the same place settle it. A single one may be read wrong, or be quoted in another book.
nonisolated struct PageFinder {
    /// Nil when there isn't enough on the page.
    let phrases: [String]
    /// How far down the page each of them stands.
    private let rows: [Int]
    private var hits: [(phrase: Int, book: String, place: FoundBook.Place)] = []

    init?(_ opening: PageMaker.Opening) {
        // With two pages in the picture it is the one with the most on it.
        guard let sheet = opening.sheets.max(by: { $0.lines.joined().count < $1.lines.joined().count }) else { return nil }
        let all = sheet.lines.compactMap { Self.phrase($0.map(\.text)) }
        guard all.count > 1 else { return nil }
        // Far apart, so a spot of bad light doesn't take them all. The first are the first and the one in the middle.
        let step = max(1, Double(all.count) / 8), few = stride(from: 0, to: Double(all.count), by: step).map { Int($0) }
        rows = few.indices.filter { $0 % 4 == 0 }.map { few[$0] } + few.indices.filter { $0 % 4 == 2 }.map { few[$0] } + few.indices.filter { $0 % 2 == 1 }.map { few[$0] }
        phrases = rows.map { all[$0] }
    }

    /// Some words in a row. Those at the ends of a line may be only half a word.
    static func phrase(_ line: [String]) -> String? {
        let words = line.dropFirst().dropLast().prefix(6)
        guard words.count > 3, words.joined().filter(\.isLetter).count > 14 else { return nil }
        return words.joined(separator: " ").filter { !"\"“”„«»".contains($0) }
    }

    /// What the server found for one of the phrases. Answers when that settles it.
    mutating func see(_ found: [FoundBook], for phrase: Int) -> Peek.Spot? {
        for book in found { for place in book.places { hits.append((phrase, book.id, place)) } }
        for hit in hits where Set(hits.filter { $0.book == hit.book && $0.place.section == hit.place.section }.map(\.phrase)).count > 1 { return top(hit.book, hit.place.section) }
        return nil
    }

    /// When no two agreed: the only place there was, if there was only one.
    var only: Peek.Spot? {
        guard let first = hits.first, hits.allSatisfy({ $0.book == first.book && $0.place.section == first.place.section }) else { return nil }
        return top(first.book, first.place.section)
    }

    /// The phrase that stands highest on the page is the one to show.
    private func top(_ book: String, _ section: Int) -> Peek.Spot? {
        hits.filter { $0.book == book && $0.place.section == section }.min { rows[$0.phrase] < rows[$1.phrase] }.map { ($0.book, $0.place) }
    }
}
