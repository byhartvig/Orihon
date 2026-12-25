import UIKit

/// Measures how long a book is read. A page left lying counts for a few minutes and no more, and after a longer break it is a new sitting.
final class ReadingClock {
    private static let longest = 4 * 60.0, pause = 15 * 60.0
    /// Gets the sitting now and then while it goes on, longer each time.
    var keep: (Sitting) -> Void = { _ in }
    private let book: Book.ID
    /// Two books may lie open beside each other. Only the one whose page was turned last is read.
    private static weak var current: ReadingClock?
    private var isAside = false
    private var sitting: Sitting?
    private var seconds = 0.0
    /// When it was last counted. Nil while the book is put down, and then `left` says since when.
    private var last: Date?
    private var left = Date.distantPast
    private var fraction: Double?
    private var bits = 0.0

    init(book: Book.ID) { (self.book, pace) = (book, Pace(book: book)) }

    func go() {
        isAside = false
        if Self.current !== self {
            Self.current?.setAside()
            Self.current = self
        }
        let now = Date.now
        if let last { seconds += min(now.timeIntervalSince(last), Self.longest) }
        if sitting == nil || now.timeIntervalSince(last ?? left) > Self.pause {
            send()
            sitting = Sitting(id: UUID().uuidString, book: book, startedAt: (now.timeIntervalSince1970 * 1000).rounded(), seconds: 0, pages: 0)
            seconds = 0
        }
        last = now
        stayAwake()
    }

    private func setAside() {
        guard last != nil else { return }
        stop()
        isAside = true
    }

    /// The screen stays on while a page is read, but not for a page that is left lying. One who listens doesn't need it.
    var isListening = false { didSet { if isListening != oldValue { stayAwake() } } }
    private var sleep: Task<Void, Never>?
    private func stayAwake() {
        sleep?.cancel()
        // The screen is the other book's.
        guard Self.current === self else { return }
        let isReading = last != nil && !isListening
        UIApplication.shared.isIdleTimerDisabled = isReading
        guard isReading else { return }
        sleep = Task {
            try? await Task.sleep(for: .seconds(Self.longest))
            if !Task.isCancelled { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    /// Only the next page counts as read, not a jump.
    /// Turned by themselves or by a voice, the pages tell nothing about the reader.
    func turned(to position: ReaderPage.Position, byHand: Bool) {
        if isListening, isOtherRead { return fraction = position.fraction }
        let read = turned(to: position.fraction, pages: position.pages)
        pace.turned(position.minutesInBook, at: position.fraction, isRead: read && byHand)
    }

    /// How long this reader takes for what takes an ordinary one so many minutes.
    func minutes(_ guess: Double) -> Double { pace.of(guess) }
    private var pace: Pace

    @discardableResult func turned(to now: Double, pages: Int) -> Bool {
        if isAside { go() }
        guard last != nil else { return false }
        go()
        let steps = (now - (fraction ?? now)) * Double(pages)
        let isRead = steps > 0 && steps < 3
        // Text that runs down the screen tells of every little bit of the way, and together they make a page.
        bits = isRead ? bits + min(1, steps) : 0
        if bits > 0.7 {
            sitting?.pages += 1
            bits = max(0, bits - 1)
        }
        fraction = now
        if seconds - Double(sitting?.seconds ?? 0) > 60 { send() }
        return isRead
    }

    /// A voice doesn't take the time from a book that is read beside it.
    private var isOtherRead: Bool {
        guard let current = Self.current, current !== self, let last = current.last else { return false }
        return Date.now.timeIntervalSince(last) < Self.longest
    }

    /// Listening counts too, also while the phone is locked and no pages are turned.
    func heard() {
        guard last != nil || isAside, !isOtherRead else { return }
        go()
        if seconds - Double(sitting?.seconds ?? 0) > 60 { send() }
    }

    func stop() {
        isAside = false
        guard last != nil else { return }
        go()
        (left, last) = (.now, nil)
        pace.pause()
        stayAwake()
        send()
    }

    private func send() {
        // Opening a book to look at something isn't reading.
        guard var sitting, seconds >= 10, Int(seconds) > sitting.seconds else { return }
        sitting.seconds = Int(seconds)
        self.sitting = sitting
        keep(sitting)
    }
}

/// How fast this reader reads, so what is left of a book is told in their own time. It is learnt as the pages are turned, and stays on
/// the phone. Bogreol's page has the same in `pace.js`.
struct Pace {
    /// In minutes: how long some pages took, and how long they were guessed to take.
    private struct Taken: Codable {
        var spent = 0.0, told = 0.0
        /// The guess for the whole book.
        var whole: Double?
        mutating func add(_ minutes: Double, _ guess: Double) {
            // Only the latest hours count, so it follows a reader who gets faster.
            let most = told + guess > 180 ? 0.5 : 1
            (spent, told) = ((spent + minutes) * most, (told + guess) * most)
        }
    }
    private struct Kept: Codable { var all = Taken(), books: [String: Taken] = [:] }

    private static let key = "pace"
    /// A new book is taken to be read like the others until about this much of it has been read.
    private static let trust = 5.0
    private let book: String
    private var kept: Kept
    private var last: (at: Date, left: Double)?

    init(book: String) {
        self.book = book
        kept = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
    }

    func of(_ guess: Double) -> Double {
        let own = kept.books[book] ?? Taken(), usual = (kept.all.spent + Self.trust) / (kept.all.told + Self.trust)
        return guess * min(8, max(0.2, (own.spent + Self.trust * usual) / (own.told + Self.trust)))
    }

    /// What is left of the book from this place. Nil when it hasn't been read here.
    func left(from fraction: Double) -> Double? { kept.books[book]?.whole.map { of($0 * (1 - fraction)) } }

    /// Minutes as one says them.
    nonisolated static func text(_ minutes: Double) -> String {
        Duration.seconds(max(1, minutes.rounded()) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(.app))
    }

    /// `left` is the guess for the rest of the book, and `fraction` how far one is.
    mutating func turned(_ left: Double, at fraction: Double, isRead: Bool) {
        let before = last
        last = (.now, left)
        guard isRead, let before else { return }
        let minutes = Date.now.timeIntervalSince(before.at) / 60, guess = before.left - left
        // A page left lying tells nothing, and one passed in a small part of the time it takes was not read.
        guard guess > 0, guess < 10, minutes < 4, minutes > guess * 0.15 else { return }
        if kept.books.count > 100, kept.books[book] == nil { kept.books = [:] }
        kept.all.add(minutes, guess)
        kept.books[book, default: Taken()].add(minutes, guess)
        kept.books[book]?.whole = left / max(0.001, 1 - fraction)
        if let data = try? JSONEncoder().encode(kept) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// The book was put down.
    mutating func pause() { last = nil }
    /// Another reader reads in another way.
    static func forget() { UserDefaults.standard.removeObject(forKey: key) }
}
