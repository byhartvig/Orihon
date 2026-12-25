import SwiftUI

/// Words that were found in a book, shown on their page without opening the book. One can turn the pages, and the place one has
/// come to in the book stays where it is, unless one chooses to read on from here.
struct Peek: Identifiable, Equatable {
    let book: Book
    let words: FoundBook.Place
    var id: String { "\(book.id) \(words.section) \(words.before)\(words.match)\(words.after)" }
}

struct PeekView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var system
    @AppStorage("look") private var look = PageLook()
    @AppStorage("pdf-paper") private var choice = Paper.auto
    let peek: Peek
    /// Goes to the page that is shown, and opens the book there.
    let read: (Place) -> Void
    /// Nil until it is known whether the book could be fetched.
    @State private var isHere: Bool?
    @State private var isReady = false
    @State private var place: Place?

    private var print: Paper.Print { peek.book.isPdf ? choice.print(system) : look.paper.print(system) }

    var body: some View {
        NavigationStack {
            // The button has a place of its own below the page. Over it, the page would get the press.
            VStack(spacing: 0) {
                ZStack {
                    if isHere == true {
                        Group {
                            if peek.book.isPdf { PdfPeek(peek: peek, print: print, isReady: $isReady, place: $place) } else { PagePeek(peek: peek, look: look, isReady: $isReady, place: $place) }
                        }
                        .opacity(isReady ? 1 : 0)
                    }
                    if !isReady { found.transition(.opacity) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Read from here") { if let place { read(place) } }
                    .buttonStyle(StrongButton()).disabled(place == nil).opacity(isReady ? 1 : 0).padding(.vertical, 12)
            }
            // PDFKit draws its pages on plain paper.
            .background { if peek.book.isPdf { Color(hex: print.background).ignoresSafeArea() } else { PaperView(print: print).ignoresSafeArea() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .principal) { Text(peek.book.title).font(.app(15, .subheadline)).fontWeight(.semibold).lineLimit(1) }
            }
            .toolbarColorScheme(print.isDark ? .dark : .light, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(Color(hex: print.text)).tint(Color(hex: print.text))
        .environment(\.colorScheme, print.isDark ? .dark : .light)
        .presentationDetents([.fraction(0.86)])
        .task { isHere = await library.fetch(peek.book) }
    }

    /// What was found, until its page is there.
    private var found: some View {
        VStack(spacing: 20) {
            Text("\(Text(verbatim: peek.words.before))\(Text(verbatim: peek.words.match).bold())\(Text(verbatim: peek.words.after))").font(.book(20)).lineSpacing(7)
            if isHere == false { Text("The book couldn’t be fetched").font(.app(15, .subheadline)).fontWeight(.medium) }
        }
        .padding(.horizontal, 36).frame(maxWidth: 520)
    }
}

/// The page of a book whose words are set by the reader. Nothing listens to where it is but this, so nothing is saved.
private struct PagePeek: View {
    @Environment(\.colorScheme) private var system
    let peek: Peek
    let look: PageLook
    @Binding var isReady: Bool
    @Binding var place: Place?
    @State private var page: ReaderPage

    init(peek: Peek, look: PageLook, isReady: Binding<Bool>, place: Binding<Place?>) {
        // The pages follow the finger here, however they are turned in the book itself.
        var look = look
        (look.turning, look.guide) = (.slide, .off)
        (self.peek, self.look, _isReady, _place) = (peek, look, isReady, place)
        _page = State(initialValue: ReaderPage(book: Library.file(of: peek.book), isPeek: true))
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = PageFrame(top: 12, bottom: 12, left: 0, right: 0, columns: 1, gap: (30 / max(1, proxy.size.width) * 1000).rounded() / 10)
            ReaderWebView(page: page)
                .onChange(of: frame, initial: true) {
                    page.open(at: nil, bookmarks: [], lines: [], frame: frame, look: look, scheme: system)
                    page.setFrame(frame)
                }
        }
        .overlay { if page.problem != nil { ContentUnavailableView("The book couldn’t be opened", systemImage: "book.closed") } }
        .onChange(of: page.problem) { if page.problem != nil { isReady = true } }
        .task(id: page.isOpen) {
            guard page.isOpen else { return }
            await page.show(peek.words)
            withAnimation(.easeOut(duration: 0.25)) { isReady = true }
        }
        .onChange(of: isReady ? page.position : nil) { _, now in
            guard let now else { return }
            place = Place(place: now.location, fraction: now.fraction, isFinished: false, updatedAt: 0)
        }
        .onDisappear { page.letGo() }
    }
}

private struct PdfPeek: View {
    let peek: Peek
    let print: Paper.Print
    @Binding var isReady: Bool
    @Binding var place: Place?
    @State private var paper = PdfPaper()

    var body: some View {
        PdfPages(paper: paper)
            .overlay { if paper.isMissing { ContentUnavailableView("The book couldn’t be opened", systemImage: "doc") } }
            .onAppear {
                paper.print(on: print)
                paper.open(Library.file(of: peek.book), at: peek.words.section + 1, or: 0)
                paper.show(peek.words)
                withAnimation(.easeOut(duration: 0.25)) { isReady = true }
            }
            .onChange(of: paper.page, initial: true) { _, page in
                if page > 0, paper.count > 0 { place = Place(place: "\(page)", fraction: Double(page) / Double(paper.count), isFinished: false, updatedAt: 0) }
            }
            .onDisappear { paper.letGo() }
    }
}
