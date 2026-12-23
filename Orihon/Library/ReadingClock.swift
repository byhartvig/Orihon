import Foundation

/// Measures how long a book is read. A page left lying counts for a few minutes and no more, and after a longer break it is a new sitting.
final class ReadingClock {
    private static let longest = 4 * 60.0, pause = 15 * 60.0
    /// Gets the sitting now and then while it goes on, longer each time.
    var keep: (Sitting) -> Void = { _ in }
    private let book: Book.ID
    private var sitting: Sitting?
    private var seconds = 0.0
    /// When it was last counted. Nil while the book is put down, and then `left` says since when.
    private var last: Date?
    private var left = Date.distantPast
    private var fraction: Double?

    init(book: Book.ID) { self.book = book }

    func go() {
        let now = Date.now
        if let last { seconds += min(now.timeIntervalSince(last), Self.longest) }
        if sitting == nil || now.timeIntervalSince(last ?? left) > Self.pause {
            send()
            sitting = Sitting(id: UUID().uuidString, book: book, startedAt: (now.timeIntervalSince1970 * 1000).rounded(), seconds: 0, pages: 0)
            seconds = 0
        }
        last = now
    }

    /// Only the next page counts as read, not a jump.
    func turned(to position: ReaderPage.Position) { turned(to: position.fraction, pages: position.pages) }

    func turned(to now: Double, pages: Int) {
        guard last != nil else { return }
        go()
        let steps = (now - (fraction ?? now)) * Double(pages)
        if steps > 0, steps < 3 { sitting?.pages += 1 }
        fraction = now
        if seconds - Double(sitting?.seconds ?? 0) > 60 { send() }
    }

    /// Listening counts too, also while the phone is locked and no pages are turned.
    func heard() {
        guard last != nil else { return }
        go()
        if seconds - Double(sitting?.seconds ?? 0) > 60 { send() }
    }

    func stop() {
        guard last != nil else { return }
        go()
        (left, last) = (.now, nil)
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
