import SwiftUI

struct BookView: View {
    @Environment(Library.self) private var library
    let book: Book
    let read: (Book) -> Void
    @State private var isWhole = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 20) {
                    Cover(book: book).frame(width: 128).ribbon(isStarted).padding(.bottom, isStarted ? 20 : 0)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title).font(.book(26, .title)).lineLimit(5).minimumScaleFactor(0.7)
                        if let subtitle = book.subtitle { Text(subtitle).font(.book(16)).foregroundStyle(Color.quiet).lineLimit(3) }
                        Text(book.author).font(.app(16)).foregroundStyle(Color.quiet)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        if book.isReadable { ReadButton(book: book) { read(book) } } else { Text("PDFs can’t be opened here yet").foregroundStyle(Color.quiet) }
                        if let state { Text(state).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit() }
                    }
                    if library.downloads[book.id] == .failed { Text("The book couldn’t be fetched").font(.app(14, .subheadline)).fontWeight(.medium) }
                }
                if let about = book.about {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(about).font(.book(16)).lineSpacing(4).lineLimit(isWhole ? nil : 7)
                        if about.count > 330 { Button(isWhole ? "Show less" : "Show all") { withAnimation { isWhole.toggle() } }.fontWeight(.medium) }
                    }
                }
                facts
            }
            .padding(24)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isStarted: Bool { library.place(in: book)?.isStarted == true }

    private var state: String? {
        guard let place = library.place(in: book) else { return nil }
        if place.isFinished { return String(localized: "Finished") }
        guard place.fraction > 0 else { return nil }
        guard let pages = library.pages(in: book) else { return place.fraction.formatted(.percent.precision(.fractionLength(0))) }
        return String(localized: "Page \(max(1, Int((place.fraction * Double(pages)).rounded()))) of \(pages)")
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 12) {
            fact("Pages", library.pages(in: book).map { $0.formatted() })
            fact("Series", book.series)
            fact("Publisher", book.publisher)
            fact("Published", book.year)
            fact("Language", book.language.map { Locale.current.localizedString(forIdentifier: $0)?.localizedCapitalized ?? $0 })
            fact("Subjects", book.genres.isEmpty ? nil : book.genres.formatted(.list(type: .and)))
            fact("File", "\(book.format.uppercased()), \(book.size.formatted(.byteCount(style: .file)))")
        }
        .font(.app(15, .subheadline))
    }

    @ViewBuilder private func fact(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            GridRow {
                Text(label).foregroundStyle(Color.quiet)
                Text(value).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            let isFinished = library.place(in: book)?.isFinished == true
            Button(isFinished ? "Mark as unread" : "Mark as finished", systemImage: isFinished ? "book.closed" : "checkmark") { library.setFinished(!isFinished, book) }
            if library.onPhone.contains(book.id) {
                Button("Remove from this phone", systemImage: "iphone.slash") { library.removeFile(of: book) }
            } else if book.isReadable {
                Button("Keep on this phone", systemImage: "arrow.down.to.line") { Task { await library.fetch(book) } }
            }
        }
    }
}
