import AppIntents
import CoreSpotlight
import Foundation
import Observation
import PDFKit
import UIKit
import WidgetKit

/// Everything the app knows: the books, where you are in them, and which ones are on the phone.
/// It is all kept on disk, so the app opens at once and works without a connection.
@Observable
final class Library {
    /// The one there is. Siri and Spotlight ask it too.
    static let shared = Library()
    enum Download: Equatable { case fetching, failed }

    private nonisolated struct Saved: Codable, Sendable {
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
        /// Books on paper, known only to this phone.
        var paper: [Book]?
        /// Books whose files are only on this phone.
        var own: [Book]?
        /// There is no server. Everything stays on this phone.
        var isHere: Bool?
        var folders: [Folder]?
        /// Times of reading the server hasn't got yet.
        var sittings: [Sitting]?
        /// Whether the server keeps them. Only Bogreol does.
        var keepsReading: Bool?
        /// The last year that was shown, for when there is no network.
        var year: ReadingYear?
        /// What was written on the last page of a book.
        var closings: [String: [Closing]]?
        /// Notes others have lent the reader, by book.
        var lent: [String: [Lent]]?
        /// When the books that were put back on the shelf unfinished were put there.
        var resting: [String: Double]?
        /// When a book was finished. A place only tells when the book was last opened.
        var finished: [String: Double]?
    }

    /// How it goes with something the server was asked to find out. Without an entry it wasn't asked, or has answered.
    enum Asking: Equatable { case asking, failed(LocalizedStringResource) }

    private var saved: Saved?
    private(set) var downloads: [String: Download] = [:]
    private(set) var onPhone: Set<String> = []
    /// The passages being looked up, by book and place.
    private var lookUps: [String: Asking] = [:]
    /// A book Siri or Spotlight was asked to open.
    var wanted: Book.ID?
    /// The book each window is reading.
    @ObservationIgnored var windows: [UUID: Book.ID] = [:]
    /// Where the notes are kept as files too, and whether that folder is gone.
    private(set) var noteFiles = NoteFiles.load()
    var isFolderGone = false
    @ObservationIgnored private var filing: Task<Void, Never>?
    /// Notes that were just lent by somebody. Without a book when it isn't on the shelf.
    var borrowed: (lent: Lent, book: Book?)?
    /// How many books are being added, and how many of them are there.
    private(set) var adding: (done: Int, of: Int)?
    var notAdded: [(name: String, why: LocalizedStringResource)] = []
    /// Why a collection couldn't be changed.
    var folderProblem: LocalizedStringResource?
    private(set) var isRefreshing = false
    /// Something changed while the list was being fetched, so it may already be out of date.
    @ObservationIgnored private var refreshesAgain = false
    @ObservationIgnored private var trying: Task<Void, Never>?
    /// The last attempt to reach the server failed.
    private(set) var isOffline = false
    /// The server no longer accepts the login. The books on the phone can still be read.
    private(set) var needsLogin = false

    @ObservationIgnored private var server: Server?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    /// Something has changed that can wait until the app is left.
    @ObservationIgnored private var isUnwritten = false
    @ObservationIgnored private var latest: [String: Place] = [:]
    @ObservationIgnored private var placing: Task<Void, Never>?
    /// How many times in a row the server couldn't be reached.
    @ObservationIgnored private var misses = 0
    /// Where a book was, when it is read on from somewhere else.
    @ObservationIgnored var left: [Book.ID: Place] = [:]
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var telling: Task<Void, Never>?
    @ObservationIgnored private var told: Glance?
    @ObservationIgnored private var importing: Task<Void, Never>?
    @ObservationIgnored private var isIndexing = false

    private nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Orihon")
    private nonisolated static let file = folder.appending(path: "library.json")
    /// The places since everything was last written. A page is turned often, and the whole library is long.
    private nonisolated static let latestFile = folder.appending(path: "places.json")
    private static let booksFolder = folder.appending(path: "Books")
    static let coversFolder = URL.cachesDirectory.appending(path: "Covers")
    /// The only copies there are, so iOS may not empty it.
    private static let ownCovers = folder.appending(path: "Covers")

    init() {
        if Testing.isFresh {
            for old in [Self.folder, Self.coversFolder] { try? FileManager.default.removeItem(at: old) }
            Keychain.clear()
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        }
        for folder in Self.folders { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        OpenCurrentBook.open = { [weak self] in self?.wanted = self?.current?.id }
        // The keychain outlives an app that is deleted. A login without a library is from the last time it was here.
        if !FileManager.default.fileExists(atPath: Self.file.path) { Keychain.clear() }
        guard let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        self.saved = saved
        if let data = try? Data(contentsOf: Self.latestFile), let latest = try? JSONDecoder().decode([String: Place].self, from: data) {
            for (id, place) in latest where place.updatedAt > saved.places[id]?.updatedAt ?? 0 {
                self.saved!.places[id] = place
                if !Book.isHere(id) { self.saved!.unsent.insert(id) }
            }
        }
        if isHere {} else if let tokens = Keychain.load() { server = Server(address: saved.address, tokens: tokens) } else { needsLogin = true }
        lookForFiles()
    }

    /// Whether there is a shelf to show, with a server behind it or not.
    var isOpen: Bool { saved != nil }
    /// Everything is only on this phone.
    var isHere: Bool { saved?.isHere == true }
    var isSignedIn: Bool { saved != nil && !isHere }
    var address: URL? { isHere ? nil : saved?.address }
    /// The library is one that is subscribed to in the app.
    var isService: Bool { isSignedIn && Service.address != nil && saved?.address == Service.address }
    var username: String { saved?.username ?? "" }
    var books: [Book] {
        let ours = (saved?.paper ?? []) + (saved?.own ?? [])
        guard !ours.isEmpty else { return saved?.books ?? [] }
        return ((saved?.books ?? []) + ours).sorted { $0.addedAt > $1.addedAt }
    }
    var unsentCount: Int { saved?.unsent.count ?? 0 }
    var hasNotes: Bool { saved.map { $0.bookmarks.values.contains { !$0.isEmpty } || $0.lines?.values.contains { !$0.isEmpty } == true || $0.closings?.values.contains { !$0.isEmpty } == true || $0.paper?.isEmpty == false } ?? false }

    func book(_ id: String?) -> Book? {
        guard let id else { return nil }
        let books = books
        return books.first { $0.id == id } ?? moved[id].flatMap { new in books.first { $0.id == new } }
    }
    /// What the books of this phone are called now that they are in the library, so the page of one that is open stays.
    private var moved: [Book.ID: Book.ID] = [:]
    func place(in book: Book) -> Place? { saved?.places[book.id] }
    func pages(in book: Book) -> Int? { saved?.pages[book.id] ?? book.pages }
    func bookmarks(in book: Book) -> [Bookmark] { saved?.bookmarks[book.id] ?? [] }
    func lines(in book: Book) -> [Underline] { saved?.lines?[book.id] ?? [] }

    /// The book read last, if it isn't finished or put back on the shelf.
    var current: Book? {
        let started = books.compactMap { book in place(in: book).flatMap { $0.isStarted && !rests(book) ? (book, $0.updatedAt) : nil } }
        return started.max { $0.1 < $1.1 }?.0
    }

    // MARK: Put back on the shelf

    /// It keeps its place and its notes, and isn't shown as the book being read. Read again anywhere, it is.
    func rests(_ book: Book) -> Bool {
        guard let since = saved?.resting?[book.id], let place = place(in: book) else { return false }
        // The server may write its own time when it gets the place, a moment later.
        return place.updatedAt < since + 60_000
    }

    func putBack(_ book: Book) {
        guard saved != nil else { return }
        let all = (saved!.resting ?? [:]).merging([book.id: Date.now.timeIntervalSince1970 * 1000]) { $1 }
        saved!.resting = all
        write()
        tellWidgets()
    }

    func takeUp(_ book: Book) {
        guard saved?.resting?[book.id] != nil else { return }
        saved?.resting?[book.id] = nil
        write()
    }

    // MARK: Finished

    /// The books that have been read to the end, the first of them first. Articles are too many to be remembered so.
    var finished: [(book: Book, at: Double)] {
        let told = Dictionary((saved?.year?.books ?? []).compactMap { read in read.finishedAt.map { (read.id, $0) } }) { $1 }
        return books.compactMap { book in
            guard book.page == nil, !book.isPaper, let place = place(in: book), place.isFinished || saved?.finished?[book.id] != nil else { return nil }
            return (book, saved?.finished?[book.id] ?? told[book.id] ?? place.updatedAt)
        }.sorted { $0.at < $1.at }
    }

    // MARK: Login

    /// Whether going in with this login would take the notes on the phone away.
    func losesNotes(_ login: Server.SignedIn) -> Bool { !isHere && (hasNotes || hasOwn) && isAnother(login) }
    /// Books that are nowhere else.
    var hasOwn: Bool { ownCount > 0 }
    var ownCount: Int { saved?.own?.count ?? 0 }
    /// How long has been read without a library.
    var secondsHere: Int { (saved?.sittings ?? []).reduce(0) { $0 + (Book.isHere($1.book) ? $1.seconds : 0) } }
    private func isAnother(_ login: Server.SignedIn) -> Bool { saved.map { $0.address != login.server.address || $0.username != login.username } ?? true }

    /// Goes in with a login the server has given.
    func enter(_ login: Server.SignedIn) async {
        // Signing in again to the same library keeps what was read in the meantime.
        let own = saved?.own ?? []
        if isHere {
            // What was read without a library goes with the reader into it.
            var now = saved!
            (now.isHere, now.address, now.username, now.keepsReading) = (nil, login.server.address, login.username, nil)
            saved = now
        } else if isAnother(login) {
            removeFiles()
            saved = Saved(address: login.server.address, username: login.username)
        }
        Keychain.save(login.tokens)
        server = login.server
        needsLogin = false
        write()
        await refresh()
        if !own.isEmpty, hasOwn {
            // The one that came with the app, if nothing was done with it.
            for book in own where book.id == Self.classic && place(in: book)?.isStarted != true && lines(in: book).isEmpty && bookmarks(in: book).isEmpty { forget(book) }
            putInLibrary(saved?.own ?? [])
        }
    }

    func signOut() async {
        await send()
        await server?.signOut()
        server = nil
        (saved, plan, moved) = (nil, nil, [:])
        Keychain.clear()
        Pace.forget()
        UserDefaults.standard.removeObject(forKey: "lookUp")
        keepNotes(in: nil)
        SavedPage.forget()
        write()
        removeFiles()
        tellWidgets()
        tellSpotlight()
    }

    // MARK: Without a server

    /// Where the books are, their covers, and the covers iOS may throw away.
    private static var folders: [URL] { [booksFolder, coversFolder, ownCovers] }
    private static func ownCover(of id: Book.ID) -> URL { ownCovers.appending(path: id) }
    /// The one that comes with the app, so there is something to read at once.
    static let classic = "here-alice"

    /// Opens a shelf that is only on this phone.
    func begin() async {
        guard saved == nil else { return }
        saved = Saved(address: URL(filePath: "/"), username: "", isHere: true)
        needsLogin = false
        write()
        guard let file = Bundle.main.url(forResource: "Alice", withExtension: "epub"), let data = try? Data(contentsOf: file) else { return }
        try? await keepHere(data, named: "Alice.epub", as: Self.classic)
    }

    private func keepHere(_ data: Data, named name: String, as id: Book.ID = "here-\(UUID().uuidString)") async throws {
        let format = (name as NSString).pathExtension.lowercased()
        guard ["epub", "pdf", "mobi", "azw3", "fb2", "cbz"].contains(format) else { throw ServerError.status(415) }
        guard let (found, pages) = await Self.look(in: data, named: (name as NSString).deletingPathExtension, format) else { throw ServerError.status(422) }
        guard isHere else { throw ServerError.signedOut }
        guard saved?.own?.contains(where: { $0.size == data.count && $0.title == found.title }) != true else { throw ServerError.status(409) }
        let now = Date.now.timeIntervalSince1970 * 1000
        let book = Book(id: id, title: found.title, author: found.author, publisher: found.publisher, year: found.year, language: found.language, about: found.about, genres: [], format: format,
                        size: Int64(data.count), addedAt: now, updatedAt: now, hasCover: found.cover != nil, coverAt: now, pages: pages)
        try await Self.write(data, to: Self.file(of: book))
        if let cover = found.cover { try await Self.write(cover, to: Self.ownCover(of: id)) }
        guard isHere else { throw ServerError.signedOut }
        let all = (saved!.own ?? []) + [book]
        saved!.own = all
        onPhone.insert(id)
        write()
        tellSpotlight()
    }

    @concurrent private static func write(_ data: Data, to file: URL) async throws { try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }

    @concurrent private static func look(in data: Data, named name: String, _ format: String) async -> (OwnBook, pages: Int?)? {
        guard format == "pdf" else { return OwnBook.read(data, named: name, format).map { ($0, nil) } }
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0, var book = OwnBook.read(data, named: name, format) else { return nil }
        // Many a pdf is called after the program that made it. Those have a title that looks like a file.
        if let title = pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, title.count > 2, !title.contains(/\.\w{2,4}$|^Microsoft Word/) { book.title = title }
        if let author = pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty { book.author = author }
        if !pdf.isLocked { book.cover = pdf.page(at: 0)?.thumbnail(of: CGSize(width: 1000, height: 1500), for: .cropBox).jpegData(compressionQuality: 0.85) }
        return (book, pdf.pageCount)
    }

    private func changeHere(_ book: Book, to details: BookDetails, cover: Data?) {
        guard let index = saved?.own?.firstIndex(where: { $0.id == book.id }) else { return }
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var new = saved!.own![index]
        (new.title, new.author, new.about) = (trimmed(details.title), trimmed(details.author), trimmed(details.about))
        let series = trimmed(details.series), number = trimmed(details.number)
        new.series = series.isEmpty ? nil : number.isEmpty ? series : "\(series) #\(number)"
        new.updatedAt = Date.now.timeIntervalSince1970 * 1000
        if let cover, (try? cover.write(to: Self.ownCover(of: book.id), options: .atomic)) != nil { (new.hasCover, new.coverAt) = (true, new.updatedAt) }
        saved!.own![index] = new
        write()
        tellSpotlight()
    }

    /// Sends books that are only here to the server, one at a time, with all that was written in them. One it won't have stays here.
    func putInLibrary(_ books: [Book]) {
        guard isSignedIn, !books.isEmpty else { return }
        if let adding { self.adding = (adding.done, adding.of + books.count) } else { adding = (0, books.count) }
        let before = importing
        importing = Task {
            await before?.value
            for book in books {
                do { try await putInLibrary(book) } catch { notAdded.append((book.title, reason(error))) }
                if let now = adding { adding = now.done + 1 >= now.of ? nil : (now.done + 1, now.of) }
            }
        }
    }

    private func putInLibrary(_ book: Book) async throws {
        let server = try signedIn, file = Self.file(of: book)
        let data = try await Task.detached { try Data(contentsOf: file, options: .mappedIfSafe) }.value
        let name = book.author.isEmpty ? book.title : "\(book.title) - \(book.author)"
        // There already is as good as added.
        do { try await server.add(data, named: "\(name.replacing("/", with: "-")).\(book.format)") } catch ServerError.status(409) {}
        for _ in 0..<10 {
            await refresh()
            let same = saved?.books.filter { $0.size == book.size && $0.format == book.format } ?? []
            if let new = same.first(where: { $0.title == book.title }) ?? same.first {
                // While it is read, its place is still written in the old one.
                while windows.values.contains(book.id) { try await Task.sleep(for: .seconds(2)) }
                guard self.server === server, saved?.own?.contains(where: { $0.id == book.id }) == true else { return }
                return move(book, to: new)
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw URLError(.timedOut)
    }

    private func move(_ old: Book, to new: Book) {
        guard var now = saved else { return }
        if let place = now.places[old.id], place.updatedAt > now.places[new.id]?.updatedAt ?? 0 {
            now.places[new.id] = place
            now.unsent.insert(new.id)
        }
        now.pages[new.id] = now.pages[new.id] ?? now.pages[old.id]
        now.bookmarks[new.id] = ((now.bookmarks[new.id] ?? []) + (now.bookmarks[old.id] ?? [])).sorted { $0.fraction < $1.fraction }
        now.lines = (now.lines ?? [:]).merging([new.id: (now.lines?[old.id] ?? [])]) { ($0 + $1).sorted { $0.fraction < $1.fraction } }
        now.closings = (now.closings ?? [:]).merging([new.id: (now.closings?[old.id] ?? [])]) { ($0 + $1).sorted { $0.at < $1.at } }
        now.lent = (now.lent ?? [:]).merging([new.id: (now.lent?[old.id] ?? [])]) { $0 + $1 }
        if let since = now.resting?[old.id] { now.resting?[new.id] = since }
        if let at = now.finished?[old.id] { now.finished?[new.id] = at }
        now.sittings = now.sittings?.map { sitting in
            guard sitting.book == old.id else { return sitting }
            var sitting = sitting
            sitting.book = new.id
            return sitting
        }
        saved = now
        moved[old.id] = new.id
        if !onPhone.contains(new.id), (try? FileManager.default.moveItem(at: Self.file(of: old), to: Self.file(of: new))) != nil { onPhone.insert(new.id) }
        // The library makes its own, but it takes a moment, and the cover shouldn't go away meanwhile.
        Covers.shared.keep(try? Data(contentsOf: Self.ownCover(of: old.id)), for: new)
        forget(old)
        Task {
            await send()
            await sendSittings()
        }
    }

    // MARK: The library one subscribes to

    /// What is told of it: how much room there is, and what may be done.
    private(set) var plan: Plan?

    func lookAtPlan() async {
        guard isService || keepsReading, let found = try? await signedIn.plan(), found != plan else { return }
        plan = found
    }

    /// Whether the server may ask an AI for what a book lacks. True when it was told.
    func setFinds(_ isOn: Bool) async -> Bool {
        guard let found = try? await signedIn.setFinds(isOn) else { return false }
        plan = found
        return true
    }

    /// Gives the server the reader's own key to an AI. Answers with what is wrong with it, if anything is.
    func setKey(_ key: String, of company: AICompany) async -> LocalizedStringResource? {
        do {
            plan = try await signedIn.setKey(key, of: company.rawValue)
            return nil
        } catch ServerError.status(400) { return "\(company.name) doesn’t accept that key. Copy all of it and try again." }
        catch ServerError.status(402) { return "The key is right, but your \(company.name) account is empty." }
        catch ServerError.status(429) { return "That was many tries. Wait an hour." }
        catch { return reason(error) }
    }

    /// True when it is gone.
    func removeKey() async -> Bool {
        guard let found = try? await signedIn.removeKey() else { return false }
        plan = found
        return true
    }

    /// Something was bought, or renewed. The server looks at Apple's own signature.
    func tellBought(_ transaction: String) async {
        guard isService, let found = try? await signedIn.bought(transaction) else { return }
        plan = found
    }

    /// Deletes the library and everything in it. Answers with what went wrong, if anything did.
    func deleteAccount(_ password: String) async -> LocalizedStringResource? {
        do { try await signedIn.leave(password) } catch ServerError.status(400) { return "Wrong password" } catch { return reason(error) }
        await signOut()
        return nil
    }

    // MARK: Books and places

    func refresh() async {
        guard let server else { return }
        guard !isRefreshing else { return refreshesAgain = true }
        isRefreshing = true
        defer {
            isRefreshing = false
            if refreshesAgain {
                refreshesAgain = false
                Task { await refresh() }
            }
        }
        do {
            let progress = try await server.progress()
            guard saved != nil else { return }
            var places = Dictionary(progress.map { ($0.libraryItemId, $0.place) }) { $1 }
            for id in saved!.unsent {
                guard let mine = saved!.places[id] else { continue }
                // Read further on another device since? Then that is where the book is.
                if let theirs = places[id], theirs.updatedAt > mine.updatedAt { saved!.unsent.remove(id) } else { places[id] = mine }
            }
            for book in saved!.own ?? [] { places[book.id] = saved!.places[book.id] }
            var isChanged = saved!.places != places
            if isChanged { saved!.places = places }
            for one in progress where one.isUnread && !saved!.unsent.contains(one.libraryItemId) {
                if let at = saved!.finished?[one.libraryItemId], at < one.lastUpdate ?? 0 {
                    saved!.finished?[one.libraryItemId] = nil
                    isChanged = true
                }
            }
            await send()
            await sendSittings()
            // Not every server lets everyone see the collections.
            async let kept = try? server.folders()
            let (books, isNew) = try await server.books(), folders = await kept
            guard saved != nil else { return }
            if isNew || saved!.books.count != books.count {
                saved!.books = books.sorted { $0.addedAt > $1.addedAt }
                isChanged = true
            }
            if let folders, saved!.folders != folders {
                saved!.folders = folders
                isChanged = true
            }
            if isOffline { isOffline = false }
            misses = 0
            if isChanged { write() }
            tellWidgets()
            tellSpotlight()
        } catch {
            noteFailure(error)
        }
    }

    /// Saves on the phone at once, and on the server when it can be reached.
    func save(_ place: Place, in book: Book) {
        // It may have been deleted while it was open.
        guard self.book(book.id) != nil, var now = saved else { return }
        let old = now.places[book.id]
        now.places[book.id] = place
        now.resting?[book.id] = nil
        if place.isFinished {
            var all = now.finished ?? [:]
            if old?.isFinished != true { all[book.id] = place.updatedAt } else if all[book.id] == nil { all[book.id] = old?.updatedAt }
            now.finished = all
        } else if place.place == nil, place.again != true {
            // It was a mistake that it was finished.
            now.finished?[book.id] = nil
        }
        if !book.isHere { now.unsent.insert(book.id) }
        // In one go: everything on the screen that shows a book looks again each time.
        saved = now
        latest[book.id] = place
        isUnwritten = true
        writeLatest()
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await send()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    /// The book is read on from a place that was only looked at.
    func goOn(from place: Place, in book: Book) {
        var place = place
        let old = self.place(in: book)
        place.updatedAt = Date.now.timeIntervalSince1970 * 1000
        place.again = old?.isFinished == true ? true : old?.again
        if let old, old.isStarted, old.place != nil { left[book.id] = old }
        save(place, in: book)
    }

    // MARK: What has been read

    var keepsReading: Bool { saved?.keepsReading == true }
    /// Whether the time that is read can be told of, by the server or by this phone when there is none.
    var countsReading: Bool { keepsReading || isHere }
    var lastYear: ReadingYear? { saved?.year }

    /// Kept here until the server has it. The same sitting may come again, longer.
    func keep(_ sitting: Sitting) {
        let others = (saved?.sittings ?? []).filter { $0.id != sitting.id }
        saved?.sittings = others + [sitting]
        write()
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await sendSittings()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    /// Asked also when there is nothing to send: that is how the app learns whether the server keeps them.
    private func sendSittings() async {
        guard let server, saved != nil else { return }
        // The server doesn't know the books that are only here.
        let sent = Array((saved?.sittings ?? []).filter { !Book.isHere($0.book) }.prefix(500))
        do {
            try await server.keep(sent)
            let left = (saved?.sittings ?? []).filter { !sent.contains($0) }
            saved?.sittings = left
            saved?.keepsReading = true
        } catch ServerError.status(404) {
            saved?.sittings = nil
            saved?.keepsReading = false
        } catch {
            return noteFailure(error)
        }
        write()
    }

    /// A year as the server would tell of it, added up here when there is no server.
    private func yearHere(_ wanted: Int?) -> ReadingYear {
        let all = (saved?.sittings ?? []).map { (day: Glance.day(Date(timeIntervalSince1970: $0.startedAt / 1000)), sitting: $0) }
        let today = Glance.day(.now), now = Int(today.prefix(4)) ?? 0, year = wanted ?? now
        func isIn(_ day: String) -> Bool { day.hasPrefix("\(year)-") }
        let mine = all.filter { isIn($0.day) }
        let ends = Dictionary(finished.filter { isIn(Glance.day(Date(timeIntervalSince1970: $0.at / 1000))) }.map { ($0.book.id, $0.at) }) { $1 }
        var seconds = ends.mapValues { _ in 0 }
        for (_, sitting) in mine { seconds[sitting.book, default: 0] += sitting.seconds }
        let read = seconds.compactMap { id, seconds in book(id).map { ReadingYear.Read(id: id, title: $0.title, author: $0.author, seconds: seconds, finishedAt: ends[id]) } }
        return ReadingYear(
            year: year, years: Set(all.compactMap { Int($0.day.prefix(4)) } + [now]).sorted(by: >), today: today,
            seconds: mine.reduce(0) { $0 + $1.sitting.seconds }, pages: mine.reduce(0) { $0 + $1.sitting.pages }, finished: ends.count,
            days: Dictionary(mine.map { ($0.day, $0.sitting.seconds) }, uniquingKeysWith: +), books: read.sorted { ($0.seconds, $1.title) > ($1.seconds, $0.title) }
        )
    }

    func reading(in year: Int?) async throws -> ReadingYear {
        if isHere { return yearHere(year) }
        await sendSittings()
        let found = try await signedIn.reading(in: year)
        if found.year == found.years.first, found != saved?.year {
            saved?.year = found
            write()
        }
        return found
    }

    /// The last time the book was read, or the one that goes on. Nil when the server doesn't know.
    func lastTime(with book: Book) async -> ReadTime? {
        if isHere {
            let mine = (saved?.sittings ?? []).filter { $0.book == book.id }
            guard !mine.isEmpty else { return nil }
            return ReadTime(beganAt: mine.map(\.startedAt).min(), finishedAt: saved?.finished?[book.id], days: Set(mine.map { Glance.day(Date(timeIntervalSince1970: $0.startedAt / 1000)) }).count, seconds: mine.reduce(0) { $0 + $1.seconds })
        }
        guard keepsReading else { return nil }
        await sendSittings()
        // That it is finished may only just have been said.
        await send()
        guard let times = try? await signedIn.times(of: book.id) else { return nil }
        return times.last { $0.finishedAt != nil } ?? times.last
    }

    // MARK: The last page

    func closings(in book: Book) -> [Closing] { saved?.closings?[book.id] ?? [] }

    /// At the end of a book that was read long ago too, it is a new one.
    func closing(in book: Book, atEnd: Bool) -> Closing? {
        closings(in: book).last.flatMap { !atEnd || $0.at > (Date.now.timeIntervalSince1970 - 14 * 86400) * 1000 ? $0 : nil }
    }

    func setClosing(_ text: String, in book: Book, atEnd: Bool) {
        guard saved != nil else { return }
        var all = closings(in: book)
        if closing(in: book, atEnd: atEnd) != nil { all[all.count - 1].text = text } else if !text.isEmpty { all.append(Closing(text: text, at: Date.now.timeIntervalSince1970 * 1000)) }
        if text.isEmpty, all.last?.text == "" { all.removeLast() }
        let every = (saved!.closings ?? [:]).merging([book.id: all]) { $1 }
        saved!.closings = every
        writeSoon()
    }

    // MARK: Pages and bookmarks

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
    /// With the note that was written at them. Until something else is done, iOS can put them back when the phone is shaken.
    func removeLines(_ ids: [String], in book: Book, undo: UndoManager?) {
        let gone = lines(in: book).filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        setLines(in: book) { $0.removeAll { ids.contains($0.id) } }
        undo?.registerUndo(withTarget: self) { library in
            MainActor.assumeIsolated { library.setLines(in: book) { lines in lines = (lines.filter { line in !gone.contains { $0.id == line.id } } + gone).sorted { $0.fraction < $1.fraction } } }
        }
        undo?.setActionName(String(localized: "Remove Line"))
    }
    /// Kept at once and written a moment later, so nothing is lost and not every letter is written.
    func setNote(_ note: String, for line: Underline, in book: Book) {
        guard let index = saved?.lines?[book.id]?.firstIndex(where: { $0.id == line.id }), saved?.lines?[book.id]?[index].note != note else { return }
        saved?.lines?[book.id]?[index].note = note
        writeSoon()
    }

    private func writeSoon() {
        writing?.cancel()
        writing = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { write() }
        }
        fileNotes()
    }

    /// One from a Kindle was found in the book, unless the same words were underlined there already.
    func settle(_ id: String, at place: String, chapter: String, fraction: Double, in book: Book) {
        setLines(in: book) { lines in
            guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
            var line = lines.remove(at: index)
            if let here = lines.firstIndex(where: { $0.id == place }) {
                if lines[here].note.isEmpty { lines[here].note = line.note }
                return
            }
            (line.place, line.chapter, line.fraction) = (place, chapter, fraction)
            lines = (lines + [line]).sorted { $0.fraction < $1.fraction }
        }
    }

    private func change(_ line: Underline, in book: Book, _ change: (inout Underline) -> Void) {
        setLines(in: book) { lines in
            if let index = lines.firstIndex(where: { $0.id == line.id }) { change(&lines[index]) }
        }
    }

    private func setLines(in book: Book, _ change: (inout [Underline]) -> Void) {
        guard saved != nil else { return }
        var lines = lines(in: book)
        change(&lines)
        let all = (saved!.lines ?? [:]).merging([book.id: lines]) { $1 }
        saved!.lines = all
        write()
        fileNotes()
    }

    // MARK: Notes as files

    /// Nil stops it. What has been written stays where it is.
    func keepNotes(in folder: URL?) {
        filing?.cancel()
        noteFiles = nil
        if let folder {
            do { noteFiles = try NoteFiles(folder: folder) } catch { isFolderGone = true }
        }
        NoteFiles.store(noteFiles)
        fileNotes()
    }

    /// A moment after the last change, so not every letter is a new file.
    private func fileNotes() {
        guard noteFiles != nil else { return }
        let before = filing
        before?.cancel()
        filing = Task {
            await before?.value
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let files = noteFiles else { return }
            let time = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(time) }
            let texts = notes.map { NoteFiles.Text(id: $0.book.id, title: $0.book.title, text: notesText(of: $0.book, $0.lines, closings(in: $0.book))) }
            do {
                let written = try await files.write(texts)
                // Meanwhile another folder may have been chosen.
                guard noteFiles?.bookmark == files.bookmark, written != files else { return }
                noteFiles = written
            } catch {
                guard noteFiles?.bookmark == files.bookmark else { return }
                (noteFiles, isFolderGone) = (nil, true)
            }
            NoteFiles.store(noteFiles)
        }
    }

    // MARK: Lent notes

    func lent(in book: Book) -> [Lent] { saved?.lent?[book.id] ?? [] }

    /// Who has underlined what is at a place, and what they wrote.
    func lent(at place: String, in book: Book) -> [(from: String, line: Lent.Line)] {
        lent(in: book).flatMap { lent in lent.lines.filter { $0.place == place }.map { (from: lent.from, line: $0) } }
    }

    func borrow(_ lent: Lent) {
        let book = Clipping(title: lent.title, author: lent.author, text: "", from: 0, to: 0).book(among: books)
        if let book { setLent(self.lent(in: book).filter { $0.id != lent.id } + [lent], in: book) }
        borrowed = (lent, book)
    }

    func giveBack(_ lent: Lent, in book: Book) { setLent(self.lent(in: book).filter { $0.id != lent.id }, in: book) }

    /// One of them was found in the book.
    func settleLent(_ id: String, at place: String, in book: Book) {
        guard let (lent, line) = Lent.parts(of: id) else { return }
        var all = self.lent(in: book)
        guard let one = all.firstIndex(where: { $0.id == lent }), all[one].lines.indices.contains(line) else { return }
        all[one].lines[line].place = place
        // There may be hundreds, one after another.
        saved?.lent?[book.id] = all
        writeSoon()
    }

    private func setLent(_ lent: [Lent], in book: Book) {
        guard saved != nil else { return }
        let all = (saved!.lent ?? [:]).merging([book.id: lent]) { $1 }
        saved!.lent = all
        write()
    }

    // MARK: Collections

    var folders: [Folder] { saved?.folders ?? [] }
    func folder(_ id: Folder.ID) -> Folder? { folders.first { $0.id == id } }
    func books(in folder: Folder) -> [Book] { folder.books.compactMap(book) }

    func put(_ books: [Book.ID], in folder: Folder) {
        let new = books.filter { !folder.books.contains($0) }
        guard !new.isEmpty else { return }
        change(folder, to: folder.books + new) { try await $0.put(new, in: folder.id) }
    }

    func take(_ books: [Book.ID], outOf folder: Folder) {
        change(folder, to: folder.books.filter { !books.contains($0) }) { try await $0.take(books, outOf: folder.id) }
    }

    func delete(_ folder: Folder) {
        Task {
            do {
                try await signedIn.deleteFolder(folder.id)
                keep(folders.filter { $0.id != folder.id })
            } catch { folderProblem = why(error) }
        }
    }

    /// A new one when `folder` is nil. Answers with what went wrong, if anything did.
    func save(_ folder: Folder?, name: String, books: [Book.ID]) async -> LocalizedStringResource? {
        do {
            let server = try signedIn
            guard var folder else {
                let made = try await server.makeFolder(name, books: books)
                keep(folders + [made])
                return nil
            }
            let new = books.filter { !folder.books.contains($0) }, gone = folder.books.filter { !books.contains($0) }
            if name != folder.name { folder = try await server.rename(folder.id, to: name) }
            // First the new ones, so it is never empty on the way.
            if !new.isEmpty { folder = try await server.put(new, in: folder.id) }
            if !gone.isEmpty { folder = try await server.take(gone, outOf: folder.id) }
            keep(folders.filter { $0.id != folder.id } + [folder])
            return nil
        } catch {
            return why(error)
        }
    }

    /// Shown at once, and put back if the server says no.
    private func change(_ folder: Folder, to books: [Book.ID], _ tell: @escaping (Server) async throws -> Folder) {
        let changed = Folder(id: folder.id, name: folder.name, books: books)
        keep(folders.map { $0.id == folder.id ? changed : $0 })
        Task {
            do {
                let answer = try await tell(signedIn)
                keep(folders.map { $0.id == folder.id ? answer : $0 })
            } catch {
                keep(folders.map { $0.id == folder.id ? folder : $0 })
                folderProblem = why(error)
            }
        }
    }

    private func keep(_ folders: [Folder]) {
        saved?.folders = folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        write()
    }

    private func why(_ error: Error) -> LocalizedStringResource {
        reason(error)
    }

    /// The books something is underlined in, and what. The one with the newest line first.
    var notes: [(book: Book, lines: [Underline])] {
        books.map { (book: $0, lines: lines(in: $0)) }.filter { !$0.lines.isEmpty }.sorted { a, b in
            (a.lines.compactMap(\.madeAt).max() ?? 0) > (b.lines.compactMap(\.madeAt).max() ?? 0)
        }
    }
    /// The passages. A word by itself says nothing on another day.
    private var allLines: [(book: Book, line: Underline)] { books.flatMap { book in lines(in: book).filter { !$0.isWord }.map { (book: book, line: $0) } } }

    /// The same as the widget shows.
    var lineOfTheDay: (book: Book, line: Underline)? {
        Glance.line(of: allLines, on: Calendar.current.date(byAdding: .day, value: Testing.days, to: .now) ?? .now) { $0.line.madeAt ?? 0 }
    }

    /// Puts a book on the server, and on the shelf.
    func add(_ file: Data, named name: String) async throws {
        if isHere { return try await keepHere(file, named: name) }
        guard let server else { throw ServerError.signedOut }
        try await server.add(file, named: name)
        await refresh()
    }

    /// From the phone, one at a time. They come on the shelf as they are added.
    func add(_ files: [URL]) {
        guard !files.isEmpty else { return }
        if let adding { self.adding = (adding.done, adding.of + files.count) } else { adding = (0, files.count) }
        let before = importing
        importing = Task {
            await before?.value
            var fetchedAt = Date.now
            for (index, file) in files.enumerated() {
                let isLent = file.startAccessingSecurityScopedResource()
                defer { if isLent { file.stopAccessingSecurityScopedResource() } }
                do {
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    if size > 1_000_000_000 { throw ServerError.status(413) }
                    let isText = file.pathExtension.lowercased() == "txt" && size < 20_000_000, areNotes = file.pathExtension.lowercased() == Lent.ending
                    let (data, clippings, lent) = try await Task.detached {
                        let data = try Data(contentsOf: file, options: .mappedIfSafe)
                        return (data, isText ? Clipping.read(String(decoding: data, as: UTF8.self)) : [], areNotes ? Lent.read(data) : nil)
                    }.value
                    if let lent { borrow(lent) } else if areNotes { throw ServerError.status(422) } else if clippings.isEmpty { if isHere { try await keepHere(data, named: file.lastPathComponent) } else { try await signedIn.add(data, named: file.lastPathComponent) } } else { keep(clippings) }
                    // Another app's copy, made for us.
                    if file.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: file) }
                } catch {
                    notAdded.append((file.lastPathComponent, reason(error)))
                }
                if let now = adding { adding = (now.done + 1, now.of) }
                // They come on the shelf along the way, but with many of them not after each.
                guard index == files.count - 1 || fetchedAt < .now - 8 else { continue }
                await refresh()
                fetchedAt = .now
            }
            if let now = adding, now.done >= now.of { adding = nil }
        }
    }

    /// Whether it has been said that shared pages wait for room, which needn't be told each time the app is opened.
    @ObservationIgnored private var hasSaidFull = false

    /// The pages shared from Safari since last, and the one that was asked for here.
    func save(_ link: String? = nil) {
        let asked: URL?
        if let link {
            guard let url = SavedPage.address(from: link) else { return notAdded.append((link, "That isn’t a link to a page")) }
            asked = try? SavedPage(url: url).keep()
            guard asked != nil else { return }
        } else {
            asked = nil
        }
        // They wait until there is a library, which is what makes books of them.
        guard isSignedIn, !SavedPage.waiting().isEmpty else { return }
        let before = importing
        importing = Task {
            await before?.value
            for (file, page) in SavedPage.waiting() {
                guard let page else {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                if let adding { self.adding = (adding.done, adding.of + 1) } else { adding = (0, 1) }
                defer { if let now = adding { adding = now.done + 1 >= now.of ? nil : (now.done + 1, now.of) } }
                do { try await signedIn.save(page) } catch {
                    // Only the one that was just asked for has somebody waiting for the answer. The others are sent the next time.
                    let isAsked = file.lastPathComponent == asked?.lastPathComponent
                    switch error {
                    case ServerError.signedOut:
                        needsLogin = true
                        return
                    case let error as URLError where !isAsked && error.code != .timedOut: return
                    // The library is full, or isn't paid for. Nothing is thrown away for that.
                    case ServerError.status(402), ServerError.status(507):
                        if isAsked { try? FileManager.default.removeItem(at: file) }
                        if isAsked || !hasSaidFull { notAdded.append((page.url, reason(error))) }
                        hasSaidFull = true
                        return
                    case is URLError where !isAsked && !SavedPage.isOld(file), ServerError.status(500...) where !isAsked && !SavedPage.isOld(file): continue
                    // Shared twice, it is there all the same.
                    case ServerError.status(409) where !isAsked: break
                    case ServerError.status(422): notAdded.append((page.url, "The page couldn’t be made into a book"))
                    default: notAdded.append((page.url, reason(error)))
                    }
                }
                try? FileManager.default.removeItem(at: file)
                await refresh()
            }
        }
    }

    /// What came of the notes from a Kindle: how many are new, how many aren't at a passage, and the books that aren't here.
    var fromKindle: (added: Int, alone: Int, strange: [String])?

    func keep(_ clippings: [Clipping]) {
        var added = 0, strange: [String] = [], known: [String: Book?] = [:], mine: [Book.ID: [Underline]] = [:]
        for clipping in clippings where !clipping.text.isEmpty {
            let name = "\(clipping.title) \(clipping.author)", book = known[name] ?? clipping.book(among: books)
            if known.updateValue(book, forKey: name) == nil, book == nil { strange.append(clipping.title) }
            if let book { mine[book.id, default: []].append(Underline(clipping)) }
        }
        for (id, new) in mine {
            guard let book = book(id) else { continue }
            setLines(in: book) { lines in
                var here = Dictionary(lines.indices.map { (lines[$0].text, $0) }, uniquingKeysWith: { first, _ in first })
                for line in new {
                    if let known = here[line.text] {
                        // The note may have been written after the passage came here.
                        guard lines[known].note.isEmpty, !line.note.isEmpty else { continue }
                        lines[known].note = line.note
                    } else {
                        here[line.text] = lines.count
                        lines.append(line)
                    }
                    added += 1
                }
                lines = lines.sorted { $0.fraction < $1.fraction }
            }
        }
        fromKindle = (added, clippings.count { $0.text.isEmpty }, strange)
    }

    /// Answers with what went wrong, if anything did.
    func change(_ book: Book, to details: BookDetails, cover: Data?) async -> LocalizedStringResource? {
        if book.isHere {
            changeHere(book, to: details, cover: cover)
            return nil
        }
        do {
            let server = try signedIn, old = BookDetails(book)
            if details != old { try await server.change(book.id, to: details, from: old) }
            if let cover { try await server.setCover(cover, of: book.id) }
            await refresh()
            return nil
        } catch {
            return reason(error)
        }
    }

    /// From the server, and with it from every device.
    func delete(_ book: Book) async -> LocalizedStringResource? {
        do {
            if !book.isHere { try await signedIn.delete(book.id) }
            forget(book)
            await refresh()
            return nil
        } catch {
            return reason(error)
        }
    }

    /// The book and everything about it, on this phone.
    private func forget(_ book: Book) {
        removeFile(of: book)
        saved?.books.removeAll { $0.id == book.id }
        saved?.own?.removeAll { $0.id == book.id }
        try? FileManager.default.removeItem(at: Self.ownCover(of: book.id))
        saved?.lines?[book.id] = nil
        saved?.closings?[book.id] = nil
        saved?.lent?[book.id] = nil
        saved?.bookmarks[book.id] = nil
        saved?.places[book.id] = nil
        saved?.resting?[book.id] = nil
        saved?.finished?[book.id] = nil
        saved?.unsent.remove(book.id)
        write()
    }

    /// Where words are in the text of the books. Nothing without the server.
    func search(_ words: String) async -> [FoundBook] {
        guard words.count > 2, let found = try? await signedIn.search(words) else { return [] }
        return found.filter { book($0.id) != nil }
    }

    /// The books that have exactly these words in a row. Nil when the server can't be asked.
    func booksSaying(_ phrase: String) async -> [FoundBook]? { try? await signedIn.search("\"\(phrase)\"").filter { book($0.id) != nil } }

    /// Tells the server what is written in a book it can't open itself, once, so words can be found in it from the shelf.
    func tellText(of book: Book, _ texts: () async -> [BookText]?) async {
        guard !book.isHere, ["pdf", "mobi", "azw3", "fb2"].contains(book.format) else { return }
        // The page is set first.
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled, let server = try? signedIn, (try? await server.lacksText(of: book.id)) == true, let parts = await texts(), !Task.isCancelled else { return }
        try? await server.tell(parts, of: book.id)
    }

    /// What else there is by the author and isn't in the same series, the oldest first.
    func others(by book: Book) -> [Book] {
        let authors = Set(book.authors), inSeries = Set(series(of: book).map(\.id) + [book.id])
        return books.filter { !inSeries.contains($0.id) && !authors.isDisjoint(with: $0.authors) }.sorted { ($0.year ?? "9999", $0.title) < ($1.year ?? "9999", $1.title) }
    }

    /// The others in the series, as they follow each other.
    func series(of book: Book) -> [Book] {
        guard let series = book.inSeries else { return [] }
        return books.filter { $0.id != book.id && $0.inSeries?.name == series.name }.sorted { ($0.inSeries?.number ?? "").localizedStandardCompare($1.inSeries?.number ?? "") == .orderedAscending }
    }

    /// The first after this in its series that hasn't been read. After an article it is the newest of the others.
    func next(after book: Book) -> Book? {
        if book.page != nil { return books.filter { $0.page != nil && $0.id != book.id && place(in: $0)?.isFinished != true }.max { $0.addedAt < $1.addedAt } }
        guard let number = book.inSeries?.number, !number.isEmpty else { return nil }
        return series(of: book).first { ($0.inSeries?.number ?? "").localizedStandardCompare(number) == .orderedDescending && place(in: $0)?.isFinished != true && $0.isReadable }
    }

    /// Up to three on the shelf that haven't been begun and have something to do with this one: by the same author, or in a collection with it.
    func near(_ book: Book) -> [Book] {
        guard book.page == nil else { return [] }
        let beside = Set(folders.filter { $0.books.contains(book.id) }.flatMap(\.books)), near = others(by: book)
        let all = near + books.filter { beside.contains($0.id) && $0.id != book.id && !near.contains($0) }
        return Array(all.filter { $0.isReadable && $0.page == nil && place(in: $0)?.isStarted != true && place(in: $0)?.isFinished != true }.prefix(3))
    }

    func removePaperBook(_ book: Book) {
        saved?.paper?.removeAll { $0.id == book.id }
        saved?.lines?[book.id] = nil
        write()
    }

    // MARK: What the server can find out

    func lookUp(of line: Underline, in book: Book) -> Asking? { lookUps["\(book.id) \(line.id)"] }

    /// Goes on also when the note is closed, so the answer is there the next time.
    func lookUp(_ line: Underline, in book: Book) {
        let name = "\(book.id) \(line.id)"
        guard let server, lookUps[name] != .asking else { return }
        lookUps[name] = .asking
        Task {
            do {
                let answer = try await server.lookUp((line.text, line.before, line.after), in: book, language: "en")
                change(line, in: book) { $0.answer = answer }
                lookUps[name] = nil
            } catch {
                lookUps[name] = .failed(reason(error))
                // It may be the reader's own key, and then the server knows what is wrong.
                await lookAtPlan()
                if let problem = plan?.ai?.problem, error as? ServerError == .status(502) { lookUps[name] = .failed("\(problem)") }
            }
        }
    }

    /// Only Bogreol does it, and Bogreol is also what keeps the time that is read.
    var canLookUp: Bool { keepsReading && plan?.canFind != false }
    /// It could, if it had a key.
    var lacksKey: Bool { keepsReading && plan?.canFind == false && plan?.ai?.takesKey == true }

    private var signedIn: Server {
        get throws {
            guard let server else { throw ServerError.signedOut }
            return server
        }
    }

    func reason(_ error: Error) -> LocalizedStringResource {
        switch error {
        case ServerError.status(404): return "Your server can’t do this"
        case ServerError.status(409): return "It is already in your library"
        case ServerError.status(413): return "The file is over 1 GB"
        case ServerError.status(415): return "This kind of file can’t be added"
        case ServerError.status(422): return "The file can’t be read"
        case ServerError.status(507): return "There isn’t room for it on your server"
        case let error as CocoaError where error.code == .fileWriteOutOfSpace: return "There isn’t room for it on this phone"
        case ServerError.status(429): return "That was a lot this month. There is more next month"
        case ServerError.signedOut:
            if isHere { return "It takes a library" }
            needsLogin = true
            return "Sign in again"
        case let error as URLError where error.code != .timedOut: return "You have to be online for this"
        default: return "There was no answer. Try again later"
        }
    }

    // MARK: Finished

    func setFinished(_ isFinished: Bool, _ book: Book) {
        // Unread, it begins at the first page.
        var place = isFinished ? place(in: book) ?? Place(place: nil, fraction: 0, isFinished: true, updatedAt: 0) : Place(place: nil, fraction: 0, isFinished: false, updatedAt: 0)
        place.isFinished = isFinished
        place.again = nil
        place.updatedAt = Date.now.timeIntervalSince1970 * 1000
        save(place, in: book)
    }

    /// From the first page, and the time before still counts.
    func readAgain(_ book: Book) { save(Place(place: nil, fraction: 0, isFinished: false, updatedAt: Date.now.timeIntervalSince1970 * 1000, again: true), in: book) }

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
            if isOffline { isOffline = false }
            isUnwritten = true
        }
        sending = task
        await task.value
    }

    private func noteFailure(_ error: Error) {
        if error as? ServerError == .signedOut { needsLogin = true } else if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
            isOffline = true
            tryAgain()
        }
    }

    /// While the app is open it asks for the server now and then, so what was read without it is sent as soon as it is back. On a
    /// long journey it asks less and less often, since each time costs battery.
    private func tryAgain() {
        guard trying == nil else { return }
        misses += 1
        let wait = [30, 60, 120, 300][min(misses, 4) - 1]
        trying = Task {
            try? await Task.sleep(for: .seconds(wait))
            trying = nil
            // When the app is opened again it asks by itself.
            if isOffline, UIApplication.shared.applicationState == .active { await refresh() }
        }
    }

    // MARK: Widgets

    /// Writes down what the widgets show, when it has changed. Called when the app is left, not at every page.
    func tellWidgets() {
        telling?.cancel()
        // iOS stops an app that doesn't end in time.
        let time = UIApplication.shared.beginBackgroundTask { [weak self] in self?.telling?.cancel() }
        telling = Task {
            defer { UIApplication.shared.endBackgroundTask(time) }
            await writeGlance()
            // The server counts the days. Without it they are as they were, and what it hasn't got yet.
            guard !Task.isCancelled, keepsReading, (try? await reading(in: nil)) != nil else { return }
            await writeGlance()
        }
    }

    private func writeGlance() async {
        let book = current
        let reading = book.map { Glance.Reading(id: $0.id, title: $0.title, author: $0.author, fraction: place(in: $0)?.fraction ?? 0, pages: pages(in: $0), updatedAt: $0.updatedAt) }
        let lines = allLines.map { Glance.Line(id: $0.line.id, text: String($0.line.text.prefix(400)), book: $0.book.id, title: $0.book.title, madeAt: $0.line.madeAt ?? 0) }
        var glance = Glance(reading: reading, lines: lines)
        if let year = isHere ? yearHere(nil) : keepsReading ? lastYear : nil {
            let unsent = isHere ? [:] : Dictionary((saved?.sittings ?? []).map { (Glance.day(Date(timeIntervalSince1970: $0.startedAt / 1000)), $0.seconds) }, uniquingKeysWith: +)
            glance.keep(year.days.merging(unsent, uniquingKeysWith: +), after: told ?? Glance.read())
        }
        guard glance != told else { return }
        var cover: Data?
        if let book, let image = await Covers.shared.image(of: book, from: self), image.size.height > 0 {
            let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 480 * image.size.width / image.size.height, height: 480))
            cover = small?.jpegData(compressionQuality: 0.85)
        }
        if Task.isCancelled { return }
        told = glance
        glance.write(cover: cover)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// So a book can be found from the Home Screen.
    private func tellSpotlight() {
        // Only what is new. iOS reads through everything it is told, and with many books that is heavy work.
        let known = UserDefaults.standard.dictionary(forKey: "indexed") as? [String: String]
        let books = Dictionary(books.filter(\.isReadable).map { ($0.id, $0) }) { $1 }, now = books.mapValues { "\($0.title)\n\($0.author)" }
        guard now != known, !isIndexing else { return }
        isIndexing = true
        Task {
            defer { isIndexing = false }
            let index = CSSearchableIndex.default(), new = books.values.filter { known?[$0.id] != now[$0.id] }, gone = (known ?? [:]).keys.filter { now[$0] == nil }
            do {
                if known == nil { try await index.deleteAllSearchableItems() }
                if !gone.isEmpty { try await index.deleteAppEntities(identifiedBy: gone, ofType: BookEntity.self) }
                if !new.isEmpty { try await index.indexAppEntities(new.map(BookEntity.init)) }
                UserDefaults.standard.set(now, forKey: "indexed")
                Shortcuts.updateAppShortcutParameters()
            } catch {
                // Tried again the next time the books are fetched.
            }
        }
    }

    // MARK: Files

    static func file(of book: Book) -> URL { booksFolder.appending(path: "\(book.id.replacing("/", with: "_")).\(book.format)") }

    /// Those that are on their way, so whoever wants one that is waits for it.
    @ObservationIgnored private var fetching: [String: Task<Bool, Never>] = [:]
    /// When the next in a series was last tried.
    @ObservationIgnored private var triedAt: [String: Date] = [:]

    /// Fetches the book unless it is on the phone already. True when it can be opened. One the reader hasn't asked for fails without a word.
    @discardableResult
    func fetch(_ book: Book, isAsked: Bool = true) async -> Bool {
        if onPhone.contains(book.id) { return true }
        guard let server else { return false }
        let task = fetching[book.id] ?? Task { await bring(book, from: server) }
        fetching[book.id] = task
        if isAsked { downloads[book.id] = .fetching }
        let isHere = await task.value
        if fetching[book.id] == task { fetching[book.id] = nil }
        guard self.server === server else {
            downloads[book.id] = nil
            return false
        }
        if isHere { downloads[book.id] = nil } else if isAsked { downloads[book.id] = .failed }
        return isHere
    }

    private func bring(_ book: Book, from server: Server) async -> Bool {
        do {
            let file = try await server.download(book.id)
            // Meanwhile someone may have signed out, or the book was deleted.
            guard self.server === server, books.contains(where: { $0.id == book.id }) else {
                try? FileManager.default.removeItem(at: file)
                return false
            }
            let target = Self.file(of: book)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: file, to: target)
            onPhone.insert(book.id)
            return true
        } catch {
            if self.server === server { noteFailure(error) }
            return false
        }
    }

    /// One after the other, as for a journey.
    func fetch(all books: [Book]) {
        let server = server
        Task { for book in books where book.isReadable && book.isOnServer && self.server === server { await fetch(book) } }
    }

    /// Near the end of a book the next in its series comes to the phone, so it is there also without a network. A large one waits for the reader.
    func fetchNext(after book: Book) {
        guard let next = next(after: book), !onPhone.contains(next.id), fetching[next.id] == nil, next.size < 30_000_000, triedAt[next.id].map({ $0 < .now - 180 }) ?? true else { return }
        triedAt[next.id] = .now
        Task { await fetch(next, isAsked: false) }
    }

    /// Only the copy: a book that is nowhere else is deleted by `forget`.
    func removeFile(of book: Book) {
        try? FileManager.default.removeItem(at: Self.file(of: book))
        onPhone.remove(book.id)
    }

    func cover(of book: Book, small: Bool) async -> Data? {
        book.isHere ? try? Data(contentsOf: Self.ownCover(of: book.id)) : try? await server?.cover(of: book.id, small: small)
    }

    private func lookForFiles() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.booksFolder, includingPropertiesForKeys: nil)) ?? []
        onPhone = Set(files.map { $0.deletingPathExtension().lastPathComponent })
    }

    private func removeFiles() {
        for folder in Self.folders {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        Covers.shared.forget()
        (latest, left) = ([:], [:])
        writeLatest()
        onPhone = []
        downloads = [:]
        for task in fetching.values { task.cancel() }
        (fetching, triedAt) = ([:], [:])
    }

    /// Away from the screen's own work: with many books it takes longer than a page may take to turn.
    /// One at a time, so nothing older is written on top, and nothing is left after signing out.
    private func write() {
        (isStale, isUnwritten) = (true, false)
        latest = [:]
        guard writer == nil else { return }
        let time = UIApplication.shared.beginBackgroundTask()
        writer = Task {
            while isStale {
                isStale = false
                await Self.write(saved)
            }
            writer = nil
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    /// The app is left. What could wait is written now.
    func leave() { if isUnwritten { write() } }

    private func writeLatest() {
        let latest = latest, before = placing, time = UIApplication.shared.beginBackgroundTask()
        placing = Task {
            await before?.value
            await Self.write(latest)
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    @concurrent private static func write(_ latest: [String: Place]) async {
        guard !latest.isEmpty else {
            try? FileManager.default.removeItem(at: latestFile)
            return
        }
        try? JSONEncoder().encode(latest).write(to: latestFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @concurrent private static func write(_ saved: Saved?) async {
        guard let saved else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
