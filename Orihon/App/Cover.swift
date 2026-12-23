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
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if !book.hasCover {
                    typed
                }
            }
            .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Color.ink.opacity(0.08), lineWidth: 0.5) }
            // Tried again when the server is there again.
            .task(id: "\(book.id) \(book.updatedAt) \(image == nil && library.isOffline)") { image = await Covers.shared.image(of: book, from: library) }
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
    private let memory = NSCache<NSString, UIImage>()

    /// When the files are removed. A cover only kept here would be gone the next time the app opens.
    func forget() { memory.removeAllObjects() }

    func image(of book: Book, from library: Library) async -> UIImage? {
        guard book.hasCover else { return nil }
        let name = "\(book.id.replacing("/", with: "_"))-\(Int(book.updatedAt)).img"
        if let image = memory.object(forKey: name as NSString) { return image }
        let file = Library.coversFolder.appending(path: name)
        var data = try? Data(contentsOf: file)
        if data == nil {
            data = await library.cover(of: book)
            try? data?.write(to: file)
        }
        guard let data, let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        memory.setObject(image, forKey: name as NSString)
        return image
    }
}
