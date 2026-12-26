import SwiftUI

/// The books that have been read, as one long strip of paper folded back and forth: an orihon. The first of them is to the left, and it always
/// ends in blank paper. No numbers: it is something to look back on, not something to fill.
struct Strip: View {
    @Environment(Library.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let books: [(book: Book, at: Double)]
    let open: (Book.ID) -> Void
    @State private var middle: Book.ID?
    /// The last book that was seen folding out.
    @AppStorage("unfolded") private var seen = ""
    @State private var isFolding = false
    private static let width: CGFloat = 268

    var body: some View {
        GeometryReader { proxy in
            if books.isEmpty {
                Text("Finished books fold in here").foregroundStyle(Color.quiet).multilineTextAlignment(.center).padding(24)
                    .frame(width: Self.width, height: height(proxy)).modifier(Pleat(index: 0)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if typeSize.isAccessibilitySize { list } else { strip(proxy) }
        }
        .background(Color.table)
    }

    private func height(_ proxy: GeometryProxy) -> CGFloat { max(300, min(560, proxy.size.height - 48)) }

    private func strip(_ proxy: GeometryProxy) -> some View {
        let height = height(proxy), last = books.last?.book.id
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(books.enumerated()), id: \.element.book.id) { index, read in
                    let isLast = read.book.id == last
                    panel(read, isLow: height < 480).frame(width: Self.width, height: height).modifier(Pleat(index: index))
                        .overlay(alignment: .trailing) {
                            // Blank paper, for the next one.
                            if isLast { Color.clear.frame(width: 96, height: height).modifier(Pleat(index: books.count)).offset(x: 96).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .rotation3DEffect(.degrees(isLast && isFolding ? -84 : 0), axis: (0, 1, 0), anchor: .leading, perspective: 0.35)
                }
            }
            .scrollTargetLayout()
            .frame(maxHeight: .infinity)
        }
        // One panel is always in the middle, and it begins at the last.
        .safeAreaPadding(.horizontal, max(0, (proxy.size.width - Self.width) / 2)).defaultScrollAnchor(.trailing)
        .scrollTargetBehavior(.viewAligned).scrollPosition(id: $middle).scrollIndicators(.hidden).scrollEdgeEffectHidden(true, for: .all)
        .sensoryFeedback(.selection, trigger: middle) { old, new in old != nil && old != new }
        .onAppear { if seen != last, !reduceMotion { isFolding = true } }
        .task(id: last) {
            guard let last, seen != last else { return }
            seen = last
            middle = last
            guard !reduceMotion else { return isFolding = false }
            isFolding = true
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.spring(duration: 0.7, bounce: 0.2)) { isFolding = false }
        }
    }

    /// The largest letters need the whole width, so there it goes down the page.
    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(books.enumerated().reversed()), id: \.element.book.id) { index, read in
                    panel(read, isLow: false).background(index.isMultiple(of: 2) ? Pleat.lit : Pleat.shaded)
                }
            }
        }
    }

    private func panel(_ read: (book: Book, at: Double), isLow: Bool) -> some View {
        let line = library.closings(in: read.book).last { !$0.text.isEmpty }?.text, date = Date(timeIntervalSince1970: read.at / 1000).formatted(.dateTime.day().month(.wide).year().locale(.app))
        return Button { open(read.book.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Cover(book: read.book).frame(width: isLow ? 88 : 136).padding(.bottom, isLow ? 16 : 24)
                if let line { Text(line).font(.book(isLow ? 17 : 20)).lineSpacing(4).lineLimit(typeSize.isAccessibilitySize ? nil : isLow ? 3 : 5) }
                Spacer(minLength: 16)
                Text(read.book.title).font(.book(16)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(date).font(.app(13, .footnote)).foregroundStyle(Color.quiet).padding(.top, 4)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 28).padding(.vertical, isLow ? 28 : 36).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: [read.book.title, read.book.author, String(localized: "finished \(date)"), line].compactMap(\.self).joined(separator: ", ")))
        .accessibilityAction { open(read.book.id) }
    }
}

/// One panel of folded paper. The fold is painted: its edges fall or rise a little, every second panel lies in shade, and the shade is deepest
/// where the paper goes in. Turned in space, there would be cracks between the panels and the words would be soft.
struct Pleat: ViewModifier {
    static let lit = Color(light: 0xFFFFFF, dark: 0x262626), shaded = Color(light: 0xF7F7F7, dark: 0x1F1F1F)
    @Environment(\.colorScheme) private var scheme
    let index: Int

    func body(content: Content) -> some View {
        let isLit = index.isMultiple(of: 2), deep = scheme == .dark ? isLit ? 0.18 : 0.3 : isLit ? 0.05 : 0.09
        content.background {
            ZStack(alignment: isLit ? .leading : .trailing) {
                isLit ? Self.lit : Self.shaded
                // Nothing lies before the first, so there is no fold.
                if index > 0 || !isLit {
                    LinearGradient(colors: [.black.opacity(deep), .clear], startPoint: isLit ? .leading : .trailing, endPoint: isLit ? .trailing : .leading).frame(width: 28)
                }
            }
            .clipShape(Slant(falls: isLit))
        }
    }
}

private nonisolated struct Slant: Shape {
    let falls: Bool

    func path(in rect: CGRect) -> Path {
        let depth = 6.0, left = falls ? 0 : depth, right = depth - left
        return Path { path in
            path.addLines([
                CGPoint(x: rect.minX, y: rect.minY + left), CGPoint(x: rect.maxX, y: rect.minY + right),
                CGPoint(x: rect.maxX, y: rect.maxY - left), CGPoint(x: rect.minX, y: rect.maxY - right),
            ])
            path.closeSubpath()
        }
    }
}
