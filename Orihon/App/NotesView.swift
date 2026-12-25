import SwiftUI

/// Everything the reader has underlined, book by book. Those underlined in last come first.
struct NotesView: View {
    @Environment(Library.self) private var library
    let read: (Book) -> Void
    @State private var words = ""
    @State private var opened: Noted?
    @State private var onlyWords = false
    @State private var isChoosing = false
    @Environment(\.undoManager) private var undo

    private struct Noted: Identifiable { let book: Book; let line: Underline; var id: String { "\(book.id) \(line.id)" } }

    var body: some View {
        let kept = library.notes, hasBoth = kept.contains { $0.lines.contains(where: \.isWord) } && kept.contains { !$0.lines.allSatisfy(\.isWord) }
        let all = !onlyWords || !hasBoth ? kept : kept.map { (book: $0.book, lines: $0.lines.filter(\.isWord)) }.filter { !$0.lines.isEmpty }
        let wanted = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = wanted.isEmpty ? all : all.compactMap { book, lines in
            let found = "\(book.title) \(book.author)".localizedStandardContains(wanted) ? lines : lines.filter { "\($0.text) \($0.note)".localizedStandardContains(wanted) }
            return found.isEmpty ? nil : (book, found)
        }
        NavigationStack {
            List {
                ForEach(shown, id: \.book.id) { book, lines in
                    Section {
                        ForEach(lines) { line in
                            Button { opened = Noted(book: book, line: line) } label: { LineRow(line: line).contentShape(.rect) }.buttonStyle(.plain).modifier(LineMenu(book: book, line: line))
                        }
                        .onDelete { library.removeLines($0.map { lines[$0].id }, in: book, undo: undo) }
                    } header: {
                        HStack(spacing: 14) {
                            Cover(book: book).frame(width: 32)
                            Text(book.title).font(.app(16)).fontWeight(.semibold).foregroundStyle(Color.ink).lineLimit(2)
                        }
                        .padding(.vertical, 6).accessibilityElement(children: .combine)
                    }
                    .listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 24))
                }
            }
            .listStyle(.plain).frame(maxWidth: 720).frame(maxWidth: .infinity).background(Color.page)
            .overlay {
                if all.isEmpty { ContentUnavailableView { Label("Nothing underlined yet", systemImage: "text.quote") } description: { Text("Hold a word in a book and draw over the text to underline it") } } else if shown.isEmpty { ContentUnavailableView.search(text: wanted) }
            }
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your notes")
            .toolbar {
                if !all.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("More", systemImage: "ellipsis") {
                            ShareLink("Share notes", item: all.map { notesText(of: $0.book, $0.lines, library.closings(in: $0.book)) }.joined(separator: "\n\n"))
                            Section(library.noteFiles.map { String(localized: "Also files in \($0.name)") } ?? "") {
                                Button(library.noteFiles == nil ? "Keep as files" : "Another folder", systemImage: "folder") { isChoosing = true }
                                if library.noteFiles != nil { Button("Stop keeping files", systemImage: "xmark") { library.keepNotes(in: nil) } }
                            }
                        }
                    }
                }
            }
            .toolbar {
                if hasBoth {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $onlyWords) {
                            Text("All").tag(false)
                            Text("Words").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width: 180)
                    }
                }
            }
            .navigationTitle("Your notes").navigationBarTitleDisplayMode(.inline)
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { if case .success(let folder) = $0 { library.keepNotes(in: folder) } }
        .sheet(item: $opened) { noted in
            NoteSheet(book: noted.book, line: noted.line, read: read) {
                opened = nil
                library.removeLines([noted.line.id], in: noted.book, undo: undo)
            }
        }
    }
}
