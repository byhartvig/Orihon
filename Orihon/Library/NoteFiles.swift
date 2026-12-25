import Foundation

/// The notes as Markdown files in a folder the reader has chosen, one for each book, for other apps to read. They are only written, never
/// read back, and a file somebody has written in themselves is left alone.
nonisolated struct NoteFiles: Codable, Equatable, Sendable {
    /// What was last written, so it can be told whether the file has been changed since.
    struct Kept: Codable, Equatable, Sendable { var name: String; var mark: UInt64 }
    struct Text: Sendable { var id: String; var title: String; var text: String }

    /// iOS remembers the folder by this.
    var bookmark: Data
    /// What the folder is called.
    var name: String
    var kept: [String: Kept] = [:]

    private static let key = "note-files"
    static func load() -> NoteFiles? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(NoteFiles.self, from: $0) } }
    static func store(_ files: NoteFiles?) {
        if let files, let data = try? JSONEncoder().encode(files) { UserDefaults.standard.set(data, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    init(folder: URL) throws {
        let isLent = folder.startAccessingSecurityScopedResource()
        defer { if isLent { folder.stopAccessingSecurityScopedResource() } }
        (bookmark, name) = (try folder.bookmarkData(), folder.lastPathComponent)
    }

    /// Writes those that are new. Answers with what has been written now, and throws when the folder is gone.
    @concurrent func write(_ texts: [Text]) async throws -> NoteFiles {
        var new = self, isStale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        let isLent = folder.startAccessingSecurityScopedResource()
        defer { if isLent { folder.stopAccessingSecurityScopedResource() } }
        if isStale, let fresh = try? folder.bookmarkData() { new.bookmark = fresh }
        let own = folder.appending(path: "Orihon")
        for text in texts {
            // One that can't be written now is tried again the next time.
            if let kept = Self.write(text, in: own, new.kept) { new.kept[text.id] = kept }
        }
        return new
    }

    static func write(_ text: Text, in folder: URL, _ all: [String: Kept]) -> Kept? {
        let mark = mark(of: Data(text.text.utf8))
        guard all[text.id]?.mark != mark else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let kept = all[text.id] {
            let file = folder.appending(path: kept.name)
            let now = read(file)
            // Gone or as it was left.
            if now == nil && !FileManager.default.fileExists(atPath: file.path) || now.map({ Self.mark(of: $0) }) == kept.mark {
                return put(text.text, in: file) ? Kept(name: kept.name, mark: mark) : nil
            }
        }
        let others = Set(all.values.map { $0.name.lowercased() })
        for number in 1...99 {
            let name = title(text.title) + (number > 1 ? " \(number)" : "") + ".md", file = folder.appending(path: name)
            if others.contains(name.lowercased()) { continue }
            if FileManager.default.fileExists(atPath: file.path) {
                // Left here by the app before it was installed again.
                if read(file) == Data(text.text.utf8) { return Kept(name: name, mark: mark) }
                continue
            }
            return put(text.text, in: file) ? Kept(name: name, mark: mark) : nil
        }
        return nil
    }

    /// A title as the name of a file.
    static func title(_ title: String) -> String {
        let plain = title.map { $0.isNewline || "/\\:?*\"<>|".contains($0) ? " " : String($0) }.joined().split(separator: " ").joined(separator: " ")
        let name = String(plain.drop { $0 == "." }.prefix(80)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Book" : name
    }

    /// The folder may be in the cloud, where others read and write too.
    private static func read(_ file: URL) -> Data? {
        var data: Data?
        #if canImport(Darwin)
        NSFileCoordinator().coordinate(readingItemAt: file, error: nil) { data = try? Data(contentsOf: $0) }
        #else
        data = try? Data(contentsOf: file)
        #endif
        return data
    }

    private static func put(_ text: String, in file: URL) -> Bool {
        var isWritten = false
        #if canImport(Darwin)
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: nil) { isWritten = (try? Data(text.utf8).write(to: $0, options: .atomic)) != nil }
        #else
        isWritten = (try? Data(text.utf8).write(to: file, options: .atomic)) != nil
        #endif
        return isWritten
    }

    /// FNV-1a. It only has to tell one text from another.
    static func mark(of data: Data) -> UInt64 { data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }
}
