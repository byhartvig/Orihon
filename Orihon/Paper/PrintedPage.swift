import Foundation
import Vision

/// A word on a photographed page. Places are parts of the picture, from its top left corner.
nonisolated struct PrintedWord: Sendable, Equatable {
    var text: String
    /// Which line of the page it is on.
    var line: Int
    var box: CGRect
    /// The ends of its lower edge, which leans when the page does.
    var start: CGPoint
    var end: CGPoint
}

/// The words of a photographed page, in the order they are read. They are found on the phone; the picture isn't sent anywhere.
nonisolated struct PrintedPage: Sendable, Equatable {
    var words: [PrintedWord]

    @concurrent static func read(_ picture: Data) async -> PrintedPage {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let known = (try? request.supportedRecognitionLanguages()) ?? []
        let mine = Locale.preferredLanguages.compactMap { language in known.first { $0.prefix(2) == language.prefix(2) } }
        request.recognitionLanguages = (mine + ["en-US"]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        try? VNImageRequestHandler(data: picture, options: [:]).perform([request])

        func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 1 - point.y) }
        let found: [[PrintedWord]] = (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first else { return nil }
            let words = text.string.split(separator: " ").compactMap { word -> PrintedWord? in
                guard let box = try? text.boundingBox(for: word.startIndex..<word.endIndex) else { return nil }
                let frame = box.boundingBox
                return PrintedWord(text: String(word), line: 0, box: CGRect(x: frame.minX, y: 1 - frame.maxY, width: frame.width, height: frame.height), start: flipped(box.bottomLeft), end: flipped(box.bottomRight))
            }
            return words.isEmpty ? nil : words
        }
        return PrintedPage(lines: found)
    }

    init(lines: [[PrintedWord]]) {
        let pages = Self.apart(lines).flatMap(Self.rows)
        words = pages.enumerated().flatMap { number, row in
            row.map { word in
                var word = word
                word.line = number
                return word
            }
        }
    }

    private static func frame(_ line: [PrintedWord]) -> CGRect { line.dropFirst().reduce(line[0].box) { $0.union($1.box) } }

    /// The two pages of an open book, when there is a gap down the middle that no line crosses.
    private static func apart(_ lines: [[PrintedWord]]) -> [[[PrintedWord]]] {
        let frames = lines.map(frame)
        for x in stride(from: 0.4, through: 0.6, by: 0.01) where !frames.contains(where: { $0.minX < x && $0.maxX > x }) {
            let left = lines.indices.filter { frames[$0].maxX <= x }, right = lines.indices.filter { frames[$0].minX >= x }
            if left.count > 3, right.count > 3 { return [left.map { lines[$0] }, right.map { lines[$0] }] }
        }
        return [lines]
    }

    /// Downwards, and from left to right where one printed line was found in pieces.
    private static func rows(_ lines: [[PrintedWord]]) -> [[PrintedWord]] {
        var rows: [(frame: CGRect, pieces: [[PrintedWord]])] = []
        for line in lines.sorted(by: { frame($0).midY < frame($1).midY }) {
            let own = frame(line)
            if let last = rows.last, abs(last.frame.midY - own.midY) < min(last.frame.height, own.height) * 0.4, !last.pieces.contains(where: { frame($0).minX < own.maxX && own.minX < frame($0).maxX }) {
                rows[rows.count - 1].pieces.append(line)
            } else {
                rows.append((own, [line]))
            }
        }
        return rows.map { row in row.pieces.sorted { frame($0).minX < frame($1).minX }.flatMap { $0 } }
    }

    /// The word nearest to a finger. Another line is further away than another word.
    func word(at point: CGPoint) -> Int? {
        func distance(_ word: PrintedWord) -> Double {
            let x = max(0, word.box.minX - point.x, point.x - word.box.maxX), y = max(0, word.box.minY - point.y, point.y - word.box.maxY)
            return x + y * 4
        }
        return words.indices.min { distance(words[$0]) < distance(words[$1]) }
    }

    /// Words as running text: one that is divided at the end of a line is put together again.
    func text(_ range: Range<Int>) -> String {
        var text = ""
        for i in range.clamped(to: words.indices) {
            let word = words[i].text
            if i > range.lowerBound, words[i - 1].line != words[i].line, let last = text.last, "-‐\u{AD}".contains(last), text.dropLast().last?.isLetter == true, word.first?.isLowercase == true {
                text.removeLast()
            } else if !text.isEmpty {
                text += " "
            }
            text += word
        }
        return text
    }
}
