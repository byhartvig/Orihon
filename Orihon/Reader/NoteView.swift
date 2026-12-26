import SwiftUI
import Translation

/// An underlined passage: what could be found out about it, and the reader's own words. It is looked up the first time it is opened.
struct NoteView: View {
    @Environment(Library.self) private var library
    let book: Book
    let line: Underline
    /// Takes the line away again.
    let remove: () -> Void
    /// The open book, and how to go to a place in it. Nil when the note is seen from the shelf.
    let page: ReaderPage?
    let go: (String) -> Void
    /// Shows the line on its page. Nil in the book itself.
    let peek: (() -> Void)?
    /// Whether what is underlined may be looked up. Nil until the reader has said so.
    @AppStorage("lookUp") private var mayLookUp: Bool?
    /// It was asked for in the menu, and has to be allowed first.
    @State private var asks = false
    @State private var choosesAI = false
    @State private var isRemoving = false
    @State private var met: [ReaderPage.Met] = []
    @State private var note: String
    @State private var isTranslating = false
    @State private var isInDictionary = false

    init(book: Book, line: Underline, page: ReaderPage? = nil, go: @escaping (String) -> Void = { _ in }, peek: (() -> Void)? = nil, remove: @escaping () -> Void) {
        (self.book, self.line, self.page, self.go, self.peek, self.remove) = (book, line, page, go, peek, remove)
        _note = State(initialValue: line.note)
    }

    /// As it is now: the answer comes while this is shown.
    private var now: Underline { library.lines(in: book).first { $0.id == line.id } ?? line }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 12) {
                Text(line.text).font(.book(21, .title3)).lineSpacing(4).lineLimit(8).frame(maxWidth: .infinity, alignment: .leading)
                menu
            }
            found
            // Who was it now? Only what has been read already is told.
            ForEach(met) { place in
                Button { go(place.target) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(place.id == met.first?.id ? "First · \(place.label)" : "Latest · \(place.label)").font(.app(13, .footnote)).foregroundStyle(Color.quiet).lineLimit(1)
                        Text(place.text).font(.book(16)).lineSpacing(3).lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            TextField("Write a note", text: $note, axis: .vertical).font(.app(17)).lineLimit(1...8).padding(.top, 4)
            if let peek { Button("Show in the book", action: peek).font(.app(15, .subheadline)).foregroundStyle(Color.quiet).buttonStyle(.plain).frame(minHeight: 44).padding(.vertical, -8) }
        }
        .animation(.easeOut(duration: 0.25), value: now.answer)
        .animation(.easeOut(duration: 0.25), value: library.lookUp(of: line, in: book))
        .task { if let page { met = await page.met(before: line) } }
        .translationPresentation(isPresented: $isTranslating, text: line.text)
        .sheet(isPresented: $isInDictionary) { DictionaryView(word: word) }
        .sheet(isPresented: $choosesAI, onDismiss: { if library.canLookUp, mayLookUp == true, now.answer == nil { library.lookUp(line, in: book) } }) { AIView() }
        .alert("Remove the line and your note?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { if now.answer == nil, mayLookUp == true, library.canLookUp { library.lookUp(line, in: book) } }
        .animation(.easeOut(duration: 0.25), value: mayLookUp).animation(.easeOut(duration: 0.25), value: asks)
        .onChange(of: note) { library.setNote(note.trimmingCharacters(in: .whitespacesAndNewlines), for: line, in: book) }
    }

    @ViewBuilder private var found: some View {
        switch library.lookUp(of: line, in: book) {
        case .asking:
            Text("Looking it up…").font(.app(16)).foregroundStyle(Color.quiet).transition(.blurReplace)
        case .failed(let reason):
            Text(reason).font(.app(16)).foregroundStyle(Color.quiet).transition(.blurReplace)
        case nil:
            if library.lacksKey, now.answer == nil, mayLookUp == nil { offer.transition(.blurReplace) } else if library.canLookUp, asks || now.answer == nil && mayLookUp == nil { question.transition(.blurReplace) } else if let answer = now.answer {
                if answer.sentences.isEmpty {
                    Text("Nothing was found").font(.app(16)).foregroundStyle(Color.quiet).transition(.blurReplace)
                } else {
                    Text(Self.text(answer)).font(.app(17)).lineSpacing(5).transition(.blurReplace)
                }
            }
        }
    }

    /// The server has nobody to ask, until the reader adds a key. Said once; after that it is in the menu.
    private var offer: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Look up what you underline?").font(.app(17)).fontWeight(.semibold)
            Text("It takes a key to an AI you choose.").font(.app(16)).foregroundStyle(Color.quiet)
            HStack(spacing: 10) {
                Button("Choose an AI") { choosesAI = true }
                Button("Not now") { mayLookUp = false }
            }
            .buttonStyle(.glass).controlSize(.large).font(.app(16)).fontWeight(.medium)
        }
    }

    /// Asked once, before anything is sent.
    private var question: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Look up what you underline?").font(.app(17)).fontWeight(.semibold)
            Text(LookUpPrivacy.text(library.plan?.ai)).font(.app(16)).lineSpacing(3).foregroundStyle(Color.quiet)
            HStack(spacing: 10) {
                Button("Allow") {
                    (mayLookUp, asks) = (true, false)
                    library.lookUp(line, in: book)
                }
                Button("Don’t allow") { (mayLookUp, asks) = (false, false) }
            }
            .buttonStyle(.glass).controlSize(.large).font(.app(16)).fontWeight(.medium)
        }
    }

    /// The sentences, each with a small number for the page it is from. A press on the number opens the page.
    private static func text(_ answer: Answer) -> AttributedString {
        var text = AttributedString()
        for sentence in answer.sentences {
            if !text.characters.isEmpty { text += AttributedString(" ") }
            text += AttributedString(sentence.text)
            for source in sentence.sources.sorted() where answer.sources.indices.contains(source) {
                // The space keeps the number on the line of its sentence. A comma between two numbers, or 1 and 2 would be read as 12.
                var number = AttributedString("\u{202F}\(source + 1)" + (source == sentence.sources.max() ? "" : ","))
                number.swiftUI.font = .app(12)
                number.swiftUI.baselineOffset = 6
                number.swiftUI.foregroundColor = .quiet
                number.link = URL(string: answer.sources[source].url)
                text += number
            }
        }
        return text
    }

    private var word: String { line.text.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines)) }

    private var menu: some View {
        Menu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
            ShareLink("Share as a picture", item: Quote(text: line.text, title: book.title, author: book.author), preview: SharePreview(book.title))
            Button("Translate", systemImage: "translate") { isTranslating = true }
            // A dictionary knows words, not sentences.
            if word.split(separator: " ").count < 4 { Button("Dictionary", systemImage: "character.book.closed") { isInDictionary = true } }
            if library.canLookUp, library.lookUp(of: line, in: book) != .asking { Button(now.answer == nil ? "Look up" : "Look up again", systemImage: now.answer == nil ? "magnifyingglass" : "arrow.clockwise") { if mayLookUp == true { library.lookUp(line, in: book) } else { asks = true } } }
            if library.lacksKey { Button("Look up", systemImage: "magnifyingglass") { choosesAI = true } }
            Button("Remove the line", systemImage: "trash", role: .destructive) { if now.note.isEmpty { remove() } else { isRemoving = true } }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.quiet).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("More").padding(.top, -8).padding(.trailing, -12)
    }
}

/// The dictionaries on the phone, in Apple's own view.
private struct DictionaryView: UIViewControllerRepresentable {
    let word: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: word) }
    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}

/// The note on a phone with one page: a sheet that is as high as what is on it.
struct NoteSheet: View {
    let book: Book
    let line: Underline
    var page: ReaderPage?
    var go: (String) -> Void = { _ in }
    /// Opens the book. With it, the line can be shown on its page first.
    var read: ((Book) -> Void)?
    let remove: () -> Void
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 260
    @State private var peek: Peek?
    @State private var goesOn = false

    var body: some View {
        ScrollView {
            NoteView(book: book, line: line, page: page, go: go, peek: read != nil && Peek.isPossible(line, in: book) ? { peek = Peek(book: book, line: line) } : nil, remove: remove)
                .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 20)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .onPaper()
        .presentationDetents([.height(max(200, height)), .large])
        .sheet(item: $peek, onDismiss: {
            guard goesOn else { return }
            goesOn = false
            dismiss()
            Task { [read, book] in
                // The book can only come up when this sheet is gone.
                try? await Task.sleep(for: .milliseconds(700))
                read?(book)
            }
        }) { shown in
            PeekView(peek: shown) { place in
                library.goOn(from: place, in: book)
                (goesOn, peek) = (true, nil)
            }
        }
    }
}

/// What a small number in the text stands for, without leaving the page.
struct FootnoteSheet: View {
    let text: [String]
    /// Goes to the note in the book.
    let go: () -> Void
    @State private var height: CGFloat = 200

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(text.indices, id: \.self) { Text(text[$0]).font(.book(18)).lineSpacing(5) }
                Button("Show in the book", action: go).font(.app(15, .subheadline)).foregroundStyle(Color.quiet).buttonStyle(.plain).frame(minHeight: 44)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPaper()
        .presentationDetents([.height(max(140, height)), .large])
    }
}

/// Bookmarks and underlined passages together, in the order of the book.
struct MarkList: View {
    let bookmarks: [Bookmark]
    let lines: [Underline]
    let choose: (String) -> Void
    let remove: ([String]) -> Void

    private enum Mark: Identifiable {
        case page(Bookmark), line(Underline)
        var id: String { switch self { case .page(let bookmark): bookmark.id; case .line(let line): line.id } }
        var isPlaced: Bool { if case .line(let line) = self { line.isPlaced } else { true } }
        var fraction: Double { switch self { case .page(let bookmark): bookmark.fraction; case .line(let line): line.fraction } }
    }
    private var marks: [Mark] { (bookmarks.map(Mark.page) + lines.map(Mark.line)).sorted { $0.fraction < $1.fraction } }

    var body: some View {
        List {
            ForEach(marks) { mark in
                Button { choose(mark.id) } label: {
                    switch mark {
                    case .line(let line): LineRow(line: line)
                    case .page(let bookmark):
                        HStack(alignment: .top, spacing: 16) {
                            Text(bookmark.text.isEmpty ? bookmark.chapter : bookmark.text).font(.book(17)).lineSpacing(3).lineLimit(2).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading)
                            Ribbon(height: 32)
                        }
                    }
                }
                .buttonStyle(.plain).padding(.vertical, 9).contentShape(.rect)
                // From a Kindle, and not found in this book.
                .disabled(!mark.isPlaced)
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .onDelete { remove($0.map { marks[$0].id }) }
        }
        .listStyle(.plain).onPaper()
        // The ribbon says nothing of what it can do, so it is told here.
        .overlay {
            if marks.isEmpty { ContentUnavailableView { Label("No notes yet", systemImage: "bookmark") } description: { Text("Pull the ribbon to keep a page. Pull it all the way to read for ten minutes.") } }
        }
    }
}

/// An underlined passage in a list of them, with what was written or found below.
struct LineRow: View {
    let line: Underline

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(line.text).font(.book(17)).lineSpacing(3).lineLimit(6)
            if let below { Text(below).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).lineLimit(3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var below: String? { line.note.isEmpty ? line.answer?.sentences.first?.text : line.note }
}
