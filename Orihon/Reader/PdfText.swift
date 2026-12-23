import PDFKit

/// What is written in a pdf, for the server to find words in, and where the words it finds are.
nonisolated enum PdfText {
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
        func plain(_ text: String) -> [Character] { text.filter { $0.isLetter || $0.isNumber }.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).map(\.self) }
        let (before, match) = (plain(words.before), plain(words.match))
        guard !match.isEmpty else { return nil }
        // Each letter with where it is. A few letters become two.
        var (whole, places): ([Character], [String.Index]) = ([], [])
        for index in text.indices where text[index].isLetter || text[index].isNumber {
            for letter in plain(String(text[index])) {
                whole.append(letter)
                places.append(index)
            }
        }
        let around = before + match + plain(words.after)
        guard let first = whole.firstRange(of: around).map({ $0.lowerBound + before.count }) ?? whole.firstRange(of: match)?.lowerBound else { return nil }
        return NSRange(places[first]..<text.index(after: places[first + match.count - 1]), in: text)
    }
}
