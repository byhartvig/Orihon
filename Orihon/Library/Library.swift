import Foundation
import Observation
import UIKit

/// Everything the app knows: the books, where you are in them, and which ones are on the phone.
/// It is all kept on disk, so the app opens at once and works without a connection.
@Observable
final class Library {
    enum Download: Equatable { case fetching, failed }

    private struct Saved: Codable {
        var address: URL
        var username: String
        var books: [Book] = []
        var places: [String: Place] = [:]
        /// Books whose place the server hasn't got yet.
        var unsent: Set<String> = []
        /// How many pages a book has, counted when it is opened.
        var pages: [String: Int] = [:]
        /// Only on this phone: the server has nowhere to keep them.
        var bookmarks: [String: [Bookmark]] = [:]
        /// Optional, so what older versions of the app saved can still be read.
        var lines: [String: [Underline]]?
        /// Books the server has been asked to find out more about.
        var asked: Set<String>?
    }

    enum LookUp: Equatable { case asking, failed(LocalizedStringResource) }

    private var saved: Saved?
    private(set) var downloads: [String: Download] = [:]
    private(set) var onPhone: Set<String> = []
    /// The passages being looked up, and those that couldn't be.
    private(set) var lookUps: [String: LookUp] = [:]
    private(set) var isRefreshing = false
    /// The last attempt to reach the server failed.
    private(set) var isOffline = false
    /// The server no longer accepts the login. The books on the phone can still be read.
    private(set) var needsLogin = false

    @ObservationIgnored private var server: Server?
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var sending: Task<Void, Never>?

    private static let folder = URL.applicationSupportDirectory.appending(path: "Orihon")
    private static let file = folder.appending(path: "library.json")
    private static let booksFolder = folder.appending(path: "Books")
    static let coversFolder = URL.cachesDirectory.appending(path: "Covers")

    init() {
        for folder in [Self.booksFolder, Self.coversFolder] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        guard let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        self.saved = saved
        if let tokens = Keychain.load() { server = Server(address: saved.address, tokens: tokens) } else { needsLogin = true }
        lookForFiles()
    }

    var isSignedIn: Bool { saved != nil }
    var address: URL? { saved?.address }
    var username: String { saved?.username ?? "" }
    var books: [Book] { saved?.books ?? [] }
    var unsentCount: Int { saved?.unsent.count ?? 0 }
    var hasNotes: Bool { saved.map { $0.bookmarks.values.contains { !$0.isEmpty } || $0.lines?.values.contains { !$0.isEmpty } == true } ?? false }

    func book(_ id: String?) -> Book? { books.first { $0.id == id } }
    func place(in book: Book) -> Place? { saved?.places[book.id] }
    func pages(in book: Book) -> Int? { saved?.pages[book.id] }
    func bookmarks(in book: Book) -> [Bookmark] { saved?.bookmarks[book.id] ?? [] }
    func lines(in book: Book) -> [Underline] { saved?.lines?[book.id] ?? [] }

    /// The book read last, if it isn't finished.
    var current: Book? {
        let started = books.compactMap { book in place(in: book).flatMap { $0.isStarted ? (book, $0.updatedAt) : nil } }
        return started.max { $0.1 < $1.1 }?.0
    }

    // MARK: Login

    func signIn(address: URL, username: String, password: String) async throws {
        let login = try await Server.signIn(address: address, username: username, password: password)
        Keychain.save(login.tokens)
        // Signing in again to the same library keeps what was read in the meantime.
        if saved?.address != address || saved?.username != login.username {
            removeFiles()
            saved = Saved(address: address, username: login.username)
        }
        server = login.server
        needsLogin = false
        write()
        await refresh()
    }

    func signOut() async {
        await send()
        await server?.signOut()
        server = nil
        saved = nil
        Keychain.clear()
        try? FileManager.default.removeItem(at: Self.file)
        removeFiles()
    }

    // MARK: Books and places

    func refresh() async {
        guard let server, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let progress = try await server.progress()
            guard saved != nil else { return }
            var places = Dictionary(progress.map { ($0.libraryItemId, $0.place) }) { $1 }
            for id in saved!.unsent {
                guard let mine = saved!.places[id] else { continue }
                // Read further on another device since? Then that is where the book is.
                if let theirs = places[id], theirs.updatedAt > mine.updatedAt { saved!.unsent.remove(id) } else { places[id] = mine }
            }
            saved!.places = places
            await send()
            let books = try await server.books()
            guard saved != nil else { return }
            saved!.books = books.sorted { $0.addedAt > $1.addedAt }
            isOffline = false
            write()
        } catch {
            noteFailure(error)
        }
    }

    /// Saves on the phone at once, and on the server when it can be reached.
    func save(_ place: Place, in book: Book) {
        saved?.places[book.id] = place
        saved?.unsent.insert(book.id)
        write()
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await send()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    func setPages(_ pages: Int, in book: Book) {
        guard saved?.pages[book.id] != pages else { return }
        saved?.pages[book.id] = pages
        write()
    }

    func add(_ bookmark: Bookmark, in book: Book) {
        let others = bookmarks(in: book).filter { $0.id != bookmark.id }
        saved?.bookmarks[book.id] = (others + [bookmark]).sorted { $0.fraction < $1.fraction }
        write()
    }

    func removeBookmarks(_ ids: [String], in book: Book) {
        saved?.bookmarks[book.id]?.removeAll { ids.contains($0.id) }
        write()
    }

    // MARK: Underlined passages

    func add(_ line: Underline, in book: Book) { setLines(in: book) { $0 = ($0.filter { $0.id != line.id } + [line]).sorted { $0.fraction < $1.fraction } } }
    func removeLines(_ ids: [String], in book: Book) { setLines(in: book) { $0.removeAll { ids.contains($0.id) } } }
    func setNote(_ note: String, for line: Underline, in book: Book) { change(line, in: book) { $0.note = note } }

    private func change(_ line: Underline, in book: Book, _ change: (inout Underline) -> Void) {
        setLines(in: book) { lines in
            if let index = lines.firstIndex(where: { $0.id == line.id }) { change(&lines[index]) }
        }
    }

    private func setLines(in book: Book, _ change: (inout [Underline]) -> Void) {
        guard saved != nil else { return }
        var lines = lines(in: book)
        change(&lines)
        saved!.lines = (saved!.lines ?? [:]).merging([book.id: lines]) { $1 }
        write()
    }

    /// Goes on also when the note is closed, so the answer is there the next time.
    func lookUp(_ line: Underline, in book: Book) {
        guard let server, lookUps[line.id] != .asking else { return }
        lookUps[line.id] = .asking
        Task {
            do {
                let answer = try await server.lookUp((line.text, line.before, line.after), in: book.id, language: Bundle.main.preferredLocalizations.first ?? "en")
                lookUps[line.id] = nil
                change(line, in: book) { $0.answer = answer }
            } catch ServerError.status(404) {
                lookUps[line.id] = .failed("Your server can’t look things up")
            } catch ServerError.status(412) {
                lookUps[line.id] = .failed("Your server needs a key for DeepSeek first")
            } catch ServerError.status(402) {
                lookUps[line.id] = .failed("Your DeepSeek account is empty")
            } catch let error as URLError where error.code != .timedOut {
                lookUps[line.id] = .failed("It can be looked up when you are online")
            } catch {
                if error as? ServerError == .signedOut { needsLogin = true }
                lookUps[line.id] = .failed("It couldn’t be looked up")
            }
        }
    }

    /// Once for each book: what its file doesn't say is found by the server, and is there for all apps.
    func findFacts(_ book: Book) {
        guard let server, book.isLookedUp != true, saved?.asked?.contains(book.id) != true, !asking.contains(book.id) else { return }
        asking.insert(book.id)
        Task {
            defer { asking.remove(book.id) }
            // Without a key, or on another server, there is nothing to say: the book is as it was.
            guard let isFound = try? await server.findFacts(book.id), saved != nil else { return }
            saved!.asked = (saved!.asked ?? []).union([book.id])
            write()
            if isFound { await refresh() }
        }
    }

    func setFinished(_ isFinished: Bool, _ book: Book) {
        var place = place(in: book) ?? Place(place: nil, fraction: 0, isFinished: false, updatedAt: 0)
        place.isFinished = isFinished
        place.updatedAt = Date.now.timeIntervalSince1970 * 1000
        save(place, in: book)
    }

    private func send() async {
        // One at a time, so an older place never arrives after a newer one.
        while let sending { await sending.value }
        guard let server, let unsent = saved?.unsent, !unsent.isEmpty else { return }
        let task = Task {
            defer { sending = nil }
            for id in unsent {
                guard let place = saved?.places[id] else { continue }
                do {
                    try await server.save(place, of: id)
                } catch ServerError.status(404) {
                    // The book is no longer on the server.
                } catch {
                    noteFailure(error)
                    return
                }
                if saved?.places[id] == place { saved?.unsent.remove(id) }
            }
            isOffline = false
            write()
        }
        sending = task
        await task.value
    }

    private func noteFailure(_ error: Error) {
        if error as? ServerError == .signedOut { needsLogin = true } else if !(error is CancellationError), (error as? URLError)?.code != .cancelled { isOffline = true }
    }

    // MARK: Files

    static func file(of book: Book) -> URL { booksFolder.appending(path: "\(book.id.replacing("/", with: "_")).\(book.format)") }

    /// Fetches the book unless it is on the phone already. True when it can be opened.
    @discardableResult
    func fetch(_ book: Book) async -> Bool {
        if onPhone.contains(book.id) { return true }
        guard let server, downloads[book.id] != .fetching else { return false }
        downloads[book.id] = .fetching
        do {
            let file = try await server.download(book.id)
            let target = Self.file(of: book)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: file, to: target)
            downloads[book.id] = nil
            onPhone.insert(book.id)
            return true
        } catch {
            downloads[book.id] = .failed
            noteFailure(error)
            return false
        }
    }

    func removeFile(of book: Book) {
        try? FileManager.default.removeItem(at: Self.file(of: book))
        onPhone.remove(book.id)
    }

    func cover(of book: Book) async -> Data? { try? await server?.cover(of: book.id) }

    private func lookForFiles() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.booksFolder, includingPropertiesForKeys: nil)) ?? []
        onPhone = Set(files.map { $0.deletingPathExtension().lastPathComponent })
    }

    private func removeFiles() {
        for folder in [Self.booksFolder, Self.coversFolder] {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        onPhone = []
        downloads = [:]
    }

    private func write() {
        guard let saved, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
