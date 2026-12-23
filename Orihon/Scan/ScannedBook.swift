import Foundation

/// A book on its way from paper. The pages are put in order by the numbers printed on them, so one that was missed can be scanned later.
nonisolated struct ScannedBook: Codable, Sendable, Equatable {
    struct Leaf: Codable, Sendable, Equatable { var place: Int; var page: ScannedPage }

    var id = UUID().uuidString
    var title = ""
    var author = ""
    /// In the order of the book.
    private(set) var leaves: [Leaf] = []
    /// Pages with nothing on them.
    private(set) var empty: Set<Int> = []
    /// The page the last one turned out to be.
    private(set) var last: Int?
    /// Whether the places are the numbers printed in the book. Until one has been read, the pages are only counted.
    private(set) var isNumbered = false

    /// The numbers that were jumped over.
    var missing: [Int] {
        guard isNumbered, let first = leaves.first(where: { $0.page.number != nil })?.place, let end = leaves.last?.place, first < end else { return [] }
        let there = Set(leaves.map(\.place)).union(empty)
        return (first...end).filter { !there.contains($0) }
    }

    /// Returns how many pages were new. A page that was already there is only replaced, by the reading with most words.
    @discardableResult mutating func add(_ opening: PageMaker.Opening) -> Int {
        let pages = opening.sheets.map(\.page).filter { !$0.parts.isEmpty }
        guard let first = pages.first else { return 0 }
        // The same pages again.
        let known = pages.map { page in
            let pairs = page.pairs, near = [last, page.number, leaves.last?.place].compactMap { $0 }
            return leaves.firstIndex { leaf in near.contains { abs($0 - leaf.place) < 5 } && ScannedPage.isSame(leaf.page.pairs, pairs) }
        }
        if known.allSatisfy({ $0 != nil }) {
            for (index, page) in zip(known, pages) {
                guard let index else { continue }
                if page.words.count > leaves[index].page.words.count {
                    let number = leaves[index].page.number
                    leaves[index].page = page
                    leaves[index].page.number = page.number ?? number
                }
                last = leaves[index].place
            }
            return 0
        }

        let next = last.map { $0 + 1 }.flatMap { missing.contains($0) ? $0 : nil } ?? (leaves.last.map { max($0.place, empty.max() ?? $0.place) + 1 } ?? 1)
        // Two pages side by side that agree can be trusted. A number by itself may have been read wrongly, and must be near.
        var place = next
        if pages.count == 2, let a = first.number, let b = pages[1].number, b == a + 1 {
            place = settle(a, expected: next)
        } else if let (offset, number) = pages.enumerated().lazy.compactMap({ offset, page in page.number.map { (offset, $0) } }).first(where: { offset, number in
            let start = number - offset
            return isNumbered ? start == next || missing.contains(start) || (next...next + 12).contains(start) : (next...next + 60).contains(start)
        }) {
            place = settle(number - offset, expected: next)
        }

        var added = 0
        for (offset, page) in pages.enumerated() {
            if let known = known[offset] {
                last = leaves[known].place
                continue
            }
            var at = place + offset
            // Another page is there already, so the number can't be right.
            if leaves.contains(where: { $0.place == at }) { at = (leaves.last?.place ?? 0) + 1 }
            leaves.insert(Leaf(place: at, page: page), at: leaves.firstIndex { $0.place > at } ?? leaves.count)
            empty.remove(at)
            last = at
            added += 1
        }
        if added > 0, pages.count == 1, let last {
            if opening.emptyBefore { empty.insert(last - 1) }
            if opening.emptyAfter { empty.insert(last + 1) }
        }
        return added
    }

    /// The first number read moves the pages before it, which were only counted.
    private mutating func settle(_ number: Int, expected: Int) -> Int {
        if !isNumbered {
            let shift = number - expected
            for index in leaves.indices { leaves[index].place += shift }
            empty = Set(empty.map { $0 + shift })
            isNumbered = true
        }
        return number
    }

    // MARK: As a book

    struct Chapter: Equatable { var title: String?; var paragraphs: [String] }

    var chapters: [Chapter] {
        // Where many pages have a line above the text, it is the name of the book or the chapter, and no part of the text.
        let hasRunningHeads = leaves.count(where: { $0.page.header != nil }) * 3 > leaves.count
        var chapters = [Chapter(paragraphs: [])], goesOn = false
        for leaf in leaves {
            var parts = leaf.page.parts
            if let header = leaf.page.header, !hasRunningHeads { parts.insert(.init(text: header, isHeading: header.last?.isPunctuation == false), at: 0) }
            for (index, part) in parts.enumerated() {
                let end = chapters.count - 1
                if part.isHeading {
                    chapters.append(Chapter(title: part.text, paragraphs: []))
                } else if index == 0, !part.isNew, let text = chapters[end].paragraphs.last, goesOn || text.last.map({ !".!?…”»\"".contains($0) }) == true {
                    chapters[end].paragraphs[chapters[end].paragraphs.count - 1] = PageMaker.joined(text, part.text)
                } else {
                    chapters[end].paragraphs.append(part.text)
                }
            }
            goesOn = leaf.page.goesOn
        }
        return chapters.filter { $0.title != nil || !$0.paragraphs.isEmpty }
    }


    /// An epub, as the server and every reader know it. `cover` is a jpeg.
    func epub(cover: Data?, language: String) -> Data {
        func safe(_ text: String) -> String {
            String(text.unicodeScalars.filter { $0.value >= 32 || $0 == "\t" }).replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
        }
        func page(_ title: String, _ body: String, _ more: String = "") -> String {
            "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!DOCTYPE html>\n<html xmlns=\"http://www.w3.org/1999/xhtml\"\(more) xml:lang=\"\(safe(language))\" lang=\"\(safe(language))\"><head><title>\(safe(title))</title><link rel=\"stylesheet\" href=\"book.css\"/></head><body>\(body)</body></html>"
        }
        let chapters = chapters, names = chapters.indices.map { "part\($0 + 1).xhtml" }
        var file = Zip()
        file.add("mimetype", Data("application/epub+zip".utf8))
        file.add("META-INF/container.xml", Data("<?xml version=\"1.0\"?><container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>".utf8))
        file.add("book.css", Data("p { margin: 0; text-indent: 1.2em; } h1 + p, p:first-child { text-indent: 0; } h1 { font-size: 1.5em; line-height: 1.25; margin: 2em 0 1.5em; text-align: start; }".utf8))
        for (chapter, name) in zip(chapters, names) {
            file.add(name, Data(page(chapter.title ?? title, (chapter.title.map { "<h1>\(safe($0))</h1>" } ?? "") + chapter.paragraphs.map { "<p>\(safe($0))</p>" }.joined(separator: "\n")).utf8))
        }
        let entries = zip(chapters, names).compactMap { chapter, name in chapter.title.map { "<li><a href=\"\(name)\">\(safe($0))</a></li>" } }
        file.add("nav.xhtml", Data(page(title, "<nav epub:type=\"toc\"><ol>\(entries.isEmpty ? "<li><a href=\"\(names.first ?? "")\">\(safe(title))</a></li>" : entries.joined())</ol></nav>", " xmlns:epub=\"http://www.idpf.org/2007/ops\"").utf8))
        if let cover { file.add("cover.jpg", cover) }
        let items = names.enumerated().map { "<item id=\"p\($0 + 1)\" href=\"\($1)\" media-type=\"application/xhtml+xml\"/>" }.joined() + (cover == nil ? "" : "<item id=\"cover\" href=\"cover.jpg\" media-type=\"image/jpeg\" properties=\"cover-image\"/>")
        file.add("book.opf", Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:uuid:\(id)</dc:identifier><dc:title>\(safe(title))</dc:title>\(author.isEmpty ? "" : "<dc:creator>\(safe(author))</dc:creator>")<dc:language>\(safe(language))</dc:language><meta property="dcterms:modified">2000-01-01T00:00:00Z</meta>\(cover == nil ? "" : "<meta name=\"cover\" content=\"cover\"/>")</metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="css" href="book.css" media-type="text/css"/>\(items)</manifest><spine>\(names.indices.map { "<itemref idref=\"p\($0 + 1)\"/>" }.joined())</spine></package>
        """.utf8))
        return file.data()
    }
}

/// Files put together in one without being made smaller, which is all an epub needs.
nonisolated struct Zip {
    private var body = Data(), list = Data(), count: UInt16 = 0
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }

    mutating func add(_ name: String, _ data: Data) {
        let sum = ~data.reduce(~UInt32(0)) { Self.table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }, name = Data(name.utf8), at = UInt32(body.count)
        var head = Data()
        // Version 2.0, names in UTF-8, no compression, and 1 January 1980.
        for part in [20, 0x0800, 0, 0, 0x0021] as [UInt16] { head.put(part) }
        for part in [sum, UInt32(data.count), UInt32(data.count)] { head.put(part) }
        for part in [UInt16(name.count), 0] { head.put(part) }
        body.put(0x0403_4B50 as UInt32)
        body += head + name + data
        list.put(0x0201_4B50 as UInt32)
        list.put(20 as UInt16)
        list += head
        for part in [0, 0, 0] as [UInt16] { list.put(part) }
        for part in [0, at] as [UInt32] { list.put(part) }
        list += name
        count += 1
    }

    func data() -> Data {
        var end = Data()
        end.put(0x0605_4B50 as UInt32)
        for part in [0, 0, count, count] as [UInt16] { end.put(part) }
        for part in [UInt32(list.count), UInt32(body.count)] { end.put(part) }
        end.put(0 as UInt16)
        return body + list + end
    }
}

private extension Data {
    nonisolated mutating func put(_ value: some FixedWidthInteger) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
