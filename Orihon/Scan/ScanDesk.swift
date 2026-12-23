import AVFoundation
import NaturalLanguage
import SwiftUI

/// The book that is being scanned: what has been read of it, and what to do now. It is on disk all the time, so one can stop and go on another day.
@Observable
final class ScanDesk {
    enum Step: Equatable { case cover, open, next, missed([Int]), goOn, closer, back, blurred }

    private(set) var book = ScannedBook()
    private(set) var cover: Data?
    private(set) var step = Step.cover
    /// How many times something was read, and where the lines of it are in the camera's picture.
    private(set) var taken = 0
    private(set) var lines: [[CGPoint]] = []

    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var few: Set<String> = []
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private let voice = AVSpeechSynthesizer()

    nonisolated private static let folder = URL.applicationSupportDirectory.appending(path: "Orihon/Scan")
    nonisolated private static let bookFile = folder.appending(path: "book.json"), coverFile = folder.appending(path: "cover.jpg")

    init() {
        if let data = try? Data(contentsOf: Self.bookFile), let kept = try? JSONDecoder().decode(ScannedBook.self, from: data) { book = kept }
        cover = try? Data(contentsOf: Self.coverFile)
        if !book.leaves.isEmpty { step = .goOn } else if cover != nil { step = .open }
    }

    var isEmpty: Bool { book.leaves.isEmpty }
    var title: String { get { book.title } set { book.title = newValue; write() } }
    var author: String { get { book.author } set { book.author = newValue; write() } }

    func skipCover() { if step == .cover { step = .open } }

    func scanCover() { step = .cover }

    /// Back at the book after a look at what there is.
    func resume() { if step != .cover { step = book.missing.isEmpty ? .goOn : .missed(book.missing) } }

    /// What to do with what the camera saw. True when it is time for the next page.
    func see(_ seen: PageReader.Seen, isSpeaking: Bool) -> Bool {
        if step == .cover {
            // Words on two pages: the cover was skipped.
            if seen.words.count < 80 || !isEmpty {
                guard let found = seen.cover else { return false }
                cover = found.picture
                if book.title.isEmpty { (book.title, book.author) = (found.title, found.author) }
                taken += 1
                lines = []
                step = isEmpty ? .open : .goOn
                if isSpeaking { say(isEmpty ? "Now open the book" : "Got the cover") }
                write()
                return true
            }
        }
        guard !seen.words.isEmpty else { return false }
        if seen.opening.isCut {
            step = .back
            return false
        }
        // A page with a few words is only believed when they are seen twice. The table may have words on it too.
        if seen.words.count < 12 {
            defer { few = seen.words }
            guard ScannedPage.likeness(few, seen.words) > 0.6 else { return false }
        }
        tries += 1
        if seen.sureness < 0.45, tries < 4 {
            step = tries < 3 ? .blurred : .closer
            return false
        }
        tries = 0
        let before = Set(book.missing), added = book.add(seen.opening)
        guard added > 0 else {
            if [.blurred, .closer, .back].contains(step) { step = .next }
            return true
        }
        lines = seen.lines
        taken += 1
        let missed = book.missing.filter { !before.contains($0) }
        step = missed.isEmpty ? .next : .missed(missed)
        if isSpeaking { say(missed.isEmpty ? "Next page" : "\(Self.names(missed)) missing. Next page") }
        write()
        return true
    }

    /// "Page 62 is", "Pages 62 to 65 are", for the voice.
    private static func names(_ pages: [Int]) -> String {
        guard let first = pages.first, let last = pages.last, first != last else { return "Page \(pages.first ?? 0) is" }
        return "Pages \(first) to \(last) are"
    }

    // MARK: The voice

    private func say(_ words: String) {
        voice.stopSpeaking(at: .immediate)
        let words = AVSpeechUtterance(string: words)
        words.voice = AVSpeechSynthesisVoice(language: "en-US")
        words.rate = 0.52
        voice.speak(words)
    }

    /// It is heard also when the phone is silent, since one is looking at the book. Music only becomes lower.
    func listen() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
    }

    func hush() {
        voice.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }

    // MARK: On disk, and off to the shelf

    private func write() {
        let book = book, cover = cover, before = writing
        writing = Task {
            await before?.value
            await Self.write(book, cover)
        }
    }

    @concurrent private static func write(_ book: ScannedBook, _ cover: Data?) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(book).write(to: bookFile, options: .atomic)
        if let cover { try? cover.write(to: coverFile, options: .atomic) }
    }

    func clear() {
        let before = writing
        writing = Task {
            await before?.value
            try? FileManager.default.removeItem(at: Self.folder)
        }
        (book, cover, step, lines, few, tries) = (ScannedBook(), nil, .cover, [], [], 0)
    }

    var file: (name: String, make: () async -> Data) {
        let book = book, cover = cover, name = [book.title, book.author].filter { !$0.isEmpty }.joined(separator: " - ")
        return (String(name.map { "/\\:\"".contains($0) ? " " : $0 }) + ".epub", { await Self.make(book, cover) })
    }

    @concurrent private static func make(_ book: ScannedBook, _ cover: Data?) async -> Data {
        let some = book.leaves.prefix(12).flatMap { $0.page.parts.map(\.text) }.joined(separator: " ")
        return book.epub(cover: cover, language: NLLanguageRecognizer.dominantLanguage(for: some)?.rawValue ?? "en")
    }
}
