import PDFKit

/// What is written in a pdf, for the server to find words in, and where the words it finds are.
nonisolated enum PdfText {
    struct Hit: Sendable { var place: PdfPlace; var before, match, after: String }

    /// Everywhere some words are, page by page. Not more than one cares to look through.
    @concurrent static func places(of words: String, in file: URL) async -> [Hit] {
        let wanted = plain(words)
        guard wanted.count > 1, let document = PDFDocument(url: file) else { return [] }
        var hits: [Hit] = []
        for index in 0..<document.pageCount where hits.count < 200 {
            if Task.isCancelled { return [] }
            hits += autoreleasepool { Self.hits(wanted, in: document.page(at: index)?.string ?? "", page: index + 1) }
        }
        return Array(hits.prefix(200))
    }

    static func hits(_ wanted: [Character], in text: String, page: Int) -> [Hit] {
        let (whole, places) = spread(text)
        var hits: [Hit] = [], from = 0
        while from + wanted.count <= whole.count, let found = whole[from...].firstRange(of: wanted) {
            from = found.upperBound
            let first = places[found.lowerBound], end = text.index(after: places[found.upperBound - 1])
            // "Ear" isn't in "Tears", but words may go on after what was written.
            if first > text.startIndex, text[text.index(before: first)].isLetter, text[first].isASCII { continue }
            let before = PdfPaper.oneLine(String(text[..<first].suffix(70))), after = PdfPaper.oneLine(String(text[end...].prefix(110)))
            let isApart = first > text.startIndex && text[text.index(before: first)].isWhitespace, goesOn = end < text.endIndex && text[end].isWhitespace
            hits.append(Hit(place: PdfPlace(page: page, letters: NSRange(first..<end, in: text)), before: before + (isApart ? " " : ""), match: PdfPaper.oneLine(String(text[first..<end])), after: (goesOn ? " " : "") + after))
        }
        return hits
    }

    private static func plain(_ text: String) -> [Character] { text.filter { $0.isLetter || $0.isNumber }.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).map(\.self) }

    /// Each letter with where it is. A few letters become two.
    private static func spread(_ text: String) -> (letters: [Character], places: [String.Index]) {
        var (whole, places): ([Character], [String.Index]) = ([], [])
        for index in text.indices where text[index].isLetter || text[index].isNumber {
            for letter in plain(String(text[index])) {
                whole.append(letter)
                places.append(index)
            }
        }
        return (whole, places)
    }

    @concurrent static func parts(of file: URL) async -> [BookText]? {
        guard let document = PDFDocument(url: file) else { return nil }
        var parts: [BookText] = []
        for index in 0..<document.pageCount {
            if Task.isCancelled { return nil }
            let text = autoreleasepool { PdfPaper.oneLine(document.page(at: index)?.string ?? "") }
            // The same label as Bogreol's web page gives.
            if !text.isEmpty { parts.append(BookText(section: index, label: "Page \(index + 1)", text: text)) }
        }
        return parts
    }

    /// Only letters and numbers count, since a word may be divided at the end of a line. The same as `lettersOf` in `web/find.js`.
    static func letters(of words: FoundBook.Place, in text: String) -> NSRange? {
        let (before, match) = (plain(words.before), plain(words.match))
        guard !match.isEmpty else { return nil }
        let (whole, places) = spread(text)
        let around = before + match + plain(words.after)
        guard let first = whole.firstRange(of: around).map({ $0.lowerBound + before.count }) ?? whole.firstRange(of: match)?.lowerBound else { return nil }
        return NSRange(places[first]..<text.index(after: places[first + match.count - 1]), in: text)
    }
}
