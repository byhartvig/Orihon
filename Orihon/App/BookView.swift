import SwiftUI

struct BookView: View {
    @Environment(Library.self) private var library
    @Environment(\.supportsMultipleWindows) private var hasWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.isBeside) private var isBeside
    let book: Book
    let open: (Book.ID) -> Void
    let read: (Book) -> Void
    @State private var isWhole = false
    @State private var isRemoving = false
    @State private var isDeleting = false
    @State private var isEditing = false
    @State private var problem: LocalizedStringResource?
    @State private var opened: Underline?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(spacing: 0) {
                    Cover(book: book).frame(width: 176).ribbon(isStarted).shadow(color: .black.opacity(0.16), radius: 18, y: 12)
                    Text(book.title).font(.book(29, .title)).lineLimit(4).minimumScaleFactor(0.7).padding(.top, isStarted ? 48 : 30)
                    if let subtitle = book.subtitle { Text(subtitle).font(.book(17)).foregroundStyle(Color.quiet).lineLimit(3).padding(.top, 4) }
                    Text(book.author).font(.app(16)).foregroundStyle(Color.quiet).padding(.top, 6)
                    if book.isReadable { ReadButton(book: book) { read(book) }.padding(.top, 22) }
                    if library.downloads[book.id] == .failed {
                        Text("The book couldn’t be fetched").font(.app(15, .subheadline)).fontWeight(.medium).padding(.top, 12)
                    } else if let state {
                        Text(state).font(.app(15, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit().padding(.top, 12)
                    }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                if let about = book.about {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(about).font(.book(16)).lineSpacing(4).lineLimit(isWhole ? nil : 7)
                        if about.count > 330 { Button(isWhole ? "Show less" : "Show all") { withAnimation { isWhole.toggle() } }.fontWeight(.medium) }
                    }
                }
                facts
                row("More in the series", library.series(of: book))
                row(book.authors.count > 1 ? "More by the authors" : "More by \(book.author)", library.others(by: book))
                let lines = library.lines(in: book)
                if !lines.isEmpty { VStack(alignment: .leading, spacing: 26) { ForEach(lines) { line in
                    Button { opened = line } label: { LineRow(line: line).contentShape(.rect) }.buttonStyle(.plain)
                } }.padding(.top, 8) }
            }
            .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { line in
            NoteSheet(book: book, line: line) {
                opened = nil
                library.removeLines([line.id], in: book)
            }
        }
        .alert("Remove the book?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) { library.removePaperBook(book) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("What you have underlined in it is deleted too.") }
        .alert("Delete “\(book.title)”?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) { Task { problem = await library.delete(book) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It is deleted from the server and every device. This can’t be undone.") }
        .alert("The book wasn’t deleted", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { if let problem { Text(problem) } }
        .sheet(isPresented: $isEditing) { EditBookView(book: book) }
    }

    private var isStarted: Bool { library.place(in: book)?.isStarted == true }

    private var state: String? {
        guard let place = library.place(in: book) else { return nil }
        if place.isFinished { return String(localized: "Finished") }
        guard place.fraction > 0 else { return nil }
        guard let pages = library.pages(in: book) else { return place.fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app)) }
        return String(localized: "Page \(max(1, Int((place.fraction * Double(pages)).rounded()))) of \(pages)")
    }

    @ViewBuilder private func row(_ heading: LocalizedStringKey, _ others: [Book]) -> some View {
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(heading).font(.app(16, .headline)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(others) { other in
                            Button { open(other.id) } label: { Cover(book: other).frame(width: 84) }.buttonStyle(CoverButton()).accessibilityLabel(other.title)
                        }
                    }
                }
                .scrollIndicators(.hidden).scrollClipDisabled()
            }
        }
    }

    private var facts: some View {
        VStack(spacing: 14) {
            fact("Pages", library.pages(in: book).map { $0.formatted(.number.locale(.app)) })
            fact("Time left", library.place(in: book).flatMap { $0.isStarted && !$0.isFinished ? Pace(book: book.id).left(from: $0.fraction) : nil }.map(Pace.text))
            fact("Series", book.series)
            fact("Publisher", book.publisher)
            fact("Published", book.year)
            fact("First published", book.firstPublished == book.year ? nil : book.firstPublished)
            fact("Original title", book.originalTitle)
            fact("Language", book.language.map { Locale.app.localizedString(forIdentifier: $0)?.localizedCapitalized ?? $0 })
            fact("Subjects", book.genres.isEmpty ? nil : book.genres.formatted(.list(type: .and).locale(.app)))
            fact("File", book.isPaper ? nil : "\(book.format.uppercased()), \(book.size.formatted(.byteCount(style: .file).locale(.app)))")
        }
        .font(.app(15, .subheadline))
    }

    @ViewBuilder private func fact(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(label).foregroundStyle(Color.quiet)
                Text(value).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            if book.isPaper {
                Button("Remove the book", systemImage: "trash", role: .destructive) { isRemoving = true }
            } else {
                let isFinished = library.place(in: book)?.isFinished == true
                Button(isFinished ? "Mark as unread" : "Mark as finished", systemImage: isFinished ? "book.closed" : "checkmark") { library.setFinished(!isFinished, book) }
                Button("Edit details", systemImage: "pencil") { isEditing = true }
                // Two books at once, such as one and its translation.
                if hasWindows, isBeside, book.isReadable { Button("Open in a new window", systemImage: "macwindow.badge.plus") { openWindow(value: book.id) } }
            }
            let lines = library.lines(in: book)
            if !lines.isEmpty { ShareLink("Share notes", item: notesText(of: book, lines), subject: Text(book.title)) }
            if let page = book.page.flatMap(URL.init) { Link(destination: page) { Label("Open on the web", systemImage: "safari") } }
            if library.onPhone.contains(book.id) {
                Button("Remove from this phone", systemImage: "iphone.slash") { library.removeFile(of: book) }
            } else if book.isReadable {
                Button("Keep on this phone", systemImage: "arrow.down.to.line") { Task { await library.fetch(book) } }
            }
            if !book.isPaper { Section { Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true } } }
        }
    }
}
