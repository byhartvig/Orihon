import SwiftUI

/// An underlined passage: what could be found out about it, and the reader's own words. It is looked up the first time it is opened.
struct NoteView: View {
    @Environment(Library.self) private var library
    let book: Book
    let line: Underline
    /// Takes the line away again.
    let remove: () -> Void
    @State private var note: String
    @State private var isAddingKey = false

    init(book: Book, line: Underline, remove: @escaping () -> Void) {
        (self.book, self.line, self.remove) = (book, line, remove)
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
            TextField("Write a note", text: $note, axis: .vertical).font(.app(17)).lineLimit(1...8).padding(.top, 4)
        }
        .animation(.easeOut(duration: 0.25), value: now.answer)
        .animation(.easeOut(duration: 0.25), value: library.lookUp(of: line, in: book))
        .sheet(isPresented: $isAddingKey) { KeyView { library.lookUp(line, in: book) } }
        .onAppear { if now.answer == nil { library.lookUp(line, in: book) } }
        .onChange(of: note) { library.setNote(note.trimmingCharacters(in: .whitespacesAndNewlines), for: line, in: book) }
    }

    @ViewBuilder private var found: some View {
        switch library.lookUp(of: line, in: book) {
        case .asking:
            Text("Looking it up…").font(.app(16)).foregroundStyle(Color.quiet).transition(.opacity)
        case .failed(let reason):
            Text(reason).font(.app(16)).foregroundStyle(Color.quiet).transition(.opacity)
        case .needsKey:
            Button { isAddingKey = true } label: { Text("Add a key for DeepSeek to look it up").font(.app(16)).fontWeight(.medium).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
        case .nothing, nil:
            if let answer = now.answer {
                if answer.sentences.isEmpty {
                    Text("Nothing was found").font(.app(16)).foregroundStyle(Color.quiet).transition(.opacity)
                } else {
                    Text(Self.text(answer)).font(.app(17)).lineSpacing(5).transition(.opacity)
                }
            }
        }
    }

    /// The sentences, each with a small number for the page it is from. A press on the number opens the page.
    private static func text(_ answer: Answer) -> AttributedString {
        var text = AttributedString()
        for sentence in answer.sentences {
            if !text.characters.isEmpty { text += AttributedString(" ") }
            text += AttributedString(sentence.text)
            for source in sentence.sources.sorted() where answer.sources.indices.contains(source) {
                // A space between two numbers, or 1 and 2 would be read as 12.
                var number = AttributedString("\u{2009}\(source + 1)" + (source == sentence.sources.max() ? "" : "\u{2009}"))
                number.swiftUI.font = .app(12)
                number.swiftUI.baselineOffset = 6
                number.swiftUI.foregroundColor = .quiet
                number.link = URL(string: answer.sources[source].url)
                text += number
            }
        }
        return text
    }

    private var menu: some View {
        Menu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
            if library.lookUp(of: line, in: book) != .asking { Button("Look up again", systemImage: "arrow.clockwise") { library.lookUp(line, in: book) } }
            Button("Remove the line", systemImage: "trash", role: .destructive, action: remove)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.quiet).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("More").padding(.top, -8).padding(.trailing, -12)
    }
}

/// The note on a phone with one page: a sheet that is as high as what is on it.
struct NoteSheet: View {
    let book: Book
    let line: Underline
    let remove: () -> Void
    @State private var height: CGFloat = 260

    var body: some View {
        ScrollView {
            NoteView(book: book, line: line, remove: remove)
                .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 20)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(max(200, height)), .large])
        .presentationBackground(Color.page)
        .presentationCornerRadius(32)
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
