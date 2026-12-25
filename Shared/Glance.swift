import Foundation

/// What the widgets know. The app writes it down in a folder they share, and it never leaves the phone.
nonisolated struct Glance: Codable, Equatable, Sendable {
    struct Reading: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var author: String
        var fraction: Double
        var pages: Int?
        var updatedAt: Double

        var page: Int? { pages.map { min($0, Int(fraction * Double($0)) + 1) } }
    }

    struct Line: Codable, Equatable, Sendable {
        var id: String
        var text: String
        var book: String
        var title: String
        var madeAt: Double
    }

    var reading: Reading?
    var lines: [Line] = []
    /// How many seconds were read on each of the last days, which are written as 2027-01-31. Nil when nobody counts them.
    var days: [String: Int]?
    var streak: Int?

    // MARK: The days

    static let days = URL(string: "orihon://reading")

    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date), two = { (number: Int?) in String(number ?? 0).count < 2 ? "0\(number ?? 0)" : "\(number ?? 0)" }
        return "\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))"
    }

    /// The server tells of one year at a time, so the last weeks of the old one are kept from before. A day never becomes shorter.
    mutating func keep(_ new: [String: Int], after old: Glance) {
        let first = Self.day(.now - 130 * 86400)
        days = new.merging(old.days ?? [:], uniquingKeysWith: max).filter { $0.key >= first }
    }

    func seconds(on date: Date) -> Int { days?[Self.day(date)] ?? 0 }

    /// The last weeks, the oldest first, each beginning on the day weeks begin here. Days that haven't come yet are nil.
    static func weeks(_ count: Int, until date: Date) -> [[Date?]] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: date)
        guard let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        return (0..<count).reversed().map { back in
            (0..<7).map { number in calendar.date(byAdding: .day, value: number - back * 7, to: start).flatMap { $0 > today ? nil : $0 } }
        }
    }

    static func time(_ seconds: Int) -> String {
        Duration.seconds(seconds > 0 ? max(60, seconds) : 0).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(.app))
    }

    /// One of the reader's own lines, the next one each day. Those drawn the same day are still remembered.
    static func line<T>(of lines: [T], on day: Date, madeAt: (T) -> Double) -> T? {
        let calendar = Calendar.current, morning = calendar.startOfDay(for: day)
        let old = lines.filter { madeAt($0) < morning.timeIntervalSince1970 * 1000 }.sorted { madeAt($0) < madeAt($1) }
        guard !old.isEmpty, let number = calendar.ordinality(of: .day, in: .era, for: morning) else { return nil }
        return old[number % old.count]
    }

    // MARK: The shared folder

    private static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dk.byhartvig.orihon") }

    static func read() -> Glance {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: "glance.json")) else { return Glance() }
        return (try? JSONDecoder().decode(Glance.self, from: data)) ?? Glance()
    }

    static func cover() -> Data? { folder.flatMap { try? Data(contentsOf: $0.appending(path: "cover.jpg")) } }

    func write(cover: Data?) {
        guard let folder = Self.folder, let data = try? JSONEncoder().encode(self) else { return }
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication], picture = folder.appending(path: "cover.jpg")
        try? data.write(to: folder.appending(path: "glance.json"), options: options)
        if let cover { try? cover.write(to: picture, options: options) } else { try? FileManager.default.removeItem(at: picture) }
    }

    // MARK: What a press on a widget opens

    static func link(book: String, line: String? = nil) -> URL? {
        var link = URLComponents()
        (link.scheme, link.host) = ("orihon", "open")
        link.queryItems = [URLQueryItem(name: "book", value: book)] + (line.map { [URLQueryItem(name: "line", value: $0)] } ?? [])
        return link.url
    }

    static func opened(_ url: URL) -> (book: String, line: String?)? {
        guard url.scheme == "orihon", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, let book = items.first(where: { $0.name == "book" })?.value else { return nil }
        return (book, items.first { $0.name == "line" }?.value)
    }
}
