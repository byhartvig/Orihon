import Foundation

/// A word where the camera saw it. Places are parts of the picture's width, from its top left corner, also downwards.
nonisolated struct SeenWord: Sendable, Equatable {
    var text: String
    /// The ends of its lower edge, which leans when the page does.
    var start: CGPoint
    var end: CGPoint
    var height: CGFloat
}

/// What is printed on one page, as it is read.
nonisolated struct ScannedPage: Codable, Sendable, Equatable {
    struct Part: Codable, Sendable, Equatable {
        var text: String
        var isHeading = false
        /// Set in from the edge or below a gap. The first on a page that isn't goes on from the page before.
        var isNew = true
    }

    /// The number printed on it.
    var number: Int?
    /// A line by itself above the text. In most books it is the name of the book or the chapter, on every page.
    var header: String?
    var parts: [Part] = []
    /// The last line reaches the edge, so the paragraph may go on overleaf.
    var goesOn = false

    var words: Set<String> { Set(parts.flatMap { Self.words($0.text) }) }

    /// Every two words in a row. Two pages of a book have many words in common, but hardly any of these.
    var pairs: Set<String> {
        let words = Self.words(parts.map(\.text).joined(separator: " "))
        return words.count < 2 ? Set(words) : Set(zip(words, words.dropFirst()).map { "\($0) \($1)" })
    }

    /// The same page read again, perhaps not as well. A very short one must be just as short again: its few words may be on another page too.
    static func isSame(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let common = Double(a.intersection(b).count), few = min(a.count, b.count)
        return few >= 25 ? common > Double(few) * 0.5 : common > Double(max(a.count, b.count)) * 0.6
    }

    static func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// 0 when two pages have no words in common, and 1 when they have the same.
    static func likeness(_ a: Set<String>, _ b: Set<String>) -> Double { a.isEmpty || b.isEmpty ? 0 : Double(a.intersection(b).count) / Double(min(a.count, b.count)) }
}

/// Makes pages of the lines found in a picture: which words are on which page, where a paragraph begins, and what is only a page number.
nonisolated enum PageMaker {
    typealias Line = [SeenWord]
    struct Sheet: Sendable { var page: ScannedPage; var lines: [Line] }
    struct Opening: Sendable {
        var sheets: [Sheet] = []
        /// The page beside the only one with words on it was there too, and was empty: before it, or after it.
        var emptyBefore = false, emptyAfter = false
        /// Words are cut off at the edge of the picture.
        var isCut = false
        var places: [Place] = []
    }
    /// Where a page is in the picture, with some room around it. A page beside it may look in at the corners.
    struct Place: Sendable {
        var frame: CGRect
        fileprivate var lean: Double, across: ClosedRange<CGFloat>

        fileprivate func holds(_ word: SeenWord) -> Bool {
            let middle = CGPoint(x: (word.start.x + word.end.x) / 2, y: (word.start.y + word.end.y - word.height) / 2)
            return frame.contains(middle) && across.contains(turned(middle, -lean).x)
        }
    }

    /// `tall` is the height of the picture in parts of its width.
    static func read(_ lines: [Line], tall: CGFloat) -> Opening {
        let lines = lines.filter { !$0.isEmpty }
        // The lines are given back where they were in the picture.
        let lean = lean(lines), found = apart(turned(lines, -lean)), halves = found.halves.map { turned($0, lean) }
        var opening = Opening()
        // Half a page beside a whole one is only the neighbour looking in.
        let whole = halves.filter { !isCut($0, tall: tall) }
        opening.isCut = whole.isEmpty && !lines.isEmpty
        opening.sheets = (whole.isEmpty ? [] : whole).map { half in
            let rows = rows(turned(half, -Self.lean(half)))
            return Sheet(page: page(rows), lines: half)
        }
        opening.places = halves.enumerated().filter { $1.count > 3 && !isCut($1, tall: tall) }.map { index, half in
            let own = frame(half.flatMap { $0 }), room = median(half.map { median($0.map(\.height)) }) * 9
            let left = max(0, own.minX - (index > 0 ? 0.01 : 0.12)), right = min(1, own.maxX + (index + 1 < halves.count ? 0.01 : 0.12)), top = max(0, own.minY - room), bottom = min(tall, own.maxY + room)
            let across = found.middle.map { index == 0 ? -1...$0 : $0...2 } ?? -1...2
            return Place(frame: CGRect(x: left, y: top, width: right - left, height: bottom - top), lean: lean, across: across)
        }
        if halves.count == 1, let only = whole.first {
            let frame = frame(only.flatMap { $0 })
            if frame.width < 0.5 { (opening.emptyBefore, opening.emptyAfter) = (frame.minX > 0.45, frame.maxX < 0.55) }
        }
        return opening
    }

    /// The page as it was read closer, unless that found less of it.
    static func better(_ lines: [Line], _ closer: [Line], in place: Place) -> [Line] {
        func letters(_ lines: [Line]) -> Int { lines.reduce(0) { $0 + $1.reduce(0) { $0 + $1.text.count } } }
        let closer = closer.map { $0.filter(place.holds) }.filter { !$0.isEmpty }
        guard letters(closer) >= letters(lines.map { $0.filter(place.holds) }) else { return lines }
        return lines.map { $0.filter { !place.holds($0) } }.filter { !$0.isEmpty } + closer
    }

    /// Where the numbers may be that weren't found: below and above the lines of the pages. They are small, and seen better by themselves.
    static func margins(_ opening: Opening, tall: CGFloat) -> [CGRect] {
        opening.sheets.filter { $0.page.number == nil && $0.lines.count > 3 }.flatMap { sheet -> [CGRect] in
            let page = frame(sheet.lines.flatMap { $0 }), line = median(sheet.lines.map { median($0.map(\.height)) }), room = line * 9
            let below = CGRect(x: page.minX, y: page.maxY - line * 0.5, width: page.width, height: min(room, tall - page.maxY + line * 0.5))
            let above = CGRect(x: page.minX, y: max(0, page.minY - room), width: page.width, height: min(room, page.minY) + line * 0.5)
            return [below, above].filter { $0.height > line * 1.5 && $0.width > 0.05 }
        }
    }

    // MARK: Lines

    private static func frame(_ words: Line) -> CGRect {
        let left = words.map { min($0.start.x, $0.end.x) }.min() ?? 0, right = words.map { max($0.start.x, $0.end.x) }.max() ?? 0
        let bottom = words.map { max($0.start.y, $0.end.y) }.max() ?? 0, top = words.map { min($0.start.y, $0.end.y) - $0.height }.min() ?? 0
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// How much the page leans in the picture.
    private static func lean(_ lines: [Line]) -> Double {
        let angles = lines.compactMap { line -> Double? in
            guard let a = line.first?.start, let b = line.last?.end, b.x - a.x > 0.08 else { return nil }
            return atan2(b.y - a.y, b.x - a.x)
        }.sorted()
        return angles.isEmpty ? 0 : angles[angles.count / 2]
    }

    private static func turned(_ lines: [Line], _ angle: Double) -> [Line] {
        lines.map { $0.map { word in
            var word = word
            (word.start, word.end) = (turned(word.start, angle), turned(word.end, angle))
            return word
        } }
    }

    private static func turned(_ point: CGPoint, _ angle: Double) -> CGPoint {
        let (s, c, x, y) = (sin(angle), cos(angle), point.x - 0.5, point.y - 0.5)
        return CGPoint(x: 0.5 + x * c - y * s, y: 0.5 + x * s + y * c)
    }

    private static func isCut(_ lines: [Line], tall: CGFloat) -> Bool {
        let cut = lines.filter { line in
            guard let first = line.first, let last = line.last else { return false }
            return first.start.x < 0.006 || last.end.x > 0.994
        }.count
        return cut >= 3 && Double(cut) > Double(lines.count) * 0.3
    }

    /// The two pages of an open book, when there is a band down the middle that no word is in.
    private static func apart(_ lines: [Line]) -> (halves: [[Line]], middle: CGFloat?) {
        let words = lines.flatMap { $0 }, step = 0.005
        var best: (from: Double, to: Double)?, from: Double?
        for x in stride(from: 0.28, through: 0.72, by: step) {
            // A stain or a word read wrongly may lie there.
            let isFree = words.count(where: { $0.start.x < x && $0.end.x > x }) * 60 <= lines.count
            if isFree, from == nil { from = x }
            if let start = from, !isFree || x + step > 0.72 {
                if x - start > (best.map { $0.to - $0.from } ?? 0.02) { best = (start, x) }
                from = nil
            }
        }
        guard let best else { return ([lines], nil) }
        let middle = (best.from + best.to) / 2
        let left = lines.map { $0.filter { $0.start.x + $0.end.x < middle * 2 } }.filter { !$0.isEmpty }
        let right = lines.map { $0.filter { $0.start.x + $0.end.x >= middle * 2 } }.filter { !$0.isEmpty }
        return left.count > 3 && right.count > 3 ? ([left, right], middle) : ([lines], nil)
    }

    private struct Row { var frame: CGRect; var height: CGFloat; var text: String }

    /// Downwards, and from left to right where one printed line was found in pieces.
    private static func rows(_ lines: [Line]) -> [Row] {
        func height(_ words: Line) -> CGFloat { median(words.map(\.height)) }
        func middle(_ words: Line) -> CGFloat {
            let sum = words.reduce(CGFloat.zero) { $0 + ($1.start.y + $1.end.y - $1.height) * 0.5 }
            return sum / CGFloat(words.count)
        }
        var rows: [(middle: CGFloat, words: [Line])] = []
        for line in lines.sorted(by: { middle($0) < middle($1) }) {
            // Pieces of one line are seldom found quite as high up, and may touch.
            let own = frame(line), at = middle(line), touch = height(line) * 0.4
            if let last = rows.last, abs(last.middle - at) < max(height(line), last.words.map(height).max() ?? 0) * 0.7, !last.words.contains(where: { frame($0).minX < own.maxX - touch && own.minX < frame($0).maxX - touch }) {
                rows[rows.count - 1].words.append(line)
            } else {
                rows.append((at, [line]))
            }
        }
        return rows.map { row in
            let words = row.words.sorted { frame($0).minX < frame($1).minX }.flatMap { $0 }, own = frame(words), tall = height(words)
            return Row(frame: CGRect(x: own.minX, y: row.middle - tall / 2, width: own.width, height: tall), height: tall, text: words.map(\.text).joined(separator: " "))
        }
    }

    // MARK: The page

    private static func median(_ values: [CGFloat]) -> CGFloat { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

    /// "Chapter 5", "KAPITEL FEM", "Prologue". A sentence may begin with the same words, but is longer.
    private static func namesChapter(_ text: String) -> Bool {
        let words = ScannedPage.words(text)
        guard let first = words.first, words.count <= 8, text.first?.isUppercase == true, !text.hasSuffix(","), text.last?.isLowercase != true || words.count <= 3 || !text.contains(". ") else { return false }
        if ["prologue", "epilogue", "prolog", "epilog", "preface", "forord", "efterord", "afterword", "foreword"].contains(first) { return words.count <= 2 }
        guard ["chapter", "kapitel", "part", "del", "book", "bog"].contains(first), words.count > 1 else { return false }
        let numbers = "one two three four five six seven eight nine ten eleven twelve et en to tre fire fem seks syv otte ni ti elleve tolv første anden tredje fjerde femte first second third fourth fifth"
        return words[1].allSatisfy(\.isNumber) || words[1].allSatisfy { "ivxlcdm".contains($0) } || numbers.split(separator: " ").contains(Substring(words[1]))
    }

    private static func page(_ found: [Row]) -> ScannedPage {
        var rows = found, page = ScannedPage()
        guard !rows.isEmpty else { return page }
        let tall = median(rows.map(\.height)), steps = zip(rows, rows.dropFirst()).map { $1.frame.midY - $0.frame.midY }, step = max(median(steps), tall)

        // The number is by itself at the top or the bottom, or beside the name of the chapter.
        func number(_ text: String, alone: Bool) -> Int? {
            let text = text.trimmingCharacters(in: CharacterSet(charactersIn: " -–—·•.|[]"))
            if let number = Int(text), (1...4000).contains(number) { return number }
            guard !alone else { return nil }
            let words = text.split(separator: " ")
            return [words.first, words.last].compactMap { $0.flatMap { Int($0) } }.first { (1...4000).contains($0) }
        }
        if rows.count > 1, let last = rows.last {
            let isApart = last.frame.midY - rows[rows.count - 2].frame.midY > step * 1.4
            if let own = number(last.text, alone: !isApart || last.text.count > 60) {
                page.number = own
                rows.removeLast()
            }
        }
        if rows.count > 1 {
            let first = rows[0], isApart = rows[1].frame.midY - first.frame.midY > step * 1.25
            if let own = number(first.text, alone: !isApart || first.text.count > 60 || namesChapter(first.text)) {
                page.number = page.number ?? own
                rows.removeFirst()
            } else if isApart, first.text.count <= 60, first.height < tall * 1.25, !namesChapter(first.text) {
                page.header = first.text
                rows.removeFirst()
            }
        }
        guard !rows.isEmpty else { return page }

        let right = rows.map(\.frame.maxX).sorted()[rows.count * 4 / 5], left = median(rows.map(\.frame.minX)), center = (left + right) / 2
        for (i, row) in rows.enumerated() {
            let near = rows[max(0, i - 5)...min(rows.count - 1, i + 5)], edge = near.map(\.frame.minX).sorted()[near.count / 5]
            let last = i > 0 ? rows[i - 1] : nil, next = i + 1 < rows.count ? rows[i + 1] : nil
            let gap = last.map { row.frame.midY - $0.frame.midY } ?? 0, after = next.map { $0.frame.midY - row.frame.midY } ?? .infinity
            let indent = row.frame.minX - edge, isShort = row.frame.maxX < right - tall * 2.5
            let isCentered = abs(row.frame.midX - center) < tall * 1.2 && row.frame.minX > left + tall * 1.5 && isShort
            let endsSentence = row.text.last.map { ".,;:!?…".contains($0) } ?? true
            let isLarge = row.height > tall * 1.35 && row.text.count < 80
            let isHeading = isLarge || namesChapter(row.text) && isShort || isCentered && !endsSentence && row.text.count < 60 && row.text.first?.isLetter == true && (last == nil || gap > step * 1.7 || page.parts.last?.isHeading == true) && after > step * 1.4

            if isHeading {
                // "Chapter 5" and its name below it are one heading.
                if let above = page.parts.last, above.isHeading, gap < step * 3.5, !(namesChapter(row.text) && !namesChapter(above.text)) {
                    page.parts[page.parts.count - 1].text += above.text.last.map { ".:!?—–".contains($0) } == true ? " \(row.text)" : namesChapter(above.text) ? ". \(row.text)" : " \(row.text)"
                } else {
                    page.parts.append(.init(text: row.text, isHeading: true))
                }
                continue
            }
            let wasShort = last.map { $0.frame.maxX < right - tall * 2.5 } ?? false, wasEnd = last?.text.last.map { ".!?:…”»’\")".contains($0) } ?? false
            // A quotation is set in on every line, a paragraph only on its first.
            let follows = last.map { row.frame.minX - $0.frame.minX > tall * 0.6 }, leads = next.map { row.frame.minX - $0.frame.minX > tall * 0.6 }
            let isSetIn = indent > tall * 0.6 && (follows ?? leads ?? false || wasShort || wasEnd && leads == true)
            // "-" at the end is half a word.
            let isDivided = last.map { $0.text.count > 1 && $0.text.last == "-" && $0.text.dropLast().last?.isLetter == true } ?? false
            let isNew = !isDivided && isSetIn || last != nil && (gap > step * 1.5 || wasShort && wasEnd) || page.parts.last?.isHeading == true
            if page.parts.isEmpty || isNew {
                page.parts.append(.init(text: row.text, isNew: isNew))
            } else {
                page.parts[page.parts.count - 1].text = joined(page.parts[page.parts.count - 1].text, row.text)
            }
        }
        page.goesOn = rows.last.map { $0.frame.maxX >= right - tall * 2.5 } ?? false
        return page
    }

    /// A word divided at the end of a line is put together again.
    static func joined(_ text: String, _ more: String) -> String {
        guard let last = text.last else { return more }
        if "-‐\u{AD}¬".contains(last), text.dropLast().last?.isLetter == true, more.first?.isLowercase == true { return text.dropLast() + more }
        return "—".contains(last) && text.dropLast().last?.isWhitespace == false ? text + more : text + " " + more
    }
}
