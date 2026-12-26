import ImageIO
import SwiftUI
import UIKit

/// A book's cover, or its title set as one when it has none.
struct Cover: View {
    @Environment(Library.self) private var library
    static let radius: CGFloat = 8
    let book: Book
    @State private var image: UIImage?

    var body: some View {
        Color.surface
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image = image ?? Covers.shared.known(book) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if !book.hasCover {
                    typed
                }
            }
            .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Color.ink.opacity(0.08), lineWidth: 0.5) }
            // Tried again when the server is there again.
            .task(id: "\(book.id) \(book.coverAt ?? book.updatedAt) \(image == nil && library.isOffline)") { image = await Covers.shared.image(of: book, from: library) }
            .accessibilityHidden(true)
    }

    private var typed: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(book.title).font(.book(15)).lineLimit(5)
            Spacer(minLength: 0)
            Text(book.author).font(.app(11)).foregroundStyle(Color.quiet).lineLimit(2)
        }
        .minimumScaleFactor(0.7)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(.large)
    }
}

/// Keeps covers in memory and in the caches folder, which iOS may empty.
final class Covers {
    static let shared = Covers()

    /// How large a cover is needed. The file may be many times larger than the screen, and a shelf full of those would fill the memory and make the phone hot.
    nonisolated enum Size: Int {
        case shelf = 720, page = 2100
        /// The longest side in pixels.
        var pixels: Int { rawValue }
    }

    private let memory = NSCache<NSString, UIImage>()
    private var coming: [String: Task<UIImage?, Never>] = [:]

    init() { memory.totalCostLimit = 120_000_000 }

    /// When the files are removed. A cover only kept here would be gone the next time the app opens.
    func forget() {
        memory.removeAllObjects()
        coming = [:]
    }

    /// The cover of a book that was only here, for the same book in the library.
    func keep(_ data: Data?, for book: Book) {
        guard let data, book.hasCover else { return }
        for name in [Self.name(book), "small-\(Self.name(book))"] { try? data.write(to: Library.coversFolder.appending(path: name), options: .atomic) }
    }

    /// The one in memory, so a cover that was just seen is there at once.
    func known(_ book: Book, _ size: Size = .shelf) -> UIImage? { memory.object(forKey: "\(Self.name(book)) \(size)" as NSString) }

    func image(of book: Book, _ size: Size = .shelf, from library: Library) async -> UIImage? {
        guard book.hasCover else { return nil }
        if let image = known(book, size) { return image }
        // The same cover may be shown in several places.
        let key = "\(Self.name(book)) \(size)"
        if let task = coming[key] { return await task.value }
        let task = Task { () -> UIImage? in
            // The shelf has a small copy of its own, which comes many times faster.
            let whole = Library.coversFolder.appending(path: Self.name(book)), small = Library.coversFolder.appending(path: "small-\(Self.name(book))")
            if size == .shelf, let image = await Self.read(small, size) { return image }
            if let image = await Self.read(whole, size) { return image }
            guard let data = await library.cover(of: book, small: size == .shelf) else { return nil }
            return await Self.keep(data, in: size == .shelf ? small : whole, size)
        }
        coming[key] = task
        let image = await task.value
        coming[key] = nil
        if let image { memory.setObject(image, forKey: key as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)) }
        return image
    }

    private static func name(_ book: Book) -> String { "\(book.id.replacing("/", with: "_"))-\(book.coverAt.map { "c\(Int($0))" } ?? "\(Int(book.updatedAt))").img" }

    @concurrent private static func read(_ file: URL, _ size: Size) async -> UIImage? { (try? Data(contentsOf: file)).flatMap { small($0, size) } }

    @concurrent private static func keep(_ data: Data, in file: URL, _ size: Size) async -> UIImage? {
        guard let image = small(data, size) else { return nil }
        try? data.write(to: file, options: .atomic)
        return image
    }

    /// Read straight into the size it is needed in, without ever unpacking the whole picture.
    private nonisolated static func small(_ data: Data, _ size: Size) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let wanted: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size.pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, wanted as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
