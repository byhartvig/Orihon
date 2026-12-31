import Foundation

nonisolated enum ServerError: Error, Equatable {
    case wrongLogin
    case signedOut
    case notAServer
    case status(Int)
}

nonisolated struct Tokens: Codable, Sendable {
    var access: String
    var refresh: String
}

/// Speaks Audiobookshelf's API, which Bogreol follows.
actor Server {
    let address: URL
    private var tokens: Tokens
    private var refreshing: Task<Void, Error>?
    /// The last answers that have a name, so the server needn't send the same once more. Only Bogreol names them.
    private var known: [String: (tag: String, value: any Sendable)] = [:]

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    init(address: URL, tokens: Tokens) {
        self.address = address
        self.tokens = tokens
    }

    private struct Login: Decodable {
        struct User: Decodable {
            var username: String
            var accessToken: String
            var refreshToken: String
        }
        var user: User
    }

    /// "books.example.com" is enough. Plain http is only for servers on the same network; iOS stops the rest.
    static func address(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host() != nil, ["http", "https"].contains(url.scheme) else { return nil }
        return url
    }

    typealias SignedIn = (server: Server, username: String, tokens: Tokens)

    static func signIn(address: URL, username: String, password: String) async throws -> SignedIn {
        try await signIn(address, "login", ["username": username, "password": password])
    }

    /// With the code a Bogreol shows on the web. It works once, and only for a few minutes.
    static func signIn(_ link: SignInLink) async throws -> SignedIn {
        try await signIn(link.server, "auth/link", ["code": link.code])
    }

    private static func signIn(_ address: URL, _ path: String, _ body: [String: String]) async throws -> SignedIn {
        var request = URLRequest(url: address.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("true", forHTTPHeaderField: "x-return-tokens")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: throw ServerError.wrongLogin
        case 429: throw ServerError.status(429)
        default: throw ServerError.notAServer
        }
        guard let user = try? JSONDecoder().decode(Login.self, from: data).user else { throw ServerError.notAServer }
        let tokens = Tokens(access: user.accessToken, refresh: user.refreshToken)
        return (Server(address: address, tokens: tokens), user.username, tokens)
    }

    // MARK: Calls

    func progress() async throws -> [MediaProgress] {
        struct User: Decodable { var mediaProgress: [MediaProgress] }
        return try await decode(User.self, from: request("api/me")).mediaProgress
    }

    /// `isNew` is false when nothing has changed since last.
    func books() async throws -> (books: [Book], isNew: Bool) {
        struct Libraries: Decodable {
            struct Library: Decodable { var id: String; var mediaType: String }
            var libraries: [Library]
        }
        struct Items: Decodable { var results: [Item] }
        var books: [Book] = [], isNew = false
        for library in try await decode(Libraries.self, from: request("api/libraries")).libraries where library.mediaType == "book" {
            let found = try await unlessKnown(request("api/libraries/\(library.id)/items", query: [URLQueryItem(name: "limit", value: "0"), URLQueryItem(name: "minified", value: "1")])) { try JSONDecoder().decode(Items.self, from: $0).results.compactMap(\.book) }
            books += found.value
            if found.isNew { isNew = true }
        }
        return (books, isNew)
    }

    func save(_ place: Place, of book: String) async throws {
        struct Body: Encodable {
            var ebookLocation: String?
            var ebookProgress: Double
            var isFinished: Bool
            var lastUpdate: Double
            var again: Bool?
            enum Keys: CodingKey { case ebookLocation, ebookProgress, isFinished, lastUpdate, again }
            func encode(to encoder: Encoder) throws {
                var all = encoder.container(keyedBy: Keys.self)
                // Said also when there is none. Left out, the server would keep the old one.
                try all.encode(ebookLocation, forKey: .ebookLocation)
                try all.encode(ebookProgress, forKey: .ebookProgress)
                try all.encode(isFinished, forKey: .isFinished)
                try all.encode(lastUpdate, forKey: .lastUpdate)
                try all.encodeIfPresent(again, forKey: .again)
            }
        }
        var request = request("api/me/progress/\(book)")
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(Body(ebookLocation: place.place, ebookProgress: place.fraction, isFinished: place.isFinished, lastUpdate: place.updatedAt, again: place.again))
        _ = try await data(for: request)
    }

    /// What can be found out about a passage. Only Bogreol can do this; another server answers 404.
    func lookUp(_ line: (text: String, before: String, after: String), in book: Book, language: String) async throws -> Answer {
        // The server doesn't know the books on paper, or those only on this phone.
        let which = !book.isOnServer ? ["title": book.title, "author": book.author] : ["id": book.id]
        let question = ["passage": line.text, "before": line.before, "after": line.after, "language": language]
        return try JSONDecoder().decode(Answer.self, from: await ask("look-up", question.merging(which) { $1 }))
    }

    // MARK: What has been read

    /// Sending the same sitting again while it goes on only makes it longer. Only Bogreol keeps them; another server answers 404.
    func keep(_ sittings: [Sitting]) async throws {
        struct Body: Encodable { var zone: String; var sittings: [Sitting] }
        var request = request("api/bogreol/reading")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(Body(zone: TimeZone.current.identifier, sittings: sittings))
        _ = try await data(for: request)
    }

    /// This year when `year` is nil.
    func reading(in year: Int?) async throws -> ReadingYear {
        let query = [URLQueryItem(name: "zone", value: TimeZone.current.identifier)] + (year.map { [URLQueryItem(name: "year", value: "\($0)")] } ?? [])
        return try await decode(ReadingYear.self, from: request("api/bogreol/reading", query: query))
    }

    // MARK: The subscription

    func plan() async throws -> Plan { try await decode(Plan.self, from: request("api/bogreol/plan")) }
    func bought(_ transaction: String) async throws -> Plan { try await put(["transaction": transaction], "apple") }
    func setFinds(_ isOn: Bool) async throws -> Plan { try await put(["isOn": isOn], "finds") }
    /// The server tries the key before it is kept, so it takes a while.
    func setKey(_ key: String, of provider: String) async throws -> Plan { try await put(["provider": provider, "key": key], "ai", for: 70) }
    func removeKey() async throws -> Plan {
        var request = request("api/bogreol/ai")
        request.httpMethod = "DELETE"
        return try await decode(Plan.self, from: request)
    }
    func leave(_ password: String) async throws { _ = try await ask("leave", ["password": password]) }

    private func put(_ body: some Encodable, _ path: String, for seconds: TimeInterval = 20) async throws -> Plan {
        var request = request("api/bogreol/\(path)")
        request.timeoutInterval = seconds
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await decode(Plan.self, from: request)
    }

    /// Shows what was bought to the server. With an email and a password it makes the library; with only a password it sets a new one.
    /// Answers with the email of the library that is there.
    static func subscribe(at address: URL, _ transaction: String, email: String? = nil, password: String? = nil) async throws -> String? {
        struct Answer: Decodable { var email: String? }
        var request = URLRequest(url: address.appending(path: "bogreol/apple"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var body = ["transaction": transaction]
        (body["email"], body["password"]) = (email, password)
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request), status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ServerError.status(status) }
        return try JSONDecoder().decode(Answer.self, from: data).email
    }

    // MARK: Collections

    private struct Kept: Decodable {
        struct Member: Decodable { var id: String }
        var id: String
        var name: String
        var books: [Member]
        var folder: Folder { Folder(id: id, name: name, books: books.map(\.id)) }
    }

    /// Each time the book has been read, the latest last.
    func times(of book: String) async throws -> [ReadTime] {
        struct Answer: Decodable { var times: [ReadTime] }
        return try await decode(Answer.self, from: request("api/bogreol/reading/\(book)")).times
    }

    func folders() async throws -> [Folder] {
        struct All: Decodable { var collections: [Kept] }
        // The books in them are known already.
        return try await unlessKnown(request("api/collections", query: [URLQueryItem(name: "ids", value: "1")])) { try JSONDecoder().decode(All.self, from: $0).collections.map(\.folder) }.value
    }

    func makeFolder(_ name: String, books: [String]) async throws -> Folder {
        struct Where: Decodable { var libraryId: String }
        struct New: Encodable { var libraryId: String; var name: String; var books: [String] }
        // A collection belongs to the library its books are in.
        let library = try await decode(Where.self, from: request("api/items/\(books.first ?? "")")).libraryId
        return try await change("api/collections", New(libraryId: library, name: name, books: books))
    }

    func rename(_ folder: String, to name: String) async throws -> Folder { try await change("api/collections/\(folder)", ["name": name], method: "PATCH") }
    func put(_ books: [String], in folder: String) async throws -> Folder { try await change("api/collections/\(folder)/batch/add", ["books": books]) }
    func take(_ books: [String], outOf folder: String) async throws -> Folder { try await change("api/collections/\(folder)/batch/remove", ["books": books]) }

    func deleteFolder(_ folder: String) async throws {
        var request = request("api/collections/\(folder)")
        request.httpMethod = "DELETE"
        _ = try await data(for: request)
    }

    private func change(_ path: String, _ body: some Encodable, method: String = "POST") async throws -> Folder {
        var request = request(path)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await decode(Kept.self, from: request).folder
    }

    private func ask(_ path: String, _ body: [String: String]) async throws -> Data {
        var request = request("api/bogreol/\(path)")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(body)
        // It searches the web and reads what it finds.
        request.timeoutInterval = 90
        return try await data(for: request)
    }

    // MARK: The books themselves

    /// Words in the text of all the books. Only Bogreol knows this; another server answers 404.
    func search(_ words: String) async throws -> [FoundBook] {
        struct Answer: Decodable { var books: [FoundBook] }
        return try await decode(Answer.self, from: request("api/bogreol/search", query: [URLQueryItem(name: "q", value: words)])).books
    }

    /// Whether the server can't open the book itself, and hasn't been told what is in it. Only Bogreol asks; another server answers 404.
    func lacksText(of book: String) async throws -> Bool {
        struct Answer: Decodable { var isWanted: Bool }
        return try await decode(Answer.self, from: request("api/bogreol/text/\(book)")).isWanted
    }

    func tell(_ parts: [BookText], of book: String) async throws {
        var request = request("api/bogreol/text/\(book)")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(["parts": parts])
        _ = try await data(for: request)
    }

    func change(_ book: String, to details: BookDetails, from old: BookDetails) async throws {
        struct Name: Encodable { var name: String }
        struct Series: Encodable { var name: String; var sequence: String }
        struct Metadata: Encodable { var title: String?; var authors: [Name]?; var series: [Series]?; var description: String? }
        struct Body: Encodable { var metadata: Metadata }
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let authors = details.author.split(separator: ",").map { Name(name: trimmed(String($0))) }.filter { !$0.name.isEmpty }
        let series = trimmed(details.series).isEmpty ? [] : [Series(name: trimmed(details.series), sequence: trimmed(details.number))]
        var request = request("api/items/\(book)/media")
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        // What is left out stays as it is. The server may know more than is shown here, as a description in HTML or a second series.
        let metadata = Metadata(title: details.title == old.title ? nil : trimmed(details.title), authors: details.author == old.author ? nil : authors,
                                series: (details.series, details.number) == (old.series, old.number) ? nil : series, description: details.about == old.about ? nil : trimmed(details.about))
        request.httpBody = try JSONEncoder().encode(Body(metadata: metadata))
        _ = try await data(for: request)
    }

    /// Only Bogreol takes a picture this way; another server answers 404.
    func setCover(_ picture: Data, of book: String) async throws {
        var request = request("api/bogreol/cover", query: [URLQueryItem(name: "id", value: book)])
        request.httpMethod = "PUT"
        request.setValue("image/jpeg", forHTTPHeaderField: "content-type")
        request.httpBody = picture
        _ = try await data(for: request)
    }

    func delete(_ book: String) async throws {
        var request = request("api/items/\(book)")
        request.httpMethod = "DELETE"
        _ = try await data(for: request)
    }

    /// Puts a new book in the library. Only Bogreol can do this; another server answers 404.
    /// What is too big for one call is sent in parts.
    func add(_ file: Data, named name: String) async throws {
        guard file.count <= 100_000_000 else { return try await addInParts(file, named: name) }
        var request = request("api/bogreol/upload", query: [URLQueryItem(name: "filename", value: name)])
        request.httpMethod = "PUT"
        request.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
        request.httpBody = file
        request.timeoutInterval = 300
        _ = try await data(for: request)
    }

    /// Makes a small book of a page on the web, in the collection Articles. Only Bogreol can do this too.
    func save(_ page: SavedPage) async throws {
        var request = request("api/bogreol/page")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(page)
        // The server fetches its pictures first.
        request.timeoutInterval = 120
        _ = try await data(for: request)
    }

    private func addInParts(_ file: Data, named name: String) async throws {
        struct Coming: Decodable { var id: String; var part: Int }
        var begin = request("api/bogreol/parts", query: [URLQueryItem(name: "filename", value: name), URLQueryItem(name: "size", value: String(file.count))])
        begin.httpMethod = "POST"
        let coming = try JSONDecoder().decode(Coming.self, from: try await data(for: begin))
        guard coming.part > 0 else { throw URLError(.cannotParseResponse) }
        for (index, from) in stride(from: 0, to: file.count, by: coming.part).enumerated() {
            var request = request("api/bogreol/parts", query: [URLQueryItem(name: "id", value: coming.id), URLQueryItem(name: "part", value: String(index + 1))])
            request.httpMethod = "PUT"
            request.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
            request.httpBody = file.subdata(in: file.startIndex + from..<file.startIndex + min(from + coming.part, file.count))
            request.timeoutInterval = 300
            try await sendSurely(request, of: coming.id)
        }
        var end = request("api/bogreol/parts-sent", query: [URLQueryItem(name: "id", value: coming.id)])
        end.httpMethod = "POST"
        end.timeoutInterval = 300
        try await sendSurely(end, of: coming.id)
    }

    /// A network that was gone for a moment shouldn't cost all that has been sent. When it fails again, the server needn't wait for the rest.
    private func sendSurely(_ request: URLRequest, of upload: String) async throws {
        do {
            do { _ = try await data(for: request) } catch {
                if case ServerError.status(let status) = error, status < 500 { throw error }
                if case ServerError.signedOut = error { throw error }
                try await Task.sleep(for: .seconds(3))
                _ = try await data(for: request)
            }
        } catch {
            var stop = self.request("api/bogreol/parts", query: [URLQueryItem(name: "id", value: upload)])
            stop.httpMethod = "DELETE"
            _ = try? await data(for: stop)
            throw error
        }
    }

    /// Small it is large enough for the shelf. Only Bogreol makes them; another server sends the whole cover.
    func cover(of book: String, small: Bool) async throws -> Data {
        try await data(for: request("api/items/\(book)/cover", query: small ? [URLQueryItem(name: "small", value: "1")] : []))
    }

    /// The file is the caller's to move or delete.
    func download(_ book: String) async throws -> URL {
        try await authorized(for: request("api/items/\(book)/ebook")) {
            let (file, response) = try await Self.session.download(for: $0)
            // The system deletes its own copy as soon as this returns.
            let kept = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: file, to: kept)
            return (kept, response)
        }.0
    }

    func signOut() async {
        var request = request("logout")
        request.httpMethod = "POST"
        request.setValue(tokens.refresh, forHTTPHeaderField: "x-refresh-token")
        _ = try? await Self.session.data(for: request)
    }

    // MARK: Plumbing

    private func request(_ path: String, query: [URLQueryItem] = []) -> URLRequest {
        let url = address.appending(path: path)
        return URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
    }

    private func decode<T: Decodable>(_ type: T.Type, from request: URLRequest) async throws -> T {
        try JSONDecoder().decode(type, from: await data(for: request))
    }

    private func unlessKnown<T: Sendable>(_ request: URLRequest, _ read: @Sendable (Data) throws -> T) async throws -> (value: T, isNew: Bool) {
        let name = request.url?.absoluteString ?? "", before = known[name]
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let before { request.setValue(before.tag, forHTTPHeaderField: "if-none-match") }
        let (data, response) = try await authorized(for: request) { try await Self.session.data(for: $0) }
        let answer = response as? HTTPURLResponse
        if answer?.statusCode == 304, let value = before?.value as? T { return (value, false) }
        let value = try read(data)
        if let tag = answer?.value(forHTTPHeaderField: "etag") { known[name] = (tag, value) } else { known[name] = nil }
        return (value, true)
    }

    private func data(for request: URLRequest) async throws -> Data {
        try await authorized(for: request) { try await Self.session.data(for: $0) }.0
    }

    /// Sends a request with the login, renewing it once if it has run out.
    private func authorized<T: Sendable>(for request: URLRequest, _ send: @Sendable (URLRequest) async throws -> (T, URLResponse)) async throws -> (T, URLResponse) {
        var request = request
        for attempt in 0...1 {
            let used = tokens.access
            request.setValue("Bearer \(used)", forHTTPHeaderField: "authorization")
            let answer = try await send(request)
            let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0 {
                try await renew(used)
                continue
            }
            if status == 401 { throw ServerError.signedOut }
            guard (200..<300).contains(status) || status == 304 else { throw ServerError.status(status) }
            return answer
        }
        throw ServerError.signedOut
    }

    /// Several calls may fail at once; only the first one renews, and the others wait for it.
    private func renew(_ used: String) async throws {
        guard tokens.access == used else { return }
        if let refreshing { return try await refreshing.value }
        var request = request("auth/refresh")
        request.httpMethod = "POST"
        request.setValue(tokens.refresh, forHTTPHeaderField: "x-refresh-token")
        // The task keeps the new login itself. Whoever waits for it may go on before the one who began it.
        let task = Task { [request] in
            defer { refreshing = nil }
            let (data, response) = try await Self.session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: break
            case 401: throw ServerError.signedOut
            case let status: throw ServerError.status(status)
            }
            let user = try JSONDecoder().decode(Login.self, from: data).user
            tokens = Tokens(access: user.accessToken, refresh: user.refreshToken)
            Keychain.save(tokens)
        }
        refreshing = task
        try await task.value
    }
}
