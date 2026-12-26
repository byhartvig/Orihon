import Compression
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// What a file tells about its book, for the books that are only on this phone. In a library it is the server that reads them.
nonisolated struct OwnBook: Sendable {
    var title: String
    var author = ""
    var about: String?
    var publisher: String?
    var year: String?
    var language: String?
    var cover: Data?

    init(title: String) { self.title = title }

    /// Of a file named as they often are: "Title - Author". Nil when it is broken.
    static func read(_ file: Data, named name: String, _ format: String) -> OwnBook? {
        let parts = name.components(separatedBy: " - ")
        var book = OwnBook(title: parts[0].trimmingCharacters(in: .whitespaces))
        if parts.count > 1 { book.author = parts[1].trimmingCharacters(in: .whitespaces) }
        switch format {
        case "epub":
            guard let zip = Unzip(file) else { return nil }
            return zip.epub(book)
        case "cbz":
            guard let zip = Unzip(file) else { return nil }
            let first = zip.names.filter { ["jpg", "jpeg", "png", "webp"].contains(($0 as NSString).pathExtension.lowercased()) && !$0.hasPrefix("__MACOSX") }.min { $0.localizedStandardCompare($1) == .orderedAscending }
            guard let first else { return nil }
            book.cover = zip.read(first)
        default: break
        }
        return book
    }
}

/// Reads files out of a zip. Only what books use: stored as they are, or deflated.
nonisolated struct Unzip {
    private struct Entry { var method: Int, packed: Int, size: Int, at: Int }
    private let data: Data
    private var entries: [String: Entry] = [:]
    var names: [String] { Array(entries.keys) }
    /// More than any part of a book that is read here.
    private static let most = 40_000_000

    init?(_ file: Data) {
        // From the first byte, also when it was cut out of something else.
        data = file.startIndex == 0 ? file : Data(file)
        // The list is told of at the very end, before a comment that may be there.
        guard data.count >= 22, let end = (max(0, data.count - 65_557)...(data.count - 22)).reversed().first(where: { word($0) == 0x0605_4B50 }) else { return nil }
        var at = word(end + 16) ?? .max
        for _ in 0..<(half(end + 10) ?? 0) {
            guard word(at) == 0x0201_4B50, let flags = half(at + 8), let method = half(at + 10), let packed = word(at + 20), let size = word(at + 24),
                  let long = half(at + 28), let extra = half(at + 30), let comment = half(at + 32), let start = word(at + 42), at + 46 + long <= data.count else { return nil }
            // Locked files can't be read.
            if flags & 1 == 0 { entries[String(decoding: data[(at + 46)..<(at + 46 + long)], as: UTF8.self)] = Entry(method: method, packed: packed, size: size, at: start) }
            at += 46 + long + extra + comment
        }
    }

    private func byte(_ at: Int) -> Int? { at >= 0 && at < data.count ? Int(data[at]) : nil }
    private func half(_ at: Int) -> Int? { byte(at).flatMap { low in byte(at + 1).map { low | $0 << 8 } } }
    private func word(_ at: Int) -> Int? {
        guard at >= 0, at <= data.count - 4 else { return nil }
        return half(at).flatMap { low in half(at + 2).map { low | $0 << 16 } }
    }

    func read(_ name: String) -> Data? {
        guard let entry = entries[name], word(entry.at) == 0x0403_4B50, let long = half(entry.at + 26), let extra = half(entry.at + 28) else { return nil }
        let from = entry.at + 30 + long + extra
        guard from + entry.packed <= data.count, entry.size > 0, entry.packed > 0, entry.size <= Self.most else { return nil }
        let packed = data.subdata(in: from..<(from + entry.packed))
        if entry.method == 0 { return packed }
        guard entry.method == 8 else { return nil }
        var whole = Data(count: entry.size)
        let written = whole.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from in
                compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, to.count, from.bindMemory(to: UInt8.self).baseAddress!, from.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == entry.size ? whole : nil
    }

    /// A book tells about itself in its opf, and where that is in container.xml.
    func epub(_ named: OwnBook) -> OwnBook? {
        guard let container = read("META-INF/container.xml"), let path = Tags(container).all.first(where: { $0.name == "rootfile" })?.attributes["full-path"], let opf = read(path) else { return nil }
        let tags = Tags(opf).all
        func said(_ name: String) -> String? { tags.first { $0.name == name && !$0.words.isEmpty }?.words }
        var book = named
        if let title = said("title") { book.title = title }
        let makers = tags.filter { $0.name == "creator" && !$0.words.isEmpty }
        // Who drew or translated it is said there too. Epub 3 tells it in another tag, about the maker's id.
        let roles = Dictionary(tags.filter { $0.name == "meta" && $0.attributes["property"] == "role" }.map { ($0.attributes["refines"] ?? "", $0.words) }) { first, _ in first }
        let authors = makers.filter { ($0.attributes["role"] ?? roles["#\($0.attributes["id"] ?? "")"] ?? "aut") == "aut" }
        if !makers.isEmpty { book.author = (authors.isEmpty ? makers : authors).map(\.words).joined(separator: ", ") }
        book.about = said("description")?.replacing(/<[^>]*>/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        book.publisher = said("publisher")
        book.language = said("language")
        if let year = said("date")?.prefix(4), year.count == 4, year.allSatisfy(\.isNumber) { book.year = String(year) }

        let items = tags.filter { $0.name == "item" }, id = tags.first { $0.name == "meta" && $0.attributes["name"] == "cover" }?.attributes["content"]
        let cover = items.first { $0.attributes["properties"]?.split(separator: " ").contains("cover-image") == true } ?? items.first { id != nil && $0.attributes["id"] == id }
        if let cover, cover.attributes["media-type"]?.hasPrefix("image/") == true, let href = cover.attributes["href"] {
            book.cover = read(Self.path(of: href.removingPercentEncoding ?? href, from: path))
        }
        return book
    }

    /// Where a file is, told from where another one is.
    private static func path(of href: String, from file: String) -> String {
        var parts = file.split(separator: "/").dropLast().map(String.init)
        for part in href.split(separator: "/") {
            switch part {
            case ".": break
            case "..": _ = parts.popLast()
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }
}

/// The tags in a small piece of XML, one after the other, without the prefixes of their names.
private nonisolated final class Tags: NSObject, XMLParserDelegate {
    struct Tag { var name: String, attributes: [String: String], words = "" }
    private(set) var all: [Tag] = []
    private var open: [Int] = []

    init(_ xml: Data) {
        super.init()
        let parser = XMLParser(data: xml)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        _ = parser.parse()
        for index in all.indices { all[index].words = all[index].words.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    }

    private func short(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        open.append(all.count)
        all.append(Tag(name: short(name), attributes: Dictionary(attributes.map { (short($0.key), $0.value) }) { first, _ in first }))
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { _ = open.popLast() }
    func parser(_ parser: XMLParser, foundCharacters words: String) { if let last = open.last { all[last].words += words } }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { if let last = open.last { all[last].words += String(decoding: block, as: UTF8.self) } }
}
