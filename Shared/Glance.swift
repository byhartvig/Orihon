import Foundation

/// What the widgets know. The app writes it down in a folder they share, and it never leaves the phone.
nonisolated struct Glance: Codable, Equatable, Sendable {
    struct Reading: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var author: String
        var fraction: Double
        var pages: Int?
        /// Where its chapters begin, from 0 to 1.
        var starts: [Double]?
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
