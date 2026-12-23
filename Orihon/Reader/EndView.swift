import SwiftUI

/// Turned past the last page: the book is finished, and the next in its series lies ready.
struct EndView: View {
    @Environment(Library.self) private var library
    let book: Book
    let next: Book?
    let read: (Book) -> Void
    let close: () -> Void
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("The end").font(.book(32, .title)).accessibilityAddTraits(.isHeader)
                Text(book.title).font(.app(16)).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                if let next {
                    HStack(spacing: 18) {
                        Cover(book: next).frame(width: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Next in the series").font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
                            Text(next.title).font(.book(20)).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine).padding(.top, 26)
                    ReadButton(book: next) { read(next) }.padding(.top, 26)
                } else {
                    Button("Close the book", action: close).buttonStyle(StrongButton()).padding(.top, 26)
                }
            }
            .frame(maxWidth: 420).frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.top, 38).padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPaper()
        .presentationDetents([.height(max(180, height)), .large])
    }
}
