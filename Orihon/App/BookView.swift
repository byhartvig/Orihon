import SwiftUI

struct BookView: View {
    @Environment(Library.self) private var library
    let book: Book
    let read: (Book) -> Void
    @State private var isWhole = false
    @State private var isAddingKey = false
    @State private var isUnderlining = false
    @State private var isRemoving = false
    @State private var opened: Underline?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(spacing: 0) {
                    Cover(book: book).frame(width: 176).ribbon(isStarted).shadow(color: .black.opacity(0.16), radius: 18, y: 12)
                    Text(book.title).font(.book(29, .title)).lineLimit(4).minimumScaleFactor(0.7).padding(.top, isStarted ? 48 : 30)
                    if let subtitle = book.subtitle { Text(subtitle).font(.book(17)).foregroundStyle(Color.quiet).lineLimit(3).padding(.top, 4) }
                    Text(book.author).font(.app(16)).foregroundStyle(Color.quiet).padding(.top, 6)
                    Group {
                        if book.isPaper { Button("Underline") { isUnderlining = true }.buttonStyle(InkButton()) } else if book.isReadable { ReadButton(book: book) { read(book) } } else { Text("PDFs can’t be opened here yet").foregroundStyle(Color.quiet) }
                    }
                    .padding(.top, 22)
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
                if library.isIncomplete(book) { finding }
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
        .fullScreenCover(isPresented: $isUnderlining) { FromPaperView(start: book) }
        .sheet(item: $opened) { line in
            NoteSheet(book: book, line: line) {
                opened = nil
                library.removeLines([line.id], in: book)
            }
        }
        .alert("Remove the book?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) {
                dismiss()
                library.removePaperBook(book)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("What you have underlined in it is deleted too.") }
        .sheet(isPresented: $isAddingKey) { KeyView { library.find(book) } }
        .onChange(of: library.finds[book.id]) { if library.finds[book.id] == .needsKey { isAddingKey = true } }
    }

    private var isStarted: Bool { library.place(in: book)?.isStarted == true }

    private var state: String? {
        guard let place = library.place(in: book) else { return nil }
        if place.isFinished { return String(localized: "Finished") }
        guard place.fraction > 0 else { return nil }
        guard let pages = library.pages(in: book) else { return place.fraction.formatted(.percent.precision(.fractionLength(0))) }
        return String(localized: "Page \(max(1, Int((place.fraction * Double(pages)).rounded()))) of \(pages)")
    }

    /// Finds what the book lacks: a description, its cover, series, subjects and when it first came out.
    private var finding: some View {
        VStack(alignment: .leading, spacing: 0) {
            let state = library.finds[book.id]
            if state == .asking {
                Text("Finding details…").foregroundStyle(Color.quiet).frame(minHeight: 44)
            } else {
                if case .failed(let reason) = state { Text(reason).foregroundStyle(Color.quiet) }
                if state == .nothing { Text("Nothing more was found").foregroundStyle(Color.quiet).frame(minHeight: 44) } else {
                    Button { library.find(book) } label: { Text("Find details").fontWeight(.medium).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
                }
            }
        }
        .font(.app(15, .subheadline)).padding(.top, -12)
    }

    private var facts: some View {
        VStack(spacing: 14) {
            fact("Pages", library.pages(in: book).map { $0.formatted() })
            fact("Series", book.series)
            fact("Publisher", book.publisher)
            fact("Published", book.year)
            fact("First published", book.firstPublished == book.year ? nil : book.firstPublished)
            fact("Original title", book.originalTitle)
            fact("Language", book.language.map { Locale.current.localizedString(forIdentifier: $0)?.localizedCapitalized ?? $0 })
            fact("Subjects", book.genres.isEmpty ? nil : book.genres.formatted(.list(type: .and)))
            fact("File", book.isPaper ? nil : "\(book.format.uppercased()), \(book.size.formatted(.byteCount(style: .file)))")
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
            }
            if library.onPhone.contains(book.id) {
                Button("Remove from this phone", systemImage: "iphone.slash") { library.removeFile(of: book) }
            } else if book.isReadable {
                Button("Keep on this phone", systemImage: "arrow.down.to.line") { Task { await library.fetch(book) } }
            }
        }
    }
}
