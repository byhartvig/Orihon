import SwiftUI
import UniformTypeIdentifiers

extension UTType { nonisolated static let lentNotes = UTType(exportedAs: "dk.byhartvig.orihon.notes") }

/// The file with somebody's notes, made when it is sent.
nonisolated struct LentFile: Transferable {
    let lent: Lent

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .lentNotes) { file in
            let folder = URL.temporaryDirectory.appending(path: "Lent")
            // Only the last one is kept.
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: file.lent.fileName)
            try file.lent.data.write(to: target)
            return SentTransferredFile(target)
        }
    }
}

/// Lends the notes in a book to one other person, who has the book too.
struct LendView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("name") private var name = ""
    let book: Book

    var body: some View {
        let lines = Lent.worthLending(library.lines(in: book)), from = name.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $name).textContentType(.name)
                } footer: { Text("They see your lines in grey in their own copy of the book. A press shows what you wrote. The file has only what you underlined, and nothing else is shared.") }
                Section {
                    ShareLink(item: LentFile(lent: Lent(lines, in: book, from: from)), preview: SharePreview(book.title)) { Label(lines.count == 1 ? "Send 1 passage" : "Send \(lines.count) passages", systemImage: "square.and.arrow.up") }
                        .disabled(from.isEmpty || lines.isEmpty)
                }
            }
            .onPaper(.surface)
            .navigationTitle("Lend your notes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// What somebody else has underlined and written.
struct LentNote: View {
    let notes: [(from: String, line: Lent.Line)]
    @State private var height: CGFloat = 200

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let first = notes.first { Text(verbatim: first.line.text).font(.book(19)).lineSpacing(4).lineLimit(8) }
                ForEach(notes.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: notes[index].from).font(.app(14, .footnote)).foregroundStyle(Color.quiet)
                        if !notes[index].line.note.isEmpty { Text(verbatim: notes[index].line.note).font(.app(17)).lineSpacing(4) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 20)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPaper()
        .presentationDetents([.height(max(160, height)), .large])
    }
}
