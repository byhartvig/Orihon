import SwiftUI

struct BookView: View {
    @Environment(Library.self) private var library
    @Environment(\.supportsMultipleWindows) private var hasWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.isBeside) private var isBeside
    let book: Book
    let open: (Book.ID) -> Void
    let read: (Book) -> Void
    /// To the other books of the author, or in the series.
    let explore: (Topic) -> Void
    @State private var isWhole = false
    @State private var isRemoving = false
    @State private var isDeleting = false
    @State private var isEditing = false
    @State private var isLending = false
    @State private var time: ReadTime?
    @State private var problem: LocalizedStringResource?
    @State private var opened: Underline?
    /// How far the page is pulled down past its top.
    @State private var pulled: CGFloat = 0
    /// How tall the cover is for its width, once it has come.
    @State private var shape: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            page(space, title: titleTop(space))
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { line in
            NoteSheet(book: book, line: line, read: read) {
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
        .sheet(isPresented: $isLending) { LendView(book: book) }
        .task(id: "\(book.id) \(library.place(in: book)?.isFinished == true)") { time = await library.lastTime(with: book) }
    }

    /// Where the title begins on a cover that fills the width, so the button below it can be seen too. Nil when the cover is shown
    /// by itself: there is none, it hasn't come yet, or the screen is too low for it.
    private func titleTop(_ space: Space) -> CGFloat? {
        guard book.hasCover, let shape = shape ?? Covers.shared.known(book).map(CoverFront.shape), space.size.height > space.size.width else { return nil }
        return max(200, min(space.size.width * shape - 80, space.size.height - space.safe.bottom - 210)).rounded()
    }

    private func page(_ space: Space, title: CGFloat?) -> some View {
        // On top of the cover the words are stronger.
        let quiet = title == nil ? Color.quiet : Color.ink.opacity(0.75)
        return ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(spacing: 0) {
                    if title == nil { Cover(book: book).frame(width: 176).ribbon(isStarted).shadow(color: .black.opacity(0.16), radius: 18, y: 12) }
                    Text(book.title).font(.book(29, .title)).lineLimit(4).minimumScaleFactor(0.7).padding(.top, title != nil ? 0 : isStarted ? 48 : 30)
                    if let subtitle = book.subtitle { Text(subtitle).font(.book(17)).foregroundStyle(quiet).lineLimit(3).padding(.top, 4) }
                    author.font(.app(16)).foregroundStyle(quiet).buttonStyle(.plain).padding(.top, 6)
                    if book.isReadable { ReadButton(book: book) { read(book) }.padding(.top, 22) }
                    if library.downloads[book.id] == .failed {
                        Text("The book couldn’t be fetched").font(.app(15, .subheadline)).fontWeight(.medium).padding(.top, 12)
                    } else if let state = library.state(of: book) {
                        Text(state).font(.app(15, .subheadline)).foregroundStyle(quiet).monospacedDigit().padding(.top, 12)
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
                closing
                row("More in the series", library.series(of: book), book.inSeries.map { .series($0.name) })
                row(book.authors.count > 1 ? "More by the authors" : "More by \(book.author)", library.others(by: book), book.authors.count == 1 ? .author(book.authors[0]) : nil)
                let lines = library.lines(in: book)
                if !lines.isEmpty { VStack(alignment: .leading, spacing: 26) { ForEach(lines) { line in
                    Button { opened = line } label: { LineRow(line: line).contentShape(.rect) }.buttonStyle(.plain)
                } }.padding(.top, 8) }
            }
            .padding(.horizontal, 28).padding(.top, title ?? 8).padding(.bottom, 32)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                if let title {
                    CoverFront(book: book, width: space.size.width, title: title, paper: isBeside ? .surface : .page, bar: space.safe.top)
                        // Pulled down, the cover grows instead of leaving the top of the screen.
                        .scaleEffect(1 + pulled / (title + CoverFront.below), anchor: .bottom)
                        .offset(x: (space.safe.trailing - space.safe.leading) / 2)
                }
            }
        }
        .modifier(UnderCover(title: title, paper: isBeside ? .surface : .page, pulled: $pulled))
        // One that is opened from Siri or a widget may not have its cover yet.
        .task(id: "\(book.id) \(book.updatedAt) \(library.isOffline)") { if let image = await Covers.shared.image(of: book, from: library) { shape = CoverFront.shape(of: image) } }
    }

    private var isStarted: Bool { library.place(in: book)?.isStarted == true }

    /// The way to everything by the author. When there are more of them, one is chosen first.
    @ViewBuilder private var author: some View {
        let name = HStack(spacing: 5) {
            Text(book.author)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
        }.contentShape(.rect)
        if book.authors.count == 1 { Button { explore(.author(book.authors[0])) } label: { name } } else if book.authors.isEmpty { Text(book.author) } else {
            Menu { ForEach(book.authors, id: \.self) { one in Button(one) { explore(.author(one)) } } } label: { name }
        }
    }

    @ViewBuilder private func row(_ heading: LocalizedStringKey, _ others: [Book], _ topic: Topic?) -> some View {
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Button { if let topic { explore(topic) } } label: {
                    HStack(spacing: 5) {
                        Text(heading)
                        if topic != nil { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.quiet).accessibilityHidden(true) }
                    }
                    .frame(minHeight: 30).contentShape(.rect)
                }
                .buttonStyle(.plain).allowsHitTesting(topic != nil).font(.app(16, .headline)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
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

    /// What was written when the book was over, now and the times before.
    @ViewBuilder private var closing: some View {
        let all = library.closings(in: book)
        if !all.isEmpty || library.place(in: book)?.isFinished == true, book.page == nil, !book.isPaper {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(all.indices.dropLast(), id: \.self) { Text(verbatim: all[$0].text).font(.book(18)).lineSpacing(4).foregroundStyle(Color.quiet) }
                ClosingLine(book: book, atEnd: false)
            }
        }
    }

    private var facts: some View {
        VStack(spacing: 14) {
            fact("Read", time?.finishedAt == nil ? nil : time?.told)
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
            if !lines.isEmpty { ShareLink("Share notes", item: notesText(of: book, lines, library.closings(in: book)), subject: Text(book.title)) }
            // Lines in a pdf are at letters on a page, which only its reader knows how to draw.
            if !book.isPdf, !book.isPaper, !Lent.worthLending(lines).isEmpty { Button("Lend your notes", systemImage: "person.line.dotted.person") { isLending = true } }
            ForEach(library.lent(in: book)) { lent in Button("Give back \(lent.from)’s notes", systemImage: "arrow.uturn.backward") { library.giveBack(lent, in: book) } }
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

extension Library {
    /// How far into the book one is, in words.
    func state(of book: Book) -> String? {
        guard let place = self.place(in: book) else { return nil }
        if place.isFinished { return String(localized: "Finished") }
        guard place.fraction > 0 else { return nil }
        guard let pages = self.pages(in: book) else { return place.fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app)) }
        return String(localized: "Page \(max(1, Int((place.fraction * Double(pages)).rounded()))) of \(pages)")
    }
}
