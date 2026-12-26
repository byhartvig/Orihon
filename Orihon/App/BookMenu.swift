import SwiftUI

/// Something in the menu of a book that has to be asked about, or filled in.
struct BookAsk: Identifiable {
    enum What { case edit, lend, folder, delete, remove }
    let book: Book
    let what: What
    var id: String { "\(book.id) \(what)" }
}

/// Everything one can do with a book. The same on its own page and when its cover is held down.
struct BookMenu: View {
    @Environment(\.supportsMultipleWindows) private var hasWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.isBeside) private var isBeside
    /// Given, since iOS draws the menu of a cover outside the page.
    let library: Library
    let book: Book
    /// The collection it is shown in.
    var folder: Folder?
    let ask: (BookAsk) -> Void

    var body: some View {
        if book.isPaper {
            Button("Remove the book", systemImage: "trash", role: .destructive) { ask(BookAsk(book: book, what: .remove)) }
        } else {
            let isFinished = library.place(in: book)?.isFinished == true
            Button(isFinished ? "Mark as unread" : "Mark as finished", systemImage: isFinished ? "book.closed" : "checkmark") { library.setFinished(!isFinished, book) }
            // It keeps its place, and is taken up again by reading in it.
            if library.place(in: book)?.isStarted == true, !library.rests(book) { Button("Put back on the shelf", systemImage: "books.vertical") { withAnimation(.smooth) { library.putBack(book) } } }
            if let folder { Button("Take out of \(folder.name)", systemImage: "folder.badge.minus") { library.take([book.id], outOf: folder) } }
            if book.isHere {
                if library.isSignedIn { Button("Put in your library", systemImage: "arrow.up.to.line") { library.putInLibrary([book]) } }
            } else {
                Menu("Add to collection", systemImage: "folder.badge.plus") {
                    ForEach(library.folders.filter { !$0.books.contains(book.id) }) { other in Button(other.name) { library.put([book.id], in: other) } }
                    Button("New collection", systemImage: "plus") { ask(BookAsk(book: book, what: .folder)) }
                }
            }
            Button("Edit details", systemImage: "pencil") { ask(BookAsk(book: book, what: .edit)) }
            // Two books at once, such as one and its translation.
            if hasWindows, isBeside, book.isReadable { Button("Open in a new window", systemImage: "macwindow.badge.plus") { openWindow(value: book.id) } }
        }
        let lines = library.lines(in: book)
        if !lines.isEmpty { ShareLink("Share notes", item: notesText(of: book, lines, library.closings(in: book)), subject: Text(book.title)) }
        // Lines in a pdf are at letters on a page, which only its reader knows how to draw.
        if !book.isPdf, !book.isPaper, !Lent.worthLending(lines).isEmpty { Button("Lend your notes", systemImage: "person.line.dotted.person") { ask(BookAsk(book: book, what: .lend)) } }
        ForEach(library.lent(in: book)) { lent in Button("Give back \(lent.from)’s notes", systemImage: "arrow.uturn.backward") { library.giveBack(lent, in: book) } }
        if let page = book.page.flatMap(URL.init) { Link(destination: page) { Label("Open on the web", systemImage: "safari") } }
        if book.isHere {} else if library.onPhone.contains(book.id) {
            Button("Remove from this phone", systemImage: "iphone.slash") { library.removeFile(of: book) }
        } else if book.isReadable {
            Button("Keep on this phone", systemImage: "arrow.down.to.line") { Task { await library.fetch(book) } }
        }
        if !book.isPaper { Section { Button("Delete", systemImage: "trash", role: .destructive) { ask(BookAsk(book: book, what: .delete)) } } }
    }
}

/// What a choice in the menu brings.
struct BookAsks: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var ask: BookAsk?
    /// Kept while an alert closes, or its words would be gone before it is.
    @State private var now: BookAsk?
    @State private var sheet: BookAsk?
    @State private var isDeleting = false
    @State private var isRemoving = false
    @State private var problem: LocalizedStringResource?

    func body(content: Content) -> some View {
        let title = now?.book.title ?? ""
        content
            .onChange(of: ask?.id) {
                guard let asked = ask else { return }
                (now, ask) = (asked, nil)
                switch asked.what {
                case .delete: isDeleting = true
                case .remove: isRemoving = true
                case .edit, .lend, .folder: sheet = asked
                }
            }
            .sheet(item: $sheet) { asked in
                switch asked.what {
                case .lend: LendView(book: asked.book)
                case .folder: FolderForm(folder: nil, chosen: [asked.book.id])
                default: EditBookView(book: asked.book)
                }
            }
            .alert("Remove the book?", isPresented: $isRemoving, presenting: now) { now in
                Button("Remove", role: .destructive) { library.removePaperBook(now.book) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("What you have underlined in it is deleted too.") }
            .alert("Delete “\(title)”?", isPresented: $isDeleting, presenting: now) { now in
                Button("Delete", role: .destructive) { Task { problem = await library.delete(now.book) } }
                Button("Cancel", role: .cancel) {}
            } message: { now in
                let all = now.book.isHere ? String(localized: "It is only on this phone. This can’t be undone.") : String(localized: "It is deleted from the server and every device. This can’t be undone.")
                Text(verbatim: library.lines(in: now.book).isEmpty && library.closings(in: now.book).isEmpty ? all : "\(all) \(String(localized: "Your notes in it are deleted too."))")
            }
            .alert("The book wasn’t deleted", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { if let problem { Text(problem) } }
    }
}

/// What one can do with an underlined passage without opening it.
struct LineMenu: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(\.undoManager) private var undo
    let book: Book
    let line: Underline

    func body(content: Content) -> some View {
        content.contextMenu {
            ShareLink(item: notesText(of: book, [line]), subject: Text(book.title))
            Button("Remove the line", systemImage: "trash", role: .destructive) { library.removeLines([line.id], in: book, undo: undo) }
        }
    }
}
