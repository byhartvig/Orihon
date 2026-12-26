import SwiftUI

/// Turned past the last page of the story: the book is finished, and the next in its series lies ready. Without one, there may be others by the
/// same author, or in the same collection, that haven't been read.
struct EndView: View {
    @Environment(Library.self) private var library
    let book: Book
    let next: Book?
    /// To the notes after the story, if there are any.
    var goOn: (() -> Void)?
    let read: (Book) -> Void
    let close: () -> Void
    @State private var height: CGFloat = 320
    @State private var isDeleting = false
    @State private var problem: LocalizedStringResource?
    @State private var time: ReadTime?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("The end").font(.book(32, .title)).accessibilityAddTraits(.isHeader)
                Text(book.title).font(.app(16)).foregroundStyle(Color.ink.opacity(0.75)).multilineTextAlignment(.center)
                if let told = time?.told { Text(told).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit().multilineTextAlignment(.center).transition(.opacity) }
                if book.page == nil { ClosingLine(book: book, atEnd: true).multilineTextAlignment(.center).padding(.top, 14) }
                if let next {
                    HStack(spacing: 18) {
                        Cover(book: next).frame(width: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.page == nil ? "Next in the series" : "Next article").font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
                            Text(next.title).font(.book(20)).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine).padding(.top, 26)
                    ReadButton(book: next) { read(next) }.padding(.top, 26)
                    Button("Close the book", action: close).buttonStyle(.plain).font(.app(16)).foregroundStyle(Color.quiet).frame(minHeight: 44).padding(.top, 4)
                } else {
                    let near = library.near(book)
                    if !near.isEmpty {
                        HStack(alignment: .bottom, spacing: 18) {
                            ForEach(near) { other in
                                Button { read(other) } label: { Cover(book: other).frame(width: 64) }.buttonStyle(CoverButton()).accessibilityLabel(other.title).accessibilityHint("Opens the book")
                            }
                        }
                        .padding(.top, 26)
                    }
                    Button("Close the book", action: close).buttonStyle(StrongButton()).padding(.top, 26)
                }
                if let goOn { Button("Read on", action: goOn).buttonStyle(.plain).font(.app(16)).foregroundStyle(Color.quiet).frame(minHeight: 44).padding(.top, 4).accessibilityHint("To the notes after the story") }
                // Articles are many, and most are read only once.
                if book.page != nil, library.lines(in: book).isEmpty {
                    Button("Delete the article", action: delete).buttonStyle(.plain).font(.app(16)).foregroundStyle(Color.quiet).frame(minHeight: 44).disabled(isDeleting).padding(.top, 4)
                    if let problem { Text(problem).font(.app(15, .subheadline)) }
                }
            }
            .frame(maxWidth: 420).frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.top, 38).padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .task {
            let found = await library.lastTime(with: book)
            withAnimation(.easeOut(duration: 0.25)) { time = found }
        }
        .background {
            if book.hasCover {
                VStack(spacing: 0) {
                    CoverGlow(book: book, height: 300)
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea()
            }
        }
        .onPaper()
        .presentationDetents([.height(max(180, height)), .large])
    }

    private func delete() {
        isDeleting = true
        Task {
            // Found before it is gone.
            let next = next
            problem = await library.delete(book)
            isDeleting = false
            guard problem == nil else { return }
            if let next { read(next) } else { close() }
        }
    }
}

/// What the reader wants to remember the book by, written on its last page as one does in books on paper.
struct ClosingLine: View {
    @Environment(Library.self) private var library
    let book: Book
    let atEnd: Bool

    var body: some View {
        TextField("A line of your own", text: Binding { library.closing(in: book, atEnd: atEnd)?.text ?? "" } set: { library.setClosing($0, in: book, atEnd: atEnd) }, axis: .vertical)
            .font(.book(18)).lineSpacing(4).lineLimit(1...5)
    }
}
