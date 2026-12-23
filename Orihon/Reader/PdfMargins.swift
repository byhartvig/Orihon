import PDFKit

/// The part of each page that has something on it, so the empty margins of a pdf can be left out.
nonisolated enum PdfMargins {
    /// Pages of one size and on one side of the book are set alike.
    private struct Kind: Hashable {
        let isLeft: Bool, width: Int, height: Int, turned: Int
        init(_ number: Int, _ page: PDFPage, _ whole: CGRect) { (isLeft, width, height, turned) = (number.isMultiple(of: 2), Int(whole.width), Int(whole.height), page.rotation) }
    }
    /// A very long pdf isn't looked through to the end. What most of its pages take up counts for the rest.
    private static let patience = Duration.seconds(6)

    /// One for each page, in the page's own measures. They are kept, since they never change.
    @concurrent static func parts(of file: URL, as id: String) async -> [CGRect]? {
        let folder = URL.cachesDirectory.appending(path: "margins"), kept = folder.appending(path: "\(id).json")
        guard let document = PDFDocument(url: file), document.pageCount > 0 else { return nil }
        let count = document.pageCount
        if let data = try? Data(contentsOf: kept), let parts = try? JSONDecoder().decode([CGRect].self, from: data), parts.count == count { return parts }

        let pages = (0..<count).compactMap { document.page(at: $0) }
        guard pages.count == count else { return nil }
        let wholes = pages.map { $0.bounds(for: .cropBox) }, kinds = pages.indices.map { Kind($0 + 1, pages[$0], wholes[$0]) }
        var own: [Int: CGRect?] = [:]
        let begun = ContinuousClock.now
        // Spread over the whole book, so what is found first tells of all of it.
        search: for first in 0..<16 {
            for index in stride(from: first, to: count, by: 16) {
                if Task.isCancelled { return nil }
                if begun.duration(to: .now) > patience { break search }
                own[index] = autoreleasepool { look(at: pages[index], wholes[index]) }
            }
        }
        var usual: [Kind: CGRect] = [:]
        for (kind, indices) in Dictionary(grouping: own.keys, by: { kinds[$0] }) {
            // The covers and the title page are set in their own way.
            let boxes = indices.filter { $0 > 3 || indices.count < 8 }.compactMap { own[$0] ?? nil }
            guard !boxes.isEmpty else { continue }
            func middle(_ edge: (CGRect) -> CGFloat) -> CGFloat { boxes.map(edge).sorted()[boxes.count / 2] }
            let (left, right, bottom, top) = (middle(\.minX), middle(\.maxX), middle(\.minY), middle(\.maxY))
            usual[kind] = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
        }
        // On a page that wasn't looked at nothing may be lost, so it gets what all of its kind take up together.
        let most = Dictionary(own.compactMap { index, box in box.map { (kinds[index], $0) } }, uniquingKeysWith: { $0.union($1) })
        var parts = pages.indices.map { index -> CGRect in
            let whole = wholes[index], kind = kinds[index]
            let box = own[index].map { box in [box, usual[kind]].compactMap(\.self).reduce(CGRect.null) { $0.union($1) } } ?? most[kind] ?? .null
            return box.isNull ? whole : box.insetBy(dx: -whole.width * 0.03, dy: -whole.height * 0.015).intersection(whole)
        }
        // Two pages that lie open begin and end at the same height.
        for left in stride(from: 1, to: count - 1, by: 2) where wholes[left] == wholes[left + 1] && pages[left].rotation == 0 && pages[left + 1].rotation == 0 {
            let bottom = min(parts[left].minY, parts[left + 1].minY), top = max(parts[left].maxY, parts[left + 1].maxY)
            for index in [left, left + 1] { parts[index] = CGRect(x: parts[index].minX, y: bottom, width: parts[index].width, height: top - bottom) }
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(parts).write(to: kept)
        return parts
    }

    /// A little picture of the page is enough to see where there is something. `nil` when it is empty.
    private static func look(at page: PDFPage, _ whole: CGRect) -> CGRect? {
        guard whole.width > 0, whole.height > 0, let drawing = page.pageRef else { return whole }
        // One as long as a whole web page is left as it is.
        let width = 200, scale = CGFloat(width) / whole.width, height = Int(min(10_000, whole.height * scale))
        guard height > 4, height <= 800, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return whole }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -whole.minX, y: -whole.minY)
        context.drawPDFPage(drawing)
        guard let light = context.data?.assumingMemoryBound(to: UInt8.self) else { return whole }
        let corners = [light[width + 1], light[2 * width - 2], light[(height - 2) * width + 1], light[(height - 1) * width - 2]].map(Int.init).sorted()
        let paper = (corners[1] + corners[2]) / 2
        var (left, right, top, bottom) = (width, 0, height, 0)
        for y in 0..<height {
            for x in 0..<width where abs(Int(light[y * width + x]) - paper) > 24 {
                (left, right, top, bottom) = (min(left, x), max(right, x + 1), min(top, y), max(bottom, y + 1))
            }
        }
        guard right > left else { return nil }
        // The first row of the picture is the top of the page.
        return CGRect(x: whole.minX + CGFloat(left) / scale, y: whole.minY + CGFloat(height - bottom) / scale, width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
    }
}
