import Foundation

/// What was underlined on a Kindle. It keeps everything in one file, "My Clippings.txt", in the language it was set to.
/// Bogreol's page has the same in `clippings.js`.
nonisolated struct Clipping: Equatable, Sendable {
    var title: String
    var author: String
    var text: String
    var note = ""
    /// Counted in the Kindle's own way. Only good for the order.
    var from: Int
    var to: Int

    private func isAt(_ other: Clipping) -> Bool { title == other.title && from <= other.to && to >= other.from }

    /// Each passage, in the order they were made. A note that isn't at one has no text. Empty for any other text.
    static func read(_ file: String) -> [Clipping] {
        var all: [Clipping] = [], notes: [Clipping] = []
        let text = file.replacing("\r\n", with: "\n").replacing("\u{FEFF}", with: "")
        guard text.contains("\n==========") else { return [] }
        for entry in text.split(separator: #/\n=+(?:\n|$)/#) {
            let lines = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
            // A bookmark has no words.
            let passage = lines.dropFirst(2).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard lines.count > 2, !passage.isEmpty, case let about = lines[1].trimmingCharacters(in: .whitespaces), about.hasPrefix("-") else { continue }
            let head = String(lines[0]), named = head.wholeMatch(of: #/(.*?)\s*\(([^()]*(?:\([^()]*\)[^()]*)*)\)\s*/#)
            // "… on page 7 | Location 123-125 | Added on …": the last numbers before the day.
            let place = about.split(separator: "|").dropLast().last.flatMap { $0.firstMatch(of: #/(\d+)(?:\s*-\s*(\d+))?\D*$/#) }
            let first = place.map { String($0.1) } ?? "0", last = place?.2.map(String.init) ?? first
            var own = Clipping(title: named.map { String($0.1) } ?? head.trimmingCharacters(in: .whitespaces), author: named.map { String($0.2) } ?? "", text: passage, from: Int(first) ?? 0, to: Int(last) ?? 0)
            // A long passage may be written as 1234-38.
            if own.to < own.from { own.to = Int(first.dropLast(last.count) + last) ?? own.from }
            if isNote(about) {
                notes.append(own)
                continue
            }
            // One that was made longer or shorter is there twice.
            let bare = words(passage)
            if let again = all.firstIndex(where: { $0.isAt(own) && (words($0.text).contains(bare) || bare.contains(words($0.text))) }) { all.remove(at: again) }
            all.append(own)
        }
        // A note may be written before its passage gets its last form.
        var alone: [Clipping] = []
        for var note in notes {
            if let line = all.lastIndex(where: { $0.isAt(note) }) {
                all[line].note = note.text
            } else {
                (note.text, note.note) = ("", note.text)
                alone.append(note)
            }
        }
        return all + alone
    }

    private static let noted: Set = ["note", "notiz", "nota", "notat", "notatet", "anteckning", "notitie", "muistiinpano", "メモ", "笔记", "筆記"]
    /// Said in one of the first words: "Your Note on page 5".
    private static func isNote(_ about: String) -> Bool {
        words(String(about.prefix { $0 != "|" })).split(separator: " ").prefix(4).contains { word in noted.contains { $0.allSatisfy(\.isASCII) ? word == $0 : word.contains($0) } }
    }

    static func words(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// The book on the shelf that it is from.
    func book(among books: [Book]) -> Book? {
        func short(_ text: String) -> String { Self.words(String(text.prefix { !":([;".contains($0) })) }
        let name = short(title), family = Set(Self.words(author).split(separator: " ").filter { $0.count > 2 })
        let alike = books.filter { short($0.title) == name || Self.words($0.title) == Self.words(title) }
        return alike.first { Self.words($0.author).split(separator: " ").contains(where: family.contains) }
            ?? (alike.count == 1 && (family.isEmpty || alike[0].author.isEmpty) ? alike[0] : nil)
    }
}
