import Foundation

/// A page on the web that is to be read as a book. Shared from Safari it waits in a folder on the phone until the app has sent it to the server.
nonisolated struct SavedPage: Codable, Sendable {
    var url: String
    /// The page as it was seen, so what one is signed in to can be saved too. Without it the server fetches the page itself.
    var html: String?

    private static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dk.byhartvig.orihon")?.appending(path: "pages") }

    /// Answers with the file it waits in.
    @discardableResult func keep() throws -> URL {
        guard let folder = Self.folder else { throw CocoaError(.fileNoSuchFile) }
        var page = self
        // The server takes no more, and does better by itself then.
        if let html, html.utf8.count > 3_000_000 { page.html = nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = String(format: "%.0f", Date.now.timeIntervalSince1970 * 1000), file = folder.appending(path: "\(name)-\(UUID().uuidString).json")
        try JSONEncoder().encode(page).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return file
    }

    static let word = "dk.byhartvig.orihon.page"

    /// Tells the app, which may be open already, that a page has come.
    static func tell() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(word as CFString), nil, nil, true)
    }

    /// Whether it has waited for days. The name of the file tells when it was kept.
    static func isOld(_ file: URL) -> Bool { Double(file.lastPathComponent.prefix { $0 != "-" }).map { $0 / 1000 < Date.now.timeIntervalSince1970 - 3 * 86400 } ?? true }

    /// The oldest first.
    static func waiting() -> [(file: URL, page: SavedPage?)] {
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { file in
            (file, (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SavedPage.self, from: $0) })
        }
    }

    /// Those that wait belong to the one who was signed in.
    static func forget() { if let folder { try? FileManager.default.removeItem(at: folder) } }

    /// "example.com/a" is a link too, when somebody writes it.
    static func address(from text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let whole = text.contains("://") ? text : "https://\(text)"
        guard let url = URL(string: whole), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host(), host.contains(".") || host == "localhost" else { return nil }
        return url.absoluteString
    }
}
