import SwiftUI
import UniformTypeIdentifiers

/// Adds books from the phone: chosen in Files, or sent here from another app.
struct AddBooks: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var isChoosing: Bool

    /// What Bogreol can read. The system only knows some of them. Texts are made into books there.
    static let kinds: [UTType] = ["epub", "pdf", "mobi", "azw3", "fb2", "cbz", "txt", "md"].compactMap { UTType(filenameExtension: $0) }

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: Self.kinds, allowsMultipleSelection: true) { result in
                if case .success(let files) = result { library.add(files) }
            }
            .alert("Not everything was added", isPresented: Binding { !library.notAdded.isEmpty } set: { if !$0 { library.notAdded = [] } }) {
                Button("OK") {}
            } message: {
                Text(verbatim: library.notAdded.map { "\($0.name): \(String(localized: $0.why))" }.joined(separator: "\n"))
            }
            .alert("Notes from your Kindle", isPresented: Binding { library.fromKindle != nil } set: { if !$0 { library.fromKindle = nil } }, presenting: library.fromKindle) { _ in
                Button("OK") {}
            } message: { added, alone, strange in
                let parts = [
                    String(localized: "New: \(added)"),
                    alone > 0 ? String(localized: "Without a passage: \(alone)") : nil,
                    strange.isEmpty ? nil : String(localized: "Not on the shelf: \(strange.prefix(8).formatted(.list(type: .and).locale(.app)))"),
                ]
                Text(verbatim: parts.compactMap(\.self).joined(separator: "\n"))
            }
    }
}
